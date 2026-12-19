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

    @staticmethod
    def slot(s):
        """Résolution du créneau (done / actual : séance enregistrée, testés à part)."""
        return {k: s[k] for k in ("session", "planned", "modified")}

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
        self.assertEqual({"session": "Libre", "planned": "A", "modified": True}, self.slot(sam["morning"]))
        self.assertEqual({"session": "Core", "planned": "Core", "modified": False}, self.slot(sam["evening"]))

    def test_dated_rest_is_explicit(self):
        self.store["planning_changes"] = {("test-program-id", "2026-03-15", "morning"): None}
        dim = self.day(self.week(), "2026-03-15")
        self.assertEqual({"session": None, "planned": "B", "modified": True}, self.slot(dim["morning"]))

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

    def test_missed_session_of_yesterday_assigned_today_leaves_yesterday_as_is(self):
        """Repos pris vendredi 13 au lieu de « Libre » ; « Libre » assignée au samedi 14."""
        self.store["morning_schedule"]["Ven"] = "Libre"
        before = self.week()
        self.assertFalse(self.day(before, "2026-03-13")["morning"]["done"])
        r = self.change({"action": "set", "scope": "week", "date": "2026-03-14",
                         "slot": "morning", "session": "Libre"})
        self.assertEqual(200, r.status_code)
        after = self.json(r)
        self.assertEqual("Libre", self.day(after, "2026-03-14")["morning"]["session"])
        # Une seule ligne écrite ; tous les autres jours (dont J-1) identiques.
        self.assertEqual({("test-program-id", "2026-03-14", "morning"): "Libre"}, self.store["planning_changes"])
        self.assertEqual([d for d in before["days"] if d["date"] != "2026-03-14"],
                         [d for d in after["days"] if d["date"] != "2026-03-14"])
        self.assertEqual({"Ven": "Libre", "Sam": "A", "Dim": "B", "Lun": "A"}, self.store["morning_schedule"])

    def test_next_week_is_untouched(self):
        self.change({"action": "set", "scope": "week", "date": "2026-03-14",
                     "slot": "morning", "session": "Libre"})
        payload = self.week()
        self.assertEqual("Libre", self.day(payload, "2026-03-14")["morning"]["session"])
        self.assertEqual({"session": "A", "planned": "A", "modified": False},
                         self.slot(self.day(payload, "2026-03-21")["morning"]))

    def test_always_modifies_weekly_plan(self):
        r = self.change({"action": "set", "scope": "always", "date": "2026-03-15",
                         "slot": "morning", "session": "Libre"})
        self.assertEqual(200, r.status_code)
        self.assertEqual("Libre", self.store["morning_schedule"]["Dim"])
        payload = self.json(r)
        for date in ("2026-03-15", "2026-03-22"):
            self.assertEqual({"session": "Libre", "planned": "Libre", "modified": False},
                             self.slot(self.day(payload, date)["morning"]))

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
        with patch.object(self.db, "apply_planning_rows", return_value=False):
            r = self.change({"action": "set", "date": "2026-03-14", "slot": "morning", "session": "Libre"})
        self.assertEqual(500, r.status_code)
        self.assertIn("error", self.json(r))
        self.assertNotIn("partial", self.json(r))


