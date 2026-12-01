"""Lot 5 : « Décaler la semaine d'un jour » (action shift_week, cette semaine seulement).

Aujourd'hui figé au mardi 2026-03-10 : semaine lun 9 → dim 15.
"""
import sys
from unittest.mock import patch

from conftest import BaseRouteTest

TUE, WED, THU, FRI, SAT, SUN = ("2026-03-10", "2026-03-11", "2026-03-12",
                                "2026-03-13", "2026-03-14", "2026-03-15")


class ShiftWeek(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.db = sys.modules["db"]
        for target, kw in (("get_full_program", {"return_value": {"A": {}, "B": {}, "Libre": {}, "Core": {}}}),):
            p = patch.object(self.db, target, **kw); p.start(); self.addCleanup(p.stop)
        p = patch("planner.get_today_date", return_value=TUE); p.start(); self.addCleanup(p.stop)
        self.store["morning_schedule"] = {"Lun": "A", "Mar": "B", "Mer": "A", "Jeu": "Libre",
                                          "Ven": "B", "Sam": "A"}
        self.store["evening_schedule"] = {}

    def mornings(self):
        r = self.get("/api/effective_week")
        self.assertEqual(200, r.status_code)
        return {d["date"]: d["morning"]["session"] for d in self.json(r)["days"][:7]}

    def shift(self, **body):
        return self.post("/api/planning_change", {"action": "shift_week", **body})

    def test_each_remaining_day_slides_one_day_this_week_only(self):
        self.assertEqual(200, self.shift().status_code)
        m = self.mornings()
        self.assertEqual([None, "B", "A", "Libre", "B", "A"], [m[d] for d in (TUE, WED, THU, FRI, SAT, SUN)])
        self.assertEqual("A", m["2026-03-09"], "lundi passé intact")
        self.assertEqual("B", self.store["morning_schedule"]["Mar"], "planning hebdo intact")

    def test_overflow_requires_choosing_the_session_to_skip(self):
        self.store["morning_schedule"]["Dim"] = "Core"
        r = self.shift()
        self.assertEqual(409, r.status_code)
        self.assertTrue(self.json(r)["skip_required"])
        self.assertEqual({}, self.store.get("planning_changes", {}), "rien d'écrit")
        preview = self.json(self.shift(dry_run=True))
        self.assertTrue(preview["overflow"])
        self.assertEqual([TUE, WED, THU, FRI, SAT, SUN], [c["date"] for c in preview["candidates"]])
        # Sauter jeudi (Libre) : mar→mer, mer→jeu ; vendredi et après restent en place.
        self.assertEqual(200, self.shift(skip=THU).status_code)
        m = self.mornings()
        self.assertEqual([None, "B", "A", "B", "A", "Core"], [m[d] for d in (TUE, WED, THU, FRI, SAT, SUN)])

    def test_starts_tomorrow_when_today_has_logged_sets(self):
        self.store["logged_slots"] = {(TUE, "morning")}
        self.assertEqual(200, self.shift().status_code)
        m = self.mornings()
        self.assertEqual(["B", None, "A", "Libre", "B", "A"], [m[d] for d in (TUE, WED, THU, FRI, SAT, SUN)])

    def test_dry_run_previews_without_writing(self):
        preview = self.json(self.shift(dry_run=True))
        self.assertEqual(TUE, preview["start"])
        self.assertFalse(preview["overflow"])
        self.assertEqual([None, "B", "A", "Libre", "B", "A"], [d["morning"] for d in preview["days"]])
        self.assertEqual({}, self.store.get("planning_changes", {}))

    def test_atomic_failure_writes_nothing(self):
        with patch.object(self.db, "apply_planning_rows", return_value=False):
            self.assertEqual(500, self.shift().status_code)
        self.assertEqual({}, self.store.get("planning_changes", {}))

    def test_restore_week_undoes_the_shift(self):
        before = self.mornings()
        self.shift()
        self.assertNotEqual(before, self.mornings())
        self.assertEqual(200, self.post("/api/planning_change", {"action": "restore_week"}).status_code)
        self.assertEqual(before, self.mornings())

    def test_invalid_skip_is_refused(self):
        self.store["morning_schedule"]["Dim"] = "Core"
        self.assertEqual(400, self.shift(skip="2026-03-09").status_code)   # jour passé
