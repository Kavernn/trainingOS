"""Typed orchestration for the future Stats cockpit.

This layer only joins the existing adapter and pure analytics engines. HTTP,
authentication, serialization, caching, and production consumers belong to
later layers.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date

from analytics_adapter import AnalyticsAdapterDiagnostics, UnmappedExerciseDiagnostic, adapt_analytics_rows, fetch_raw_analytics_rows, is_deload_day, unmapped_exercise_diagnostics
from metric_semantics import ComparisonWindows, DateWindow, comparison_windows
from muscle_workload_analytics import MuscleMappingCoverage, MuscleWorkload, summarize_muscle_workload
from utils import landmarks_for_muscle
from progression_comparison import AttentionObservation, MoverE1RMPoint, ProgressionComparison, ProgressionStatus, compare_progression, movers_e1rm_series, no_recent_improvement, top_movers
from training_load_analytics import DailyTrainingLoad, TrainingLoadSummary, WeeklyTrainingLoad, daily_training_load, summarize_training_load, weekly_training_load


SUPPORTED_PROGRESSION_DAYS = frozenset({30, 90})


def _validate_window(window: DateWindow, name: str) -> None:
    if type(window.start) is not date or type(window.end) is not date:
        raise TypeError(f"{name} must contain date values")
    if window.start > window.end:
        raise ValueError(f"{name} start cannot follow end")


@dataclass(frozen=True)
class CockpitAnalyticsConfig:
    as_of: date
    progression_days: int
    weekly_period: DateWindow
    muscle_period: DateWindow
    # Fenêtre précédente de même longueur que `muscle_period`, pour afficher
    # "courant vs précédent" dans "Détail musculaire". None → l'endpoint
    # n'expose pas de previous_workloads (backward-compat).
    muscle_previous_period: DateWindow | None = None

    def __post_init__(self) -> None:
        if type(self.as_of) is not date:
            raise TypeError("as_of must be a date")
        if isinstance(self.progression_days, bool) or self.progression_days not in SUPPORTED_PROGRESSION_DAYS:
            raise ValueError("progression_days must be 30 or 90")
        _validate_window(self.weekly_period, "weekly_period")
        _validate_window(self.muscle_period, "muscle_period")
        if self.muscle_previous_period is not None:
            _validate_window(self.muscle_previous_period, "muscle_previous_period")
            if self.muscle_previous_period.end >= self.muscle_period.start:
                raise ValueError("muscle_previous_period must end strictly before muscle_period starts")
        if self.weekly_period.end > self.as_of:
            raise ValueError("weekly_period cannot end after as_of")
        if self.muscle_period.end > self.as_of:
            raise ValueError("muscle_period cannot end after as_of")

    @property
    def progression_windows(self) -> ComparisonWindows:
        return comparison_windows(today=self.as_of, days=self.progression_days)

    @property
    def raw_period(self) -> DateWindow:
        windows = self.progression_windows
        periods = [windows.baseline, windows.recent, self.weekly_period, self.muscle_period]
        if self.muscle_previous_period is not None:
            periods.append(self.muscle_previous_period)
        return DateWindow(start=min(period.start for period in periods), end=max(period.end for period in periods))


@dataclass(frozen=True)
class ProgressionStatusCounts:
    improving: int
    stable: int
    declining: int
    insufficient_data: int


@dataclass(frozen=True)
class CockpitProgression:
    comparison_window_days: int
    baseline_window: DateWindow
    recent_window: DateWindow
    status_counts: ProgressionStatusCounts
    comparisons: tuple[ProgressionComparison, ...]
    top_movers: tuple[ProgressionComparison, ...]
    # Série e1RM 12 semaines par exercice top mover — même source que
    # ``top_movers`` (strength_exposures complets), zéro troncature. Clés =
    # exercise_name des top_movers uniquement.
    top_movers_series: dict[str, tuple[MoverE1RMPoint, ...]]
    attention: tuple[AttentionObservation, ...]


@dataclass(frozen=True)
class CockpitTrainingLoad:
    period: DateWindow
    summary: TrainingLoadSummary
    weekly: tuple[WeeklyTrainingLoad, ...]
    daily: tuple[DailyTrainingLoad, ...]


@dataclass(frozen=True)
class CockpitMuscles:
    period: DateWindow
    coverage: MuscleMappingCoverage
    workloads: tuple[MuscleWorkload, ...]
    unmapped_exercises: tuple[UnmappedExerciseDiagnostic, ...]
    # Fenêtre précédente (même longueur) et son résumé. None si le config
    # ne la demande pas. Les flags `*_includes_deload` servent au visuel iOS
    # pour griser la zone et neutraliser le verdict MEV/MAV/MRV sur une
    # fenêtre contaminée par une semaine de décharge.
    previous_period: DateWindow | None = None
    previous_workloads: tuple[MuscleWorkload, ...] = ()
    # Nombre de jours de la fenêtre détectés comme décharge et retirés du
    # calcul de weekly_effective_sets. iOS affiche un badge discret
    # "Décharge exclue" si > 0, mais la zone MEV/MAV/MRV reste évaluée.
    current_deload_days_excluded: int = 0
    previous_deload_days_excluded: int = 0
    # Pour chaque muscle apparaissant dans workloads ∪ previous_workloads,
    # ses plages hebdo MEV/MAV/MRV ou None si hors doctrine. L'iOS compare
    # weekly_effective_sets à ces bornes pour le badge de zone.
    targets_by_muscle: dict = None  # type: ignore[assignment]
    # Breakdown "dont …" additif par groupe canonique : pour chaque muscle
    # affiché (clé), la liste ordonnée des sous-régions contribuantes avec
    # leur `weekly_effective_sets`. Vide pour les muscles sans détail (pas
    # de sous-région distincte de leur groupe de reporting). Les clients
    # legacy ignorent ce champ.
    breakdown_by_muscle: dict = None  # type: ignore[assignment]

    def __post_init__(self) -> None:
        # frozen dataclass : utilise object.__setattr__ pour normaliser le default.
        if self.targets_by_muscle is None:
            object.__setattr__(self, "targets_by_muscle", {})
        if self.breakdown_by_muscle is None:
            object.__setattr__(self, "breakdown_by_muscle", {})


def _build_breakdown_map(
    display_workloads: tuple[MuscleWorkload, ...],
    detail_workloads: tuple[MuscleWorkload, ...],
) -> dict:
    """Regroupe les muscles détaillés (Pectoral sup/moy/inf, Grand dorsal,
    Deltoïde postérieur, …) sous leur groupe d'affichage canonique via
    `canonical_muscle_display`. Les sous-régions identiques au nom affiché
    sont omises (pas de « Pectoraux : dont Pectoraux » redondant). Les
    muscles sans weekly_effective_sets (fenêtre 100 % décharge) sont omis.
    """
    from utils import canonical_muscle_display
    display_names = {w.muscle for w in display_workloads}
    buckets: dict[str, list] = {}
    for detail in detail_workloads:
        if detail.weekly_effective_sets is None or detail.weekly_effective_sets <= 0:
            continue
        display = canonical_muscle_display(detail.muscle) or detail.muscle
        if display == detail.muscle or display not in display_names:
            continue
        buckets.setdefault(display, []).append(detail)
    return {
        display: tuple(sorted(items, key=lambda w: (-w.weekly_effective_sets, w.muscle)))
        for display, items in buckets.items()
    }


def _build_targets_map(
    current: tuple[MuscleWorkload, ...],
    previous: tuple[MuscleWorkload, ...],
) -> dict:
    """Pour chaque muscle (nom brut de l'attribution), expose ses plages
    hebdo MEV/MAV/MRV via `landmarks_for_muscle` (normalise + lookup
    MUSCLE_LANDMARKS). None pour les muscles hors doctrine — iOS doit
    afficher "Pas de repère" explicitement, pas un silence."""
    seen: dict = {}
    for workload in (*current, *previous):
        if workload.muscle in seen:
            continue
        # `workload.muscle` est un nom canonique d'affichage (Pectoraux, Dos,
        # Arrière d'épaule, Abdominaux, …) — `landmarks_for_muscle` passe par
        # `_normalize_muscle` et résout directement quand la plage existe.
        # Muscle non suivi (weekly_volume.UNTRACKED_MUSCLES, liste unique) : aucune plage
        # → la carte Charge affiche « Pas de repère », jamais d'alerte.
        from weekly_volume import UNTRACKED_MUSCLES
        landmarks = None if workload.muscle in UNTRACKED_MUSCLES else landmarks_for_muscle(workload.muscle)
        seen[workload.muscle] = (
            {
                "mev_week": landmarks["mev"],
                "mav_week": landmarks["mav"],
                "mrv_week": landmarks["mrv"],
            }
            if landmarks is not None else None
        )
    return seen


@dataclass(frozen=True)
class CockpitDataQuality:
    requested_raw_period: DateWindow
    adapter: AnalyticsAdapterDiagnostics


@dataclass(frozen=True)
class CockpitAnalyticsResponse:
    as_of: date
    progression: CockpitProgression
    training_load: CockpitTrainingLoad
    muscles: CockpitMuscles
    data_quality: CockpitDataQuality


def _status_counts(comparisons: tuple[ProgressionComparison, ...]) -> ProgressionStatusCounts:
    return ProgressionStatusCounts(
        improving=sum(item.status is ProgressionStatus.IMPROVING for item in comparisons),
        stable=sum(item.status is ProgressionStatus.STABLE for item in comparisons),
        declining=sum(item.status is ProgressionStatus.DECLINING for item in comparisons),
        insufficient_data=sum(item.status is ProgressionStatus.INSUFFICIENT_DATA for item in comparisons),
    )


def build_cockpit_analytics(client: object, config: CockpitAnalyticsConfig) -> CockpitAnalyticsResponse:
    """Fetch once, adapt once, and assemble all canonical cockpit facts.
    Décharges volontaires : source unique deload_periods (migration 080).
    Plus de cycle_start_date — l'exclusion deload passe par is_deload_day()."""
    raw_rows = fetch_raw_analytics_rows(client, period=config.raw_period)
    adapted = adapt_analytics_rows(raw_rows, period=config.raw_period)
    windows = config.progression_windows
    comparisons = tuple(compare_progression(adapted.strength_exposures, today=config.as_of, days=config.progression_days))
    movers = tuple(top_movers(comparisons))
    movers_series = movers_e1rm_series(adapted.strength_exposures, movers, as_of=config.as_of)
    attention = tuple(no_recent_improvement(adapted.strength_exposures, observation_window=windows.recent, as_of=config.as_of))
    load_summary = summarize_training_load(adapted.training_load_exposures, period=config.weekly_period)
    muscle_is_deload = lambda day: is_deload_day(day)
    muscle_summary = summarize_muscle_workload(
        adapted.training_load_exposures, adapted.assignments,
        period=config.muscle_period, is_deload=muscle_is_deload,
    )
    previous_summary = None
    if config.muscle_previous_period is not None:
        previous_summary = summarize_muscle_workload(
            adapted.training_load_exposures, adapted.assignments,
            period=config.muscle_previous_period, is_deload=muscle_is_deload,
        )
    # Pass détaillée (sous-régions) pour alimenter le breakdown "dont …".
    # Même fenêtre que muscle_summary, même deload policy.
    detail_summary = summarize_muscle_workload(
        adapted.training_load_exposures, adapted.assignments_detail,
        period=config.muscle_period, is_deload=muscle_is_deload,
    ) if adapted.assignments_detail else None
    breakdown_by_muscle = _build_breakdown_map(
        muscle_summary.muscles, detail_summary.muscles if detail_summary else (),
    )
    return CockpitAnalyticsResponse(
        as_of=config.as_of,
        progression=CockpitProgression(
            comparison_window_days=config.progression_days,
            baseline_window=windows.baseline,
            recent_window=windows.recent,
            status_counts=_status_counts(comparisons),
            comparisons=comparisons,
            top_movers=movers,
            top_movers_series=movers_series,
            attention=attention,
        ),
        training_load=CockpitTrainingLoad(
            period=config.weekly_period,
            summary=load_summary,
            weekly=tuple(weekly_training_load(adapted.training_load_exposures, period=config.weekly_period, include_empty=True)),
            daily=tuple(daily_training_load(
                adapted.training_load_exposures,
                period=config.weekly_period,
                is_deload=muscle_is_deload,
            )),
        ),
        muscles=CockpitMuscles(
            period=config.muscle_period,
            coverage=muscle_summary.coverage,
            workloads=muscle_summary.muscles,
            unmapped_exercises=unmapped_exercise_diagnostics(
                raw_rows, period=config.muscle_period,
            ),
            previous_period=config.muscle_previous_period,
            previous_workloads=previous_summary.muscles if previous_summary else (),
            current_deload_days_excluded=muscle_summary.deload_days_excluded,
            previous_deload_days_excluded=previous_summary.deload_days_excluded if previous_summary else 0,
            targets_by_muscle=_build_targets_map(muscle_summary.muscles, previous_summary.muscles if previous_summary else ()),
            breakdown_by_muscle=breakdown_by_muscle,
        ),
        data_quality=CockpitDataQuality(requested_raw_period=config.raw_period, adapter=adapted.diagnostics),
    )
