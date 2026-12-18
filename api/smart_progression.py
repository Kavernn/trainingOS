"""Smart progression engine.

Compares the current session against the previous session of the same type
and generates per-exercise progression suggestions.

Rules by load_profile:
  compound_heavy       → +weight if ≥90% working sets hit top of scheme
  compound_hypertrophy → +weight if ≥90% working sets hit top of scheme
  isolation            → +weight if 100% working sets hit top of scheme
  endurance_strength   → +weight if 100% working sets hit top of scheme (15-20 reps)
  NULL (core/mobility) → no suggestion

Ramping sets: when sets have different weights (progressive warm-up → working sets),
only the sets at the maximum weight are evaluated for hit rate. The suggested_weight
is based on the max weight of the current session.

Weight increments (in lbs) — via unified get_increment matrix (progression.py):
  compound_heavy / compound_hypertrophy → +5 lbs
  isolation / endurance_strength        → +2.5 lbs

Plateau detection: ≥3 consecutive sessions at same max_weight
  → suggest add 1 set (even plateau count) OR deload -10% (odd)

Régression : progression.e1rm_regression (définition unique) — meilleur e1RM de la séance
  < 95 % du meilleur e1RM des 4 séances précédentes du même exercice

Global fatigue: ≥50% of exercises show regression → fatigue_warning on all
"""
from __future__ import annotations

import json
import logging
from typing import Optional

import db
from progression import get_increment, estimate_1rm, regression_advice, REGRESSION_REFERENCE_SESSIONS

logger = logging.getLogger("trainingos.progression")

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _parse_time_scheme(scheme: str) -> tuple[int, int]:
    """Parse '3x60s' → (num_sets=3, target_seconds=60). Returns (0,0) on failure."""
    try:
        parts = scheme.strip().split("x")
        sec_part = (parts[1] if len(parts) > 1 else parts[0]).rstrip("s")
        return int(parts[0]), int(sec_part)
    except Exception:
        return 0, 0


def _time_plateau_count(history: list[dict], target_secs: int) -> int:
    """Count consecutive history entries where all set durations >= target_secs."""
    count = 0
    for entry in history:
        reps_str = entry.get("reps") or ""
        durations = [_to_int(r) for r in reps_str.split(",") if r.strip()]
        if not durations:
            sets = _sets_from_log(entry)
            durations = [_to_int(s.get("reps")) for s in sets]
        if durations and all(d >= target_secs for d in durations):
            count += 1
        else:
            break
    return count


def _suggest_endurance(
    name: str,
    log: dict,
    prev_log: dict,
    info: dict,
    history: list[dict],
) -> Optional[dict]:
    """Progression basée sur la durée pour Plank, Deadhang, etc.

    Règles :
    - Tous les sets >= target → +5s la prochaine session
    - Pas tous atteints → maintenir, objectif = atteindre la cible
    - Plateau >= 3 sessions → +1 set (si < 5 sets) OU +2s
    """
    default_scheme = (info.get("default_scheme") or "")
    target_sets, target_secs = _parse_time_scheme(default_scheme)
    if target_secs == 0:
        return None

    reps_str = log.get("reps") or ""
    cur_durations = [_to_int(r) for r in reps_str.split(",") if r.strip()]
    if not cur_durations:
        sets = _sets_from_log(log)
        cur_durations = [_to_int(s.get("reps")) for s in sets]
    if not cur_durations:
        return None

    all_hit = all(d >= target_secs for d in cur_durations)
    avg_dur = int(sum(cur_durations) / len(cur_durations))
    n_sets  = len(cur_durations)
    plateau = _time_plateau_count(history, target_secs)

    def _fmt(secs: int) -> str:
        return f"{secs // 60}m {secs % 60}s" if secs >= 60 else f"{secs}s"

    if all_hit:
        if plateau >= 3:
            if n_sets < 5:
                new_scheme = f"{n_sets + 1}x{target_secs}s"
                return {
                    "exercise_name":    name,
                    "load_profile":     "endurance",
                    "suggestion_type":  "increase_sets",
                    "current_weight":   0,
                    "suggested_weight": 0,
                    "current_scheme":   default_scheme,
                    "suggested_scheme": new_scheme,
                    "reason":           f"Bloqué {plateau}× — essaie {n_sets + 1} séries × {_fmt(target_secs)}",
                    "fatigue_warning":  False,
                }
            new_secs   = target_secs + 2
            new_scheme = f"{n_sets}x{new_secs}s"
            return {
                "exercise_name":    name,
                "load_profile":     "endurance",
                "suggestion_type":  "increase_weight",
                "current_weight":   0,
                "suggested_weight": 0,
                "current_scheme":   default_scheme,
                "suggested_scheme": new_scheme,
                "reason":           f"Bloqué {plateau}× à {n_sets} séries — target +2s → {_fmt(new_secs)}",
                "fatigue_warning":  False,
            }
        new_secs   = target_secs + 5
        new_scheme = f"{n_sets}x{new_secs}s"
        return {
            "exercise_name":    name,
            "load_profile":     "endurance",
            "suggestion_type":  "increase_weight",
            "current_weight":   0,
            "suggested_weight": 0,
            "current_scheme":   default_scheme,
            "suggested_scheme": new_scheme,
            "reason":           f"Dernière fois : {n_sets}×{_fmt(avg_dur)} — objectif : {n_sets}×{_fmt(new_secs)}",
            "fatigue_warning":  False,
        }

    return {
        "exercise_name":    name,
        "load_profile":     "endurance",
        "suggestion_type":  "maintain",
        "current_weight":   0,
        "suggested_weight": 0,
        "current_scheme":   default_scheme,
        "suggested_scheme": default_scheme,
        "reason":           (
            f"Dernière fois : {n_sets}×{_fmt(avg_dur)} (target {_fmt(target_secs)})"
            f" — objectif : {n_sets}×{_fmt(target_secs)}"
        ),
        "fatigue_warning":  False,
    }


