"""planner.day_kind (source unique entraînement / repos) et pénalité d'énergie active sur la veille."""
import os
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import correlations
import db
import planner
import readiness

TODAY, YESTERDAY = "2026-12-07", "2026-12-06"
PROGRAM = {"Push A": {"session_type": "moderate"}, "Legs B": {"session_type": "heavy"},
           "Core": {"session_type": "light"}, "Récup active": {"session_type": "recovery"}}


def _rows(table_rows):
    """_strict_rows simulé : table → lignes (filtre gte ignoré, day_kind filtre la date exacte)."""
    return lambda table, cols, cutoff: table_rows.get(table, [])


class DayKindTests(unittest.TestCase):
    def kind(self, schedule, changes, logged):
        with patch.object(db, "get_relational_week_schedule", return_value=schedule), \
             patch.object(db, "get_evening_week_schedule", return_value={}), \
             patch.object(db, "get_planning_changes", return_value=changes), \
             patch.object(correlations, "_strict_rows", side_effect=_rows({"workout_sessions": logged})):
            return planner.day_kind(YESTERDAY, PROGRAM)          # 2026-12-06 = dimanche

    def test_moved_session_not_logged_is_training(self):
        k = self.kind({"Dim": "Repos"}, {YESTERDAY: {"morning": "Legs B"}}, [])
        self.assertEqual(k["planned_morning"], "Legs B")
        self.assertEqual(k["logged"], [])
        self.assertTrue(k["is_training_day"])

    def test_bonus_session_logged_on_rest_day_is_training(self):
        k = self.kind({"Dim": "Repos"}, {}, [{"date": YESTERDAY, "session_name": "Core"},
                                             {"date": TODAY, "session_name": "Push A"}])
        self.assertIsNone(k["planned_morning"])
        self.assertEqual(k["logged"], ["Core"])                  # séance d'un autre jour ignorée
        self.assertTrue(k["is_training_day"])

    def test_planned_recovery_session_is_rest_day(self):
        k = self.kind({"Dim": "Récup active"}, {}, [])
        self.assertEqual(k["planned_morning"], "Récup active")
        self.assertFalse(k["is_training_day"])

    def test_logged_recovery_session_is_rest_day(self):
        k = self.kind({"Dim": "Repos"}, {}, [{"date": YESTERDAY, "session_name": "Dimanche Récup active"}])
        self.assertFalse(k["is_training_day"])

    def test_bonus_outside_program_on_recovery_day_is_training(self):
        k = self.kind({"Dim": "Récup active"}, {}, [{"date": YESTERDAY, "session_name": "Bonus"}])
        self.assertTrue(k["is_training_day"])

    def test_session_without_type_raises(self):
        with self.assertRaises(RuntimeError):
            with patch.object(db, "get_relational_week_schedule", return_value={"Dim": "Push A"}), \
                 patch.object(db, "get_evening_week_schedule", return_value={}), \
                 patch.object(db, "get_planning_changes", return_value={}), \
                 patch.object(correlations, "_strict_rows", side_effect=_rows({"workout_sessions": []})):
                planner.day_kind(YESTERDAY, {"Push A": {}})

    def test_rest_day(self):
        k = self.kind({"Dim": "Repos"}, {}, [{"date": TODAY, "session_name": "Push A"}])
        self.assertFalse(k["is_training_day"])

    def test_failed_reads_raise(self):
        with self.assertRaises(RuntimeError):
            planner.day_kind(YESTERDAY, {})                       # programme indisponible
        with patch.object(db, "get_relational_week_schedule", return_value={}), \
             patch.object(db, "get_evening_week_schedule", return_value={}), \
             patch.object(db, "get_planning_changes", return_value={}), \
             patch.object(correlations, "_strict_rows", side_effect=RuntimeError("workout_sessions unavailable")):
            with self.assertRaises(RuntimeError):
                planner.day_kind(YESTERDAY, PROGRAM)


