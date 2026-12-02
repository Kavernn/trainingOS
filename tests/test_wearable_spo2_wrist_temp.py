"""Synchro wearable — SpO2 et température du poignet enregistrées (migration 118).

Avant : /api/wearable/sync ignorait les deux clés ; aucune valeur n'était jamais persistée.
"""
import os
import sys
import unittest
from unittest.mock import patch

from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db
import db_body
import wearable
from routes.wellness_recovery import wellness_recovery_bp

DAY = "2026-12-01"


class WearableSpo2WristTempTests(unittest.TestCase):
    def setUp(self):
        self.rows = {}
        get = lambda limit=100: [dict(r) for r in self.rows.values()]
        def raw(data):
            self.rows[data["date"]] = dict(data)
            return True
        self.patches = [
            patch.object(db_body, "get_recovery_logs", get),
            patch.object(db_body, "_upsert_recovery_log_raw", raw),
            patch.object(db, "get_recovery_logs", get),
            patch.object(db, "upsert_recovery_log", db_body.upsert_recovery_log),
            patch.object(db, "merge_recovery_wearable", db_body.merge_recovery_wearable),
            patch.object(db, "get_cardio_logs", return_value=[]),
            patch("routes.wellness_recovery._today_mtl", return_value=DAY),
        ]
        for p in self.patches:
            p.start()
        app = Flask(__name__)
        wearable.register_routes(app)
        app.register_blueprint(wellness_recovery_bp)
        self.client = app.test_client()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()

    def test_sync_persists_spo2_and_absolute_wrist_temp(self):
        r = self.client.post("/api/wearable/sync", json={"date": DAY, "spo2": 96.4, "wrist_temp": 36.92, "steps": 100})
        self.assertEqual(r.status_code, 200)
        self.assertIn("spo2", r.get_json()["synced_metrics"])
        self.assertEqual(self.rows[DAY]["spo2"], 96.4)
        self.assertEqual(self.rows[DAY]["wrist_temp"], 36.92)   # absolue, jamais un écart

    def test_checkin_keeps_synced_values(self):
        self.client.post("/api/wearable/sync", json={"date": DAY, "spo2": 97.0, "wrist_temp": 36.5})
        r = self.client.post("/api/log_recovery", json={"date": DAY, "sleep_quality": 7})
        self.assertEqual(r.status_code, 200, r.get_json())
        self.assertEqual(self.rows[DAY]["spo2"], 97.0)
        self.assertEqual(self.rows[DAY]["wrist_temp"], 36.5)

    def test_hk_fields_include_new_columns(self):
        self.assertIn("spo2", db_body.HK_RECOVERY_FIELDS)
        self.assertIn("wrist_temp", db_body.HK_RECOVERY_FIELDS)


if __name__ == "__main__":
    unittest.main()
