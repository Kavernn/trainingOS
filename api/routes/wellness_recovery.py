from flask import Blueprint, jsonify, request
from datetime import date
from utils import _today_mtl

wellness_recovery_bp = Blueprint("wellness_recovery", __name__)


@wellness_recovery_bp.route("/api/cardio_data")
def api_cardio_data():
    import db as _db
    log = _db.get_cardio_logs() or []
    return jsonify({"cardio_log": sorted(log, key=lambda x: x.get("date", ""), reverse=True)})

@wellness_recovery_bp.route("/api/log_cardio", methods=["POST"])
def api_log_cardio():
    import db as _db
    data = request.get_json(silent=True) or {}
    raw_dur = data.get("duration_min")
    raw_pace_s = data.get("pace_avg_seconds")
    entry = {
        "date":             data.get("date", _today_mtl()),
        "type":             data.get("type", "course"),
        "duration_min":     int(raw_dur) if raw_dur is not None else None,
        "distance_km":      data.get("distance_km"),
        "avg_pace":         data.get("avg_pace"),
        "avg_hr":           data.get("avg_hr"),
        "cadence":          data.get("cadence"),
        "calories":         data.get("calories"),
        "rpe":              data.get("rpe"),
        "notes":            data.get("notes", ""),
        "start_time":       data.get("start_time"),
        "end_time":         data.get("end_time"),
        "pace_avg_seconds": int(raw_pace_s) if raw_pace_s is not None else None,
        "gps_points":       data.get("gps_points"),
        "route_encoded":    data.get("route_encoded"),
        "coach_note":       data.get("coach_note"),
    }
    # Strip None values — don't overwrite existing columns with nulls
    entry = {k: v for k, v in entry.items() if v is not None}
    _db.insert_cardio_log(entry)
    return jsonify({"ok": True})

@wellness_recovery_bp.route("/api/delete_cardio", methods=["POST"])
def api_delete_cardio():
    import db as _db
    data = request.get_json(silent=True) or {}
    _db.delete_cardio_log(data.get("date", ""), data.get("type", ""))
    return jsonify({"ok": True})


@wellness_recovery_bp.route("/api/recovery_data")
def api_recovery_data():
    import db as _db
    log = _db.get_recovery_logs() or []
    return jsonify({"recovery_log": sorted(log, key=lambda x: x.get("date", ""), reverse=True)})

@wellness_recovery_bp.route("/api/log_recovery", methods=["POST"])
def api_log_recovery():
    # Merge par présence : un champ ABSENT du POST préserve l'existant en DB.
    # Un champ PRÉSENT (même à None) écrit la nouvelle valeur.
    # Sans ce merge, `.upsert()` brut écrit NULL sur les colonnes absentes du payload —
    # même piège que sets_json.
    import db as _db
    data     = request.get_json(silent=True) or {}
    date     = data.get("date", _today_mtl())
    logs     = _db.get_recovery_logs() or []
    existing = next((e for e in logs if e.get("date") == date), {})

    merged = dict(existing)
    merged["date"] = date

    MERGEABLE = (
        "sleep_hours", "resting_hr", "hrv",
        "steps", "active_energy",
        "hr_morning", "hr_post_workout", "hr_evening",
        "bedtime", "wake_time",
    )
    for field in MERGEABLE:
        if field in data:
            merged[field] = data[field]

    # CHECK constraint safeguards — colonnes 1-10 : 0 = non renseigné → NULL.
    # fatigue_perceived n'a pas de CHECK (migration 038) : accepte 0.
    if "sleep_quality" in data:
        v = data["sleep_quality"]; merged["sleep_quality"] = v if v else None
    if "soreness" in data:
        v = data["soreness"]; merged["soreness"] = v if v else None
    if "energy_pre" in data:
        v = data["energy_pre"]; merged["energy_pre"] = v if v else None
    if "fatigue_perceived" in data:
        v = data["fatigue_perceived"]; merged["fatigue_perceived"] = v if v is not None else None

    # Notes : préserver l'existante si le POST envoie une note vide
    # (cohérent avec la sémantique "champ absent" — pour effacer, UI dédiée).
    if data.get("notes"):
        merged["notes"] = data["notes"]

    # Source par champ (migration 109) : seuls les champs HealthKit que l'app DÉCLARE saisis
    # (manual_fields) sont protégés de la synchro. Requête sans déclaration (ancienne app,
    # check-in du matin) → aucun champ protégé : la synchro garde la main.
    from db_body import with_manual_fields
    merged["manual_fields"] = with_manual_fields(existing, data.get("manual_fields"))
    merged["source"] = "manual"

    ok = _db.upsert_recovery_log(merged)
    if not ok:
        return jsonify({"error": "Erreur base de données"}), 500
    from morning_brief import invalidate_cache as _mb_invalidate
    _mb_invalidate()
    return jsonify({"ok": True})

