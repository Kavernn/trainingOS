from __future__ import annotations
import logging
import math
from typing import Dict, List, Optional, Tuple
import db_core
from db_exercises import get_exercise_id, get_or_create_exercise_id
from utils import _today_mtl
from session_names import canonical_session_name
from progression import tag_variant



# Instantané du contexte d'un log (migration 127) ; NULL = log antérieur ou équipement inconnu.
SNAPSHOT_KEYS = ("weight_type", "bar_weight", "input_mode")

# Clé d'une ligne depuis la migration 129 : un log par variante (exercice, équipement) et par séance.
VARIANT_CONFLICT = "session_id,exercise_id,side,occurrence_key,weight_type"
_OLD_IDENTITY_KEY = "exercise_logs_occurrence_identity_key"


class VariantKeyPending(RuntimeError):
    """L'ancienne clé (097) est encore en base (129b non exécutée) : une 2e variante de la même
    carte est refusée. Rien n'est écrit (upsert en une seule requête)."""


class AmbiguousVariant(ValueError):
    """Plusieurs variantes pour (séance, exercice) et aucun équipement pour choisir : rien n'est écrit."""


def log_context(weight_type: str | None, bar_weight: float | None = None) -> dict:
    """Instantané écrit avec chaque log : l'équipement ENVOYÉ PAR L'APP, jamais lu au catalogue."""
    from progression import input_mode
    return {"weight_type": weight_type,
            "bar_weight": (45.0 if weight_type == "barbell" else
                           float(bar_weight) if weight_type == "trap_bar" and bar_weight else None),
            "input_mode": input_mode(weight_type)}


def _upsert_variant_rows(rows: list[dict]):
    """Un seul upsert (atomique) sur la clé de variante ; ancienne clé encore là → VariantKeyPending."""
    try:
        return (db_core._client.table("exercise_logs")
                .upsert(rows, on_conflict=VARIANT_CONFLICT).execute())
    except Exception as e:
        if _OLD_IDENTITY_KEY in str(e):
            raise VariantKeyPending(str(e)) from e
        raise


def _variant_rows(session_id: str, exercise_id: str, side: str = "both", occurrence_key: str = "") -> list[dict]:
    """Toutes les variantes d'une même carte (séance, exercice, côté, occurrence)."""
    resp = (db_core._client.table("exercise_logs")
            .select("id, weight_type, sets_json")
            .eq("session_id", session_id).eq("exercise_id", exercise_id)
            .eq("side", side).eq("occurrence_key", occurrence_key).execute())
    return resp.data or []


_KEEP = object()   # écrivain sans équipement fourni : la ligne existante garde le sien


def _write_keeping_variant(session_id: str, exercise_id: str, fields: dict, weight_type=_KEEP,
                           occurrence_key: str = "") -> bool:
    """Écrivain hors carte (édition, rejeu) : une ligne existante est mise à jour PAR ID et garde
    son weight_type, même NULL (sinon la clé 129 créerait un doublon). `weight_type` ne sert qu'à
    CHOISIR parmi plusieurs variantes, ou à créer la ligne absente. Plusieurs variantes sans choix
    possible → AmbiguousVariant, rien n'est écrit."""
    rows = _variant_rows(session_id, exercise_id, "both", occurrence_key)
    if len(rows) > 1 and weight_type is not _KEEP:
        rows = [r for r in rows if r.get("weight_type") == weight_type]
    if len(rows) > 1:
        raise AmbiguousVariant(f"{len(rows)} variantes pour exercise_id={exercise_id} : équipement requis")
    if rows:
        resp = (db_core._client.table("exercise_logs").update(fields)
                .eq("id", rows[0]["id"]).execute())
        return bool(resp.data)
    wt = None if weight_type is _KEEP else weight_type
    if wt is None:
        db_core.logger.warning("log créé sans équipement (exercise_id=%s, session_id=%s)", exercise_id, session_id)
    payload = {**log_context(wt), "session_id": session_id, "exercise_id": exercise_id,
               "side": "both", "occurrence_key": occurrence_key, **fields}
    return bool(_upsert_variant_rows([payload]).data)

def get_workout_sessions(limit: int = 100, offset: int = 0, since: str | None = None) -> List[dict]:
    """Return list of workout sessions ordered by date DESC.

    Uses DB-level LIMIT/OFFSET so callers never fetch more rows than needed.
    `since` is an ISO date string (e.g. "2025-12-17") for an inclusive date floor.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> List[dict]:
        q = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at")
        )
        if since:
            q = q.gte("date", since)
        resp = q.order("date", desc=True).range(offset, offset + limit - 1).execute()
        return resp.data or []

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_workout_sessions retry error: %s", e2)
                return []
        db_core.logger.error("get_workout_sessions error: %s", e)
        return []


def get_total_session_count() -> int:
    """Count all completed training sessions (muscu + HIIT, all-time)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return 0
    try:
        muscu = (
            db_core._client.table("workout_sessions")
            .select("id", count="exact")
            .or_("completed.eq.true,rpe.not.is.null")
            .execute()
        ).count or 0
        hiit = (
            db_core._client.table("hiit_logs")
            .select("id", count="exact")
            .execute()
        ).count or 0
        return muscu + hiit
    except Exception as e:
        db_core.logger.error("get_total_session_count error: %s", e)
        return 0


def get_all_time_volume_lbs() -> float:
    """Sum all session volume from v_session_volume view."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return 0.0
    try:
        resp = (
            db_core._client.table("v_session_volume")
            .select("total_volume")
            .execute()
        )
        return round(sum(float(r.get("total_volume") or 0) for r in (resp.data or [])), 0)
    except Exception as e:
        db_core.logger.error("get_all_time_volume_lbs error: %s", e)
        return 0.0


def get_session_streaks() -> dict:
    """Return current and all-time longest workout streak.

    Unified source: muscu (completed/rpe) + HIIT + cardio.
    Mirrors the logic in api/routes/analytics_stats.py:api_stats_streaks().
    """
    from datetime import date as _date, timedelta
    from db_body import get_hiit_logs, get_cardio_logs

    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {"current": 0, "longest": 0}

    all_dates: set = set()

    # 1. Muscu sessions — same condition as canonical endpoint
    try:
        resp = (
            db_core._client.table("workout_sessions")
            .select("date")
            .or_("completed.eq.true,rpe.not.is.null")
            .order("date")
            .execute()
        )
        for r in (resp.data or []):
            d = r.get("date")
            if d:
                all_dates.add(d)
    except Exception as e:
        db_core.logger.error("get_session_streaks muscu error: %s", e)

    # 2. HIIT logs
    for h in get_hiit_logs(limit=730):
        d = h.get("date")
        if d:
            all_dates.add(d)

    # 3. Cardio logs
    for c in get_cardio_logs(limit=730):
        d = c.get("date")
        if d:
            all_dates.add(d)

    if not all_dates:
        return {"current": 0, "longest": 0}

    today_str = _today_mtl()
    today = _date.fromisoformat(today_str)

    # Current streak
    current = 0
    d = today if today_str in all_dates else today - timedelta(days=1)
    while current < 730:
        if d.isoformat() in all_dates:
            current += 1
            d -= timedelta(days=1)
        else:
            break

    # Longest streak
    sorted_dates = sorted(_date.fromisoformat(s) for s in all_dates)
    longest = run = 0
    prev = None
    for d_obj in sorted_dates:
        run = run + 1 if (prev and (d_obj - prev).days == 1) else 1
        longest = max(longest, run)
        prev = d_obj

    return {"current": current, "longest": longest}


def get_workout_session(date: str) -> Optional[dict]:
    """Return a single workout session by date (is_second=False), or None."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        resp = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at,duration_parts")
            .eq("date", date)
            .eq("session_type", "morning")
            .limit(1)
            .execute()
        )
        return resp.data[0] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.debug("get_workout_session(%s) retry error: %s", date, e2)
                return None
        db_core.logger.debug("get_workout_session(%s) error: %s", date, e)
        return None


def get_or_create_workout_session(date: str) -> dict:
    """Return the workout session for *date*, creating a minimal stub if none exists."""
    existing = get_workout_session(date)
    if existing:
        return existing
    return create_workout_session(date)


