"""health_journal.py — GET /api/health/journal?days=30 : onglet Journal de Santé (lot 7).

Réponse (textes rédigés ici, l'app les affiche tels quels) :
  - tiles : section — 4 tuiles « 30 derniers jours vs les 30 précédents » (sommeil, HRV, FC repos,
            pas) : value_text, delta_text (« −12 min », « +2 ms », « stable »), tone, indicator_key
            (écran Indicateur). Moins de MIN_DAYS jours mesurés dans une fenêtre → value_text ou
            delta_text None + reason (jamais de moyenne inventée).
  - days  : section — une ligne par jour (du plus récent au plus ancien) : date_text, summary_text,
            badges (Apple Santé / Corrigé à la main / Données incomplètes / Nutrition estimée /
            Repas non saisis), editable.
  - note  : mention sur la mise à jour automatique.
Sections {data} ou {error, reason} : une panne n'efface pas l'autre.
Mêmes formateurs que /api/health/today (_fmt, _p) ; mêmes exclusions que personal_normals
(nuits < 3 h ou > 11 h ; pas = cumulatif, journée en cours exclue).
"""
from __future__ import annotations

import statistics
from datetime import date as date_cls, timedelta

import db
import personal_normals as pn
from db_body import HK_RECOVERY_FIELDS
from health_advice import _fmt, _p
from health_indicator import _amount
from health_today import _section, tone
from utils import _today_mtl

SCHEMA = 1
WINDOW = 30
MIN_DAYS = 14
TILES_TITLE = "30 derniers jours vs les 30 précédents"
NOTE = ("Les jours incomplets de la dernière semaine se complètent seuls. Tes corrections à la main "
        "sont conservées, sauf les pas et l'énergie active, toujours repris d'Apple Santé.")
# (clé, libellé de tuile, unité, cumulatif)
TILES = (
    ("sleep_hours", "Sommeil moyen",   "h",   False),
    ("hrv",         "HRV moyenne",     "ms",  False),
    ("resting_hr",  "FC repos moyenne", "bpm", False),
    ("steps",       "Pas par jour",    "pas", True),
)
_STEP = {"h": 1 / 60}
_DAYS_FR = ("Lun.", "Mar.", "Mer.", "Jeu.", "Ven.", "Sam.", "Dim.")
_MONTHS_FR = ("janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc.")


def _date_text(d: date_cls) -> str:
    return f"{_DAYS_FR[d.weekday()]} {d.day} {_MONTHS_FR[d.month - 1]}"


def _value_text(mean: float, unit: str) -> str:
    return _fmt(mean, unit) if unit == "h" else _p(round(mean), unit, 1.0)


def _tile(key: str, name: str, unit: str, cumulative: bool, by_date: dict[str, float], today: date_cls) -> dict:
    end = today - timedelta(days=1) if cumulative else today     # pas : la journée en cours n'est pas finie
    cur = [by_date[d] for i in range(WINDOW) if (d := (end - timedelta(days=i)).isoformat()) in by_date]
    prev = [by_date[d] for i in range(WINDOW, 2 * WINDOW) if (d := (end - timedelta(days=i)).isoformat()) in by_date]
    out = {"key": key, "indicator_key": key, "name": name, "value_text": None, "delta_text": None,
           "tone": "neutral", "reason": None, "reason_text": None}
    if len(cur) < MIN_DAYS:
        return dict(out, reason="insufficient_data",
                    reason_text=f"Pas assez de mesures ({len(cur)}/{MIN_DAYS} jours)")
    m_cur = statistics.fmean(cur)
    out["value_text"] = _value_text(m_cur, unit)
    if len(prev) < MIN_DAYS:
        return dict(out, reason="insufficient_previous",
                    reason_text=f"Pas assez de mesures sur les 30 jours précédents ({len(prev)}/{MIN_DAYS} jours)")
    # Écart entre les nombres AFFICHÉS (arrondis au pas d'affichage) : « stable » ⇔ écart nul.
    step = _STEP.get(unit, 1.0)
    diff = round(m_cur / step) - round(statistics.fmean(prev) / step)
    if diff == 0:
        out["delta_text"] = "stable"
        return out
    sign = "+" if diff > 0 else "−"
    out["delta_text"] = f"{sign}{_amount(abs(diff) * step, unit, step)}"
    out["tone"] = tone(key, "above" if diff > 0 else "below")
    return out


