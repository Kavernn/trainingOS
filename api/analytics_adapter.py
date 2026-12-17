"""Database-to-analytics adapter for the future Stats cockpit.

This module preserves raw log identity and adapts rows to the canonical pure
analytics DTOs. It intentionally does not expose an HTTP route or serialize a
cockpit response.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date
from typing import Any, Iterable

from metric_semantics import DateWindow, TrackingType, best_e1rm_for_exposure
from muscle_workload_analytics import ExerciseMuscleAssignment
from progression_comparison import StrengthExposure
from training_load_analytics import TrainingLoadExposure, TrainingLoadSet


@dataclass(frozen=True)
class UnmappedExerciseDiagnostic:
    exercise_id: str
    exercise_name: str
    reason: str
    unmapped_exposure_count: int


@dataclass(frozen=True)
class AnalyticsAdapterDiagnostics:
    queried_exposure_count: int
    analytics_exposure_count: int
    invalid_row_count: int
    missing_tracking_type_count: int
    missing_muscle_mapping_count: int
    legacy_strength_fallback_count: int
    known_deload_exposure_count: int
    unmapped_exercises: tuple[UnmappedExerciseDiagnostic, ...]


@dataclass(frozen=True)
class AnalyticsAdapterResult:
    period: DateWindow
    strength_exposures: tuple[StrengthExposure, ...]
    training_load_exposures: tuple[TrainingLoadExposure, ...]
    assignments: tuple[ExerciseMuscleAssignment, ...]
    diagnostics: AnalyticsAdapterDiagnostics
    # Parallèle au assignments (groupe canonique d'affichage) : garde les
    # cibles détaillées (Pectoral supérieur, Grand dorsal, …) pour alimenter
    # le breakdown "dont …" dans le cockpit. Ajout additif — existe depuis
    # 2026-11-09, les consommateurs legacy l'ignorent par défaut.
    assignments_detail: tuple[ExerciseMuscleAssignment, ...] = ()


def _unmapped_diagnostics_from_unique(unique) -> tuple[UnmappedExerciseDiagnostic, ...]:
    by_identity: dict[tuple[str, str], int] = {}
    for _, load_exposure, assignment, exercise_id in unique:
        if assignment is None:
            key = (exercise_id, load_exposure.exercise_name)
            by_identity[key] = by_identity.get(key, 0) + 1
    return tuple(
        UnmappedExerciseDiagnostic(
            exercise_id=exercise_id,
            exercise_name=exercise_name,
            reason="missing_structured_muscle_metadata",
            unmapped_exposure_count=count,
        )
        for (exercise_id, exercise_name), count in sorted(
            by_identity.items(), key=lambda item: (-item[1], item[0][1].casefold(), item[0][0])
        )
    )


def unmapped_exercise_diagnostics(
    rows: Iterable[dict[str, Any]],
    *,
    period: DateWindow,
) -> tuple[UnmappedExerciseDiagnostic, ...]:
    """Return catalogue metadata gaps for exactly the requested exposure window."""
    adapted = []
    for row in rows:
        if not isinstance(row, dict):
            continue
        item = _adapt_row(row)
        if item is not None and period.contains(item[0].date):
            adapted.append(item)
    return _unmapped_diagnostics_from_unique(_dedupe_adapted(adapted))


def _parse_date(value: object) -> date | None:
    if type(value) is date:
        return value
    if not isinstance(value, str):
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        return None


def _nested(row: dict[str, Any], key: str) -> dict[str, Any]:
    value = row.get(key)
    return value if isinstance(value, dict) else {}


def _sets(raw: object) -> tuple[TrainingLoadSet, ...] | None:
    if raw is None:
        return None
    if not isinstance(raw, (list, tuple)):
        return tuple()
    return tuple(
        TrainingLoadSet(
            item.get("weight") if isinstance(item, dict) else None,
            item.get("reps") if isinstance(item, dict) else None,
        )
        for item in raw
    )


def _canonical_muscle_value_detail(value: object) -> str | None:
    """Alias canonique au niveau cible détaillée (sans fusion vers groupe).
    Utilisé pour le breakdown additif par sous-région. Applique la même
    exclusion Hanches/Autre que la passe display pour garder les deux
    résumés symétriques."""
    if not isinstance(value, str):
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    from utils import _normalize_muscle
    if _normalize_muscle(cleaned) in _EXCLUDED_FROM_VOLUME:
        return None
    from exercise_taxonomy import detailed_target
    return detailed_target(cleaned)


def _muscle_assignment_detail(exercise: dict[str, Any]) -> ExerciseMuscleAssignment | None:
    """Comme `_muscle_assignment` mais préserve la cible détaillée."""
    name = exercise.get("name")
    if not isinstance(name, str) or not name.strip():
        return None
    specific = _canonical_muscle_value_detail(exercise.get("muscle_specific"))
    group = _canonical_muscle_value_detail(exercise.get("muscle_group"))
    direct = tuple(v for v in (specific or group,) if v is not None)
    secondary_raw = exercise.get("secondary_muscles")
    if not isinstance(secondary_raw, (list, tuple)):
        secondary_raw = ()
    indirect = tuple(
        v for v in (_canonical_muscle_value_detail(m) for m in secondary_raw) if v is not None
    )
    if not direct and not indirect:
        return None
    return ExerciseMuscleAssignment(exercise_name=name, direct_muscles=direct, indirect_muscles=indirect)


_EXCLUDED_FROM_VOLUME = frozenset(("hanches", "autre"))


def _canonical_muscle_value(value: object) -> str | None:
    if not isinstance(value, str):
        return None
    cleaned = value.strip()
    if not cleaned:
        return None
    # Exclusion doctrinale cohérente avec TrainingDoctrine._excludedFromVolume
    # côté iOS : Hanches (Fléchisseurs de hanche incl.) et Autre n'ont pas
    # de plage MEV/MAV et sortent du reporting volume — pas de tuile, pas
    # de mention dans muscle_dominants. On filtre après `_normalize_muscle`
    # pour attraper tous les alias (ex. "hip flexors", "Fléchisseurs de
    # hanche" → "hanches"), puis ne pas émettre d'affectation.
    from utils import canonical_muscle_display, _normalize_muscle
    if _normalize_muscle(cleaned) in _EXCLUDED_FROM_VOLUME:
        return None
    # Volume + MEV/MAV reporting lives at the canonical display group level
    # (Pectoraux, Dos, Épaules, Abdominaux, Trapèzes, Arrière d'épaule,
    # Biceps, Avant-bras, …). Detail (Pectoral supérieur, Grand dorsal…) is
    # preserved in the catalogue via `normalize_metadata` and exposed as a
    # separate breakdown field in a follow-up commit — never fuse detail into
    # workloads here, no MEV range exists at sub-region level.
    display = canonical_muscle_display(cleaned)
    if display is not None:
        return display
    # Hors doctrine (petits muscles sans landmark, cou…) : nom brut préservé,
    # l'invariant OLD vs NEW l'affiche à l'identique.
    return cleaned


def _muscle_assignment(exercise: dict[str, Any]) -> ExerciseMuscleAssignment | None:
    name = exercise.get("name")
    if not isinstance(name, str) or not name.strip():
        return None
    specific = _canonical_muscle_value(exercise.get("muscle_specific"))
    group = _canonical_muscle_value(exercise.get("muscle_group"))
    direct = (specific or group,)
    direct = tuple(value for value in direct if value is not None)

    secondary_raw = exercise.get("secondary_muscles")
    if not isinstance(secondary_raw, (list, tuple)):
        secondary_raw = ()
    indirect = tuple(
        value
        for value in (_canonical_muscle_value(item) for item in secondary_raw)
        if value is not None
    )
    if not direct and not indirect:
        return None
    return ExerciseMuscleAssignment(
        exercise_name=name,
        direct_muscles=direct,
        indirect_muscles=indirect,
    )


# ── Deload predicate — source unique : deload_periods (migration 080) ────────
# La formule calendaire 77-jours (ancienne S11) est SUPPRIMÉE. is_deload_day
# interroge l'historique des décharges volontaires. La prescription programme
# (utils.get_mesocycle_info, /api/mesocycle_status, iOS Phase.deload) continue
# de suivre le cycle calendaire — elle n'utilise PAS ce prédicat.

_PERIODS_CACHE_KEY = "_deload_periods_cache"


def _get_periods_cached() -> list[dict]:
    """Return deload periods from a per-request cache (Flask g) or fetch once.
    Garantit UNE requête SQL par requête HTTP, même si is_deload_day est appelé
    N fois dans la boucle d'un adapter."""
    try:
        from flask import g, has_app_context  # type: ignore
        if has_app_context():
            cached = getattr(g, _PERIODS_CACHE_KEY, None)
            if cached is not None:
                return cached
            import db as _db
            cached = _db.get_deload_periods()
            setattr(g, _PERIODS_CACHE_KEY, cached)
            return cached
    except Exception:
        pass
    # Hors contexte Flask (CLI, tests) : fetch direct. Tests fournissent périodes
    # explicites via le kwarg `periods=` pour isoler la logique du DB.
    import db as _db
    return _db.get_deload_periods()


