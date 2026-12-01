"""Lot 3 : volume hebdomadaire unique (prévu + fait + seuils + statut).

Semaine de TODAY (conftest, samedi 2026-03-14) : lundi 2026-03-09 → dimanche 2026-03-15.
"""
import os
import sys
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from conftest import BaseRouteTest  # noqa: E402

CATALOG = {
    "Bench": {"muscle_group": "Pectoraux", "secondary_muscles": ["Triceps", "Épaules"]},
    "Row": {"muscle_group": "Dos", "secondary_muscles": ["Biceps"]},
    "Squat": {"muscle_group": "Quadriceps", "secondary_muscles": ["Fessiers"]},
    "Mystère": {},
}


def _day(date, morning=None, evening=None):
    slot = lambda s: {"session": s, "planned": s, "modified": False}
    return {"date": date, "day": "?", "morning": slot(morning), "evening": slot(evening)}


def _row(i, date, name, sets):
    return {"id": f"l{i}", "session_id": f"s{date}", "exercise_id": f"e{name}",
            "weight": 100, "reps": 8, "sets_json": [{"weight": 100, "reps": 8}] * sets,
            "workout_sessions": {"date": date},
            "exercises": {"name": name, "tracking_type": "reps", **CATALOG.get(name, {})}}


def compute(days, program, rows=()):
    import weekly_volume
    with patch("analytics_adapter.is_deload_day", return_value=False):
        return weekly_volume.compute_weekly_volume(
            week_start="2026-03-09", week_end="2026-03-15", effective_days=days,
            program=program, catalog=CATALOG, done_rows=list(rows))


def muscle(result, name):
    return next(m for m in result["muscles"] if m["muscle"] == name)


def test_principal_counts_one_secondary_half():
    r = compute([_day("2026-03-09", "Push")], {"Push": {"Bench": "4x8"}})
    assert muscle(r, "Pectoraux")["planned"] == 4
    assert muscle(r, "Triceps")["planned"] == 2
    assert muscle(r, "Épaules")["planned"] == 2


def test_morning_and_evening_both_count():
    r = compute([_day("2026-03-09", "Push", "Push")], {"Push": {"Bench": "3x10"}})
    assert muscle(r, "Pectoraux")["planned"] == 6


def test_unreadable_scheme_listed_never_counted():
    r = compute([_day("2026-03-10", "Push")], {"Push": {"Bench": "1xmax", "Row": "3x10"}})
    assert muscle(r, "Pectoraux")["planned"] == 0
    assert muscle(r, "Dos")["planned"] == 3
    assert r["unreadable"] == [{"date": "2026-03-10", "slot": "morning", "session": "Push",
                                "exercise": "Bench", "scheme": "1xmax"}]


def test_exercise_without_muscle_is_listed():
    r = compute([_day("2026-03-10", "Mix")], {"Mix": {"Mystère": "3x10"}})
    assert r["unmapped"] == ["Mystère"]


def test_done_counts_only_logs_of_the_week():
    rows = [_row(1, "2026-03-10", "Bench", 3),   # dans la semaine
            _row(2, "2026-03-08", "Bench", 5),   # dimanche précédent : hors semaine
            _row(3, "2026-03-16", "Bench", 5)]   # lundi suivant : hors semaine
    r = compute([], {}, rows)
    assert muscle(r, "Pectoraux")["done"] == 3
    assert muscle(r, "Triceps")["done"] == 1.5


def test_done_equals_stats_engine_for_same_rows():
    from datetime import date
    from analytics_adapter import adapt_analytics_rows
    from metric_semantics import DateWindow
    from muscle_workload_analytics import summarize_muscle_workload
    rows = [_row(1, "2026-03-10", "Bench", 4), _row(2, "2026-03-12", "Row", 3)]
    period = DateWindow(date(2026, 3, 9), date(2026, 3, 15))
    with patch("analytics_adapter.is_deload_day", return_value=False):
        adapted = adapt_analytics_rows(rows, period=period)
        stats = {w.muscle: w.direct_set_count + 0.5 * w.indirect_set_count
                 for w in summarize_muscle_workload(adapted.training_load_exposures, adapted.assignments,
                                                    period=period).muscles}
    r = compute([], {}, rows)
    for name, value in stats.items():
        assert muscle(r, name)["done"] == round(value, 1), name


