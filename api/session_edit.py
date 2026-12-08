"""Lot 6 Programme : édition d'une séance PAR IDENTIFIANT (jamais par nom).

Séance = program_sessions.id (`session_id`) ; exercice de séance = program_block_exercises.id
(`row_id`). Un id absent ⇒ 404 explicite. Écriture d'une ligne = une requête ; écritures
multi-lignes = fonctions SQL atomiques (migration 116). L'app relit le programme après
chaque écriture.

Actions (POST /api/programme) :
  session_row_update   {session_id, row_id, sets?, rep_min?, rep_max?, rest_seconds?,
                        target_rir_min?, target_rir_max?, is_optional?}
                        schéma canonique construit ICI (« 3x8-12 », « 3x10 »)
  session_row_remove   {session_id, row_id}
  session_row_replace  {session_id, row_id, exercise}  (cette séance seulement ; garde
                        schéma, repos, RIR, bonus, superset)
  session_rows_reorder {session_id, row_ids}  (exactement les lignes de la séance)
  session_superset_link   {session_id, row_id}  (paire avec la ligne suivante, même bloc)
  session_superset_unlink {session_id, row_id}
  session_superset_rest   {session_id, row_id, rest_seconds}  (repos après le tour, sur tout le
                        superset ; null = défaut de l'app ; 1 à MAX_SUPERSET_REST s)
  session_duplicate    {session_id, name?}
  session_set_type     {session_id, session_type}  (heavy | moderate | light | recovery, migration 120)
Délégués aux chemins existants (séance résolue par id) : session_row_add → add,
session_rename → rename_seance, session_delete → delete_seance.
"""
from __future__ import annotations

from flask import jsonify

ID_ACTIONS = frozenset({
    "session_row_update", "session_row_remove", "session_row_replace", "session_rows_reorder",
    "session_superset_link", "session_superset_unlink", "session_superset_rest", "session_duplicate",
    "session_set_type",
})
# Type de séance (program_sessions.session_type, CHECK de la migration 120) : choisi par Vince,
# jamais deviné par le nom. recovery = jour de repos (planner.day_kind).
SESSION_TYPES = ("heavy", "moderate", "light", "recovery")
LEGACY_BY_ID = {"session_row_add": "add", "session_rename": "rename_seance", "session_delete": "delete_seance"}

MAX_SETS, MAX_REPS = 12, 50
MAX_SUPERSET_REST = 600


def session_or_error(session_id):
    import db as _db
    if not isinstance(session_id, str) or not session_id:
        return None, (jsonify({"error": "session_id requis"}), 400)
    try:
        session = _db.get_program_session(session_id)
    except Exception:
        return None, (jsonify({"error": "Séance illisible — rien n'a été modifié"}), 503)
    if session is None:
        return None, (jsonify({"error": "Séance introuvable"}), 404)
    return session, None


def canonical_scheme(sets, rep_min, rep_max) -> str | None:
    """Schéma canonique depuis les steppers : « 3x8-12 » ou « 3x10 ». None si invalide."""
    def ok(v, hi):
        return isinstance(v, int) and not isinstance(v, bool) and 1 <= v <= hi
    if not (ok(sets, MAX_SETS) and ok(rep_min, MAX_REPS) and ok(rep_max, MAX_REPS) and rep_min <= rep_max):
        return None
    return f"{sets}x{rep_min}" if rep_min == rep_max else f"{sets}x{rep_min}-{rep_max}"


def _not_found():
    return jsonify({"error": "Exercice introuvable dans la séance"}), 404


def handle_by_id(action: str, data: dict):
    import db as _db
    session, err = session_or_error(data.get("session_id"))
    if err:
        return err
    try:
        rows = _db.get_session_rows(session["id"])
    except Exception:
        return jsonify({"error": "Séance illisible — rien n'a été modifié"}), 503
    by_id = {r["id"]: r for r in rows}
    row = by_id.get(data.get("row_id"))
    if action not in ("session_rows_reorder", "session_duplicate", "session_set_type") and row is None:
        return _not_found()
    try:
        return _apply(action, data, session, rows, row)
    except Exception as e:
        import logging
        logging.getLogger("trainingos").warning("session_edit %s: %s", action, e)
        return jsonify({"error": "Modification non enregistrée"}), 500