def _period_bounds(period: dict, today: date) -> tuple[date, date] | None:
    """[started_at, min(scheduled_end, today) if active else completed_at].
    Active (completed_at IS NULL) → fenêtre bornée à aujourd'hui.
    Terminée → fenêtre fermée à completed_at (arrêt anticipé OU date prévue)."""
    try:
        start = date.fromisoformat(str(period.get("started_at"))[:10])
    except Exception:
        return None
    completed = period.get("completed_at")
    if completed:
        try:
            end = date.fromisoformat(str(completed)[:10])
        except Exception:
            return None
    else:
        try:
            scheduled = date.fromisoformat(str(period.get("scheduled_end"))[:10])
        except Exception:
            return None
        end = min(scheduled, today)
    if end < start:
        return None
    return start, end


def is_deload_day(day: date, periods: Iterable[dict] | None = None) -> bool:
    """True si `day` tombe dans une période de décharge enregistrée.
    `periods=None` → cache per-request (Flask g) ou fetch unique hors Flask.
    Tests passent une liste explicite pour isoler du DB."""
    from utils import _today_mtl
    today = date.fromisoformat(_today_mtl())
    source = periods if periods is not None else _get_periods_cached()
    for period in source:
        bounds = _period_bounds(period, today)
        if bounds and bounds[0] <= day <= bounds[1]:
            return True
    return False


