"""Lot 1 Programme : planning effectif = planning hebdomadaire + changements datés.

TODAY (conftest) = samedi 2026-03-14 → fenêtre lun 2026-03-09 → dim 2026-03-22.
Cette semaine modifiable : sam 14, dim 15. Semaine suivante : 16 → 22.
"""
import sys
from unittest.mock import patch

from conftest import BaseRouteTest


class PlanningBase(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.db = sys.modules["db"]
        p = patch.object(self.db, "get_full_program",
                         return_value={"A": {}, "B": {}, "Libre": {}, "Core": {}})
        p.start()
        self.addCleanup(p.stop)
        self.store["morning_schedule"] = {"Sam": "A", "Dim": "B", "Lun": "A"}
        self.store["evening_schedule"] = {"Sam": "Core"}

    def day(self, payload, date):
        return next(d for d in payload["days"] if d["date"] == date)

    def week(self):
        r = self.get("/api/effective_week")
        self.assertEqual(200, r.status_code)
        return self.json(r)

    def change(self, body):
        return self.post("/api/planning_change", body)


class TestResolution(PlanningBase):
    def test_dated_change_wins_over_weekly_plan(self):
        self.store["planning_changes"] = {("test-program-id", "2026-03-14", "morning"): "Libre"}
        sam = self.day(self.week(), "2026-03-14")
        self.assertEqual({"session": "Libre", "planned": "A", "modified": True}, sam["morning"])
        self.assertEqual({"session": "Core", "planned": "Core", "modified": False}, sam["evening"])

    def test_dated_rest_is_explicit(self):
        self.store["planning_changes"] = {("test-program-id", "2026-03-15", "morning"): None}
        dim = self.day(self.week(), "2026-03-15")
        self.assertEqual({"session": None, "planned": "B", "modified": True}, dim["morning"])

    def test_week_covers_current_and_next_week(self):
        payload = self.week()
        self.assertEqual("2026-03-09", payload["start"])
        self.assertEqual("2026-03-22", payload["end"])
        self.assertEqual(14, len(payload["days"]))

    def test_seance_data_follows_dated_change(self):
        self.store["planning_changes"] = {("test-program-id", "2026-03-14", "morning"): "Libre"}
        from planner import sessions_for_date
        self.assertEqual(("Libre", "Core"), sessions_for_date("2026-03-14", {"A": {}, "Libre": {}, "Core": {}}))


class TestChanges(PlanningBase):
    def test_swap_two_days_this_week(self):
        r = self.change({"action": "swap", "scope": "week",
                         "a": {"date": "2026-03-14", "slot": "morning"},
                         "b": {"date": "2026-03-15", "slot": "morning"}})
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertEqual("B", self.day(payload, "2026-03-14")["morning"]["session"])
        self.assertEqual("A", self.day(payload, "2026-03-15")["morning"]["session"])
        # Le planning hebdomadaire n'est pas touché.
        self.assertEqual({"Sam": "A", "Dim": "B", "Lun": "A"}, self.store["morning_schedule"])

    def test_next_week_is_untouched(self):
        self.change({"action": "set", "scope": "week", "date": "2026-03-14",
                     "slot": "morning", "session": "Libre"})
        payload = self.week()
        self.assertEqual("Libre", self.day(payload, "2026-03-14")["morning"]["session"])
        self.assertEqual({"session": "A", "planned": "A", "modified": False},
                         self.day(payload, "2026-03-21")["morning"])

    def test_always_modifies_weekly_plan(self):
        r = self.change({"action": "set", "scope": "always", "date": "2026-03-15",
                         "slot": "morning", "session": "Libre"})
        self.assertEqual(200, r.status_code)
        self.assertEqual("Libre", self.store["morning_schedule"]["Dim"])
        payload = self.json(r)
        for date in ("2026-03-15", "2026-03-22"):
            self.assertEqual({"session": "Libre", "planned": "Libre", "modified": False},
                             self.day(payload, date)["morning"])

    def test_always_clears_dated_change_of_that_slot(self):
        self.store["planning_changes"] = {("test-program-id", "2026-03-15", "morning"): "Core"}
        self.change({"action": "set", "scope": "always", "date": "2026-03-15",
                     "slot": "morning", "session": "Libre"})
        self.assertEqual({}, self.store["planning_changes"])

    def test_always_evening_slot(self):
        self.change({"action": "set", "scope": "always", "date": "2026-03-15",
                     "slot": "evening", "session": "Core"})
        self.assertEqual({"Sam": "Core", "Dim": "Core"}, self.store["evening_schedule"])

    def test_move_leaves_rest_at_origin(self):
        payload = self.json(self.change({"action": "move", "scope": "week",
                                         "from": {"date": "2026-03-14", "slot": "morning"},
                                         "to": {"date": "2026-03-15", "slot": "morning"}}))
        self.assertIsNone(self.day(payload, "2026-03-14")["morning"]["session"])
        self.assertEqual("A", self.day(payload, "2026-03-15")["morning"]["session"])

    def test_change_back_to_planned_removes_the_change(self):
        self.change({"action": "set", "scope": "week", "date": "2026-03-14", "slot": "morning", "session": "Libre"})
        self.change({"action": "set", "scope": "week", "date": "2026-03-14", "slot": "morning", "session": "A"})
        self.assertEqual({}, self.store["planning_changes"])

    def test_restore_date(self):
        self.store["planning_changes"] = {
            ("test-program-id", "2026-03-14", "morning"): "Libre",
            ("test-program-id", "2026-03-14", "evening"): None,
            ("test-program-id", "2026-03-15", "morning"): "Core"}
        payload = self.json(self.change({"action": "restore", "date": "2026-03-14"}))
        sam = self.day(payload, "2026-03-14")
        self.assertFalse(sam["morning"]["modified"] or sam["evening"]["modified"])
        self.assertTrue(self.day(payload, "2026-03-15")["morning"]["modified"])

    def test_restore_week_keeps_next_week(self):
        self.store["planning_changes"] = {
            ("test-program-id", "2026-03-14", "morning"): "Libre",
            ("test-program-id", "2026-03-15", "morning"): "Core",
            ("test-program-id", "2026-03-21", "morning"): "Core"}
        self.change({"action": "restore_week"})
        self.assertEqual({("test-program-id", "2026-03-21", "morning"): "Core"},
                         self.store["planning_changes"])

    def test_past_date_is_refused(self):
        r = self.change({"action": "set", "scope": "week", "date": "2026-03-13",
                         "slot": "morning", "session": "Libre"})
        self.assertEqual(409, r.status_code)
        self.assertFalse(self.store.get("planning_changes"))

    def test_past_date_refused_in_swap_and_restore(self):
        r = self.change({"action": "swap", "scope": "week",
                         "a": {"date": "2026-03-13", "slot": "morning"},
                         "b": {"date": "2026-03-14", "slot": "morning"}})
        self.assertEqual(409, r.status_code)
        self.assertEqual(409, self.change({"action": "restore", "date": "2026-03-12"}).status_code)

    def test_out_of_window_and_unknown_session_refused(self):
        self.assertEqual(400, self.change({"action": "set", "date": "2026-03-23", "slot": "morning",
                                           "session": "A"}).status_code)
        self.assertEqual(400, self.change({"action": "set", "date": "2026-03-14", "slot": "morning",
                                           "session": "Inconnue"}).status_code)
        self.assertFalse(self.store.get("planning_changes"))

    def test_write_failure_is_explicit(self):
        with patch.object(self.db, "set_planning_change", return_value=False):
            r = self.change({"action": "set", "date": "2026-03-14", "slot": "morning", "session": "Libre"})
        self.assertEqual(500, r.status_code)
        self.assertIn("error", self.json(r))


class TestOldOverrideRemoved(PlanningBase):
    def test_session_override_endpoint_is_gone(self):
        self.assertEqual(404, self.get("/api/session_override").status_code)
        self.assertEqual(404, self.post("/api/session_override", {"session": "A"}).status_code)

    def test_stored_session_override_is_ignored(self):
        self.store["profile"] = {"session_override": '{"date": "2026-03-14", "session": "Libre"}'}
        from planner import sessions_for_date
        self.assertEqual("A", sessions_for_date("2026-03-14", {"A": {}, "Libre": {}})[0])
