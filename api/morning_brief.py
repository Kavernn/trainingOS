import logging
import time as _time

from planner import day_kind, get_today_date

logger = logging.getLogger("trainingos.morning_brief")

_CACHE: dict = {}
_CACHE_TTL = 5 * 60  # 5 min — absorbs burst calls; Watch sync propagates on next miss


def invalidate_cache() -> None:
    """Vide le cache local pour forcer un recalcul au prochain appel.
    Appelé par les mutations qui modifient un signal lu par get_morning_brief
    (recovery_logs, nutrition, mood/pss, workout_sessions...)."""
    _CACHE.clear()


HEAVY = {"Push A", "Push B", "Pull A", "Pull B + Full Body", "Legs"}
LIGHT = {"Yoga / Tai Chi", "Recovery"}


def _intensity(session):
    if session in HEAVY:
        return "heavy"
    if session in LIGHT:
        return "light"
    return "moderate"  # HIIT, Cardio, etc.


def get_morning_brief():
    now    = _time.time()
    day    = get_today_date()
    cached = _CACHE.get("result")
    # Brief d'un autre jour (Montréal) jamais servi, même dans les 5 min après minuit.
    if cached and cached.get("day") == day and (now - cached["ts"]) < _CACHE_TTL:
        return cached["data"]

    # Planning illisible → brief quand même (readiness complète), séance null + raison :
    # aucune séance ni intensité inventée, pas de 500 pour un échec du planning seul.
    today = intensity = session_error = None
    try:
        today = day_kind(get_today_date())["planned_morning"] or "Repos"
        intensity = _intensity(today)
    except Exception as e:
        logger.warning("morning_brief : planning illisible : %s", e)
        session_error = str(e)[:200] or type(e).__name__
    # Lot 5b : source = readiness (verdict + composants), mêmes textes que /api/health/today.
    # L'Équilibre de vie n'entre plus dans le brief (réservé à Santé mentale).
    try:
        from health_today import recovery_today
        recovery = recovery_today()
    except Exception as e:
        logger.warning("morning_brief : readiness illisible : %s", e)
        recovery = None
    rec, msg = _evaluate(recovery)

    # Spirit signals — yesterday's practice (metadata only)
    breathwork_yesterday = False
    meditation_yesterday = False
    try:
        from datetime import date, timedelta
        import db as _db
        from utils import _today_mtl as _tmtl
        yesterday = (date.fromisoformat(_tmtl()) - timedelta(days=1)).isoformat()
        spirit = _db.get_spirit_metadata(days=2)
        breathwork_yesterday = yesterday in spirit.get("days_with_breathwork", [])
        meditation_yesterday = yesterday in spirit.get("days_with_meditation", [])
    except Exception as e:
        logger.exception("morning_brief spirit fetch failed: %s", e)

    # Engagement streak for momentum trigger (daily_brief)
    engagement_streak = 0
    try:
        from routes.ritual import _engagement_streak
        engagement_streak = _engagement_streak()
    except Exception as e:
        logger.exception("morning_brief engagement_streak failed: %s", e)

    result = {
        "date":                  get_today_date(),
        "session_today":         today,
        "session_intensity":     intensity,
        "session_error":         session_error,   # null sauf planning illisible (session_today null)
        "recommendation":        rec,      # "go" | "go_caution" | "defer" | "unknown" (readiness absente)
        "message":               msg,
        "adjustments":           [],       # plus de drapeaux d'Équilibre de vie
        # Nouveaux champs (lot 5b) — textes identiques à /api/health/today recovery.
        "readiness_score":       recovery.get("score") if recovery else None,
        "readiness_verdict":     recovery.get("verdict_label") if recovery else None,
        "readiness_weighs":      recovery.get("weighs", []) if recovery else [],
        "readiness_holds":       recovery.get("holds", []) if recovery else [],
        "breathwork_yesterday":  breathwork_yesterday,
        "meditation_yesterday":  meditation_yesterday,
        "engagement_streak":     engagement_streak,
    }
    _CACHE["result"] = {"data": result, "ts": now, "day": day}
    return result


_RECOMMENDATION = {"go": "go", "moderate": "go_caution", "rest": "defer"}


def _evaluate(recovery: dict | None) -> tuple[str, str]:
    """Recommandation + message à partir de la section recovery de /api/health/today.
    Absente (lecture impossible) ou sans score → "unknown", jamais une recommandation inventée.
    Message : verdict, puis l'élément qui pèse et celui qui tient le plus, textes serveur tels quels."""
    if recovery is None:
        return "unknown", "Récupération indisponible pour l'instant."
    if recovery.get("score") is None or not recovery.get("verdict"):
        return "unknown", recovery.get("text") or "Données limitées."
    parts = [f"{recovery['verdict_label']} — récupération {recovery['score']}."]
    if recovery.get("weighs"):
        parts.append(f"Pèse le plus : {recovery['weighs'][0]}.")
    if recovery.get("holds"):
        parts.append(f"Tient le plus : {recovery['holds'][0]}.")
    return _RECOMMENDATION.get(recovery["verdict"], "unknown"), " ".join(parts)
