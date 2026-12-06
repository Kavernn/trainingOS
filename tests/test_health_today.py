"""GET /api/health/today — agrégat Santé « Aujourd'hui » (lot 5a).

Une section en panne n'efface pas les autres ; jour sans repas = no_meals sans score ;
la normale et le conseil d'un même indicateur affichent les mêmes chiffres.
"""
import os
import random
import sys
import unittest
from contextlib import ExitStack
from unittest.mock import patch

from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))
sys.path.insert(0, os.path.dirname(__file__))

import correlations
import db
import energy
import health_advice
import health_today
import personal_normals
import planner
import readiness
from health_advice import value_and_band
from routes.wellness_recovery import wellness_recovery_bp
from test_health_advice import TODAY, nutrition, readiness as readiness_rows, recovery

READINESS = {
    "score": 74, "verdict": "moderate", "verdict_label": "Modéré", "why": "…", "reason": None,
    "normal": {"mean": 80.0, "sd": 2.0, "low": 78.0, "high": 82.0, "reference_days": 30},
    "components": [
        {"key": "hrv", "impact": -6.2, "side": "weighs", "flag": None, "indicator": {"key": "hrv"}},
        {"key": "sleep_duration", "impact": 2.0, "side": "holds", "flag": None, "indicator": {"key": "sleep_hours"}},
        {"key": "acwr", "impact": 1.4, "side": "holds", "flag": None, "indicator": None},
        {"key": "active_energy", "impact": 0.0, "side": "holds", "flag": None, "indicator": None},
    ],
}


