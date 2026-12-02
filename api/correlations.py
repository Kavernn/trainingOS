"""
Cross-Correlation Insights — api/correlations.py

Charge les données en une seule passe par source, construit un index
par date, calcule Pearson r pour 11 paires de métriques, et retourne
uniquement les corrélations significatives (|r| >= 0.35, n >= 20).

Paires analysées :
  sleep_hours    → rpe (même jour)
  sleep_quality  → rpe (même jour)
  hrv            → rpe (même jour)
  hrv            → session_volume (même jour)
  mood_score     → rpe (même jour)
  soreness       → rpe (même jour)
  protein        → soreness (J+1)
  resting_hr     → rpe (même jour)   [fatigue → perf]
  sleep_hours    → hrv (même jour)   [récup nocturne → HRV]
  resting_hr     → hrv (même jour)   [signal surmenage]
  active_energy  → soreness (J+1)    [dépense → courbatures]

Datation : sommeil, HRV et FC repos datés J décrivent la nuit qui finit le matin de J
(et la mesure de ce matin) → décalage 0 vers la séance de J.
"""

from __future__ import annotations

import math
import statistics
from datetime import date as date_cls, timedelta
from typing import Optional

import db
from utils import _today_mtl

# ── Catalogue des paires ──────────────────────────────────────────────────────
# (id, label, x_key, y_key, lag_days, sf_icon, color)
_PAIRS = [
    ("sleep_rpe",    "Sommeil → Performance",       "sleep_hours",   "rpe",            0, "moon.zzz.fill",          "blue"),
    ("sleep_q_rpe",  "Qualité Sommeil → RPE",       "sleep_quality", "rpe",            0, "bed.double.fill",        "indigo"),
    ("hrv_rpe",      "HRV → Performance",           "hrv",           "rpe",            0, "waveform.path.ecg",      "green"),
    ("hrv_volume",   "HRV → Volume",                "hrv",           "session_volume", 0, "waveform.path.ecg",      "teal"),
    ("mood_rpe",     "Humeur → Performance",        "mood_score",    "rpe",            0, "face.smiling",           "yellow"),
    ("soreness_rpe", "Courbatures → RPE",           "soreness",      "rpe",            0, "bolt.heart.fill",        "orange"),
    ("protein_sore", "Protéines → Récupération",    "protein",       "soreness",       1, "fork.knife",             "purple"),
    ("rhr_rpe",      "FC Repos → Performance",      "resting_hr",    "rpe",            0, "heart.fill",             "red"),
    ("sleep_hrv",      "Sommeil → HRV",                "sleep_hours",   "hrv",            0, "waveform.path.ecg",      "cyan"),
    ("rhr_hrv",        "FC Repos ↔ HRV",               "resting_hr",    "hrv",            0, "heart.text.square.fill", "pink"),
    ("energy_sore",    "Énergie Active → Courbatures", "active_energy", "soreness",       1, "flame.fill",             "orange"),
    # Nouvelles corrélations — données déjà collectées
    # (paires workout_sessions.energy_pre retirées : défaut 3 avant le 29 nov., jamais chargé ici)
    ("pss_rpe",        "Stress PSS → Performance",     "pss_score",     "rpe",            3, "brain.head.profile",     "purple"),
    ("mood_volume",    "Humeur → Volume séance",        "mood_score",    "session_volume", 0, "face.smiling.fill",      "teal"),
    ("soreness_vol",   "Courbatures → Volume (seuil)", "soreness",      "session_volume", 0, "bolt.heart.fill",        "red"),
    ("sleep_volume",   "Sommeil → Volume séance",      "sleep_hours",   "session_volume", 0, "moon.fill",              "indigo"),
    # Spirit pillar
    ("meditate_rpe",          "Méditation → Performance",        "meditation_done", "rpe",            0, "brain.head.profile", "teal"),
    ("breathwork_volume",     "Breathwork → Volume séance",      "breathwork_done", "session_volume", 0, "wind",               "cyan"),
    ("breathwork_pss",        "Breathwork → Stress PSS (3j)",    "breathwork_done", "pss_score",      3, "wind",               "mint"),
    ("meditate_sore",         "Méditation → Récupération (J+1)", "meditation_done", "soreness",       1, "moon.zzz.fill",      "indigo"),
    # War Room pillar (only produces signal if user logs battles)
    ("war_reset_rpe",         "Reset → RPE lendemain",           "is_reset_day",    "rpe",            1, "flame.fill",         "red"),
    ("war_reset_breathwork",  "Reset → Breathwork (même jour)",  "is_reset_day",    "breathwork_done",0, "flame.fill",         "orange"),
]