class TestAtomicWrites(PlanningBase):
    """swap / move = UN seul appel d'écriture (fonction SQL atomique), jamais à moitié."""

    def swap(self, scope="week"):
        return self.change({"action": "swap", "scope": scope,
                            "a": {"date": "2026-03-14", "slot": "morning"},
                            "b": {"date": "2026-03-15", "slot": "morning"}})

    def test_swap_is_a_single_write_with_both_rows(self):
        real = self.db.apply_planning_rows
        with patch.object(self.db, "apply_planning_rows", side_effect=real) as spy:
            self.assertEqual(200, self.swap().status_code)
        spy.assert_called_once()
        changes, weekly, clear = spy.call_args.args
        self.assertEqual({("2026-03-14", "morning", "B"), ("2026-03-15", "morning", "A")},
                         {(c["date"], c["slot"], c["session"]) for c in changes})

    def test_swap_always_is_a_single_write(self):
        real = self.db.apply_planning_rows
        with patch.object(self.db, "apply_planning_rows", side_effect=real) as spy:
            self.assertEqual(200, self.swap("always").status_code)
        spy.assert_called_once()
        self.assertEqual("B", self.store["morning_schedule"]["Sam"])
        self.assertEqual("A", self.store["morning_schedule"]["Dim"])

    def test_failed_swap_writes_neither_row(self):
        with patch.object(self.db, "apply_planning_rows", return_value=False):
            r = self.swap()
        self.assertEqual(500, r.status_code)
        self.assertFalse(self.store.get("planning_changes"))
        self.assertEqual({"Sam": "A", "Dim": "B", "Lun": "A"}, self.store["morning_schedule"])

    def test_failed_move_writes_neither_row(self):
        with patch.object(self.db, "apply_planning_rows", return_value=False):
            r = self.change({"action": "move", "from": {"date": "2026-03-14", "slot": "morning"},
                             "to": {"date": "2026-03-15", "slot": "morning"}})
        self.assertEqual(500, r.status_code)
        self.assertFalse(self.store.get("planning_changes"))


class TestApplyPlanningRowsDb(BaseRouteTest):
    """db_programs.apply_planning_rows : une lecture des séances puis UN appel RPC ;
    aucune écriture table par table ; échec RPC → False (rien d'autre écrit)."""

    class Client:
        def __init__(self, fail=False):
            self.fail, self.rpcs, self.table_writes = fail, [], []

        def table(self, name):
            client = self

            class Q:
                def select(self, *a): return self
                def eq(self, *a): return self
                def in_(self, *a): return self
                def upsert(self, *a, **k): client.table_writes.append(name); return self
                def insert(self, *a, **k): client.table_writes.append(name); return self
                def delete(self, *a, **k): client.table_writes.append(name); return self
                def execute(self):
                    from types import SimpleNamespace
                    return SimpleNamespace(data=[{"id": "id-a", "name": "A"}, {"id": "id-b", "name": "B"}])
            return Q()

        def rpc(self, name, params):
            client = self

            class R:
                def execute(self):
                    if client.fail:
                        raise RuntimeError("transaction annulée")
                    client.rpcs.append((name, params))
            return R()

    def run_apply(self, fail=False):
        import db_core, db_programs
        client = self.Client(fail)
        with patch.object(db_core, "_client", client), patch.object(db_core, "MODE", "ONLINE"):
            ok = db_programs.apply_planning_rows(
                [{"date": "2026-03-14", "slot": "morning", "session": "B"},
                 {"date": "2026-03-15", "slot": "morning", "session": "A"}], [], [], program_id="p1")
        return ok, client

    def test_one_rpc_with_both_rows(self):
        ok, client = self.run_apply()
        self.assertTrue(ok)
        self.assertEqual(1, len(client.rpcs))
        name, params = client.rpcs[0]
        self.assertEqual("apply_planning_rows", name)
        self.assertEqual([{"date": "2026-03-14", "slot": "morning", "session_id": "id-b"},
                          {"date": "2026-03-15", "slot": "morning", "session_id": "id-a"}], params["p_changes"])
        self.assertEqual([], client.table_writes)

    def test_rpc_failure_returns_false_without_other_writes(self):
        ok, client = self.run_apply(fail=True)
        self.assertFalse(ok)
        self.assertEqual([], client.rpcs)
        self.assertEqual([], client.table_writes)


