from __future__ import annotations
import logging
from typing import Dict, Optional
import db_core
from exercise_taxonomy import normalize_metadata


def get_exercises() -> Dict[str, dict] | None:
    """Return {name: {id, type, category, ...}} from the exercises table (source unique).

    Returns {} if the table is genuinely empty.
    Returns None on connection/query error — callers must treat None as "unknown state,
    do NOT overwrite existing data with defaults".
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Dict[str, dict] | None:
        rows: list = []
        page_size = 1000
        start = 0
        while True:
            resp = db_core._client.table("exercises").select("id, name, type, category, pattern, level, default_scheme, load_profile, muscles, increment, bar_weight, tracking_type, rest_seconds, tips, muscle_group, muscle_specific, secondary_muscles, movement_pattern, weight_type, equipment, alternate_name, is_unilateral").is_("deleted_at", "null").order("name").range(start, start + page_size - 1).execute()
            batch = resp.data or []
            rows.extend(batch)
            if len(batch) < page_size:
                break
            start += page_size
        return {row["name"]: normalize_metadata(row) for row in rows}

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercises retry error: %s", e2)
                return None
        db_core.logger.error("get_exercises error: %s", e)
        return None  # Signal unavailability — do NOT overwrite with defaults


def get_exercise_by_name(name: str) -> Optional[dict]:
    """Return a single exercise row by name, or None."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        resp = db_core._client.table("exercises").select("id, name, type, category, default_scheme, load_profile, muscles, increment, tips, level, pattern, tracking_type").eq("name", name).is_("deleted_at", "null").single().execute()
        return resp.data

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.debug("get_exercise_by_name(%s) retry error: %s", name, e2)
                return None
        db_core.logger.debug("get_exercise_by_name(%s) error: %s", name, e)
        return None


def get_exercise_id(name: str) -> Optional[str]:
    """Return the UUID of an exercise by name, or None if not found."""
    # fallback to KV during migration
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[str]:
        resp = db_core._client.table("exercises").select("id").eq("name", name).is_("deleted_at", "null").single().execute()
        return resp.data["id"] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.debug("get_exercise_id(%s) retry error: %s", name, e2)
                return None
        db_core.logger.debug("get_exercise_id(%s) error: %s", name, e)
        return None  # fallback to KV during migration


def get_exercise_id_include_deleted(name: str) -> Optional[str]:
    """Return the UUID of an exercise by name, including soft-deleted rows.

    Used internally before cleaning up program_block_exercises on soft delete.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[str]:
        resp = db_core._client.table("exercises").select("id").eq("name", name).limit(1).execute()
        return resp.data[0]["id"] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.debug("get_exercise_id_include_deleted(%s) retry error: %s", name, e2)
                return None
        db_core.logger.debug("get_exercise_id_include_deleted(%s) error: %s", name, e)
        return None


def get_or_create_exercise_id(name: str) -> Optional[str]:
    """Return exercise UUID; reactivate soft-deleted rows instead of creating duplicates.

    Priority:
    1. Active exercise with this name → return id
    2. Soft-deleted exercise with this name → clear deleted_at, return id (preserves history)
    3. No row → create new minimal exercise row
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None
    clean_name = (name or "").strip()
    if not clean_name:
        return None

    # 1 — active row
    existing_id = get_exercise_id(clean_name)
    if existing_id:
        return existing_id

    # 2 — soft-deleted row: reactivate to preserve exercise_logs history
    soft_deleted_found = False
    try:
        resp = (
            db_core._client.table("exercises")
            .select("id")
            .eq("name", clean_name)
            .not_.is_("deleted_at", "null")
            .limit(1)
            .execute()
        )
        if resp.data:
            soft_deleted_found = True
            ex_id = resp.data[0]["id"]
            reactivation_resp = db_core._client.table("exercises").update({"deleted_at": None}).eq("id", ex_id).execute()
            if reactivation_resp.data:
                db_core.logger.info("get_or_create_exercise_id: reactivated soft-deleted exercise %r (%s)", clean_name, ex_id)
                return ex_id
            db_core.logger.warning("get_or_create_exercise_id: reactivation 0 rows for %r (%s)", clean_name, ex_id)
    except Exception as e:
        db_core.logger.warning("get_or_create_exercise_id soft-delete check failed for %r: %s", clean_name, e)

    if soft_deleted_found:
        # Ligne soft-deleted confirmée mais réactivation échouée — pas de doublon
        return None

    # 3 — create new (atteint uniquement si aucune ligne soft-deleted trouvée)
    try:
        created = upsert_exercise({"name": clean_name})
        return created.get("id") if isinstance(created, dict) else None
    except Exception as e:
        db_core.logger.error("get_or_create_exercise_id(%s) error: %s", clean_name, e)
        return None