MIN_R = 0.35   # seuil de signification
MIN_N = 20     # jours communs minimum par paire


# ── Chargement des données (4 lectures relationnelles) ─────────────────────────

def _load_by_date(days: int) -> dict[str, dict]:
    today = date_cls.fromisoformat(_today_mtl())
    date_range = {
        (today - timedelta(days=i)).isoformat()
        for i in range(days)
    }

    by_date: dict[str, dict] = {d: {} for d in date_range}

    # recovery_logs
    for entry in db.get_recovery_logs(limit=days + 10):
        d = entry.get("date")
        if d not in by_date:
            continue
        for key in ("sleep_hours", "sleep_quality", "hrv", "soreness", "resting_hr", "active_energy"):
            val = entry.get(key)
            if val is not None:
                by_date[d][key] = val

    # workout_sessions + v_session_volume
    for d, sess in db.get_sessions_for_correlations(days=days).items():
        if d not in by_date:
            continue
        for key in ("rpe", "session_volume"):
            val = sess.get(key)
            if val is not None:
                by_date[d][key] = val

    # nutrition_entries → sum protein par date
    if db._client:
        cutoff = (today - timedelta(days=days)).isoformat()
        try:
            resp = db._client.table("nutrition_entries").select("date, proteines").gte("date", cutoff).execute()
            for row in (resp.data or []):
                d = row.get("date")
                if d not in by_date:
                    continue
                protein = float(row.get("proteines") or 0)
                if protein > 0:
                    by_date[d]["protein"] = round(by_date[d].get("protein", 0) + protein, 1)
        except Exception:
            pass

    # mood_logs
    for entry in db.get_mood_logs(days=days):
        d = entry.get("date")
        if d not in by_date:
            continue
        score = entry.get("score")
        if score is not None:
            by_date[d]["mood_score"] = score

    # pss_records → daily stress score
    for entry in db.get_pss_records(limit=days + 10):
        d = str(entry.get("date") or entry.get("created_at") or "")[:10]
        if d not in by_date:
            continue
        score = entry.get("pss_score") or entry.get("score")
        if score is not None:
            by_date[d]["pss_score"] = float(score)

    # Spirit — breathwork_done and meditation_done (binary 0/1 per calendar day)
    # Fill zeros first so "no session" is explicitly 0, not missing
    for d in by_date:
        by_date[d]["breathwork_done"] = 0.0
        by_date[d]["meditation_done"] = 0.0
        by_date[d]["is_reset_day"]    = 0.0
    if db._client:
        cutoff_spirit = (today - timedelta(days=days + 5)).isoformat()
        try:
            resp = db._client.table("breathwork_sessions").select("started_at").gte("started_at", cutoff_spirit + "T00:00:00").execute()
            for row in (resp.data or []):
                d = str(row.get("started_at") or "")[:10]
                if d in by_date:
                    by_date[d]["breathwork_done"] = 1.0
        except Exception:
            pass
        try:
            resp = db._client.table("meditation_sessions").select("started_at").gte("started_at", cutoff_spirit + "T00:00:00").eq("completed", True).execute()
            for row in (resp.data or []):
                d = str(row.get("started_at") or "")[:10]
                if d in by_date:
                    by_date[d]["meditation_done"] = 1.0
        except Exception:
            pass
        try:
            resp = db._client.table("war_room_battles").select("date, status").gte("date", cutoff_spirit).execute()
            for row in (resp.data or []):
                d = str(row.get("date") or "")[:10]
                if d in by_date and row.get("status") == "lost":
                    by_date[d]["is_reset_day"] = 1.0
        except Exception:
            pass

    return by_date


# ── Statistiques ──────────────────────────────────────────────────────────────