def test_thresholds_are_server_table_and_status_uses_planned():
    r = compute([_day("2026-03-09", "Push")], {"Push": {"Bench": "4x8"}})
    pecs = muscle(r, "Pectoraux")
    assert (pecs["mev"], pecs["mav"], pecs["mrv"]) == (8, 16, 22)
    assert pecs["status"] == "below"
    shoulders = muscle(r, "Épaules")           # nom d'affichage résolu (bug Stats corrigé)
    assert (shoulders["mev"], shoulders["mav"], shoulders["mrv"]) == (8, 16, 22)
    r = compute([_day(f"2026-03-{d:02d}", "Push") for d in (9, 10, 11)], {"Push": {"Bench": "4x8"}})
    assert muscle(r, "Pectoraux")["status"] == "within"            # 12
    r = compute([_day(f"2026-03-{d:02d}", "Push") for d in (9, 10, 11, 12, 13)], {"Push": {"Bench": "4x8"}})
    assert muscle(r, "Pectoraux")["status"] == "above"             # 20 > MAV 16


def test_zero_muscles_are_present_and_below_mev():
    r = compute([], {})
    names = [m["muscle"] for m in r["muscles"]]
    assert names[:3] == ["Pectoraux", "Dos", "Épaules"]
    assert all(m["planned"] == 0 and m["status"] == "below" for m in r["muscles"] if m["mev"] and m["tracked"])


class TestWeeklyVolumeRoute(BaseRouteTest):
    """Le prévu suit le planning effectif : un déplacement « cette semaine » change le volume."""

    def setUp(self):
        super().setUp()
        from blocks import make_strength_block
        self.db = sys.modules["db"]
        program = {"Push": {"blocks": [make_strength_block({"Bench": "4x8"}, order=0)]},
                   "Legs": {"blocks": [make_strength_block({"Squat": "5x5"}, order=0)]}}
        for target, value in (("get_full_program", program),):
            p = patch.object(self.db, target, return_value=value); p.start(); self.addCleanup(p.stop)
        for target, value in (("inventory.load_inventory", CATALOG),
                              ("analytics_adapter.fetch_raw_analytics_rows", []),
                              ("analytics_adapter.is_deload_day", False)):
            p = patch(target, return_value=value); p.start(); self.addCleanup(p.stop)
        self.store["morning_schedule"] = {"Lun": "Push", "Sam": "Legs"}
        # Lundi 9 (passé) : Push réellement fait le matin.
        self.done = [{"date": "2026-03-09", "session_name": "Lundi Push", "session_type": "morning"}]
        p = patch("weekly_volume._done_sessions", side_effect=lambda *a: self.done); p.start(); self.addCleanup(p.stop)

    def volume(self):
        r = self.get("/api/weekly_volume")
        self.assertEqual(200, r.status_code)
        return self.json(r)

    def test_planned_follows_a_dated_move_this_week(self):
        before = self.volume()
        self.assertEqual(4, muscle(before, "Pectoraux")["planned"])
        self.assertEqual(5, muscle(before, "Quadriceps")["planned"])
        # Samedi 14 : Legs remplacée par Push cette semaine (changement daté).
        self.store["planning_changes"] = {("test-program-id", "2026-03-14", "morning"): "Push"}
        after = self.volume()
        self.assertEqual(8, muscle(after, "Pectoraux")["planned"])
        self.assertEqual(0, muscle(after, "Quadriceps")["planned"])
        self.assertEqual("2026-03-09", after["week_start"])
        self.assertEqual("2026-03-15", after["week_end"])

    def test_past_day_counts_the_session_actually_done(self):
        # Lundi : Libre faite à la place de Push → prévu de lundi = Legs (séance faite), pas Push.
        self.done = [{"date": "2026-03-09", "session_name": "Legs", "session_type": "morning"}]
        r = self.volume()
        self.assertEqual(0, muscle(r, "Pectoraux")["planned"])
        self.assertEqual(10, muscle(r, "Quadriceps")["planned"], "Legs lundi (fait) + Legs samedi (planning)")

    def test_past_day_without_session_counts_zero(self):
        self.done = []
        self.assertEqual(0, muscle(self.volume(), "Pectoraux")["planned"])

    def test_done_sessions_unreadable_is_503_not_zero(self):
        with patch("weekly_volume._done_sessions", side_effect=RuntimeError("down")):
            self.assertEqual(503, self.get("/api/weekly_volume").status_code)

    def test_no_active_program_is_409(self):
        with patch.object(self.db, "get_full_program", return_value={}):
            self.assertEqual(409, self.get("/api/weekly_volume").status_code)


