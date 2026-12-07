"""
Corrélations personnelles — api/correlations.py (V2, chantier Santé lot 3).

Une seule façon de faire :
  - catalogue FIXE de paires (pas de croisement de tout avec tout), chacune avec domaine,
    prédicteur, résultat, décalage (0 = même jour — la nuit datée J finit le matin de J ;
    1 = lendemain / nuit suivante), seuil de groupe et écart pratique minimal ;
  - 180 derniers jours, lectures strictes, exclusions (nuits < 3 h ou > 11 h, énergie de
    séance jamais lue, durées de séance avant le 29 nov. 2026, jours nutrition estimés) ;
    n ≥ 20 jours communs ;
  - Spearman (rho, p), Benjamini-Hochberg sur les paires évaluées (q), stabilité par moitiés
    chronologiques, comparaison de groupes ;
  - classe confirmée / piste / non affichée, ampleur, phrase française par gabarit.

Usage (règle) : seule une corrélation de classe « confirmed » peut alimenter un conseil
(« chez toi »). Une « piste » sert uniquement à l'affichage, jamais à un conseil, même proche
du seuil. Zéro confirmée est un état normal : les conseils reposent alors uniquement sur les
écarts aux normales (personal_normals).

Limite : les séries quotidiennes sont autocorrélées → p-values optimistes. La stabilité par
moitiés et la correction BH servent de garde-fous ; une « confirmée » reste un constat, pas
une cause.
"""

from __future__ import annotations

import math
import statistics
from dataclasses import dataclass
from datetime import date as date_cls, datetime, timedelta, timezone

import db
from utils import _today_mtl


# Variable → (libellé, unité, domaine, phrase « groupe bas » avec {t}, nom dans la phrase, accord)
# accord : m / f / mp / fp (masc./fém., singulier/pluriel) pour « plus élevé(e)(s) ».
VARIABLES: dict[str, tuple[str, str, str, str, str, str]] = {
    "sleep_hours":       ("Durée de sommeil",   "h",    "sommeil",       "tu dors moins de {t}",                   "ta durée de sommeil",   "f"),
    "sleep_quality":     ("Qualité de sommeil", "/10",  "sommeil",       "ta qualité de sommeil est sous {t}",     "ta qualité de sommeil", "f"),
    "hrv":               ("HRV",                "ms",   "récupération",  "ta HRV est sous {t}",                    "ta HRV",                "f"),
    "resting_hr":        ("FC repos",           "bpm",  "récupération",  "ta FC repos est sous {t}",               "ta FC repos",           "f"),
    "fatigue_perceived": ("Fatigue perçue",     "/10",  "récupération",  "ta fatigue perçue est sous {t}",         "ta fatigue perçue",     "f"),
    "energy_morning":    ("Énergie du matin",   "/10",  "récupération",  "ton énergie du matin est sous {t}",      "ton énergie du matin",  "f"),
    "mood":              ("Humeur",             "/10",  "santé mentale", "ton humeur est sous {t}",                "ton humeur",            "f"),
    "soreness":          ("Courbatures",        "/10",  "récupération",  "tes courbatures sont sous {t}",          "tes courbatures",       "fp"),
    "rpe":               ("RPE de séance",      "/10",  "entraînement",  "ton RPE est sous {t}",                   "ton RPE",               "m"),
    "volume":            ("Volume de séance",   "lbs",  "entraînement",  "ton volume de séance est sous {t}",      "ton volume de séance",  "m"),
    "steps":             ("Pas",                "pas",  "activité",      "tu fais moins de {t}",                   "tes pas",               "mp"),
    "active_energy":     ("Énergie active",     "kcal", "activité",      "ton énergie active est sous {t}",        "ton énergie active",    "f"),
    "calories":          ("Calories",           "kcal", "nutrition",     "tu manges moins de {t}",                 "tes calories",          "fp"),
    "proteines":         ("Protéines",          "g",    "nutrition",     "tu manges moins de {t} de protéines",    "tes protéines",         "fp"),
}