def _pearson(xs: list[float], ys: list[float]) -> Optional[float]:
    n = len(xs)
    if n < MIN_N:
        return None
    mx = sum(xs) / n
    my = sum(ys) / n
    num   = sum((x - mx) * (y - my) for x, y in zip(xs, ys))
    den_x = math.sqrt(sum((x - mx) ** 2 for x in xs))
    den_y = math.sqrt(sum((y - my) ** 2 for y in ys))
    if den_x < 1e-9 or den_y < 1e-9:
        return None
    return round(num / (den_x * den_y), 3)


def _extract_pairs(
    by_date: dict[str, dict],
    x_key: str,
    y_key: str,
    lag: int = 0,
) -> tuple[list[float], list[float]]:
    xs, ys = [], []
    for d in sorted(by_date):
        x_val = by_date[d].get(x_key)
        if x_val is None:
            continue
        if lag == 0:
            y_val = by_date[d].get(y_key)
        else:
            try:
                future = (date_cls.fromisoformat(d) + timedelta(days=lag)).isoformat()
                y_val = by_date.get(future, {}).get(y_key)
            except ValueError:
                continue
        if y_val is None:
            continue
        xs.append(float(x_val))
        ys.append(float(y_val))
    return xs, ys


# ── Effect size (% delta) ─────────────────────────────────────────────────────

