"""Lot 5c — recovery_score des résumés santé = readiness persistée du jour (readiness_daily).

compute_recovery_score (deuxième score, propres poids) est supprimé : un jour sans readiness
n'a pas de recovery_score (clé absente), jamais un score recalculé ailleurs.
"""
import os
import sys
import unittest
from contextlib import ExitStack
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import health_data

TODAY = "2026-12-06"
READINESS = [{"date": "2026-12-04", "score": 71}, {"date": TODAY, "score": 64}]
RECOVERY = [{"date": TODAY, "hrv": 40, "sleep_hours": 7.0, "soreness": 2},
            {"date": "2026-12-05", "hrv": 55, "sleep_hours": 8.0, "soreness": 1}]


class RecoveryScoreFromReadinessTests(unittest.TestCase):
    def setUp(self):
        self.stack = ExitStack()
        for p in (patch.object(health_data, "_today_mtl", return_value=TODAY),
                  patch.object(health_data.db, "get_recovery_logs", return_value=RECOVERY),
                  patch.object(health_data, "load_body_weight", return_value=[]),
                  patch.object(health_data, "_load_cardio_log", return_value=[]),
                  patch.object(health_data, "load_sessions", return_value={}),
                  patch.object(health_data, "_nutrition_totals", return_value={})):
            self.stack.enter_context(p)
        self.history = self.stack.enter_context(
            patch.object(health_data.db, "get_readiness_history", return_value=READINESS))

    def tearDown(self):
        self.stack.close()

    def test_function_is_gone(self):
        self.assertFalse(hasattr(health_data, "compute_recovery_score"))

    def test_daily_summary_uses_readiness_of_that_day(self):
        self.assertEqual(health_data.get_daily_health_summary(TODAY)["recovery_score"], 64.0)

    def test_day_without_readiness_has_no_score_even_with_recovery_data(self):
        day = health_data.get_daily_health_summary("2026-12-05")
        self.assertEqual(day["hrv"], 55)
        self.assertNotIn("recovery_score", day)

    def test_weekly_reads_readiness_once(self):
        week = health_data.get_weekly_health_summary(days=3)
        self.assertEqual([d.get("recovery_score") for d in week], [64.0, None, 71.0])
        self.assertEqual(self.history.call_count, 1)


if __name__ == "__main__":
    unittest.main()
