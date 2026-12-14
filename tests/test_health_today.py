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
            patch.object(planner, "load_program", return_value={"Push A": {"session_type": "moderate"}}),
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
        self.assertEqual((rec["score"], rec["verdict"], rec["verdict_label"]), (74, "moderate", "Modéré"))
        self.assertEqual(rec["normal_text"], "Ta normale : 78–82")
        self.assertEqual(rec["yesterday_text"], "Hier : 82")
        self.assertEqual(len(rec["weighs"]), 1)
        self.assertEqual(rec["weighs"][0], "HRV 38 ms : −6,2 pts")       # lot 6i : jamais « ta normale »
        self.assertEqual(rec["holds"][1], "Charge d'entraînement : +1,4 pt")
        self.assertEqual(len(rec["holds"]), 2)                       # énergie active à 0 retirée
        self.assertEqual([a["rule_id"] for a in body["advice"]["data"]["advice"]], ["recovery_streak_3"])
        names = {i["key"]: i["name"] for i in body["normals"]["data"]["items"]}
        self.assertEqual((names["steps"], names["active_energy"], names["hrv"]),
                         ("Pas (hier)", "Énergie active (hier)", "HRV"))
        en = body["energy"]["data"]
        self.assertEqual(en["state"], "ok")
        self.assertIn("Apports 2 400 kcal", en["detail"].replace(" ", " "))

    def test_advice_empty_text_and_target_rows_from_server(self):
        body = self.get()
        self.assertEqual(body["advice"]["data"]["advice_empty_text"],
                         "Rien à signaler : aucun écart défavorable aujourd'hui.")
        items = {i["key"]: i for i in body["normals"]["data"]["items"]}
        self.assertEqual(items["proteines"]["normal_text"], "cible 180 g")
        self.assertEqual(items["calories"]["reference"], "target")
        self.assertTrue(items["hrv"]["band_text"].startswith("normale "))     # autres lignes : normale
        self.assertTrue(items["proteines"]["status_text"].endswith("de ta cible"))

    def test_schema_version_served(self):
        self.assertEqual(self.get()["schema"], 4)

    def test_missing_data_written_by_server(self):
        with patch.object(db, "get_nutrition_daily_full", return_value=nutrition(yesterday=None)):
            missing = self.get()["advice"]["data"]["missing_data"]
        self.assertIn({"code": "meals_yesterday", "text": "Repas d'hier non saisis", "action": "meals"}, missing)
        for m in missing:
            self.assertEqual(set(m), {"code", "text", "action"})
            self.assertTrue(m["text"])

    def test_morning_brief_without_life_balance_and_same_texts(self):
        import morning_brief
        morning_brief.invalidate_cache()
        with patch.object(morning_brief, "day_kind", return_value={"planned_morning": "Push A", "planned_evening": None,
                                                                   "logged": [], "is_training_day": True}), \
             patch.object(morning_brief, "get_today_date", return_value=TODAY), \
             patch.object(db, "get_spirit_metadata", return_value={}, create=True), \
             patch("routes.ritual._engagement_streak", return_value=0):
            brief = morning_brief.get_morning_brief()
        morning_brief.invalidate_cache()
        for gone in ("lss", "components", "flags", "data_coverage"):
            self.assertNotIn(gone, brief)
        rec = self.get()["recovery"]["data"]
        self.assertEqual(brief["readiness_weighs"], rec["weighs"])
        self.assertEqual(brief["readiness_holds"], rec["holds"])
        self.assertEqual((brief["readiness_score"], brief["readiness_verdict"]), (rec["score"], rec["verdict_label"]))
        self.assertEqual(brief["recommendation"], "go_caution")            # moderate
        self.assertEqual((brief["reveal_kind"], brief["title"], brief["cta"]),
                         ("caution", "Forme correcte", "Y aller sans forcer"))
        self.assertIn(f"Pèse le plus : {rec['weighs_brief'][0]}.", brief["message"])   # même composant, forme brief
        self.assertNotIn("Équilibre de vie", brief["message"])

    def test_morning_brief_survives_planning_failure(self):
        import morning_brief
        morning_brief.invalidate_cache()
        with patch.object(morning_brief, "day_kind", side_effect=RuntimeError("planning_changes unavailable")), \
             patch.object(morning_brief, "get_today_date", return_value=TODAY), \
             patch.object(db, "get_spirit_metadata", return_value={}, create=True), \
             patch("routes.ritual._engagement_streak", return_value=0), \
             self.assertLogs("trainingos.morning_brief", level="WARNING"):
            brief = morning_brief.get_morning_brief()
        morning_brief.invalidate_cache()
        self.assertIsNone(brief["session_today"])
        self.assertNotIn("session_intensity", brief)   # retiré : aucun lecteur (type de séance, sous-lot 3)
        self.assertEqual(brief["session_error"], "planning_changes unavailable")
        rec = self.get()["recovery"]["data"]
        self.assertEqual((brief["readiness_score"], brief["readiness_weighs"]), (rec["score"], rec["weighs"]))
        for name in ("Push A", "Legs", "Repos"):
            self.assertNotIn(name, brief["message"])
        self.assertEqual(brief["cta"], "Commencer ma journée")             # jour inconnu : bouton neutre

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
        self.assertEqual(f"HRV {hrv['value_text']} : −6,2 pts", body["recovery"]["data"]["weighs"][0])

    def test_band_numbers_for_drawing(self):
        items = self.get()["normals"]["data"]["items"]
        self.assertTrue(all(i["tone"] in ("favorable", "unfavorable", "neutral") for i in items))
        hrv = next(i for i in items if i["key"] == "hrv")
        self.assertEqual(hrv["status"], "below")
        self.assertEqual(hrv["tone"], "unfavorable")
        self.assertEqual(hrv["status_text"], "Sous ta normale")
        self.assertLessEqual(hrv["scale_min"], hrv["value"])
        self.assertLess(hrv["value"], hrv["low"])
        self.assertLess(hrv["low"], hrv["high"])
        self.assertLess(hrv["high"], hrv["scale_max"])


