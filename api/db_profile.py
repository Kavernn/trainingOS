from __future__ import annotations
import json
import logging
from typing import Dict, List, Optional
import db_core
from utils import _today_mtl


def get_profile() -> dict:
    """Return the single user_profile row as a dict."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}

    def _do() -> dict:
        resp = (
            db_core._client.table("user_profile")
            .select("*")
            .eq("id", 1)
            .limit(1)
            .execute()
        )
        return (resp.data[0] if resp and resp.data else None) or {}

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.warning("get_profile retry error: %s", e2)
                return {}
        db_core.logger.warning("get_profile error: %s", e)
        return {}


def update_profile(patch: dict) -> bool:
    """Update the user profile. Creates the row if it does not yet exist."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        payload = {**patch, "id": 1, "updated_at": db_core._now_iso()}
        resp = (
            db_core._client.table("user_profile")
            .upsert(payload, on_conflict="id")
            .execute()
        )
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("update_profile retry error: %s", e2)
                return False
        db_core.logger.error("update_profile error: %s", e)
        return False


def get_coach_memory() -> list:
    """Return the coach memory entries stored in user_profile."""
    profile = get_profile()
    raw = profile.get("coach_memory")
    if isinstance(raw, list):
        return raw
    if isinstance(raw, str):
        try:
            return json.loads(raw)
        except Exception:
            pass
    return []


def save_coach_memory(entries: list) -> bool:
    """Persist coach memory entries into user_profile.coach_memory."""
    return update_profile({"coach_memory": entries})


# ---------------------------------------------------------------------------
# Nutrition
# ---------------------------------------------------------------------------

def get_nutrition_settings() -> dict:
    """Return nutrition settings (single row, Supabase only)."""
    _default = {"calorie_limit": 2000, "protein_target": 150}
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return _default

    def _do() -> dict:
        resp = (
            db_core._client.table("nutrition_settings")
            .select("*")
            .eq("id", 1)
            .limit(1)
            .execute()
        )
        return (resp.data[0] if resp and resp.data else None) or _default

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.warning("get_nutrition_settings retry error: %s", e2)
                return _default
        db_core.logger.warning("get_nutrition_settings error: %s", e)
        return _default


def update_nutrition_settings(patch: dict) -> bool:
    """Update nutrition settings row (Supabase only)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase client not available")

    def _do() -> bool:
        payload = {**patch, "id": 1, "updated_at": db_core._now_iso()}
        resp = (
            db_core._client.table("nutrition_settings")
            .upsert(payload, on_conflict="id")
            .execute()
        )
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("update_nutrition_settings retry error: %s", e2)
                return False
        db_core.logger.error("update_nutrition_settings error: %s", e)
        return False


# ---------------------------------------------------------------------------
# Nutrition entries
# ---------------------------------------------------------------------------

def get_nutrition_entries(date: str, *, strict: bool = False) -> List[dict]:
    """Return nutrition entries for a specific date, ordered by insertion time.
    strict=True : base indisponible ou erreur → exception (jamais [] confondu avec « aucun repas »)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict:
            raise RuntimeError("nutrition_entries unavailable")
        return []

    def _do() -> List[dict]:
        resp = (
            db_core._client.table("nutrition_entries")
            .select("id,date,nom,calories,proteines,glucides,lipides,heure,source")
            .eq("date", date)
            .order("heure")
            .execute()
        )
        return resp.data or []

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_nutrition_entries retry error: %s", e2)
                if strict:
                    raise
                return []
        db_core.logger.error("get_nutrition_entries error: %s", e)
        if strict:
            raise
        return []