# Lot 3 — muscles non suivis (UNTRACKED_MUSCLES = {"Cou"}).

NECK = {"Neck Curl": {"muscle_group": "Cou"}}


def test_untracked_muscle_has_no_status_and_no_alert():
    import weekly_volume
    with patch("analytics_adapter.is_deload_day", return_value=False):
        r = weekly_volume.compute_weekly_volume(
            week_start="2026-03-09", week_end="2026-03-15",
            effective_days=[_day("2026-03-09", "Neck")], program={"Neck": {"Neck Curl": "2x15"}},
            catalog={**CATALOG, **NECK}, done_rows=[])
    neck = muscle(r, "Cou")
    assert neck["tracked"] is False
    assert neck["status"] is None                 # 2 < MEV 4, mais aucune alerte
    assert neck["planned"] == 2                   # toujours compté et affiché
    assert all(m["tracked"] for m in r["muscles"] if m["muscle"] != "Cou")


def test_cockpit_targets_skip_untracked_muscles():
    from datetime import date
    from cockpit_analytics_service import _build_targets_map
    from muscle_workload_analytics import MuscleWorkload
    def w(name):
        return MuscleWorkload(muscle=name, direct_set_count=2, indirect_set_count=0, direct_exposure_count=1,
                              indirect_exposure_count=0, session_count=1, active_day_count=1,
                              last_exposure_date=date(2026, 3, 10), weekly_effective_sets=2.0)
    targets = _build_targets_map((w("Cou"), w("Pectoraux")), ())
    assert targets["Cou"] is None
    assert targets["Pectoraux"] == {"mev_week": 8, "mav_week": 16, "mrv_week": 22}


# Jours passés : séance réellement faite (date + créneau), bonus hors prévu.

def test_days_with_done_sessions_rules():
    import weekly_volume
    days = [_day("2026-03-09", "Push", "Core"), _day("2026-03-10", "Pull"), _day("2026-03-14", "Legs")]
    done = [{"date": "2026-03-09", "session_name": "Lundi AM — Legs", "session_type": "morning"},
            {"date": "2026-03-09", "session_name": "Bonus", "session_type": "bonus"},
            {"date": "2026-03-10", "session_name": "Inconnue", "session_type": "morning"}]
    out = weekly_volume.days_with_done_sessions(days, done, ["Push", "Pull", "Legs", "Core"], "2026-03-14")
    assert out[0]["morning"]["session"] == "Legs"      # faite, nom canonique
    assert out[0]["evening"]["session"] is None        # soir rien fait (bonus hors prévu)
    assert out[1]["morning"]["session"] is None        # hors programme → hors prévu
    assert out[2]["morning"]["session"] == "Legs"      # aujourd'hui : planning effectif
