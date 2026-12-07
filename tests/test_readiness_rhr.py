"""Readiness — module FC repos lu sur de vraies lignes recovery_logs.

_score_rhr lisait la clé « rhr » ; get_recovery_logs renvoie « resting_hr » → module
toujours absent (15 % du score) et veto FC repos jamais déclenché. Aucun mock de _score_rhr ici.
"""
import os
import sys
import unittest
from contextlib import ExitStack
from unittest.mock import MagicMock, patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import readiness as r

TODAY = "2026-12-01"


def _row(date, rhr):
    # Forme exacte du select de db_body.get_recovery_logs.
    return {"date": date, "sleep_hours": 7.5, "sleep_quality": 8, "resting_hr": rhr, "hrv": 50,
            "steps": 9000, "soreness": 1, "fatigue_perceived": 2, "active_energy": 500,
            "hr_morning": 70, "hr_post_workout": None, "hr_evening": None, "energy_pre": 6,
            "bedtime": "23:00", "wake_time": "07:00", "source": "healthkit", "notes": None}


def _rows(today_rhr, baseline_rhr=70):
    past = [_row(f"2026-11-{d}", baseline_rhr) for d in (30, 29, 28, 27, 26, 25, 24)]
    return [_row(TODAY, today_rhr)] + past


class ScoreRhrRealRowsTests(unittest.TestCase):
    def setUp(self):
        self._p = patch.object(r, "_today_mtl", return_value=TODAY)
        self._p.start()

    def tearDown(self):
        self._p.stop()

    def test_reads_resting_hr_column(self):
        score, det = r._score_rhr(_rows(today_rhr=70))
        self.assertEqual(score, 100.0)
        self.assertEqual(det["baseline_7d"], 70.0)
        self.assertEqual(det["today_rhr"], 70.0)

    def test_elevated_rhr_degrades_score(self):
        score, det = r._score_rhr(_rows(today_rhr=77))   # +10 % → 80
        self.assertEqual(score, 80.0)
        self.assertEqual(det["delta_bpm"], 7.0)

    def test_missing_today_value_is_absent(self):
        rows = _rows(today_rhr=None)
        self.assertEqual(r._score_rhr(rows), (None, {"data_insufficient": True}))


class RhrVetoTests(unittest.TestCase):
    def setUp(self):
        r.invalidate_cache()

    def tearDown(self):
        r.invalidate_cache()

    def test_rhr_veto_downgrades_go_to_moderate(self):
        """FC repos +31 % (92 vs 70) → module < 40 → « go » rétrogradé par le veto FC repos."""
        with ExitStack() as s:
            s.enter_context(patch.object(r.db, "get_recovery_logs", return_value=_rows(today_rhr=92)))
            s.enter_context(patch.object(r, "_today_mtl", return_value=TODAY))
            s.enter_context(patch.object(r, "_score_hrv", return_value=(95.0, {})))
            s.enter_context(patch.object(r, "_score_acwr", return_value=(90.0, {"acwr": 1.0})))
            s.enter_context(patch.object(r, "_score_sleep_quality", return_value=(95.0, {})))
            s.enter_context(patch.object(r, "_score_sleep_duration", return_value=(95.0, {})))
            s.enter_context(patch.object(r, "_score_subjective", return_value=(95.0, {})))
            s.enter_context(patch.object(r, "_score_muscle_recovery", return_value=(80.0, {}, {})))
            s.enter_context(patch.object(r, "_score_nutrition", return_value=(50.0, {"target_missing": True})))
            s.enter_context(patch.object(r, "_score_pattern", return_value=(70.0, {})))
            s.enter_context(patch.object(r, "_active_energy_modifier", return_value=(1.0, False, "below_limit")))
            s.enter_context(patch.object(r, "_get_personal_baseline", return_value=None))
            s.enter_context(patch.object(r, "_session_done_today", return_value=False))
            s.enter_context(patch("planner.get_today", return_value=None))
            s.enter_context(patch.object(r.db, "upsert_readiness_daily", MagicMock()))
            data = r.compute()
        self.assertLess(data["modules"]["rhr"]["score"], r._MODULE_CRITICAL_THRESHOLD)
        self.assertGreaterEqual(data["score"], 75)            # brut « go » en absolu
        self.assertEqual(data["verdict"], "moderate")
        self.assertIn("RHR module", data["downgrade_reason"])
        self.assertEqual(data["core_signals"], 5)


if __name__ == "__main__":
    unittest.main()