@dataclass(frozen=True)
class Pair:
    """Une paire du catalogue. lag 0 = même jour (la nuit datée J finit le matin de J) ;
    lag 1 = résultat le lendemain (pour le sommeil : la nuit suivante, datée J+1).
    threshold None → groupes coupés à la médiane personnelle du prédicteur.
    min_diff : écart pratique minimal entre groupes (unité du résultat, ou % si min_diff_pct)."""
    id: str
    x: str
    y: str
    lag: int
    threshold: float | None
    min_diff: float
    min_diff_pct: bool = False

    @property
    def domains(self) -> tuple[str, ...]:
        dx, dy = VARIABLES[self.x][2], VARIABLES[self.y][2]
        return (dx,) if dx == dy else (dx, dy)


# Écarts pratiques minimaux par résultat.
_MIN_RPE, _MIN_VOLUME_PCT, _MIN_HRV, _MIN_SLEEP_H, _MIN_SCALE10 = 0.5, 10.0, 3.0, 0.33, 1.0

# Aucun résultat n'est un score calculé à partir d'un prédicteur (hrv → readiness retirée : la HRV
# pèse 20 % du score, paire mécanique). Résultats restants tous mesurés ou saisis : RPE, volume
# (Σ charge × reps), HRV, sommeil, fatigue, courbatures.
_SLEEP_SHORT_H = 6.5

CATALOGUE: tuple[Pair, ...] = (
    # Nuit / matin → séance du même jour (RPE, volume)
    *(p for x, t in (("sleep_hours", _SLEEP_SHORT_H), ("sleep_quality", None), ("hrv", None),
                     ("resting_hr", None), ("fatigue_perceived", None), ("energy_morning", None))
      for p in (Pair(f"{x}_rpe", x, "rpe", 0, t, _MIN_RPE),
                Pair(f"{x}_volume", x, "volume", 0, t, _MIN_VOLUME_PCT, min_diff_pct=True))),
    # Récupération, même jour
    Pair("sleep_hrv",          "sleep_hours",   "hrv",               0, _SLEEP_SHORT_H, _MIN_HRV),
    Pair("rhr_hrv",            "resting_hr",    "hrv",               0, None,           _MIN_HRV),
    Pair("sleep_fatigue",      "sleep_hours",   "fatigue_perceived", 0, _SLEEP_SHORT_H, _MIN_SCALE10),
    # Journée J → nuit suivante (sommeil daté J+1)
    Pair("steps_sleep",        "steps",         "sleep_hours",       1, None,           _MIN_SLEEP_H),
    Pair("calories_sleep",     "calories",      "sleep_hours",       1, None,           _MIN_SLEEP_H),
    Pair("volume_sleep",       "volume",        "sleep_hours",       1, None,           _MIN_SLEEP_H),
    # Journée J → lendemain
    Pair("volume_hrv",         "volume",        "hrv",               1, None,           _MIN_HRV),
    Pair("calories_hrv",       "calories",      "hrv",               1, None,           _MIN_HRV),
    Pair("active_energy_hrv",  "active_energy", "hrv",               1, None,           _MIN_HRV),
    Pair("calories_soreness",  "calories",      "soreness",          1, None,           _MIN_SCALE10),
    # Réintégrées (ancien moteur), mêmes règles. PSS (7 relevés / 180 j), méditation (1 jour) et
    # respiration (2 jours) : sous 20 jours → non ajoutées (vérifié en lecture seule le 2 déc. 2026).
    Pair("mood_rpe",           "mood",          "rpe",               0, None,           _MIN_RPE),
    Pair("mood_volume",        "mood",          "volume",            0, None,           _MIN_VOLUME_PCT, True),
    Pair("soreness_rpe",       "soreness",      "rpe",               0, None,           _MIN_RPE),
    Pair("soreness_volume",    "soreness",      "volume",            0, None,           _MIN_VOLUME_PCT, True),
    Pair("proteines_soreness", "proteines",     "soreness",          1, None,           _MIN_SCALE10),
)


# ── V2 · Données (étape 2) ────────────────────────────────────────────────────
WINDOW_DAYS_V2       = 180
SLEEP_PLAUSIBLE_H    = (3.0, 11.0)          # nuits < 3 h ou > 11 h : données douteuses
DURATION_RELIABLE_FROM = "2026-11-29"       # durées de séance antérieures sous-estimées (chrono)
# workout_sessions.energy_pre (énergie avant séance, défaut 3 avant le 29 nov.) n'est jamais lu :
# l'énergie est celle du check-in du matin (recovery_logs.energy_pre → energy_morning).