class HealthTodayRouteTests(unittest.TestCase):
    def setUp(self):
        rec = recovery({0: {"hrv": 38}, 1: {"hrv": 39}, 2: {"hrv": 40}})
        self.stack = ExitStack()
        for p in (
            patch.object(db, "get_recovery_logs", return_value=rec),
            patch.object(db, "get_nutrition_daily_full", return_value=nutrition()),
            patch.object(correlations, "_strict_rows", return_value=readiness_rows()),
            patch.object(correlations, "get_correlations", return_value={"correlations": []}),
            patch.object(planner, "load_program", return_value={"Push A": {}}),
            patch.object(planner, "sessions_for_date", return_value=("Push A", None)),
            patch("nutrition.resolve_daily_target", return_value={"calories": 2600.0, "proteines": 180.0}),
            patch.object(health_advice, "_today_mtl", return_value=TODAY),
            patch.object(health_today, "_today_mtl", return_value=TODAY),
            patch.object(personal_normals, "_today_mtl", return_value=TODAY),
            patch.object(readiness, "compute", return_value=READINESS),
            patch.object(energy, "get_nutrition_time_context", return_value={"is_too_early": False, "progress": 1.0}),
            patch.object(energy.db, "get_profile",
                         return_value={"weight": 180, "height": 180, "age": 30, "sex": "m", "goal": "maintain"}),
            patch.object(energy.db, "get_body_weight_logs", return_value=[]),
            patch.object(energy, "_eat_from_workouts", return_value=[]),
            patch.object(energy, "_eat_from_cardio", return_value=[]),
            patch("tdee.compute_target_calories", return_value=2500),
        ):
            self.stack.enter_context(p)
        self.meals = self.stack.enter_context(
            patch.object(energy.db, "get_nutrition_entries", return_value=[{"calories": 1500}, {"calories": 900}]))
        app = Flask(__name__)
        app.register_blueprint(wellness_recovery_bp)
        self.client = app.test_client()

    def tearDown(self):
        self.stack.close()

    def get(self):
        r = self.client.get("/api/health/today")
        self.assertEqual(r.status_code, 200)
        return r.get_json()

    def test_all_sections_present(self):
        body = self.get()
        self.assertEqual(body["date"], TODAY)
        for s in ("recovery", "advice", "normals", "energy"):
            self.assertIn("data", body[s], s)
        rec = body["recovery"]["data"]
        self.assertEqual((rec["score"], rec["verdict_label"]), (74, "Modéré"))
        self.assertEqual(rec["normal_text"], "Ta normale : 78–82")
        self.assertEqual(rec["yesterday_text"], "Hier : 82")
        self.assertEqual(len(rec["weighs"]), 1)
        self.assertTrue(rec["weighs"][0].startswith("HRV 38 ms, sous ta normale ("), rec["weighs"][0])
        self.assertTrue(rec["weighs"][0].endswith(" : −6,2 pts"))
        self.assertEqual(rec["holds"][1], "Charge d'entraînement : +1,4 pt")
        self.assertEqual(len(rec["holds"]), 2)                       # énergie active neutre retirée
        self.assertEqual([a["rule_id"] for a in body["advice"]["data"]["advice"]], ["recovery_streak_3"])
        names = {i["key"]: i["name"] for i in body["normals"]["data"]["items"]}
        self.assertEqual((names["steps"], names["active_energy"], names["hrv"]),
                         ("Pas (hier)", "Énergie active (hier)", "HRV"))
        en = body["energy"]["data"]
        self.assertEqual(en["state"], "ok")
        self.assertIn("Apports 2 400 kcal", en["detail"].replace(" ", " "))

    def test_one_failing_section_does_not_erase_the_others(self):
        with patch.object(readiness, "compute", side_effect=RuntimeError("boom")):
            body = self.get()
        self.assertEqual(body["recovery"]["error"], "recovery_unavailable")
        self.assertNotIn("data", body["recovery"])
        for s in ("advice", "normals", "energy"):
            self.assertIn("data", body[s], s)
        self.meals.side_effect = RuntimeError("supabase down")
        body = self.get()
        self.assertEqual(body["energy"]["error"], "energy_unavailable")   # jamais « aucun repas »
        self.assertIn("data", body["recovery"])

    def test_unreadable_profile_is_an_error_not_profile_incomplete(self):
        with patch.object(energy.db, "get_profile", return_value={}):
            body = self.get()
        self.assertEqual(body["energy"]["error"], "energy_unavailable")

    def test_day_without_meals(self):
        self.meals.return_value = []
        en = self.get()["energy"]["data"]
        self.assertEqual((en["state"], en["reason"], en["balance"]), ("no_meals", "no_meals", None))
        self.assertNotIn("score", en)

    def test_normal_and_advice_show_the_same_numbers(self):
        body = self.get()
        hrv = next(i for i in body["normals"]["data"]["items"] if i["key"] == "hrv")
        why = body["advice"]["data"]["advice"][0]["why"]
        self.assertIn(f"{hrv['value_text']} aujourd'hui ; normale {hrv['normal_text']}", why)
        self.assertIn(f"HRV {hrv['value_text']}, sous ta normale ({hrv['normal_text']})",
                      body["recovery"]["data"]["weighs"][0])

    def test_band_numbers_for_drawing(self):
        hrv = next(i for i in self.get()["normals"]["data"]["items"] if i["key"] == "hrv")
        self.assertEqual(hrv["status"], "below")
        self.assertEqual(hrv["status_text"], "Sous ta normale")
        self.assertLessEqual(hrv["scale_min"], hrv["value"])
        self.assertLess(hrv["value"], hrv["low"])
        self.assertLess(hrv["low"], hrv["high"])
        self.assertLess(hrv["high"], hrv["scale_max"])


class WithinNormalFormattingTests(unittest.TestCase):
    def test_value_within_never_displayed_outside_band(self):
        rnd = random.Random(7)
        for unit in ("ms", "bpm", "/10", "kcal", "h", "°C", "%"):
            for _ in range(300):
                lo = rnd.uniform(1, 80)
                hi = lo + rnd.uniform(0.05, 20)
                v = rnd.uniform(lo, hi)
                vt, band = value_and_band(v, {"low": lo, "high": hi}, unit, None)
                n = lambda t: float(t.split()[0].replace(",", ".").replace("/10", "")) if unit != "h" else \
                    int(t.split(" h ")[0]) + int(t.split(" h ")[1].split()[0]) / 60
                lo_t, hi_t = band.split("–")
                self.assertLessEqual(n(lo_t), n(vt) + 1e-9, (unit, v, lo, hi, vt, band))
                self.assertLessEqual(n(vt), n(hi_t) + 1e-9, (unit, v, lo, hi, vt, band))


if __name__ == "__main__":
    unittest.main()
