"""Prescription = EXACTEMENT le schéma de CETTE séance du programme (décision Vince
2026-12-13) : aucun ajustement progression/fatigue/VFC, aucun plafond, aucun repli."""
import sys
from unittest.mock import patch

from conftest import BaseRouteTest
from utils import parse_scheme_strict, prescriptions_by_session


def test_same_exercise_in_two_sessions_keeps_each_session_prescription():
    out = prescriptions_by_session({"Lundi": {"Dips": "3x6-10"}, "Vendredi": {"Dips": "2x8-12"}})
    assert out["Lundi"]["Dips"] == {"sets": 3, "rep_min": 6, "rep_max": 10, "note": None}
    assert out["Vendredi"]["Dips"] == {"sets": 2, "rep_min": 8, "rep_max": 12, "note": None}


def test_no_set_cap():
    assert prescriptions_by_session({"A": {"X": "5x5"}})["A"]["X"]["sets"] == 5


def test_unreadable_scheme_has_no_prescription_never_3x8_12():
    assert parse_scheme_strict("1xmax") is None and parse_scheme_strict("") is None
    out = prescriptions_by_session({"Mardi PM": {"Deadhang": "1xmax", "Face Pull": "3x15"}})
    assert "Deadhang" not in out["Mardi PM"] and out["Mardi PM"]["Face Pull"]["sets"] == 3


def test_time_and_distance_schemes_keep_their_sets():
    assert parse_scheme_strict("2x30-45s") == (2, 30, 45)
    assert parse_scheme_strict("2x30-40m") == (2, 30, 40)


class TestSeanceDataPrescriptionsBySession(BaseRouteTest):
    def _program(self, program):
        db = sys.modules["db"]
        for name, value in {"get_full_program": program, "get_relational_week_schedule": {"Lun": "Lundi"},
                            "get_evening_week_schedule": {}, "get_planning_changes": {},
                            "get_session_plan_overrides": []}.items():
            p = patch.object(db, name, return_value=value); p.start(); self.addCleanup(p.stop)
        p = patch("weights.coaching_references", return_value={}); p.start(); self.addCleanup(p.stop)

    def test_route_exposes_per_session_key_only(self):
        self._program({"Lundi": {"Dips": "3x6-10"}, "Vendredi": {"Dips": "2x8-12", "Deadhang": "2xmax"}})
        data = self.json(self.get("/api/seance_data?date=2088-09-25"))
        by = data["prescriptions_by_session"]
        self.assertEqual((by["Lundi"]["Dips"]["sets"], by["Lundi"]["Dips"]["rep_min"]), (3, 6))
        self.assertEqual((by["Vendredi"]["Dips"]["sets"], by["Vendredi"]["Dips"]["rep_min"]), (2, 8))
        self.assertNotIn("Deadhang", by["Vendredi"])
        self.assertNotIn("prescriptions", data)              # ancienne clé par exercice retirée

    def test_pull_a_supported_row_is_3x6_10_despite_progression_and_fatigue(self):
        """Cas réel 2026-12-13 : 110×12 puis 130×8 (+5,5 lb/sem) donnait 4x6-10."""
        blk = lambda scheme: {"session_type": "heavy", "blocks": [
            {"type": "strength", "order": 0, "exercises": {"Machine Chest Supported Row": scheme}}]}
        self._program({"Pull A": blk("3x6-10"), "Push B": blk("2x8-12")})
        hist = [{"date": "2088-09-10", "weight": 110, "reps": "12,12,12", "1rm": 154.0},
                {"date": "2088-09-18", "weight": 130, "reps": "8,8,8", "1rm": 164.7}]
        weights = {"Machine Chest Supported Row": {"history": hist, "current_weight": 130}}
        for fatigue in (None, 55, 80):
            with patch("weights.load_weights", return_value=weights), \
                 patch("deload.get_cached_fatigue_score", return_value=fatigue):
                data = self.json(self.get("/api/seance_data?date=2088-09-25&session_name=Pull%20A"))
            by = data["prescriptions_by_session"]
            self.assertEqual(by["Pull A"]["Machine Chest Supported Row"],
                             {"sets": 3, "rep_min": 6, "rep_max": 10, "note": None}, fatigue)
            self.assertEqual(by["Push B"]["Machine Chest Supported Row"]["sets"], 2, fatigue)
            self.assertEqual(data["full_program"]["Pull A"]["Machine Chest Supported Row"], "3x6-10")

    def test_four_sets_in_programme_are_not_capped_to_three(self):
        self._program({"Lundi": {"Bench Press": "4x6-8"}})
        data = self.json(self.get("/api/seance_data?date=2088-09-25"))
        self.assertEqual(data["full_program"]["Lundi"]["Bench Press"], "4x6-8")
        self.assertEqual(data["prescriptions_by_session"]["Lundi"]["Bench Press"]["sets"], 4)