def _parse_scheme(scheme: str) -> tuple[int, int]:
    """Parse '3x8-12' → (num_sets=3, top_reps=12). Returns (0,0) on failure."""
    try:
        parts = scheme.strip().split("x")
        rep_part = parts[1] if len(parts) > 1 else parts[0]
        top = int(rep_part.split("-")[1]) if "-" in rep_part else int(rep_part)
        return int(parts[0]), top
    except Exception:
        logger.warning("_parse_scheme: malformed scheme %r — skipping progression", scheme)
        return 0, 0


def _parse_scheme_full(scheme: str) -> tuple[int, int, int]:
    """Parse '3x8-12' → (num_sets=3, rep_min=8, top_reps=12). Returns (0,0,0) on failure."""
    try:
        parts = scheme.strip().split("x")
        rep_part = parts[1] if len(parts) > 1 else parts[0]
        if "-" in rep_part:
            lo, hi = rep_part.split("-")
            return int(parts[0]), int(lo), int(hi)
        val = int(rep_part)
        return int(parts[0]), val, val
    except Exception:
        logger.warning("_parse_scheme_full: malformed scheme %r", scheme)
        return 0, 0, 0


def _to_int(v) -> int:
    try:
        return int(v)
    except (TypeError, ValueError):
        logger.debug("_to_int: cannot convert %r to int — returning 0", v)
        return 0


def _sets_from_log(log: dict) -> list[dict]:
    """Return parsed sets_json; fall back to synthetic single-set from weight/reps."""
    sets = log.get("sets_json") or []
    if isinstance(sets, str):
        try:
            sets = json.loads(sets)
        except Exception:
            sets = []
    if not sets and log.get("weight") is not None:
        sets = [{"weight": log["weight"], "reps": _to_int(log.get("reps", "0"))}]
    return sets


def _working_sets(sets: list[dict]) -> list[dict]:
    """
    For ramping-set sessions (progressive warm-up to working weight), return only
    the sets performed at the maximum weight (the true working sets).
    For flat-load sessions (all same weight), return all sets.
    """
    if not sets:
        return []
    weights = [s.get("weight") or 0 for s in sets]
    max_w = max(weights)
    if len(set(weights)) > 1:
        return [s for s in sets if (s.get("weight") or 0) == max_w]
    return sets


def _max_weight(sets: list[dict]) -> Optional[float]:
    """Return the maximum weight across all sets."""
    if not sets:
        return None
    vals = [s.get("weight") or 0 for s in sets]
    return max(vals) if vals else None