def _apply(action, data, session, rows, row):
    import db as _db
    if action == "session_row_update":
        fields = {}
        if any(k in data for k in ("sets", "rep_min", "rep_max")):
            scheme = canonical_scheme(data.get("sets"), data.get("rep_min"), data.get("rep_max"))
            if scheme is None:
                return jsonify({"error": f"Schéma invalide : séries 1 à {MAX_SETS}, reps 1 à {MAX_REPS}, "
                                         "min ≤ max"}), 400
            fields["scheme"] = scheme
        if any(k in data for k in ("rest_seconds", "target_rir_min", "target_rir_max", "is_optional")):
            from routes.workout_programs import _meta_fields_or_error
            meta, error = _meta_fields_or_error(data)
            if error:
                return error
            fields.update(meta)
        if not fields:
            return jsonify({"error": "aucune valeur à écrire"}), 400
        if not _db.update_program_row(row["id"], fields):
            return _not_found()
        return jsonify({"success": True, "scheme": fields.get("scheme", row.get("scheme"))})

    if action == "session_row_remove":
        if not _db.delete_program_row(row["id"]):
            return _not_found()
        return jsonify({"success": True})

    if action == "session_row_replace":
        name = (data.get("exercise") or "").strip()
        if not name:
            return jsonify({"error": "exercice requis"}), 400
        if name == row.get("exercise"):
            return jsonify({"error": "C'est déjà cet exercice"}), 400
        new_id = _db.get_exercise_id(name)
        if new_id is None:
            # Création à la volée (comme le remplacement existant) : fiche de l'ancien exercice.
            from inventory import load_inventory, add_exercise
            inv = load_inventory()
            if inv is None:
                return jsonify({"error": "Catalogue illisible — rien n'a été modifié"}), 503
            entry = {**inv.get(row.get("exercise"), {}), "default_scheme": row.get("scheme")}
            entry.setdefault("type", "machine")
            entry.setdefault("increment", 5)
            if not isinstance(entry.get("rest_seconds"), int):
                return jsonify({"error": "Nouvel exercice : repos de bibliothèque requis"}), 400
            add_exercise(name, entry)
            new_id = _db.get_exercise_id(name)
            if new_id is None:
                return jsonify({"error": "Exercice non créé"}), 500
        if any(r["block_id"] == row["block_id"] and r.get("exercise_id") == new_id for r in rows):
            return jsonify({"error": f"« {name} » est déjà dans cette séance"}), 409
        if not _db.update_program_row(row["id"], {"exercise_id": new_id}):
            return _not_found()
        return jsonify({"success": True})

    if action == "session_rows_reorder":
        ids = data.get("row_ids")
        if not isinstance(ids, list) or not all(isinstance(i, str) for i in ids) or len(set(ids)) != len(ids):
            return jsonify({"error": "Ordre invalide : liste d'identifiants sans doublon attendue"}), 400
        if set(ids) != {r["id"] for r in rows}:
            return jsonify({"error": "Ordre périmé : la séance a changé — recharge."}), 409
        _db.reorder_program_rows(ids)
        return jsonify({"success": True})

    if action == "session_superset_link":
        index = rows.index(row)
        nxt = rows[index + 1] if index + 1 < len(rows) else None
        if nxt is None or nxt["block_id"] != row["block_id"]:
            return jsonify({"error": "Aucun exercice suivant à lier"}), 409
        if row.get("superset_group") or nxt.get("superset_group"):
            return jsonify({"error": "Un des deux exercices est déjà en superset"}), 409
        used = {r.get("superset_group") for r in rows if r["block_id"] == row["block_id"]}
        group = next(f"SS{n}" for n in range(1, len(rows) + 2) if f"SS{n}" not in used)
        _db.set_superset_pair(row["id"], nxt["id"], group)
        return jsonify({"success": True, "group": group})

    if action == "session_superset_unlink":
        if not row.get("superset_group"):
            return jsonify({"error": "Cet exercice n'est pas en superset"}), 409
        if not _db.clear_superset(row["block_id"], row["superset_group"]):
            return _not_found()
        return jsonify({"success": True})

    if action == "session_superset_rest":
        if not row.get("superset_group"):
            return jsonify({"error": "Cet exercice n'est pas en superset"}), 409
        seconds = data.get("rest_seconds")
        if seconds is not None and (isinstance(seconds, bool) or not isinstance(seconds, int)
                                    or not 1 <= seconds <= MAX_SUPERSET_REST):
            return jsonify({"error": f"Repos après le tour invalide (1 à {MAX_SUPERSET_REST} s, ou null)"}), 400
        if not _db.set_superset_rest(row["block_id"], row["superset_group"], seconds):
            return _not_found()
        return jsonify({"success": True})

    if action == "session_set_type":
        session_type = data.get("session_type")
        if session_type not in SESSION_TYPES:
            return jsonify({"error": f"Type invalide : {', '.join(SESSION_TYPES)}"}), 400
        _db.set_program_session_type(session["id"], session_type)
        return jsonify({"success": True, "session_type": session_type})

    if action == "session_duplicate":
        from session_names import canonical_session_name
        name = (data.get("name") or f"{session['name']} (copie)").strip()
        program = _db.get_full_program(session["program_id"])
        if program is None:
            return jsonify({"error": "Programme illisible — rien n'a été dupliqué"}), 503
        wanted = canonical_session_name(name)
        clash = next((n for n in program if n == name or canonical_session_name(n) == wanted), None)
        if clash:
            return jsonify({"error": f"« {clash} » existe déjà dans ce programme : choisis un autre nom."}), 409
        new_id = _db.duplicate_program_session(session["id"], name)
        return jsonify({"success": True, "session_id": new_id, "name": name})

    return jsonify({"error": "action inconnue"}), 400
