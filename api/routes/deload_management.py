from datetime import date, timedelta
from flask import Blueprint, jsonify, request

import db
from deload import desactiver_deload
from utils import _today_mtl

deload_management_bp = Blueprint("deload_management", __name__)


@deload_management_bp.route("/api/deload/status", methods=["GET"])
def api_deload_status():
    """État courant lu depuis deload_periods (migration 080).
    La forme du payload est préservée pour l'iOS existant : `active`,
    `started_at`, `reason`, `duration_days`, `ends_at`, `days_remaining`,
    `last_completed`. `ends_at` = `scheduled_end` (alias legacy)."""
    period = db.get_active_deload_period()
    last_completed = db.get_last_completed_deload()

    if period is None:
        return jsonify({
            "active":         False,
            "started_at":     None,
            "reason":         None,
            "duration_days":  None,
            "ends_at":        None,
            "days_remaining": None,
            "last_completed": last_completed,
        })

    started_at = period.get("started_at")
    duration_days = period.get("duration_days")
    scheduled_end = period.get("scheduled_end")
    days_remaining = None
    try:
        if scheduled_end:
            end = date.fromisoformat(str(scheduled_end)[:10])
            days_remaining = max(0, (end - date.fromisoformat(_today_mtl())).days)
    except Exception:
        pass

    return jsonify({
        "active":         True,
        "started_at":     started_at,
        "reason":         period.get("reason"),
        "duration_days":  duration_days,
        "ends_at":        scheduled_end,
        "days_remaining": days_remaining,
        "last_completed": last_completed,
    })


@deload_management_bp.route("/api/deload/activate", methods=["POST"])
def api_deload_activate():
    """Stats « activer maintenant » : décharge dès aujourd'hui, MÊME logique (refus,
    messages, payload relu) que « je prends ma décharge » — voir _take_deload."""
    body = request.get_json(silent=True) or {}
    try:
        duration_days = int(body.get("duration_days") or 7)
    except (TypeError, ValueError):
        return jsonify({"error": "duration_days invalide"}), 400
    if duration_days < 1 or duration_days > 21:
        return jsonify({"error": "duration_days doit être entre 1 et 21"}), 400
    reason = (body.get("reason") or "Repos volontaire").strip()
    return _take_deload(_today_mtl(), starts_today=True, duration_days=duration_days, reason=reason)


@deload_management_bp.route("/api/deload/deactivate", methods=["POST"])
def api_deload_deactivate():
    desactiver_deload()
    return jsonify({"ok": True, "completed_at": _today_mtl()})


# ── Mésocycle + décharge VOLONTAIRE (lot 4) ─────────────────────────────────
# Horloge unique : utils._resolve_cycle_start (cycle_start_date du programme actif).
# « Je prends ma décharge » = ligne deload_periods de lundi prochain à dimanche ;
# pendant cette semaine la logique de décharge EXISTANTE s'applique (is_deload_day →
# phase « deload », analyser_deload → prescription calculer_poids_deload) ; le
# lendemain de sa fin, le nouveau cycle démarre au lundi (calcul à la lecture).

def _monday(day: date) -> date:
    return day - timedelta(days=day.weekday())


def _planned_deload(today: str) -> dict | None:
    """Décharge planifiée pas encore commencée (started_at > aujourd'hui)."""
    return next((p for p in db.get_deload_periods() or []
                 if not p.get("completed_at") and str(p.get("started_at"))[:10] > today), None)


def _window(period: dict | None) -> dict | None:
    if not period:
        return None
    return {"start": str(period["started_at"])[:10], "end": str(period["scheduled_end"])[:10]}


