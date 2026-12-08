"""Badge effectif (décision Vince 2026-12-08) : prescription du programme actif, sinon défaut catalogue."""
import os, sys
from unittest.mock import patch
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from conftest import BaseRouteTest
from exercise_taxonomy import effective_badge, prescribed_scheme

RDL = {"tracking_type": "reps", "weight_type": "barbell", "movement_pattern": "hinge",
       "default_scheme": "3x4-6", "load_profile": "compound_heavy"}
PULLUP = {"tracking_type": "reps", "weight_type": "bodyweight", "movement_pattern": "pull_vertical",
          "default_scheme": "3x8-12", "load_profile": "compound_hypertrophy"}
ACTIVE = {"Legs A": {"Romanian Deadlift": "3x6-10"}, "Pull B": {"Pull-Up": "3x5-8"},
          "Push A": {"Row": "4x6-8"}, "Push B": {"Row": "3x10-15"}}


def test_rule_on_real_cases():
    assert effective_badge("Romanian Deadlift", RDL, ACTIVE) == "compound_hypertrophy"   # Legs A 3x6-10
    assert effective_badge("Pull-Up", PULLUP, ACTIVE) == "compound_heavy"                # Pull B 3x5-8
    assert effective_badge("Hors programme", RDL, ACTIVE) == "compound_heavy"            # défaut catalogue
    assert effective_badge("Romanian Deadlift", RDL, {}) == "compound_heavy"             # aucun programme actif


def test_several_sessions_take_highest_rep_max():
    assert prescribed_scheme("Row", "3x8-12", ACTIVE) == "3x10-15"
    assert prescribed_scheme("Absent", "3x8-12", ACTIVE) == "3x8-12"


class TestReadersUseEffectiveBadge(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.store["inventory"]["Romanian Deadlift"] = {"id": "rdl", **RDL}
        self.patcher = patch("deload.active_program_session_schemes", return_value=ACTIVE)
        self.patcher.start()
        self.addCleanup(self.patcher.stop)

    def test_lookup_and_unknown_keeps_stored(self):
        from deload import effective_load_profile
        with self.app.test_request_context():
            self.assertEqual("compound_hypertrophy", effective_load_profile("Romanian Deadlift", "compound_heavy"))
            self.assertEqual("isolation", effective_load_profile("Inconnu", "isolation"))

    def test_catalogue_list_shows_effective(self):
        with patch.object(sys.modules["db"], "get_all_programs", return_value=[]):
            d = self.json(self.get("/api/catalogue"))
        rdl = next(e for e in d["exercises"] if e["name"] == "Romanian Deadlift")
        self.assertEqual("Hypertrophie", rdl["profile"]["label"])
        self.assertEqual("compound_heavy", self.store["inventory"]["Romanian Deadlift"]["load_profile"])  # colonne intacte

    def test_progression_increment_uses_effective(self):
        from progression import _get_increment, get_increment
        inv = {"Romanian Deadlift": {**RDL, "type": "barbell"}}
        with self.app.test_request_context():
            self.assertEqual(get_increment("", load_profile="compound_hypertrophy", equipment_type="barbell"),
                             _get_increment("Romanian Deadlift", inv))

    def test_deload_central_excludes_effective_heavy(self):
        """Fatigue centrale : pas de LOURD. RDL (colonne LOURD, effectif HYPER) reste ;
        Pull-Up (colonne HYPER, effectif LOURD) sort."""
        import deload
        self.store["inventory"]["Pull-Up"] = {"id": "pu", **PULLUP}
        weights = {"Romanian Deadlift": {"current_weight": 225, "load_profile": "compound_heavy"},
                   "Pull-Up": {"current_weight": 25, "load_profile": "compound_hypertrophy"}}
        with self.app.test_request_context():
            out = deload.calculer_poids_deload(weights, ["Romanian Deadlift", "Pull-Up"], fatigue_type="central",
                                               session_schemes=ACTIVE)
        self.assertIn("Romanian Deadlift", out)
        self.assertNotIn("Pull-Up", out)
