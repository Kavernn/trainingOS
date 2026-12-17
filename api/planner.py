from __future__ import annotations
import logging

from datetime import datetime
from typing import Dict, List
from blocks import make_strength_block, get_strength_exercises, sorted_blocks
from progression import suggest_next_weight

logger = logging.getLogger("trainingos.planner")


# ---------------------------------------------------------------------------
# Migration
# ---------------------------------------------------------------------------

def _migrate_session(data) -> dict:
    """Convert a legacy flat {exercise: scheme} session to the block format.

    Already-migrated sessions (containing "blocks") are returned unchanged.
    """
    if isinstance(data, dict) and "blocks" in data:
        return data
    if isinstance(data, dict):
        return {"blocks": [make_strength_block(data, order=0)]}
    return {"blocks": []}


# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------

def load_program() -> dict:
    """Load the program from relational tables (source of truth).

    Returns {} if Supabase is unavailable — never falls back to hardcoded data.
    """
    import db as _db
    program_id = _db.get_active_program_id()
    if not program_id:
        # Sans programme actif : aucun programme (jamais l'union de tous les programmes).
        logger.warning("load_program: aucun programme actif")
        return {}
    program = _db.get_full_program(program_id=program_id)

    if program is None:
        logger.error("load_program: Supabase unavailable — returning empty program")
        return {}

    return program


def save_program(program: dict):
    """Persist program to relational tables (source of truth)."""
    import db as _db
    _db.save_full_program(program)


# ---------------------------------------------------------------------------
# Timezone helpers (Montreal / Eastern)
# ---------------------------------------------------------------------------

def _eastern_offset_hours(utc_dt: datetime) -> int:
    """Return -4 (EDT) or -5 (EST) based on Canadian Eastern DST rules."""
    from datetime import timedelta as td

    def nth_sunday(year: int, month: int, n: int) -> datetime:
        first = datetime(year, month, 1)
        days_to_sunday = (6 - first.weekday()) % 7
        return first + td(days=days_to_sunday + 7 * (n - 1))

    y = utc_dt.year
    from datetime import timezone
    utc = timezone.utc
    dst_start = nth_sunday(y, 3,  2).replace(hour=7,  tzinfo=utc)
    dst_end   = nth_sunday(y, 11, 1).replace(hour=6,  tzinfo=utc)
    return -4 if dst_start <= utc_dt < dst_end else -5


def _montreal_now() -> datetime:
    try:
        from zoneinfo import ZoneInfo
        return datetime.now(ZoneInfo("America/Montreal"))
    except Exception:
        pass
    try:
        import pytz
        return datetime.now(pytz.timezone("America/Montreal"))
    except Exception:
        pass
    from datetime import timezone, timedelta
    utc_now = datetime.now(timezone.utc)
    offset  = _eastern_offset_hours(utc_now)
    return utc_now.astimezone(timezone(timedelta(hours=offset)))


# ---------------------------------------------------------------------------
# Planning effectif (lot 1) : planning hebdomadaire + changements datés
# ---------------------------------------------------------------------------

WEEKDAY_KEYS = ("Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim")
PLANNING_SLOTS = ("morning", "evening")
# Fenêtre des changements datés : semaine courante + suivante (lun → dim+7).
# Hors fenêtre aucun changement n'est accepté, donc le planning hebdo y est exact.
PLANNING_WINDOW_DAYS = 14


def weekday_key(date: str) -> str:
    return WEEKDAY_KEYS[datetime.strptime(date, "%Y-%m-%d").weekday()]


def planning_window(today: str | None = None) -> tuple[str, str]:
    """(lundi de la semaine de `today`, lundi + 13 jours), ISO."""
    from datetime import timedelta
    d = datetime.strptime(today or get_today_date(), "%Y-%m-%d")
    start = d - timedelta(days=d.weekday())
    return start.strftime("%Y-%m-%d"), (start + timedelta(days=PLANNING_WINDOW_DAYS - 1)).strftime("%Y-%m-%d")


