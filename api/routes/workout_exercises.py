from flask import Blueprint, jsonify, request
import logging

logger = logging.getLogger("trainingos")
workout_exercises_bp = Blueprint("workout_exercises", __name__)


@workout_exercises_bp.route("/api/save_exercise", methods=["POST"])
def api_save_exercise():
    from inventory import load_inventory, add_exercise, rename_inventory_exercise
    from planner import load_program, save_program
    from blocks import get_strength_exercises, find_blocks_containing
    data          = (request.get_json(silent=True) or {})
    original_name = data.get("original_name", "").strip()
    name          = data.get("name", "").strip()

    if not name:
        return jsonify({"error": "Nom manquant"}), 400

    inv = load_inventory() or {}

    # Règle build 3 : aucun exercice de la bibliothèque sans repos (création comme édition ;
    # un null effacerait le repos existant). 0 = « pas de repos » explicite (protocole, cardio).
    rest = data.get("rest_seconds")
    if isinstance(rest, bool) or not isinstance(rest, int) or rest < 0:
        return jsonify({"error": "rest_seconds requis (entier ≥ 0)"}), 400

    raw_load_profile = data.get("load_profile")
    entry = {
        "type":              data.get("type", "machine"),
        "increment":         float(data.get("increment", 5)),
        "bar_weight":        float(data.get("bar_weight", 0)),
        "default_scheme":    data.get("default_scheme", "3x8-12"),
        "muscles":           data.get("muscles", []),
        "category":          data.get("category", ""),
        "level":             data.get("level", ""),
        "pattern":           data.get("pattern", ""),
        "tracking_type":     "time" if data.get("weight_type") == "endurance" and data.get("tracking_type", "reps") in ("reps", "time") else data.get("tracking_type", "reps"),
        "rest_seconds":      data.get("rest_seconds"),
        "load_profile":      raw_load_profile if raw_load_profile else None,
        "tips":              data.get("tips") or None,
        # classification anatomique + fonctionnelle (migration 063)
        "muscle_group":      data.get("muscle_group") or None,
        "muscle_specific":   data.get("muscle_specific") or None,
        "secondary_muscles": data.get("secondary_muscles") or [],
        "movement_pattern":  data.get("movement_pattern") or None,
        "weight_type":       data.get("weight_type") or None,
        "equipment":         data.get("equipment") or [],
        "alternate_name":    data.get("alternate_name") or None,
    }

    exercise_id = data.get("id")
    if exercise_id:
        # Modification par id (C0a) : jamais par le nom. `type` legacy déduit de weight_type,
        # jamais lu dans la requête. Les lignes de programme suivent (jointure par id).
        from exercise_taxonomy import legacy_type
        try:
            entry["type"] = legacy_type(data.get("weight_type"))
        except ValueError:
            return jsonify({"error": "Équipement inconnu"}), 422
        import db as _db
        current = _db.get_exercise_row(exercise_id) if _is_uuid(exercise_id) else None
        if not current or current.get("deleted_at"):
            return jsonify({"error": "Exercice introuvable"}), 404
        conflict = _db.find_exercise_name_conflict(name)
        if conflict and conflict["id"] != exercise_id:
            return _name_taken(conflict)
        if _db.update_exercise_by_id(exercise_id, {**entry, "name": name}) is None:
            return jsonify({"error": "Exercice introuvable"}), 404
        return jsonify({"success": True})

    if original_name and original_name != name:
        rename_inventory_exercise(original_name, name, entry)
        import db as _db
        program = _db.get_full_program()
        if program is not None:
            # Dossier PERSISTANCE v3 : renomme dans TOUS les REPS_BLOCKS où
            # l'exo apparaît, pas seulement "strength" (bug v4).
            modified = {}
            for sname, sdef in program.items():
                matched = find_blocks_containing(sdef.get("blocks", []), original_name)
                if not matched:
                    continue
                for block in matched:
                    exos = block.get("exercises") or {}
                    block["exercises"] = {
                        (name if n == original_name else n): s for n, s in exos.items()
                    }
                modified[sname] = sdef
            if modified:
                save_program(modified)
    else:
        # La bibliothèque fournit des valeurs PAR DÉFAUT : modifier un exercice ne réécrit
        # jamais un programme existant (chaque exercice de séance garde son scheme).
        add_exercise(name, entry)

    return jsonify({"success": True})