def _effect_pct(xs: list[float], ys: list[float]) -> Optional[float]:
    """% difference in y between high-x and low-x groups (median split).
    Positive = more x → more y.  Returns None if undetermined."""
    if len(xs) < MIN_N:
        return None
    median_x = sorted(xs)[len(xs) // 2]
    low_y  = [y for x, y in zip(xs, ys) if x <= median_x]
    high_y = [y for x, y in zip(xs, ys) if x >  median_x]
    if not low_y or not high_y:
        return None
    avg_low  = sum(low_y)  / len(low_y)
    avg_high = sum(high_y) / len(high_y)
    if abs(avg_low) < 1e-9:
        return None
    return round((avg_high - avg_low) / abs(avg_low) * 100, 1)


# ── Génération de la description en français ──────────────────────────────────

def _strength_label(r: float) -> str:
    a = abs(r)
    if a >= 0.7:  return "très forte"
    if a >= 0.5:  return "forte"
    return "modérée"


def _describe(pair_id: str, r: float, xs: list[float], ys: list[float]) -> str:
    n = len(xs)
    if not xs or not ys:
        return f"Corrélation {'positive' if r > 0 else 'négative'} (r={r:+.2f})"

    median_x = sorted(xs)[len(xs) // 2]
    low_y    = [y for x, y in zip(xs, ys) if x <= median_x]
    high_y   = [y for x, y in zip(xs, ys) if x >  median_x]
    if not low_y or not high_y:
        return f"Corrélation {'positive' if r > 0 else 'négative'} (r={r:+.2f}, n={n})"

    avg_low  = sum(low_y)  / len(low_y)
    avg_high = sum(high_y) / len(high_y)

    if pair_id == "sleep_rpe":
        threshold = round(median_x, 1)
        delta = round(avg_low - avg_high, 1)  # peu de sommeil → RPE plus haut
        sign = "+" if delta > 0 else ""
        return (
            f"Quand tu dors < {threshold}h, ton RPE monte de "
            f"{sign}{delta} pts en séance le jour même (r={r:+.2f}, n={n})"
        )
    if pair_id == "sleep_q_rpe":
        threshold = round(median_x, 1)
        delta = round(avg_low - avg_high, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Qualité sommeil < {threshold}/10 → RPE {sign}{delta} pts "
            f"en séance le jour même (r={r:+.2f}, n={n})"
        )
    if pair_id == "hrv_rpe":
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"HRV élevé → RPE {sign}{delta} pts en séance le jour même "
            f"(r={r:+.2f}, n={n})"
        )
    if pair_id == "hrv_volume":
        delta = round(avg_high - avg_low, 0)
        sign = "+" if delta > 0 else ""
        return (
            f"HRV élevé → volume {sign}{int(delta)} lbs de plus le jour même "
            f"(r={r:+.2f}, n={n})"
        )
    if pair_id == "mood_rpe":
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Bonne humeur → RPE {sign}{delta} pts en séance "
            f"(r={r:+.2f}, n={n})"
        )
    if pair_id == "soreness_rpe":
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Courbatures élevées → RPE {sign}{delta} pts en séance "
            f"(r={r:+.2f}, n={n})"
        )
    if pair_id == "protein_sore":
        threshold = int(round(median_x, 0))
        delta = round(avg_low - avg_high, 1)  # peu de protéines → plus de courbatures
        sign = "+" if delta > 0 else ""
        return (
            f"< {threshold}g de protéines → courbatures {sign}{delta} pts "
            f"le lendemain (r={r:+.2f}, n={n})"
        )
    if pair_id == "rhr_rpe":
        threshold = int(round(median_x, 0))
        delta = round(avg_high - avg_low, 1)  # FC élevée → RPE plus haut
        sign = "+" if delta > 0 else ""
        return (
            f"FC repos > {threshold} bpm → RPE {sign}{delta} pts "
            f"en séance le jour même (r={r:+.2f}, n={n})"
        )
    if pair_id == "sleep_hrv":
        threshold = round(median_x, 1)
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Dormir ≥ {threshold}h → HRV {sign}{delta} ms plus élevé "
            f"(r={r:+.2f}, n={n})"
        )
    if pair_id == "rhr_hrv":
        delta = round(avg_low - avg_high, 1)  # FC basse → HRV haute (inverse)
        sign = "+" if delta > 0 else ""
        return (
            f"FC repos basse → HRV {sign}{delta} ms plus élevé — "
            f"signal de bonne récupération (r={r:+.2f}, n={n})"
        )
    if pair_id == "energy_sore":
        threshold = int(round(median_x, 0))
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"> {threshold} kcal actives → courbatures {sign}{delta} pts "
            f"le lendemain (r={r:+.2f}, n={n})"
        )
    if pair_id == "pss_rpe":
        threshold = int(round(median_x, 0))
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Stress PSS > {threshold} → RPE {sign}{delta} pts "
            f"3 jours plus tard (r={r:+.2f}, n={n})"
        )
    if pair_id == "mood_volume":
        delta = round(avg_high - avg_low, 0)
        sign = "+" if delta > 0 else ""
        threshold = round(median_x, 1)
        return (
            f"Humeur ≥ {threshold}/10 → volume {sign}{int(delta)} lbs "
            f"en séance (r={r:+.2f}, n={n})"
        )
    if pair_id == "soreness_vol":
        threshold = int(round(median_x, 0))
        delta = round(avg_low - avg_high, 0)
        sign = "+" if delta > 0 else ""
        return (
            f"Courbatures > {threshold}/10 → volume {sign}{int(delta)} lbs "
            f"en moins (r={r:+.2f}, n={n})"
        )
    if pair_id == "sleep_volume":
        threshold = round(median_x, 1)
        delta = round(avg_high - avg_low, 0)
        sign = "+" if delta > 0 else ""
        return (
            f"Dormir ≥ {threshold}h → volume {sign}{int(delta)} lbs "
            f"de plus le jour même (r={r:+.2f}, n={n})"
        )
    if pair_id == "meditate_rpe":
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Les jours où tu médites, ton RPE est {sign}{delta} pts "
            f"en séance (r={r:+.2f}, n={n})"
        )
    if pair_id == "breathwork_volume":
        delta = round(avg_high - avg_low, 0)
        sign = "+" if delta > 0 else ""
        return (
            f"Les jours de breathwork, ton volume séance est {sign}{int(delta)} lbs "
            f"{'plus élevé' if delta >= 0 else 'plus bas'} (r={r:+.2f}, n={n})"
        )
    if pair_id == "breathwork_pss":
        delta = round(avg_low - avg_high, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Les jours de breathwork, ton PSS est {sign}{delta} pts "
            f"plus bas 3 jours après (r={r:+.2f}, n={n})"
        )
    if pair_id == "meditate_sore":
        delta = round(avg_low - avg_high, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Les jours où tu médites, tes courbatures sont {sign}{delta} pts "
            f"plus basses le lendemain (r={r:+.2f}, n={n})"
        )
    if pair_id == "war_reset_rpe":
        delta = round(avg_high - avg_low, 1)
        sign = "+" if delta > 0 else ""
        return (
            f"Les jours de reset, ton RPE est {sign}{delta} pts "
            f"plus {'élevé' if delta >= 0 else 'bas'} le lendemain (r={r:+.2f}, n={n})"
        )
    if pair_id == "war_reset_breathwork":
        pct_reset_bw = round(avg_high * 100)
        pct_normal_bw = round(avg_low * 100)
        return (
            f"Les jours de reset, tu fais du breathwork dans {pct_reset_bw}% des cas "
            f"vs {pct_normal_bw}% les autres jours (r={r:+.2f}, n={n})"
        )
    direction = "positive" if r > 0 else "négative"
    return f"Corrélation {direction} (r={r:+.2f}, n={n})"


