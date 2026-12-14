"""health_indicator.py — GET /api/health/indicator/<key>?days=7|30|90 : écran Indicateur (lot 6e).

Ouvert depuis une ligne de « Comparé à ta normale » (/api/health/today). Un seul calcul de normale
(personal_normals.indicator, normale de CHAQUE jour = ses 30 jours précédents) ; tous les textes
passent par le formateur de /api/health/today (normal_item, target_item, value_and_band, _p).
Réponse :
  - today   : la ligne exacte de /api/health/today (mêmes textes) + delta_text ;
  - chart   : série {date, value, low, high, mean, status} + bornes de dessin ;
  - stats   : 3 lignes {label, value_text} (normale, moyenne 7 j, jours sous la normale) ;
  - advice  : section — conseils du jour liés à cet indicateur (health_advice) ;
  - drivers : section — corrélations dont il est le RÉSULTAT (pistes comprises, phrases déjà
              prudentes ; une piste n'est jamais présentée comme confirmée).
advice et drivers sont {data} ou {error, reason} : une panne n'efface pas le reste. Lecture des
séries en erreur → exception (route → 503), jamais de courbe inventée.
"""
from __future__ import annotations

import statistics
from datetime import date as date_cls, timedelta

import db
import personal_normals as pn
from health_advice import _p, displayed_numbers, value_and_band
from health_today import (_ON_TARGET, _SCALE_MAX, shows_yesterday, _section, _yesterday_target,
                          build_normals, component_phrase, normal_item)
from utils import _today_mtl

SCHEMA = 1
DAYS = (7, 30, 90)
_STEP = {"h": 1 / 60, "°C": 0.1}
# Clé de « ta normale » → variable du moteur de corrélations (même correspondance que health_advice).
_CORR_KEY = {"energy_pre": "energy_morning"}
ADVICE_EMPTY_TEXT = "Aucun conseil lié à cet indicateur aujourd'hui."
DRIVERS_EMPTY_TEXT = "Aucune corrélation trouvée pour l'instant."


# Score readiness (lot 6i) : hors de « Comparé à ta normale », ouvert depuis l'anneau du Dashboard.
# Série = readiness_daily ; normale = même calcul (30 j précédents, ≥ 14 j) que le verdict relatif.
READINESS_SPEC = ("readiness", "Récupération", "", "readiness", False)   # libellé de la carte Santé et du Dashboard
COMPONENTS_EMPTY_TEXT = "Pas de score aujourd'hui."


class UnknownIndicator(KeyError):
    pass


def _spec(key: str) -> tuple:
    if key == READINESS_SPEC[0]:
        return READINESS_SPEC
    for spec in pn.INDICATORS:
        if spec[0] == key:
            return spec
    raise UnknownIndicator(key)


def _dates(end: str, n: int) -> list[str]:
    d = date_cls.fromisoformat(end)
    return [(d - timedelta(days=i)).isoformat() for i in range(n - 1, -1, -1)]


def _amount(x: float, unit: str, step: float) -> str:
    """Écart positif, déjà sur la grille `step` : « 34 min », « 6 ms », « 1,2 °C »."""
    if unit == "h":
        return f"{round(x * 60)} min"
    if unit == "":                                          # score readiness
        n = round(x / step) * step
        return f"{n:.0f} pt" if n < 2 else f"{n:.0f} pts"
    return _p(round(x / step) * step, unit, step)


def delta_text(item: dict, normal: dict | None) -> str | None:
    """« 14 ms sous ta normale » / « 34 min au-dessus de ta normale » ; dans la normale : None
    (status_text le dit déjà).
    Écart entre les nombres AFFICHÉS (valeur et bande de value_and_band) : « 38 ms » et
    « 52–56 ms » donnent 14, jamais un écart qui ne se recalcule pas à la lecture.
    Lignes jugées sur la cible (calories, protéines) : None (status_text dit déjà le %)."""
    if item.get("reference") == "target" or normal is None or item.get("value") is None:
        return None
    status, unit = item.get("status"), item["unit"]
    if status not in ("below", "above"):
        return None
    v, lo, hi, step = displayed_numbers(item["value"], normal, unit, status)
    if status == "below":
        return f"{_amount(lo - v, unit, step)} sous ta normale"
    return f"{_amount(v - hi, unit, step)} au-dessus de ta normale"