class ActiveEnergyOnYesterdayTests(unittest.TestCase):
    def modifier(self, recovery, kind=None, kind_error=None):
        with patch.object(readiness, "_today_mtl", return_value=TODAY), \
             patch.object(correlations, "_strict_rows", side_effect=_rows({"recovery_logs": recovery})), \
             patch.object(planner, "day_kind", return_value=kind, side_effect=kind_error) as dk:
            return readiness._active_energy_modifier(), dk

    def test_penalty_on_yesterday_rest_day(self):
        out, dk = self.modifier([{"date": YESTERDAY, "active_energy": 919}], {"is_training_day": False})
        self.assertEqual(out, (0.95, True, "penalty"))
        dk.assert_called_once_with(YESTERDAY)

    def test_no_penalty_when_yesterday_was_training(self):
        for ae in (1414, 300):                       # lot 6i : le jour d'entraînement se dit, même sous 800
            out, _ = self.modifier([{"date": YESTERDAY, "active_energy": ae}], {"is_training_day": True})
            self.assertEqual(out, (1.0, False, "training_day"), ae)

    def test_today_energy_does_not_count(self):
        out, _ = self.modifier([{"date": TODAY, "active_energy": 3000},
                                {"date": YESTERDAY, "active_energy": 500}], {"is_training_day": False})
        self.assertEqual(out, (1.0, False, "below_limit"))
        out, _ = self.modifier([{"date": TODAY, "active_energy": 3000}], {"is_training_day": False})
        self.assertEqual(out, (1.0, False, "no_measure"))

    def test_failed_read_is_unavailable_and_visible(self):
        with self.assertLogs("trainingos.readiness", level="WARNING"):
            (mult, applied, reason), _ = self.modifier([{"date": YESTERDAY, "active_energy": 919}],
                                                       kind_error=RuntimeError("planning down"))
        self.assertEqual((mult, applied, reason), (1.0, None, "unavailable"))
        comps = readiness._components([], 80.0, {}, [], 80.0, ae_mult=mult, ae_applied=applied, ae_reason=reason)
        ae = next(c for c in comps if c["key"] == "active_energy")
        self.assertEqual(ae["flag"], "active_energy_unavailable")
        self.assertIsNone(ae["impact"])
        self.assertIsNone(ae["side"])

    def test_active_energy_label_follows_yesterday(self):
        """Règle 1 (lot 6i) : libellé selon day_kind(hier) ; pénalité → libellé actuel."""
        import health_today
        cases = {(1.0, False, "training_day"): "Énergie active d'hier : aucun effet (jour d'entraînement)",
                 (1.0, False, "below_limit"):  "Énergie active d'hier : aucun effet",
                 (1.0, False, "no_measure"):   "Énergie active d'hier : aucun effet (pas de mesure)",
                 (1.0, None, "unavailable"):   "Énergie active d'hier : indisponible",
                 (0.95, True, "penalty"):      "Énergie active d'hier (jour de repos) : −4,0 pts"}
        for (mult, applied, reason), text in cases.items():
            comps = readiness._components([], 80.0, {}, [], 80.0, ae_mult=mult, ae_applied=applied, ae_reason=reason)
            ae = next(c for c in comps if c["key"] == "active_energy")
            self.assertEqual(health_today.component_phrase(ae, {}), text, reason)

    def test_penalty_label_in_weighs(self):
        import health_today
        comps = readiness._components([], 80.0, {}, [], 80.0, ae_mult=0.95, ae_applied=True, ae_reason="penalty")
        rec = health_today.build_recovery({"score": 76, "verdict": "go", "verdict_label": "Prêt",
                                           "components": comps, "normal": None}, {}, None)
        self.assertEqual(rec["weighs"], ["Énergie active d'hier (jour de repos) : −4,0 pts"])

if __name__ == "__main__":
    unittest.main()