def get_workout_session_second(date: str) -> Optional[dict]:
    """Return the second (is_second=True) workout session for a date, or None."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        resp = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at,duration_parts")
            .eq("date", date)
            .eq("is_second", True)
            .single()
            .execute()
        )
        return resp.data

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.debug("get_workout_session_second(%s) retry error: %s", date, e2)
                return None
        db_core.logger.debug("get_workout_session_second(%s) error: %s", date, e)
        return None


def get_or_create_workout_session_second(date: str) -> dict:
    """Return the second session for *date*, creating a stub if none exists."""
    existing = get_workout_session_second(date)
    if existing:
        return existing
    return create_workout_session(date, is_second=True, session_type="evening")


def get_workout_session_bonus(date: str) -> Optional[dict]:
    """Return the bonus (session_type='bonus') workout session for a date, or None."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        resp = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at,duration_parts")
            .eq("date", date)
            .eq("session_type", "bonus")
            .limit(1)
            .execute()
        )
        return resp.data[0] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.debug("get_workout_session_bonus(%s) retry error: %s", date, e2)
                return None
        db_core.logger.debug("get_workout_session_bonus(%s) error: %s", date, e)
        return None


def get_or_create_workout_session_bonus(date: str) -> dict:
    """Return the bonus session for *date*, creating a stub if none exists."""
    existing = get_workout_session_bonus(date)
    if existing:
        return existing
    return create_workout_session(date, session_type="bonus")


_SESSION_TYPE_ORDER = {"morning": 0, "evening": 1, "bonus": 2}


def get_today_sessions_all(date: str) -> list[dict]:
    """Return all workout sessions for a date (morning, evening, bonus), sorted by session_type.

    Centralise la lecture de toutes les sessions d'un même jour pour les calculs
    agrégés (durée, volume, logged_names). Ne filtre PAS par slot.

    Ordre canonique morning → evening → bonus (SOURCE unique — tous les consommateurs
    en aval héritent, ne pas re-sort ailleurs).
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> list[dict]:
        resp = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at")
            .eq("date", date)
            .execute()
        )
        rows = list(resp.data or [])
        rows.sort(key=lambda r: _SESSION_TYPE_ORDER.get(r.get("session_type") or "", 99))
        return rows

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.debug("get_today_sessions_all(%s) retry error: %s", date, e2)
                return []
        db_core.logger.debug("get_today_sessions_all(%s) error: %s", date, e)
        return []


def get_daily_session_volumes(days: int = 500) -> dict[str, float]:
    """Return {date: total_volume_summed_across_all_sessions} pour les N derniers jours.

    Lit v_session_volume (1 ligne par session) et somme côté Python par date pour
    couvrir les jours splittés (morning + evening + bonus → un seul total jour).
    Cohérent avec get_today_sessions_all qui ne filtre pas par slot.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}

    from datetime import date as _date, timedelta
    cutoff = (_date.fromisoformat(_today_mtl()) - timedelta(days=days)).isoformat()
    result: dict[str, float] = {}

    def _do() -> None:
        resp = (
            db_core._client.table("v_session_volume")
            .select("date, total_volume")
            .gte("date", cutoff)
            .execute()
        )
        for row in (resp.data or []):
            d = str(row.get("date", ""))[:10]
            if not d:
                continue
            v = row.get("total_volume")
            if v is None:
                continue
            result[d] = result.get(d, 0.0) + float(v)

    try:
        _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                _do()
            except Exception as e2:
                db_core.logger.debug("get_daily_session_volumes retry error: %s", e2)
        else:
            db_core.logger.debug("get_daily_session_volumes error: %s", e)

    return result


def _round_rpe_half(value) -> float:
    """RPE arrondi au demi-point, demi vers le haut (7.25 → 7.5) ; round() arrondirait au pair."""
    return math.floor(float(value) * 2 + 0.5) / 2


def _normalize_session_patch(patch: Optional[dict]) -> dict:
    """Règle unique matin / soir / bonus : rpe au 0,5 (colonne NUMERIC(4,1), migration 107),
    duration_min et energy_pre entiers, valeurs None ignorées, autres clés écartées."""
    out: dict = {}
    for k in ("rpe", "comment", "duration_min", "energy_pre", "session_name"):
        v = (patch or {}).get(k)
        if v is None:
            continue
        if k == "rpe":
            out[k] = _round_rpe_half(v)
        elif k in ("duration_min", "energy_pre"):
            out[k] = int(float(v))
        else:
            out[k] = v
    if (patch or {}).get("duration_parts"):           # migration 113 : minutes par partie (reprise)
        out["duration_parts"] = patch["duration_parts"]
    return out


def create_workout_session(
    date: str,
    rpe=None,
    comment=None,
    duration_min=None,
    energy_pre=None,
    is_second: bool = False,
    session_type: str = "morning",
    session_name: str | None = None,
) -> dict:
    """Insert a new workout session row. Returns the created record."""
    payload: dict = {"date": date, "is_second": is_second, "session_type": session_type}
    if rpe is not None:
        payload["rpe"] = _round_rpe_half(rpe)
    if duration_min is not None:
        payload["duration_min"] = int(float(duration_min))
    if energy_pre is not None:
         payload["energy_pre"] = int(float(energy_pre))

    if comment is not None:
        payload["comment"] = comment
    if session_name is not None:
        payload["session_name"] = session_name

    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}

    def _do() -> dict:
        resp = db_core._client.table("workout_sessions").insert(payload).execute()
        return resp.data[0] if resp.data else payload

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("create_workout_session retry error: %s", e2)
                return {}
        db_core.logger.error("create_workout_session error: %s", e)
        return {}


