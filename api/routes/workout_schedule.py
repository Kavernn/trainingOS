from flask import Blueprint, jsonify, request
import logging

logger = logging.getLogger("trainingos")
workout_schedule_bp = Blueprint("workout_schedule", __name__)


def _workout_date():
    from datetime import datetime
    from planner import get_today_date
    value = request.args.get("date", "")
    try:
        if datetime.strptime(value, "%Y-%m-%d").strftime("%Y-%m-%d") == value:
            return value
    except ValueError:
        pass
    return get_today_date()


@workout_schedule_bp.route("/api/seance_data")
def api_seance_data():
    from weights import load_weights
    from planner import (load_program, get_today, get_today_date, get_week_schedule,
                         get_suggested_weights_for_today, get_today_evening, sessions_for_date)
    from inventory import load_inventory
    from blocks import get_strength_exercises, get_strength_exercise_ids, get_strength_exercise_meta
    from progression import prescribe_volume
    from deload import get_cached_fatigue_score
    from utils import _parse_scheme, get_current_week, get_mesocycle_info
    import db as _db

    program_id_param = request.args.get("program_id") or None
    full_program = _db.get_full_program(program_id_param) if program_id_param else load_program()
    inventory    = load_inventory()
    today_date = _workout_date()
    schedule   = get_week_schedule()

    session_name_override = request.args.get("session_name", "").strip()
    if session_name_override:
        if session_name_override not in (full_program or {}):
            return jsonify({"error": "Session not found in programme"}), 404
        today_str     = session_name_override
        already_logged = False
    else:
        today_str = sessions_for_date(today_date, full_program)[0]
        _s = _db.get_workout_session(today_date) or {}
        already_logged = bool(_s.get("completed"))

    # logged_today_names : union des exos loggés aujourd'hui tous slots
    # (morning + evening + bonus). Source unique = get_today_sessions_all
    # (P1.A) + lookup exercise_logs par session_id (mécanique P1.B).
    logged_today_names: set[str] = set()
    try:
        _today_all = _db.get_today_sessions_all(today_date)
        for s in _today_all:
            sid = s.get("id")
            if not sid:
                continue
            resp = _db._client.table("exercise_logs").select("exercises(name)").eq("session_id", sid).execute()
            for r in (resp.data or []):
                n = (r.get("exercises") or {}).get("name")
                if n:
                    logged_today_names.add(n)
    except Exception:
        pass

    from utils import cap_scheme_sets
    flat_program = {
        seance: {ex: cap_scheme_sets(s) for ex, s in get_strength_exercises(session_def).items()}
        for seance, session_def in full_program.items()
    }

    # Étape 3 — appliquer les session_plan_overrides via get_day_plan (SOURCE
    # UNIQUE, cf. planner.py). Un exo déplacé matin→soir disparaît d'ici.
    from planner import get_day_plan
    _day_plan = get_day_plan(today_date, full_program)
    morning_name, evening_name = sessions_for_date(today_date, full_program)
    # A named read is not a rename of the dated morning override. Reuse the
    # effective slot's moved exercises only when that slot actually names it.
    # A different explicit session retains its own template (read-only).
    source = ("evening" if session_name_override and today_str != morning_name
              and today_str == evening_name else "morning")
    use_day_plan = not session_name_override or today_str in (morning_name, evening_name)
    if use_day_plan and today_str and today_str in flat_program:
        flat_program[today_str] = {
            ex: cap_scheme_sets(s) for ex, s in _day_plan[source].items()
        }

    today_exercises = list((flat_program.get(today_str) or {}).keys())
    # Union planifiés matin ∪ soir ∪ bonus ∪ loggés du jour. Sans quoi les
    # exos hors-plan sortent nom-only dans "RÉCAP D'AUJOURD'HUI" (data.weights[exo]
    # nil côté iOS, SeanceView.swift:214 lookup échoue). Et surtout : SeanceSoirView
    # consomme cet endpoint (SeanceSoirView.swift:38-40, choix stable étape 3) —
    # sans les exos soir/bonus dans le set, weights[exo_soir] absent → history
    # absente → "dernière fois : X kg × Y reps" muet, progressive overload cassé.
    # Défensif sur les clés .get() (_day_plan expose morning/evening/bonus mais on
    # protège au cas où une variante future change la structure).
    weights_names = (
        set(today_exercises)
        | logged_today_names
        | set((_day_plan.get("evening") or {}).keys())
        | set((_day_plan.get("bonus") or {}).keys())
        | set(_day_plan.get("pushed_to_evening") or [])
        | set(_day_plan.get("pushed_to_bonus") or [])
    )
    weights = load_weights(sorted(weights_names), limit_per=20)
    if session_name_override:
        suggestions = get_suggested_weights_for_today(
            weights, full_program, today_date, exercise_plan=flat_program[today_str])
    else:
        suggestions = get_suggested_weights_for_today(weights, full_program, today_date)

    inv = inventory if isinstance(inventory, dict) else {}
    from inventory import attach_load_metadata
    attach_load_metadata(weights, inv)
    inventory_types    = {name: info.get("type") or "machine" for name, info in inv.items()}
    inventory_tracking = {name: info.get("tracking_type", "reps") for name, info in inv.items()}
    inventory_unilateral = {name: bool(info.get("is_unilateral")) for name, info in inv.items()}
    inventory_rest     = {name: (info.get("rest_seconds") or 120) for name, info in inv.items()}
    inventory_hints    = {name: info["tips"] for name, info in inv.items() if info.get("tips")}
    # Ne mappe QUE les schemes réellement présents en DB (jamais de "3x8-12"
    # inventé). Un exo sans default_scheme → absent → champ vide côté iOS.
    inventory_schemes  = {name: info["default_scheme"] for name, info in inv.items() if info.get("default_scheme")}
    # Idem muscle_group : n'expose que les vraies valeurs. iOS fallback "Autre"
    # au lieu de déduire par nom (crime).
    inventory_muscle_groups = {name: info["muscle_group"] for name, info in inv.items() if info.get("muscle_group")}
    exercise_order  = {seance: list(exs.keys()) for seance, exs in flat_program.items()}
    exercise_supersets = _db.get_session_supersets(program_id_param or _db.get_active_program_id())

    from weights import coaching_references, restore_coaching_schemes, overlay_coaching_weights
    refs = coaching_references({n for plan in flat_program.values() for n in plan})
    restore_coaching_schemes(flat_program, full_program, refs, program_id_param or _db.get_active_program_id())
    fatigue_score = get_cached_fatigue_score()
    prescriptions = {}
    for session_exos in flat_program.values():
        for ex_name, scheme in session_exos.items():
            base_sets, rmin, rmax = _parse_scheme(str(scheme))
            ex_history = weights.get(ex_name, {}).get("history", [])
            prescriptions[ex_name] = prescribe_volume(
                exercise=ex_name,
                base_sets=base_sets,
                rep_min=rmin,
                rep_max=rmax,
                fatigue_score=fatigue_score,
                history=ex_history,
            )
    # Clé historique `prescriptions` conservée telle quelle pour les apps installées.
    from utils import prescriptions_by_session
    by_session = prescriptions_by_session(flat_program, weights, fatigue_score)

    import smart_progression as _sp
    exercise_suggestions = {}
    if not already_logged and today_exercises:
        ex_info_bulk = _db.get_exercises_info_bulk(today_exercises)
        exercise_suggestions = _sp.generate_exercise_suggestions_bulk(
            today_exercises, weights, ex_info_bulk,
            get_strength_exercises(full_program.get(today_str) or {}),
        )
        for ex_name, sug in exercise_suggestions.items():
            if sug.get("suggestion_type") == "increase_weight" and sug.get("suggested_weight"):
                if ex_name in weights:
                    weights[ex_name] = {**weights[ex_name], "current_weight": sug["suggested_weight"]}

    overlay_coaching_weights(weights, suggestions, refs)

    from planner import planned_session_type
    return jsonify({
        "today": today_str,
        # Type choisi dans l'éditeur (migration 120) : écran spécial récupération côté iOS.
        "today_session_type": planned_session_type(today_str, full_program),
        "session_type": source,
        "today_date": today_date,
        "already_logged": already_logged,
        "schedule": schedule,
        "full_program": flat_program,
        "suggestions": suggestions,
        "weights": weights,
        "week": get_current_week(),
        "mesocycle": get_mesocycle_info(),
        "inventory_types": inventory_types,
        "inventory_tracking": inventory_tracking,
        "inventory_unilateral": inventory_unilateral,
        "inventory_rest": inventory_rest,
        "inventory_hints": inventory_hints,
        "inventory_schemes": inventory_schemes,
        "inventory_muscle_groups": inventory_muscle_groups,
        "exercise_order": exercise_order,
        "exercise_supersets": exercise_supersets,
        "prescriptions": prescriptions,
        "prescriptions_by_session": by_session,
        "exercise_suggestions": exercise_suggestions,
        "logged_today_names": sorted(logged_today_names),
        # Étape 3b — liste des exos poussés matin→soir aujourd'hui (SOURCE UNIQUE
        # get_day_plan). Consommé par iOS SeanceData.pushedToEvening qui remplace
        # SeanceSplitStore local. Noms strings alignés au plan (même table exercises).
        "pushed_to_evening": _day_plan["pushed_to_evening"],
        # Étape 4 — symétrique : exos poussés vers bonus (depuis matin ou soir).
        "pushed_to_bonus": _day_plan["pushed_to_bonus"],
        # Étape 3b — {name: exercise_id} pour TOUS les exos du programme (union
        # des sessions), SOURCE UNIQUE (get_full_program → même JOIN
        # exercises(id,name), même row que le plan). iOS lit exercise_ids[name]
        # au tap → Soir / ← Matin pour envoyer l'id au backend — jamais de
        # matching par nom à l'écriture (doctrine). Union pour couvrir les exos
        # déplacés inter-sessions et le cas pseudo-séance soir orphelin.
        "exercise_ids": {name: eid for sdef in full_program.values() for name, eid in get_strength_exercise_ids(sdef).items()},
        "exercise_meta": {sname: get_strength_exercise_meta(sdef) for sname, sdef in full_program.items()},
        # Nom soir du planning soir, None si vide/Repos (aucun héritage du matin).
        # Exposé pour que les call sites iOS de SeanceSoirView passent le vrai nom.
        "evening_session_name": sessions_for_date(today_date, full_program)[1],
    })