def _mesocycle_payload() -> dict:
    from utils import _resolve_cycle_start, get_mesocycle_info
    from deload import analyser_deload, deload_suggestion
    from weights import load_weights
    today = _today_mtl()
    start, db_error = _resolve_cycle_start()
    if db_error:
        raise RuntimeError("Mésocycle illisible")
    info = get_mesocycle_info() if start else None
    cycle = None
    if info is not None:
        cycle = {"start": start.isoformat(), "week": info["week"], "phase": info["phase"],
                 "phase_label": info["phase_label"], "rpe_target": info["rpe_target"],
                 "note": info["note"], "is_deload_today": info["is_deload_today"]}
    return {
        "today": today,
        "cycle": cycle,                                   # None = pas de mésocycle
        "deload": {"active": _window(db.get_active_deload_period()),
                   "planned": _window(_planned_deload(today))},
        "suggestion": deload_suggestion(analyser_deload(load_weights())),
    }


def _payload_or_error():
    try:
        return jsonify(_mesocycle_payload())
    except Exception as e:
        import logging
        logging.getLogger("trainingos").warning("mesocycle payload: %s", e)
        return jsonify({"error": "Mésocycle illisible"}), 503


@deload_management_bp.route("/api/mesocycle", methods=["GET"])
def api_mesocycle():
    """Semaine + phase (horloge unique), décharge active / planifiée, suggestion."""
    return _payload_or_error()


@deload_management_bp.route("/api/mesocycle/start", methods=["POST"])
def api_mesocycle_start():
    """Démarre un mésocycle au lundi de la semaine courante (ou de `date` fournie)."""
    data = request.get_json(silent=True) or {}
    try:
        day = date.fromisoformat(data.get("date") or _today_mtl())
    except ValueError:
        return jsonify({"error": "date invalide"}), 400
    if not db.set_cycle_start_date(_monday(day).isoformat()):
        return jsonify({"error": "Début de mésocycle non enregistré"}), 500
    return _payload_or_error()


def _take_deload(today: str, *, starts_today: bool, duration_days: int, reason: str):
    """Logique UNIQUE de prise de décharge : « je prends ma décharge » (lundi prochain)
    et Stats « activer maintenant » (aujourd'hui). Refus explicites AVANT écriture —
    jamais d'erreur brute de l'index « une seule décharge ouverte »."""
    from utils import _resolve_cycle_start
    start, db_error = _resolve_cycle_start()
    if db_error:
        return jsonify({"error": "Mésocycle illisible — rien n'a été planifié"}), 503
    if start is None:
        return jsonify({"error": "Aucun mésocycle en cours : démarre-le d'abord."}), 409
    if db.get_active_deload_period() is not None:
        return jsonify({"error": "Une décharge est déjà en cours."}), 409
    if _planned_deload(today) is not None:
        return jsonify({"error": "Une décharge est déjà planifiée."}), 409
    if not db.close_overdue_deload_periods(today):
        return jsonify({"error": "Décharge précédente non clôturée — rien n'a été planifié"}), 500
    day = date.fromisoformat(today)
    started_at = day if starts_today else _monday(day) + timedelta(days=7)
    if not db.insert_deload_period(started_at=started_at.isoformat(), duration_days=duration_days,
                                   reason=reason):
        return jsonify({"error": "Décharge non planifiée"}), 500
    return _payload_or_error()


@deload_management_bp.route("/api/mesocycle/deload", methods=["POST"])
def api_mesocycle_plan_deload():
    """« Je prends ma décharge » : semaine suivante (lundi → dimanche) en décharge."""
    return _take_deload(_today_mtl(), starts_today=False, duration_days=6,
                        reason="Décharge volontaire (planifiée)")


@deload_management_bp.route("/api/mesocycle/deload/cancel", methods=["POST"])
def api_mesocycle_cancel_deload():
    """Annule la décharge planifiée tant qu'elle n'a pas commencé."""
    today = _today_mtl()
    if _planned_deload(today) is None:
        if db.get_active_deload_period() is not None:
            return jsonify({"error": "La décharge a déjà commencé : elle ne s'annule plus."}), 409
        return jsonify({"error": "Aucune décharge planifiée."}), 409
    if db.delete_planned_deload_period(today) < 1:
        return jsonify({"error": "Annulation non enregistrée"}), 500
    return _payload_or_error()
