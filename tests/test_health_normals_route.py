"""GET /api/health/normals — normale par indicateur pour une date."""
import os
import sys
import unittest
from datetime import date, timedelta
from unittest.mock import MagicMock, patch

from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db
import personal_normals
from routes.wellness_recovery import wellness_recovery_bp

TODAY = "2026-12-01"


class HealthNormalsRouteTests(unittest.TestCase):
    def setUp(self):
        rows = [{"date": (date.fromisoformat(TODAY) - timedelta(days=i)).isoformat(), "hrv": 50.0 + (i % 2) * 4}
                for i in range(0, 20)]
        self.patches = [
            patch.object(db, "get_recovery_logs", return_value=rows),
            patch.object(db, "get_nutrition_daily_full", return_value=[]),
            patch("routes.wellness_recovery._today_mtl", return_value=TODAY),
            patch.object(personal_normals, "_today_mtl", return_value=TODAY),
        ]
        for p in self.patches:
            p.start()
        app = Flask(__name__)
        app.register_blueprint(wellness_recovery_bp)
        self.client = app.test_client()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()

    def test_returns_each_indicator_for_date(self):
        r = self.client.get("/api/health/normals?date=2026-11-30")
        self.assertEqual(r.status_code, 200)
        body = r.get_json()
        self.assertEqual(body["date"], "2026-11-30")
        hrv = next(i for i in body["indicators"] if i["key"] == "hrv")
        self.assertEqual(hrv["reference_days"], 18)             # J-1..J-18 seulement (J-0 = aujourd'hui)
        self.assertEqual(set(hrv), {"key", "label", "unit", "value", "normal", "status", "reference_days", "reason"})
        self.assertEqual(len(body["indicators"]), 14)

    def test_defaults_to_today(self):
        self.assertEqual(self.client.get("/api/health/normals").get_json()["date"], TODAY)

    def test_invalid_or_future_date_rejected(self):
        self.assertEqual(self.client.get("/api/health/normals?date=nope").status_code, 400)
        self.assertEqual(self.client.get("/api/health/normals?date=2026-12-02").status_code, 400)

    def test_db_error_is_503_never_insufficient_history(self):
        for target in ("get_recovery_logs", "get_nutrition_daily_full"):
            with self.subTest(source=target), patch.object(db, target, side_effect=RuntimeError("down")):
                r = self.client.get("/api/health/normals?date=2026-11-30")
                self.assertEqual(r.status_code, 503)
                self.assertEqual(r.get_json()["error"], "normals_unavailable")

    def test_reads_are_strict(self):
        self.client.get("/api/health/normals")
        db.get_recovery_logs.assert_called_once()
        self.assertTrue(db.get_recovery_logs.call_args.kwargs["strict"])
        self.assertTrue(db.get_nutrition_daily_full.call_args.kwargs["strict"])


class StrictReadsTests(unittest.TestCase):
    """strict=True : erreur base → exception ; strict=False garde l'ancien [] (autres lecteurs)."""

    def test_strict_raises_default_swallows(self):
        import db_body, db_core, db_stats
        boom = MagicMock()
        boom.table.side_effect = RuntimeError("down")
        with patch.object(db_core, "_client", boom), patch.object(db_core, "MODE", "ONLINE"), \
             patch.object(db_core, "_is_disconnect", return_value=False):
            self.assertEqual(db_body.get_recovery_logs(), [])
            self.assertEqual(db_stats.get_nutrition_daily_full(), [])
            with self.assertRaises(RuntimeError):
                db_body.get_recovery_logs(strict=True)
            with self.assertRaises(RuntimeError):
                db_stats.get_nutrition_daily_full(strict=True)


if __name__ == "__main__":
    unittest.main()
