"""GET /api/health/indicator/<key> — écran Indicateur (lot 6e)."""
import os
import sys
import unittest
from datetime import date, timedelta
from unittest.mock import patch

from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db
import health_indicator as hi
import health_today
from routes.wellness_recovery import wellness_recovery_bp

TODAY = "2026-12-07"


def _d(n):
    return (date.fromisoformat(TODAY) - timedelta(days=n)).isoformat()


def recovery(n=60, today_hrv=38.0):
    rows = [{"date": _d(i), "hrv": 50.0 + (i % 5) * 2, "steps": 8000.0 + (i % 3) * 1000} for i in range(1, n)]
    rows.append({"date": TODAY, "hrv": today_hrv, "steps": 1200.0})
    return rows


class ComputeTests(unittest.TestCase):
    def run_(self, key="hrv", days=30, rec=None, nut=(), target=None):
        return hi.compute_indicator(key, days, TODAY, recovery() if rec is None else rec, list(nut), target)

    def test_today_row_identical_to_health_today(self):
        out = self.run_()
        row = next(i for i in health_today.build_normals(TODAY, recovery(), [], None) if i["key"] == "hrv")
        self.assertEqual({k: v for k, v in out["today"].items() if k != "delta_text"}, row)
        self.assertEqual(out["today"]["value_text"], "38 ms")
        self.assertEqual(out["today"]["delta_text"], "14 ms sous ta normale")   # affichés : 38 ms, bande 52–56 ms

    def test_series_has_daily_normal_and_period_length(self):
        for days in hi.DAYS:
            s = self.run_(days=days)["chart"]["series"]
            self.assertEqual(len(s), days)
            self.assertEqual((s[0]["date"], s[-1]["date"]), (_d(days - 1), TODAY))
        last = self.run_()["chart"]["series"][-1]
        self.assertEqual((last["value"], last["status"]), (38.0, "below"))
        self.assertLess(last["low"], last["mean"])
        self.assertLess(last["mean"], last["high"])

    def test_no_history_no_band_never_invented(self):
        out = self.run_(rec=[{"date": _d(i), "hrv": 50.0} for i in range(0, 5)])
        self.assertTrue(all(p["low"] is None and p["status"] is None for p in out["chart"]["series"]))
        self.assertEqual(out["stats"][0]["value_text"], "Pas encore de normale (4/14 jours)")
        self.assertEqual(out["stats"][2]["value_text"], "Pas de mesure")
        self.assertIsNone(out["today"]["delta_text"])

    def test_within_has_no_delta(self):
        out = self.run_(rec=recovery(today_hrv=54.0))
        self.assertEqual((out["today"]["status_text"], out["today"]["delta_text"]), ("Dans ta normale", None))

    def test_stats(self):
        out = self.run_(days=7)
        self.assertEqual([s["label"] for s in out["stats"]],
                         ["Ta normale", "Moyenne 7 j", "Jours sous ta normale (7 j)"])
        self.assertEqual(out["stats"][0]["value_text"], out["today"]["normal_text"])
        measured = [p for p in out["chart"]["series"] if p["status"]]
        below = sum(p["status"] == "below" for p in measured)
        self.assertEqual(out["stats"][2]["value_text"], f"{below} sur {len(measured)}")

    def test_cumulative_judged_on_yesterday_today_without_status(self):
        out = self.run_("steps")
        self.assertEqual(out["today"]["name"], "Pas (hier)")
        self.assertIsNone(out["chart"]["series"][-1]["status"])           # journée en cours

    def test_estimated_days_out_of_reference_and_target_row(self):
        nut = [{"date": _d(i), "calories": 2600.0, "proteines": 180.0, "estimated": True} for i in range(1, 40)]
        out = self.run_("calories", nut=nut, target={"calories": 2600.0, "proteines": 180.0})
        self.assertEqual(out["today"]["status_text"], "100 % de ta cible (estimé)")
        self.assertIsNone(out["today"]["delta_text"])
        self.assertTrue(all(p["low"] is None for p in out["chart"]["series"]))   # référence vide
        self.assertEqual(out["chart"]["series"][-2]["value"], 2600.0)             # valeur gardée

    def test_unknown_key(self):
        with self.assertRaises(hi.UnknownIndicator):
            self.run_("nope")

    def test_drivers_only_where_outcome(self):
        cs = [{"id": "a", "outcome": {"key": "hrv"}, "class": "piste"},
              {"id": "b", "outcome": {"key": "rpe"}, "class": "confirmed"},
              {"id": "c", "outcome": {"key": "energy_morning"}, "class": "piste"}]
        d = hi.drivers_for("hrv", cs)
        self.assertEqual(([c["id"] for c in d["items"]], d["title"]), (["a"], "Ce qui fait bouger ta HRV"))
        self.assertEqual([c["id"] for c in hi.drivers_for("energy_pre", cs)["items"]], ["c"])
        self.assertEqual(hi.drivers_for("spo2", cs)["title"], "Ce qui fait bouger : SpO2")