def complete_workout_session(date: str, patch: Optional[dict] = None) -> bool:
    """Mark a workout session as completed and persist session metadata."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        # Warn when completing a session that has no exercise logs — likely a
        # crash-during-write scenario where exercise data was lost.
        try:
            session_row = (
                db_core._client.table("workout_sessions")
                .select("id")
                .eq("date", date)
                .eq("session_type", "morning")
                .single()
                .execute()
            )
            if session_row.data:
                log_check = (
                    db_core._client.table("exercise_logs")
                    .select("id", count="exact")
                    .eq("session_id", session_row.data["id"])
                    .limit(1)
                    .execute()
                )
                if (log_check.count or 0) == 0:
                    db_core.logger.warning(
                        "complete_workout_session: completing session %s on %s with zero exercise_logs",
                        session_row.data["id"], date,
                    )
        except Exception:
            pass  # guard should never block completion

        data = {"completed": True, **_normalize_session_patch(patch)}
        resp = (
            db_core._client.table("workout_sessions")
            .update(data)
            .eq("date", date)
            .eq("session_type", "morning")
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
                db_core.logger.error("complete_workout_session retry error: %s", e2)
                return False
        db_core.logger.error("complete_workout_session error: %s", e)
        return False


def complete_workout_session_bonus(date: str, patch: Optional[dict] = None) -> bool:
    """Mark a bonus session as completed and persist session metadata."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        data = {"completed": True, **_normalize_session_patch(patch)}
        resp = (
            db_core._client.table("workout_sessions")
            .update(data)
            .eq("date", date)
            .eq("session_type", "bonus")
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
                db_core.logger.error("complete_workout_session_bonus retry error: %s", e2)
                return False
        db_core.logger.error("complete_workout_session_bonus error: %s", e)
        return False


def update_workout_session_bonus(date: str, patch: dict) -> bool:
    """Update fields on a bonus session. Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = (
            db_core._client.table("workout_sessions")
            .update(patch)
            .eq("date", date)
            .eq("session_type", "bonus")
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
                db_core.logger.error("update_workout_session_bonus retry error: %s", e2)
                return False
        db_core.logger.error("update_workout_session_bonus error: %s", e)
        return False


def delete_workout_session_by_type(date: str, session_type: str = "morning") -> bool:
    """Delete a single session row by date + session_type."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = (
            db_core._client.table("workout_sessions")
            .delete()
            .eq("date", date)
            .eq("session_type", session_type)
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
                db_core.logger.error("delete_workout_session_by_type retry error: %s", e2)
                return False
        db_core.logger.error("delete_workout_session_by_type error: %s", e)
        return False


def delete_exercise_logs_for_session(session_id: str) -> bool:
    """Delete all exercise_logs for a given session_id."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        db_core._client.table("exercise_logs").delete().eq("session_id", session_id).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_exercise_logs_for_session retry error: %s", e2)
                return False
        db_core.logger.error("delete_exercise_logs_for_session error: %s", e)
        return False


def upsert_exercise_log_direct(
    session_id: str,
    exercise_name: str,
    weight: float,
    reps: str,
    sets_json: list | None = None,
    rpe: float | None = None,
    pain_zone: str | None = None,
    notes: str | None = None,
    distance_m: float | None = None,
    protocol_completed: bool | None = None,
    occurrence_key: str = "",
    variants: list[dict] | None = None,
    card_complete: bool = False,
    keep_existing: bool = False,
    card_variants: set | None = None,
) -> bool:
    """Écrit une carte de séance : une ligne par variante (migration 129).

    `variants` = [{weight_type, bar_weight?, weight, reps, sets_json, distance_m}] (découpage par
    équipement, /api/log) ; absent → une ligne sans équipement avec weight/reps/sets_json.
    Toutes les lignes partent en UN upsert (tout ou rien). Ensuite seulement, si `card_complete`
    (l'envoi contient la carte entière) et que l'upsert a réussi, les autres variantes de la MÊME
    carte (séance, exercice, côté, occurrence) sont supprimées — y compris une ancienne ligne NULL —
    mais SEULEMENT celles que l'app déclare avoir chargées (`card_variants`, None = ligne NULL) :
    une carte rouverte sans toutes ses variantes ne retire jamais celle qu'elle n'a pas vue.
    `card_variants` absent (app d'avant ce correctif, file hors ligne déjà en attente) → rien supprimé.
    Ancienne clé encore en base (129b non exécutée) + 2e variante → VariantKeyPending, rien d'écrit.
    `keep_existing` (envoi SANS équipement : Watch, ancienne file hors ligne) : la ligne unique de la
    carte est mise à jour par id et garde son weight_type ; aucune ligne → ligne NULL + avertissement ;
    plusieurs → AmbiguousVariant, rien d'écrit ni supprimé. Jamais de suppression dans ce cas.
    """
    if not isinstance(occurrence_key, str) or len(occurrence_key.encode("utf-8")) > 160:
        return False
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False
    if variants is None:
        variants = [{"weight_type": None, "weight": weight, "reps": reps,
                     "sets_json": sets_json, "distance_m": distance_m}]

    def _do() -> bool:
        exercise_id = get_or_create_exercise_id(exercise_name)
        if not exercise_id:
            db_core.logger.warning("upsert_exercise_log_direct: exercise '%s' unavailable", exercise_name)
            return False
        common = {"session_id": session_id, "exercise_id": exercise_id, "side": "both",
                  "occurrence_key": occurrence_key}
        if rpe is not None:
            common["rpe"] = round(float(rpe), 1)
        if pain_zone:
            common["pain_zone"] = pain_zone
        if notes:
            common["notes"] = notes
        if protocol_completed is not None:
            common["protocol_completed"] = protocol_completed
        if keep_existing:
            v = variants[0]
            fields = {k: c for k, c in common.items()
                      if k not in ("session_id", "exercise_id", "side", "occurrence_key")}
            fields.update({"weight": v["weight"], "reps": v["reps"]})
            if v.get("sets_json") is not None:
                fields["sets_json"] = v["sets_json"]
            if v.get("distance_m") is not None:
                fields["distance_m"] = v["distance_m"]
            return _write_keeping_variant(session_id, exercise_id, fields, occurrence_key=occurrence_key)
        rows = []
        for v in variants:
            row = {**common, **log_context(v.get("weight_type"), v.get("bar_weight")),
                   "weight": v["weight"], "reps": v["reps"]}
            if v.get("sets_json") is not None:
                row["sets_json"] = v["sets_json"]
            if v.get("distance_m") is not None:
                row["distance_m"] = v["distance_m"]
            rows.append(row)
        # Un upsert par lot : PostgREST exige les mêmes clés sur chaque ligne.
        keys = set().union(*rows)
        rows = [{k: r.get(k) for k in keys} for r in rows]
        resp = _upsert_variant_rows(rows)
        if not resp.data:
            return False
        if card_complete and card_variants:
            written = {r["weight_type"] for r in rows}
            orphans = [r["id"] for r in _variant_rows(session_id, exercise_id, "both", occurrence_key)
                       if r.get("weight_type") not in written and r.get("weight_type") in card_variants]
            if orphans:
                db_core._client.table("exercise_logs").delete().in_("id", orphans).execute()
        return True

    try:
        return _do()
    except (VariantKeyPending, AmbiguousVariant):
        raise
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except (VariantKeyPending, AmbiguousVariant):
                raise
            except Exception as e2:
                db_core.logger.error("upsert_exercise_log_direct retry error: %s", e2)
                return False
        db_core.logger.error("upsert_exercise_log_direct error: %s", e)
        return False


def get_exercise_history_grouped_by_session(session_ids: list | None = None) -> dict:
    """Return exercise history keyed by workout_sessions.id (UUID string).

    Paginates through exercise_logs to bypass Supabase's 1000-row default cap.
    Returns: {session_id: [{"exercise": name, "weight": w, "reps": r}, ...]}
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}
    result: dict = {}
    page_size = 1000
    offset = 0

    def _do() -> dict:
        nonlocal result, offset
        result = {}
        offset = 0
        while True:
            q = (
                db_core._client.table("exercise_logs")
                .select("weight, reps, sets_json, session_id, occurrence_key, weight_type, exercises(name, weight_type)")
                .order("id")
                .range(offset, offset + page_size - 1)
            )
            if session_ids:
                q = q.in_("session_id", session_ids)
            resp = q.execute()
            rows = resp.data or []
            for r in rows:
                sid = r.get("session_id")
                name = (r.get("exercises") or {}).get("name")
                if not sid or not name:
                    continue
                result.setdefault(sid, []).append({
                    "exercise": name,
                    "occurrence_key": r.get("occurrence_key", ""),
                    "weight":   r.get("weight", 0),
                    "reps":     r.get("reps", ""),
                    "sets":     r.get("sets_json") or [],
                    # Variante (lot 2) : l'appelant connaît la date de la séance → progression.tag_variant.
                    "weight_type": r.get("weight_type"),
                    "catalogue_weight_type": (r.get("exercises") or {}).get("weight_type"),
                })
            if len(rows) < page_size:
                break
            offset += page_size
        return result

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_history_grouped_by_session retry error: %s", e2)
                return result  # return partial data rather than empty
        db_core.logger.error("get_exercise_history_grouped_by_session error: %s", e)
        return result  # return partial data rather than empty


def update_workout_session_by_type(date: str, session_type: str, patch: dict) -> bool:
    """Update fields on a workout session identified by date + session_type."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = (
            db_core._client.table("workout_sessions")
            .update(patch)
            .eq("date", date)
            .eq("session_type", session_type)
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
                db_core.logger.error("update_workout_session_by_type(%s,%s) retry error: %s", date, session_type, e2)
                return False
        db_core.logger.error("update_workout_session_by_type(%s,%s) error: %s", date, session_type, e)
        return False


def complete_workout_session_by_id(session_id: str, patch: Optional[dict] = None) -> bool:
    """Marque terminée la séance d'id donné (une seule clé : la ligne trouvée par get_or_create
    est celle mise à jour). 0 ligne touchée = échec journalisé, jamais silencieux."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = (
            db_core._client.table("workout_sessions")
            .update({"completed": True, **_normalize_session_patch(patch)})
            .eq("id", session_id)
            .execute()
        )
        if not resp.data:
            db_core.logger.error("complete_workout_session_by_id(%s): 0 row updated", session_id)
            return False
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("complete_workout_session_by_id(%s) retry error: %s", session_id, e2)
                return False
        db_core.logger.error("complete_workout_session_by_id(%s) error: %s", session_id, e)
        return False


INT_FIELDS = {"duration_min", "energy_pre"}  # rpe : NUMERIC(4,1) depuis 107, arrondi au 0,5 ci-dessous
DECIMAL_FIELDS: set = set()

def update_workout_session(date: str, patch: dict) -> bool:
    """Update fields on a workout session by date. Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        cleaned = {}

        for k, v in patch.items():
            if v is None:
                cleaned[k] = None
            elif k == "rpe":
                cleaned[k] = _round_rpe_half(v)
            elif k in INT_FIELDS:
                cleaned[k] = int(float(v))
            elif k in DECIMAL_FIELDS:
                cleaned[k] = round(float(v), 1)
            else:
                cleaned[k] = v

        resp = (
            db_core._client.table("workout_sessions")
            .update(cleaned)
            .eq("date", date)
            .eq("session_type", "morning")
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
                db_core.logger.error("update_workout_session retry error: %s", e2)
                return False
        db_core.logger.error("update_workout_session error: %s", e)
        return False


def delete_workout_session(date: str) -> bool:
    """Delete a workout session and its exercise_logs (cascade). Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = db_core._client.table("workout_sessions").delete().eq("date", date).execute()
        return bool(resp.data)

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_workout_session retry error: %s", e2)
                return False
        db_core.logger.error("delete_workout_session error: %s", e)
        return False