def _best_e1rm(log: dict) -> Optional[float]:
    """Meilleur e1RM de la séance : max sur les séries (CONVENTIONS §3), estimate_1rm canonique.
    Accepte sets_json (logs de séance) ou sets (historique). Aucune série chargée → None."""
    raw = log.get("sets_json") or log.get("sets")
    sets = _sets_from_log({"sets_json": raw}) if raw else [{"weight": log.get("weight"), "reps": log.get("reps")}]
    vals = []
    for st in sets:
        try:
            w = float(st.get("weight") or 0)
        except (TypeError, ValueError):
            continue
        if w > 0:
            vals.append(estimate_1rm(w, str(st.get("reps") or "")))
    return max((v for v in vals if v), default=None)


def _hit_rate(sets: list[dict], top_reps: int) -> float:
    """Fraction of sets where reps >= top_reps."""
    if not sets:
        return 0.0
    return sum(1 for s in sets if _to_int(s.get("reps")) >= top_reps) / len(sets)


def _increment_for_profile(load_profile: str, category: str, equipment_type: str | None = None) -> float:
    """Weight increment in lbs via the unified get_increment matrix.

    Délègue à progression.get_increment — source unique de vérité.
    category conservé en signature pour compatibilité des callers existants.
    """
    return get_increment("", load_profile=load_profile, equipment_type=equipment_type)


def _increment_for_category(category: str) -> float:
    """Shim de compatibilité tests — mappe category → load_profile → get_increment."""
    lp_map = {"push": "compound_hypertrophy", "pull": "compound_hypertrophy",
               "legs": "compound_heavy", "core": None}
    lp = lp_map.get(category.lower())
    return get_increment("", load_profile=lp)


def _plateau_count(history: list[dict], max_weight: float) -> int:
    """Count consecutive recent sessions at same max_weight (newest first)."""
    count = 0
    for entry in history:
        entry_sets = _sets_from_log(entry) if "sets_json" in entry else []
        entry_w = _max_weight(entry_sets) or entry.get("weight")
        if entry_w == max_weight:
            count += 1
        else:
            break
    return count


# ---------------------------------------------------------------------------
# Core — per-exercise helper
# ---------------------------------------------------------------------------