@workout_schedule_bp.route("/api/seance_soir_data")
def api_seance_soir_data():
    import db as _db
    from planner import (load_program, get_today_date, get_today_evening,
                         get_suggested_weights_for_today, get_evening_schedule)
    from weights import load_weights
    from inventory import load_inventory
    from blocks import get_strength_exercises, get_strength_exercise_ids, get_strength_exercise_meta
    from utils import get_current_week, _parse_scheme, get_mesocycle_info
    from progression import prescribe_volume
    from deload import get_cached_fatigue_score
    import smart_progression as _sp

    weights      = load_weights()
    full_program = load_program()
    inventory    = load_inventory()
    today_date   = _workout_date()
    from planner import sessions_for_date, planned_session_type
    today_soir = sessions_for_date(today_date, full_program)[1]
    schedule     = get_evening_schedule()

    # Étape 3a-iii — pseudo-séance soir si un override matin→soir apporte des
    # exos alors qu'aucun soir n'est planifié au schedule (§F.3). Sans ça, l'exo
    # déplacé s'évaporait : ni matin (retiré), ni soir (early return).
    # La row workout_session soir N'EST PAS créée ici (aucun log encore) —
    # l'override est une intention au niveau plan, cohérent avec la doctrine.
    from planner import get_day_plan
    _day_plan = get_day_plan(today_date, full_program)
    _virtual_soir = False
    if not today_soir:
        if not _day_plan.get("evening"):
            return jsonify({"has_evening_session": False})
        # Overrides ont apporté des exos evening sans schedule soir → pseudo-séance.
        today_soir = "Séance soir"
        _virtual_soir = True

    already_logged = _db.get_workout_session_second(today_date) is not None

    from utils import cap_scheme_sets
    flat_program = {
        seance: {ex: cap_scheme_sets(s) for ex, s in get_strength_exercises(session_def).items()}
        for seance, session_def in full_program.items()
    }

    # Applique le plan evening post-overrides sur today_soir (réel OU pseudo).
    flat_program[today_soir] = {
        ex: cap_scheme_sets(s) for ex, s in _day_plan["evening"].items()
    }

    inv = inventory if isinstance(inventory, dict) else {}
    from inventory import attach_load_metadata
    attach_load_metadata(weights, inv)
    inventory_types    = {name: info.get("type") or "machine" for name, info in inv.items()}
    inventory_tracking = {name: info.get("tracking_type", "reps") for name, info in inv.items()}
    inventory_unilateral = {name: bool(info.get("is_unilateral")) for name, info in inv.items()}
    inventory_rest     = {name: (info.get("rest_seconds") or 120) for name, info in inv.items()}
    inventory_hints    = {name: info["tips"] for name, info in inv.items() if info.get("tips")}
    # Ne mappe QUE les schemes réellement présents en DB (voir /api/seance_data).
    inventory_schemes  = {name: info["default_scheme"] for name, info in inv.items() if info.get("default_scheme")}
    inventory_muscle_groups = {name: info["muscle_group"] for name, info in inv.items() if info.get("muscle_group")}
    exercise_order  = {seance: list(exs.keys()) for seance, exs in flat_program.items()}
    exercise_supersets = _db.get_session_supersets(_db.get_active_program_id())
    suggestions     = get_suggested_weights_for_today(weights, full_program, today_date)

    # logged_today_names : union tous slots (symétrie matin L38-51).
    logged_today_names: set[str] = set()
    try:
        _today_all = _db.get_today_sessions_all(today_date)
        for s in _today_all:
            sid = s.get("id")
            if not sid:
                continue
            resp = _db._client.table("exercise_logs").select("exercises(name)").eq("session_id", sid).execute()
            for r in (resp.data or []):
                n = (r.get("exercises") or {}).get("name")
                if n:
                    logged_today_names.add(n)
    except Exception:
        pass

    # Prescriptions : scope au plan du SOIR uniquement (exos affichés côté iOS).
    # Divergence assumée avec le matin (L103-115) qui itère tout flat_program —
    # le matin garde son comportement historique, le soir n'a pas besoin de ce sur-calcul.
    from weights import coaching_references, restore_coaching_schemes, overlay_coaching_weights
    refs = coaching_references({n for plan in flat_program.values() for n in plan})
    restore_coaching_schemes(flat_program, full_program, refs, _db.get_active_program_id())
    fatigue_score = get_cached_fatigue_score()
    prescriptions = {}
    today_soir_plan = flat_program.get(today_soir) or {}
    for ex_name, scheme in today_soir_plan.items():
        base_sets, rmin, rmax = _parse_scheme(str(scheme))
        ex_history = weights.get(ex_name, {}).get("history", [])
        prescriptions[ex_name] = prescribe_volume(
            exercise=ex_name, base_sets=base_sets, rep_min=rmin, rep_max=rmax,
            fatigue_score=fatigue_score, history=ex_history,
        )
    from utils import prescriptions_by_session
    by_session = prescriptions_by_session({today_soir: today_soir_plan} if today_soir else {}, weights, fatigue_score)

    # Exercise suggestions : sur les exos du SOIR (mêmes que prescriptions).
    today_soir_exercises = list(today_soir_plan.keys())
    exercise_suggestions: dict = {}
    if not already_logged and today_soir_exercises:
        ex_info_bulk = _db.get_exercises_info_bulk(today_soir_exercises)
        exercise_suggestions = _sp.generate_exercise_suggestions_bulk(
            today_soir_exercises, weights, ex_info_bulk,
            get_strength_exercises(full_program.get(today_soir) or {}),
        )
        for ex_name, sug in exercise_suggestions.items():
            if sug.get("suggestion_type") == "increase_weight" and sug.get("suggested_weight"):
                if ex_name in weights:
                    weights[ex_name] = {**weights[ex_name], "current_weight": sug["suggested_weight"]}

    overlay_coaching_weights(weights, suggestions, refs)

    return jsonify({
        "has_evening_session": True,
        # Alias `today` = today_soir : permet à iOS de lire .today via le bridge
        # SeanceSoirData.asSeanceData() sans rename dans WorkoutSeanceView.
        "today": today_soir,
        "today_soir": today_soir,
        "today_session_type": planned_session_type(today_soir, full_program),
        "today_date": today_date,
        "already_logged": already_logged,
        "schedule": schedule,
        "full_program": flat_program,
        "suggestions": suggestions,
        "weights": weights,
        "week": get_current_week(),
        "mesocycle": get_mesocycle_info(),
        "inventory_types": inventory_types,
        "inventory_tracking": inventory_tracking,
        "inventory_unilateral": inventory_unilateral,
        "inventory_rest": inventory_rest,
        "inventory_hints": inventory_hints,
        "inventory_schemes": inventory_schemes,
        "inventory_muscle_groups": inventory_muscle_groups,
        "exercise_order": exercise_order,
        "exercise_supersets": exercise_supersets,
        "prescriptions": prescriptions,
        "prescriptions_by_session": by_session,
        "exercise_suggestions": exercise_suggestions,
        "logged_today_names": sorted(logged_today_names),
        # Étape 3b — même que seance_data : liste exposée pour SeanceData.pushedToEvening.
        "pushed_to_evening": _day_plan["pushed_to_evening"],
        # Étape 4 — symétrique.
        "pushed_to_bonus": _day_plan["pushed_to_bonus"],
        # Étape 3b — {name: id} union de TOUTES les sessions du programme.
        # Couvre pseudo-séance soir + exos cross-session moved.
        "exercise_ids": {name: eid for sdef in full_program.values() for name, eid in get_strength_exercise_ids(sdef).items()},
        "exercise_meta": {sname: get_strength_exercise_meta(sdef) for sname, sdef in full_program.items()},
    })