def effective_days(start: str, end: str, program: dict | None = None, *,
                   weekly: dict | None = None, evening_weekly: dict | None = None,
                   program_id: str | None = None) -> list[dict]:
    """SEULE résolution de « quelle séance tel jour » (programme actif).

    Par jour et par créneau : {"session", "planned", "modified"} où `session` =
    changement daté s'il existe (None = repos), sinon planning hebdomadaire ;
    `planned` = séance du planning hebdomadaire ; `modified` = session ≠ planned.
    Une séance absente de `program` n'est jamais exécutable (→ None).
    Une erreur de lecture des changements remonte (jamais « pas de changement » inventé).
    `weekly` / `evening_weekly` / `program_id` : déjà lus par l'appelant (évite une relecture).
    """
    import db as _db
    from datetime import timedelta
    if weekly is None:
        weekly = _db.get_relational_week_schedule() or {}
    if evening_weekly is None:
        evening_weekly = _db.get_evening_week_schedule() or {}
    changes = _db.get_planning_changes(start, end, program_id=program_id)

    def valid(name):
        if not name or name == "Repos":
            return None
        return name if program is None or name in program else None

    days = []
    d = datetime.strptime(start, "%Y-%m-%d")
    last = datetime.strptime(end, "%Y-%m-%d")
    while d <= last:
        iso = d.strftime("%Y-%m-%d")
        day = WEEKDAY_KEYS[d.weekday()]
        entry = {"date": iso, "day": day}
        for slot, source in (("morning", weekly), ("evening", evening_weekly)):
            planned = valid(source.get(day))
            dated = changes.get(iso, {})
            session = valid(dated[slot]) if slot in dated else planned
            entry[slot] = {"session": session, "planned": planned, "modified": session != planned}
        days.append(entry)
        d += timedelta(days=1)
    return days


def resolve_day(date: str, program: dict | None = None) -> dict:
    return effective_days(date, date, program)[0]


def sessions_for_date(date: str, program: dict | None = None) -> tuple[str, str | None]:
    """(matin ou "Repos", soir ou None) du planning effectif — via effective_days."""
    day = resolve_day(date, program)
    return day["morning"]["session"] or "Repos", day["evening"]["session"]


def program_session_type(name: str, program: dict) -> str | None:
    """Type d'une séance du programme (program_sessions.session_type, migration 120), par nom
    exact puis canonique (« Lundi Push A » ≡ « Push A »). None = séance hors programme.
    Séance du programme sans type → exception (colonne NOT NULL : lecture incomplète)."""
    from session_names import canonical_session_name
    sdef = program.get(name)
    if sdef is None:
        wanted = canonical_session_name(name)
        sdef = next((v for k, v in program.items() if canonical_session_name(k) == wanted), None)
    if sdef is None:
        return None
    session_type = sdef.get("session_type")
    if not session_type:
        raise RuntimeError(f"Type de séance illisible : « {name} »")
    return session_type


# Libellés français des types de séance (affichés tels quels par l'app : Dashboard › Maintenant).
SESSION_TYPE_LABELS = {"heavy": "Lourde", "moderate": "Modérée", "light": "Légère", "recovery": "Récupération"}


def session_type_label(session_type: str | None) -> str | None:
    """Libellé du type ; None si aucun type (repos, hors programme). Type inconnu → exception
    (contrainte CHECK de la migration 120 : une autre valeur est une lecture corrompue)."""
    if session_type is None:
        return None
    return SESSION_TYPE_LABELS[session_type]


def planned_session_type(name: str | None, program: dict | None) -> str | None:
    """Type de la séance prévue (payloads dashboard / séance) ; None si repos ou hors programme."""
    if not name or name == "Repos" or not program:
        return None
    return program_session_type(name, program)


def logged_session_type(name: str, planned: list[str], program: dict) -> str:
    """Type d'une séance LOGGÉE : celui du programme ; hors programme (bonus) → type de la
    séance prévue ce jour-là (matin puis soir), sinon moderate. Une séance loggée n'est
    jamais « récupération » par défaut (décision Vince 2026-12-07) : bonus un jour de
    récupération → moderate. Jamais deviné par le nom."""
    own = program_session_type(name, program)
    if own:
        return own
    planned_type = next((program_session_type(p, program) for p in planned if p), None)
    return planned_type if planned_type and planned_type != "recovery" else "moderate"