def _adapt_row(row: dict[str, Any]):
    exercise = _nested(row, "exercises")
    session = _nested(row, "workout_sessions")
    exposure_id = row.get("id")
    session_id = row.get("session_id")
    exercise_id = row.get("exercise_id")
    name = exercise.get("name")
    day = _parse_date(session.get("date"))
    if not all(isinstance(value, str) and value.strip() for value in (exposure_id, session_id, exercise_id, name)):
        return None
    if day is None:
        return None

    sets = _sets(row.get("sets_json"))
    tracking_type = exercise.get("tracking_type")
    deload = is_deload_day(day)
    strength = StrengthExposure(
        exposure_id=exposure_id,
        exercise_name=name,
        date=day,
        tracking_type=tracking_type,
        sets=sets,
        weight=row.get("weight"),
        reps=row.get("reps"),
        is_deload=deload,
    )
    load = TrainingLoadExposure(
        exposure_id=exposure_id,
        session_id=session_id,
        exercise_name=name,
        date=day,
        tracking_type=tracking_type,
        sets=sets,
    )
    assignment = _muscle_assignment(exercise)
    return strength, load, assignment, exercise_id


def _dedupe_adapted(rows: Iterable[tuple[Any, Any, Any, str]]):
    by_id: dict[str, tuple[Any, Any, Any, str]] = {}
    for item in rows:
        exposure_id = item[0].exposure_id
        existing = by_id.get(exposure_id)
        if existing is not None and existing != item:
            raise ValueError(f"conflicting rows share exercise_logs.id={exposure_id!r}")
        by_id[exposure_id] = item
    return sorted(
        by_id.values(),
        key=lambda item: (
            item[0].date,
            item[0].session_id if hasattr(item[0], "session_id") else item[1].session_id,
            item[0].exercise_name.casefold(),
            item[0].exercise_name,
            item[0].exposure_id,
        ),
    )