@workout_schedule_bp.route("/api/seance_bonus_data")
def api_seance_bonus_data():
    """Étape 4 — plan bonus du jour (exos déplacés vers bonus).

    Calquée sur api_seance_soir_data : modèle orphelin-compatible (une séance qui
    n'est jamais au schedule — les exos y arrivent uniquement via override
    to='bonus'). La row workout_sessions(type='bonus') N'EST PAS créée ici —
    doctrine override=intention, session=matérialisation au 1er log ou via
    /api/create_bonus_session (CTA étape 2).

    has_bonus_session TRUE si : session DB existe OU day_plan.bonus non vide.
    """
    import db as _db
    from planner import (load_program, get_today_date,
                         get_suggested_weights_for_today)
    from weights import load_weights
    from inventory import load_inventory
    from blocks import get_strength_exercises, get_strength_exercise_ids, get_strength_exercise_meta
    from utils import get_current_week, cap_scheme_sets

    weights      = load_weights()
    full_program = load_program()
    inventory    = load_inventory()
    today_date   = get_today_date()

    from planner import get_day_plan
    _day_plan = get_day_plan(today_date, full_program)
    _bonus_plan = _day_plan.get("bonus") or {}
    _bonus_session = _db.get_workout_session_bonus(today_date)

    if not _bonus_plan and not _bonus_session:
        return jsonify({"has_bonus_session": False})

    today_bonus = "Bonus"  # constante, cf. create_bonus_session (workout_logging.py)
    already_logged = bool((_bonus_session or {}).get("completed"))

    flat_program = {
        seance: {ex: cap_scheme_sets(s) for ex, s in get_strength_exercises(session_def).items()}
        for seance, session_def in full_program.items()
    }
    flat_program[today_bonus] = {ex: cap_scheme_sets(s) for ex, s in _bonus_plan.items()}

    inv = inventory if isinstance(inventory, dict) else {}
    from inventory import attach_load_metadata
    attach_load_metadata(weights, inv)
    inventory_types    = {name: info.get("type") or "machine" for name, info in inv.items()}
    inventory_tracking = {name: info.get("tracking_type", "reps") for name, info in inv.items()}
    inventory_unilateral = {name: bool(info.get("is_unilateral")) for name, info in inv.items()}
    inventory_rest     = {name: (info.get("rest_seconds") or 120) for name, info in inv.items()}
    inventory_schemes  = {name: info["default_scheme"] for name, info in inv.items() if info.get("default_scheme")}
    inventory_muscle_groups = {name: info["muscle_group"] for name, info in inv.items() if info.get("muscle_group")}
    exercise_order  = {seance: list(exs.keys()) for seance, exs in flat_program.items()}
    suggestions     = get_suggested_weights_for_today(weights, full_program)

    return jsonify({
        "has_bonus_session": True,
        "today_bonus": today_bonus,
        "today_date": today_date,
        "already_logged": already_logged,
        "full_program": flat_program,
        "suggestions": suggestions,
        "weights": weights,
        "week": get_current_week(),
        "inventory_types": inventory_types,
        "inventory_tracking": inventory_tracking,
        "inventory_unilateral": inventory_unilateral,
        "inventory_rest": inventory_rest,
        "inventory_schemes": inventory_schemes,
        "inventory_muscle_groups": inventory_muscle_groups,
        "exercise_order": exercise_order,
        "pushed_to_bonus": _day_plan["pushed_to_bonus"],
        "exercise_ids": {name: eid for sdef in full_program.values() for name, eid in get_strength_exercise_ids(sdef).items()},
        "exercise_meta": {sname: get_strength_exercise_meta(sdef) for sname, sdef in full_program.items()},
    })