def get_nutrition_entries_recent(n: int = 7) -> List[dict]:
    """Return one summary row per day for the last n distinct days.

    Returns [{"date": ..., "calories": ..., "proteines": ..., "glucides": ..., "lipides": ..., "nb": ...}, ...] newest first.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> List[dict]:
        from datetime import date as _date, timedelta
        cutoff = (_date.fromisoformat(_today_mtl()) - timedelta(days=n * 2)).isoformat()
        resp = (
            db_core._client.table("nutrition_entries")
            .select("date, calories, proteines, glucides, lipides")
            .gte("date", cutoff)
            .order("date", desc=True)
            .execute()
        )
        rows = resp.data or []
        # Group by date, keep only n distinct days
        seen: dict = {}
        for row in rows:
            d = row["date"]
            if d not in seen:
                seen[d] = {"date": d, "calories": 0, "proteines": 0.0, "glucides": 0.0, "lipides": 0.0, "nb": 0}
            seen[d]["calories"]  += row.get("calories", 0)
            seen[d]["proteines"] += row.get("proteines", 0)
            seen[d]["glucides"]  += row.get("glucides", 0)
            seen[d]["lipides"]   += row.get("lipides", 0)
            seen[d]["nb"] += 1
        sorted_days = sorted(seen.values(), key=lambda x: x["date"], reverse=True)[:n]
        for day in sorted_days:
            day["calories"]  = round(day["calories"])
            day["proteines"] = round(day["proteines"], 1)
            day["glucides"]  = round(day["glucides"], 1)
            day["lipides"]   = round(day["lipides"], 1)
        return sorted_days

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_nutrition_entries_recent retry error: %s", e2)
                return []
        db_core.logger.error("get_nutrition_entries_recent error: %s", e)
        return []


def insert_nutrition_entry(data: dict) -> dict:
    """Insert a nutrition entry. Returns the saved entry (with id).

    Uses upsert on_conflict="id" so retries (network lag, double-tap) are safe:
    same UUID → same row, no calorie duplication.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return data

    def _do() -> dict:
        resp = db_core._client.table("nutrition_entries").upsert(data, on_conflict="id").execute()
        return resp.data[0] if resp.data else data

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("insert_nutrition_entry retry error: %s", e2)
                raise
        db_core.logger.error("insert_nutrition_entry error: %s", e)
        raise


def delete_nutrition_entry(entry_id: str) -> bool:
    """Delete a nutrition entry by id. Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = db_core._client.table("nutrition_entries").delete().eq("id", entry_id).execute()
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_nutrition_entry retry error: %s", e2)
                return False
        db_core.logger.error("delete_nutrition_entry error: %s", e)
        return False


def delete_nutrition_entries_for_date(date: str) -> bool:
    """Delete ALL nutrition entries for a specific date. Returns True on success
    (aussi True quand aucune entry n'existait — l'état cible est "veille vide").
    Returns False si offline / erreur DB — le caller doit fail loud dans ce cas.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = db_core._client.table("nutrition_entries").delete().eq("date", date).execute()
        return resp.data is not None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_nutrition_entries_for_date retry error: %s", e2)
                return False
        db_core.logger.error("delete_nutrition_entries_for_date error: %s", e)
        return False


def update_nutrition_entry(entry_id: str, patch: dict) -> bool:
    """Update fields of a nutrition entry by id. Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = db_core._client.table("nutrition_entries").update(patch).eq("id", entry_id).execute()
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("update_nutrition_entry retry error: %s", e2)
                return False
        db_core.logger.error("update_nutrition_entry error: %s", e)
        return False



# ---------------------------------------------------------------------------
# Deload periods — historique des décharges volontaires (migration 080)
# ---------------------------------------------------------------------------
# Remplace deload_state (single-row). Chaque décharge = une ligne.
# Fenêtre effective : [started_at, COALESCE(completed_at, scheduled_end)].
# Décharge active = completed_at IS NULL (unique via index partiel).

def get_active_deload_period() -> Optional[dict]:
    """Return the deload row EN COURS aujourd'hui, or None.

    En cours = completed_at IS NULL ET started_at ≤ aujourd'hui ≤ scheduled_end.
    Une décharge planifiée pas encore commencée, ou dont la fin prévue est passée
    sans arrêt manuel, n'est pas « active » (même fenêtre que is_deload_day).
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None
    today = _today_mtl()

    def _do() -> Optional[dict]:
        resp = (
            db_core._client.table("deload_periods")
            .select("*")
            .is_("completed_at", "null")
            .lte("started_at", today)
            .gte("scheduled_end", today)
            .limit(1)
            .execute()
        )
        rows = resp.data or []
        return rows[0] if rows else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_active_deload_period retry error: %s", e2)
                return None
        db_core.logger.error("get_active_deload_period error: %s", e)
        return None


