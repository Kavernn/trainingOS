"""health_advice.py — conseils du jour (chantier Santé, lot 4). Au plus 3, triés par priorité.

Un conseil ne se déclenche QUE sur :
  - un indicateur hors de ta normale (personal_normals) ou une série de jours sous la normale ;
  - un apport d'hier sous la cible serveur (nutrition.resolve_daily_target, même source que le
    bilan énergétique). Un jour estimé compte, avec « (estimé) » dans le texte.
Les données manquantes ne sont pas des conseils : champ missing_data, hors plafond.
« Chez toi » ne cite qu'une corrélation class == "confirmed" (jamais une piste) ; zéro confirmée
= conseils sur les normales seules. Pas de diagnostic, pas de vocabulaire médical, pas de
supplément. Pas de conseil sur un cumul du jour en cours (pas, énergie active : aucune règle).
Règles d'entraînement (séries HRV/readiness, FC repos, fatigue, énergie) : seulement si une
séance est prévue aujourd'hui (planner.sessions_for_date). Un indicateur = un conseil au plus ;
HRV/readiness forment une famille (la plus longue série l'emporte), sommeil durée/qualité aussi
(le plus grand écart relatif l'emporte).
"""
from __future__ import annotations

import logging
import math
from datetime import date as date_cls, timedelta

import db
import personal_normals as pn
from utils import _today_mtl

logger = logging.getLogger("trainingos.health_advice")

MAX_ADVICE = 3
PROTEIN_MIN_RATIO, CALORIES_MIN_RATIO = 0.90, 0.85
STREAK_LOOKBACK = 14

# Indicateur personal_normals → variable du moteur de corrélations (prédicteur « chez toi »).
_CORR_VAR = {"energy_pre": "energy_morning", "sleep_hours": "sleep_hours", "sleep_quality": "sleep_quality",
             "hrv": "hrv", "resting_hr": "resting_hr", "fatigue_perceived": "fatigue_perceived"}
_LABEL = {"hrv": "Ta HRV", "readiness": "Ta readiness"}


# ── Formats ───────────────────────────────────────────────────────────────────
def _num(v: float) -> str:
    s = f"{v:.1f}".replace(".", ",") if abs(v) < 100 else f"{round(v):,}".replace(",", " ")
    return s[:-2] if s.endswith(",0") else s


def _fmt(v: float, unit: str) -> str:
    if unit == "h":
        h, m = divmod(round(v * 60), 60)
        return f"{h} h {m:02d}"
    return f"{_num(v)}{unit}" if unit.startswith("/") else f"{_num(v)} {unit}".rstrip()


def _p(v: float, unit: str, step: float) -> str:
    """v déjà sur la grille `step` : entier (ou 1 décimale si step < 1) ; heures à la minute."""
    if unit == "h":
        return _fmt(v, unit)
    n = f"{v:.0f}" if step >= 1 else f"{v:.1f}".replace(".", ",")
    n = f"{int(n):,}".replace(",", "\u202f") if step >= 1 and abs(v) >= 1000 else n
    return f"{n}{unit}" if unit.startswith("/") else f"{n} {unit}".rstrip()


def value_and_band(value: float, normal: dict, unit: str, direction: str | None) -> tuple[str, str]:
    """Bande arrondie VERS L'INTÉRIEUR (basse ↑, haute ↓) à la précision de l'indicateur (entier ;
    sommeil à la minute) ; valeur arrondie VERS L'EXTÉRIEUR (sous → ↓, au-dessus → ↑). Une valeur
    hors bande ne paraît donc jamais dedans (« 33 » contre « 33,2 », « 6 » contre « 5,9 »).
    Bande trop étroite pour la précision (basse > haute) → une décimale de plus."""
    v, lo, hi, step = displayed_numbers(value, normal, unit, direction)
    if unit == "h":
        band = f"{_p(lo, unit, step)} – {_p(hi, unit, step)}"          # « 5 h 34 – 8 h 10 »
    else:
        band = f"{_p(lo, '', step)}–{_p(hi, unit, step)}"              # « 34–70 ms », « 2–5/10 »
    return _p(v, unit, step), band


def displayed_numbers(value: float, normal: dict, unit: str, direction: str | None) -> tuple[float, float, float, float]:
    """(valeur, basse, haute, pas) tels qu'affichés par value_and_band (lot 6e : un écart calculé
    sur ces nombres colle toujours au texte)."""
    step = {"h": 1 / 60, "°C": 0.1}.get(unit, 1.0)
    if direction is None:
        # Valeur DANS la normale : bande vers l'extérieur, valeur au plus proche → jamais
        # affichée hors de la bande (miroir de la règle hors normale).
        lo = math.floor(normal["low"] / step + 1e-9) * step
        hi = math.ceil(normal["high"] / step - 1e-9) * step
        v = round(value / step) * step
    else:
        for _ in range(2):
            lo = math.ceil(normal["low"] / step - 1e-9) * step
            hi = math.floor(normal["high"] / step + 1e-9) * step
            if lo <= hi:
                break
            step /= 10
        rnd = math.floor if direction == "below" else math.ceil
        v = rnd(value / step + (1e-9 if direction == "below" else -1e-9)) * step
    return v, lo, hi, step


