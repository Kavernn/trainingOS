"""Corrélations — décalage, paires retirées, n minimum.

(a) Sommeil / qualité / HRV / FC repos datés J = nuit qui finit le matin de J → séance de J (lag 0).
(b) Paires workout_sessions.energy_pre retirées (défaut 3 avant le 29 nov., jamais chargé).
(c) n minimum = 20 jours communs.
"""
import os
import sys
import unittest
from datetime import date, timedelta
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import correlations as c

SAME_DAY = {"sleep_rpe", "sleep_q_rpe", "hrv_rpe", "hrv_volume", "rhr_rpe", "sleep_volume"}


def _by_date(n_days, x_key, y_key, lag=0):
    """x croissant ; y = 10 − x placé à J+lag (corrélation parfaite négative à ce décalage)."""
    start = date(2026, 9, 1)
    out = {}
    for i in range(n_days + lag):
        out.setdefault((start + timedelta(days=i)).isoformat(), {})
    for i in range(n_days):
        x = 4 + (i % 7) * 0.5
        out[(start + timedelta(days=i)).isoformat()][x_key] = x
        out[(start + timedelta(days=i + lag)).isoformat()][y_key] = 10 - x
    return out


def _run(by_date):
    with patch.object(c, "_load_by_date", return_value=by_date), \
         patch.object(c, "_today_mtl", return_value="2026-12-01"):
        return {i["id"]: i for i in c.get_correlations(60)["insights"]}


class CorrelationPairsTests(unittest.TestCase):
    def test_night_and_morning_signals_use_same_day_lag(self):
        lags = {p[0]: p[4] for p in c._PAIRS}
        for pid in SAME_DAY:
            self.assertEqual(lags[pid], 0, pid)

    def test_sleep_rpe_matches_session_of_same_date(self):
        same = _run(_by_date(25, "sleep_hours", "rpe", lag=0))
        self.assertIn("sleep_rpe", same)
        self.assertEqual(same["sleep_rpe"]["n_points"], 25)
        self.assertIn("jour même", same["sleep_rpe"]["description"])
        # Relation décalée d'un jour : plus détectée par sleep_rpe.
        nxt = _run(_by_date(25, "sleep_hours", "rpe", lag=1))
        self.assertNotIn("sleep_rpe", nxt)

    def test_session_energy_pre_pairs_removed(self):
        ids = {p[0] for p in c._PAIRS}
        self.assertFalse({"energy_pre_rpe", "energy_pre_vol"} & ids)
        self.assertNotIn("energy_pre", {p[2] for p in c._PAIRS})

    def test_minimum_twenty_common_days(self):
        self.assertEqual(c.MIN_N, 20)
        self.assertNotIn("sleep_rpe", _run(_by_date(19, "sleep_hours", "rpe")))
        self.assertIn("sleep_rpe", _run(_by_date(20, "sleep_hours", "rpe")))


if __name__ == "__main__":
    unittest.main()
