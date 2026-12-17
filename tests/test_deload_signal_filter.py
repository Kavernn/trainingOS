"""Signaux de décharge : même filtre pour stagnation et chute de 1RM (programme actif,
force chargée, 3 séances dans les 6 dernières semaines) ; stagnation = 1RM estimé non
croissant sur les 3 dernières séances (les reps comptent)."""
import os
import sys
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import deload  # noqa: E402

TODAY = "2026-12-01"
INVENTORY = {
    "Bench Press": {"type": "barbell", "tracking_type": "reps"},
    "Pull-Up": {"type": "bodyweight", "tracking_type": "reps"},
    "Plank": {"type": "bodyweight", "tracking_type": "time"},
    "World's Greatest Stretch": {"type": "bodyweight", "tracking_type": "mobility"},
    "Leg Press": {"type": "machine", "tracking_type": "reps"},
    "Back Squat": {"type": "barbell", "tracking_type": "reps"},
    "Curl": {"type": "dumbbell", "tracking_type": "reps"},
}
PROGRAM = {"Push A": {"Bench Press": "3x5", "Pull-Up": "3x8", "Plank": "3x30s", "Leg Press": "3x10",
                      "Curl": "3x10"}}


def h(*sessions):
    """sessions = (date, weight, reps), plus récente d'abord."""
    return {"history": [{"date": d, "weight": w, "reps": r, "1rm": round(w * (1 + r / 30), 1) if w else None,
                         "variant": "barbell", "counts": True, "in_curve": True}   # lot 2 : variante par défaut
                        for d, w, r in sessions]}


RECENT = ("2026-11-28", "2026-11-21", "2026-11-14")


def eligible(weights, program=PROGRAM, inventory=INVENTORY):
    with patch.object(deload, "active_program_session_schemes", return_value=program), \
         patch("inventory.load_inventory", return_value=inventory):
        return deload.signal_weights(weights, today=TODAY)


def test_filter_keeps_only_loaded_strength_of_active_program_with_recent_data():
    weights = {
        "Bench Press": h(*[(d, 100, 5) for d in RECENT]),
        "Pull-Up": h(*[(d, 10, 8) for d in RECENT]),                    # poids du corps
        "Plank": h(*[(d, 0, 30) for d in RECENT]),                      # temps
        "World's Greatest Stretch": h(*[(d, 0, 5) for d in RECENT]),    # hors programme + mobilité
        "Back Squat": h(*[(d, 140, 5) for d in RECENT]),                # hors programme actif
        "Leg Press": h(("2026-11-28", 200, 10), ("2026-11-21", 200, 10), ("2026-07-21", 200, 10)),  # trop vieux
        "Curl": h(("2026-11-28", 20, 10), ("2026-11-21", 20, 10)),      # 2 séances seulement
    }
    assert list(eligible(weights)) == ["Bench Press"]


def test_unreadable_program_or_catalog_gives_none():
    assert eligible({}, program=None) is None
    assert eligible({}, inventory=None) is None


def test_stagnation_counts_reps():
    more_reps = {"Bench Press": h(("2026-11-28", 100, 7), ("2026-11-21", 100, 6), ("2026-11-14", 100, 5))}
    same = {"Bench Press": h(("2026-11-28", 100, 5), ("2026-11-21", 100, 5), ("2026-11-14", 100, 5))}
    down = {"Bench Press": h(("2026-11-28", 95, 5), ("2026-11-21", 100, 5), ("2026-11-14", 100, 5))}
    peak_then_back = {"Bench Press": h(("2026-11-28", 100, 5), ("2026-11-21", 105, 5), ("2026-11-14", 100, 5))}
    assert deload.detect_stagnation(more_reps) == []          # même poids, plus de reps : progrès
    assert [s["exercise"] for s in deload.detect_stagnation(same)] == ["Bench Press"]
    assert [s["exercise"] for s in deload.detect_stagnation(down)] == ["Bench Press"]
    assert deload.detect_stagnation(peak_then_back) == []     # une séance a dépassé la plus ancienne


def _analyse(weights, program=PROGRAM, inventory=INVENTORY):
    with patch.object(deload, "active_program_session_schemes", return_value=program), \
         patch("inventory.load_inventory", return_value=inventory), \
         patch.object(deload, "_today_mtl", return_value=TODAY), \
         patch.object(deload, "detect_fatigue_rpe", return_value={"fatigue": False, "rpe_moyen": 7.0}), \
         patch.object(deload, "compute_fatigue_score",
                      return_value={"score": 10, "components": {}, "streak_days": 0}), \
         patch.object(deload, "diagnose_fatigue_type",
                      return_value={"fatigue_type": "peripheral", "central_markers": 0,
                                    "markers_detail": {}, "duration_days": 7}), \
         patch.object(deload, "check_planned_deload",
                      return_value={"due": False, "weeks_since": None, "weeks_target": 6}), \
         patch.object(deload._db, "get_active_deload_period", return_value=None), \
         patch.object(deload, "calculer_poids_deload", return_value={}):
        return deload.deload_suggestion(deload.analyser_deload(weights))


def test_signals_ignore_out_of_scope_exercises():
    weights = {"Bench Press": h(*[(d, 100, 5) for d in RECENT]),
               "Plank": h(*[(d, 0, 30) for d in RECENT]),
               "Back Squat": h(("2026-11-28", 100, 5), ("2026-11-21", 120, 5), ("2026-11-14", 140, 5))}
    signals = {s["key"]: s for s in _analyse(weights)["signals"]}
    assert signals["stagnation"]["detail"] == ["Bench Press"]
    assert signals["performance_drop"]["detail"] == []     # Back Squat hors programme actif


def test_unreadable_program_gives_null_values_never_zero():
    signals = {s["key"]: s for s in _analyse({}, program=None)["signals"]}
    assert signals["stagnation"]["value"] is None and signals["stagnation"]["detail"] is None
    assert signals["performance_drop"]["value"] is None