# ---------------------------------------------------------------------------
# Exercise logs
# ---------------------------------------------------------------------------

def get_exercise_history(exercise_name: str, limit: int = 50) -> List[dict]:
    """Return [{date, weight, reps, session_id}] newest first."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> List[dict]:
        ex_id = get_exercise_id(exercise_name)
        if not ex_id:
            return []
        resp = (
            db_core._client.table("exercise_logs")
            .select("weight, reps, sets_json, session_id, workout_sessions(date)")
            .eq("exercise_id", ex_id)
            .order("workout_sessions(date)", desc=True)
            .limit(limit)
            .execute()
        )
        rows = resp.data or []
        return [
            {
                "date":       r["workout_sessions"]["date"],
                "weight":     r["weight"],
                "reps":       r["reps"],
                "sets_json":  r.get("sets_json"),
                "session_id": r["session_id"],
            }
            for r in rows
            if r.get("workout_sessions")
        ]

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_history(%s) retry error: %s", exercise_name, e2)
                return []
        db_core.logger.error("get_exercise_history(%s) error: %s", exercise_name, e)
        return []


def get_all_exercise_history(cutoff_days: int = 180, full_history: bool = False) -> dict:
    """Return {exercise_name: [{date, weight, reps}]} for all exercises in one query.

    Used by load_weights() to avoid N+1 per-exercise queries.
    Pass full_history=True for callers that need all-time data (PRs, all-time records).
    Otherwise the SQL query is bounded by cutoff_days — no Python-side full scan.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}
    from datetime import date as _date, timedelta
    cutoff = None if full_history else (_date.fromisoformat(_today_mtl()) - timedelta(days=cutoff_days)).isoformat()
    page_size = 1000

    def _do() -> dict:
        result: dict = {}
        offset = 0
        while True:
            q = (
                db_core._client.table("exercise_logs")
                .select("weight, reps, sets_json, weight_type, bar_weight, input_mode, exercises(name, weight_type), "
                        "workout_sessions(date, session_type)")
            )
            if cutoff:
                q = q.gte("workout_sessions.date", cutoff)
            resp = q.range(offset, offset + page_size - 1).execute()
            rows = resp.data or []
            for r in rows:
                name = (r.get("exercises") or {}).get("name")
                ws = r.get("workout_sessions") or {}
                date = ws.get("date")
                if not name or not date:
                    continue
                if cutoff and date < cutoff:  # safety net
                    continue
                entry = {"date": date, "weight": r.get("weight"), "reps": r.get("reps")}
                # session_type porté par la row workout_sessions — indispensable pour
                # que restoreLogResults matin ignore un log soir plus riche du même
                # jour (contamination inverse du crime 2026-07-20 : tri par sets DESC
                # ferait remonter la row soir en tête de history alors qu'on restaure
                # une séance matin).
                st = ws.get("session_type")
                if st:
                    entry["session_type"] = st
                entry.update({k: r[k] for k in SNAPSHOT_KEYS if r.get(k) is not None})
                tag_variant(entry, r.get("weight_type"), (r.get("exercises") or {}).get("weight_type"))
                sets_json = r.get("sets_json")
                if sets_json:
                    if isinstance(sets_json, str):
                        import json as _json
                        try:
                            sets_json = _json.loads(sets_json)
                        except Exception:
                            sets_json = []
                    # Nuance : sets_json=[] (list vide) = placeholder Crime 4 (row copiée
                    # matin→soir avec weight/reps agrégés mais aucun détail par set) —
                    # traité comme absent, weight/reps restent la seule vérité. Un vieux
                    # log pré-migration sets_json a sets_json=NULL (pas []) et tombe déjà
                    # sur le `if sets_json:` L894 → non impacté.
                    if isinstance(sets_json, list) and sets_json:
                        entry["sets"] = sets_json
                result.setdefault(name, []).append(entry)
            if len(rows) < page_size:
                break
            offset += page_size
        # Sort each exercise history newest-first. À date égale, la row avec des
        # sets non-vides passe en tête — le prefill iOS (perSideExact) tombe sur
        # les vrais sets, pas sur la row placeholder Crime 4 (matin copié en soir).
        for name in result:
            result[name].sort(
                key=lambda x: (x.get("date", ""), len(x.get("sets") or [])),
                reverse=True,
            )
        # Compaction (name, date) : après le tri newest+richest-first, retirer
        # les doublons Crime 4 (row clone matin↔soir/bonus, sets_json vide côté
        # clone). Exception défensive : si TOUTES les rows d'un groupe (name,
        # date) sont non-vides ET distinctes → vraies séances distinctes
        # (matin+bonus réels), on garde toutes. 0 cas mesuré sur 90j au
        # 2026-07-28 (audit chantier stats), protection future. Les 11 callers
        # de get_all_exercise_history sont tous agrégatoires (Stats, PRs,
        # readiness, plateau, patterns, phoenix, season, workout_dna,
        # time_capsule, backfill_prs) — aucun ne veut l'historique brut.
        # Lot 2 : le groupe est (date, variante) — deux variantes le même jour restent deux entrées.
        import json as _json_cmp
        for name in result:
            entries = result[name]
            if len(entries) < 2:
                continue
            compacted = []
            for d in dict.fromkeys(e.get("date") for e in entries):
                day = [e for e in entries if e.get("date") == d]
                for v in dict.fromkeys(e.get("variant") for e in day):
                    group = [e for e in day if e.get("variant") == v]
                    if len(group) == 1:
                        compacted.append(group[0])
                        continue
                    all_rich = all(g.get("sets") for g in group)
                    distinct = len({_json_cmp.dumps(g.get("sets"), sort_keys=True) for g in group})
                    if all_rich and distinct == len(group):
                        compacted.extend(group)
                    else:
                        compacted.append(group[0])
            result[name] = compacted
        return result

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_all_exercise_history retry error: %s", e2)
                return {}
        db_core.logger.error("get_all_exercise_history error: %s", e)
        return {}


def get_exercise_history_bulk(exercise_names: list[str], limit_per: int = 20, *, strict: bool = False, cutoff: str | None = None) -> dict:
    """Return {exercise_name: [{date, weight, reps, sets_json}]} for a subset of exercises.

    This is a performance-critical helper for /api/seance_data: we only need
    today's exercises, not the full training history for every exercise.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict: raise RuntimeError("Progression data unavailable")
        return {}
    names = [n for n in exercise_names if isinstance(n, str) and n.strip()]
    if not names:
        return {}

    def _do() -> dict:
        ex_rows = (
            db_core._client.table("exercises")
            .select("id,name,weight_type")
            .in_("name", names)
            .is_("deleted_at", "null")
            .execute()
        ).data or []
        id_to_name = {r["id"]: r["name"] for r in ex_rows if r.get("id") and r.get("name")}
        catalogue_wt = {r["id"]: r.get("weight_type") for r in ex_rows if r.get("id")}
        ex_ids = list(id_to_name.keys())
        if not ex_ids:
            return {}

        resp = (
            db_core._client.table("exercise_logs")
            .select("exercise_id, weight, reps, sets_json, notes, weight_type, bar_weight, input_mode, "
                    "workout_sessions(date)")
            .in_("exercise_id", ex_ids)
            .order("workout_sessions(date)", desc=True)
            .execute()
        )
        rows = resp.data or []
        result: dict[str, list[dict]] = {id_to_name[i]: [] for i in ex_ids if i in id_to_name}
        for r in rows:
            ex_id = r.get("exercise_id")
            name = id_to_name.get(ex_id)
            if not name:
                continue
            d = (r.get("workout_sessions") or {}).get("date")
            if not d or (cutoff is not None and d > cutoff):
                continue
            lst = result.setdefault(name, [])
            if len(lst) >= limit_per:
                continue
            entry = {"date": d, "weight": r.get("weight"), "reps": r.get("reps")}
            if r.get("sets_json"):
                entry["sets"] = r.get("sets_json")
            if r.get("notes"):
                entry["notes"] = r.get("notes")
            entry.update({k: r[k] for k in SNAPSHOT_KEYS if r.get(k) is not None})
            tag_variant(entry, r.get("weight_type"), catalogue_wt.get(ex_id))
            lst.append(entry)
        return result

    try:
        return _do()
    except Exception as e:
        if strict: raise
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_history_bulk retry error: %s", e2)
                return {}
        db_core.logger.error("get_exercise_history_bulk error: %s", e)
        return {}


def get_session_exercise_logs(session_date: str) -> List[dict]:
    """Return [{exercise_name, weight, reps}] for ALL sessions on a given date.

    Lit toutes les sessions du jour (morning + evening + bonus) via
    get_today_sessions_all et concatène leurs exercise_logs. Le streak et
    autres consommateurs comptent ainsi les jours où la seule séance est
    une bonus (jour de repos).
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> List[dict]:
        sessions = get_today_sessions_all(session_date)
        if not sessions:
            return []
        session_ids = [s["id"] for s in sessions]
        resp = (
            db_core._client.table("exercise_logs")
            .select("weight, reps, exercises(name)")
            .in_("session_id", session_ids)
            .execute()
        )
        rows = resp.data or []
        return [
            {
                "exercise_name": r["exercises"]["name"],
                "occurrence_key": r.get("occurrence_key", ""),
                "weight": r["weight"],
                "reps": r["reps"],
            }
            for r in rows
            if r.get("exercises")
        ]

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_session_exercise_logs(%s) retry error: %s", session_date, e2)
                return []
        db_core.logger.error("get_session_exercise_logs(%s) error: %s", session_date, e)
        return []


