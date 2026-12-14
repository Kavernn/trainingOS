"""health_today.py — GET /api/health/today : l'écran Santé « Aujourd'hui » en un appel (lot 5a).

Une date de référence. Quatre sections, chacune {"data": …} ou {"error": …, "reason": …} :
une panne n'efface jamais les autres, et rien n'est inventé.
  - recovery : score, verdict_label, normale, hier, weighs[] / holds[] (phrases prêtes) ;
  - advice   : même moteur que /api/health/advice (health_advice.get_advice) ;
  - normals  : par indicateur, textes prêts + nombres pour dessiner la bande ;
  - energy   : state ok | no_meals | error, titre et détail en texte, aucun score sans repas.
Tous les textes passent par le formateur des conseils (health_advice.value_and_band).
"""
from __future__ import annotations

import logging

import db
import personal_normals as pn
from health_advice import _prev, _p, value_and_band
from utils import _today_mtl

logger = logging.getLogger("trainingos.health_today")

_STATUS_TEXT = {"below": "Sous ta normale", "within": "Dans ta normale", "above": "Au-dessus de ta normale"}
# Cumulatifs : jugés sur la veille (la journée en cours n'a pas de statut).
_ON_YESTERDAY = {"steps", "active_energy", "calories", "proteines"}
# Mesurés en soirée (21 h–23 h) : tant que la valeur du jour manque, celle d'hier, marquée « (hier) ».
_YESTERDAY_UNTIL_MEASURED = {"hr_evening"}


def shows_yesterday(key: str, today_value) -> bool:
    """La ligne de `key` porte-t-elle sur la veille ? Partagé par /health/today et /health/indicator."""
    return key in _ON_YESTERDAY or (key in _YESTERDAY_UNTIL_MEASURED and today_value is None)

# Ton d'un écart à la normale : (sous, au-dessus). Dans la normale ou sans statut → neutral.
# Calories et protéines : jugées sur la cible (conseils), pas sur la normale → neutres.
# Énergie active : ni bonne ni mauvaise en soi. SpO2 et température du poignet : neutres dans
# les deux sens — aucune interprétation médicale, même par la couleur.
_TONE = {
    "sleep_hours": ("unfavorable", "favorable"), "sleep_quality": ("unfavorable", "favorable"),
    "hrv": ("unfavorable", "favorable"), "resting_hr": ("favorable", "unfavorable"),
    "hr_morning": ("favorable", "unfavorable"), "hr_evening": ("favorable", "unfavorable"),
    "steps": ("unfavorable", "favorable"), "energy_pre": ("unfavorable", "favorable"),
    "fatigue_perceived": ("favorable", "unfavorable"),
    "readiness": ("unfavorable", "favorable"),          # écran Indicateur (lot 6i)
}


def tone(key: str, status: str | None) -> str:
    if status not in ("below", "above"):
        return "neutral"
    pair = _TONE.get(key)
    return "neutral" if pair is None else pair[0 if status == "below" else 1]


# Échelle naturelle : bornes de dessin plafonnées (jamais de minimum négatif).
_SCALE_MAX = {"/10": 10.0, "%": 100.0}
# « Ce qui pèse / ce qui tient » : seulement ce qui compte (|impact| ≥ 1 pt), au plus 3 par liste.
MIN_IMPACT, MAX_PER_SIDE = 1.0, 3

_MODULE_LABEL = {"hrv": "HRV", "rhr": "FC repos", "acwr": "Charge d'entraînement", "sleep_quality": "Qualité de sommeil",
                 "sleep_duration": "Durée de sommeil", "subjective": "Ressenti", "muscle_rec": "Récupération musculaire",
                 "nutrition": "Nutrition", "pattern": "Régularité", "active_energy": "Énergie active d'hier (jour de repos)"}

_ENERGY_TITLE = {"balanced": "Équilibré", "surplus_optimal": "Surplus optimal", "deficit_optimal": "Déficit optimal",
                 "surplus_low": "Surplus léger", "surplus_high": "Surplus élevé", "surplus": "En surplus",
                 "deficit_light": "Déficit léger", "deficit": "En déficit", "deficit_aggressive": "Déficit agressif",
                 "deficit_severe": "Déficit sévère"}


def _section(name: str, fn):
    try:
        return {"data": fn()}
    except Exception as e:
        logger.warning("health/today : section %s indisponible : %s", name, e)
        return {"error": f"{name}_unavailable", "reason": str(e)[:200] or type(e).__name__}


def _pts(x: float) -> str:
    s = f"{x:+.1f}".replace(".", ",").replace("-", "−")
    return f"{s} pt" if abs(x) < 2 else f"{s} pts"