def _schedule_program_id():
    """?program_id= explicite (planning d'un programme non actif). Absent → programme actif.
    Présent mais vide → erreur 400 (jamais un repli silencieux sur le programme actif)."""
    if "program_id" not in request.args:
        return None, None
    pid = (request.args.get("program_id") or "").strip()
    if not pid:
        return None, (jsonify({"success": False, "error": "invalid_program_id"}), 400)
    return pid, None


@workout_schedule_bp.route("/api/evening_schedule", methods=["GET", "POST"])
def api_evening_schedule():
    import db as _db
    program_id, error = _schedule_program_id()
    if error:
        return error
    if request.method == "POST":
        schedule = request.get_json() or {}
        success = _db.set_evening_week_schedule(schedule, program_id)
        if not success:
            return jsonify({"success": False, "error": "evening_schedule_persistence_failed"}), 500
        return jsonify({"success": True})
    return jsonify(_db.get_evening_week_schedule(program_id=program_id))


@workout_schedule_bp.route("/api/cycle_start_date", methods=["GET", "POST"])
def api_cycle_start_date():
    """Source serveur unique du mésocycle (programs.cycle_start_date).
    GET  → {"date": "YYYY-MM-DD" | null}, avec program_id query optionnel.
    POST → {"date": "YYYY-MM-DD", "program_id"?: str} définit la date.
    Remplace le @AppStorage iOS qui divergeait au reset/réinstall.
    """
    import db as _db
    if request.method == "POST":
        payload = request.get_json() or {}
        date_str = (payload.get("date") or "").strip()
        if not date_str:
            return jsonify({"success": False, "error": "date_required"}), 400
        has_program_id = "program_id" in payload
        program_id = payload.get("program_id") if has_program_id else None
        if has_program_id:
            if not isinstance(program_id, str) or not program_id.strip():
                return jsonify({"success": False, "error": "invalid_program_id"}), 400
            program_id = program_id.strip()
        success = (_db.set_cycle_start_date(date_str, program_id)
                   if has_program_id else _db.set_cycle_start_date(date_str))
        if not success:
            return jsonify({"success": False, "error": "cycle_start_date_persistence_failed"}), 500
        return jsonify({"success": True})

    program_id = request.args.get("program_id")
    cycle_start_date = (_db.get_cycle_start_date(program_id.strip())
                        if program_id is not None else _db.get_cycle_start_date())
    return jsonify({"date": cycle_start_date})