def _is_uuid(value) -> bool:
    import uuid
    try:
        uuid.UUID(str(value))
        return True
    except ValueError:
        return False


def _name_taken(conflict: dict):
    if conflict.get("deleted_at"):
        return jsonify({"error": f"Un exercice archivé porte déjà ce nom ({conflict['name']})"}), 409
    return jsonify({"error": "Un exercice porte déjà ce nom"}), 409


# Classification copiée de la source. load_profile exclu (déduit en C2) ; `type` déduit
# de l'équipement choisi ; category / pattern / muscles legacy copiés tant que leurs
# lecteurs ne sont pas migrés (C2), sinon la variante disparaîtrait des filtres.
_VARIANT_COPIED = ("muscle_group", "muscle_specific", "secondary_muscles", "movement_pattern",
                   "tracking_type", "rest_seconds", "default_scheme",
                   "category", "pattern", "muscles")


@workout_exercises_bp.route("/api/exercises/<exercise_id>/variant", methods=["POST"])
def api_create_variant(exercise_id):
    """Crée une variante d'un exercice actif : { name, equipment } (equipment = weight_type).

    Insertion stricte : 404 source absente ou archivée, 409 nom pris, 422 équipement inconnu.
    """
    import db as _db
    from exercise_taxonomy import legacy_type
    data = request.get_json(silent=True) or {}
    name = (data.get("name") or "").strip()
    if not name:
        return jsonify({"error": "Nom manquant"}), 400
    weight_type = data.get("equipment")
    try:
        type_ = legacy_type(weight_type)
    except ValueError:
        return jsonify({"error": "Équipement inconnu"}), 422
    source = _db.get_exercise_row(exercise_id) if _is_uuid(exercise_id) else None
    if not source or source.get("deleted_at"):
        return jsonify({"error": "Exercice source introuvable"}), 404
    conflict = _db.find_exercise_name_conflict(name)
    if conflict:
        return _name_taken(conflict)
    row = {k: source.get(k) for k in _VARIANT_COPIED if source.get(k) is not None}
    row.update(name=name, weight_type=weight_type, type=type_)
    created = _db.insert_exercise(row)
    return jsonify({"success": True, "id": created.get("id"), "name": created.get("name")}), 201


@workout_exercises_bp.route("/api/exercises/normalize_schemes", methods=["POST"])
def api_normalize_schemes():
    import db as _db
    max_sets = (request.get_json(silent=True) or {}).get("max_sets", 3)
    n = _db.normalize_schemes_max_sets(int(max_sets))
    return jsonify({"ok": True, "updated": n})


@workout_exercises_bp.route("/api/exercises/set_all_rest", methods=["POST"])
def api_set_all_rest():
    import db as _db
    seconds = (request.get_json(silent=True) or {}).get("seconds", 120)
    if not isinstance(seconds, int) or seconds < 10:
        return jsonify({"error": "seconds doit être un entier ≥ 10"}), 400
    ok = _db.bulk_set_rest_seconds(seconds)
    if not ok:
        return jsonify({"error": "Erreur base de données"}), 500
    return jsonify({"ok": True, "seconds": seconds})


@workout_exercises_bp.route("/api/delete_exercise", methods=["POST"])
def api_delete_exercise():
    name = (request.get_json(silent=True) or {}).get("name", "").strip()
    if not name:
        return jsonify({"error": "Nom manquant"}), 400

    import db as _db
    deleted = _db.delete_exercise_by_name(name)
    if not deleted:
        return jsonify({"error": "Exercice introuvable ou déjà supprimé"}), 404

    return jsonify({"success": True})


@workout_exercises_bp.route("/api/delete_exercise_log", methods=["POST"])
def api_delete_exercise_log():
    """Remove a specific exercise history entry by name + date."""
    data     = (request.get_json(silent=True) or {}) or {}
    exercise = data.get("exercise", "").strip()
    date     = data.get("date", "").strip()
    if not exercise or not date:
        return jsonify({"error": "exercise et date requis"}), 400

    import db as _db
    _db.delete_exercise_log_entry(date, exercise)
    try:
        _db.recompute_exercise_pr(exercise)
    except Exception as _pr_exc:
        import logging as _logging
        _logging.getLogger("trainingos").warning("PR recompute skipped for %s: %s", exercise, _pr_exc)

    return jsonify({"success": True})