# ── Point d'entrée public ─────────────────────────────────────────────────────

def get_correlations(days: int = 60) -> dict:
    days = max(14, min(days, 90))
    today = date_cls.fromisoformat(_today_mtl()).isoformat()

    by_date = _load_by_date(days)
    data_points = sum(1 for v in by_date.values() if v)

    insights = []
    for pair_id, label, x_key, y_key, lag, icon, color in _PAIRS:
        xs, ys = _extract_pairs(by_date, x_key, y_key, lag)
        r = _pearson(xs, ys)
        if r is None or abs(r) < MIN_R:
            continue
        insights.append({
            "id":               pair_id,
            "label":            label,
            "description":      _describe(pair_id, r, xs, ys),
            "correlation":      r,
            "strength":         _strength_label(r),
            "effect_pct":       _effect_pct(xs, ys),
            "x_var":            x_key,
            "y_var":            y_key,
            "n_points":         len(xs),
            "icon":             icon,
            "color":            color,
        })

    # Tri par |r| décroissant — les corrélations les plus fortes en premier
    insights.sort(key=lambda i: abs(i["correlation"]), reverse=True)

    return {
        "period_days": days,
        "data_points": data_points,
        "computed_at": today,
        "insights":    insights,
    }


# ══════════════════════════════════════════════════════════════════════════════
# Corrélations V2 (chantier Santé, lot 3) — catalogue fixe, Spearman, BH, stabilité.
# ══════════════════════════════════════════════════════════════════════════════
from dataclasses import dataclass

# Variable → (libellé, unité, domaine, phrase « groupe bas » avec {t}, nom dans la phrase, accord)
# accord : m / f / mp / fp (masc./fém., singulier/pluriel) pour « plus élevé(e)(s) ».
VARIABLES: dict[str, tuple[str, str, str, str, str, str]] = {
    "sleep_hours":       ("Durée de sommeil",   "h",    "sommeil",       "tu dors moins de {t}",                   "ta durée de sommeil",   "f"),
    "sleep_quality":     ("Qualité de sommeil", "/10",  "sommeil",       "ta qualité de sommeil est sous {t}",     "ta qualité de sommeil", "f"),
    "hrv":               ("HRV",                "ms",   "récupération",  "ta HRV est sous {t}",                    "ta HRV",                "f"),
    "resting_hr":        ("FC repos",           "bpm",  "récupération",  "ta FC repos est sous {t}",               "ta FC repos",           "f"),
    "fatigue_perceived": ("Fatigue perçue",     "/10",  "récupération",  "ta fatigue perçue est sous {t}",         "ta fatigue perçue",     "f"),
    "energy_morning":    ("Énergie du matin",   "/10",  "récupération",  "ton énergie du matin est sous {t}",      "ton énergie du matin",  "f"),
    "soreness":          ("Courbatures",        "/10",  "récupération",  "tes courbatures sont sous {t}",          "tes courbatures",       "fp"),
    "readiness":         ("Readiness",          "/100", "récupération",  "ta readiness est sous {t}",              "ta readiness",          "f"),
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
_MIN_RPE, _MIN_VOLUME_PCT, _MIN_HRV, _MIN_SLEEP_H, _MIN_SCALE10, _MIN_READINESS = 0.5, 10.0, 3.0, 0.33, 1.0, 5.0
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
    Pair("hrv_readiness",      "hrv",           "readiness",         0, None,           _MIN_READINESS),
    # Journée J → nuit suivante (sommeil daté J+1)
    Pair("steps_sleep",        "steps",         "sleep_hours",       1, None,           _MIN_SLEEP_H),
    Pair("calories_sleep",     "calories",      "sleep_hours",       1, None,           _MIN_SLEEP_H),
    Pair("volume_sleep",       "volume",        "sleep_hours",       1, None,           _MIN_SLEEP_H),
    # Journée J → lendemain
    Pair("volume_hrv",         "volume",        "hrv",               1, None,           _MIN_HRV),
    Pair("calories_hrv",       "calories",      "hrv",               1, None,           _MIN_HRV),
    Pair("active_energy_hrv",  "active_energy", "hrv",               1, None,           _MIN_HRV),
    Pair("calories_soreness",  "calories",      "soreness",          1, None,           _MIN_SCALE10),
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
                 readiness: list[dict], dates: set[str]) -> dict[str, dict[str, float]]:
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
        if d not in dates:
            continue
        for key in ("calories", "proteines"):
            if (v := _num(row.get(key))) is not None and v > 0:
                out[key][d] = v
    for row in readiness:
        d = str(row.get("date") or "")[:10]
        if d in dates and (v := _num(row.get("score"))) is not None:
            out["readiness"][d] = v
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
    readiness = _strict_rows("readiness_daily", "date, score", cutoff)
    return build_series(recovery, sessions, nutrition, readiness, dates)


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


