from flask import Blueprint, jsonify, request
import logging

logger = logging.getLogger("trainingos")
nutrition_bp = Blueprint("nutrition", __name__)


@nutrition_bp.route("/api/nutrition/add", methods=["POST"])
def api_nutrition_add():
    from nutrition import (add_entry as nutrition_add_entry, get_today_totals)
    data  = request.get_json() or {}
    if not data.get("nom", "").strip():
        return jsonify({"error": "nom requis"}), 422
    calories_val = float(data.get("calories", 0))
    if calories_val < 0:
        return jsonify({"error": "calories ne peut pas être négatif"}), 422
    for field in ("proteines", "glucides", "lipides"):
        val = float(data.get(field, 0))
        if val < 0 or val > 10000:
            return jsonify({"error": f"{field} invalide (0–10000)"}), 422
    # Jour du repas (carnet lot 6) : date explicite, sinon jour Montréal de logged_at (horodatage de
    # la saisie côté client, conservé tel quel par la file hors ligne), sinon aujourd'hui. Un repas
    # saisi à 23 h et rejoué après minuit reste sur son jour. Invalide ou futur → 422, jamais deviné.
    from datetime import date as _date
    from zoneinfo import ZoneInfo
    from utils import _parse_iso_aware, _today_mtl
    day, logged_at = data.get("date"), data.get("logged_at")
    try:
        when = (_parse_iso_aware(logged_at).astimezone(ZoneInfo("America/Montreal"))
                if logged_at is not None else None)
        if day is not None and not (isinstance(day, str) and len(day) == 10 and _date.fromisoformat(day)):
            raise ValueError(day)
    except (TypeError, ValueError):
        return jsonify({"error": "date (AAAA-MM-JJ) ou logged_at (ISO 8601 avec fuseau) invalide"}), 422
    entry_date = day or (when.date().isoformat() if when else _today_mtl())
    if entry_date > _today_mtl():
        return jsonify({"error": "date dans le futur"}), 422
    try:
        entry = nutrition_add_entry(
            nom       = data.get("nom", ""),
            calories  = calories_val,
            proteines = float(data.get("proteines", 0)),
            glucides  = float(data.get("glucides", 0)),
            lipides   = float(data.get("lipides", 0)),
            meal_type = data.get("meal_type"),
            source    = data.get("source", "manual"),
            date      = entry_date,
            heure     = when.strftime("%H:%M") if when else None,
        )
    except Exception as e:
        logger.error("nutrition_add insert failed: %s", e)
        return jsonify({"error": "Échec d'enregistrement — réessaie plus tard"}), 500
    import readiness as _readiness
    _readiness.invalidate_cache()
    return jsonify({"success": True, "entry": entry, "totals": get_today_totals()})


@nutrition_bp.route("/api/nutrition/estimate_yesterday", methods=["POST"])
def api_nutrition_estimate_yesterday():
    """Remplace le total nutrition de la veille par une estimation en % des cibles.
    Date explicite et estimation affichée pour iOS; veille MTL pour anciens clients.
    """
    from nutrition import replace_day_with_estimate, RealMealsExist
    data = request.get_json() or {}
    try:
        pct_cal  = float(data.get("pct_calories"))
        pct_prot = float(data.get("pct_proteines"))
    except (TypeError, ValueError):
        return jsonify({"error": "pct_calories et pct_proteines doivent être numériques"}), 422
    try:
        result = replace_day_with_estimate(
            pct_cal, pct_prot, date=data.get("date"),
            calories=data.get("calories"), proteines=data.get("proteines"),
            replace=data.get("replace", False), real=data.get("real", False),
        )
    except RealMealsExist as e:
        # Lot 6b : repas réels jamais écrasés sans replace=true explicite. Texte dans error
        # (comme les 422 de cette route, affiché tel quel par l'app), code machine dans code.
        return jsonify({"error": str(e), "code": "real_meals_exist", "count": e.count}), 409
    except ValueError as e:
        return jsonify({"error": str(e)}), 422
    import readiness as _readiness
    _readiness.invalidate_cache()
    return jsonify({"success": True, **result})


@nutrition_bp.route("/api/nutrition/delete", methods=["POST"])
def api_nutrition_delete():
    from nutrition import (delete_entry as nutrition_delete_entry, get_today_totals)
    data = request.get_json(silent=True) or {}
    ok   = nutrition_delete_entry(data.get("id", ""))
    import readiness as _readiness
    _readiness.invalidate_cache()
    return jsonify({"success": ok, "totals": get_today_totals()})


@nutrition_bp.route("/api/nutrition/edit", methods=["POST"])
def api_nutrition_edit():
    try:
        import db as _db
        from nutrition import get_today_totals
        data     = request.get_json(silent=True) or {}
        entry_id = data.get("id", "")
        if not entry_id:
            return jsonify({"error": "id manquant"}), 400
        patch = {k: data[k] for k in ("nom", "calories", "proteines", "glucides", "lipides", "quantity")
                 if k in data}
        ok = _db.update_nutrition_entry(entry_id, patch)
        import readiness as _readiness
        _readiness.invalidate_cache()
        return jsonify({"success": ok, "totals": get_today_totals()})
    except Exception:
        raise


