"""GET /api/health/journal — onglet Journal (lot 7)."""
import os
import sys
import unittest
from datetime import date, timedelta
from unittest.mock import patch

from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db
import health_journal as hj
from routes.wellness_recovery import wellness_recovery_bp

TODAY = "2026-12-07"     # lundi


def _d(n):
    return (date.fromisoformat(TODAY) - timedelta(days=n)).isoformat()


def rows(n=61, **vals):
    """n jours (aujourd'hui compris), mêmes valeurs ; vals = {champ: valeur ou fn(i)}."""
    out = []
    for i in range(n):
        r = {"date": _d(i)}
        for k, v in vals.items():
            r[k] = v(i) if callable(v) else v
        out.append(r)
    return out


def tile(out, key):
    return next(t for t in out["items"] if t["key"] == key)


class TilesTests(unittest.TestCase):
    def test_delta_on_displayed_numbers(self):
        # 30 derniers jours : 37 ms ; 30 précédents : 35 ms → « +2 ms », HRV en hausse = favorable.
        out = hj.compute_tiles(TODAY, rows(hrv=lambda i: 37.0 if i < 30 else 35.0))
        t = tile(out, "hrv")
        self.assertEqual((t["value_text"], t["delta_text"], t["tone"]), ("37 ms", "+2 ms", "favorable"))
        self.assertEqual(out["title"], "30 derniers jours vs les 30 précédents")

    def test_sleep_minutes_and_unfavorable(self):
        out = hj.compute_tiles(TODAY, rows(sleep_hours=lambda i: 6.8 if i < 30 else 7.0))
        t = tile(out, "sleep_hours")
        self.assertEqual((t["value_text"], t["delta_text"], t["tone"]), ("6 h 48", "−12 min", "unfavorable"))

    def test_resting_hr_up_is_unfavorable(self):
        t = tile(hj.compute_tiles(TODAY, rows(resting_hr=lambda i: 77.0 if i < 30 else 75.0)), "resting_hr")
        self.assertEqual((t["value_text"], t["delta_text"], t["tone"]), ("77 bpm", "+2 bpm", "unfavorable"))

    def test_stable_when_rounded_delta_is_zero(self):
        t = tile(hj.compute_tiles(TODAY, rows(hrv=lambda i: 37.2 if i < 30 else 36.9)), "hrv")
        self.assertEqual((t["delta_text"], t["tone"]), ("stable", "neutral"))

    def test_steps_window_excludes_today(self):
        # Aujourd'hui 500 pas (journée en cours) : ignoré. Fenêtre = J-1..J-30 vs J-31..J-60.
        r = rows(n=62, steps=lambda i: 500.0 if i == 0 else (14285.0 if i <= 30 else 12000.0))
        t = tile(hj.compute_tiles(TODAY, r), "steps")
        self.assertEqual(t["value_text"], "14 285 pas")
        self.assertEqual(t["delta_text"], "+2 285 pas")

    def test_invalid_nights_excluded(self):
        r = rows(sleep_hours=lambda i: 2.0 if i < 20 else 7.0)    # 20 nuits < 3 h → 10 mesurées
        t = tile(hj.compute_tiles(TODAY, r), "sleep_hours")
        self.assertIsNone(t["value_text"])
        self.assertEqual((t["reason"], t["reason_text"]), ("insufficient_data", "Pas assez de mesures (10/14 jours)"))

    def test_insufficient_current_window_never_invented(self):
        t = tile(hj.compute_tiles(TODAY, rows(n=13, hrv=40.0)), "hrv")
        self.assertEqual((t["value_text"], t["delta_text"], t["reason"]), (None, None, "insufficient_data"))

    def test_insufficient_previous_window_keeps_value_without_delta(self):
        t = tile(hj.compute_tiles(TODAY, rows(n=40, hrv=40.0)), "hrv")     # 10 jours précédents
        self.assertEqual((t["value_text"], t["delta_text"], t["reason"]), ("40 ms", None, "insufficient_previous"))
        self.assertEqual(t["reason_text"], "Pas assez de mesures sur les 30 jours précédents (10/14 jours)")

    def test_tile_opens_indicator(self):
        out = hj.compute_tiles(TODAY, [])
        self.assertEqual([t["indicator_key"] for t in out["items"]], ["sleep_hours", "hrv", "resting_hr", "steps"])