class TestStartedSlotGuard(PlanningBase):
    """Un créneau d'aujourd'hui avec des séries enregistrées ne change plus de séance."""

    def setUp(self):
        super().setUp()
        self.store["logged_slots"] = {("2026-03-14", "morning")}

    def test_started_morning_refused_409_with_message(self):
        r = self.change({"action": "set", "date": "2026-03-14", "slot": "morning", "session": "Libre"})
        self.assertEqual(409, r.status_code)
        self.assertIn("déjà des séries enregistrées", self.json(r)["error"])
        self.assertFalse(self.store.get("planning_changes"))

    def test_swap_touching_started_slot_refused(self):
        r = self.change({"action": "swap", "a": {"date": "2026-03-14", "slot": "morning"},
                         "b": {"date": "2026-03-15", "slot": "morning"}})
        self.assertEqual(409, r.status_code)
        self.assertFalse(self.store.get("planning_changes"))

    def test_always_on_started_today_refused(self):
        r = self.change({"action": "set", "scope": "always", "date": "2026-03-14",
                         "slot": "morning", "session": "Libre"})
        self.assertEqual(409, r.status_code)
        self.assertEqual("A", self.store["morning_schedule"]["Sam"])

    def test_restore_of_started_modified_slot_refused(self):
        self.store["planning_changes"] = {("test-program-id", "2026-03-14", "morning"): "Libre"}
        self.assertEqual(409, self.change({"action": "restore", "date": "2026-03-14"}).status_code)

    def test_untouched_or_other_slots_still_allowed(self):
        self.assertEqual(200, self.change({"action": "set", "date": "2026-03-14", "slot": "evening",
                                           "session": "Libre"}).status_code)
        self.assertEqual(200, self.change({"action": "set", "date": "2026-03-15", "slot": "morning",
                                           "session": "Libre"}).status_code)
        # Remettre la même séance ne change rien au créneau entamé : accepté.
        self.assertEqual(200, self.change({"action": "set", "date": "2026-03-14", "slot": "morning",
                                           "session": "A"}).status_code)

    def test_unreadable_logs_refuse_with_503(self):
        with patch.object(self.db, "slot_has_logged_sets", side_effect=RuntimeError("down")):
            r = self.change({"action": "set", "date": "2026-03-14", "slot": "evening", "session": "Libre"})
        self.assertEqual(503, r.status_code)


class TestOldOverrideRemoved(PlanningBase):
    def test_session_override_endpoint_is_gone(self):
        self.assertEqual(404, self.get("/api/session_override").status_code)
        self.assertEqual(404, self.post("/api/session_override", {"session": "A"}).status_code)

    def test_stored_session_override_is_ignored(self):
        self.store["profile"] = {"session_override": '{"date": "2026-03-14", "session": "Libre"}'}
        from planner import sessions_for_date
        self.assertEqual("A", sessions_for_date("2026-03-14", {"A": {}, "Libre": {}})[0])


class TestDoneFlags(PlanningBase):
    """Lot 5 : chaque créneau dit si une séance a été enregistrée (done) et laquelle (actual)."""

    def test_done_and_actual_follow_logged_sessions(self):
        rows = [{"date": "2026-03-13", "session_name": "Vendredi A", "session_type": "morning"},
                {"date": "2026-03-14", "session_name": "Bonus", "session_type": "bonus"}]
        with patch("weekly_volume._done_sessions", return_value=rows):
            payload = self.week()
        fri = self.day(payload, "2026-03-13")
        self.assertEqual((True, "A"), (fri["morning"]["done"], fri["morning"]["actual"]))
        self.assertEqual((False, None), (fri["evening"]["done"], fri["evening"]["actual"]))
        sat = self.day(payload, "2026-03-14")
        self.assertFalse(sat["morning"]["done"], "bonus : pas un créneau du planning")
        self.assertFalse(self.day(payload, "2026-03-16")["morning"]["done"], "jour futur")

    def test_unreadable_sessions_give_null_never_false(self):
        with patch("weekly_volume._done_sessions", side_effect=RuntimeError("down")):
            payload = self.week()
        self.assertIsNone(self.day(payload, "2026-03-13")["morning"]["done"])
        self.assertFalse(self.day(payload, "2026-03-16")["morning"]["done"])