@workout_schedule_bp.route("/api/morning_schedule", methods=["GET", "POST"])
def api_morning_schedule():
    """POST {"schedule": {"Lun": "Push A", "Mar": "Repos", ...}} ; GET → planning du matin.
    ?program_id= : planning d'un programme précis (non actif), sinon programme actif."""
    import db as _db
    program_id, error = _schedule_program_id()
    if error:
        return error
    if request.method == "GET":
        return jsonify(_db.get_relational_week_schedule(program_id=program_id))
    data     = request.get_json() or {}
    schedule = data.get("schedule", {})
    cleaned  = {day: (None if seance in ("Repos", "") else seance)
                for day, seance in schedule.items()}
    ok = _db.set_relational_week_schedule(cleaned, program_id)
    return jsonify({"success": ok})


def _effective_week_payload(program: dict, start: str, end: str) -> dict:
    import db as _db
    from planner import effective_days
    from planner import get_today_date
    from weekly_volume import mark_done
    return {"program_id": _db.get_active_program_id(), "start": start, "end": end,
            "days": mark_done(effective_days(start, end, program), program or {}, get_today_date())}


@workout_schedule_bp.route("/api/effective_week")
def api_effective_week():
    """Planning effectif (hebdo + changements datés) de la semaine courante et suivante."""
    from planner import load_program, planning_window
    try:
        start, end = planning_window()
        return jsonify(_effective_week_payload(load_program(), start, end))
    except Exception as e:
        logger.warning("effective_week indisponible: %s", e)
        return jsonify({"error": "planning_unavailable"}), 503


@workout_schedule_bp.route("/api/weekly_volume")
def api_weekly_volume():
    """Volume hebdo par muscle (prévu + fait + seuils + statut) — source unique de
    Programme et Stats (weekly_volume.py). Endpoint dédié : Stats ne charge pas
    programme_data, et ce calcul lit les logs de la semaine (inutile ailleurs)."""
    import db as _db
    from weekly_volume import load_weekly_volume
    try:
        return jsonify(load_weekly_volume(_db._client))
    except LookupError as e:
        return jsonify({"error": str(e)}), 409
    except Exception as e:
        logger.warning("weekly_volume indisponible: %s", e)
        return jsonify({"error": "volume_unavailable"}), 503