def compute_tiles(today: str, recovery: list[dict]) -> dict:
    t = date_cls.fromisoformat(today)
    items = []
    for key, name, unit, cumulative in TILES:
        by_date = {}
        for row in recovery:
            d = str(row.get("date") or "")[:10]
            v = pn._valid(key, row.get(key))
            if d and v is not None:
                by_date[d] = v
        items.append(_tile(key, name, unit, cumulative, by_date, t))
    return {"title": TILES_TITLE, "items": items}


def _summary(row: dict) -> str:
    parts = []
    if row.get("sleep_hours") is not None:
        parts.append(_fmt(float(row["sleep_hours"]), "h"))
    if row.get("hrv") is not None:
        parts.append(f"HRV {round(float(row['hrv']))}")
    if row.get("resting_hr") is not None:
        parts.append(f"FC {round(float(row['resting_hr']))}")
    if row.get("steps") is not None:
        parts.append(_p(round(float(row["steps"])), "pas", 1.0))
    return " · ".join(parts) or "Aucune mesure"


def _badges(row: dict, nut: dict | None, is_today: bool) -> list[dict]:
    out = []
    manual = set(row.get("manual_fields") or []) & set(HK_RECOVERY_FIELDS)
    if manual:
        out.append({"key": "manual", "text": "Corrigé à la main", "tone": "neutral"})
    elif any(row.get(f) is not None for f in HK_RECOVERY_FIELDS):
        out.append({"key": "healthkit", "text": "Apple Santé", "tone": "neutral"})
    missing = [f for f in ("sleep_hours", "hrv") if row.get(f) is None]
    if row.get("steps") is None and not is_today:
        missing.append("steps")
    if missing:
        out.append({"key": "incomplete", "text": "Données incomplètes", "tone": "unfavorable"})
    if nut is not None:
        if nut.get("estimated"):
            out.append({"key": "nutrition_estimated", "text": "Nutrition estimée", "tone": "neutral"})
    elif not is_today:                              # journée en cours : les repas ne sont pas encore « manquants »
        out.append({"key": "meals_missing", "text": "Repas non saisis", "tone": "unfavorable"})
    return out


def compute_days(today: str, n: int, recovery: list[dict], nutrition: list[dict]) -> dict:
    t = date_cls.fromisoformat(today)
    rec = {str(r.get("date") or "")[:10]: r for r in recovery}
    nut = {str(r.get("date") or "")[:10]: r for r in nutrition}
    items = []
    for i in range(n):
        d = t - timedelta(days=i)
        ds = d.isoformat()
        row = rec.get(ds, {})
        items.append({"date": ds, "date_text": _date_text(d), "summary_text": _summary(row),
                      "badges": _badges(row, nut.get(ds), i == 0), "editable": True})
    return {"items": items}


def get_journal(days: int = WINDOW) -> dict:
    if not 1 <= days <= 90:
        raise ValueError("days doit être compris entre 1 et 90")
    today = _today_mtl()
    recovery_cache: list = []

    def recovery() -> list[dict]:
        # Lecture stricte, une seule fois : une erreur base remonte dans chaque section.
        if not recovery_cache:
            recovery_cache.append(db.get_recovery_logs(limit=max(days, 2 * WINDOW + 1) + 5, strict=True))
        return recovery_cache[0]

    return {
        "schema": SCHEMA, "date": today,
        "tiles": _section("tiles", lambda: compute_tiles(today, recovery())),
        "days": _section("days", lambda: compute_days(
            today, days, recovery(), db.get_nutrition_daily_full(days=days, strict=True))),
        "note": NOTE,
    }