@nutrition_bp.route("/api/nutrition/settings", methods=["POST"])
def api_nutrition_settings():
    from nutrition import (save_settings as save_nutrition_settings)
    data = request.get_json(silent=True) or {}

    # Lot B2.1 : plus de repli inventé (ex. glucides 235, lipides 75,
    # day_type.*.glucides 0, limite_calories 2400, day_type.*.calories 0).
    # La cible calorique est adaptative (compute_target_calories) ; les
    # champs legacy restent dans la DB tant que la migration n'a pas tourné,
    # mais le handler ne les écrase plus par un fallback silencieux. Clés
    # absentes du payload → None propagé → save_settings ne touche pas la
    # colonne.
    save_nutrition_settings(
        objectif_proteines=data.get("objectif_proteines"),
        nutrition_end_time=data.get("nutrition_end_time") or None,
    )
    return jsonify({"success": True})


# Phase B2.6 : /api/nutrition/tdee retiré — plus de consommateur iOS, et
# compute_dynamic_day_targets dead code. La compute_target_calories adaptative
# alimente directement l'app via /api/energy/daily et /api/stats/nutrition_history.


@nutrition_bp.route("/api/nutrition/adaptive-check", methods=["GET"])
def api_nutrition_adaptive_check():
    """
    Évalue la progression du poids sur 14 jours et propose ±150 kcal si nécessaire.
    Lecture seule — l'utilisateur applique l'ajustement manuellement.
    """
    from tdee import check_weight_progress, compute_target_calories
    from nutrition import load_settings

    settings = load_settings()
    goal     = settings.get("goal_phase") or "maintain"
    cal      = compute_target_calories()
    if cal is None:
        return jsonify({
            "available": False,
            "reason": "Moins de 7 jours de TDEE historique — cible adaptative indisponible.",
        })

    result = check_weight_progress(goal, cal)
    if result is None:
        return jsonify({
            "available": False,
            "reason": "Moins de 14 pesées — continue à enregistrer ton poids quotidiennement.",
        })
    return jsonify({"available": True, "current_target_kcal": cal, **result})


@nutrition_bp.route("/api/nutrition")
def api_nutrition_day():
    """Source de vérité unique pour les totaux du jour. Date locale passée par iOS."""
    import db as _db
    from datetime import datetime as _dt
    date_param = request.args.get("date", "").strip()
    try:
        _dt.strptime(date_param, "%Y-%m-%d")
        date = date_param
    except ValueError:
        if request.args.get("include_target") == "true":
            return jsonify({"error": "Date explicite requise (YYYY-MM-DD)"}), 422
        from utils import _today_mtl
        date = _today_mtl()
    entries = _db.get_nutrition_entries(date)
    target_payload = {}
    if request.args.get("include_target") == "true":
        from nutrition import resolve_daily_target
        try:
            target_payload["target"] = resolve_daily_target(date)
        except Exception:
            logger.warning("Nutrition target unavailable for %s", date, exc_info=True)
            target_payload.update(target=None, target_error="Cible nutrition indisponible. Vérifie tes réglages puis réessaie.")
    return jsonify({
        **target_payload,
        "date":          date,
        "calories":      round(sum(e.get("calories", 0) for e in entries)),
        "proteines":     round(sum(e.get("proteines", 0) for e in entries), 1),
        "glucides":      round(sum(e.get("glucides",  0) for e in entries), 1),
        "lipides":       round(sum(e.get("lipides",   0) for e in entries), 1),
        "entries_count": len(entries),
    })


@nutrition_bp.route("/api/nutrition_data")
def api_nutrition_data():
    from nutrition import (load_settings as load_nutrition_settings,
                           get_recent_days, _get_day_intensity)
    import db as _db
    from datetime import datetime as _dt
    date_param = request.args.get("date", "").strip()
    try:
        _dt.strptime(date_param, "%Y-%m-%d")
        today = date_param
    except (ValueError, Exception):
        from utils import _today_mtl
        today = _today_mtl()
    settings = load_nutrition_settings()
    entries  = _db.get_nutrition_entries(today)
    totals   = {
        "calories":  round(sum(e.get("calories", 0) for e in entries)),
        "proteines": round(sum(e.get("proteines", 0) for e in entries), 1),
        "glucides":  round(sum(e.get("glucides",  0) for e in entries), 1),
        "lipides":   round(sum(e.get("lipides",   0) for e in entries), 1),
    }
    days    = min(int(request.args.get("days", 7)), 90)
    history = get_recent_days(days)
    intensity, today_session = _get_day_intensity(today)
    return jsonify({
        "settings":      settings,
        "entries":       entries,
        "totals":        totals,
        "history":       history,
        "today_type":    intensity,
        "today_session": today_session,
    })


@nutrition_bp.route("/api/nutrition/quality", methods=["GET"])
def api_nutrition_quality():
    from readiness import _score_nutrition
    from utils import get_nutrition_time_context, _today_mtl
    score, details = _score_nutrition()
    ctx = get_nutrition_time_context(_today_mtl())
    normalized = min(100, int(round(score / 90.0 * 100))) if score > 0 else 0
    return jsonify({
        "score":        normalized,
        "cal_pct":      details.get("cal_pct"),
        "prot_pct":     details.get("prot_pct"),
        "is_too_early": ctx.get("is_too_early", False),
        "no_data":      details.get("no_data", False),
    })
