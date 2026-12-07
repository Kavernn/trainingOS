"""GET /api/health/advice — lectures strictes, 503 explicite, séance prévue via le planning."""
import os
import sys
import unittest
from unittest.mock import patch

from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))
sys.path.insert(0, os.path.dirname(__file__))

import correlations
import db
import health_advice
import personal_normals
import planner
from routes.wellness_recovery import wellness_recovery_bp
from test_health_advice import TODAY, nutrition, readiness, recovery


class HealthAdviceRouteTests(unittest.TestCase):
    def setUp(self):
        rec = recovery({0: {"hrv": 38}, 1: {"hrv": 39}, 2: {"hrv": 40}})
        self.patches = [
            patch.object(db, "get_recovery_logs", return_value=rec),
            patch.object(db, "get_nutrition_daily_full", return_value=nutrition()),
            patch.object(correlations, "_strict_rows", return_value=readiness()),
            patch.object(correlations, "get_correlations", return_value={"correlations": []}),
            patch.object(planner, "load_program", return_value={"Push A": {}}),
            patch.object(planner, "day_kind", return_value={"planned_morning": 'Push A', "planned_evening": None, "logged": [], "is_training_day": True}),
            patch("nutrition.resolve_daily_target", return_value={"calories": 2600.0, "proteines": 180.0}),
            patch.object(health_advice, "_today_mtl", return_value=TODAY),
            patch.object(personal_normals, "_today_mtl", return_value=TODAY),
        ]
        self.mocks = [p.start() for p in self.patches]
        app = Flask(__name__)
        app.register_blueprint(wellness_recovery_bp)
        self.client = app.test_client()

    def tearDown(self):
        for p in self.patches:
            p.stop()

    def test_returns_advice(self):
        r = self.client.get("/api/health/advice")
        self.assertEqual(r.status_code, 200)
        body = r.get_json()
        self.assertEqual([a["rule_id"] for a in body["advice"]], ["recovery_streak_3"])
        self.assertTrue(body["training_today"])
        self.assertEqual(body["missing_data"], [])

    def test_rest_day_from_day_kind(self):
        with patch.object(planner, "day_kind", return_value={"planned_morning": None, "planned_evening": None, "logged": [], "is_training_day": False}):
            body = self.client.get("/api/health/advice").get_json()
        self.assertFalse(body["training_today"])
        self.assertEqual(body["advice"], [])
        with patch.object(planner, "day_kind", return_value={"planned_morning": None, "planned_evening": 'Core', "logged": [], "is_training_day": True}):
            self.assertTrue(self.client.get("/api/health/advice").get_json()["training_today"])   # séance du soir

    def test_day_kind_failure_is_503(self):
        with patch.object(planner, "day_kind", side_effect=RuntimeError("down")):
            self.assertEqual(self.client.get("/api/health/advice").status_code, 503)

    def test_db_errors_are_503(self):
        for target, name in ((db, "get_recovery_logs"), (db, "get_nutrition_daily_full"),
                             (correlations, "_strict_rows")):
            with self.subTest(name), patch.object(target, name, side_effect=RuntimeError("down")):
                r = self.client.get("/api/health/advice")
                self.assertEqual(r.status_code, 503)
                self.assertEqual(r.get_json()["error"], "advice_unavailable")
        with patch.object(planner, "load_program", return_value={}):
            self.assertEqual(self.client.get("/api/health/advice").status_code, 503)

    def test_no_cache_meals_caught_up_next_call(self):
        # Repas d'hier rattrapés le lendemain : l'appel suivant ne renvoie plus le conseil.
        nut = self.mocks[1]
        nut.return_value = nutrition(yesterday=(1200, 80))
        first = self.client.get("/api/health/advice").get_json()
        self.assertIn("protein_low_yesterday", [a["rule_id"] for a in first["advice"]])
        nut.return_value = nutrition(yesterday=(2600, 180))
        second = self.client.get("/api/health/advice").get_json()
        self.assertNotIn("protein_low_yesterday", [a["rule_id"] for a in second["advice"]])
        self.assertNotIn("calories_low_yesterday", [a["rule_id"] for a in second["advice"]])
        nut.return_value = nutrition(yesterday=None)
        self.assertIn("meals_yesterday", self.client.get("/api/health/advice").get_json()["missing_data"])

    def test_correlations_error_degrades_explicitly(self):
        with patch.object(correlations, "get_correlations", side_effect=RuntimeError("down")):
            r = self.client.get("/api/health/advice")
        self.assertEqual(r.status_code, 200)
        self.assertFalse(r.get_json()["correlations_available"])


if __name__ == "__main__":
    unittest.main()
