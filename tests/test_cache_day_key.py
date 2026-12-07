"""Lot 5f C4 : caches serveur readiness et morning_brief indexés par la date du jour (Montréal).

Un résultat de la veille n'est jamais resservi, même dans son TTL de 5 min après minuit.
"""
import os
import sys
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import morning_brief
import readiness


class Recomputed(BaseException):
    """Levée par le premier appel du calcul : prouve que le cache n'a pas été servi."""


class CacheDayKeyTests(unittest.TestCase):
    def tearDown(self):
        readiness._CACHE.clear()
        morning_brief._CACHE.clear()

    def test_readiness_cache_of_yesterday_not_served(self):
        readiness._CACHE["result"] = {"data": {"score": 1}, "ts": time.time(), "day": "2026-12-06"}
        with patch.object(readiness, "_today_mtl", return_value="2026-12-07"), \
             patch.object(readiness.db, "get_recovery_logs", side_effect=Recomputed):
            with self.assertRaises(Recomputed):
                readiness.compute()

    def test_readiness_cache_of_today_served(self):
        readiness._CACHE["result"] = {"data": {"score": 1}, "ts": time.time(), "day": "2026-12-07"}
        with patch.object(readiness, "_today_mtl", return_value="2026-12-07"), \
             patch.object(readiness.db, "get_recovery_logs", side_effect=Recomputed):
            self.assertEqual(readiness.compute(), {"score": 1})

    def test_morning_brief_cache_of_yesterday_not_served(self):
        morning_brief._CACHE["result"] = {"data": {"session_today": "Legs B"}, "ts": time.time(), "day": "2026-12-06"}
        with patch.object(morning_brief, "get_today_date", return_value="2026-12-07"), \
             patch.object(morning_brief, "day_kind", side_effect=Recomputed):
            with self.assertRaises(Recomputed):
                morning_brief.get_morning_brief()

    def test_morning_brief_cache_of_today_served(self):
        morning_brief._CACHE["result"] = {"data": {"session_today": "Repos"}, "ts": time.time(), "day": "2026-12-07"}
        with patch.object(morning_brief, "get_today_date", return_value="2026-12-07"), \
             patch.object(morning_brief, "day_kind", side_effect=Recomputed):
            self.assertEqual(morning_brief.get_morning_brief(), {"session_today": "Repos"})


if __name__ == "__main__":
    unittest.main()