# ── Normales ──────────────────────────────────────────────────────────────────
def normal_item(ind: dict, on_yesterday: bool) -> dict:
    """Un indicateur prêt à afficher. ind = sortie de personal_normals.indicator."""
    name = ind["label"] + (" (hier)" if on_yesterday else "")
    value, normal, unit, status = ind["value"], ind["normal"], ind["unit"], ind["status"]
    item = {"key": ind["key"], "name": name, "unit": unit, "status": status, "tone": tone(ind["key"], status),
            "value": value, "low": None, "high": None, "scale_min": None, "scale_max": None,
            "value_text": None, "normal_text": None}
    if normal is not None and value is not None and status is not None:
        direction = None if status == "within" else status
        item["value_text"], item["normal_text"] = value_and_band(value, normal, unit, direction)
        item["status_text"] = _STATUS_TEXT[status]
    elif normal is None:
        item["status_text"] = f"Pas encore de normale ({ind['reference_days']}/{pn.MIN_DAYS} jours)"
        step = 0.1 if unit == "°C" else 1.0
        item["value_text"] = None if value is None else _p(
            value if unit == "h" else round(value / step) * step, unit, step)
    else:
        item["status_text"] = "Pas de mesure"
        item["normal_text"] = value_and_band(normal["mean"], normal, unit, None)[1]
    if normal is not None:
        lo, hi = normal["low"], normal["high"]
        pad = (hi - lo) * 0.5 or 1.0
        smin = max(0.0, min(lo, value if value is not None else lo) - pad)
        smax = max(hi, value if value is not None else hi) + pad
        cap = _SCALE_MAX.get(unit)
        if cap is not None:
            smax = min(cap, smax)
        item.update(low=lo, high=hi, scale_min=round(smin, 2), scale_max=round(smax, 2))
    # Libellé de la bande, prêt à afficher (l'app n'ajoute aucun mot).
    item["band_text"] = None if item.get("normal_text") is None else "normale " + item["normal_text"]
    return item


# Calories et protéines : jugées sur la CIBLE d'hier (même source que les conseils), pas sur la normale.
_ON_TARGET = {"calories", "proteines"}
# Version du contenu de /api/health/today : à incrémenter à chaque changement de champs ou de
# textes. L'app refuse un cache dont le schema diffère (pas de seed d'un autre format).
SCHEMA = 4   # 4 : « (estimé) » sur calories / protéines d'hier (lot 6b)
ADVICE_EMPTY_TEXT = "Rien à signaler : aucun écart défavorable aujourd'hui."
# Données manquantes rédigées : code (health_advice) → texte affiché tel quel + action de l'app
# (None = pas de bouton). Code inconnu → KeyError → section advice en erreur explicite.
MISSING_DATA = {
    "meals_yesterday":  ("Repas d'hier non saisis", "meals"),
    "checkin_today":    ("Check-in du matin non fait", "checkin"),
    "nutrition_target": ("Cible nutritionnelle non définie", None),
}


def target_item(item: dict, target: float | None, estimated: bool = False) -> dict:
    """Ligne calories / protéines comparée à la cible. value_text inchangé ; bande 0 → cible ;
    « N % de ta cible » (tronqué) ; favorable si ≥ 100 %, sinon neutral (les écarts sont des conseils).
    Jour estimé (lot 6b) : « N % de ta cible (estimé) »."""
    out = dict(item, reference="target", normal_text=None, band_text=None, low=None, high=None,
               scale_min=None, scale_max=None, status=None, tone="neutral")
    if target is None or target <= 0:
        out["status_text"] = "Cible indisponible"
        return out
    cible = "cible " + _p(float(round(target)), item["unit"], 1.0)
    out.update(normal_text=cible, band_text=cible, low=0.0, high=float(target), scale_min=0.0)
    value = item["value"]
    if value is None:
        out.update(status_text="Pas de mesure", scale_max=round(float(target) * 1.25, 2))
        return out
    pct = int(value / target * 100)
    out.update(status="below" if pct < 100 else "above", tone="favorable" if pct >= 100 else "neutral",
               status_text=f"{_p(float(pct), '%', 1.0)} de ta cible" + (" (estimé)" if estimated else ""),
               scale_max=round(max(float(target), float(value)) * 1.25, 2))
    return out


def build_normals(today: str, recovery: list[dict], nutrition: list[dict],
                  target: dict | None = None) -> list[dict]:
    """target = cible d'hier {calories, proteines} (resolve_daily_target) ou None (indisponible)."""
    yesterday = _prev(today)
    now = {i["key"]: i for i in pn.compute_normals(today, recovery, nutrition, today=today)["indicators"]}
    yday = {i["key"]: i for i in pn.compute_normals(yesterday, recovery, nutrition, today=today)["indicators"]}
    yday_estimated = any(str(r.get("date"))[:10] == yesterday and r.get("estimated") for r in nutrition)
    items = []
    for k, *_ in pn.INDICATORS:
        on_yday = shows_yesterday(k, now[k]["value"])
        item = normal_item(yday[k] if on_yday else now[k], on_yday)
        if k in _ON_TARGET:
            item = target_item(item, (target or {}).get(k), yday_estimated)
        items.append(item)
    return items