def pct_truncated(value: float, target: float) -> int:
    """Pourcentage TRONQUÉ (84,99 → 84) : jamais affiché au seuil quand il est sous le seuil."""
    return math.floor(value * 100 / target + 1e-9)


def _prev(d: str, n: int = 1) -> str:
    return (date_cls.fromisoformat(d) - timedelta(days=n)).isoformat()


# ── Calculs ───────────────────────────────────────────────────────────────────
def _by_date(rows: list[dict], key: str, col: str | None = None) -> dict[str, float]:
    out = {}
    for row in rows:
        d = str(row.get("date") or "")[:10]
        v = pn._valid(key, row.get(col or key))
        if d and v is not None:
            out[d] = v
    return out


def streak_below(by_date: dict[str, float], today: str) -> int:
    """Jours consécutifs sous la normale se terminant AUJOURD'HUI (normale de chaque jour =
    ses 30 jours précédents). Valeur du jour absente → 0 (pas de série en cours)."""
    n, d = 0, today
    while n < STREAK_LOOKBACK and pn.indicator("x", d, by_date, today)["status"] == "below":
        n, d = n + 1, _prev(d)
    return n


def _chez_toi(indicator_key: str, value: float, direction: str, correlations: list[dict]) -> list[dict]:
    """Corrélations CONFIRMÉES dont le prédicteur est l'indicateur, valeur du jour du côté
    défavorable du seuil. Une piste n'est jamais retenue."""
    var = _CORR_VAR.get(indicator_key)
    out = []
    for c in correlations or []:
        if c.get("class") != "confirmed" or c.get("predictor", {}).get("key") != var:
            continue
        t = c["groups"]["threshold"]
        if (value < t) if direction == "below" else (value >= t):
            out.append(c)
    return out


def _advice(rule_id, priority, indicator, title, why, sources, value=None, normal=None, **extra) -> dict:
    return {"rule_id": rule_id, "priority": priority, "indicator": indicator, "title": title,
            "why": why, "sources": sources, "value": value, "normal": normal, **extra}


def _with_chez_toi(adv: dict, direction: str, correlations: list[dict]) -> dict:
    confirmed = _chez_toi(adv["indicator"], adv["value"], direction, correlations)
    if confirmed:
        s = confirmed[0]["sentence"]
        adv["why"] += " Chez toi, " + s[0].lower() + s[1:]
        adv["sources"] = adv["sources"] + ["corrélation confirmée"]
        adv["correlation_ids"] = [c["id"] for c in confirmed]
    return adv