def readiness_rows(n=40, today=55.0):
    rows = [{"date": _d(i), "score": 70.0 + (i % 4) * 2} for i in range(1, n)]
    return rows + [{"date": TODAY, "score": today}]


COMPONENTS = [
    {"key": "hrv", "score": 40, "impact": -6.2, "side": "weighs", "flag": None,
     "indicator": {"key": "hrv", "status": "below"}},
    {"key": "acwr", "score": 75, "impact": 0.4, "side": "holds", "flag": None, "indicator": None},
    {"key": "sleep_duration", "score": 80, "impact": 2.5, "side": "holds", "flag": None, "indicator": None},
    {"key": "nutrition", "score": None, "impact": None, "side": None, "flag": None, "indicator": None},
    {"key": "rhr", "score": 60, "impact": -0.3, "side": "weighs", "flag": None, "indicator": None},
]


class ReadinessTests(unittest.TestCase):
    def test_series_and_today_row(self):
        out = hi.compute_indicator("readiness", 30, TODAY, [], [], readiness_rows=readiness_rows())
        self.assertEqual((out["name"], out["today"]["value_text"], out["today"]["status"]), ("Récupération", "55", "below"))
        self.assertEqual(out["today"]["tone"], "unfavorable")
        lo = int(out["today"]["normal_text"].split("–")[0])                       # écart sur les nombres affichés
        self.assertEqual(out["today"]["delta_text"], f"{lo - 55} pts sous ta normale")
        last = out["chart"]["series"][-1]
        self.assertEqual(last["value"], 55.0)
        self.assertLess(last["low"], last["mean"])

    def test_no_history_never_invented(self):
        out = hi.compute_indicator("readiness", 7, TODAY, [], [], readiness_rows=readiness_rows(n=5))
        self.assertTrue(all(p["low"] is None for p in out["chart"]["series"]))
        self.assertIsNone(out["today"]["delta_text"])

    def test_components_all_in_server_phrases(self):
        normals = {"hrv": {"key": "hrv", "value": 38.0, "unit": "ms", "status": "below",
                           "normal": {"mean": 54.0, "sd": 2.0, "low": 52.0, "high": 56.0}}}
        c = hi.build_components({"score": 55, "components": COMPONENTS}, normals)
        self.assertEqual([i["key"] for i in c["items"]], ["hrv", "rhr", "sleep_duration", "acwr", "nutrition"])
        texts = [i["text"] for i in c["items"]]
        self.assertEqual(texts[0], health_today.component_phrase(COMPONENTS[0], normals))   # formateur de recovery
        self.assertEqual(texts[0], "HRV 38 ms : −6,2 pts")
        self.assertEqual(texts[1], "FC repos : −0,3 pt")                                   # < 1 pt : gardé
        self.assertEqual(texts[-1], "Nutrition : pas de donnée aujourd'hui")
        empty = hi.build_components({"score": None, "why": "Fais ton check-in."}, {})
        self.assertEqual((empty["items"], empty["empty_text"]), ([], "Fais ton check-in."))