def _yesterday_target(today: str) -> dict | None:
    """Cible d'hier, même fonction que les conseils. Indisponible → None, loggé (lignes « Cible indisponible »)."""
    from nutrition import resolve_daily_target
    try:
        return resolve_daily_target(_prev(today))
    except Exception as e:
        logger.warning("health/today : cible nutrition d'hier indisponible : %s", e)
        return None


# ── Récupération ──────────────────────────────────────────────────────────────
# Énergie active d'hier (lot 6i) : le libellé dit pourquoi la pénalité s'applique ou non (day_kind d'hier).
_ACTIVE_ENERGY_TEXT = {
    "training_day": "Énergie active d'hier : aucun effet (jour d'entraînement)",
    "below_limit":  "Énergie active d'hier : aucun effet",
    "no_measure":   "Énergie active d'hier : aucun effet (pas de mesure)",
    "unavailable":  "Énergie active d'hier : indisponible",
}


def _component_label(c: dict) -> str:
    if c["key"] == "subjective" and c.get("signal") == "fatigue_perceived":
        return "Fatigue perçue"
    return _MODULE_LABEL.get(c["key"], c["key"])


def component_phrase(c: dict, normals: dict[str, dict]) -> str:
    """Phrase des listes « pèse / tient » : « sujet : impact »."""
    subject, impact = component_parts(c, normals)
    return subject if impact is None else f"{subject} : {impact}"


def brief_phrase(c: dict, normals: dict[str, dict]) -> str:
    """Forme du brief (lot 6i) : « fatigue perçue 7/10 (−4,8 pts) » — minuscule initiale sauf sigle
    (HRV, FC repos), impact entre parenthèses."""
    subject, impact = component_parts(c, normals)
    if len(subject) > 1 and not subject[1].isupper():
        subject = subject[0].lower() + subject[1:]
    return subject if impact is None else f"{subject} ({impact})"


def component_parts(c: dict, normals: dict[str, dict]) -> tuple[str, str | None]:
    """(sujet, impact) : (« HRV 58 ms », « +4,4 pts ») ; sans mesure du jour : « Charge d'entraînement : −2,7 pts » ;
    module sans donnée aujourd'hui (impact None) : « Nutrition : pas de donnée aujourd'hui ».
    Jamais « ta normale » (lot 6i) : aucun module ne note son score contre la normale personnelle
    (HRV et FC repos : moyenne 7 j ; sommeil, fatigue : échelle ou cible fixe ; voir
    readiness._score_*) — l'écart à la normale vit dans « Comparé à ta normale », pas ici.
    Si un module vient à noter contre la normale, le citer ici pour lui seul."""
    if c["key"] == "active_energy" and c.get("reason") in _ACTIVE_ENERGY_TEXT:
        return _ACTIVE_ENERGY_TEXT[c["reason"]], None
    label = _component_label(c)
    if c.get("impact") is None:
        return f"{label} : pas de donnée aujourd'hui", None
    ind_key = (c.get("indicator") or {}).get("key")
    ind = normals.get(ind_key) if ind_key else None
    if ind and ind["value"] is not None:
        if ind["normal"] is not None and ind["status"]:     # même arrondi que « Comparé à ta normale »
            v = value_and_band(ind["value"], ind["normal"], ind["unit"],
                               None if ind["status"] == "within" else ind["status"])[0]
        else:
            step = 0.1 if ind["unit"] == "°C" else 1.0
            v = _p(ind["value"] if ind["unit"] == "h" else round(ind["value"] / step) * step, ind["unit"], step)
        return f"{label} {v}", _pts(c["impact"])
    return label, _pts(c["impact"])