def get_previous_session_by_name(current_date: str, session_name: str) -> Optional[dict]:
    return next(iter(get_previous_sessions_by_name(current_date, session_name, limit=1)), None)


def get_previous_sessions_by_name(current_date: str, session_name: str, limit: int = 8) -> List[dict]:
    """Séances passées du même nom canonique, plus récente d'abord (au plus `limit`),
    strictement avant current_date : même séance au sens canonique (« Lundi Push A » ≡ « Push A », session_names.canonical_session_name).

    Requête par suffixe (ilike « %Push A ») puis filtre exact sur le nom canonique : l'historique
    n'est jamais réécrit, la comparaison ignore le jour des deux côtés.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []
    wanted = canonical_session_name(session_name)
    if not wanted:
        return []
    pattern = "%" + wanted.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

    def _do() -> List[dict]:
        resp = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at")
            .ilike("session_name", pattern)
            .lt("date", current_date)
            .order("date", desc=True)
            .limit(50)
            .execute()
        )
        # ponytail: 50 suffixes candidats suffisent (les plus récents qui matchent gagnent).
        return [r for r in (resp.data or [])
                if canonical_session_name(r.get("session_name")) == wanted][:limit]

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_previous_session_by_name(%s,%s) retry error: %s", current_date, session_name, e2)
                return []
        db_core.logger.error("get_previous_session_by_name(%s,%s) error: %s", current_date, session_name, e)
        return []


def get_workout_session_by_type(date: str, session_type: str) -> Optional[dict]:
    """Return workout session for date + session_type, or None."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        resp = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at")
            .eq("date", date)
            .eq("session_type", session_type)
            .limit(1)
            .execute()
        )
        return resp.data[0] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_workout_session_by_type(%s,%s) retry error: %s", date, session_type, e2)
                return None
        db_core.logger.error("get_workout_session_by_type(%s,%s) error: %s", date, session_type, e)
        return None


def get_exercise_logs_for_session_with_names(session_id: str, *, strict: bool = False) -> List[dict]:
    """Return [{exercise_name, weight, reps, sets_json}] for a session_id."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict: raise RuntimeError("Progression data unavailable")
        return []

    def _do() -> List[dict]:
        rows = []
        offset = 0
        while True:
            page = (db_core._client.table("exercise_logs")
                    .select("id, weight, reps, sets_json, occurrence_key, weight_type, bar_weight, input_mode, "
                            "exercises(name, weight_type)")
                    .eq("session_id", session_id).order("id")
                    .range(offset, offset + 999).execute()).data or []
            rows.extend(page)
            if len(page) < 1000:
                break
            offset += 1000
        return [
            {"exercise_name": r["exercises"]["name"],
             "occurrence_key": r.get("occurrence_key", ""),
             "weight": r["weight"], "reps": r["reps"],
             "sets_json": r.get("sets_json") or [],
             # Variante (lot 2) : l'appelant connaît la date de la séance → progression.tag_variant.
             "catalogue_weight_type": r["exercises"].get("weight_type"),
             **{k: r[k] for k in SNAPSHOT_KEYS if r.get(k) is not None}}
            for r in rows if r.get("exercises")
        ]

    try:
        return _do()
    except Exception as e:
        if strict: raise
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_logs_for_session_with_names(%s) retry error: %s", session_id, e2)
                return []
        db_core.logger.error("get_exercise_logs_for_session_with_names(%s) error: %s", session_id, e)
        return []


def get_exercise_logs_since(cutoff_date: str) -> List[dict]:
    """Return exercise logs since cutoff_date (inclusive) with muscles info.

    Returns [{exercise_name, muscles, muscle_group, muscle_specific, sets_json, rpe, date}].
    Used by muscle_volume.compute_weekly_hard_sets().
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> List[dict]:
        resp = (
            db_core._client.table("exercise_logs")
            .select("sets_json, exercises(name, muscles, muscle_group, muscle_specific), workout_sessions(date, rpe)")
            .gte("workout_sessions.date", cutoff_date)
            .execute()
        )
        rows = resp.data or []
        result = []
        for r in rows:
            ex  = r.get("exercises") or {}
            ses = r.get("workout_sessions") or {}
            if not ex.get("name") or not ses.get("date"):
                continue
            result.append({
                "exercise_name":  ex["name"],
                "muscles":        ex.get("muscles") or [],
                "muscle_group":   ex.get("muscle_group") or "",
                "muscle_specific": ex.get("muscle_specific") or "",
                "sets_json":      r.get("sets_json") or [],
                "rpe":            ses.get("rpe"),
                "date":           ses["date"],
            })
        return result

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_logs_since(%s) retry error: %s", cutoff_date, e2)
                return []
        db_core.logger.error("get_exercise_logs_since(%s) error: %s", cutoff_date, e)
        return []


def get_previous_session_by_exercises(ref_date: str, session_type: str, exercise_names: list) -> Optional[dict]:
    """
    Find the most recent session before ref_date whose exercise_logs contain
    the most overlap with exercise_names.  Used as fallback when session_name
    is NULL (sessions logged before migration 010).

    Three queries: exercise IDs → session IDs with overlap count → session rows.
    Returns the most recent session with ≥40% exercise overlap, or the most
    recent session among the candidates if none reaches the threshold.
    """
    if not exercise_names or db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        # 1. Resolve exercise names → IDs
        ex_resp = (
            db_core._client.table("exercises")
            .select("id")
            .in_("name", exercise_names)
            .is_("deleted_at", "null")
            .execute()
        )
        ex_ids = [e["id"] for e in (ex_resp.data or [])]
        if not ex_ids:
            return None

        # 2. Find session IDs that have any of those exercises
        logs_resp = (
            db_core._client.table("exercise_logs")
            .select("session_id, exercise_id")
            .in_("exercise_id", ex_ids)
            .limit(1000)
            .execute()
        )
        session_counts: dict = {}
        for log in (logs_resp.data or []):
            sid = log["session_id"]
            session_counts[sid] = session_counts.get(sid, 0) + 1
        if not session_counts:
            return None

        # 3. Filter to sessions of the right type before ref_date
        sessions_resp = (
            db_core._client.table("workout_sessions")
            .select("id, date, session_type, session_name")
            .in_("id", list(session_counts.keys()))
            .eq("session_type", session_type)
            .lt("date", ref_date)
            .order("date", desc=True)
            .limit(10)
            .execute()
        )
        candidates = sessions_resp.data or []
        if not candidates:
            return None

        threshold = max(1, len(exercise_names) * 0.4)
        for s in candidates:
            if session_counts.get(s["id"], 0) >= threshold:
                return s
        return candidates[0]

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_previous_session_by_exercises(%s) retry error: %s", ref_date, e2)
                return None
        db_core.logger.error("get_previous_session_by_exercises(%s) error: %s", ref_date, e)
        return None


def get_previous_session_of_type(current_date: str, session_type: str) -> Optional[dict]:
    """Return the most recent workout_session of session_type strictly before current_date."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        resp = (
            db_core._client.table("workout_sessions")
            .select("id,date,rpe,comment,duration_min,energy_pre,session_name,is_second,session_type,completed,logged_at")
            .eq("session_type", session_type)
            .lt("date", current_date)
            .order("date", desc=True)
            .limit(1)
            .execute()
        )
        return resp.data[0] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_previous_session_of_type(%s,%s) retry error: %s", current_date, session_type, e2)
                return None
        db_core.logger.error("get_previous_session_of_type(%s,%s) error: %s", current_date, session_type, e)
        return None


def get_exercise_info(exercise_name: str) -> Optional[dict]:
    """Return exercise row (category, load_profile, default_scheme) from exercises table."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[dict]:
        resp = (
            db_core._client.table("exercises")
            .select("name, category, load_profile, default_scheme")
            .eq("name", exercise_name)
            .is_("deleted_at", "null")
            .limit(1)
            .execute()
        )
        return resp.data[0] if resp.data else None

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_info(%s) retry error: %s", exercise_name, e2)
                return None
        db_core.logger.error("get_exercise_info(%s) error: %s", exercise_name, e)
        return None


