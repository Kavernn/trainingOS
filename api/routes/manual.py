"""Manuel de Vince (lot M2) : énoncés et événements de vie. Le serveur calcule et rédige ;
l'app affiche. Lecture stricte : base illisible = 503 explicite, jamais une liste vide trompeuse."""
import logging

from flask import Blueprint, jsonify, request

manual_bp = Blueprint("manual", __name__)
logger = logging.getLogger("trainingos.manual_route")


def _unavailable(e: Exception, what: str):
    logger.error("%s : lecture impossible : %s", what, e)
    return jsonify({"error": f"{what}_unavailable",
                    "message": "Données illisibles — Manuel non calculé, réessaie."}), 503


@manual_bp.route("/api/manual", methods=["GET"])
def api_manual():
    """?refresh=1 recalcule tout de suite (sinon : une fois par semaine, au premier appel après lundi)."""
    import manual
    try:
        return jsonify(manual.manual_payload(refresh=request.args.get("refresh") == "1"))
    except Exception as e:
        return _unavailable(e, "manual")


@manual_bp.route("/api/manual/<key>", methods=["GET"])
def api_manual_detail(key):
    import manual
    try:
        detail = manual.statement_detail(key)
    except Exception as e:
        return _unavailable(e, "manual")
    if detail is None:
        return jsonify({"error": "not_found", "message": "Énoncé inconnu."}), 404
    return jsonify(detail)


@manual_bp.route("/api/life_events", methods=["GET"])
def api_life_events():
    import manual
    try:
        return jsonify(manual.life_events_payload(request.args.get("start"), request.args.get("end")))
    except Exception as e:
        return _unavailable(e, "life_events")


def _write(fn, *args, created=False):
    try:
        row = fn(*args)
    except ValueError as e:
        return jsonify({"error": "invalid", "message": str(e)}), 422
    except LookupError:
        return jsonify({"error": "not_found", "message": "Événement inconnu."}), 404
    except Exception as e:
        logger.error("life_events : écriture impossible : %s", e)
        return jsonify({"error": "life_events_unavailable",
                        "message": "Événement non enregistré, réessaie."}), 503
    import manual
    if isinstance(row, dict):
        row = {**row, "display": manual.event_display(row)}
    return (jsonify({"event": row}), 201) if created else jsonify({"event": row})


@manual_bp.route("/api/life_events", methods=["POST"])
def api_life_events_create():
    import db
    return _write(db.create_life_event, request.get_json(silent=True) or {}, created=True)


@manual_bp.route("/api/life_events/<event_id>", methods=["PATCH"])
def api_life_events_update(event_id):
    import db
    return _write(db.update_life_event, event_id, request.get_json(silent=True) or {})


@manual_bp.route("/api/life_events/<event_id>", methods=["DELETE"])
def api_life_events_delete(event_id):
    import db
    resp = _write(db.delete_life_event, event_id)
    return resp if isinstance(resp, tuple) else jsonify({"ok": True})
