"""POST /api/nutrition/add — jour du repas (lot 6i, carnet) : date explicite ou logged_at du client."""
import os
import sys
import unittest
from unittest.mock import patch

from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db
from routes.nutrition_entries import nutrition_bp

TODAY = "2026-12-08"


class NutritionAddDateTests(unittest.TestCase):
    def setUp(self):
        self.inserted = []
        self.patches = [
            patch("utils._today_mtl", return_value=TODAY),
            patch("nutrition._today_mtl", return_value=TODAY),
            patch.object(db, "insert_nutrition_entry", side_effect=lambda e: self.inserted.append(e) or e),
            patch("nutrition.get_today_totals", return_value={}),
            patch("readiness.invalidate_cache"),
        ]
        for p in self.patches:
            p.start()
        app = Flask(__name__)
        app.register_blueprint(nutrition_bp)
        self.client = app.test_client()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()

    def post(self, **extra):
        return self.client.post("/api/nutrition/add", json={"nom": "Pâtes", "calories": 600, **extra})

    def test_meal_at_23h_replayed_after_midnight_stays_on_its_day(self):
        r = self.post(logged_at="2026-12-08T04:30:00Z")          # 23 h 30 à Montréal le 7
        self.assertEqual(r.status_code, 200)
        self.assertEqual((self.inserted[-1]["date"], self.inserted[-1]["heure"]), ("2026-12-07", "23:30"))
        self.post(logged_at="2026-12-07T23:05:00-05:00")
        self.assertEqual((self.inserted[-1]["date"], self.inserted[-1]["heure"]), ("2026-12-07", "23:05"))

    def test_explicit_date_wins_and_default_is_today(self):
        self.post(date="2026-12-05", logged_at="2026-12-08T04:30:00Z")
        self.assertEqual(self.inserted[-1]["date"], "2026-12-05")
        self.post()
        self.assertEqual(self.inserted[-1]["date"], TODAY)

    def test_invalid_or_future_is_refused_never_guessed(self):
        for extra in ({"logged_at": "2026-12-07T23:05:00"},           # sans fuseau
                      {"logged_at": "hier"}, {"date": "07/12/2026"}, {"date": 20261207},
                      {"date": "2026-12-09"}, {"logged_at": "2026-12-09T15:00:00Z"}):
            self.assertEqual(self.post(**extra).status_code, 422, extra)
        self.assertEqual(self.inserted, [])


if __name__ == "__main__":
    unittest.main()