_RECOVERY_KEYS = {"sleep_hours": "sleep_hours", "sleep_quality": "sleep_quality", "hrv": "hrv",
                  "resting_hr": "resting_hr", "fatigue_perceived": "fatigue_perceived",
                  "energy_pre": "energy_morning", "soreness": "soreness", "steps": "steps",
                  "active_energy": "active_energy"}


def _strict_rows(table: str, cols: str, cutoff: str) -> list[dict]:
    """Lecture stricte : base indisponible ou erreur → exception (jamais [] silencieux)."""
    import db_core
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError(f"{table} unavailable")

    def _do():
        return db_core._client.table(table).select(cols).gte("date", cutoff).execute().data

    try:
        rows = _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            rows = _do()
        else:
            raise
    if rows is None:
        raise RuntimeError(f"{table} unreadable")
    return rows


def _num(v) -> float | None:
    try:
        return None if v is None else float(v)
    except (TypeError, ValueError):
        return None


def build_series(recovery: list[dict], sessions: list[dict], nutrition: list[dict],
                 dates: set[str], mood: list[dict] = ()) -> dict[str, dict[str, float]]:
    """{variable: {date: valeur}} après exclusions. Pur (testable).

    sessions = lignes v_session_volume (une par séance) : RPE du jour = moyenne des RPE saisis,
    volume du jour = somme (> 0 seulement), durée = somme, seulement à partir du 29 nov.
    """
    out: dict[str, dict[str, float]] = {k: {} for k in VARIABLES}
    out["duration_min"] = {}
    for row in recovery:
        d = str(row.get("date") or "")[:10]
        if d not in dates:
            continue
        for col, key in _RECOVERY_KEYS.items():
            v = _num(row.get(col))
            if v is None:
                continue
            if key == "sleep_hours" and not (SLEEP_PLAUSIBLE_H[0] <= v <= SLEEP_PLAUSIBLE_H[1]):
                continue
            out[key][d] = v
    rpes: dict[str, list[float]] = {}
    for row in sessions:
        d = str(row.get("date") or "")[:10]
        if d not in dates:
            continue
        if (r := _num(row.get("rpe"))) is not None:
            rpes.setdefault(d, []).append(r)
        if (vol := _num(row.get("total_volume"))) is not None and vol > 0:
            out["volume"][d] = out["volume"].get(d, 0.0) + vol
        if (dur := _num(row.get("duration_min"))) is not None and d >= DURATION_RELIABLE_FROM:
            out["duration_min"][d] = out["duration_min"].get(d, 0.0) + dur
    out["rpe"] = {d: sum(v) / len(v) for d, v in rpes.items()}
    for row in nutrition:
        d = str(row.get("date") or "")[:10]
        if d not in dates or row.get("estimated"):     # jour estimé : jamais dans une corrélation
            continue
        for key in ("calories", "proteines"):
            if (v := _num(row.get(key))) is not None and v > 0:
                out[key][d] = v
    moods: dict[str, list[float]] = {}
    for row in mood:                                   # humeur du jour = moyenne des saisies
        d = str(row.get("date") or "")[:10]
        if d in dates and (v := _num(row.get("score"))) is not None:
            moods.setdefault(d, []).append(v)
    out["mood"] = {d: sum(v) / len(v) for d, v in moods.items()}
    return out


def load_series(today: str | None = None) -> dict[str, dict[str, float]]:
    """180 derniers jours (+1 pour les résultats du lendemain), lectures strictes."""
    today = today or _today_mtl()
    t = date_cls.fromisoformat(today)
    dates = {(t - timedelta(days=i)).isoformat() for i in range(WINDOW_DAYS_V2)}
    cutoff = min(dates)
    recovery  = db.get_recovery_logs(limit=WINDOW_DAYS_V2 + 30, strict=True)
    nutrition = db.get_nutrition_daily_full(days=WINDOW_DAYS_V2, strict=True)
    sessions  = _strict_rows("v_session_volume", "date, rpe, duration_min, total_volume", cutoff)
    mood      = _strict_rows("mood_logs", "date, score", cutoff)
    return build_series(recovery, sessions, nutrition, dates, mood)


