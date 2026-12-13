from flask import Blueprint, jsonify, request
import logging

logger = logging.getLogger("trainingos")
workout_exercises_bp = Blueprint("workout_exercises", __name__)


@workout_exercises_bp.route("/api/save_exercise", methods=["POST"])
def api_save_exercise():
    import db as _db
    from exercise_taxonomy import (legacy_type, deduce_load_profile, deduce_group, deduce_category,
                                   legacy_pattern, legacy_muscles)
    data = (request.get_json(silent=True) or {})
    name = data.get("name", "").strip()

    if not name:
        return jsonify({"error": "Nom manquant"}), 400
    # C0c : renommage par nom retiré. Un ancien envoi (file hors ligne d'une build < C0b)
    # échoue fort au lieu de créer un doublon sous le nouveau nom.
    if "original_name" in data:
        return jsonify({"error": "Modification par nom retirée : recharge le catalogue"}), 400

    exercise_id = data.get("id")
    current = None
    if exercise_id:
        current = _db.get_exercise_row(exercise_id) if _is_uuid(exercise_id) else None
        if not current or current.get("deleted_at"):
            return jsonify({"error": "Exercice introuvable"}), 404

    # Règle build 3 : aucun exercice de la bibliothèque sans repos. Création : requis.
    # Modification : absent = inchangé (C5d), mais jamais null. 0 = « pas de repos » explicite.
    if current is None or "rest_seconds" in data:
        rest = data.get("rest_seconds")
        if isinstance(rest, bool) or not isinstance(rest, int) or rest < 0:
            return jsonify({"error": "rest_seconds requis (entier ≥ 0)"}), 400

    # Prescription obligatoire, aucun repli inventé : création, ou modification qui l'envoie.
    if current is None or "default_scheme" in data:
        scheme = data.get("default_scheme")
        if not isinstance(scheme, str) or not scheme.strip():
            return jsonify({"error": "Indique une prescription"}), 422
        data["default_scheme"] = scheme.strip()

    # Champs saisis. Création : défauts ; modification (C5d) : seuls les champs présents.
    defaults = {
        "increment": 5.0, "bar_weight": 0.0, "default_scheme": None, "level": "",
        "tracking_type": "reps", "rest_seconds": None, "tips": None, "muscle_specific": None,
        "secondary_muscles": [], "movement_pattern": None, "weight_type": None, "equipment": [],
        "alternate_name": None, "is_unilateral": False,
    }
    clean = {
        "increment": float, "bar_weight": float, "is_unilateral": bool,
        "tips": lambda v: v or None, "muscle_specific": lambda v: v or None,
        "secondary_muscles": lambda v: v or [], "movement_pattern": lambda v: v or None,
        "weight_type": lambda v: v or None, "equipment": lambda v: v or [],
        "alternate_name": lambda v: v or None,
    }
    given = {k: clean.get(k, lambda v: v)(data[k]) for k in defaults if k in data}
    # Règle A : un équipement = un historique. Changer l'équipement d'un exercice déjà loggé
    # mélangerait deux historiques sous le même id → refus, l'utilisateur crée une variante.
    if current is not None and "weight_type" in given \
            and given["weight_type"] != current.get("weight_type") \
            and _db.get_exercise_logs_by_ids([exercise_id]):
        return jsonify({"error": "Cet exercice a un historique : crée un nouvel exercice pour cet équipement"}), 409
    if current is None:
        given = {**defaults, **given}
    merged = {**(current or {}), **given}
    if "weight_type" in given or "tracking_type" in given:
        tt = merged.get("tracking_type") or "reps"
        given["tracking_type"] = "time" if merged.get("weight_type") == "endurance" and tt in ("reps", "time") else tt
        merged["tracking_type"] = given["tracking_type"]

    # Champs DÉDUITS, jamais lus dans la requête ; recalculés seulement si une de leurs
    # sources est envoyée (une modification du seul nom ne reclasse rien).
    def sent(*keys):
        return current is None or any(k in given for k in keys)

    # Barre : le poids de la barre est requis (calcul par côté, planificateur).
    if sent("weight_type", "bar_weight") and merged.get("weight_type") in BAR_WEIGHT_EQUIPMENT \
            and not (merged.get("bar_weight") or 0) > 0:
        return jsonify({"error": "Indique le poids de la barre"}), 422
    try:
        if sent("weight_type"):
            given["type"] = legacy_type(merged.get("weight_type"))
    except ValueError:
        return jsonify({"error": "Équipement inconnu"}), 422
    try:
        if sent("muscle_specific", "movement_pattern", "tracking_type"):
            given["muscle_group"] = deduce_group(merged.get("muscle_specific"))
            given["muscles"] = legacy_muscles(given["muscle_group"])
            given["category"] = deduce_category(merged.get("movement_pattern"), merged.get("tracking_type"),
                                                merged.get("muscle_specific"))
        if sent("movement_pattern"):
            given["pattern"] = legacy_pattern(merged.get("movement_pattern"))
        if sent("tracking_type", "weight_type", "movement_pattern", "default_scheme"):
            given["load_profile"] = deduce_load_profile(merged)
    except ValueError as e:
        return jsonify({"error": str(e)}), 422
    conflict = _db.find_exercise_name_conflict(name)

    if current is not None:
        # Modification par id (C0a) : jamais par le nom. Les lignes de programme suivent
        # (jointure par id).
        if conflict and conflict["id"] != exercise_id:
            return _name_taken(conflict)
        if _db.update_exercise_by_id(exercise_id, {**given, "name": name}) is None:
            return jsonify({"error": "Exercice introuvable"}), 404
        return jsonify({"success": True})

    # Création stricte (C0c) : jamais d'upsert sur le nom. La bibliothèque fournit des
    # valeurs PAR DÉFAUT ; aucun programme n'est réécrit.
    if conflict:
        return _name_taken(conflict)
    created = _db.insert_exercise({**given, "name": name})
    return jsonify({"success": True, "id": created.get("id")})