@workout_exercises_bp.route("/api/exercises/classification_gaps", methods=["GET"])
def api_classification_gaps():
    """Return exercises missing muscle_group or muscle_specific, with rule-based suggestions.

    Response: {"gaps": [{name, current_muscle_group, current_muscle_specific,
                          suggested_muscle_group, suggested_muscle_specific,
                          suggested_movement_pattern}], "total": N}
    """
    from inventory import load_inventory
    from muscle_classification import suggest_classification
    inv = load_inventory() or {}
    gaps = []
    for name, data in inv.items():
        mg = (data.get("muscle_group") or "").strip()
        ms = (data.get("muscle_specific") or "").strip()
        if mg and ms:
            continue
        suggestion = suggest_classification(name, data)
        if not suggestion:
            continue
        gaps.append({
            "name":                     name,
            "current_muscle_group":     mg or None,
            "current_muscle_specific":  ms or None,
            "suggested_muscle_group":   suggestion.get("muscle_group"),
            "suggested_muscle_specific": suggestion.get("muscle_specific"),
            "suggested_movement_pattern": suggestion.get("movement_pattern"),
        })
    gaps.sort(key=lambda x: x["name"])
    return jsonify({"gaps": gaps, "total": len(gaps)})


@workout_exercises_bp.route("/api/exercises/classify", methods=["POST"])
def api_exercise_classify():
    """Patch muscle_group / muscle_specific / movement_pattern on an existing exercise.

    Body: {"name": "...", "muscle_group": "...", "muscle_specific": "...", "movement_pattern": "..."}
    All classification fields are optional — only non-null values are written.
    """
    import db as _db
    data = request.get_json(silent=True) or {}
    name = data.get("name", "").strip()
    if not name:
        return jsonify({"error": "name required"}), 400
    ex_id = _db.get_exercise_id(name)
    if not ex_id:
        return jsonify({"error": "exercise not found"}), 404
    patch = {
        k: data.get(k) or None
        for k in ("muscle_group", "muscle_specific", "movement_pattern")
        if data.get(k)
    }
    if not patch:
        return jsonify({"error": "nothing to update"}), 400
    try:
        _db._client.table("exercises").update(patch).eq("id", ex_id).execute()
    except Exception as e:
        return jsonify({"error": str(e)}), 500
    return jsonify({"ok": True, "name": name, **patch})


@workout_exercises_bp.route("/api/exercises/auto_classify", methods=["POST"])
def api_auto_classify_all():
    """Apply suggest_classification() to all exercises missing muscle_group or movement_pattern.

    ?dry_run=true  → retourne le mapping prévu sans écrire en base.
    Returns: {"applied": N, "skipped": M, "errors": [...]}
    Dry-run: {"preview": [{name, patch}], "skipped": M}
    """
    from inventory import load_inventory
    from muscle_classification import suggest_classification
    import db as _db

    dry_run = request.args.get("dry_run", "").lower() in ("1", "true")
    inv = load_inventory() or {}
    applied = 0
    skipped = 0
    errors = []
    preview = []

    for name, data in inv.items():
        mg  = (data.get("muscle_group")     or "").strip()
        mp  = (data.get("movement_pattern") or "").strip()
        wt  = (data.get("weight_type")      or "").strip()
        if mg and mp and wt:
            skipped += 1
            continue

        suggestion = suggest_classification(name, data)
        if not suggestion:
            skipped += 1
            continue

        patch = {k: v for k, v in suggestion.items() if v and not data.get(k)}
        if not patch:
            skipped += 1
            continue

        if dry_run:
            preview.append({"name": name, "patch": patch})
            continue

        ex_id = _db.get_exercise_id(name)
        if not ex_id:
            errors.append(f"{name}: not found")
            continue

        try:
            _db._client.table("exercises").update(patch).eq("id", ex_id).execute()
            applied += 1
        except Exception as e:
            errors.append(f"{name}: {e}")

    if dry_run:
        return jsonify({"preview": preview, "skipped": skipped})
    return jsonify({"applied": applied, "skipped": skipped, "errors": errors})