def paired(series: dict[str, dict[str, float]], pair: Pair) -> list[tuple[str, float, float]]:
    """(date du prédicteur, x, y) triés chronologiquement ; un jour sans les deux valeurs est ignoré."""
    xs, ys = series.get(pair.x, {}), series.get(pair.y, {})
    out = []
    for d in sorted(xs):
        yd = (date_cls.fromisoformat(d) + timedelta(days=pair.lag)).isoformat()
        if yd in ys:
            out.append((d, xs[d], ys[yd]))
    return out


# ── V2 · Statistiques (étape 3) ───────────────────────────────────────────────
# Sans scipy (absent des dépendances Vercel) : rangs moyens, t de Student via la bêta incomplète.

def _ranks(values: list[float]) -> list[float]:
    order = sorted(range(len(values)), key=lambda i: values[i])
    ranks = [0.0] * len(values)
    i = 0
    while i < len(order):
        j = i
        while j + 1 < len(order) and values[order[j + 1]] == values[order[i]]:
            j += 1
        for k in range(i, j + 1):
            ranks[order[k]] = (i + j) / 2 + 1      # ex æquo : rang moyen
        i = j + 1
    return ranks


def spearman(xs: list[float], ys: list[float]) -> float | None:
    """rho de Spearman (Pearson sur les rangs) ; None si une série est constante."""
    if len(xs) < 3:
        return None
    rx, ry = _ranks(xs), _ranks(ys)
    n = len(rx)
    mx, my = sum(rx) / n, sum(ry) / n
    sxy = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    sxx = sum((a - mx) ** 2 for a in rx)
    syy = sum((b - my) ** 2 for b in ry)
    if sxx == 0 or syy == 0:
        return None
    return sxy / math.sqrt(sxx * syy)


def _betacf(a: float, b: float, x: float) -> float:
    """Fraction continue de la bêta incomplète (Numerical Recipes)."""
    qab, qap, qam = a + b, a + 1.0, a - 1.0
    c, d = 1.0, 1.0 - qab * x / qap
    d = 1.0 / (d if abs(d) > 1e-300 else 1e-300)
    h = d
    for m in range(1, 300):
        m2 = 2 * m
        aa = m * (b - m) * x / ((qam + m2) * (a + m2))
        d = 1.0 + aa * d; d = 1.0 / (d if abs(d) > 1e-300 else 1e-300)
        c = 1.0 + aa / c; c = c if abs(c) > 1e-300 else 1e-300
        h *= d * c
        aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
        d = 1.0 + aa * d; d = 1.0 / (d if abs(d) > 1e-300 else 1e-300)
        c = 1.0 + aa / c; c = c if abs(c) > 1e-300 else 1e-300
        delta = d * c
        h *= delta
        if abs(delta - 1.0) < 1e-12:
            break
    return h


def _betai(a: float, b: float, x: float) -> float:
    if x <= 0.0:
        return 0.0
    if x >= 1.0:
        return 1.0
    bt = math.exp(math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b) + a * math.log(x) + b * math.log(1.0 - x))
    if x < (a + 1.0) / (a + b + 2.0):
        return bt * _betacf(a, b, x) / a
    return 1.0 - bt * _betacf(b, a, 1.0 - x) / b


def spearman_p(rho: float, n: int) -> float:
    """p bilatéral : t = rho·√((n−2)/(1−rho²)), loi de Student à n−2 ddl."""
    if abs(rho) >= 1.0:
        return 0.0
    df = n - 2
    t2 = rho * rho * df / (1.0 - rho * rho)
    return _betai(df / 2.0, 0.5, df / (df + t2))


def benjamini_hochberg(ps: list[float]) -> list[float]:
    """q-values de Benjamini-Hochberg, dans l'ordre des p reçus."""
    m = len(ps)
    order = sorted(range(m), key=lambda i: ps[i])
    qs = [0.0] * m
    running = 1.0
    for rank in range(m, 0, -1):
        i = order[rank - 1]
        running = min(running, ps[i] * m / rank)
        qs[i] = running
    return qs


STABILITY_MIN_RHO = 0.1