def _suggest_for_exercise(
    name: str,
    log: dict,
    prev_log: dict,
    info: dict,
    history: list[dict],
    phase: Optional[str] = None,
    reference: Optional[list[dict]] = None,
) -> Optional[dict]:
    """
    Run the full progression logic for a single exercise.
    `log` and `prev_log` are exercise_log rows (weight, reps, sets_json).
    `history` is the full recent history used for plateau detection.
    `reference` = séances précédentes (la plus récente d'abord, séance courante exclue ; 5 pour
    juger aussi la séance d'avant) : base de la régression e1RM. Absent → [prev_log].
    Returns a suggestion dict, or None when no suggestion can be made
    (e.g. no load_profile, no valid scheme).
    """
    from deload import effective_load_profile
    load_profile   = effective_load_profile(name, info.get("load_profile"))
    category       = (info.get("category") or "").lower()
    default_scheme = (info.get("default_scheme") or "")

    if not load_profile:
        return None

    if load_profile == "endurance":
        return _suggest_endurance(name, log, prev_log, info, history)

    all_sets  = _sets_from_log(log)
    working   = _working_sets(all_sets)
    cur_max_w = _max_weight(all_sets)

    # Régression — définition unique (progression.e1rm_regression). Monter la charge en
    # redescendant dans la fourchette, ou monter les reps à charge égale, fait monter l'e1RM :
    # jamais une régression.
    # Fenêtre de 60 jours (progression.e1rm_regression) : chaque séance porte sa date ; sans date → non jugée.
    # Instantané (127) : un log d'un autre mode / équipement n'est jamais une référence.
    # Lot 2 : la variante remplace l'instantané (le weight_type d'avant le 2026-12-17 n'est pas fiable) ;
    # les références sont déjà filtrées sur la variante du log (_suggest_for_session).
    adv = regression_advice([(str(r.get("date") or "")[:10], _best_e1rm(r))
                             for r in [log, *(reference if reference is not None else [prev_log])]], cur_max_w)
    rir = log.get("rir")
    # RIR élevé = réduction intentionnelle (technique, ROM, déload auto-géré) → pas de régression
    if adv is not None and not (rir is not None and float(rir) >= 3):
        return {
            "exercise_name":   name,
            "load_profile":    load_profile,
            "suggestion_type": "regression",
            "current_weight":  cur_max_w,
            "suggested_weight": adv["weight"],
            "current_scheme":  default_scheme,
            "suggested_scheme": None,
            "reason":          adv["reason"],
            "fatigue_warning": False,
        }

    if not default_scheme:
        return None

    target_sets, rep_min, top_reps = _parse_scheme_full(default_scheme)
    if top_reps == 0:
        return None

    # Seuils de hit rate — ajustés par phase si périodisation activée (opt-in)
    if phase:
        from utils import get_phase_params
        params = get_phase_params(phase)
        threshold = (
            params["hit_rate_isolation"]
            if load_profile in ("isolation", "endurance_strength")
            else params["hit_rate_compound"]
        )
    else:
        threshold = 1.0 if load_profile in ("isolation", "endurance_strength") else 0.9
    hit       = _hit_rate(working, top_reps)
    plateau   = _plateau_count(history, cur_max_w) if cur_max_w else 0

    def _w_str(w: float) -> str:
        return str(int(w)) if w == int(w) else str(w)

    if hit >= threshold and cur_max_w is not None:
        if plateau >= 3:
            can_add_set = target_sets < 4
            cycle_pos   = (plateau - 3) % 4
            if cycle_pos < 2 and can_add_set:
                new_scheme = (
                    f"{target_sets + 1}x{default_scheme.split('x')[1]}"
                    if "x" in default_scheme else default_scheme
                )
                return {
                    "exercise_name":   name,
                    "load_profile":    load_profile,
                    "suggestion_type": "increase_sets",
                    "current_weight":  cur_max_w,
                    "suggested_weight": cur_max_w,
                    "current_scheme":  default_scheme,
                    "suggested_scheme": new_scheme,
                    "reason":          f"Bloqué {plateau}× — essaie {target_sets + 1} séries",
                    "fatigue_warning": False,
                }
            else:
                deload_w = round(cur_max_w * 0.9 / 2.5) * 2.5
                reason   = (
                    f"Bloqué {plateau}× à 4 séries — décharge -10%"
                    if not can_add_set else
                    f"Bloqué {plateau}× — décharge -10%"
                )
                return {
                    "exercise_name":   name,
                    "load_profile":    load_profile,
                    "suggestion_type": "deload",
                    "current_weight":  cur_max_w,
                    "suggested_weight": deload_w,
                    "current_scheme":  default_scheme,
                    "suggested_scheme": default_scheme,
                    "reason":          reason,
                    "fatigue_warning": False,
                }
        else:
            increment = _increment_for_profile(load_profile, category, info.get("type"))
            new_w     = cur_max_w + increment
            reason    = (
                f"Dernière fois : {target_sets}×{top_reps} à {_w_str(cur_max_w)} lbs"
                f" — rep max atteint — monte à {_w_str(new_w)} lbs, objectif {rep_min}"
            )
            return {
                "exercise_name":   name,
                "load_profile":    load_profile,
                "suggestion_type": "increase_weight",
                "current_weight":  cur_max_w,
                "suggested_weight": new_w,
                "current_scheme":  default_scheme,
                "suggested_scheme": default_scheme,
                "reason":          reason,
                "fatigue_warning": False,
            }
    else:
        # Prospective rep target — always show, regardless of previous session reps.
        # Gives the user a concrete "+1 rep" target before they start the set.
        if cur_max_w is not None and working:
            last_reps_list = [_to_int(s.get("reps")) for s in working]
            valid_reps = [r for r in last_reps_list if r > 0]
            if valid_reps:
                avg_last   = sum(valid_reps) / len(valid_reps)
                next_r     = min(int(avg_last) + 1, top_reps)
                n          = len(valid_reps)
                return {
                    "exercise_name":   name,
                    "load_profile":    load_profile,
                    "suggestion_type": "rep_progress",
                    "current_weight":  cur_max_w,
                    "suggested_weight": cur_max_w,
                    "current_scheme":  default_scheme,
                    "suggested_scheme": default_scheme,
                    "reason":          (
                        f"Dernière fois : {n}×{int(avg_last)} à {_w_str(cur_max_w)} lbs"
                        f" — objectif : {n}×{next_r} minimum"
                    ),
                    "fatigue_warning": False,
                }
        return {
            "exercise_name":   name,
            "load_profile":    load_profile,
            "suggestion_type": "maintain",
            "current_weight":  cur_max_w,
            "suggested_weight": cur_max_w,
            "current_scheme":  default_scheme,
            "suggested_scheme": default_scheme,
            "reason":          f"Objectif : {default_scheme}. Continue à ce poids.",
            "fatigue_warning": False,
        }