def compute_advice(today: str, recovery: list[dict], readiness: list[dict], nutrition_days: list[dict],
                   training_today: bool, nutrition_target: dict | None,
                   correlations: list[dict] | None) -> dict:
    """Calcul pur (testable). nutrition_target = cible d'HIER {calories, proteines} ou None si
    indisponible ; correlations = liste V2 ou None si illisible."""
    yesterday = _prev(today)
    normals = {i["key"]: i for i in pn.compute_normals(today, recovery, nutrition_days, today=today)["indicators"]}
    corr = correlations or []
    candidates: list[dict] = []
    missing: list[str] = []

    # 1-2 · Famille HRV / readiness (entraînement) : la plus longue série l'emporte.
    if training_today:
        series = {"hrv": _by_date(recovery, "hrv"), "readiness": _by_date(readiness, "readiness", "score")}
        streaks = {k: streak_below(v, today) for k, v in series.items()}
        key = max(streaks, key=lambda k: (streaks[k], k == "hrv"))
        n = streaks[key]
        if n >= 2:
            unit = "ms" if key == "hrv" else ""
            normal = pn.indicator(key, today, series[key], today)["normal"]
            value = series[key][today]
            vtxt, btxt = value_and_band(value, normal, unit, "below")
            base = f"{_LABEL[key]} est sous ta normale depuis {n} jours ({vtxt} aujourd'hui ; normale {btxt})."
            if n >= 3:
                candidates.append(_advice("recovery_streak_3", 1, key, "Allège ton volume de 20 % aujourd'hui",
                                          base + " Une décharge reste ta décision.", ["normale"],
                                          value, normal, streak_days=n))
            else:
                candidates.append(_advice("recovery_streak_2", 2, key, "Garde 1 à 2 reps en réserve",
                                          base, ["normale"], value, normal, streak_days=n))

    # 3/7 · Famille sommeil : un seul conseil, le plus grand écart relatif à la moyenne.
    sleep = []
    for key, label in (("sleep_hours", None), ("sleep_quality", "Qualité de sommeil")):
        ind = normals[key]
        if ind["status"] == "below":
            gap = (ind["normal"]["mean"] - ind["value"]) / ind["normal"]["mean"]
            vtxt, btxt = value_and_band(ind["value"], ind["normal"], ind["unit"], "below")
            why = (f"Tu as dormi {vtxt}" if label is None else f"{label} {vtxt}") + f", sous ta normale ({btxt})."
            sleep.append((gap, _advice("sleep_short" if label is None else "sleep_quality_low", 3, key,
                                       "Vise 30 min de plus au lit ce soir", why, ["normale"],
                                       ind["value"], ind["normal"])))
    if sleep:
        candidates.append(_with_chez_toi(max(sleep, key=lambda s: s[0])[1], "below", corr))

    # 4-6 · Entraînement : FC repos haute, fatigue haute, énergie basse.
    if training_today:
        for key, direction, rule_id, prio, title, label in (
            ("resting_hr", "above", "resting_hr_high", 4,
             "Allonge ton échauffement, puis juge tes 2 premières séries", "Ta FC repos est à"),
            ("fatigue_perceived", "above", "fatigue_high", 5,
             "Retire 1 série par exercice si les premières séries sont lourdes", "Fatigue perçue"),
            ("energy_pre", "below", "energy_low", 6,
             "Vise tes charges habituelles, accepte moins de volume", "Énergie du matin"),
        ):
            ind = normals[key]
            if ind["status"] != direction:
                continue
            side = "au-dessus de" if direction == "above" else "sous"
            vtxt, btxt = value_and_band(ind["value"], ind["normal"], ind["unit"], direction)
            why = f"{label} {vtxt}, {side} ta normale ({btxt})."
            candidates.append(_with_chez_toi(_advice(rule_id, prio, key, title, why, ["normale"],
                                                     ind["value"], ind["normal"]), direction, corr))

    # 8-9 · Nutrition d'hier vs CIBLE serveur. Jour sans repas = donnée manquante, jamais 0.
    day = next((d for d in nutrition_days if str(d.get("date"))[:10] == yesterday), None)
    if day is None:
        missing.append("meals_yesterday")
    elif nutrition_target is None:
        missing.append("nutrition_target")
    else:
        for key, ratio, rule_id, prio, title, unit, noun in (
            ("proteines", PROTEIN_MIN_RATIO, "protein_low_yesterday", 8,
             "Vise ta cible de protéines aujourd'hui", "g", " de protéines"),
            ("calories", CALORIES_MIN_RATIO, "calories_low_yesterday", 9,
             "Couvre ta cible de calories aujourd'hui", "kcal", ""),
        ):
            target, value = float(nutrition_target[key]), float(day.get(key) or 0)
            if value < ratio * target:
                # Jour estimé (lot 6b) : compte dans les conseils, toujours dit comme tel.
                est = " (estimé)" if day.get("estimated") else ""
                why = (f"Hier : {_fmt(value, unit)}{noun}{est}, soit {pct_truncated(value, target)} % "
                       f"de ta cible ({_fmt(target, unit)}).")
                candidates.append(_advice(rule_id, prio, key, title, why, ["cible"], value, None,
                                          target=round(target, 1), estimated=bool(day.get("estimated"))))

    # Check-in du matin absent aujourd'hui.
    today_row = next((r for r in recovery if str(r.get("date"))[:10] == today), {})
    if today_row.get("energy_pre") is None and today_row.get("fatigue_perceived") is None:
        missing.append("checkin_today")

    candidates.sort(key=lambda a: a["priority"])
    return {
        "date":                      today,
        "training_today":            training_today,
        "advice":                    candidates[:MAX_ADVICE],
        "missing_data":              missing,
        "correlations_available":    correlations is not None,
        "indicators_without_normal": sorted(k for k, i in normals.items() if i["reason"] == "insufficient_history"),
    }


def get_advice() -> dict:
    """Lectures strictes : une erreur base remonte (route → 503), jamais de conseil inventé."""
    from correlations import _strict_rows
    from planner import load_program, day_kind
    today = _today_mtl()
    yesterday = _prev(today)
    recovery = db.get_recovery_logs(limit=pn.WINDOW_DAYS + STREAK_LOOKBACK + 5, strict=True)
    nutrition = db.get_nutrition_daily_full(days=pn.WINDOW_DAYS + 2, strict=True)
    readiness = _strict_rows("readiness_daily", "date, score", _prev(today, pn.WINDOW_DAYS + STREAK_LOOKBACK + 1))
    program = load_program()
    if not program:
        raise RuntimeError("Programme actif indisponible")
    training_today = day_kind(today, program)["is_training_day"]

    nutrition_target = None
    if any(str(d.get("date"))[:10] == yesterday for d in nutrition):
        from nutrition import resolve_daily_target
        try:
            nutrition_target = resolve_daily_target(yesterday)
        except ValueError as e:   # cible non configurée / historique TDEE < 7 j : état explicite
            logger.warning("health_advice : cible nutrition d'hier indisponible : %s", e)

    try:
        from correlations import get_correlations
        correlations = get_correlations()["correlations"]
    except Exception as e:        # conseils sur les normales seules, état exposé (correlations_available)
        logger.warning("health_advice : corrélations illisibles : %s", e)
        correlations = None

    return compute_advice(today, recovery, readiness, nutrition, training_today, nutrition_target, correlations)