def _shift_week(data: dict, days: dict, today: str, start: str, slots, _db):
    """Écritures de « Décaler la semaine d'un jour » (liste de ((date, slot), séance)),
    ou réponse Flask (aperçu dry_run / refus). Calcul sur la semaine effective."""
    from datetime import datetime, timedelta

    def iso(d):
        return d.strftime("%Y-%m-%d")
    monday = datetime.strptime(start, "%Y-%m-%d")
    sunday = iso(monday + timedelta(days=6))
    try:
        today_started = any(_db.slot_has_logged_sets(today, slot) for slot in slots)
    except Exception as e:
        logger.warning("shift_week: séries du jour illisibles: %s", e)
        return jsonify({"error": "Séries du jour illisibles — rien n'a été modifié"}), 503
    first = datetime.strptime(today, "%Y-%m-%d") + timedelta(days=1 if today_started else 0)
    span = []
    while iso(first) <= sunday:
        span.append(iso(first))
        first += timedelta(days=1)
    if len(span) < 2:
        return jsonify({"error": "Plus assez de jours cette semaine pour décaler."}), 409

    def sessions(d):
        return {slot: days[d][slot]["session"] for slot in slots}

    def has_session(d):
        return any(sessions(d).values())

    overflow = has_session(sunday)
    candidates = [{"date": d, "day": days[d]["day"], **sessions(d)} for d in span if has_session(d)]
    skip = data.get("skip")
    if skip is not None and (skip not in span or not has_session(skip)):
        return jsonify({"error": "Jour à sauter invalide : il doit avoir une séance, d'aujourd'hui à dimanche."}), 400
    if skip is None and overflow:
        if data.get("dry_run"):
            return jsonify({"start": span[0], "overflow": True, "candidates": candidates, "days": None})
        return jsonify({"error": "La dernière séance déborde après dimanche : choisis la séance à sauter.",
                        "skip_required": True, "candidates": candidates}), 409
    last = span.index(skip) if skip is not None else len(span) - 1
    shifted = span[:last + 1]
    writes = [((d, slot), sessions(shifted[i - 1])[slot] if i > 0 else None)
              for i, d in enumerate(shifted) for slot in slots]
    if data.get("dry_run"):
        after = {d: sessions(d) for d in span}
        for (d, slot), sess in writes:
            after[d][slot] = sess
        return jsonify({"start": span[0], "overflow": overflow, "skip": skip, "candidates": candidates,
                        "days": [{"date": d, "day": days[d]["day"], **after[d]} for d in span]})
    return writes


@workout_schedule_bp.route("/api/planning_change", methods=["POST"])
def api_planning_change():
    """Modifie le planning effectif. Réponse = semaine effective relue (jamais optimiste).

    {action: "set", date, slot, session|null, scope}
    {action: "swap", a: {date, slot}, b: {date, slot}, scope}
    {action: "move", from: {date, slot}, to: {date, slot}, scope}   (origine → repos)
    {action: "restore", date}        (les 2 créneaux reviennent au planning hebdo)
    {action: "restore_week"}         (aujourd'hui → dimanche reviennent au planning hebdo)
    {action: "shift_week", skip?: date, dry_run?: bool}
        Décale d'un jour, CETTE semaine seulement, chaque jour restant (aujourd'hui, ou
        demain si aujourd'hui a déjà des séries) : le jour de départ devient repos. Si
        dimanche a une séance (débordement), `skip` = jour dont la séance est sautée : seuls
        les jours avant lui glissent, ceux après restent en place. dry_run = aperçu, rien
        n'est écrit. restore_week l'annule.
    scope "week" = changements datés ; "always" = planning hebdomadaire (et efface les
    changements datés des créneaux touchés). Dates passées ou hors fenêtre : refusées.
    Créneau d'aujourd'hui déjà entamé (séries enregistrées) : refusé (409).
    Écriture atomique : tout ou rien (un seul appel apply_planning_rows).
    """
    import db as _db
    from datetime import datetime, timedelta
    from planner import (load_program, planning_window, get_today_date, effective_days,
                         weekday_key, PLANNING_SLOTS)
    data = request.get_json() or {}
    action = data.get("action")
    scope = data.get("scope", "week")
    if scope not in ("week", "always"):
        return jsonify({"error": "scope invalide (week | always)"}), 400
    today = get_today_date()
    start, end = planning_window(today)
    program = load_program()
    if not program:
        return jsonify({"error": "Aucun programme actif"}), 409

    def check_date(date):
        try:
            if datetime.strptime(date or "", "%Y-%m-%d").strftime("%Y-%m-%d") != date:
                raise ValueError
        except ValueError:
            return jsonify({"error": f"date invalide : {date!r}"}), 400
        if date < today:
            return jsonify({"error": f"{date} est passée : non modifiable"}), 409
        if date > end:
            return jsonify({"error": f"{date} hors de la fenêtre modifiable (jusqu'au {end})"}), 400
        return None

    def ref(obj):
        obj = obj or {}
        err = check_date(obj.get("date"))
        if err:
            return None, err
        if obj.get("slot") not in PLANNING_SLOTS:
            return None, (jsonify({"error": "slot invalide (morning | evening)"}), 400)
        return (obj["date"], obj["slot"]), None

    try:
        days = {d["date"]: d for d in effective_days(start, end, program)}
    except Exception as e:
        logger.warning("planning_change: planning illisible: %s", e)
        return jsonify({"error": "Planning illisible — rien n'a été modifié"}), 503

    def effective(r):
        return days[r[0]][r[1]]["session"]

    clears: list = []
    if action == "set":
        r, err = ref(data)
        if err:
            return err
        session = data.get("session")
        if session is not None and session not in program:
            return jsonify({"error": f"Séance inconnue dans le programme actif : {session!r}"}), 400
        writes = [(r, session)]
    elif action in ("swap", "move"):
        a, err = ref(data.get("a") if action == "swap" else data.get("from"))
        if err:
            return err
        b, err = ref(data.get("b") if action == "swap" else data.get("to"))
        if err:
            return err
        if a == b:
            return jsonify({"error": "Les deux créneaux sont identiques"}), 400
        writes = ([(a, effective(b)), (b, effective(a))] if action == "swap"
                  else [(b, effective(a)), (a, None)])
    elif action in ("restore", "restore_week"):
        if action == "restore":
            err = check_date(data.get("date"))
            if err:
                return err
            clears = [data["date"]]
        else:
            sunday = (datetime.strptime(start, "%Y-%m-%d") + timedelta(days=6)).strftime("%Y-%m-%d")
            d = datetime.strptime(today, "%Y-%m-%d")
            while d.strftime("%Y-%m-%d") <= sunday:
                clears.append(d.strftime("%Y-%m-%d"))
                d += timedelta(days=1)
        writes = []
    elif action == "shift_week":
        scope = "week"   # toujours « cette semaine seulement »
        result = _shift_week(data, days, today, start, PLANNING_SLOTS, _db)
        if not isinstance(result, list):
            return result          # aperçu (dry_run) ou refus explicite
        writes = result
    else:
        return jsonify({"error": "action inconnue"}), 400

    # Lignes à écrire, appliquées en UN appel atomique (fonction SQL apply_planning_rows).
    restore_refs = [(d, slot) for d in clears for slot in PLANNING_SLOTS]
    if scope == "week":
        changes = [{"date": d, "slot": slot, "session": sess} for (d, slot), sess in writes
                   if sess != days[d][slot]["planned"]]
        clear = [{"date": d, "slot": slot} for (d, slot), sess in writes
                 if sess == days[d][slot]["planned"]]
        weekly = []
    else:
        changes = []
        weekly = [{"day": weekday_key(d), "slot": slot, "session": sess} for (d, slot), sess in writes]
        clear = [{"date": d, "slot": slot} for (d, slot), _ in writes]
    clear += [{"date": d, "slot": slot} for d, slot in restore_refs]

    # Garde : un créneau d'aujourd'hui déjà entamé (séries enregistrées) ne change plus de séance.
    touched_today = {slot for (d, slot), sess in writes if d == today and sess != effective((d, slot))}
    touched_today |= {slot for d, slot in restore_refs if d == today and days[d][slot]["modified"]}
    for slot in sorted(touched_today):
        try:
            started = _db.slot_has_logged_sets(today, slot)
        except Exception as e:
            logger.warning("planning_change: séries du jour illisibles: %s", e)
            return jsonify({"error": "Séries du jour illisibles — rien n'a été modifié"}), 503
        if started:
            moment = "du matin" if slot == "morning" else "du soir"
            return jsonify({"error": f"La séance {moment} d'aujourd'hui a déjà des séries enregistrées : "
                                     "elle ne peut plus être changée."}), 409

    if not _db.apply_planning_rows(changes, weekly, clear):
        return jsonify({"error": "Planning non enregistré — rien n'a été modifié"}), 500
    return jsonify(_effective_week_payload(program, start, end))


