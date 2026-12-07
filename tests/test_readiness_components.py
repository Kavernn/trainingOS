"""Score « Récupération » = readiness : verdict en clair, normale 30 j, composants expliqués."""
import os
import sys
import unittest
from contextlib import ExitStack
from datetime import date, timedelta
from unittest.mock import MagicMock, patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import personal_normals
import readiness as r

TODAY = "2026-12-01"


def _ago(n):
    return (date.fromisoformat(TODAY) - timedelta(days=n)).isoformat()


def _rec(d, **kw):
    row = {"date": d, "sleep_hours": 7.5, "sleep_quality": 8, "resting_hr": 60, "hrv": 50,
           "fatigue_perceived": 3, "steps": 9000}
    row.update(kw)
    return row


def _compute(rec_rows, history, scores, dets=None, ae=(1.0, False, "below_limit")):
    hrv, rhr, sq, sd, sub = scores
    dets = dets or {}
    with ExitStack() as s:
        s.enter_context(patch.object(r.db, "get_recovery_logs", return_value=rec_rows))
        s.enter_context(patch.object(r.db, "get_readiness_history", return_value=history))
        s.enter_context(patch.object(r, "_today_mtl", return_value=TODAY))
        s.enter_context(patch.object(personal_normals, "_today_mtl", return_value=TODAY))
        s.enter_context(patch.object(r, "_score_hrv", return_value=(hrv, dets.get("hrv", {"zone": "green"}))))
        s.enter_context(patch.object(r, "_score_rhr", return_value=(rhr, {})))
        s.enter_context(patch.object(r, "_score_acwr", return_value=(80.0, {"acwr": 1.0})))
        s.enter_context(patch.object(r, "_score_sleep_quality", return_value=(sq, dets.get("sleep_quality", {}))))
        s.enter_context(patch.object(r, "_score_sleep_duration", return_value=(sd, dets.get("sleep_duration", {}))))
        s.enter_context(patch.object(r, "_score_subjective", return_value=(sub, {"signal": "fatigue_perceived"})))
        s.enter_context(patch.object(r, "_score_muscle_recovery", return_value=(80.0, {}, {})))
        s.enter_context(patch.object(r, "_score_nutrition", return_value=(50.0, {"target_missing": True})))
        s.enter_context(patch.object(r, "_score_pattern", return_value=(70.0, {})))
        s.enter_context(patch.object(r, "_active_energy_modifier", return_value=ae))
        s.enter_context(patch.object(r, "_session_done_today", return_value=False))
        s.enter_context(patch("planner.get_today", return_value=None))
        s.enter_context(patch.object(r.db, "upsert_readiness_daily", MagicMock()))
        return r.compute()