def adapt_analytics_rows(
    rows: Iterable[dict[str, Any]],
    *,
    period: DateWindow,
) -> AnalyticsAdapterResult:
    """Adapt raw joined rows while preserving IDs and explicit data gaps."""
    if period.start > period.end:
        raise ValueError("period start cannot follow period end")
    raw_rows = list(rows)
    adapted = []
    invalid = 0
    for row in raw_rows:
        if not isinstance(row, dict):
            invalid += 1
            continue
        item = _adapt_row(row)
        if item is None:
            invalid += 1
            continue
        if period.contains(item[0].date):
            adapted.append(item)

    unique = _dedupe_adapted(adapted)
    # Lot 2 : la force (e1RM, progressions, top movers, « pas d'amélioration ») ne lit que la
    # variante par défaut des logs qui comptent (progression.log_variant) ; la charge
    # d'entraînement (volume, tonnage, ACWR) garde tous les logs.
    from progression import log_variant
    in_curve = set()
    for row in raw_rows:
        if not isinstance(row, dict):
            continue
        catalogue = _nested(row, "exercises").get("weight_type")
        v, counts = log_variant(_nested(row, "workout_sessions").get("date"), row.get("weight_type"), catalogue)
        if counts and v == catalogue:
            in_curve.add(row.get("id"))
    strength = tuple(item[0] for item in unique if item[0].exposure_id in in_curve)
    load = tuple(item[1] for item in unique)

    assignments_by_name: dict[str, ExerciseMuscleAssignment] = {}
    for _, _, assignment, _ in unique:
        if assignment is None:
            continue
        existing = assignments_by_name.get(assignment.exercise_name)
        if existing is not None and existing != assignment:
            raise ValueError(
                f"conflicting assignments share exercise_name={assignment.exercise_name!r}"
            )
        assignments_by_name[assignment.exercise_name] = assignment

    # Pass parallèle : cibles détaillées pour le breakdown additif. Les rows
    # peuvent contenir N fois le même exercice (plusieurs sets) ; on garde la
    # première occurrence valide, cohérente avec assignments_by_name.
    detail_by_name: dict[str, ExerciseMuscleAssignment] = {}
    for row in raw_rows:
        if not isinstance(row, dict):
            continue
        exercise = _nested(row, "exercises")
        name = exercise.get("name")
        if not isinstance(name, str) or not name.strip() or name in detail_by_name:
            continue
        if name not in assignments_by_name:
            continue  # pas dans l'univers d'affichage, pas de breakdown non plus
        detail = _muscle_assignment_detail(exercise)
        if detail is not None:
            detail_by_name[name] = detail

    missing_mapping = sum(
        1
        for item in unique
        if item[2] is None
    )
    unmapped_exercises = _unmapped_diagnostics_from_unique(unique)
    missing_tracking = sum(
        1
        for item in unique
        if not isinstance(item[0].tracking_type, str) or not item[0].tracking_type.strip()
    )
    legacy_fallbacks = 0
    known_deload_exposures = 0
    for item in unique:
        exposure = item[0]
        if exposure.is_deload:
            known_deload_exposures += 1
        result = best_e1rm_for_exposure(
            tracking_type=exposure.tracking_type,
            sets=(
                tuple({"weight": value.weight, "reps": value.reps} for value in exposure.sets)
                if exposure.sets is not None
                else None
            ),
            weight=exposure.weight,
            reps=exposure.reps,
        )
        if result.used_legacy_fallback and result.best_e1rm is not None:
            legacy_fallbacks += 1

    return AnalyticsAdapterResult(
        period=period,
        strength_exposures=strength,
        training_load_exposures=load,
        assignments=tuple(
            assignment
            for _, assignment in sorted(
                assignments_by_name.items(), key=lambda item: (item[0].casefold(), item[0])
            )
        ),
        diagnostics=AnalyticsAdapterDiagnostics(
            queried_exposure_count=len(raw_rows),
            analytics_exposure_count=len(unique),
            invalid_row_count=invalid,
            missing_tracking_type_count=missing_tracking,
            missing_muscle_mapping_count=missing_mapping,
            legacy_strength_fallback_count=legacy_fallbacks,
            known_deload_exposure_count=known_deload_exposures,
            unmapped_exercises=unmapped_exercises,
        ),
        assignments_detail=tuple(
            assignment
            for _, assignment in sorted(
                detail_by_name.items(), key=lambda item: (item[0].casefold(), item[0])
            )
        ),
    )


def fetch_raw_analytics_rows(client: Any, *, period: DateWindow) -> list[dict[str, Any]]:
    """Fetch identity-preserving rows; callers choose auth and error policy."""
    if period.start > period.end:
        raise ValueError("period start cannot follow period end")
    response = (
        client.table("exercise_logs")
        .select(
            "id,session_id,exercise_id,weight,reps,sets_json,weight_type,"
            "workout_sessions!inner(date),"
            "exercises!inner(name,tracking_type,muscle_group,muscle_specific,secondary_muscles,weight_type)"
        )
        .gte("workout_sessions.date", period.start.isoformat())
        .lte("workout_sessions.date", period.end.isoformat())
        .execute()
    )
    return list(response.data or [])