def get_exercises_info_bulk(exercise_names: list[str], *, strict: bool = False) -> dict[str, dict]:
    """Batch fetch exercise info for multiple exercises.

    Returns: {exercise_name: {category, load_profile, default_scheme, muscles}}
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        if strict: raise RuntimeError("Progression data unavailable")
        return {}
    names = [n for n in exercise_names if isinstance(n, str) and n.strip()]
    if not names:
        return {}

    def _do() -> dict[str, dict]:
        resp = (
            db_core._client.table("exercises")
            .select("name, type, current_weight, category, load_profile, default_scheme, muscles, muscle_group, muscle_specific, secondary_muscles, movement_pattern, weight_type, tracking_type")
            .in_("name", names)
            .is_("deleted_at", "null")
            .execute()
        )
        return {row["name"]: row for row in (resp.data or []) if row.get("name")}

    try:
        return _do()
    except Exception as e:
        if strict: raise
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercises_info_bulk retry error: %s", e2)
                return {}
        db_core.logger.error("get_exercises_info_bulk error: %s", e)
        return {}


def update_exercise_default_scheme(exercise_name: str, default_scheme: str) -> bool:
    """Update exercises.default_scheme for an exercise."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        db_core._client.table("exercises").update({"default_scheme": default_scheme}).eq("name", exercise_name).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("update_exercise_default_scheme(%s) retry error: %s", exercise_name, e2)
                return False
        db_core.logger.error("update_exercise_default_scheme(%s) error: %s", exercise_name, e)
        return False


def bulk_set_rest_seconds(seconds: int) -> bool:
    """Set rest_seconds = seconds for every exercise in the inventory."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        db_core._client.table("exercises").update({"rest_seconds": seconds}).neq("name", "").is_("deleted_at", "null").execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("bulk_set_rest_seconds retry error: %s", e2)
                return False
        db_core.logger.error("bulk_set_rest_seconds error: %s", e)
        return False


def upsert_exercise_log(
    session_date: str, exercise_name: str, weight: float, reps: str, sets_json: list | None = None
) -> bool:
    """Insert or update an exercise log entry. Resolves IDs internally. Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        exercise_id = get_or_create_exercise_id(exercise_name)
        if not exercise_id:
            db_core.logger.warning("upsert_exercise_log: exercise '%s' unavailable", exercise_name)
            return False
        session = get_workout_session(session_date)
        if not session:
            db_core.logger.warning("upsert_exercise_log: no session for date %s", session_date)
            return False
        fields = {"weight": weight, "reps": reps}
        if sets_json is not None:
            fields["sets_json"] = sets_json
        return _write_keeping_variant(session["id"], exercise_id, fields)

    try:
        return _do()
    except AmbiguousVariant:
        raise
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("upsert_exercise_log retry error: %s", e2)
                return False
        db_core.logger.error("upsert_exercise_log error: %s", e)
        return False