def upsert_exercise(data: dict) -> dict:
    """Insert or update an exercise by name. data must include 'name'. Returns saved record."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return data
    name = data.get("name", "")

    def _do() -> dict:
        resp = db_core._client.table("exercises").upsert(data, on_conflict="name").execute()
        if resp.data:
            return resp.data[0]
        db_core.logger.error("upsert_exercise upsert found no row for %s", name)
        return data

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("upsert_exercise retry error: %s", e2)
                return data
        db_core.logger.error("upsert_exercise error: %s", e)
        return data


# ── Accès par id (C0a) : aucune erreur avalée — une lecture/écriture ratée lève ──

def get_exercise_row(exercise_id: str) -> Optional[dict]:
    """Ligne complète (archivée comprise) ou None si l'id n'existe pas."""
    resp = db_core._client.table("exercises").select("*").eq("id", exercise_id).limit(1).execute()
    return resp.data[0] if resp.data else None


def find_exercise_name_conflict(name: str) -> Optional[dict]:
    """Ligne (active ou archivée) dont le nom est égal à `name`, casse ignorée.

    UNIQUE(name) couvre aussi les archivés : un homonyme archivé bloque l'insertion.
    """
    # ponytail: scan des ~170 noms en Python (pas d'ilike à échapper) ; index si le catalogue grossit
    resp = db_core._client.table("exercises").select("id, name, deleted_at").execute()
    if resp.data is None:
        raise RuntimeError("Catalogue illisible")
    key = name.strip().casefold()
    return next((r for r in resp.data if (r.get("name") or "").strip().casefold() == key), None)


def get_replaced_exercises() -> list[dict]:
    """Archivés rattachés à un remplaçant (migration 121) : [{id, name, replaced_by}]. Lève si illisible."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase indisponible")
    resp = (db_core._client.table("exercises").select("id, name, replaced_by")
            .not_.is_("replaced_by", "null").execute())
    if resp.data is None:
        raise RuntimeError("exercises (replaced_by) illisible")
    return resp.data


def get_exercise_logs_by_ids(exercise_ids: list[str]) -> list[dict]:
    """Tout l'historique de ces exercices, séance la plus récente d'abord :
    [{exercise_id, date, weight, reps, sets_json, rpe}]. Lève si illisible (jamais [] inventé)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase indisponible")
    # Tri sur la colonne de la séance jointe : vérifié en prod 2026-12-08 (5 plus récentes = SQL).
    resp = (db_core._client.table("exercise_logs")
            .select("exercise_id, weight, reps, sets_json, rpe, workout_sessions(date)")
            .in_("exercise_id", exercise_ids)
            .order("workout_sessions(date)", desc=True)
            .limit(5000).execute())
    if resp.data is None:
        raise RuntimeError("exercise_logs illisible")
    return [{"exercise_id": r["exercise_id"], "date": r["workout_sessions"]["date"], "weight": r.get("weight"),
             "reps": r.get("reps"), "sets_json": r.get("sets_json"), "rpe": r.get("rpe")}
            for r in resp.data if r.get("workout_sessions")]


def get_exercise_usage_logs() -> list[dict]:
    """[{exercise_id, date}] de tous les logs (fréquence + récents du sélecteur). Lève si illisible."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase indisponible")
    out, start, page = [], 0, 1000
    while True:
        resp = (db_core._client.table("exercise_logs").select("exercise_id, workout_sessions(date)")
                .order("id").range(start, start + page - 1).execute())
        if resp.data is None:
            raise RuntimeError("exercise_logs illisible")
        out += [{"exercise_id": r["exercise_id"], "date": r["workout_sessions"]["date"]}
                for r in resp.data if r.get("workout_sessions")]
        if len(resp.data) < page:
            return out
        start += page


