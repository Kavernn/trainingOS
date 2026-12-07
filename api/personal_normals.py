"""personal_normals.py — « Ta normale » : un seul calcul serveur par indicateur santé.

Normale = moyenne ± 1 écart-type (échantillon) sur les 30 jours PRÉCÉDANT la date
(la date elle-même exclue), avec au moins 14 jours de valeurs. Sinon : pas de normale
(normal = None, reason = "insufficient_history") — jamais de valeur inventée.

Statut de la valeur du jour : "below" / "within" / "above" la bande.
Exclusions (données douteuses déjà identifiées) :
  - nuits < 3 h ou > 11 h (sleep_hours) : ni valeur du jour, ni référence ;
  - l'énergie est celle du check-in du matin (recovery_logs.energy_pre) ;
    workout_sessions.energy_pre (énergie avant séance, défaut 3 avant le 29 nov.) n'est jamais lue.
Cumulatifs (pas, énergie active, calories, protéines) : la journée en cours n'a pas de
statut (reason = "day_in_progress") — 9 h du matin n'est pas « sous la normale ».
Nutrition (lot 6b) : un jour estimé (estimated, db_stats.get_nutrition_daily_full) garde sa
valeur du jour mais n'entre jamais dans la référence d'une normale.
"""
from __future__ import annotations

import logging
import statistics
from datetime import date as date_cls, timedelta

import db
from utils import _today_mtl

logger = logging.getLogger("trainingos.personal_normals")

WINDOW_DAYS = 30
MIN_DAYS    = 14

# (clé, libellé, unité, source, cumulatif)
INDICATORS = (
    ("sleep_hours",       "Durée de sommeil",     "h",    "recovery",  False),
    ("sleep_quality",     "Qualité de sommeil",   "/10",  "recovery",  False),
    ("hrv",               "HRV",                  "ms",   "recovery",  False),
    ("resting_hr",        "FC repos",             "bpm",  "recovery",  False),
    ("hr_morning",        "FC matin",             "bpm",  "recovery",  False),
    ("hr_evening",        "FC soir",              "bpm",  "recovery",  False),
    ("steps",             "Pas",                  "pas",  "recovery",  True),
    ("active_energy",     "Énergie active",       "kcal", "recovery",  True),
    ("energy_pre",        "Énergie du matin",     "/10",  "recovery",  False),
    ("fatigue_perceived", "Fatigue perçue",       "/10",  "recovery",  False),
    ("spo2",              "SpO2",                 "%",    "recovery",  False),
    ("wrist_temp",        "Température poignet",  "°C",   "recovery",  False),
    ("calories",          "Calories",             "kcal", "nutrition", True),
    ("proteines",         "Protéines",            "g",    "nutrition", True),
)

SLEEP_MIN_H, SLEEP_MAX_H = 3.0, 11.0


def _valid(key: str, value) -> float | None:
    if value is None:
        return None
    try:
        v = float(value)
    except (TypeError, ValueError):
        return None
    if key == "sleep_hours" and not (SLEEP_MIN_H <= v <= SLEEP_MAX_H):
        return None
    return v


def band(values: list[float]) -> dict | None:
    """Moyenne ± 1 écart-type ; None sous MIN_DAYS valeurs."""
    if len(values) < MIN_DAYS:
        return None
    mean = statistics.fmean(values)
    sd   = statistics.stdev(values)
    return {"mean": round(mean, 2), "sd": round(sd, 2),
            "low": round(mean - sd, 2), "high": round(mean + sd, 2)}


def status(value: float | None, b: dict | None) -> str | None:
    if value is None or b is None:
        return None
    if value < b["low"]:
        return "below"
    if value > b["high"]:
        return "above"
    return "within"


def window_dates(target_date: str) -> list[str]:
    """Les 30 jours précédant target_date (exclu), du plus ancien au plus récent."""
    d = date_cls.fromisoformat(target_date)
    return [(d - timedelta(days=i)).isoformat() for i in range(WINDOW_DAYS, 0, -1)]


def indicator(key: str, target_date: str, by_date: dict[str, float], today: str,
              label: str = "", unit: str = "", cumulative: bool = False,
              ref_exclude: frozenset[str] | set[str] = frozenset()) -> dict:
    """Un indicateur : valeur du jour, normale, bande, statut, jours de référence.
    ref_exclude : dates exclues de la référence seulement (jours nutrition estimés)."""
    ref   = [by_date[d] for d in window_dates(target_date) if d in by_date and d not in ref_exclude]
    b     = band(ref)
    value = by_date.get(target_date)
    in_progress = cumulative and target_date == today
    if b is None:
        reason = "insufficient_history"
    elif value is None:
        reason = "no_value"
    elif in_progress:
        reason = "day_in_progress"
    else:
        reason = None
    return {
        "key":            key,
        "label":          label,
        "unit":           unit,
        "value":          value,
        "normal":         b,
        "status":         None if in_progress else status(value, b),
        "reference_days": len(ref),
        "reason":         reason,
    }


def compute_normals(target_date: str, recovery_rows: list[dict], nutrition_days: list[dict],
                    today: str | None = None) -> dict:
    """Calcul pur (testable) à partir des lignes recovery_logs et des totaux nutrition par jour."""
    today = today or _today_mtl()
    sources = {"recovery": recovery_rows, "nutrition": nutrition_days}
    estimated = {str(r.get("date") or "")[:10] for r in nutrition_days if r.get("estimated")}
    out = []
    for key, label, unit, src, cumulative in INDICATORS:
        by_date: dict[str, float] = {}
        for row in sources[src]:
            d = str(row.get("date") or "")[:10]
            v = _valid(key, row.get(key))
            if d and v is not None:
                by_date[d] = v
        out.append(indicator(key, target_date, by_date, today, label, unit, cumulative,
                             estimated if src == "nutrition" else frozenset()))
    return {"date": target_date, "window_days": WINDOW_DAYS, "min_days": MIN_DAYS, "indicators": out}


def get_normals(target_date: str | None = None) -> dict:
    today = _today_mtl()
    target_date = target_date or today
    span = (date_cls.fromisoformat(today) - date_cls.fromisoformat(target_date)).days + WINDOW_DAYS + 1
    # ponytail: lecture des N dernières lignes puis filtre en mémoire ; requête datée si l'historique explose.
    # Lectures strictes : une erreur base remonte (route → 503), jamais « pas encore de normale ».
    recovery  = db.get_recovery_logs(limit=max(span, WINDOW_DAYS + 1), strict=True)
    nutrition = db.get_nutrition_daily_full(days=max(span, WINDOW_DAYS + 1), strict=True)
    return compute_normals(target_date, recovery, nutrition, today=today)