def compute_indicator(key: str, days: int, today: str, recovery: list[dict], nutrition: list[dict],
                      target: dict | None = None, readiness_rows: list[dict] = ()) -> dict:
    """Calcul pur (testable) : today, chart, stats. target = cible d'hier (calories / protéines).
    readiness_rows = readiness_daily {date, score} (score du jour compris) pour key=readiness."""
    _, label, unit, src, cumulative = _spec(key)
    rows = {"recovery": recovery, "nutrition": nutrition, "readiness": readiness_rows}[src]
    by_date: dict[str, float] = {}
    for row in rows:
        d = str(row.get("date") or "")[:10]
        v = pn._valid(key, row.get("score" if src == "readiness" else key))
        if d and v is not None:
            by_date[d] = v
    exclude = ({str(r.get("date") or "")[:10] for r in nutrition if r.get("estimated")}
               if src == "nutrition" else frozenset())

    series = []
    for d in _dates(today, days):
        ind = pn.indicator(key, d, by_date, today, label, unit, cumulative, exclude)
        n = ind["normal"]
        series.append({"date": d, "value": ind["value"], "status": ind["status"],
                       "low": n["low"] if n else None, "high": n["high"] if n else None,
                       "mean": n["mean"] if n else None})

    # Ligne du jour : exactement celle de /api/health/today (cumulatifs jugés sur la veille).
    if src == "readiness":
        item = normal_item(pn.indicator(key, today, by_date, today, label, unit, cumulative), False)
    else:
        item = next(i for i in build_normals(today, recovery, nutrition, target) if i["key"] == key)
    ref_day = _dates(today, 2)[0] if shows_yesterday(key, by_date.get(today)) else today
    ref = pn.indicator(key, ref_day, by_date, today, label, unit, cumulative, exclude)
    item = dict(item, delta_text=delta_text(item, ref["normal"]))

    # Bornes de dessin : valeurs et bandes de la période, marge d'une demi-bande, jamais < 0.
    pts = [x for p in series for x in (p["value"], p["low"], p["high"]) if x is not None]
    chart = {"series": series, "scale_min": None, "scale_max": None}
    if pts:
        lo, hi = min(pts), max(pts)
        pad = (hi - lo) * 0.1 or 1.0
        smax = hi + pad
        cap = _SCALE_MAX.get(unit)
        chart.update(scale_min=round(max(0.0, lo - pad), 2), scale_max=round(min(cap, smax) if cap else smax, 2))

    # Stats : normale (jour de référence), moyenne 7 j (jours mesurés, cumulatifs sans aujourd'hui),
    # jours sous la normale sur la période.
    normal = ref["normal"]
    if normal is None:
        normal_text = f"Pas encore de normale ({ref['reference_days']}/{pn.MIN_DAYS} jours)"
    else:   # même arrondi que la ligne du jour (vers l'intérieur si la valeur est hors bande)
        direction = ref["status"] if ref["status"] in ("below", "above") else None
        normal_text = value_and_band(ref["value"] if ref["value"] is not None else normal["mean"],
                                     normal, unit, direction)[1]
    last7 = [by_date[d] for d in _dates(ref_day, 7) if d in by_date]
    if last7:
        step = _STEP.get(unit, 1.0)
        m = statistics.fmean(last7)
        mean7 = _p(m if unit == "h" else round(m / step) * step, unit, step)
    else:
        mean7 = "Pas de mesure"
    measured = [p for p in series if p["status"] is not None]
    below = sum(p["status"] == "below" for p in measured)
    below_text = f"{below} sur {len(measured)}" if measured else "Pas de mesure"
    stats = [
        {"label": "Ta normale", "value_text": normal_text},
        {"label": "Moyenne 7 j", "value_text": mean7},
        {"label": f"Jours sous ta normale ({days} j)", "value_text": below_text},
    ]
    return {"schema": SCHEMA, "key": key, "name": label, "unit": unit, "days": days, "date": today,
            "today": item, "chart": chart, "stats": stats}