class TargetRowsTests(unittest.TestCase):
    def item(self, key="proteines", value=181.7, unit="g"):
        return {"key": key, "name": "Protéines (hier)", "unit": unit, "status": "within", "tone": "neutral",
                "value": value, "low": 150.0, "high": 190.0, "scale_min": 130.0, "scale_max": 210.0,
                "value_text": "182 g", "normal_text": "150–190 g", "status_text": "Dans ta normale"}

    def test_at_or_above_target_is_favorable(self):
        r = health_today.target_item(self.item(value=181.7), 180.0)
        self.assertEqual(r["value_text"], "182 g")                       # inchangé
        self.assertEqual((r["normal_text"], r["band_text"]), ("cible 180 g", "cible 180 g"))
        self.assertEqual(r["status_text"], "100 % de ta cible")
        self.assertEqual(r["tone"], "favorable")
        self.assertEqual((r["low"], r["high"], r["scale_min"]), (0.0, 180.0, 0.0))
        self.assertGreaterEqual(r["scale_max"], 181.7)

    def test_below_target_is_neutral_and_truncated(self):
        r = health_today.target_item(self.item(value=179.9), 180.0)
        self.assertEqual(r["status_text"], "99 % de ta cible")            # tronqué, pas arrondi à 100
        self.assertEqual(r["tone"], "neutral")

    def test_calories_target_text(self):
        r = health_today.target_item(self.item("calories", 2340.0, "kcal"), 2600.0)
        self.assertEqual(r["normal_text"], "cible 2\u202f600 kcal")
        self.assertEqual(r["status_text"], "90 % de ta cible")

    def test_estimated_day_says_so(self):
        r = health_today.target_item(self.item("calories", 2470.0, "kcal"), 2600.0, estimated=True)
        self.assertEqual(r["status_text"], "95 % de ta cible (estimé)")
        r = health_today.target_item(self.item(value=None), 180.0, estimated=True)
        self.assertEqual(r["status_text"], "Pas de mesure")

    def test_build_normals_flags_yesterday_estimated(self):
        nut = [{"date": "2026-12-06", "calories": 2470.0, "proteines": 171.0, "estimated": True},
               {"date": "2026-12-05", "calories": 2600.0, "proteines": 180.0, "estimated": False}]
        items = {i["key"]: i for i in health_today.build_normals(
            "2026-12-07", [], nut, {"calories": 2600.0, "proteines": 180.0})}
        self.assertEqual(items["calories"]["status_text"], "95 % de ta cible (estimé)")
        self.assertEqual(items["proteines"]["status_text"], "95 % de ta cible (estimé)")
        nut[0]["estimated"] = False
        items = {i["key"]: i for i in health_today.build_normals(
            "2026-12-07", [], nut, {"calories": 2600.0, "proteines": 180.0})}
        self.assertEqual(items["calories"]["status_text"], "95 % de ta cible")

    def test_missing_target_or_value(self):
        r = health_today.target_item(self.item(), None)
        self.assertEqual((r["status_text"], r["tone"], r["low"], r["normal_text"]),
                         ("Cible indisponible", "neutral", None, None))
        r = health_today.target_item(self.item(value=None), 180.0)
        self.assertEqual((r["status_text"], r["normal_text"]), ("Pas de mesure", "cible 180 g"))