# Landmine exclu en attendant la décision de Vince : bar_weight = 0 y est une configuration
# voulue (tests/test_landmine.py, inventory.attach_load_metadata, planner « 0 ≠ absent »).
BAR_WEIGHT_EQUIPMENT = ("barbell",)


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


# Classification copiée de la source. load_profile déduit (C2), jamais copié ; `type` déduit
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
    from exercise_taxonomy import legacy_type, deduce_load_profile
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
    try:
        row["load_profile"] = deduce_load_profile(row)
    except ValueError as e:
        return jsonify({"error": str(e)}), 422
    created = _db.insert_exercise(row)
    return jsonify({"success": True, "id": created.get("id"), "name": created.get("name")}), 201


@workout_exercises_bp.route("/api/catalogue", methods=["GET"])
def api_catalogue():
    """Liste du Catalogue (C3a) : libellés serveur, alias (remplacés + nom alternatif), séances du
    programme ACTIF. Base illisible → 503 explicite, jamais de liste vide inventée."""
    import db as _db
    from catalogue_view import build_catalogue
    from blocks import get_strength_exercises
    from deload import effective_load_profile
    exercises = _db.get_exercises()
    if exercises is None:
        return jsonify({"error": "Catalogue indisponible"}), 503
    exercises = {n: {**r, "load_profile": effective_load_profile(n, r.get("load_profile"))}
                 for n, r in exercises.items()}
    pid = _db.get_active_program_id()
    active_program, active_sessions = None, {}
    if pid:
        program = _db.get_full_program(pid)
        if program is None:
            return jsonify({"error": "Programme actif illisible"}), 503
        name = next((p.get("name") for p in _db.get_all_programs() if p.get("id") == pid), None)
        active_program = {"id": pid, "name": name}
        active_sessions = {s: get_strength_exercises(d) for s, d in program.items()}
    return jsonify(build_catalogue(exercises, _db.get_replaced_exercises(), active_program, active_sessions))


@workout_exercises_bp.route("/api/exercises/form_options", methods=["GET"])
def api_exercise_form_options():
    """Choix du formulaire (C5e) : mouvements par famille, muscles par groupe, équipements, mesures."""
    from catalogue_view import form_options
    return jsonify(form_options())


@workout_exercises_bp.route("/api/exercises/deduce", methods=["POST"])
def api_exercise_deduce():
    """Encadré « Déduit automatiquement » (C5) : reçoit les choix du formulaire, renvoie les
    textes (groupe, catégorie, profil, volume par série). Lecture seule, aucune écriture."""
    from catalogue_view import build_deduction
    return jsonify(build_deduction(request.get_json(silent=True) or {}))