@workout_schedule_bp.route("/api/progression_suggestions")
def api_progression_suggestions():
    import smart_progression as sp
    import db
    from progression_contract import validate_context
    from planner import load_program, get_day_plan
    from utils import get_mesocycle_info
    context = dict(session_date=request.args.get("date"),
                   session_type=request.args.get("session_type"),
                   session_name=request.args.get("session_name"))
    try:
        validate_context(context)
    except ValueError as error:
        return jsonify(error=str(error)), 400
    try:
        program_id = db.get_active_program_id(strict=True)
        if not program_id:
            raise RuntimeError("Active programme unavailable")
        exercises = list(get_day_plan(context["session_date"], load_program())[context["session_type"]])
        suggestions = sp.generate_suggestions(
            context["session_date"], context["session_type"], context["session_name"],
            exercises, (get_mesocycle_info() or {}).get("phase"), strict=True)  # pas de cycle → phase None (seuils par défaut)
        if program_id != db.get_active_program_id(strict=True):
            return jsonify(error="Programme modifié pendant le chargement"), 409
        return jsonify(suggestions=suggestions)
    except Exception:
        logger.exception("Progression suggestions unavailable")
        return jsonify(error="Suggestions temporairement indisponibles"), 503


@workout_schedule_bp.route("/api/apply_progression", methods=["POST"])
def api_apply_progression():
    # Auth remains the app-wide before_request policy, like the workout routes.
    from progression_contract import validate_apply
    import smart_progression as sp
    import db
    payload = request.get_json(silent=True)
    try:
        validate_apply(payload)
    except ValueError as error:
        return jsonify(success=False, error=str(error)), 400
    try:
        if payload["program_id"] != db.get_active_program_id(strict=True):
            return jsonify(success=False, error="Programme modifié"), 409
        result = sp.apply_suggestion(payload["exercise_name"], payload.get("suggested_weight"),
                                     payload.get("suggested_scheme"), context=payload)
        return jsonify(result), result.get("status", 200 if result.get("success") else 500)
    except Exception:
        logger.exception("Progression transaction failed")
        return jsonify(success=False, error="Progression non confirmée"), 503