@wellness_recovery_bp.route("/api/delete_recovery", methods=["POST"])
def api_delete_recovery():
    import db as _db
    data = request.get_json(silent=True) or {}
    _db.delete_recovery_log(data.get("date", ""))
    from morning_brief import invalidate_cache as _mb_invalidate
    _mb_invalidate()
    return jsonify({"ok": True})


@wellness_recovery_bp.route("/api/health/normals")
def api_health_normals():
    """« Ta normale » de chaque indicateur pour une date (personal_normals).
    ?date=YYYY-MM-DD (défaut : aujourd'hui). Date invalide ou future → 400."""
    from personal_normals import get_normals
    raw = request.args.get("date") or _today_mtl()
    try:
        target = date.fromisoformat(raw)
    except ValueError:
        return jsonify({"error": "date invalide (YYYY-MM-DD)"}), 400
    if target > date.fromisoformat(_today_mtl()):
        return jsonify({"error": "date future"}), 400
    try:
        return jsonify(get_normals(target.isoformat()))
    except Exception as e:
        import logging
        logging.getLogger("trainingos.normals").error("health/normals %s : lecture impossible : %s", target, e)
        return jsonify({"error": "normals_unavailable",
                        "message": "Données santé illisibles — réessaie."}), 503


@wellness_recovery_bp.route("/api/health/advice")
def api_health_advice():
    """Conseils du jour (au plus 3) + missing_data. Erreur base / normales illisibles → 503,
    jamais de conseil inventé."""
    from health_advice import get_advice
    try:
        return jsonify(get_advice())
    except Exception as e:
        import logging
        logging.getLogger("trainingos.health_advice").error("health/advice : lecture impossible : %s", e)
        return jsonify({"error": "advice_unavailable",
                        "message": "Données santé illisibles — aucun conseil calculé, réessaie."}), 503


@wellness_recovery_bp.route("/api/health/today")
def api_health_today():
    """Écran Santé « Aujourd'hui » : recovery, advice, normals, energy, chacune {data} ou
    {error, reason}. Une section en panne n'efface pas les autres ; aucun cache."""
    from health_today import get_today
    return jsonify(get_today())


@wellness_recovery_bp.route("/api/health/indicator/<key>")
def api_health_indicator(key):
    """Écran Indicateur (lot 6e) : ?days=7|30|90 (défaut 30). Indicateur inconnu → 404 ;
    days invalide → 400 ; lecture des séries impossible → 503 (jamais de courbe inventée)."""
    import logging
    from health_indicator import get_indicator, UnknownIndicator
    try:
        days = int(request.args.get("days", 30))
    except ValueError:
        return jsonify({"error": "days doit valoir 7, 30 ou 90"}), 400
    try:
        return jsonify(get_indicator(key, days))
    except UnknownIndicator:
        return jsonify({"error": "indicateur inconnu"}), 404
    except ValueError as e:
        return jsonify({"error": str(e)}), 400
    except Exception as e:
        logging.getLogger("trainingos.health_indicator").error("health/indicator %s : %s", key, e)
        return jsonify({"error": "indicator_unavailable",
                        "message": "Données santé illisibles — réessaie."}), 503


@wellness_recovery_bp.route("/api/health/journal")
def api_health_journal():
    """Onglet Journal (lot 7) : ?days=1..90 (défaut 30), ?unit=kg|lbs (défaut lbs). Sections
    tiles / days / body {data} ou {error, reason} ; paramètre invalide → 400."""
    from health_journal import get_journal
    try:
        return jsonify(get_journal(int(request.args.get("days", 30)), request.args.get("unit", "lbs")))
    except ValueError as e:
        msg = str(e) if "unit" in str(e) else "days doit être compris entre 1 et 90"
        return jsonify({"error": msg}), 400


@wellness_recovery_bp.route("/api/health/weekly_summary")
def api_health_weekly_summary():
    """
    Résumés des N derniers jours (du plus récent au plus ancien).
    ?days=7  (défaut : 7)
    """
    from health_data import get_weekly_health_summary
    try:
        days = int(request.args.get("days", 7))
        days = max(1, min(days, 90))
    except ValueError:
        days = 7
    return jsonify(get_weekly_health_summary(days))