@workout_exercises_bp.route("/api/exercise_picker", methods=["GET"])
def api_exercise_picker():
    """Sélecteur unique (C3c) : context=programme|active (session_id requis) | bonus ;
    replace_id → alternatives en tête. Séance identifiée par id, jamais par nom."""
    import db as _db
    from catalogue_view import aliases_by_name, build_picker, usage_by_name
    from utils import _now_mtl
    context = request.args.get("context", "")
    session_id = request.args.get("session_id") or None
    replace_id = request.args.get("replace_id") or None
    if context not in ("programme", "active", "bonus"):
        return jsonify({"error": "context invalide (programme, active, bonus)"}), 400
    if context != "bonus" and not session_id:
        return jsonify({"error": "session_id requis"}), 400
    catalogue = _db.get_exercises()
    if catalogue is None:
        return jsonify({"error": "Catalogue indisponible"}), 503
    session_name, session_exercises = None, []
    if session_id:
        session = _db.get_program_session(session_id)
        if session is None:
            return jsonify({"error": "Séance introuvable"}), 404
        session_name = session["name"]
        session_exercises = [r["exercise"] for r in _db.get_session_rows(session_id) if r.get("exercise")]
    replace_name = None
    if replace_id:
        row = _db.get_exercise_row(replace_id)
        if row is None or row.get("deleted_at"):
            return jsonify({"error": "Exercice à remplacer introuvable"}), 404
        replace_name = row["name"]
    from deload import active_program_session_schemes
    today = _now_mtl().date()
    logged_today = _db.get_logged_exercise_names(today.isoformat()) if context != "programme" else []
    replaced = _db.get_replaced_exercises()
    usage = usage_by_name(catalogue, replaced, _db.get_exercise_usage_logs())
    return jsonify(build_picker(context, catalogue, usage, today, session_name=session_name,
                                session_exercises=session_exercises, logged_today=logged_today,
                                replace_name=replace_name, active=active_program_session_schemes() or {},
                                aliases=aliases_by_name(catalogue, replaced)))


@workout_exercises_bp.route("/api/exercises/<exercise_id>", methods=["GET"])
def api_exercise_card(exercise_id):
    """Fiche du Catalogue (C3b). Archivé remplacé → {redirect_id} ; archivé seul / inconnu → 404.
    Historique = l'exercice + ceux qu'il remplace (migration 121)."""
    import db as _db
    from catalogue_view import build_detail
    from blocks import get_strength_exercises
    row = _db.get_exercise_row(exercise_id)
    if row is None:
        return jsonify({"error": "Exercice introuvable"}), 404
    if row.get("deleted_at"):
        if row.get("replaced_by"):
            return jsonify({"redirect_id": row["replaced_by"]})
        return jsonify({"error": "Exercice archivé"}), 404
    catalogue = _db.get_exercises()
    if catalogue is None:
        return jsonify({"error": "Catalogue indisponible"}), 503
    name = row["name"]
    # Historique additionné seulement à équipement identique (règle A : barre ≠ EZ).
    replaced = [r for r in _db.get_replaced_exercises()
                if r.get("replaced_by") == exercise_id and r.get("weight_type") == row.get("weight_type")]
    logs = _db.get_exercise_logs_by_ids([exercise_id] + [r["id"] for r in replaced])
    from catalogue_view import prescription
    active_id = _db.get_active_program_id()
    programs, active = [], {}
    for p in _db.get_all_programs():
        full = _db.get_full_program(p["id"])
        if full is None:
            return jsonify({"error": "Programme illisible"}), 503
        schemes = {s: get_strength_exercises(d) for s, d in full.items()}
        if p["id"] == active_id:
            active = schemes
        # Chaque séance avec SA prescription (un exercice peut varier d'une séance à l'autre).
        sessions = [{"name": s, "prescription": prescription(ex[name])}
                    for s, ex in sorted(schemes.items()) if name in ex]
        if sessions:
            programs.append({"name": p.get("name"), "active": p["id"] == active_id, "sessions": sessions})
    programs.sort(key=lambda p: not p["active"])
    from deload import effective_load_profile
    card_row = catalogue.get(name, row)
    card_row = {**card_row, "load_profile": effective_load_profile(name, card_row.get("load_profile"))}
    detail = build_detail(name, card_row, replaced, logs, programs, catalogue, active=active)
    if request.args.get("include") == "sets":
        from catalogue_view import build_history_detail
        detail["history_detail"] = build_history_detail(card_row, replaced, logs)
    return jsonify(detail)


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
