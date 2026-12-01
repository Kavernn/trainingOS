"""Lot 4 : démarrer un mésocycle, « je prends ma décharge », annuler ; horloge unique."""
from unittest.mock import patch

from conftest import BaseRouteTest

RAPPORT = {"fatigue_score": 10, "stagnants": [], "fatigue_rpe": False, "rpe_moyen_3": 7.0,
           "performance_drops": [], "planned_deload_due": False, "weeks_since_deload": 2.0,
           "weeks_target": 6, "acwr": 1.0, "acwr_trigger": False, "recommande": False}


class MesocycleRoutes(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.store["deload_periods"] = []
        for target, value in (("deload.analyser_deload", RAPPORT), ("weights.load_weights", {})):
            p = patch(target, return_value=value); p.start(); self.addCleanup(p.stop)
        self.set_today("2026-12-02")                        # mercredi

    def set_today(self, day):
        for target in ("utils._today_mtl", "routes.deload_management._today_mtl"):
            p = patch(target, return_value=day); p.start(); self.addCleanup(p.stop)

    def state(self):
        r = self.get("/api/mesocycle")
        self.assertEqual(200, r.status_code)
        return self.json(r)

    def test_no_date_no_mesocycle_and_no_deload_planning(self):
        self.assertIsNone(self.state()["cycle"])
        r = self.post("/api/mesocycle/deload", {})
        self.assertEqual(409, r.status_code)
        self.assertIn("Aucun mésocycle", self.json(r)["error"])

    def test_start_uses_monday_of_current_week(self):
        payload = self.json(self.post("/api/mesocycle/start", {}))
        self.assertEqual("2026-11-30", self.store["cycle_start_date"])
        self.assertEqual({"start": "2026-11-30", "week": 1, "phase": "accumulation"},
                         {k: payload["cycle"][k] for k in ("start", "week", "phase")})

    def test_planned_deload_is_next_week_then_new_cycle_starts_the_monday_after(self):
        self.store["cycle_start_date"] = "2026-10-05"
        payload = self.json(self.post("/api/mesocycle/deload", {}))
        self.assertEqual({"start": "2026-12-07", "end": "2026-12-13"}, payload["deload"]["planned"])
        self.assertIsNone(payload["deload"]["active"])
        self.assertFalse(payload["cycle"]["is_deload_today"])
        self.assertEqual(9, payload["cycle"]["week"])
        # Pendant la semaine de décharge : logique de décharge existante (phase deload, décharge active).
        self.set_today("2026-12-09")
        during = self.state()
        self.assertEqual({"start": "2026-12-07", "end": "2026-12-13"}, during["deload"]["active"])
        self.assertIsNone(during["deload"]["planned"])
        self.assertEqual("deload", during["cycle"]["phase"])
        self.assertTrue(during["cycle"]["is_deload_today"])
        # Le lendemain de la fin : nouveau cycle au lundi, automatiquement à la lecture.
        self.set_today("2026-12-14")
        after = self.state()
        self.assertEqual({"start": "2026-12-14", "week": 1, "phase": "accumulation"},
                         {k: after["cycle"][k] for k in ("start", "week", "phase")})
        self.assertIsNone(after["deload"]["active"])
        self.assertEqual("2026-10-05", self.store["cycle_start_date"], "aucune écriture : calcul à la lecture")

    def test_cancel_before_start_removes_the_plan(self):
        self.store["cycle_start_date"] = "2026-10-05"
        self.post("/api/mesocycle/deload", {})
        payload = self.json(self.post("/api/mesocycle/deload/cancel", {}))
        self.assertIsNone(payload["deload"]["planned"])
        self.assertEqual([], self.store["deload_periods"])

    def test_cancel_refused_once_started_or_when_nothing_planned(self):
        self.store["cycle_start_date"] = "2026-10-05"
        self.assertEqual(409, self.post("/api/mesocycle/deload/cancel", {}).status_code)
        self.post("/api/mesocycle/deload", {})
        self.set_today("2026-12-08")
        r = self.post("/api/mesocycle/deload/cancel", {})
        self.assertEqual(409, r.status_code)
        self.assertIn("déjà commencé", self.json(r)["error"])
        self.assertEqual(1, len(self.store["deload_periods"]))

    def test_second_plan_refused(self):
        self.store["cycle_start_date"] = "2026-10-05"
        self.post("/api/mesocycle/deload", {})
        self.assertEqual(409, self.post("/api/mesocycle/deload", {}).status_code)

    def test_overdue_open_deload_is_closed_before_planning(self):
        self.store["cycle_start_date"] = "2026-10-05"
        self.store["deload_periods"] = [{"started_at": "2026-11-16", "scheduled_end": "2026-11-22",
                                         "completed_at": None, "duration_days": 6}]
        self.assertEqual(200, self.post("/api/mesocycle/deload", {}).status_code)
        self.assertEqual("2026-11-22", self.store["deload_periods"][0]["completed_at"])

    def test_suggestion_is_the_existing_recommendation(self):
        self.store["cycle_start_date"] = "2026-10-05"
        suggestion = self.state()["suggestion"]
        self.assertFalse(suggestion["suggested"])
        self.assertEqual(6, len(suggestion["signals"]))

    def test_write_failure_is_explicit(self):
        import sys
        self.store["cycle_start_date"] = "2026-10-05"
        with patch.object(sys.modules["db"], "insert_deload_period", return_value=False):
            self.assertEqual(500, self.post("/api/mesocycle/deload", {}).status_code)

    # ── Stats « activer maintenant » = même logique que « je prends ma décharge » ──
    def test_same_refusals_and_messages(self):
        for setup in ("no_cycle", "planned", "active"):
            self.store["deload_periods"] = []
            self.store["cycle_start_date"] = None if setup == "no_cycle" else "2026-10-05"
            if setup == "planned":
                self.post("/api/mesocycle/deload", {})
            if setup == "active":
                self.post("/api/deload/activate", {})
            before = list(self.store["deload_periods"])
            a = self.post("/api/deload/activate", {})
            b = self.post("/api/mesocycle/deload", {})
            self.assertEqual((409, 409), (a.status_code, b.status_code), setup)
            self.assertEqual(self.json(a)["error"], self.json(b)["error"], setup)
            self.assertEqual(before, self.store["deload_periods"], f"{setup} : aucune écriture")

    def test_activate_starts_today_and_returns_the_reread_state(self):
        self.store["cycle_start_date"] = "2026-10-05"
        payload = self.json(self.post("/api/deload/activate", {"duration_days": 7}))
        self.assertEqual({"start": "2026-12-02", "end": "2026-12-09"}, payload["deload"]["active"])
        self.assertEqual("deload", payload["cycle"]["phase"])

    def test_activate_closes_overdue_deload_instead_of_index_error(self):
        self.store["cycle_start_date"] = "2026-10-05"
        self.store["deload_periods"] = [{"started_at": "2026-11-16", "scheduled_end": "2026-11-22",
                                         "completed_at": None, "duration_days": 6}]
        self.assertEqual(200, self.post("/api/deload/activate", {}).status_code)
        self.assertEqual("2026-11-22", self.store["deload_periods"][0]["completed_at"])

    def test_activate_write_failure_is_explicit(self):
        import sys
        self.store["cycle_start_date"] = "2026-10-05"
        with patch.object(sys.modules["db"], "insert_deload_period", return_value=False):
            r = self.post("/api/deload/activate", {})
        self.assertEqual(500, r.status_code)
        self.assertEqual("Décharge non planifiée", self.json(r)["error"])
