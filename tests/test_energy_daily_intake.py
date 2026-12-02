"""Bilan énergétique du jour — aucun repas saisi = apport inconnu, jamais un déficit inventé.

Avant : intake = 0 → balance = −TDEE → « deficit_severe » (« Déficit sévère » côté iOS).
"""
import os
import sys
import unittest
from contextlib import ExitStack
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import energy

DAY = "2026-12-01"


def _compute(nutrition_entries):
    with ExitStack() as s:
        s.enter_context(patch.object(energy, "get_nutrition_time_context",
                                     return_value={"is_too_early": False, "progress": 1.0}))
        s.enter_context(patch.object(energy.db, "get_profile",
                                     return_value={"weight": 180, "height": 180, "age": 30, "sex": "m", "goal": "maintain"}))
        s.enter_context(patch.object(energy.db, "get_body_weight_logs", return_value=[]))
        s.enter_context(patch.object(energy, "_eat_from_workouts", return_value=[]))
        s.enter_context(patch.object(energy, "_eat_from_cardio", return_value=[]))
        s.enter_context(patch.object(energy.db, "get_recovery_logs", return_value=[{"date": DAY, "steps": 8000}]))
        s.enter_context(patch.object(energy.db, "get_nutrition_entries", return_value=nutrition_entries))
        s.enter_context(patch("tdee.compute_target_calories", return_value=2500))
        return energy.compute_energy_daily(DAY)


class EnergyDailyIntakeTests(unittest.TestCase):
    def test_no_meal_gives_null_intake_balance_and_status(self):
        data = _compute([])
        self.assertGreater(data["tdee"], 700)          # le cas qui produisait « déficit sévère »
        self.assertIsNone(data["intake"])
        self.assertIsNone(data["balance"])
        self.assertIsNone(data["balance_status"])

    def test_meals_give_real_balance(self):
        data = _compute([{"calories": 1500}, {"calories": 900}])
        self.assertEqual(data["intake"], 2400)
        self.assertEqual(data["balance"], 2400 - data["tdee"])
        self.assertIsNotNone(data["balance_status"])


if __name__ == "__main__":
    unittest.main()