def stability(points: list[tuple[str, float, float]]) -> dict:
    """Même signe sur la 1re et la 2e moitié chronologique, |rho| ≥ 0,1 dans chacune."""
    half = len(points) // 2
    first, second = points[:half], points[half:]
    r1 = spearman([p[1] for p in first], [p[2] for p in first])
    r2 = spearman([p[1] for p in second], [p[2] for p in second])
    stable = (r1 is not None and r2 is not None and abs(r1) >= STABILITY_MIN_RHO
              and abs(r2) >= STABILITY_MIN_RHO and (r1 > 0) == (r2 > 0))
    return {"stable": stable,
            "rho_first_half": round(r1, 3) if r1 is not None else None,
            "rho_second_half": round(r2, 3) if r2 is not None else None}


GROUP_MIN_N = 5


# Pas d'arrondi du seuil médian par unité : un seuil lisible (« sous 80 bpm », « sous 2 400 kcal »).
THRESHOLD_STEP = {"h": 0.25, "bpm": 1, "ms": 1, "kcal": 100, "pas": 500, "lbs": 1000, "g": 5, "/10": 0.5}


def readable_threshold(v: float, unit: str | None) -> float:
    step = THRESHOLD_STEP.get(unit or "", 1)
    return round(round(v / step) * step, 2)


def compare_groups(points: list[tuple[str, float, float]], threshold: float | None,
                   unit: str | None = None) -> dict | None:
    """Résultat moyen sous / au-dessus du seuil de la paire (ou de la médiane personnelle, arrondie
    à une valeur lisible pour l'unité du prédicteur ; les groupes sont faits avec ce seuil arrondi)."""
    xs = [p[1] for p in points]
    if threshold is not None:
        cut, source = threshold, "pair"
    else:
        cut, source = readable_threshold(statistics.median(xs), unit), "median"
    low = [p[2] for p in points if p[1] < cut]
    high = [p[2] for p in points if p[1] >= cut]
    if len(low) < GROUP_MIN_N or len(high) < GROUP_MIN_N:
        return None
    lm, hm = statistics.fmean(low), statistics.fmean(high)
    diff = hm - lm
    return {"threshold": cut, "threshold_source": source,
            "low_mean": lm, "low_n": len(low), "high_mean": hm, "high_n": len(high),
            "diff": diff, "diff_pct": (diff / lm * 100.0) if lm else None}


# ── V2 · Classement (étape 4) ─────────────────────────────────────────────────
MIN_N_V2        = 20     # jours communs minimum, sinon la paire n'est pas évaluée
CONFIRM_MIN_N   = 31     # n de 20 à 30 : au mieux une piste
Q_MAX           = 0.10
P_PISTE         = 0.05


def magnitude(rho: float) -> str:
    a = abs(rho)
    if a < 0.1:
        return "négligeable"
    if a < 0.3:
        return "faible"
    if a <= 0.5:
        return "modérée"
    return "forte"


def _practical(pair: Pair, groups: dict | None) -> bool:
    if groups is None:
        return False
    if pair.min_diff_pct:
        return groups["diff_pct"] is not None and abs(groups["diff_pct"]) >= pair.min_diff
    return abs(groups["diff"]) >= pair.min_diff


def evaluate(series: dict[str, dict[str, float]], catalogue: tuple[Pair, ...] = CATALOGUE) -> list[dict]:
    """Toutes les paires évaluées (n ≥ 20), avec q de Benjamini-Hochberg sur l'ensemble et classe.

    confirmée : q ≤ 0,10 ET stable ET écart ≥ écart pratique minimal ET n ≥ 31 ;
    piste     : p ≤ 0,05 (non corrigé) ET écart pratique atteint, sans remplir toutes les conditions
                de confirmée (q, stabilité ou n de 20 à 30) ;
    sinon     : non affichée (classe None).
    """
    rows = []
    for pair in catalogue:
        pts = paired(series, pair)
        if len(pts) < MIN_N_V2:
            continue
        rho = spearman([p[1] for p in pts], [p[2] for p in pts])
        if rho is None:
            continue
        groups = compare_groups(pts, pair.threshold, VARIABLES.get(pair.x, ("", ""))[1])
        rows.append({"pair": pair, "points": pts, "n": len(pts), "rho": rho, "p": spearman_p(rho, len(pts)),
                     **stability(pts), "groups": groups, "practical": _practical(pair, groups)})
    for row, q in zip(rows, benjamini_hochberg([r["p"] for r in rows])):
        row["q"] = q
        confirmed = (q <= Q_MAX and row["stable"] and row["practical"] and row["n"] >= CONFIRM_MIN_N)
        piste = row["p"] <= P_PISTE and row["practical"]   # écart pratique requis (implique des groupes)
        row["class"] = "confirmed" if confirmed else ("piste" if piste else None)
        row["magnitude"] = magnitude(row["rho"])   # jamais une variable de la 1re boucle
    return rows