def day_kind(date: str, program: dict | None = None) -> dict:
    """SEULE décision « jour d'entraînement ou de repos ».

    Entraînement = séance prévue au planning effectif (matin ≠ Repos ou soir présent)
    OU séance loggée ce jour-là (séance bonus un jour de repos comprise), sauf séance de
    type « recovery » (récupération active = jour de repos ; type choisi par Vince).
    Lecture en échec (programme, planning, séances, type) → exception, rien d'inventé.
    """
    from correlations import _strict_rows
    if program is None:
        program = load_program()
    if not program:
        raise RuntimeError("Programme actif indisponible")
    morning, evening = sessions_for_date(date, program)
    logged = [r.get("session_name") for r in _strict_rows("workout_sessions", "date, session_name", date)
              if str(r.get("date"))[:10] == date]
    planned_morning = None if morning == "Repos" else morning
    planned = [p for p in (planned_morning, evening) if p]
    types = ([program_session_type(p, program) for p in planned]
             + [logged_session_type(n, planned, program) for n in logged if n])
    return {"planned_morning": planned_morning, "planned_evening": evening, "logged": logged,
            "is_training_day": any(t != "recovery" for t in types)}


def get_today() -> str:
    return sessions_for_date(get_today_date())[0]


def get_today_date() -> str:
    return _montreal_now().strftime("%Y-%m-%d")


def get_week_schedule() -> Dict[str, str]:
    import db as _db
    return _db.get_relational_week_schedule() or {}


def get_evening_schedule() -> Dict[str, str]:
    """Return the evening schedule dict {"Lun": "Core", ...} (empty if none configured)."""
    import db as _db
    return _db.get_evening_week_schedule() or {}


def get_today_evening() -> str | None:
    """Return the evening session name for today, or None when the evening
    schedule is empty/Repos (never the morning name)."""
    return sessions_for_date(get_today_date())[1]


# ---------------------------------------------------------------------------
# Weight suggestions
# ---------------------------------------------------------------------------

def get_suggested_weights_for_today(weights: dict, program: dict | None = None, date: str | None = None,
                                     *, exercise_plan: dict | None = None) -> List[dict]:
    from inventory import load_inventory
    if exercise_plan is None:
        if program is None:
            program = load_program()
        today_session = sessions_for_date(date or get_today_date(), program)[0]
        if today_session not in program:
            return []
        exercise_plan = get_strength_exercises(program[today_session])

    inventory = load_inventory() or {}
    exercises = exercise_plan
    result: List[dict] = []
    for exercise in exercises:
        data      = weights.get(exercise, {})
        current   = data.get("current_weight", data.get("weight", 0.0))
        last_reps = data.get("last_reps", "")

        # Derive input_type from inventory (source of truth) with KV fallback
        # Équipement = weight_type (vocabulaire unique, lot 1 équipement 2026-12-17).
        inv_entry  = inventory.get(exercise, {})
        input_type = inv_entry.get("weight_type") or data.get("input_type", "total")

        # Use last logged RPE from history for autoregulation
        last_history = data.get("history", [])
        last_rpe: float | None = None
        if last_history and isinstance(last_history[0], dict):
            rpe_val = last_history[0].get("rpe")
            if rpe_val is not None:
                try:
                    last_rpe = float(rpe_val)
                except (TypeError, ValueError):
                    pass

        scheme = exercises.get(exercise) if isinstance(exercises, dict) else None
        suggested, _ = suggest_next_weight(exercise, current, last_reps, last_rpe, inventory=inventory,
                                           scheme=scheme or inv_entry.get("default_scheme"))
        # Miroir d'affichage de ExerciseCalculator.totalWeight (iOS) : barre droite 45 fixe,
        # trap bar = barre du catalogue, Smith / machine à plaques ×2 sans barre ; landmine = plaques.
        bar = 45.0 if input_type == "barbell" else (float(inv_entry.get("bar_weight") or 0)
                                                    if input_type == "trap_bar" else None)
        if bar is not None and bar > 0:
            side   = (suggested - bar) / 2 if suggested >= bar else 0
            display = f"{side:.1f} par cote (total {suggested:.1f} lbs)"
        elif input_type in ("smith", "plate_machine"):
            display = f"{suggested/2:.1f} par cote (total {suggested:.1f} lbs)"
        elif input_type in ("dumbbell", "cable_double"):
            display = f"{suggested/2:.1f} par haltere"
        else:
            display = f"{suggested:.1f} lbs total"
        result.append({"exercise": exercise, "display": display})
    return result


# ---------------------------------------------------------------------------
# Day plan — étape 3 flow bonus (2026-07-26) — SOURCE UNIQUE
# ---------------------------------------------------------------------------

