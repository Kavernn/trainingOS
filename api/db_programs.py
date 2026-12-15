from __future__ import annotations
import logging
from typing import Optional
import db_core
from db_profile import get_profile, update_profile
from utils import _today_mtl
from blocks import REPS_BLOCKS  # source unique — définie dans blocks.py


WEEKDAY_KEYS = ("Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim")


def get_all_programs() -> list:
    """Return [{id, name, created_at}, ...] ordered by created_at ASC."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> list:
        resp = db_core._client.table("programs").select("id, name, created_at").order("created_at").execute()
        return resp.data or []

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_all_programs retry error: %s", e2)
                return []
        db_core.logger.error("get_all_programs error: %s", e)
        return []


def get_active_program_id(*, strict: bool = False) -> str | None:
    """Return the active program_id.

    Source unique : user_profile.active_program_id (choix explicite de l'utilisateur).
    Aucun repli : sans choix explicite → None (dashboard_context répond 409
    no_active_program, l'app affiche « Aucun programme actif »). Avant : repli sur le
    planning, puis sur le programme le plus ancien — un programme jamais choisi pouvait
    devenir silencieusement « actif ».
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict:
            raise RuntimeError("Program context unavailable")
        return None

    # 1. Explicit choice stored in user_profile
    try:
        if strict:
            rows = db_core._client.table("user_profile").select("active_program_id").eq("id", 1).limit(1).execute().data
            if rows is None:
                raise RuntimeError("Profile unavailable")
            profile = rows[0] if rows else {}
        else:
            profile = get_profile()
        pid = profile.get("active_program_id")
        if pid:
            return str(pid)
    except Exception:
        if strict:
            raise
        pass

    return None


def set_active_program_id(program_id: str) -> bool:
    """Persist the user's active programme choice in user_profile."""
    return update_profile({"active_program_id": program_id})


def create_program(name: str) -> str | None:
    """Insert a new program. Returns its UUID or None on error."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> str | None:
        resp = db_core._client.table("programs").insert({"name": name}).execute()
        return resp.data[0]["id"] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("create_program retry error: %s", e2)
                return None
        db_core.logger.error("create_program error: %s", e)
        return None


def rename_program(program_id: str, new_name: str) -> bool:
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        db_core._client.table("programs").update({"name": new_name}).eq("id", program_id).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("rename_program retry error: %s", e2)
                return False
        db_core.logger.error("rename_program error: %s", e)
        return False


def delete_program(program_id: str) -> bool:
    """Delete a program — sessions cascade via FK."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        db_core._client.table("programs").delete().eq("id", program_id).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_program retry error: %s", e2)
                return False
        db_core.logger.error("delete_program error: %s", e)
        return False


def get_cycle_start_date(program_id: str | None = None) -> str | None:
    """Return a program's cycle_start_date ; omitted → the ACTIVE program (never the oldest)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> str | None:
        target_program_id = program_id if program_id is not None else get_active_program_id()
        if not target_program_id:
            return None
        resp = (db_core._client.table("programs")
                .select("cycle_start_date")
                .eq("id", target_program_id)
                .execute())
        rows = resp.data or []
        if not rows:
            return None
        val = rows[0].get("cycle_start_date")
        return str(val)[:10] if val else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_cycle_start_date retry error: %s", e2)
                return None
        db_core.logger.error("get_cycle_start_date error: %s", e)
        return None


def set_cycle_start_date(date_str: str, program_id: str | None = None) -> bool:
    """Set a program's cycle date ; omitted → the ACTIVE program (never the oldest)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        target_program_id = program_id if program_id is not None else get_active_program_id()
        if not target_program_id:
            return False
        resp = (db_core._client.table("programs")
                .update({"cycle_start_date": date_str})
                .eq("id", target_program_id)
                .execute())
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("set_cycle_start_date retry error: %s", e2)
                return False
        db_core.logger.error("set_cycle_start_date error: %s", e)
        return False


def get_all_session_names() -> list[str]:
    """Return all session names across all programs (for schedule pickers)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> list[str]:
        resp = db_core._client.table("program_sessions").select("name").order("name").execute()
        return [r["name"] for r in (resp.data or [])]

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_all_session_names retry error: %s", e2)
                return []
        db_core.logger.error("get_all_session_names error: %s", e)
        return []


PROGRAM_EXERCISE_META = ("rest_seconds", "target_rir_min", "target_rir_max", "is_optional")


def get_full_program(program_id: str | None = None, *, strict: bool = False) -> dict | None:
    """Return {session_name: {"blocks": [{"type", "order", "exercises": {name: scheme}}]}}.

    If program_id is None, returns the sessions of ALL programs (voulu par l'inventaire et
    le renommage d'exercice). Pour le programme du jour, passer le programme actif.
    Compatible with the block format used by planner.py / blocks.py.
    Returns {} if relational tables are genuinely empty (no sessions).
    Returns None if the relational layer is unavailable or a network/query error occurs —
    callers must treat None as "unknown state, do NOT overwrite existing data".
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict:
            raise RuntimeError("Program context unavailable")
        return None

    def _do() -> dict | None:
        # Étape 3b — le join exercises(id, name) porte l'id DEPUIS LA MÊME ROW
        # qui produit le name. Le map exercise_ids capturé ci-dessous a donc les
        # mêmes strings-clés que exercises {name: scheme}, invariant garanti par
        # construction. Aucune query séparée qui pourrait diverger.
        q = db_core._client.table("program_sessions").select(
            "id, name, order_index, session_type, "
            "program_blocks(id, type, order_index, hiit_config, "
            "program_block_exercises(id, scheme, order_index, rest_seconds, target_rir_min, "
            "target_rir_max, is_optional, superset_group, superset_position, rest_after_superset, "
            "exercises(id, name)))"
        ).order("order_index")
        if program_id:
            q = q.eq("program_id", program_id)
        rows = q.execute().data
        if strict and rows is None:
            raise RuntimeError("Program unavailable")
        sessions = rows or []
        if not sessions:
            if strict:
                existing = db_core._client.table("programs").select("id").eq("id", program_id).limit(1).execute().data
                if existing is None:
                    raise RuntimeError("Program lookup unavailable")
                if not existing:
                    raise LookupError("Active program not found")
            return {}
        program: dict = {}
        for session in sorted(sessions, key=lambda s: s.get("order_index", 0)):
            sname = session["name"]
            built_blocks = []
            blocks_data = sorted(
                session.get("program_blocks") or [],
                key=lambda b: b.get("order_index", 0),
            )
            for block in blocks_data:
                btype  = block.get("type", "strength")
                border = block.get("order_index", 0)
                if btype in REPS_BLOCKS:
                    ex_rows = sorted(
                        block.get("program_block_exercises") or [],
                        key=lambda e: e.get("order_index", 0),
                    )
                    exercises = {}
                    exercise_ids = {}
                    exercise_meta = {}
                    rows = []     # lot 6 : lignes identifiées (program_block_exercises.id)
                    for r in ex_rows:
                        ex_join = r.get("exercises") or {}
                        name = ex_join.get("name")
                        ex_id = ex_join.get("id")
                        if not name:
                            continue
                        exercises[name] = r.get("scheme")  # absent = None : iOS affiche l'erreur, aucun repli
                        if ex_id:
                            exercise_ids[name] = ex_id
                        # Valeurs propres de l'exercice de programme (migration 111).
                        exercise_meta[name] = {k: r.get(k) for k in PROGRAM_EXERCISE_META}
                        exercise_meta[name]["is_optional"] = bool(r.get("is_optional"))
                        exercise_meta[name]["exercise_id"] = ex_id  # lecture seule (rampe RIR iOS), jamais écrit
                        rows.append({"id": r.get("id"), "exercise": name, "exercise_id": ex_id,
                                     "scheme": r.get("scheme"),
                                     **{k: r.get(k) for k in PROGRAM_EXERCISE_META},
                                     "is_optional": bool(r.get("is_optional")),
                                     "superset_group": r.get("superset_group"),
                                     "superset_position": r.get("superset_position"),
                                     "rest_after_superset": r.get("rest_after_superset")})
                    built_blocks.append({
                        "type": btype, "order": border,
                        "exercises": exercises,
                        "exercise_ids": exercise_ids,
                        "exercise_meta": exercise_meta,
                        "rows": rows,
                    })
                else:
                    built_blocks.append({"type": btype, "order": border,
                                         "hiit_config": block.get("hiit_config") or {}})
            program[sname] = {"blocks": built_blocks, "session_id": session.get("id"),
                              "session_type": session.get("session_type")}
        return program

    try:
        return _do()
    except Exception as e:
        if strict:
            raise
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_full_program retry error: %s", e2)
                return None
        db_core.logger.error("get_full_program error: %s", e)
        return None


def set_program_exercise_meta(program_id: str, session_name: str, exercise_name: str,
                              fields: dict) -> bool:
    """Écrit les valeurs propres (PROGRAM_EXERCISE_META) d'UN exercice de séance.
    False si la séance ou l'exercice n'existe pas dans ce programme (rien écrit).
    Lève sur erreur réseau/contrainte (jamais de succès silencieux)."""
    unknown = set(fields) - set(PROGRAM_EXERCISE_META)
    if unknown or not fields:
        raise ValueError(f"set_program_exercise_meta: champs invalides {sorted(unknown) or 'aucun'}")
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("set_program_exercise_meta: Supabase indisponible")
    c = db_core._client
    sessions = (c.table("program_sessions").select("id").eq("program_id", program_id)
                .eq("name", session_name).limit(1).execute().data) or []
    if not sessions:
        return False
    blocks = (c.table("program_blocks").select("id").eq("session_id", sessions[0]["id"])
              .in_("type", list(REPS_BLOCKS)).execute().data) or []
    exercises = (c.table("exercises").select("id").eq("name", exercise_name)
                 .is_("deleted_at", "null").limit(1).execute().data) or []
    if not blocks or not exercises:
        return False
    resp = (c.table("program_block_exercises").update(dict(fields))
            .in_("block_id", [b["id"] for b in blocks]).eq("exercise_id", exercises[0]["id"]).execute())
    return bool(resp.data)


def get_session_supersets(program_id: str | None = None) -> dict:
    """Return superset structure for all sessions of a program.

    Shape: {session_name: {"SS1": {"A": ex_name, "B": ex_name, "rest": int | None}, ...}}
    rest = repos après le tour (rest_after_superset) ; None = non réglé → défaut côté app.
    Only exercises with superset_group set are included.
    Returns {} on error or if no superset data exists.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}

    def _do() -> dict:
        q = db_core._client.table("program_sessions").select("id, name")
        if program_id:
            q = q.eq("program_id", program_id)
        sessions = (q.order("order_index").execute().data) or []
        result: dict = {}
        for session in sessions:
            sid, sname = session["id"], session["name"]
            blocks = (db_core._client.table("program_blocks")
                      .select("id").eq("session_id", sid).in_("type", list(REPS_BLOCKS))
                      .execute().data) or []
            ss_map: dict = {}
            for block in blocks:
                bid = block["id"]
                rows = (db_core._client.table("program_block_exercises")
                        .select("superset_group, superset_position, rest_after_superset, exercises(name)")
                        .eq("block_id", bid)
                        .not_.is_("superset_group", "null")
                        .order("order_index")
                        .execute().data) or []
                for row in rows:
                    grp     = row.get("superset_group")
                    pos     = row.get("superset_position")
                    ex_name = (row.get("exercises") or {}).get("name")
                    if not grp or not ex_name:
                        continue
                    if grp not in ss_map:
                        ss_map[grp] = {"rest": None}
                    if pos == 1:
                        ss_map[grp]["A"] = ex_name
                    elif pos == 2:
                        ss_map[grp]["B"] = ex_name
                    # Lot 6 : repos de fin de tour réglé dans l'édition (écrit sur les deux membres).
                    if isinstance(row.get("rest_after_superset"), int) and ss_map[grp]["rest"] is None:
                        ss_map[grp]["rest"] = row["rest_after_superset"]
            if ss_map:
                result[sname] = ss_map
        return result

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_session_supersets retry error: %s", e2)
                return {}
        db_core.logger.error("get_session_supersets error: %s", e)
        return {}


def reorder_program_sessions(session_names: list, program_id: str) -> bool:
    """Update order_index for each session by its position in session_names."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        for idx, name in enumerate(session_names):
            (db_core._client.table("program_sessions")
             .update({"order_index": idx})
             .eq("program_id", program_id)
             .eq("name", name)
             .execute())
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("reorder_program_sessions retry error: %s", e2)
                return False
        db_core.logger.error("reorder_program_sessions error: %s", e)
        return False


def save_full_program(program: dict, program_id: str | None = None,
                      allow_empty_blocks: bool = False,
                      rename: dict | None = None) -> dict:
    """Persist {session_name: {"blocks": [...]}} via la RPC atomique
    `save_full_program_atomic` (migration 101). Tout réussit ou rien n'est
    écrit (transaction unique côté Postgres).

    Signature :
        program             dict session_name → {"blocks": [...]}
        program_id          UUID ou None (None = premier programme)
        allow_empty_blocks  bypass du garde anti-wipe sur block existant
        rename              None ou {"old_name","new_name"} : rename atomique
                            de la row exercises AVANT le pass programme
                            (même id → logs intacts). Utilisé par le flux
                            rename de /api/programme — avant, l'auto-create
                            silencieux créait une row fantôme et orphelinait
                            les exercise_logs.

    Retour : dict compte rendu
        {"skipped_empty_blocks":  [{"session_name","block_type","block_order",
                                    "existing_count"}, ...],
         "renamed_exercise":      None ou {"old_name","new_name","exercise_id"}}

    Raise RuntimeError si la RPC échoue (plus de False silencieux, plus de
    repli séquentiel non atomique). Caller doit traduire en 500 HTTP explicite.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("save_full_program: Supabase indisponible")
    if program_id is None:
        program_id = get_active_program_id()  # jamais le programme le plus ancien
        if not program_id:
            raise RuntimeError("save_full_program: aucun programme actif")

    # Sérialise sessions / exercises en arrays (préserve l'ordre — jsonb ne
    # garantit pas l'ordre des clés d'objet).
    sessions_payload = []
    for session_name, session_def in program.items():
        blocks_payload = []
        for block in session_def.get("blocks", []):
            btype    = block.get("type", "strength")
            b_obj: dict = {
                "type":        btype,
                "order":       block.get("order", 0),
                "hiit_config": block.get("hiit_config", {}),
            }
            if btype in REPS_BLOCKS:
                exos = block.get("exercises") or {}
                b_obj["exercises"] = [
                    {"name": name, "scheme": scheme}
                    for name, scheme in exos.items()
                ]
            blocks_payload.append(b_obj)
        sessions_payload.append({"name": session_name, "blocks": blocks_payload})

    client = db_core.get_service_supabase()
    try:
        resp = client.rpc("save_full_program_atomic", {
            "p_program_id":         program_id,
            "p_allow_empty_blocks": bool(allow_empty_blocks),
            "p_sessions":           sessions_payload,
            "p_rename":             rename,
        }).execute()
    except Exception as e:
        db_core.logger.error("save_full_program_atomic RPC failed: %s", e)
        raise RuntimeError(f"save_full_program_atomic: {e}") from e

    data = getattr(resp, "data", resp)
    if not isinstance(data, dict):
        raise RuntimeError(f"save_full_program_atomic: réponse inattendue {data!r}")

    skipped = data.get("skipped_empty_blocks") or []
    if skipped:
        db_core.logger.info(
            "save_full_program: %d block(s) skipped par le garde anti-wipe: %s",
            len(skipped), skipped,
        )
    return {
        "skipped_empty_blocks": skipped,
        "renamed_exercise":     data.get("renamed_exercise"),
    }


def rename_program_session(program_id: str, old_name: str, new_name: str) -> bool:
    """Renomme une séance du programme (program_sessions.name). Le planning et les
    changements datés suivent par session_id ; l'historique n'est jamais touché.
    True seulement si exactement une ligne a été renommée."""
    if db_core._client is None or db_core.MODE == "OFFLINE" or not program_id:
        return False
    try:
        resp = (db_core._client.table("program_sessions").update({"name": new_name})
                .eq("program_id", program_id).eq("name", old_name).execute())
        return len(resp.data or []) == 1
    except Exception as e:
        db_core.logger.error("rename_program_session error: %s", e)
        return False


def delete_program_session(name: str, program_id: str | None = None) -> bool:
    """Delete a programme session and all its data (blocks, exercises, schedule refs)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        query = db_core._client.table("program_sessions").select("id").eq("name", name)
        if program_id:
            query = query.eq("program_id", program_id)
        resp = query.limit(1).execute()
        if not resp.data:
            return True  # already gone
        session_id = resp.data[0]["id"]
        # Clear schedule references first (FK)
        db_core._client.table("weekly_schedule").delete().eq("session_id", session_id).execute()
        # Fetch and delete block exercises, then blocks
        blocks_resp = db_core._client.table("program_blocks").select("id").eq("session_id", session_id).execute()
        for block in (blocks_resp.data or []):
            db_core._client.table("program_block_exercises").delete().eq("block_id", block["id"]).execute()
        db_core._client.table("program_blocks").delete().eq("session_id", session_id).execute()
        db_core._client.table("program_sessions").delete().eq("id", session_id).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_program_session retry error: %s", e2)
                return False
        db_core.logger.error("delete_program_session error: %s", e)
        return False


def get_relational_week_schedule(*, strict: bool = False, program_id: str | None = None) -> dict:
    """Return {"Lun": "Push A", "Mar": "Pull A", ...} from weekly_schedule JOIN program_sessions.

    Days with no session assigned are omitted.
    Returns {} if relational layer is unavailable.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict:
            raise RuntimeError("Program context unavailable")
        return {}

    def _do() -> dict:
        # Planning du programme donné (déjà résolu par l'appelant) ou du programme actif.
        pid = program_id or get_active_program_id(strict=strict)
        if not pid:
            return {}  # aucun programme : aucun planning
        resp = (
            db_core._client.table("weekly_schedule")
            .select("day_name, program_sessions(name)")
            .eq("program_id", pid)
            .eq("slot", "morning")
            .execute()
        )
        if strict and resp.data is None:
            raise RuntimeError("Schedule unavailable")
        result: dict = {}
        for row in (resp.data or []):
            session = row.get("program_sessions")
            if session and session.get("name"):
                result[row["day_name"]] = session["name"]
            else:
                # Explicit Repos — must be included so callers don't fall back to hardcoded SCHEDULE
                result[row["day_name"]] = "Repos"
        return result

    try:
        return _do()
    except Exception as e:
        if strict:
            raise
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_relational_week_schedule retry error: %s", e2)
                return {}
        db_core.logger.error("get_relational_week_schedule error: %s", e)
        return {}


def set_relational_week_schedule(schedule: dict, program_id: str | None = None) -> bool:
    """Upsert weekly_schedule. schedule = {"Lun": "Push A", "Mar": None, ...}.

    None / missing session_name clears the day (session_id = NULL).
    Returns True on success.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        # Programme explicite (planning d'un programme non actif) ou programme actif.
        active_pid = program_id or get_active_program_id()
        if not active_pid:
            db_core.logger.error("set_relational_week_schedule: aucun programme actif")
            return False
        for day_name, session_name in schedule.items():
            session_id = None
            if session_name:
                q = (
                    db_core._client.table("program_sessions")
                    .select("id")
                    .eq("name", session_name)
                )
                if active_pid:
                    q = q.eq("program_id", active_pid)
                sess_resp = q.execute()
                if sess_resp.data:
                    session_id = sess_resp.data[0]["id"]
                else:
                    db_core.logger.warning(
                        "set_relational_week_schedule: session '%s' not found "
                        "(program_id=%s) — day '%s' will be cleared",
                        session_name, active_pid, day_name,
                    )
            db_core._client.table("weekly_schedule").upsert(
                {"program_id": active_pid, "day_name": day_name, "session_id": session_id, "slot": "morning"},
                on_conflict="program_id,day_name,slot",
            ).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("set_relational_week_schedule retry error: %s", e2)
                return False
        db_core.logger.error("set_relational_week_schedule error: %s", e)
        return False


def get_evening_week_schedule(*, strict: bool = False, program_id: str | None = None) -> dict:
    """Return {"Lun": "Core", ...} for slot='evening' from weekly_schedule."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict:
            raise RuntimeError("Program context unavailable")
        return {}

    def _do() -> dict:
        pid = program_id or get_active_program_id(strict=strict)
        if not pid:
            return {}
        resp = (
            db_core._client.table("weekly_schedule")
            .select("day_name, program_sessions(name)")
            .eq("program_id", pid)
            .eq("slot", "evening")
            .execute()
        )
        if strict and resp.data is None:
            raise RuntimeError("Schedule unavailable")
        result: dict = {}
        for row in (resp.data or []):
            session = row.get("program_sessions")
            if session and session.get("name"):
                result[row["day_name"]] = session["name"]
        return result

    try:
        return _do()
    except Exception as e:
        if strict:
            raise
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_evening_week_schedule retry error: %s", e2)
                return {}
        db_core.logger.error("get_evening_week_schedule error: %s", e)
        return {}


def set_evening_week_schedule(schedule: dict, program_id: str | None = None) -> bool:
    """Replace the complete evening schedule snapshot.

    Present canonical days are upserted; persisted evening rows absent from the
    snapshot are deleted. Morning rows are never touched.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    if not isinstance(schedule, dict) or any(day not in WEEKDAY_KEYS for day in schedule):
        db_core.logger.error("set_evening_week_schedule: invalid day keys")
        return False

    def _do() -> bool:
        active_pid = program_id or get_active_program_id()
        if not active_pid:
            db_core.logger.error("set_evening_week_schedule: aucun programme actif")
            return False

        persisted = (
            db_core._client.table("weekly_schedule")
            .select("day_name")
            .eq("program_id", active_pid)
            .eq("slot", "evening")
            .execute()
        )
        persisted_days = {
            row["day_name"]
            for row in (persisted.data or [])
            if row.get("day_name") in WEEKDAY_KEYS
        }
        for day_name in persisted_days - set(schedule):
            (
                db_core._client.table("weekly_schedule")
                .delete()
                .eq("program_id", active_pid)
                .eq("day_name", day_name)
                .eq("slot", "evening")
                .execute()
            )

        for day_name, session_name in schedule.items():
            session_id = None
            if session_name:
                q = (
                    db_core._client.table("program_sessions")
                    .select("id")
                    .eq("name", session_name)
                )
                if active_pid:
                    q = q.eq("program_id", active_pid)
                sess_resp = q.execute()
                if sess_resp.data:
                    session_id = sess_resp.data[0]["id"]
            db_core._client.table("weekly_schedule").upsert(
                {"program_id": active_pid, "day_name": day_name, "session_id": session_id, "slot": "evening"},
                on_conflict="program_id,day_name,slot",
            ).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("set_evening_week_schedule retry error: %s", e2)
                return False
        db_core.logger.error("set_evening_week_schedule error: %s", e)
        return False


# ── Changements datés du planning (migration 114, lot 1 Programme) ─────────────
# Planning effectif = weekly_schedule (permanent) + planning_changes (datés).
# Lecture stricte : une erreur remonte (jamais un « aucun changement » inventé).

PLANNING_SLOTS = ("morning", "evening")


def get_planning_changes(start: str, end: str, *, program_id: str | None = None) -> dict:
    """{date: {slot: session_name | None}} pour start ≤ date ≤ end (ISO).

    Un créneau présent avec None = repos explicite ; absent = pas de changement.
    Lève RuntimeError si la base est indisponible.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Planning changes unavailable")
    pid = program_id or get_active_program_id(strict=True)
    if not pid:
        return {}
    resp = (
        db_core._client.table("planning_changes")
        .select("date, slot, session_id, program_sessions(name)")
        .eq("program_id", pid)
        .gte("date", start)
        .lte("date", end)
        .execute()
    )
    if resp.data is None:
        raise RuntimeError("Planning changes unavailable")
    result: dict = {}
    for row in resp.data:
        session = row.get("program_sessions") or {}
        name = session.get("name") if row.get("session_id") else None
        result.setdefault(str(row["date"])[:10], {})[row["slot"]] = name
    return result


def apply_planning_rows(changes: list, weekly: list, clear: list,
                        program_id: str | None = None) -> bool:
    """Écrit le planning en UN appel RPC atomique (fonction SQL apply_planning_rows,
    migration 114) : tout ou rien.

    changes : [{"date", "slot", "session"}]  session None = repos daté
    weekly  : [{"day", "slot", "session"}]   planning hebdomadaire (None = repos)
    clear   : [{"date", "slot"}]             changements datés à effacer
    Une séance inconnue du programme → False sans aucune écriture.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False
    try:
        pid = program_id or get_active_program_id(strict=True)
        if not pid:
            return False
        names = {r["session"] for r in changes + weekly if r.get("session")}
        ids: dict = {}
        if names:
            rows = (db_core._client.table("program_sessions").select("id, name")
                    .eq("program_id", pid).in_("name", sorted(names)).execute().data) or []
            ids = {r["name"]: r["id"] for r in rows}
            missing = names - set(ids)
            if missing:
                db_core.logger.error("apply_planning_rows: séances absentes du programme %s : %s", pid, sorted(missing))
                return False
        db_core._client.rpc("apply_planning_rows", {
            "p_program_id": pid,
            "p_changes": [{"date": r["date"], "slot": r["slot"], "session_id": ids.get(r["session"])}
                          for r in changes],
            "p_weekly": [{"day_name": r["day"], "slot": r["slot"], "session_id": ids.get(r["session"])}
                         for r in weekly],
            "p_clear": [{"date": r["date"], "slot": r["slot"]} for r in clear],
        }).execute()
        return True
    except Exception as e:
        db_core.logger.error("apply_planning_rows error: %s", e)
        return False


# ── Lot 6 : édition de séance PAR IDENTIFIANT ─────────────────────────────────
# Lectures strictes (une erreur remonte, jamais « vide » supposé) ; écritures d'UNE
# ligne en une requête ; écritures multi-lignes via les fonctions SQL de la migration 116.

def _strict_client():
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase indisponible")
    return db_core._client


def get_program_session(session_id: str) -> dict | None:
    """{id, name, program_id} ou None si la séance n'existe pas."""
    rows = (_strict_client().table("program_sessions").select("id, name, program_id")
            .eq("id", session_id).limit(1).execute().data)
    if rows is None:
        raise RuntimeError("program_sessions illisible")
    return rows[0] if rows else None


def set_program_session_type(session_id: str, session_type: str) -> None:
    """Type de séance (migration 120). Exactement une ligne modifiée, sinon exception."""
    rows = (_strict_client().table("program_sessions").update({"session_type": session_type})
            .eq("id", session_id).execute().data)
    if not rows or len(rows) != 1:
        raise RuntimeError("type de séance non enregistré")


def get_session_rows(session_id: str) -> list[dict]:
    """Lignes d'exercice de la séance, ordre d'affichage (bloc puis ligne)."""
    c = _strict_client()
    blocks = (c.table("program_blocks").select("id, type, order_index")
              .eq("session_id", session_id).in_("type", list(REPS_BLOCKS)).execute().data)
    if blocks is None:
        raise RuntimeError("program_blocks illisible")
    if not blocks:
        return []
    order = {b["id"]: (b.get("order_index") or 0, b["type"]) for b in blocks}
    rows = (c.table("program_block_exercises")
            .select("id, block_id, exercise_id, scheme, order_index, rest_seconds, target_rir_min, "
                    "target_rir_max, is_optional, superset_group, superset_position, rest_after_superset, "
                    "exercises(name)")
            .in_("block_id", list(order)).execute().data)
    if rows is None:
        raise RuntimeError("program_block_exercises illisible")
    out = [{**{k: v for k, v in r.items() if k != "exercises"},
            "exercise": (r.get("exercises") or {}).get("name"),
            "block_order": order[r["block_id"]][0], "block_type": order[r["block_id"]][1]}
           for r in rows]
    return sorted(out, key=lambda r: (r["block_order"], r.get("order_index") or 0))


def update_program_row(row_id: str, fields: dict) -> bool:
    resp = _strict_client().table("program_block_exercises").update(dict(fields)).eq("id", row_id).execute()
    return bool(resp.data)


def delete_program_row(row_id: str) -> bool:
    resp = _strict_client().table("program_block_exercises").delete().eq("id", row_id).execute()
    return bool(resp.data)


def clear_superset(block_id: str, group: str) -> bool:
    resp = (_strict_client().table("program_block_exercises")
            .update({"superset_group": None, "superset_position": None})
            .eq("block_id", block_id).eq("superset_group", group).execute())
    return bool(resp.data)


def set_superset_rest(block_id: str, group: str, seconds: int | None) -> bool:
    """Repos de fin de tour d'un superset : une seule requête sur les membres du groupe."""
    resp = (_strict_client().table("program_block_exercises")
            .update({"rest_after_superset": seconds})
            .eq("block_id", block_id).eq("superset_group", group).execute())
    return bool(resp.data)


def reorder_program_rows(row_ids: list[str]) -> None:
    _strict_client().rpc("reorder_program_rows", {"p_row_ids": row_ids}).execute()


def set_superset_pair(first_id: str, second_id: str, group: str) -> None:
    _strict_client().rpc("set_superset_pair",
                         {"p_first": first_id, "p_second": second_id, "p_group": group}).execute()


def duplicate_program(program_id: str, name: str) -> str:
    """Copie complète (séances, blocs, lignes, planning hebdo) — fonction SQL atomique (116)."""
    data = _strict_client().rpc("duplicate_program", {"p_program_id": program_id, "p_name": name}).execute().data
    if not data:
        raise RuntimeError("duplication sans résultat")
    return data if isinstance(data, str) else data[0] if isinstance(data, list) else str(data)


def duplicate_program_session(session_id: str, name: str) -> str:
    data = _strict_client().rpc("duplicate_program_session",
                                {"p_session_id": session_id, "p_name": name}).execute().data
    if not data:
        raise RuntimeError("duplication sans résultat")
    return data if isinstance(data, str) else data[0] if isinstance(data, list) else str(data)