# ── V2 · Phrases (étape 5) — constat, jamais de causalité affirmée ─────────────
_ADJ = {"m": ("plus élevé", "plus bas"), "f": ("plus élevée", "plus basse"),
        "mp": ("plus élevés", "plus bas"), "fp": ("plus élevées", "plus basses")}


def _fr_number(v: float) -> str:
    if abs(v) >= 100:
        return f"{round(v):,}".replace(",", " ")
    return f"{v:.1f}".replace(".", ",")


def fmt_value(v: float, unit: str) -> str:
    """6.83 h → « 6 h 50 » ; 8.6 /10 → « 8,6 » ; 52.3 ms → « 52,3 ms » ; 8000 pas → « 8 000 pas »."""
    if unit == "h":
        h, m = divmod(round(v * 60), 60)
        return f"{h} h {m:02d}"
    if unit in ("/10", "/100"):
        return _fr_number(v)
    return f"{_fr_number(v)} {unit}"


def fmt_threshold(v: float, unit: str) -> str:
    if unit == "h":
        return fmt_value(v, unit)
    n = _fr_number(v)
    n = n[:-2] if n.endswith(",0") else n                     # seuil entier : « 6/10 », « 80 bpm »
    return f"{n}{unit}" if unit in ("/10", "/100") else f"{n} {unit}"


def group_labels(pair: Pair, threshold: float) -> tuple[str, str]:
    t = fmt_threshold(threshold, VARIABLES[pair.x][1])
    return f"moins de {t}", f"{t} et plus"


def sentence(pair: Pair, groups: dict, piste: bool = False) -> str:
    """« Quand tu dors moins de 6 h 30, ton RPE est plus élevé : 8,6 contre 8,0. »
    Piste (lot 6d) : jamais affirmée — « Quand …, ton RPE semble plus élevé : … À confirmer. » (lot 6i : sans préfixe,
    la section « Pistes à surveiller » le dit déjà)."""
    _, xunit, _, low_phrase, _, _ = VARIABLES[pair.x]
    _, yunit, _, _, noun, agree = VARIABLES[pair.y]
    low, high = groups["low_mean"], groups["high_mean"]
    timing = "" if pair.lag == 0 else (" la nuit suivante" if pair.y == "sleep_hours" else " le lendemain")
    plural = agree.endswith("p")
    verb = ("semblent" if plural else "semble") if piste else ("sont" if plural else "est")
    if fmt_value(low, yunit) == fmt_value(high, yunit):
        comp = "comparable" + ("s" if agree.endswith("p") else "")
    else:
        comp = _ADJ[agree][0] if low > high else _ADJ[agree][1]
    cond = low_phrase.format(t=fmt_threshold(groups["threshold"], xunit))
    body = f"{noun}{timing} {verb} {comp} : {fmt_value(low, yunit)} contre {fmt_value(high, yunit)}."
    return f"Quand {cond}, {body}" + (" À confirmer." if piste else "")


# ── V2 · Endpoint (étape 6) ───────────────────────────────────────────────────
_CACHE: dict = {}

# V3 (lot 6d) : textes de l'écran Corrélations, tous rédigés ici (l'app n'ajoute aucun mot).
SCHEMA = 3
# Filtres de l'écran. « activité » et « santé mentale » n'ont pas de filtre : la paire apparaît
# sous son autre domaine, sinon seulement sous « Toutes ».
FILTERS = (("sommeil", "Sommeil"), ("récupération", "Récupération"),
           ("entraînement", "Entraînement"), ("nutrition", "Nutrition"))