def get_logged_exercise_names(date: str) -> list[str]:
    """Noms des exercices loggés dans les séances de ce jour (toutes). Lève si illisible —
    get_session_exercise_logs avale ses erreurs en [] (db_sessions.py:1141), d'où cette lecture."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase indisponible")
    resp = (db_core._client.table("exercise_logs")
            .select("exercises(name), workout_sessions!inner(date)")
            .eq("workout_sessions.date", date).execute())
    if resp.data is None:
        raise RuntimeError("exercise_logs illisible")
    return sorted({r["exercises"]["name"] for r in resp.data if r.get("exercises")})


def insert_exercise(data: dict) -> dict:
    """Insertion stricte (jamais d'upsert). Lève si la base ne renvoie pas la ligne."""
    resp = db_core._client.table("exercises").insert(data).execute()
    if not resp.data:
        raise RuntimeError(f"Insertion de l'exercice {data.get('name')!r} sans ligne renvoyée")
    return resp.data[0]


def update_exercise_by_id(exercise_id: str, fields: dict) -> Optional[dict]:
    """Met à jour un exercice ACTIF par id. None si aucun actif ne porte cet id."""
    resp = (db_core._client.table("exercises").update(fields)
            .eq("id", exercise_id).is_("deleted_at", "null").execute())
    return resp.data[0] if resp.data else None


def rename_exercise_table(old_name: str, new_name: str) -> bool:
    """Rename an exercise in the exercises table. Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = db_core._client.table("exercises").update({"name": new_name}).eq("name", old_name).is_("deleted_at", "null").execute()
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("rename_exercise_table retry error: %s", e2)
                return False
        db_core.logger.error("rename_exercise_table error: %s", e)
        return False


def delete_exercise_by_name(name: str) -> bool:
    """Soft-delete an exercise by name. Returns True if a row was found and marked.

    Sets deleted_at = now() on the exercises row (preserving exercise_logs history).
    Hard-deletes from program_block_exercises so it disappears from the programme.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = db_core._client.table("exercises").update({"deleted_at": "now()"}).eq("name", name).is_("deleted_at", "null").execute()
        if not resp.data:
            return False
        ex_id = get_exercise_id_include_deleted(name)
        if ex_id:
            db_core._client.table("program_block_exercises").delete().eq("exercise_id", ex_id).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_exercise_by_name retry error: %s", e2)
                return False
        db_core.logger.error("delete_exercise_by_name error: %s", e)
        return False


def get_exercise_use_counts() -> dict:
    """Return {exercise_id: count} — number of exercise_log rows per exercise (cap 5000 rows)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}

    def _do() -> dict:
        resp = db_core._client.table("exercise_logs").select("exercise_id").limit(5000).execute()
        counts: dict = {}
        for row in (resp.data or []):
            eid = row.get("exercise_id")
            if eid:
                counts[eid] = counts.get(eid, 0) + 1
        return counts

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_use_counts retry error: %s", e2)
                return {}
        db_core.logger.error("get_exercise_use_counts error: %s", e)
        return {}


def apply_progression_atomic(payload: dict) -> dict:
    """One Postgres transaction; no split writes or compensation on RPC failure.

    Migration 096 is required. A missing RPC fails closed, never falls back to
    the old non-atomic setters. The service-role client owns this API operation.
    """
    client = db_core.get_service_supabase()
    try:
        response = client.rpc('apply_progression', {'p': payload}).execute()
    except Exception:
        raise RuntimeError('Progression transaction unavailable') from None
    if not isinstance(response.data, dict) or 'success' not in response.data:
        raise RuntimeError('Invalid progression transaction response')
    return response.data
