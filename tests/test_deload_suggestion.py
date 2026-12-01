"""Lot 4 : suggestion de décharge = déclencheurs EXISTANTS d'analyser_deload, rien d'autre."""
import os
import sys
from itertools import product
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import deload  # noqa: E402


def _rapport(score=0, stagnants=(), rpe=False, drops=(), due=False, acwr=False):
    recommande = score >= 75 or len(stagnants) >= 2 or rpe or len(drops) > 0 or due or acwr
    return {"fatigue_score": score, "stagnants": list(stagnants), "fatigue_rpe": rpe, "rpe_moyen_3": 8.6 if rpe else 7.0,
            "performance_drops": list(drops), "planned_deload_due": due, "weeks_since_deload": 7.0 if due else 3.0,
            "weeks_target": 6, "acwr": 1.6 if acwr else 1.0, "acwr_trigger": acwr, "recommande": recommande}


def test_suggestion_equals_existing_recommendation_for_every_trigger_combination():
    for score, stag, rpe, drop, due, acwr in product((0, 80), ((), ("A",), ("A", "B")), (False, True),
                                                      ((), ("C",)), (False, True), (False, True)):
        r = _rapport(score, stag, rpe, drop, due, acwr)
        s = deload.deload_suggestion(r)
        assert s["suggested"] == r["recommande"]
        assert s["suggested"] == any(sig["active"] for sig in s["signals"])


def test_signals_are_readable_and_use_existing_thresholds():
    s = deload.deload_suggestion(_rapport(stagnants=("Bench", "Row"), due=True))
    by_key = {sig["key"]: sig for sig in s["signals"]}
    assert set(by_key) == {"fatigue_score", "stagnation", "rpe", "performance_drop", "weeks", "acwr"}
    assert by_key["stagnation"]["active"] and by_key["stagnation"]["detail"] == ["Bench", "Row"]
    assert by_key["weeks"]["threshold"] == "≥ 6" and by_key["weeks"]["active"]
    assert by_key["rpe"]["threshold"] == f"≥ {deload.RPE_FATIGUE_THRESHOLD}"
    assert not by_key["acwr"]["active"]


def test_analyser_exposes_weeks_target_and_rpe_used_by_the_suggestion():
    with patch.object(deload, "detect_stagnation", return_value=[]), \
         patch.object(deload, "detect_fatigue_rpe", return_value={"fatigue": False, "rpe_moyen": 7.5, "nb_seances": 3}), \
         patch.object(deload, "compute_fatigue_score", return_value={"score": 10, "components": {}, "streak_days": 0}), \
         patch.object(deload, "diagnose_fatigue_type", return_value={"fatigue_type": "peripheral", "central_markers": 0,
                                                                     "markers_detail": [], "duration_days": 0}), \
         patch.object(deload, "detect_performance_drop", return_value=[]), \
         patch.object(deload, "check_planned_deload", return_value={"due": True, "weeks_since": 6.4, "weeks_target": 6}), \
         patch.object(deload._db, "get_active_deload_period", return_value=None, create=True), \
         patch.object(deload, "active_program_session_schemes", return_value={}), \
         patch("acwr.calc_acwr", return_value={"ratio": 1.0, "zone": {"code": "optimal"}, "confidence": "high"}):
        rapport = deload.analyser_deload({})
    assert rapport["weeks_target"] == 6 and rapport["rpe_moyen_3"] == 7.5
    assert deload.deload_suggestion(rapport)["suggested"] is True    # seul déclencheur : semaines