@workout_schedule_bp.route("/api/move_planned_exercise", methods=["POST"])
def api_move_planned_exercise():
    """Déplacer un exercice planifié entre séances matin/soir/bonus pour une date.

    Garde-fou zéro-modif-historique : refuse (409) si un exercise_log existe
    pour (date, exercise_id) — la ligne log garde toujours son session_id.

    `from_session_type` est déterminé PAR LE BACKEND (schedule + override
    actuel), l'iOS ne peut pas mentir sur l'origine. Bonus n'est jamais au
    schedule — un exo n'y arrive que via override, current_slot le lit depuis
    override_effective_slot_by_name (bidir matin↔soir↔bonus supporté).

    Étape 4 : un override to='bonus' NE matérialise PAS la session bonus DB
    (doctrine override=intention, session=matérialisation au 1er log ou via CTA
    create_bonus_session). get_day_plan expose la clé 'bonus' même sans row DB.

    Idempotent via UPSERT sur UNIQUE(date, exercise_id). Re-déplacer au même
    endroit = 400 no_op. Bouger un exo déjà déplacé (matin→soir puis
    soir→matin) = update in place, pas doublon.

    Body   : {"date": "YYYY-MM-DD" (opt, défaut today MTL),
              "exercise_id": "uuid",
              "to_session_type": "morning" | "evening" | "bonus"}
    Retour : 200 {"override": {...}, "created": bool}
             400 {"error": "..."} params invalides / exo non planifié / no_op
             409 {"error": "exercise_already_logged"} si un log existe

    Limitation v1 : opère sur TODAY (get_today/get_today_evening = MTL
    courant). Support date arbitraire = ticket futur (helper
    get_schedule_for_date).
    """
    import db as _db
    from planner import get_today, get_today_evening, load_program
    from blocks import get_strength_exercises
    from utils import _today_mtl

    data = request.get_json(silent=True) or {}
    date = data.get("date") or _today_mtl()
    exercise_id = data.get("exercise_id")
    to_slot = (data.get("to_session_type") or "").strip().lower()

    if not exercise_id or to_slot not in ("morning", "evening", "bonus"):
        return jsonify({
            "error": "bad_request",
            "detail": "exercise_id + to_session_type in {morning,evening,bonus} required",
        }), 400

    # Garde-fou zéro-modif-historique (avant toute écriture).
    if _db.exercise_has_log_on(date, exercise_id):
        return jsonify({
            "error": "exercise_already_logged",
            "detail": "un exo loggé ne peut pas être déplacé",
        }), 409

    # Résolution nom de l'exo (les overrides et le schedule sont keyés par name côté plan).
    try:
        r = _db._client.table("exercises").select("name").eq("id", exercise_id).single().execute()
        exo_name = (r.data or {}).get("name")
    except Exception:
        exo_name = None
    if not exo_name:
        return jsonify({"error": "exercise_not_found"}), 400

    # Résolution du slot actuel (source de vérité pour from) : schedule modulé
    # par les overrides existants — un exo déjà déplacé matin→soir a maintenant
    # sa source effective = soir.
    full_program = load_program()
    morning_name = get_today()
    evening_name = get_today_evening()
    morning_exos = set(get_strength_exercises(full_program.get(morning_name, {})).keys()) if morning_name else set()
    evening_exos = set(get_strength_exercises(full_program.get(evening_name, {})).keys()) if evening_name else set()

    existing_overrides = _db.get_session_plan_overrides(date)
    override_effective_slot_by_name: dict = {}
    ov_ex_ids = [o["exercise_id"] for o in existing_overrides]
    if ov_ex_ids:
        try:
            resp = _db._client.table("exercises").select("id,name").in_("id", ov_ex_ids).execute()
            id_to_name_ov = {e["id"]: e["name"] for e in (resp.data or [])}
            for o in existing_overrides:
                nm = id_to_name_ov.get(o["exercise_id"])
                if nm:
                    override_effective_slot_by_name[nm] = o["to_session_type"]
        except Exception:
            pass

    current_slot = override_effective_slot_by_name.get(exo_name)
    if current_slot is None:
        if exo_name in morning_exos:
            current_slot = "morning"
        elif exo_name in evening_exos:
            current_slot = "evening"
        else:
            return jsonify({
                "error": "exercise_not_planned",
                "detail": f"'{exo_name}' n'est pas planifié le {date}",
            }), 400

    if current_slot == to_slot:
        return jsonify({
            "error": "no_op",
            "detail": f"'{exo_name}' est déjà dans {to_slot}",
        }), 400

    row = _db.upsert_session_plan_override(date, exercise_id, current_slot, to_slot)
    if not row:
        return jsonify({"error": "upsert_failed"}), 500
    return jsonify({"override": row, "created": True})


@workout_schedule_bp.route("/api/clear_plan_overrides", methods=["POST"])
def api_clear_plan_overrides():
    """Bulk DELETE tous les overrides pour une date.

    Backend du bouton « Tout ramener » iOS (WorkoutActiveView L1301) — annule
    tous les déplacements matin↔soir du jour d'un coup. AUCUN garde-fou de log
    (contrairement à move) : la doctrine zéro-modif-historique concerne les
    exercise_logs, pas les overrides — un override sur exo loggé n'a plus
    d'effet fonctionnel (l'exo est fixé par son session_id), le supprimer
    est safe.

    Body   : {"date": "YYYY-MM-DD"}  (opt, défaut today MTL)
    Retour : 200 {"deleted": N}
    """
    import db as _db
    from utils import _today_mtl

    data = request.get_json(silent=True) or {}
    date = data.get("date") or _today_mtl()
    n = _db.clear_session_plan_overrides(date)
    return jsonify({"deleted": n})