class ComponentPhraseRulesTests(unittest.TestCase):
    """Lot 6i : formateur des composants (recovery.weighs / holds, brief, Indicateur readiness)."""
    NORMALS = {"hrv": {"key": "hrv", "value": 38.6, "unit": "ms", "status": "below",
                       "normal": {"mean": 54.0, "sd": 2.0, "low": 52.0, "high": 56.0}},
               "fatigue_perceived": {"key": "fatigue_perceived", "value": 7.0, "unit": "/10", "status": "above",
                                     "normal": {"mean": 3.5, "sd": 1.5, "low": 2.0, "high": 5.0}},
               "sleep_hours": {"key": "sleep_hours", "value": 6.28, "unit": "h", "status": None, "normal": None}}

    def test_rule2_never_cites_the_normal_and_same_number_as_normal_row(self):
        comps = [{"key": "hrv", "impact": 4.4, "indicator": {"key": "hrv"}},
                 {"key": "subjective", "signal": "fatigue_perceived", "impact": -4.8,
                  "indicator": {"key": "fatigue_perceived"}},
                 {"key": "sleep_duration", "impact": 0.1, "indicator": {"key": "sleep_hours"}},
                 {"key": "acwr", "impact": -2.7, "indicator": None}]
        texts = [health_today.component_phrase(c, self.NORMALS) for c in comps]
        self.assertFalse([t for t in texts if "normale" in t], texts)
        row = health_today.normal_item(dict(self.NORMALS["hrv"], label="HRV", reference_days=30), False)
        self.assertEqual(texts[0], f"HRV {row['value_text']} : +4,4 pts")           # 38 ms des deux côtés
        self.assertEqual(texts[2:], ["Durée de sommeil 6 h 17 : +0,1 pt", "Charge d'entraînement : −2,7 pts"])

    def test_rule3_fatigue_perceived_label(self):
        fat = {"key": "subjective", "signal": "fatigue_perceived", "impact": -4.8, "indicator": {"key": "fatigue_perceived"}}
        self.assertEqual(health_today.component_phrase(fat, self.NORMALS), "Fatigue perçue 7/10 : −4,8 pts")
        sore = {"key": "subjective", "signal": "soreness_fallback", "impact": -1.2, "indicator": None}
        self.assertEqual(health_today.component_phrase(sore, {}), "Ressenti : −1,2 pt")   # pas une fatigue perçue


class RouteTests(unittest.TestCase):
    def setUp(self):
        self.patches = [
            patch.object(db, "get_recovery_logs", return_value=recovery()),
            patch.object(db, "get_nutrition_daily_full", return_value=[]),
            patch.object(hi, "_today_mtl", return_value=TODAY),
            patch("health_advice.get_advice", return_value={"advice": [
                {"rule_id": "recovery_streak_2", "indicator": "hrv"}, {"rule_id": "sleep_short", "indicator": "sleep_hours"}]}),
            patch("correlations.get_correlations", return_value={"correlations": [
                {"id": "sleep_hrv", "outcome": {"key": "hrv"}, "class": "piste"}]}),
        ]
        for p in self.patches:
            p.start()
        app = Flask(__name__)
        app.register_blueprint(wellness_recovery_bp)
        self.client = app.test_client()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()

    def test_payload(self):
        r = self.client.get("/api/health/indicator/hrv?days=7")
        self.assertEqual(r.status_code, 200)
        b = r.get_json()
        self.assertEqual((b["schema"], b["key"], b["days"], len(b["chart"]["series"])), (1, "hrv", 7, 7))
        self.assertEqual([a["rule_id"] for a in b["advice"]["data"]["items"]], ["recovery_streak_2"])
        self.assertEqual([c["id"] for c in b["drivers"]["data"]["items"]], ["sleep_hrv"])
        self.assertEqual(self.client.get("/api/health/indicator/hrv").get_json()["days"], 30)

    def test_errors(self):
        self.assertEqual(self.client.get("/api/health/indicator/nope").status_code, 404)
        for q in ("days=14", "days=x"):
            self.assertEqual(self.client.get(f"/api/health/indicator/hrv?{q}").status_code, 400, q)
        with patch.object(db, "get_recovery_logs", side_effect=RuntimeError("down")):
            r = self.client.get("/api/health/indicator/hrv")
            self.assertEqual((r.status_code, r.get_json()["error"]), (503, "indicator_unavailable"))

    def test_readiness_route(self):
        with patch("readiness.compute", return_value={"score": 55, "components": COMPONENTS}), \
             patch("correlations._strict_rows", return_value=readiness_rows(today=99.0)):
            b = self.client.get("/api/health/indicator/readiness?days=7").get_json()
        self.assertEqual((b["key"], b["today"]["value_text"]), ("readiness", "55"))     # score de compute(), pas la ligne stockée
        self.assertEqual(len(b["components"]["data"]["items"]), 5)
        self.assertNotIn("drivers", b)                                    # composants à la place
        self.assertEqual(b["name"], "Récupération")
        self.assertIn("drivers", self.client.get("/api/health/indicator/hrv").get_json())
        self.assertNotIn("components", self.client.get("/api/health/indicator/hrv").get_json())

    def test_advice_or_drivers_failure_isolated(self):
        with patch("correlations.get_correlations", side_effect=RuntimeError("down")):
            b = self.client.get("/api/health/indicator/hrv").get_json()
        self.assertEqual(b["drivers"]["error"], "drivers_unavailable")
        self.assertIn("data", b["advice"])
        self.assertTrue(b["chart"]["series"])


if __name__ == "__main__":
    unittest.main()