class DaysTests(unittest.TestCase):
    FULL = {"sleep_hours": 6.0, "hrv": 37.0, "resting_hr": 75.0, "steps": 14285}

    def keys(self, item):
        return [b["key"] for b in item["badges"]]

    def test_summary_and_date_text(self):
        out = hj.compute_days(TODAY, 3, [dict(self.FULL, date=_d(1))], [{"date": _d(1), "estimated": False}])
        self.assertEqual([i["date"] for i in out["items"]], [TODAY, _d(1), _d(2)])
        d1 = out["items"][1]
        self.assertEqual(d1["date_text"], "Dim. 6 déc.")
        self.assertEqual(d1["summary_text"], "6 h 00 · HRV 37 · FC 75 · 14 285 pas")
        self.assertEqual(self.keys(d1), ["healthkit"])
        self.assertTrue(all(i["editable"] for i in out["items"]))

    def test_manual_fields_badge(self):
        r = dict(self.FULL, date=_d(1), manual_fields=["hrv", "soreness"])
        item = hj.compute_days(TODAY, 2, [r], [{"date": _d(1)}])["items"][1]
        self.assertEqual(item["badges"][0], {"key": "manual", "text": "Corrigé à la main", "tone": "neutral"})

    def test_incomplete_and_meals_missing(self):
        item = hj.compute_days(TODAY, 2, [{"date": _d(1), "steps": 9000}], [])["items"][1]
        self.assertEqual(self.keys(item), ["healthkit", "incomplete", "meals_missing"])
        self.assertEqual([b["text"] for b in item["badges"][1:]], ["Données incomplètes", "Repas non saisis"])

    def test_today_steps_and_meals_not_missing_yet(self):
        r = {"date": TODAY, "sleep_hours": 7.0, "hrv": 40.0}
        item = hj.compute_days(TODAY, 1, [r], [])["items"][0]
        self.assertEqual(self.keys(item), ["healthkit"])

    def test_estimated_nutrition(self):
        item = hj.compute_days(TODAY, 2, [dict(self.FULL, date=_d(1))], [{"date": _d(1), "estimated": True}])["items"][1]
        self.assertIn({"key": "nutrition_estimated", "text": "Nutrition estimée", "tone": "neutral"}, item["badges"])

    def test_day_without_row(self):
        item = hj.compute_days(TODAY, 3, [], [{"date": _d(2)}])["items"][2]
        self.assertEqual(item["summary_text"], "Aucune mesure")
        self.assertEqual(self.keys(item), ["incomplete"])
        self.assertTrue(item["editable"])


class BodyTests(unittest.TestCase):
    def item(self, out, key):
        return next(i for i in out["items"] if i["key"] == key)

    def test_trend_over_30_days_in_lbs(self):
        logs = [{"date": _d(25), "poids": 177.1, "body_fat": 18.5, "waist_cm": 91.0},
                {"date": _d(2), "poids": 175.9, "body_fat": 18.5, "waist_cm": 90.5},
                {"date": _d(40), "poids": 180.0}]                       # hors fenêtre : ignoré pour la tendance
        out = hj.compute_body(TODAY, logs)
        self.assertEqual(out["title"], "Composition corporelle")
        w = self.item(out, "weight")
        self.assertEqual((w["value_text"], w["date_text"], w["delta_text"]), ("175,9 lbs", "Mesuré le 5 déc.", "−1,2 lbs en 30 jours"))
        self.assertEqual(self.item(out, "body_fat")["delta_text"], "stable")
        self.assertEqual(self.item(out, "waist_cm")["value_text"], "90,5 cm")
        self.assertEqual(self.item(out, "waist_cm")["delta_text"], "−0,5 cm en 30 jours")

    def test_kg(self):
        w = self.item(hj.compute_body(TODAY, [{"date": _d(1), "poids": 175.9}], "kg"), "weight")
        self.assertEqual(w["value_text"], "79,8 kg")

    def test_single_measure_no_trend_never_invented(self):
        out = hj.compute_body(TODAY, [{"date": "2026-11-10", "poids": 175.9, "body_fat": 18.5, "waist_cm": 91.0}])
        w = self.item(out, "weight")
        self.assertEqual((w["value_text"], w["delta_text"], w["reason"]), ("175,9 lbs", None, "insufficient_data"))
        self.assertEqual(w["reason_text"], "Pas assez de mesures sur 30 jours (1/2)")

    def test_no_measure(self):
        w = self.item(hj.compute_body(TODAY, []), "weight")
        self.assertEqual((w["value_text"], w["reason"], w["reason_text"]), (None, "no_measure", "Aucune mesure"))


