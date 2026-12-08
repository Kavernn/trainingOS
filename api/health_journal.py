"""health_journal.py — GET /api/health/journal?days=30 : onglet Journal de Santé (lot 7).

Réponse (textes rédigés ici, l'app les affiche tels quels) :
  - tiles : section — 4 tuiles « 30 derniers jours vs les 30 précédents » (sommeil, HRV, FC repos,
            pas) : value_text, delta_text (« −12 min », « +2 ms », « stable »), tone, indicator_key
            (écran Indicateur). Moins de MIN_DAYS jours mesurés dans une fenêtre → value_text ou
            delta_text None + reason (jamais de moyenne inventée).
  - days  : section — une ligne par jour (du plus récent au plus ancien) : date_text, summary_text,
            badges (Apple Santé / Corrigé à la main / Données incomplètes / Nutrition estimée /
            Repas non saisis), editable.
  - body  : section (lot 7b) — poids / masse grasse / tour de taille : dernière mesure (et sa date),
            tendance 30 j = dernière − première mesure des 30 derniers jours (≥ 2 mesures, sinon
            delta_text None + reason). Poids rédigé dans l'unité demandée (?unit=kg|lbs, stockage lbs).
            Ton toujours neutre : le sens souhaité dépend d'un objectif que le serveur ne connaît pas.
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


# (clé, libellé, colonne body_weight_logs) ; unité : poids selon ?unit, sinon fixe.
BODY = (("weight", "Poids", "poids"), ("body_fat", "Masse grasse", "body_fat"), ("waist_cm", "Tour de taille", "waist_cm"))
BODY_TITLE = "Composition corporelle"
LBS_TO_KG = 0.453592


def _dec1(v: float) -> str:
    s = f"{v:.1f}".replace(".", ",")
    return s[:-2] if s.endswith(",0") else s


def compute_body(today: str, logs: list[dict], unit: str = "lbs") -> dict:
    """logs = body_weight_logs normalisés (poids en lbs), n'importe quel ordre."""
    t = date_cls.fromisoformat(today)
    start = (t - timedelta(days=WINDOW - 1)).isoformat()
    items = []
    for key, name, col in BODY:
        u = unit if key == "weight" else ("%" if key == "body_fat" else "cm")
        conv = LBS_TO_KG if key == "weight" and unit == "kg" else 1.0
        pts = sorted((str(r.get("date"))[:10], round(float(r[col]) * conv, 1))
                     for r in logs if r.get(col) is not None and str(r.get("date"))[:10] <= today)
        item = {"key": key, "name": name, "value_text": None, "date_text": None,
                "delta_text": None, "reason": None, "reason_text": None}
        if not pts:
            items.append(dict(item, reason="no_measure", reason_text="Aucune mesure"))
            continue
        last_d, last_v = pts[-1]
        item.update(value_text=f"{_dec1(last_v)} {u}",
                    date_text=f"Mesuré le {_date_text(date_cls.fromisoformat(last_d)).split(' ', 1)[1]}")
        window = [v for d, v in pts if d >= start]
        if len(window) < 2:
            item.update(reason="insufficient_data",
                        reason_text=f"Pas assez de mesures sur 30 jours ({len(window)}/2)")
        else:
            diff = round(window[-1] - window[0], 1)
            item["delta_text"] = ("stable" if diff == 0 else
                                  f"{'+' if diff > 0 else '−'}{_dec1(abs(diff))} {u} en 30 jours")
        items.append(item)
    return {"title": BODY_TITLE, "items": items}


def _body_logs() -> list[dict]:
    # Lecture stricte ; même normalisation weight → poids que body_weight.load_body_weight.
    return [dict(r, poids=r.get("poids", r.get("weight"))) for r in db.get_body_weight_logs(limit=100, strict=True)]


def get_journal(days: int = WINDOW, unit: str = "lbs") -> dict:
    if not 1 <= days <= 90:
        raise ValueError("days doit être compris entre 1 et 90")
    if unit not in ("kg", "lbs"):
        raise ValueError("unit doit valoir kg ou lbs")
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
        "body": _section("body", lambda: compute_body(today, _body_logs(), unit)),
        "note": NOTE,
    }