def get_deload_periods() -> List[dict]:
    """Return all deload periods (oldest first).
    Caller caches per-request — see analytics_adapter._get_periods_cached."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> List[dict]:
        resp = (
            db_core._client.table("deload_periods")
            .select("*")
            .order("started_at", desc=False)
            .execute()
        )
        return list(resp.data or [])

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_deload_periods retry error: %s", e2)
                return []
        db_core.logger.error("get_deload_periods error: %s", e)
        return []


def get_last_completed_deload() -> Optional[str]:
    """ISO date (YYYY-MM-DD) of the most recent completed_at, or None.
    Replaces deload_state.last_completed read."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[str]:
        resp = (
            db_core._client.table("deload_periods")
            .select("completed_at")
            .not_.is_("completed_at", "null")
            .order("completed_at", desc=True)
            .limit(1)
            .execute()
        )
        rows = resp.data or []
        return str(rows[0]["completed_at"])[:10] if rows else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_last_completed_deload retry error: %s", e2)
                return None
        db_core.logger.error("get_last_completed_deload error: %s", e)
        return None


def insert_deload_period(
    started_at: str,
    duration_days: int,
    reason: Optional[str],
) -> bool:
    """Insert a new deload period (completed_at NULL = active).
    scheduled_end = started_at + duration_days.
    The unique index on (completed_at IS NULL) rejects a second active period."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False
    from datetime import date as _date, timedelta as _td
    try:
        start = _date.fromisoformat(str(started_at)[:10])
    except Exception:
        db_core.logger.error("insert_deload_period: bad started_at=%r", started_at)
        return False
    payload = {
        "started_at":    start.isoformat(),
        "scheduled_end": (start + _td(days=int(duration_days))).isoformat(),
        "reason":        reason,
        "duration_days": int(duration_days),
    }

    def _do() -> bool:
        resp = db_core._client.table("deload_periods").insert(payload).execute()
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("insert_deload_period retry error: %s", e2)
                return False
        db_core.logger.error("insert_deload_period error: %s", e)
        return False


def close_overdue_deload_periods(today: str) -> bool:
    """Clôt les décharges ouvertes dont la fin prévue est passée : completed_at =
    scheduled_end (leur fin effective, déjà utilisée par is_deload_day). Nécessaire
    avant d'en planifier une nouvelle (index unique « une seule ouverte »)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False
    try:
        rows = (db_core._client.table("deload_periods").select("id, scheduled_end")
                .is_("completed_at", "null").lt("scheduled_end", today).execute().data) or []
        for row in rows:
            (db_core._client.table("deload_periods")
             .update({"completed_at": str(row["scheduled_end"])[:10]}).eq("id", row["id"]).execute())
        return True
    except Exception as e:
        db_core.logger.error("close_overdue_deload_periods error: %s", e)
        return False


def delete_planned_deload_period(today: str) -> int:
    """Supprime la décharge PLANIFIÉE pas encore commencée (started_at > today,
    completed_at NULL). Retourne le nombre de lignes supprimées ; -1 si erreur.
    Une décharge commencée ou passée n'est jamais touchée (historique)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return -1
    try:
        resp = (db_core._client.table("deload_periods").delete()
                .is_("completed_at", "null").gt("started_at", today).execute())
        return len(resp.data or [])
    except Exception as e:
        db_core.logger.error("delete_planned_deload_period error: %s", e)
        return -1


def complete_active_deload_period(completed_at: str) -> bool:
    """Set completed_at on the row where completed_at IS NULL. No-op if none."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = (
            db_core._client.table("deload_periods")
            .update({"completed_at": completed_at})
            .is_("completed_at", "null")
            .execute()
        )
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("complete_active_deload_period retry error: %s", e2)
                return False
        db_core.logger.error("complete_active_deload_period error: %s", e)
        return False