class ReadinessComponentsTests(unittest.TestCase):
    def setUp(self):
        r.invalidate_cache()
        self.rows = [_rec(TODAY, hrv=35, resting_hr=66)] + [_rec(_ago(i), hrv=50 + (i % 2) * 4) for i in range(1, 21)]

    def tearDown(self):
        r.invalidate_cache()

    def test_verdict_label_comes_from_server(self):
        history = [{"date": _ago(i), "score": 80} for i in range(1, 21)]
        data = _compute(self.rows, history, (95.0, 95.0, 95.0, 95.0, 95.0))
        self.assertEqual(data["verdict"], "go")
        self.assertEqual(data["verdict_label"], "Prêt")

    def test_normal_is_thirty_days_today_excluded_min_fourteen(self):
        history = [{"date": TODAY, "score": 10}] + [{"date": _ago(i), "score": 70 + (i % 2) * 10} for i in range(1, 31)]
        history += [{"date": _ago(31), "score": 0}]
        data = _compute(self.rows, history, (80.0, 80.0, 80.0, 80.0, 80.0))
        self.assertEqual(data["normal"]["reference_days"], 30)
        self.assertEqual(data["normal"]["mean"], 75.0)
        self.assertEqual(data["baseline"]["mean"], 75.0)        # la même normale fixe le verdict relatif
        r.invalidate_cache()
        short = _compute(self.rows, [{"date": _ago(i), "score": 70} for i in range(1, 14)], (80.0,) * 5)
        self.assertIsNone(short["normal"])
        self.assertEqual(short["normal_reason"], "insufficient_history")
        self.assertEqual(short["verdict_method"], "absolute_cold_start")

    def test_components_weight_impact_and_deviation(self):
        data = _compute(self.rows, [], (40.0, 70.0, 90.0, 90.0, 70.0))
        comps = {c["key"]: c for c in data["components"]}
        self.assertEqual(len(comps), 10)                                  # 9 modules + énergie active
        self.assertEqual(data["impact_reference"]["source"], "weighted_average")   # pas de normale
        total = data["impact_reference"]["value"] + sum(c["impact"] for c in comps.values() if c["impact"] is not None)
        self.assertAlmostEqual(total, data["score"], delta=1.0)
        self.assertEqual(comps["hrv"]["side"], "weighs")                 # module bas → pèse
        self.assertEqual(comps["sleep_quality"]["side"], "holds")
        self.assertIsNone(comps["nutrition"]["impact"])                   # module absent : ni poids ni impact
        self.assertEqual(comps["hrv"]["weight"], 0.20)
        hrv = comps["hrv"]["indicator"]
        self.assertEqual(hrv["value"], 35.0)
        self.assertEqual(hrv["normal_mean"], 52.0)
        self.assertEqual(hrv["deviation"], -17.0)
        self.assertEqual(hrv["status"], "below")
        self.assertEqual(hrv["reference_days"], 20)
        self.assertIsNone(comps["acwr"]["indicator"])                     # pas de mesure du jour comparable

    def test_insufficient_has_no_components_nor_normal(self):
        data = _compute(self.rows, [], (None, None, None, None, None))
        self.assertTrue(data["insufficient_data"])
        self.assertIsNone(data["components"])
        self.assertIsNone(data["normal"])
        self.assertIsNone(data["verdict_label"])

    def test_normal_plus_impacts_equals_displayed_score_with_active_energy(self):
        history = [{"date": _ago(i), "score": 70 + (i % 2) * 10} for i in range(1, 21)]   # normale 75
        data = _compute(self.rows, history, (60.0, 70.0, 90.0, 90.0, 70.0), ae=(0.95, True, "penalty"))
        comps = {c["key"]: c for c in data["components"]}
        self.assertEqual(data["impact_reference"], {"value": 75.0, "source": "normal"})
        ae = comps["active_energy"]
        self.assertEqual(ae["flag"], "active_energy_penalty")
        self.assertLess(ae["impact"], 0)
        self.assertEqual(ae["side"], "weighs")
        total = 75.0 + sum(c["impact"] for c in comps.values() if c["impact"] is not None)
        self.assertAlmostEqual(total, data["score"], delta=1.0)          # score AFFICHÉ (après −5 %)
        self.assertEqual(comps["hrv"]["side"], "weighs")                 # 60 < normale 75
        self.assertEqual(comps["sleep_quality"]["side"], "holds")        # 90 > normale 75

    def test_active_energy_not_applied_has_zero_impact(self):
        data = _compute(self.rows, [], (80.0,) * 5)
        ae = next(c for c in data["components"] if c["key"] == "active_energy")
        self.assertEqual((ae["impact"], ae["flag"], ae["multiplier"]), (0.0, None, 1.0))


class ReadinessFlagsAsComponentsTests(unittest.TestCase):
    """Chute HRV et manque de sommeil : composants explicatifs du score, jamais à contre-sens."""

    def setUp(self):
        r.invalidate_cache()
        self.rows = [_rec(TODAY)] + [_rec(_ago(i)) for i in range(1, 21)]

    def tearDown(self):
        r.invalidate_cache()

    def test_hrv_drop_flags_hrv_component_even_when_it_holds(self):
        # Module HRV 85 au-dessus du composite, mais zone rouge : rangé dans « ce qui pèse ».
        data = _compute(self.rows, [], (85.0, 60.0, 60.0, 60.0, 60.0), dets={"hrv": {"zone": "red"}})
        hrv = next(c for c in data["components"] if c["key"] == "hrv")
        self.assertGreater(hrv["impact"], 0)
        self.assertEqual(hrv["flag"], "hrv_drop")
        self.assertEqual(hrv["side"], "weighs")

    def test_sleep_deprivation_on_duration_and_quality(self):
        data = _compute(self.rows, [], (90.0, 90.0, 40.0, 70.0, 90.0),
                        dets={"sleep_duration": {"sleep_hours": 5.5}, "sleep_quality": {"sleep_quality": 4.0}})
        comps = {c["key"]: c for c in data["components"]}
        self.assertEqual(comps["sleep_duration"]["flag"], "sleep_deprivation")
        self.assertEqual(comps["sleep_quality"]["flag"], "sleep_deprivation")
        self.assertEqual(comps["sleep_duration"]["side"], "weighs")

    def test_no_flag_without_signal(self):
        data = _compute(self.rows, [], (90.0, 90.0, 90.0, 90.0, 90.0),
                        dets={"sleep_duration": {"sleep_hours": 7.5}, "sleep_quality": {"sleep_quality": 8.0}})
        self.assertTrue(all(c["flag"] is None for c in data["components"]))


if __name__ == "__main__":
    unittest.main()