def _session_schemes(program_id, session_name: str, *, strict: bool = False) -> dict:
    """{exercice: scheme} de LA SÉANCE (program_block_exercises) — la progression raisonne
    sur ce scheme, jamais sur le défaut de bibliothèque (build 3, migration 112)."""
    from blocks import get_strength_exercises
    program = db.get_full_program(program_id, strict=strict) if program_id else None
    if program is None:
        if strict:
            raise RuntimeError("Session schemes unavailable")
        return {}
    return get_strength_exercises(program.get(session_name) or {})


def _with_session_scheme(info: dict, scheme) -> dict:
    # _suggest_for_exercise lit la clé historique « default_scheme » : on y place le scheme
    # de la séance. Absent (exercice hors programme) → "" → aucune suggestion de scheme.
    return {**info, "default_scheme": scheme or ""}


def generate_exercise_suggestions_bulk(
    exercise_names: list[str],
    weights_cache: dict,
    exercise_info_cache: dict,
    session_schemes: dict,
) -> dict:
    """
    Suggestions from pre-loaded data; scheme = prescription of THIS session (session_schemes).

    Args:
        exercise_names:     list of exercise names to evaluate
        weights_cache:      output of load_weights() — {name: {history: [...]}}
        exercise_info_cache: output of db.get_exercises_info_bulk() — {name: {load_profile, ...}}

    Returns {exercise_name: suggestion_dict} — only actionable (non-maintain) suggestions.
    Uses zero additional DB queries.
    """
    results = {}
    for ex_name in exercise_names:
        info = exercise_info_cache.get(ex_name)
        if not info or not info.get("load_profile"):
            continue
        # Équipement du catalogue seulement (lot 3.1) : la suggestion devient le poids proposé.
        from progression import curve_entries
        history_entries = curve_entries((weights_cache.get(ex_name) or {}).get("history"))
        if len(history_entries) < 2:
            continue
        # Translate 'sets' key → 'sets_json' expected by _suggest_for_exercise
        logs = [{**h, "sets_json": h.get("sets")} for h in history_entries]
        # Lot 2 : régression jugée seulement contre la variante du dernier log, s'il compte.
        from progression import same_variant
        ref_variant = logs[0].get("variant") if logs[0].get("counts") else None
        s = _suggest_for_exercise(ex_name, logs[0], logs[1],
                                  _with_session_scheme(info, session_schemes.get(ex_name)), logs,
                                  reference=same_variant(logs[1:], ref_variant)[:1 + REGRESSION_REFERENCE_SESSIONS])
        if s and s.get("suggestion_type") != "maintain":
            results[ex_name] = s
    return results


# ---------------------------------------------------------------------------
# Core — session-level
# ---------------------------------------------------------------------------