def build_recovery(readiness: dict, normals: dict[str, dict], yesterday_score: float | None) -> dict:
    if readiness.get("score") is None:
        return {"score": None, "verdict": None, "verdict_label": None, "reason": readiness.get("reason") or "no_signal_today",
                "text": readiness.get("why"), "normal_text": None, "yesterday": yesterday_score,
                "yesterday_text": None if yesterday_score is None else f"Hier : {round(yesterday_score)}",
                "weighs": [], "holds": [], "weighs_brief": [], "holds_brief": []}
    comps = [c for c in readiness.get("components") or []
             if c.get("impact") is not None and abs(c["impact"]) >= MIN_IMPACT]
    weighs = sorted((c for c in comps if c["side"] == "weighs"), key=lambda c: c["impact"])[:MAX_PER_SIDE]
    holds = sorted((c for c in comps if c["side"] == "holds"), key=lambda c: -c["impact"])[:MAX_PER_SIDE]
    normal = readiness.get("normal")
    normal_text = None
    if normal is not None:
        s = readiness["score"]
        direction = "below" if s < normal["low"] else "above" if s > normal["high"] else None
        normal_text = "Ta normale : " + value_and_band(s, normal, "", direction)[1]
    return {
        "score":          readiness["score"],
        "verdict":        readiness.get("verdict"),     # go | moderate | rest (couleur de l'anneau)
        "verdict_label":  readiness.get("verdict_label"),
        "normal_text":    normal_text,
        "yesterday":      yesterday_score,
        "yesterday_text": None if yesterday_score is None else f"Hier : {round(yesterday_score)}",
        "weighs":         [component_phrase(c, normals) for c in weighs],
        "holds":          [component_phrase(c, normals) for c in holds],
        # Mêmes composants, forme du brief (« fatigue perçue 7/10 (−4,8 pts) »).
        "weighs_brief":   [brief_phrase(c, normals) for c in weighs],
        "holds_brief":    [brief_phrase(c, normals) for c in holds],
    }


def _kcal(v: float) -> str:
    return _p(float(round(v)), "kcal", 1.0)


# ── Énergie ───────────────────────────────────────────────────────────────────
def build_energy(e: dict) -> dict:
    if e.get("error"):
        return {"state": "error", "title": "Bilan indisponible", "detail": e.get("message"),
                "reason": e["error"], "balance": None}
    spent = _kcal(e["tdee"])
    if e.get("intake") is None:
        return {"state": "no_meals", "title": "Aucun repas saisi aujourd'hui",
                "detail": f"Dépense estimée jusqu'ici : {spent}. Le bilan s'affiche dès ta première saisie.",
                "reason": "no_meals", "balance": None}
    bal = e["balance"]
    sign = "+" if bal >= 0 else "−"
    detail = f"Apports {_kcal(e['intake'])} · Dépense {spent} · Bilan {sign}{_kcal(abs(bal))}"
    if (e.get("tdee_progress") or 1) < 0.99:
        detail += f" (dépense comptée sur {int(e['tdee_progress'] * 100)} % de la journée)"
    return {"state": "ok", "title": _ENERGY_TITLE.get(e.get("balance_status"), "Bilan du jour"),
            "detail": detail, "reason": None, "balance": bal}


# ── Agrégat ───────────────────────────────────────────────────────────────────
def _normal_inputs(shared: dict) -> tuple[list, list]:
    if "rows" not in shared:
        shared["rows"] = (db.get_recovery_logs(limit=pn.WINDOW_DAYS + 5, strict=True),
                          db.get_nutrition_daily_full(days=pn.WINDOW_DAYS + 3, strict=True))
    return shared["rows"]


def recovery_today(today: str | None = None, shared: dict | None = None) -> dict:
    """Section recovery (score, verdict, pèse / tient) — source unique de ces textes, aussi
    pour le brief du matin. Lève si une lecture échoue (l'appelant décide de l'état)."""
    import readiness
    from correlations import _strict_rows
    today = today or _today_mtl()
    rec, nut = _normal_inputs(shared if shared is not None else {})
    normals = {i["key"]: i for i in pn.compute_normals(today, rec, nut, today=today)["indicators"]}
    yday = next((r for r in _strict_rows("readiness_daily", "date, score", _prev(today))
                 if str(r.get("date"))[:10] == _prev(today)), None)
    return build_recovery(readiness.compute(), normals,
                          float(yday["score"]) if yday and yday.get("score") is not None else None)


def get_today() -> dict:
    today = _today_mtl()
    shared: dict = {}

    def normals_section():
        rec, nut = _normal_inputs(shared)
        return {"items": build_normals(today, rec, nut, _yesterday_target(today))}

    def recovery_section():
        return recovery_today(today, shared)

    def advice_section():
        from health_advice import get_advice
        a = get_advice()
        out = {k: a[k] for k in ("advice", "missing_data", "training_today", "correlations_available")}
        out["advice_empty_text"] = ADVICE_EMPTY_TEXT    # affiché tel quel quand advice est vide
        out["missing_data"] = [{"code": c, "text": MISSING_DATA[c][0], "action": MISSING_DATA[c][1]}
                               for c in a["missing_data"]]
        return out

    def energy_section():
        import energy
        return build_energy(energy.compute_energy_daily(today, strict=True))

    return {
        "schema":   SCHEMA,
        "date":     today,
        "recovery": _section("recovery", recovery_section),
        "advice":   _section("advice", advice_section),
        "normals":  _section("normals", normals_section),
        "energy":   _section("energy", energy_section),
    }