def get_exercise_log_sets_json(session_date: str, session_type: str, exercise_name: str,
                               weight_type=_KEEP) -> Optional[list]:
    """sets_json du log (date, séance, exercice), None si aucun.

    Plusieurs variantes (migration 129) : `weight_type` choisit la ligne ; sans choix, ou si le
    choix ne correspond à aucune, les séries de toutes les variantes sont renvoyées à la suite
    (usage « existe-t-il des séries ? »)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return None

    def _do() -> Optional[list]:
        session = get_workout_session_by_type(session_date, session_type)
        if not session:
            return None
        exercise_id = get_exercise_id(exercise_name)
        if not exercise_id:
            return None
        resp = (
            db_core._client.table("exercise_logs")
            .select("sets_json, weight_type")
            .eq("session_id", session["id"])
            .eq("exercise_id", exercise_id)
            .execute()
        )
        rows = resp.data or []
        if not rows:
            return None
        chosen = [r for r in rows if weight_type is not _KEEP and r.get("weight_type") == weight_type]
        return [st for r in (chosen if len(chosen) == 1 else rows) for st in (r.get("sets_json") or [])]

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_log_sets_json retry error: %s", e2)
                return None
        db_core.logger.error("get_exercise_log_sets_json(%s,%s,%s) error: %s", session_date, session_type, exercise_name, e)
        return None


def upsert_exercise_log_by_type(
    session_date: str,
    session_type: str,
    exercise_name: str,
    weight: float,
    reps: str,
    sets_json: list | None = None,
    distance_m: float | None = None,
    protocol_completed: bool | None = None,
    weight_type=_KEEP,
) -> bool:
    """Édition d'un log par date + type de séance (/api/session/edit). La ligne existante est
    mise à jour par id et garde son équipement ; `weight_type` choisit parmi plusieurs variantes
    ou équipe la ligne créée. Ambiguïté → AmbiguousVariant (rien d'écrit)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        exercise_id = get_or_create_exercise_id(exercise_name)
        if not exercise_id:
            db_core.logger.warning("upsert_exercise_log_by_type: exercise '%s' unavailable", exercise_name)
            return False
        session = get_workout_session_by_type(session_date, session_type)
        if not session:
            db_core.logger.warning("upsert_exercise_log_by_type: no session for date=%s type=%s", session_date, session_type)
            return False
        fields = {"weight": weight, "reps": reps}
        if sets_json is not None:
            fields["sets_json"] = sets_json
        if distance_m is not None:
            fields["distance_m"] = distance_m
        if protocol_completed is not None:
            fields["protocol_completed"] = protocol_completed
        return _write_keeping_variant(session["id"], exercise_id, fields, weight_type)

    try:
        return _do()
    except AmbiguousVariant:
        raise
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("upsert_exercise_log_by_type retry error: %s", e2)
                return False
        db_core.logger.error("upsert_exercise_log_by_type error: %s", e)
        return False


def delete_exercise_log_entry(session_date: str, exercise_name: str) -> bool:
    """Delete a single exercise_log entry by date + exercise name."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        session = get_workout_session(session_date)
        if not session:
            return False
        exercise_id = get_exercise_id(exercise_name)
        if not exercise_id:
            return False
        db_core._client.table("exercise_logs") \
            .delete() \
            .eq("session_id", session["id"]) \
            .eq("exercise_id", exercise_id) \
            .execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_exercise_log_entry retry error: %s", e2)
                return False
        db_core.logger.error("delete_exercise_log_entry error: %s", e)
        return False


def delete_exercise_log_entry_by_type(session_date: str, session_type: str, exercise_name: str) -> bool:
    """Delete one exercise_log entry by date + session_type + exercise name."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        session = get_workout_session_by_type(session_date, session_type)
        if not session:
            return False
        exercise_id = get_exercise_id(exercise_name)
        if not exercise_id:
            return False
        db_core._client.table("exercise_logs") \
            .delete() \
            .eq("session_id", session["id"]) \
            .eq("exercise_id", exercise_id) \
            .execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_exercise_log_entry_by_type retry error: %s", e2)
                return False
        db_core.logger.error("delete_exercise_log_entry_by_type error: %s", e)
        return False


def bulk_upsert_exercise_logs(entries: list[dict]) -> bool:
    """Batch upsert exercise_logs. Each entry: {date, exercise_name, weight, reps, sets_json?}.

    Aucun appelant en production (2026-12-17). Depuis la migration 129, chaque entrée passe par
    _write_keeping_variant (mise à jour par id, équipement conservé) : plus atomique sur le lot.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False
    if not entries:
        return True

    def _do() -> bool:
        dates = list({e["date"] for e in entries})
        names = list({e["exercise_name"] for e in entries})

        sessions_resp = (
            db_core._client.table("workout_sessions")
            .select("id, date")
            .in_("date", dates)
            .execute()
        )
        session_by_date = {s["date"]: s["id"] for s in (sessions_resp.data or [])}

        ex_resp = (
            db_core._client.table("exercises")
            .select("id, name")
            .in_("name", names)
            .is_("deleted_at", "null")
            .execute()
        )
        id_by_name = {e["name"]: e["id"] for e in (ex_resp.data or [])}

        ok = True
        for entry in entries:
            session_id = session_by_date.get(entry["date"])
            exercise_id = id_by_name.get(entry["exercise_name"])
            if not session_id or not exercise_id:
                db_core.logger.warning(
                    "bulk_upsert_exercise_logs: skipping %s on %s — session_id=%s exercise_id=%s",
                    entry["exercise_name"], entry["date"], session_id, exercise_id,
                )
                continue
            fields = {"weight": entry.get("weight"), "reps": entry.get("reps")}
            if entry.get("sets_json") is not None:
                fields["sets_json"] = entry["sets_json"]
            # Ligne existante mise à jour par id, équipement conservé (migration 129).
            ok = _write_keeping_variant(session_id, exercise_id, fields) and ok
        return ok

    try:
        return _do()
    except AmbiguousVariant:
        raise
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("bulk_upsert_exercise_logs retry error: %s", e2)
                return False
        db_core.logger.error("bulk_upsert_exercise_logs error: %s", e)
        return False


def bulk_apply_session_exercise_patches(
    session_date: str,
    session_type: str,
    patches: list[dict],
) -> tuple[bool, list[str]]:
    """Apply a list of exercise patches (upsert/delete) to a session in batch.

    Each patch: {exercise_name, action ('update'|'add'|'delete'), weight?, reps?, sets_json?}
    Returns (overall_ok, list_of_error_strings).

    Reduces the per-patch N+1 to 4 queries total:
      1 session lookup, 1 exercise batch lookup, 1 batch delete, 1 batch upsert.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False, ["offline"]
    if not patches:
        return True, []

    def _do() -> tuple[bool, list[str]]:
        session = get_workout_session_by_type(session_date, session_type)
        if not session:
            return False, [f"no session for date={session_date} type={session_type}"]
        session_id = session["id"]

        names = list({p["exercise_name"] for p in patches})
        ex_resp = (
            db_core._client.table("exercises")
            .select("id, name, tracking_type")
            .in_("name", names)
            .is_("deleted_at", "null")
            .execute()
        )
        id_by_name = {e["name"]: e["id"] for e in (ex_resp.data or [])}
        tt_by_name = {e["name"]: (e.get("tracking_type") or "reps") for e in (ex_resp.data or [])}

        errors: list[str] = []
        delete_ids: list[str] = []
        upsert_rows: list[tuple[dict, dict]] = []

        for patch in patches:
            ex_name = patch["exercise_name"]
            exercise_id = id_by_name.get(ex_name)
            if not exercise_id:
                errors.append(f"{ex_name}: exercise not found")
                continue
            action = (patch.get("action") or "update").lower()
            if action == "delete":
                delete_ids.append(exercise_id)
            else:
                row = {
                    "exercise_id": exercise_id,
                    "weight": float(patch.get("weight") or 0),
                    "reps": str(patch.get("reps") or ""),
                }
                if patch.get("sets_json") is not None:
                    row["sets_json"] = patch["sets_json"]
                # Distance : gate explicite sur tracking_type (aligné E9/E11).
                # Sans ce gate, un sets_json non-carry avec distance_m résiduel polluerait.
                if tt_by_name.get(ex_name) == "carry":
                    _dm = patch.get("distance_m")
                    if _dm is None and patch.get("sets_json"):
                        _dm = sum(int(s.get("distance_m") or 0) for s in patch["sets_json"])
                    if _dm is not None:
                        row["distance_m"] = _dm
                # Protocol : log = fait par définition → True constant. Gate action="delete"
                # fourni par la structure if/else L1808-1810 (exclusive). Annuler = action="delete".
                if tt_by_name.get(ex_name) == "protocol":
                    row["protocol_completed"] = True
                upsert_rows.append((row, patch))

        if delete_ids:
            db_core._client.table("exercise_logs") \
                .delete() \
                .eq("session_id", session_id) \
                .in_("exercise_id", delete_ids) \
                .execute()

        # Migration 129 : ligne existante mise à jour par id (équipement conservé, même NULL) ;
        # `weight_type` du patch choisit parmi plusieurs variantes ou équipe une ligne créée.
        from progression import canonical_load_type
        for row, patch in upsert_rows:
            ex_id = row.pop("exercise_id")
            selector = canonical_load_type(patch["weight_type"]) if "weight_type" in patch else _KEEP
            try:
                if not _write_keeping_variant(session_id, ex_id, row, selector):
                    errors.append(f"{patch['exercise_name']}: upsert returned no data")
            except AmbiguousVariant as e:
                errors.append(f"{patch['exercise_name']}: {e}")

        return len(errors) == 0, errors

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("bulk_apply_session_exercise_patches retry error: %s", e2)
                return False, [str(e2)]
        db_core.logger.error("bulk_apply_session_exercise_patches error: %s", e)
        return False, [str(e)]


def delete_session_exercise_logs(session_date: str) -> bool:
    """Delete all exercise_logs for a given session date. Returns True on success."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        session = get_workout_session(session_date)
        if not session:
            return False
        session_id = session["id"]
        db_core._client.table("exercise_logs").delete().eq("session_id", session_id).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("delete_session_exercise_logs retry error: %s", e2)
                return False
        db_core.logger.error("delete_session_exercise_logs error: %s", e)
        return False


# ── PR maintenu au write ───────────────────────────────────────────────────────

def get_exercise_prs() -> list[dict]:
    """Retourne toutes les lignes exercise_prs jointes avec exercises(name, current_weight).

    [{exercise_name, pr_weight_lbs, pr_e1rm_lbs, pr_date, pr_reps,
      baseline_count, current_weight}]

    Remplace les full-scans all-time dans les lecteurs (coach insights, season,
    M-09 goal progress). Toujours O(1) par exercice — jamais un scan exercise_logs.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> list[dict]:
        rows = (
            db_core._client.table("exercise_prs")
            .select("pr_weight_lbs, pr_e1rm_lbs, pr_date, pr_reps, baseline_count,"
                    " exercises(name, current_weight)")
            .execute()
        ).data or []
        result = []
        for r in rows:
            ex   = r.get("exercises") or {}
            name = ex.get("name")
            if not name:
                continue
            result.append({
                "exercise_name":  name,
                "pr_weight_lbs":  float(r.get("pr_weight_lbs") or 0),
                "pr_e1rm_lbs":    float(r.get("pr_e1rm_lbs")   or 0),
                "pr_date":        r.get("pr_date"),
                "pr_reps":        r.get("pr_reps"),
                "baseline_count": int(r.get("baseline_count") or 0),
                "current_weight": float(ex.get("current_weight") or 0),
            })
        return result

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("get_exercise_prs retry error: %s", e2)
                return []
        db_core.logger.error("get_exercise_prs error: %s", e)
        return []

def _baseline_count_for(exercise_id: str) -> int:
    """COUNT(DISTINCT session_id) pour cet exercice — jamais d'incrément aveugle."""
    rows = (
        db_core._client.table("exercise_logs")
        .select("session_id")
        .eq("exercise_id", exercise_id)
        .execute()
    ).data or []
    return len(set(r["session_id"] for r in rows if r.get("session_id")))


def _avg_reps_int(reps_str: str) -> int:
    """Représentant entier du nombre de reps pour pr_reps (INTEGER)."""
    try:
        parts = [int(x) for x in str(reps_str).replace(";", ",").split(",") if x.strip().isdigit()]
        return round(sum(parts) / len(parts)) if parts else 1
    except Exception:
        return 1


def upsert_exercise_pr(
    exercise_name: str,
    e1rm_lbs: float,
    weight_lbs: float,
    reps_str: str,
    date: str,
) -> bool:
    """Fast-path PR update appelé après chaque log réussi.

    - Si e1rm_lbs bat le PR stocké : upsert complet (nouveau PR).
    - Sinon : met à jour uniquement baseline_count (confidence mi-04).
    - baseline_count = COUNT(DISTINCT session_id) — jamais incrémenté aveuglément.
    - Non-bloquant : les exceptions sont loguées, jamais propagées.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        exercise_id = get_exercise_id(exercise_name)
        if not exercise_id:
            return False

        baseline = _baseline_count_for(exercise_id)

        current_resp = (
            db_core._client.table("exercise_prs")
            .select("pr_e1rm_lbs")
            .eq("exercise_id", exercise_id)
            .limit(1)
            .execute()
        )
        current_e1rm = float((current_resp.data[0].get("pr_e1rm_lbs") or 0) if current_resp.data else 0)

        if e1rm_lbs > current_e1rm:
            db_core._client.table("exercise_prs").upsert(
                {
                    "exercise_id":   exercise_id,
                    "pr_weight_lbs": round(weight_lbs, 2),
                    "pr_e1rm_lbs":   round(e1rm_lbs, 2),
                    "pr_date":       date,
                    "pr_reps":       _avg_reps_int(reps_str),
                    "baseline_count": baseline,
                    "updated_at":    "now()",
                },
                on_conflict="exercise_id",
            ).execute()
        elif current_resp.data:
            db_core._client.table("exercise_prs").update(
                {"baseline_count": baseline, "updated_at": "now()"}
            ).eq("exercise_id", exercise_id).execute()

        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("upsert_exercise_pr retry error: %s", e2)
                return False
        db_core.logger.error("upsert_exercise_pr error: %s", e)
        return False


def recompute_exercise_pr(exercise_name: str) -> bool:
    """Recalcule le PR all-time depuis zéro pour UN exercice.

    Appelé après edit/delete d'un log (le PR stocké peut être devenu fantôme).
    Scan ciblé sur un seul exercice — pas de full scan global.
    Non-bloquant : les exceptions sont loguées, jamais propagées.
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        from progression import estimate_1rm as _estimate_1rm

        exercise_id = get_exercise_id(exercise_name)
        if not exercise_id:
            return False

        rows = (
            db_core._client.table("exercise_logs")
            .select("weight, reps, session_id, workout_sessions(date)")
            .eq("exercise_id", exercise_id)
            .execute()
        ).data or []

        if not rows:
            db_core._client.table("exercise_prs").delete().eq("exercise_id", exercise_id).execute()
            return True

        baseline = len(set(r["session_id"] for r in rows if r.get("session_id")))
        best_e1rm = 0.0
        best_weight = 0.0
        best_reps_str = "1"
        best_date = ""

        for row in rows:
            w = float(row.get("weight") or 0)
            r_str = str(row.get("reps") or "0")
            d = (row.get("workout_sessions") or {}).get("date", "")
            if not w or not d:
                continue
            e1rm = _estimate_1rm(w, r_str) or 0.0
            if e1rm > best_e1rm:
                best_e1rm = e1rm
                best_weight = w
                best_reps_str = r_str
                best_date = d

        if best_e1rm <= 0:
            return True

        db_core._client.table("exercise_prs").upsert(
            {
                "exercise_id":    exercise_id,
                "pr_weight_lbs":  round(best_weight, 2),
                "pr_e1rm_lbs":    round(best_e1rm, 2),
                "pr_date":        best_date,
                "pr_reps":        _avg_reps_int(best_reps_str),
                "baseline_count": baseline,
                "updated_at":     "now()",
            },
            on_conflict="exercise_id",
        ).execute()
        return True

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("recompute_exercise_pr retry error: %s", e2)
                return False
        db_core.logger.error("recompute_exercise_pr error: %s", e)
        return False


# ---------------------------------------------------------------------------
# Session plan overrides — étape 3 flow bonus (2026-07-26)
# ---------------------------------------------------------------------------

def get_session_plan_overrides(date: str) -> List[dict]:
    """Return les overrides {exercise_id, from_session_type, to_session_type}
    pour une date donnée. Consommée par planner.get_day_plan (SOURCE UNIQUE)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return []

    def _do() -> List[dict]:
        resp = (
            db_core._client.table("session_plan_overrides")
            .select("exercise_id,from_session_type,to_session_type")
            .eq("date", date)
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
                db_core.logger.error("get_session_plan_overrides retry error: %s", e2)
                return []
        db_core.logger.error("get_session_plan_overrides error: %s", e)
        return []


def upsert_session_plan_override(
    date: str, exercise_id: str, from_session_type: str, to_session_type: str
) -> dict:
    """UPSERT sur (date, exercise_id) — un exo n'a qu'un seul override actif
    par jour. Re-déplacement = update in place. Retourne la row.
    Le garde-fou (exercise_has_log_on) est côté endpoint appelant."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return {}
    payload = {
        "date": date,
        "exercise_id": exercise_id,
        "from_session_type": from_session_type,
        "to_session_type": to_session_type,
    }

    def _do() -> dict:
        resp = (
            db_core._client.table("session_plan_overrides")
            .upsert(payload, on_conflict="date,exercise_id")
            .execute()
        )
        return resp.data[0] if resp.data else {}

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("upsert_session_plan_override retry error: %s", e2)
                return {}
        db_core.logger.error("upsert_session_plan_override error: %s", e)
        return {}


def clear_session_plan_overrides(date: str) -> int:
    """Bulk DELETE tous les overrides pour une date. Retourne le nombre supprimé.
    Endpoint /api/clear_plan_overrides (bouton « Tout ramener » iOS)."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return 0

    def _do() -> int:
        resp = (
            db_core._client.table("session_plan_overrides")
            .delete()
            .eq("date", date)
            .execute()
        )
        return len(resp.data or [])

    try:
        return _do()
    except Exception as e:
        if db_core._is_disconnect(e) and db_core._reconnect():
            try:
                return _do()
            except Exception as e2:
                db_core.logger.error("clear_session_plan_overrides retry error: %s", e2)
                return 0
        db_core.logger.error("clear_session_plan_overrides error: %s", e)
        return 0


def slot_has_logged_sets(date: str, session_type: str) -> bool:
    """True si au moins une série (exercise_log) existe pour la séance (date, session_type).

    Garde du planning : la séance d'un créneau déjà entamé ne change plus.
    Stricte : une erreur de lecture remonte (jamais « aucune série » supposé).
    """
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Exercise logs unavailable")
    resp = (
        db_core._client.table("exercise_logs")
        .select("id,workout_sessions!inner(date,session_type)")
        .eq("workout_sessions.date", date)
        .eq("workout_sessions.session_type", session_type)
        .limit(1)
        .execute()
    )
    if resp.data is None:
        raise RuntimeError("Exercise logs unavailable")
    return bool(resp.data)


def exercise_has_log_on(date: str, exercise_id: str) -> bool:
    """Garde-fou zéro-modif-historique : True si un exercise_log existe pour
    (date, exercise_id) sur n'importe quelle session_type du jour. Empêche
    de déplacer un exo déjà loggé — la ligne log garde son session_id."""
    if db_core._client is None or db_core.MODE == "OFFLINE":
        return False

    def _do() -> bool:
        resp = (
            db_core._client.table("exercise_logs")
            .select("id,workout_sessions!inner(date)")
            .eq("exercise_id", exercise_id)
            .eq("workout_sessions.date", date)
            .limit(1)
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
                db_core.logger.error("exercise_has_log_on retry error: %s", e2)
                return False
        db_core.logger.error("exercise_has_log_on error: %s", e)
        return False


def get_progression_session(day, session_type, session_name, exercises, *, previous=False, program_id=None):
    """Strict coaching lookup. Prefer same slot, retain legacy/moved-session fallback.

    Older workout rows have no program identity. Never claim those are isolated
    by program; known identities are checked if supplied by the schema.
    """
    if db_core._client is None or db_core.MODE == 'OFFLINE':
        raise RuntimeError('Progression sessions unavailable')
    query = db_core._client.table('workout_sessions').select('*')
    query = query.lt('date', day) if previous else query.eq('date', day)
    rows=[]
    offset = 0
    while True:
        batch=query.order('date', desc=True).order('id').range(offset,offset+999).execute().data
        if batch is None: raise RuntimeError('Invalid session response')
        rows.extend(batch)
        if len(batch)<1000: break
        offset += 1000
    candidates=[r for r in rows if not r.get('program_id') or not program_id or str(r['program_id'])==str(program_id)]
    # Nom comparé au sens canonique des deux côtés (« Lundi Push A » ≡ « Push A »).
    wanted_name=canonical_session_name(session_name)
    def same_name(r): return canonical_session_name(r.get('session_name'))==wanted_name
    exact=[r for r in candidates if r.get('session_type')==session_type and same_name(r)]
    if exact: return exact[0]
    if not previous:
        return next((r for r in candidates if r.get('session_type')==session_type and not r.get('session_name')),None)
    wanted=set(exercises)
    for r in candidates:
        # Overlap is required for a named session moved AM→PM or a legacy name.
        if r.get('session_type')!=session_type and not same_name(r): continue
        if wanted:
            names={v['exercise_name'] for v in get_exercise_logs_for_session_with_names(r['id'],strict=True)}
            if len(wanted & names)>=max(1,len(wanted)*0.4): return r
    return next((r for r in candidates if r.get('session_type')==session_type and not r.get('session_name')),None)