class RecoveryListsTests(unittest.TestCase):
    def comp(self, key, impact):
        return {"key": key, "impact": impact, "side": "weighs" if impact < 0 else "holds", "flag": None, "indicator": None}

    def test_only_impact_of_one_point_or_more_at_most_three_sorted(self):
        comps = [self.comp("acwr", -0.9), self.comp("pattern", -1.0), self.comp("nutrition", -4.0),
                 self.comp("muscle_rec", -2.5), self.comp("hrv", -1.2),
                 self.comp("rhr", 0.99), self.comp("sleep_duration", 1.5), self.comp("subjective", 3.0)]
        out = health_today.build_recovery({**READINESS, "components": comps}, {}, None)
        self.assertEqual(out["weighs"], ["Nutrition : −4,0 pts", "Récupération musculaire : −2,5 pts",
                                         "HRV : −1,2 pt"])
        self.assertEqual(out["holds"], ["Ressenti : +3,0 pts", "Durée de sommeil : +1,5 pt"])


class ScaleBoundsTests(unittest.TestCase):
    def ind(self, unit, value, low, high):
        return {"key": "k", "label": "X", "unit": unit, "value": value, "status": "within",
                "normal": {"mean": (low + high) / 2, "low": low, "high": high}, "reference_days": 30}

    def test_bounds_capped_to_natural_scale(self):
        for unit, value, low, high, cap in (("/10", 9.5, 4.36, 9.34, 10.0), ("%", 99.0, 95.0, 99.5, 100.0)):
            it = health_today.normal_item(self.ind(unit, value, low, high), False)
            self.assertEqual(it["scale_max"], cap, unit)
            self.assertGreaterEqual(it["scale_min"], 0.0)

    def test_never_negative_minimum(self):
        it = health_today.normal_item(self.ind("/10", 1.0, 0.5, 6.0), False)
        self.assertEqual(it["scale_min"], 0.0)
        it = health_today.normal_item(self.ind("ms", 30.0, 10.0, 80.0), False)
        self.assertEqual(it["scale_min"], 0.0)
        self.assertGreater(it["scale_max"], 80.0)                   # pas de plafond pour ms


class ToneTests(unittest.TestCase):
    def test_direction_decides_tone_server_side(self):
        self.assertEqual(health_today.tone("resting_hr", "below"), "favorable")
        self.assertEqual(health_today.tone("resting_hr", "above"), "unfavorable")
        self.assertEqual(health_today.tone("hrv", "below"), "unfavorable")
        self.assertEqual(health_today.tone("hrv", "above"), "favorable")
        self.assertEqual(health_today.tone("fatigue_perceived", "above"), "unfavorable")
        for key in ("wrist_temp", "spo2"):                                  # pas d'interprétation médicale
            for st in ("below", "above"):
                self.assertEqual(health_today.tone(key, st), "neutral", (key, st))
        self.assertEqual(health_today.tone("calories", "below"), "neutral")
        self.assertEqual(health_today.tone("hrv", "within"), "neutral")
        self.assertEqual(health_today.tone("hrv", None), "neutral")

    def test_every_normal_item_carries_a_tone(self):
        tones = {health_today.tone(k, st) for k, *_ in personal_normals.INDICATORS for st in ("below", "within", "above", None)}
        self.assertLessEqual(tones, {"favorable", "unfavorable", "neutral"})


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


class EveningHRYesterdayTests(unittest.TestCase):
    """FC soir (21 h–23 h) : avant la mesure du jour, la ligne montre celle d'hier, « (hier) »."""

    def rows(self, today_value):
        rec = recovery({i: {"hr_evening": 80 + i % 3} for i in range(1, 40)})
        rec[0]["hr_evening"] = today_value
        rec[1]["hr_evening"] = 91
        return rec

    def test_absent_today_shows_yesterday(self):
        item = next(i for i in health_today.build_normals(TODAY, self.rows(None), [], None)
                    if i["key"] == "hr_evening")
        self.assertEqual((item["name"], item["value"]), ("FC soir (hier)", 91.0))

    def test_measured_today_replaces_yesterday(self):
        item = next(i for i in health_today.build_normals(TODAY, self.rows(77), [], None)
                    if i["key"] == "hr_evening")
        self.assertEqual((item["name"], item["value"]), ("FC soir", 77.0))


if __name__ == "__main__":
    unittest.main()