class RouteTests(unittest.TestCase):
    def setUp(self):
        app = Flask(__name__)
        app.register_blueprint(wellness_recovery_bp)
        self.client = app.test_client()
        self.p = [patch.object(hj, "_today_mtl", return_value=TODAY),
                  patch.object(db, "get_body_weight_logs", return_value=[{"date": _d(1), "weight": 175.9}])]
        for p in self.p:
            p.start()

    def tearDown(self):
        for p in self.p:
            p.stop()

    def test_payload(self):
        with patch.object(db, "get_recovery_logs", return_value=rows(hrv=40.0)) as g, \
             patch.object(db, "get_nutrition_daily_full", return_value=[]):
            body = self.client.get("/api/health/journal").get_json()
        self.assertEqual(g.call_count, 1)                     # une seule lecture pour les deux sections
        self.assertEqual(len(body["days"]["data"]["items"]), 30)
        self.assertEqual(tile(body["tiles"]["data"], "hrv")["delta_text"], "stable")
        self.assertEqual(body["note"], hj.NOTE)

    def test_nutrition_failure_spares_tiles(self):
        with patch.object(db, "get_recovery_logs", return_value=rows(hrv=40.0)), \
             patch.object(db, "get_nutrition_daily_full", side_effect=RuntimeError("down")):
            body = self.client.get("/api/health/journal?days=7").get_json()
        self.assertIn("data", body["tiles"])
        self.assertEqual(body["days"]["error"], "days_unavailable")

    def test_recovery_failure_is_explicit(self):
        with patch.object(db, "get_recovery_logs", side_effect=RuntimeError("down")), \
             patch.object(db, "get_nutrition_daily_full", return_value=[]):
            body = self.client.get("/api/health/journal").get_json()
        self.assertEqual((body["tiles"]["error"], body["days"]["error"]), ("tiles_unavailable", "days_unavailable"))

    def test_bad_params(self):
        for q in ("days=0", "days=91", "days=abc", "unit=st"):
            self.assertEqual(self.client.get(f"/api/health/journal?{q}").status_code, 400)

    def test_body_section_and_unit(self):
        with patch.object(db, "get_recovery_logs", return_value=[]), \
             patch.object(db, "get_nutrition_daily_full", return_value=[]):
            body = self.client.get("/api/health/journal?unit=kg").get_json()
        self.assertEqual(body["body"]["data"]["items"][0]["value_text"], "79,8 kg")   # weight → poids normalisé

    def test_body_failure_spares_others(self):
        with patch.object(db, "get_recovery_logs", return_value=rows(hrv=40.0)), \
             patch.object(db, "get_nutrition_daily_full", return_value=[]), \
             patch.object(db, "get_body_weight_logs", side_effect=RuntimeError("down")):
            body = self.client.get("/api/health/journal").get_json()
        self.assertEqual(body["body"]["error"], "body_unavailable")
        self.assertIn("data", body["tiles"])
        self.assertIn("data", body["days"])


if __name__ == "__main__":
    unittest.main()