SECTIONS = (
    {"class": "confirmed", "title": "Confirmées",
     "empty_text": "Aucune corrélation confirmée pour l'instant."},
    {"class": "piste", "title": "Pistes à surveiller",
     "empty_text": "Aucune piste pour l'instant."},
)
HOW_TO_READ = {
    "title": "Comment lire ces résultats",
    "lines": [
        "Confirmée : au moins 31 jours, un résultat stable sur les deux moitiés de la période et "
        "un écart assez grand pour compter.",
        "Piste : un écart apparaît, mais tous les tests ne sont pas encore passés. "
        "Une piste ne sert jamais à un conseil.",
        "Les barres comparent la moyenne du résultat dans les deux groupes de jours.",
        f"C'est un constat sur tes {WINDOW_DAYS_V2} derniers jours, pas une cause.",
        "Les jours de nutrition estimés ne comptent pas.",
    ],
}


def filter_domains(domains) -> list[str]:
    keys = {k for k, _ in FILTERS}
    return [d for d in domains if d in keys]


def meta_text(n: int, mag: str) -> str:
    return f"{n} jours · corrélation {mag}"


def _public(row: dict) -> dict:
    pair, g = row["pair"], row["groups"]
    xl, xu = VARIABLES[pair.x][0], VARIABLES[pair.x][1]
    yl, yu = VARIABLES[pair.y][0], VARIABLES[pair.y][1]
    low_label, high_label = group_labels(pair, g["threshold"])
    return {
        "id":          pair.id,
        "domains":     list(pair.domains),
        "filter_domains": filter_domains(pair.domains),
        "meta_text":   meta_text(row["n"], row["magnitude"]),
        "indicators":  [pair.x, pair.y],
        "predictor":   {"key": pair.x, "label": xl, "unit": xu},
        "outcome":     {"key": pair.y, "label": yl, "unit": yu},
        "lag":         pair.lag,
        "sentence":    sentence(pair, g, piste=row["class"] == "piste"),
        "groups": {
            "threshold":        round(g["threshold"], 2),
            "threshold_source": g["threshold_source"],
            "unit":             yu,
            "low":  {"label": low_label,  "mean": round(g["low_mean"], 2),  "n": g["low_n"],
                     "value_text": fmt_value(g["low_mean"], yu)},
            "high": {"label": high_label, "mean": round(g["high_mean"], 2), "n": g["high_n"],
                     "value_text": fmt_value(g["high_mean"], yu)},
            "diff":     round(g["diff"], 2),
            "diff_pct": round(g["diff_pct"], 1) if g["diff_pct"] is not None else None,
        },
        "n":               row["n"],
        "rho":             round(row["rho"], 3),
        "p":               round(row["p"], 4),
        "q":               round(row["q"], 4),
        "stable":          row["stable"],
        "rho_first_half":  row["rho_first_half"],
        "rho_second_half": row["rho_second_half"],
        "class":           row["class"],
        "magnitude":       row["magnitude"],
    }


def get_correlations(refresh: bool = False) -> dict:
    """Corrélations affichables (confirmées puis pistes). Cache par jour (par instance) ;
    refresh=True recalcule. Lecture stricte : une erreur base remonte à la route."""
    today = _today_mtl()
    if not refresh and _CACHE.get("date") == today:
        return _CACHE["data"]
    rows = evaluate(load_series(today))
    shown = sorted((r for r in rows if r["class"]),
                   key=lambda r: (r["class"] != "confirmed", -abs(r["rho"])))
    public = [_public(r) for r in shown]
    data = {
        "schema":          SCHEMA,
        "date":            today,
        "computed_at":     datetime.now(timezone.utc).isoformat(),
        "window_days":     WINDOW_DAYS_V2,
        "catalogue_size":  len(CATALOGUE),
        "evaluated_pairs": len(rows),
        "confirmed_count": sum(r["class"] == "confirmed" for r in rows),
        "piste_count":     sum(r["class"] == "piste" for r in rows),
        "correlations":    public,
        "filters":         [{"key": None, "label": "Toutes", "count": len(public)}]
                           + [{"key": k, "label": label, "count": sum(k in c["filter_domains"] for c in public)}
                              for k, label in FILTERS],
        "sections":        [dict(sec) for sec in SECTIONS],
        "how_to_read":     {"title": HOW_TO_READ["title"], "lines": list(HOW_TO_READ["lines"])},
    }
    _CACHE.update(date=today, data=data)
    return data
