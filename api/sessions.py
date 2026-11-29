from __future__ import annotations
import db
import logging
from datetime import datetime
from utils import _now_mtl

logger = logging.getLogger("trainingos.sessions")


def load_sessions() -> dict:
    try:
        rows = db.get_workout_sessions(limit=500)
        if isinstance(rows, list):
            result = {}
            counts: dict[str, int] = {}
            for row in rows:
                if not isinstance(row, dict):
                    continue
                date = row.get("date")
                if not date:
                    continue
                # Compte les slots filtrés (completed OR rpe not None) — même règle
                # que analytics_stats._aggregate_sessions_by_date, pour que /api/dashboard
                # et /api/stats_data produisent le même session_count sur les mêmes dates.
                if row.get("completed") or row.get("rpe") is not None:
                    counts[date] = counts.get(date, 0) + 1
                entry = {k: v for k, v in row.items() if k not in ("date", "id", "is_second", "user_id")}
                for field in ("rpe", "duration_min", "session_volume"):
                    if field in entry and entry[field] is not None:
                        entry[field] = float(entry[field])
                # Last-write-wins préservé (comportement historique). Les slots AM/PM
                # multiples se perdent dans entry, mais session_count ci-dessous les
                # restaure comme compte réel.
                result[date] = entry
            for date, entry in result.items():
                entry["session_count"] = counts.get(date, 0)
            return result
    except Exception as e:
        logger.error("load_sessions failed: %s", e)
    return {}


def log_session(
    date: str,
    rpe,
    comment: str,
    exos: list | None = None,
    duration_min=None,
    energy_pre=None,
    blocks: list | None = None,
    session_volume=None,
    total_reps=None,
    total_sets=None,
    session_name: str | None = None,
):
    """Log a workout session for the given date.

    Args:
        date:           ISO date string (YYYY-MM-DD).
        rpe:            Rate of perceived exertion.
        comment:        Free-text note.
        exos:           Legacy flat list of exercise names (strength only).
                        Ignored when *blocks* is provided.
        duration_min:   Total session duration in minutes.
        energy_pre:     Pre-workout energy level.
        blocks:         Ordered list of workout blocks (strength / hiit / cardio).
                        Each block is a dict with at least {"type": ..., "order": ...}.
        session_volume: Total volume lifted this session (lbs × reps).
        total_reps:     Total reps performed across all strength exercises.
        total_sets:     Total sets performed across all strength exercises.
    """
    patch: dict = {"completed": True}
    if rpe is not None:
        patch["rpe"] = rpe
    if comment is not None:
        patch["comment"] = comment
    if duration_min is not None:
        patch["duration_min"] = duration_min
    if energy_pre is not None:
        patch["energy_pre"] = energy_pre
    if session_name is not None:
        patch["session_name"] = session_name
    # session_volume / total_reps / total_sets are computed fields removed from
    # workout_sessions schema — do NOT include in Supabase patch

    try:
        existing = db.get_workout_session(date)
        if existing:
            db.update_workout_session(date, patch)
        else:
            db.create_workout_session(
                date,
                rpe=rpe,
                comment=comment,
                duration_min=duration_min,
                energy_pre=energy_pre,
                session_name=session_name,
            )
    except Exception as e:
        logger.error("log_session failed for %s: %s", date, e)


def log_bonus_session(
    date: str,
    rpe,
    comment: str,
    exos: list | None = None,
    duration_min=None,
    energy_pre=None,
    blocks: list | None = None,
    session_volume=None,
    total_reps=None,
    total_sets=None,
):
    """Log a bonus session (session_type='bonus') for the given date."""
    patch: dict = {"completed": True}
    if rpe is not None:
        patch["rpe"] = rpe
    if comment is not None:
        patch["comment"] = comment
    if duration_min is not None:
        patch["duration_min"] = duration_min
    if energy_pre is not None:
        patch["energy_pre"] = energy_pre
    # session_volume / total_reps / total_sets are computed fields removed from
    # workout_sessions schema — do NOT include in Supabase patch

    # Pas d'exception avalée : un échec d'écriture remonte (la route répond 500 explicite).
    existing = db.get_workout_session_bonus(date)
    if existing:
        written = db.update_workout_session_bonus(date, patch)
    else:
        written = db.create_workout_session(
            date,
            rpe=rpe,
            comment=comment,
            duration_min=duration_min,
            energy_pre=energy_pre,
            session_type="bonus",
        )
    if not written:
        raise RuntimeError(f"log_bonus_session: séance bonus du {date} non écrite")


def get_last_sessions(n: int = 10) -> list:
    try:
        rows = db.get_workout_sessions(limit=n)
        if isinstance(rows, list):
            return [r for r in rows if isinstance(r, dict) and "date" in r][:n]
    except Exception as e:
        logger.exception("get_last_sessions failed: %s", e)
    return []


def get_session_blocks(date: str) -> list:
    """Return the blocks list for a logged session.

    Falls back to a derived strength block when only the legacy flat exos list
    is present (pre-migration sessions).
    """
    sessions = load_sessions()
    entry = sessions.get(date, {})
    if "blocks" in entry:
        return entry["blocks"]
    exos = entry.get("exos", [])
    if exos:
        return [{"type": "strength", "order": 0, "exos": exos}]
    return []


def migrate_sessions_from_weights(weights: dict) -> int:
    return 0
