"""GET /api/session_recap?date=YYYY-MM-DD[&session_type=morning|evening|bonus]

Récap d'une séance enregistrée, entièrement calculé et rédigé côté serveur (session_recap.build).
Sans session_type : toutes les séances du jour. Aucune séance → 404 explicite (jamais de récap inventé).
"""
import logging

from flask import Blueprint, jsonify, request

recap_bp = Blueprint("session_recap", __name__)
logger = logging.getLogger("trainingos")


@recap_bp.route("/api/session_recap", methods=["GET"])
def session_recap():
    import db as _db
    import session_recap as engine
    from deload import active_program_session_schemes
    from exercise_taxonomy import prescribed_scheme
    from session_names import canonical_session_name
    from utils import _today_mtl

    date = request.args.get("date") or _today_mtl()
    slot = (request.args.get("session_type") or "").strip().lower()
    sessions = [s for s in _db.get_today_sessions_all(date) if not slot or s.get("session_type") == slot]
    if not sessions:
        return jsonify({"error": "no_session", "date": date}), 404

    logs = []
    for s in sessions:
        bonus = s.get("session_type") == "bonus"
        logs += [{**l, "is_bonus": bonus} for l in _db.get_exercise_logs_for_session_with_names(s["id"])]
    if not logs:
        return jsonify({"error": "no_logs", "date": date}), 404

    names = list(dict.fromkeys(l["exercise_name"] for l in logs))
    info = _db.get_exercises_info_bulk(names)
    tracking = {n: (info.get(n) or {}).get("tracking_type") or "reps" for n in names}
    name = sessions[0].get("session_name") or ""
    active = active_program_session_schemes() or {}
    session_schemes = active.get(canonical_session_name(name)) or active.get(name) or {}
    schemes = {n: session_schemes.get(n) or prescribed_scheme(n, (info.get(n) or {}).get("default_scheme"), active)
               for n in names}

    past = _db.get_previous_sessions_by_name(date, name) if name else []
    past_logs = _db.get_exercise_history_grouped_by_session([p["id"] for p in past]) if past else {}
    for rows in past_logs.values():
        for r in rows:
            tracking.setdefault(r["exercise"], "reps")
    return jsonify(engine.build(
        date=date, session_name=name, display_name=canonical_session_name(name) or name,
        sessions=sessions, logs=logs, tracking=tracking, schemes=schemes,
        histories=_db.get_exercise_history_bulk(names, limit_per=20),
        past_sessions=past, past_logs=past_logs))
