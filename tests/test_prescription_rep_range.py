"""C2 — plages de reps = prescription réelle (plus de REPS_RULES codées en dur)."""
import os, sys
from unittest.mock import patch
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import progression
from progression import progression_status, rep_range, suggest_next_weight


def test_hardcoded_ranges_removed():
    for name in ("REPS_RULES", "DEFAULT_REP_RANGE", "_REP_RANGE_BY_PROFILE", "get_rep_range", "should_increase"):
        assert not hasattr(progression, name), name


def test_rep_range_from_scheme_or_none():
    assert rep_range("3x8-10") == {"min": 8, "max": 10}
    assert rep_range("4x5") == {"min": 5, "max": 5}
    for bad in ("1xmax", "", None, "2x30-60s", "2x30-40m", "1x30min", "1x2km"):
        assert rep_range(bad) is None, bad


def test_reps_fallback_uses_prescription():
    # Sans RPE ni RIR : hausse si toutes les séries atteignent le min de LA prescription.
    assert suggest_next_weight("Bench Press", 100, "8,8,8", scheme="3x8-10")[1] == "increase"
    assert suggest_next_weight("Bench Press", 100, "8,8,8", scheme="3x10-12")[1] == "maintain"
    assert suggest_next_weight("Bench Press", 100, "8,8,8", scheme="1xmax") == (100, "maintain")


def test_progression_status_from_prescription():
    assert progression_status("8,8,7", "3x8-10") == "2/3 séries au target (8-10 reps)"
    assert progression_status("8,8,7", None) is None


def test_plateau_scheme_session_first_then_default():
    import plateau
    meta = {"Row": {"default_scheme": "3x8-12"}, "Curl": {"default_scheme": "3x10-12"}}
    sessions = {"Pull A": {"Row": "4x6-8"}, "Pull B": {"Row": "3x10-15"}}
    with patch("deload.active_program_session_schemes", return_value=sessions):
        out = plateau._prescribed_schemes(meta)
    assert out == {"Row": "3x10-15", "Curl": "3x10-12"}   # séance d'abord (rep max le plus haut), sinon défaut


from conftest import BaseRouteTest


class TestLogUsesSessionPrescription(BaseRouteTest):
    def test_status_from_session_scheme_then_default(self):
        self.store["inventory"]["Bench Press"]["default_scheme"] = "3x10-12"
        r = self.post("/api/log", {"exercise": "Bench Press", "weight": 135, "reps": "5,5,5,5",
                                   "session_name": "Upper A", "force": True})
        self.assertEqual("4/4 séries au target (5-7 reps)", self.json(r)["status"])   # séance : 4x5-7
        r = self.post("/api/log", {"exercise": "Bench Press", "weight": 135, "reps": "5,5,5,5",
                                   "force": True})
        self.assertEqual("0/4 séries au target (10-12 reps)", self.json(r)["status"])  # sans séance : défaut

    def test_unit_schemes_maintained_without_range(self):
        """Farmer's Carry (Legs B 2x30-40m) et Deadhang (Pull B 2x30-60s) : secondes / mètres
        ne sont pas des reps → aucune plage, charge maintenue."""
        inv = self.store["inventory"]
        inv["Farmer's Carry"] = {"id": "fc", "tracking_type": "carry", "weight_type": "dumbbell",
                                 "default_scheme": "3x8-12", "load_profile": "endurance"}
        inv["Deadhang"] = {"id": "dh", "tracking_type": "time", "weight_type": "endurance",
                           "default_scheme": "1xmax", "load_profile": "endurance"}
        schemes = {"Legs B": {"Farmer's Carry": "2x30-40m"}, "Pull B": {"Deadhang": "2x30-60s"}}
        with patch("deload.active_program_session_schemes", return_value=schemes), \
             patch("progression.suggest_next_weight", wraps=progression.suggest_next_weight) as spy:
            for ex, w, reps, session in (("Farmer's Carry", 70, "40,40", "Legs B"), ("Deadhang", 0, "60,60", "Pull B")):
                r = self.post("/api/log", {"exercise": ex, "weight": w, "reps": reps,
                                           "session_name": session, "force": True})
                d = self.json(r)
                self.assertEqual(200, r.status_code, d)
                self.assertIsNone(d["status"], ex)
                self.assertFalse(d["increase"], ex)
                self.assertEqual(w, d["new_weight"], ex)
        self.assertEqual(["2x30-40m", "2x30-60s"], [c.kwargs["scheme"] for c in spy.call_args_list])