def drivers_for(key: str, correlations: list[dict]) -> dict:
    """Corrélations dont l'indicateur est le résultat (confirmées puis pistes, ordre du moteur)."""
    from correlations import VARIABLES
    var = _CORR_KEY.get(key, key)
    noun = VARIABLES[var][4] if var in VARIABLES else None
    title = f"Ce qui fait bouger {noun}" if noun else f"Ce qui fait bouger : {_spec(key)[1]}"
    items = [c for c in correlations if c.get("outcome", {}).get("key") == var]
    return {"title": title, "items": items, "empty_text": DRIVERS_EMPTY_TEXT}


def build_components(r: dict, normals: dict[str, dict]) -> dict:
    """TOUS les composants du score (pas seulement |impact| ≥ 1 pt), chacun en phrase de
    component_phrase (même formateur que recovery.weighs / holds) : ce qui pèse (du plus lourd),
    ce qui tient (du plus fort), puis les modules sans donnée aujourd'hui."""
    if r.get("score") is None:
        return {"items": [], "empty_text": r.get("why") or COMPONENTS_EMPTY_TEXT}
    comps = r.get("components") or []
    order = (sorted((c for c in comps if c.get("side") == "weighs"), key=lambda c: c["impact"])
             + sorted((c for c in comps if c.get("side") == "holds"), key=lambda c: -c["impact"])
             + [c for c in comps if c.get("impact") is None])
    return {"items": [{"key": c["key"], "side": c.get("side"), "text": component_phrase(c, normals)}
                      for c in order],
            "empty_text": COMPONENTS_EMPTY_TEXT}


def get_indicator(key: str, days: int) -> dict:
    _spec(key)                                              # inconnu → UnknownIndicator (404)
    if days not in DAYS:
        raise ValueError(f"days doit valoir {', '.join(map(str, DAYS))}")
    today = _today_mtl()
    span = days + pn.WINDOW_DAYS + 2
    # Lectures strictes : une erreur base remonte (route → 503).
    recovery = db.get_recovery_logs(limit=span + 5, strict=True)
    nutrition = db.get_nutrition_daily_full(days=span, strict=True)
    target = _yesterday_target(today) if key in _ON_TARGET else None
    readiness_rows, components = [], None
    if key == READINESS_SPEC[0]:
        import readiness
        from correlations import _strict_rows
        cutoff = (date_cls.fromisoformat(today) - timedelta(days=span)).isoformat()
        r = readiness.compute()             # même calcul que l'anneau : le score du jour est le sien
        readiness_rows = [row for row in _strict_rows("readiness_daily", "date, score", cutoff)
                          if str(row.get("date"))[:10] != today]
        if r.get("score") is not None:
            readiness_rows.append({"date": today, "score": r["score"]})
        components = build_components(r, {i["key"]: i for i in
                                          pn.compute_normals(today, recovery, nutrition, today=today)["indicators"]})
    out = compute_indicator(key, days, today, recovery, nutrition, target, readiness_rows)
    if components is not None:
        out["components"] = {"data": components}

    def advice():
        from health_advice import get_advice
        return {"items": [a for a in get_advice()["advice"] if a.get("indicator") == key],
                "empty_text": ADVICE_EMPTY_TEXT}

    def drivers():
        from correlations import get_correlations
        return drivers_for(key, get_correlations()["correlations"])

    out["advice"] = _section("advice", advice)
    # Readiness : exclue des corrélations par construction, ses composants tiennent ce rôle → pas de drivers.
    if key != READINESS_SPEC[0]:
        out["drivers"] = _section("drivers", drivers)
    return out