def compare_groups(points: list[tuple[str, float, float]], threshold: float | None) -> dict | None:
    """Résultat moyen sous / au-dessus du seuil de la paire (ou de la médiane personnelle)."""
    xs = [p[1] for p in points]
    cut, source = (threshold, "pair") if threshold is not None else (statistics.median(xs), "median")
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
    piste     : p ≤ 0,05 (non corrigé) sans remplir toutes ces conditions (dont n de 20 à 30) ;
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
        groups = compare_groups(pts, pair.threshold)
        rows.append({"pair": pair, "points": pts, "n": len(pts), "rho": rho, "p": spearman_p(rho, len(pts)),
                     **stability(pts), "groups": groups, "practical": _practical(pair, groups)})
    for row, q in zip(rows, benjamini_hochberg([r["p"] for r in rows])):
        row["q"] = q
        confirmed = (q <= Q_MAX and row["stable"] and row["practical"] and row["n"] >= CONFIRM_MIN_N)
        row["class"] = "confirmed" if confirmed else ("piste" if row["p"] <= P_PISTE else None)
        row["magnitude"] = magnitude(rho)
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
    if unit in ("/10", "/100"):
        n = _fr_number(v)
        return f"{n[:-2] if n.endswith(',0') else n}{unit}"   # seuil entier : « 6/10 »
    return fmt_value(v, unit)


def group_labels(pair: Pair, threshold: float) -> tuple[str, str]:
    t = fmt_threshold(threshold, VARIABLES[pair.x][1])
    return f"moins de {t}", f"{t} et plus"


def sentence(pair: Pair, groups: dict) -> str:
    """« Quand tu dors moins de 6 h 30, ton RPE est plus élevé : 8,6 contre 8,0. »"""
    _, xunit, _, low_phrase, _, _ = VARIABLES[pair.x]
    _, yunit, _, _, noun, agree = VARIABLES[pair.y]
    low, high = groups["low_mean"], groups["high_mean"]
    timing = "" if pair.lag == 0 else (" la nuit suivante" if pair.y == "sleep_hours" else " le lendemain")
    verb = "sont" if agree.endswith("p") else "est"
    if fmt_value(low, yunit) == fmt_value(high, yunit):
        comp = "comparable" + ("s" if agree.endswith("p") else "")
    else:
        comp = _ADJ[agree][0] if low > high else _ADJ[agree][1]
    cond = low_phrase.format(t=fmt_threshold(groups["threshold"], xunit))
    return f"Quand {cond}, {noun}{timing} {verb} {comp} : {fmt_value(low, yunit)} contre {fmt_value(high, yunit)}."
