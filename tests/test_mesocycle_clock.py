"""Lot 4 : une seule horloge de mésocycle (cycle_start_date du programme actif)."""
import sys
from datetime import date
from unittest.mock import patch

from conftest import BaseRouteTest


class ClockBase(BaseRouteTest):
    TODAY = "2026-12-02"   # mercredi

    def setUp(self):
        super().setUp()
        p = patch("utils._today_mtl", return_value=self.TODAY)
        p.start()
        self.addCleanup(p.stop)
        self.store["deload_periods"] = []

    def deload(self, start, end, completed=None):
        self.store["deload_periods"].append(
            {"started_at": start, "scheduled_end": end, "completed_at": completed, "duration_days": 6})


class TestSingleClock(ClockBase):
    def test_deload_and_mesocycle_read_the_same_week(self):
        self.store["cycle_start_date"] = "2026-10-05"            # lundi, 8 semaines + 2 jours
        from deload import check_planned_deload
        from utils import get_mesocycle_info
        planned = check_planned_deload()
        info = get_mesocycle_info()
        self.assertEqual(8.3, planned["weeks_since"])
        self.assertEqual(int(planned["weeks_since"]) + 1, info["week"])   # S9

    def test_no_date_means_no_mesocycle_even_with_past_deloads(self):
        self.deload("2026-08-03", "2026-08-09", completed="2026-08-09")
        from deload import check_planned_deload
        from utils import get_mesocycle_info, _resolve_cycle_start
        self.assertEqual((None, False), _resolve_cycle_start())
        self.assertIsNone(get_mesocycle_info())
        self.assertEqual({"due": False, "weeks_since": None}, {k: check_planned_deload()[k] for k in ("due", "weeks_since")})

    def test_ended_deload_starts_new_cycle_on_following_monday(self):
        self.store["cycle_start_date"] = "2026-09-07"
        self.deload("2026-11-23", "2026-11-29")                  # lun → dim, fin passée, jamais close
        from utils import _resolve_cycle_start, get_mesocycle_info
        self.assertEqual(date(2026, 11, 30), _resolve_cycle_start()[0])
        self.assertEqual(1, get_mesocycle_info()["week"])

    def test_deload_stopped_on_a_monday_restarts_that_monday(self):
        self.store["cycle_start_date"] = "2026-06-01"
        self.deload("2026-07-27", "2026-08-02", completed="2026-08-03")
        from utils import _resolve_cycle_start
        self.assertEqual(date(2026, 8, 3), _resolve_cycle_start()[0])

    def test_current_or_future_deload_does_not_move_the_cycle(self):
        self.store["cycle_start_date"] = "2026-10-05"
        self.deload("2026-11-30", "2026-12-06")                  # en cours
        from utils import _resolve_cycle_start
        self.assertEqual(date(2026, 10, 5), _resolve_cycle_start()[0])

    def test_new_start_after_deload_wins_over_older_deload(self):
        self.store["cycle_start_date"] = "2026-11-30"            # « Démarrer » après la décharge
        self.deload("2026-08-03", "2026-08-09", completed="2026-08-09")
        from utils import _resolve_cycle_start
        self.assertEqual(date(2026, 11, 30), _resolve_cycle_start()[0])


class TestActiveDeloadIsDateAware(ClockBase):
    def test_planned_future_deload_is_not_active(self):
        self.deload("2026-12-07", "2026-12-13")
        self.assertIsNone(sys.modules["db"].get_active_deload_period())

    def test_running_deload_is_active_and_overdue_one_is_not(self):
        self.deload("2026-11-30", "2026-12-06")
        self.assertIsNotNone(sys.modules["db"].get_active_deload_period())
        self.store["deload_periods"] = []
        self.deload("2026-11-16", "2026-11-22")
        self.assertIsNone(sys.modules["db"].get_active_deload_period())


def test_real_active_deload_query_filters_by_today():
    import db_core
    import db_profile
    calls = []

    class Q:
        def __getattr__(self, name):
            def chain(*args):
                calls.append((name, args))
                return self
            return chain

        def execute(self):
            from types import SimpleNamespace
            return SimpleNamespace(data=[])

    class C:
        def table(self, name):
            return Q()

    with patch.multiple(db_core, _client=C(), MODE="ONLINE"), \
         patch.object(db_profile, "_today_mtl", return_value="2026-12-02"):
        assert db_profile.get_active_deload_period() is None
    assert ("lte", ("started_at", "2026-12-02")) in calls
    assert ("gte", ("scheduled_end", "2026-12-02")) in calls
    assert ("is_", ("completed_at", "null")) in calls