def get_day_plan(date: str, full_program: dict) -> dict:
    """Retourne {'morning': {...}, 'evening': {...}, 'bonus': {...}} pour la date
    donnée, avec session_plan_overrides appliqués.

    SOURCE UNIQUE consommée par api_seance_data, api_seance_soir_data,
    api_seance_bonus_data, api_dashboard, _get_day_intensity,
    api_progression_suggestions. Un consommateur qui contourne cette fonction
    recrée le trou d'incohérence (récap dit A, dashboard dit B) — cf. décision
    centralisation étape 3.

    Étape 4 : ajout clé 'bonus'. Bonus n'est JAMAIS au schedule — un exo y
    arrive uniquement via override to='bonus'. Le cas from='bonus' (bidir
    bonus→matin/soir) : l'exo n'est pas dans bonus_exos initial (schedule
    ignore bonus), fallback sur morning_exos/evening_exos qui contient l'origine
    schedule de l'exo.

    Ne mute JAMAIS full_program ni le programme template. Un override est
    strictement scopé à SA date (WHERE date = ...).
    """
    import db as _db
    from blocks import get_strength_exercises

    morning_name, evening_name = sessions_for_date(date, full_program)

    morning_exos = dict(get_strength_exercises(full_program.get(morning_name, {}))) if morning_name else {}
    evening_exos = dict(get_strength_exercises(full_program.get(evening_name, {}))) if evening_name else {}
    bonus_exos: dict = {}

    overrides = _db.get_session_plan_overrides(date)
    pushed_to_evening: list[str] = []
    pushed_to_morning: list[str] = []
    pushed_to_bonus: list[str] = []

    if not overrides:
        return {
            "morning": morning_exos,
            "evening": evening_exos,
            "bonus": bonus_exos,
            "pushed_to_evening": [],
            "pushed_to_morning": [],
            "pushed_to_bonus": [],
        }

    # Résolution exercise_id → name : les overrides stockent l'id, le plan
    # est keyé par name. Batch lookup, une seule query. Le nom capturé ici
    # est la MÊME string que celle du plan (même table exercises, même colonne
    # name) — garantit qu'un lecteur iOS comparant par nom (Set<String>) matche.
    ex_ids = list({o.get("exercise_id") for o in overrides if o.get("exercise_id")})
    id_to_name: dict = {}
    if ex_ids:
        try:
            resp = _db._client.table("exercises").select("id,name").in_("id", ex_ids).execute()
            id_to_name = {r["id"]: r["name"] for r in (resp.data or []) if r.get("id") and r.get("name")}
        except Exception as e:
            logger.warning("get_day_plan: exercises lookup failed: %s", e)

    for o in overrides:
        name = id_to_name.get(o.get("exercise_id"))
        if not name:
            continue
        from_slot = o.get("from_session_type")
        to_slot = o.get("to_session_type")
        # Retire l'exo de sa source, préserve son scheme
        scheme = None
        if from_slot == "morning" and name in morning_exos:
            scheme = morning_exos.pop(name)
        elif from_slot == "evening" and name in evening_exos:
            scheme = evening_exos.pop(name)
        elif from_slot == "bonus":
            # Étape 4 — bonus n'est jamais au schedule ; fallback sur schedule matin/soir
            # pour retrouver l'origine de l'exo qui était passé en bonus.
            if name in morning_exos:
                scheme = morning_exos.pop(name)
            elif name in evening_exos:
                scheme = evening_exos.pop(name)
        if scheme is None:
            continue  # exo pas dans la source attendue — override obsolète, on l'ignore
        # Ajoute à la destination + capture pour les listes exposées
        if to_slot == "morning":
            morning_exos[name] = scheme
            pushed_to_morning.append(name)
        elif to_slot == "evening":
            evening_exos[name] = scheme
            pushed_to_evening.append(name)
        elif to_slot == "bonus":
            bonus_exos[name] = scheme
            pushed_to_bonus.append(name)

    return {
        "morning": morning_exos,
        "evening": evening_exos,
        "bonus": bonus_exos,
        "pushed_to_evening": sorted(set(pushed_to_evening)),
        "pushed_to_morning": sorted(set(pushed_to_morning)),
        "pushed_to_bonus": sorted(set(pushed_to_bonus)),
    }