def generate_suggestions(
    session_date: str,
    session_type: str,
    session_name: str = "",
    session_exercises: Optional[list] = None,
    phase: Optional[str] = None,
    *, strict: bool = False,
) -> list[dict]:
    """
    Return suggestion dicts for each exercise in the current session.

    Lookup priority (same-workout matching):
      1. By session_name  (e.g. "Pull A") — accurate for post-migration sessions
      2. By exercise overlap — handles pre-migration sessions with session_name=NULL
      3. By session_type only — last-resort fallback

    session_exercises: list of exercise names in the current program session,
        used for exercise-based matching when session_name lookup fails.

    Dict shape:
      {
        "exercise_name":  str,
        "load_profile":   str | None,
        "suggestion_type": "increase_weight" | "increase_sets" | "deload"
                          | "maintain" | "regression",
        "current_weight":  float | None,
        "suggested_weight": float | None,
        "current_scheme":  str | None,
        "suggested_scheme": str | None,
        "reason":          str,
        "fatigue_warning": bool,
      }
    """
    if session_type not in ("morning", "evening", "bonus"):
        return []

    exercises = session_exercises or []
    program_id = db.get_active_program_id(strict=True) if strict else None
    read_options = {"strict": True} if strict else {}

    def _find_session(ref: str) -> Optional[dict]:
        """Find the most recent matching session strictly before ref."""
        if strict:
            return db.get_progression_session(ref, session_type, session_name, exercises, previous=True, program_id=program_id)
        if session_name:
            s = db.get_previous_session_by_name(ref, session_name)
            if s:
                return s
        if exercises:
            s = db.get_previous_session_by_exercises(ref, session_type, exercises)
            if s:
                return s
        return db.get_previous_session_of_type(ref, session_type)

    current_session = (db.get_progression_session(session_date, session_type, session_name, exercises, program_id=program_id)
                       if strict else db.get_workout_session_by_type(session_date, session_type))

    # Pre-session mode: session not yet logged.
    pre_session_mode = False
    if not current_session:
        current_session = _find_session(session_date)
        if not current_session:
            return []
        pre_session_mode = True

    # In pre-session mode use the found session's date as cutoff to find the
    # session *before* it.  In post-session mode use today's date.
    ref_date = current_session["date"] if pre_session_mode else session_date

    prev_session = _find_session(ref_date)
    if not prev_session:
        return []

    current_logs = db.get_exercise_logs_for_session_with_names(current_session["id"], **read_options)
    prev_logs_raw = db.get_exercise_logs_for_session_with_names(prev_session["id"], **read_options)

    # Progression remains exercise-level. Ambiguous repeated occurrences are
    # excluded rather than selecting an arbitrary performance or applying twice.
    def unambiguous(logs):
        counts = {}
        for log in logs:
            name = log["exercise_name"]
            counts[name] = counts.get(name, 0) + 1
        return [log for log in logs if counts[log["exercise_name"]] == 1]
    current_logs = unambiguous(current_logs)
    prev_logs_raw = unambiguous(prev_logs_raw)
    if not current_logs:
        return []

    prev_by_name: dict[str, dict] = {l["exercise_name"]: l for l in prev_logs_raw}

    # Batch-load info and history for all exercises in one round-trip each
    all_names = [log["exercise_name"] for log in current_logs]
    info_bulk = db.get_exercises_info_bulk(all_names, **read_options)
    history_options = {**read_options, "cutoff": current_session["date"]} if strict else {}
    history_bulk = db.get_exercise_history_bulk(all_names, limit_per=6, **history_options)

    suggestions: list[dict] = []
    regression_count = 0
    schemes = _session_schemes(program_id or db.get_active_program_id(), session_name, strict=strict)

    for log in current_logs:
        name     = log["exercise_name"]
        info     = info_bulk.get(name)
        if not info or not info.get("load_profile"):
            logger.info("Progression exclusion: metadata/load_profile absent")
            continue
        prev_log = prev_by_name.get(name)
        if not prev_log:
            continue
        history  = history_bulk.get(name, [])
        # Lot 2 : références de la même variante que le log jugé, et seulement si le log compte.
        from progression import log_variant, same_variant
        _v, _counts = log_variant(current_session["date"], log.get("weight_type"), log.get("catalogue_weight_type"))
        reference = [h for h in same_variant(history, _v if _counts else None)
                     if str(h.get("date", ""))[:10] < current_session["date"]]
        # La suggestion appliquée devient la référence de l'équipement du catalogue (lot 3.1) : jamais
        # calculée depuis un log fait sur un autre équipement.
        if _v is not None and _v != log.get("catalogue_weight_type"):
            continue
        s = _suggest_for_exercise(name, {**log, "date": current_session["date"]}, prev_log,
                                  _with_session_scheme(info, schemes.get(name)),
                                  history, phase=phase,
                                  reference=reference[:1 + REGRESSION_REFERENCE_SESSIONS])
        if s is None:
            continue
        if s["suggestion_type"] == "regression":
            regression_count += 1
        if strict:
            # Freeze the reference read used for this calculation; never replace
            # its CAS expectation with a later database read.
            s.update(expected_current_weight=info.get("current_weight"),
                     expected_current_scheme=schemes.get(name),
                     program_id=program_id, reference_available=True)
        suggestions.append(s)

    # Global fatigue flag
    if current_logs and regression_count / len(current_logs) >= 0.5:
        for s in suggestions:
            s["fatigue_warning"] = True

    return suggestions


def apply_suggestion(exercise_name: str, suggested_weight: Optional[float],
                     suggested_scheme: Optional[str], *, context: dict) -> dict:
    """Persist one validated CAS operation; recommendation rules are unchanged."""
    from progression_contract import validate_apply
    payload = dict(context, exercise_name=exercise_name,
                   suggested_weight=suggested_weight, suggested_scheme=suggested_scheme)
    validate_apply(payload)
    return db.apply_progression_atomic(payload)
