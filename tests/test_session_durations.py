"""Lot 7 : durée réelle moyenne par séance (programme_data.session_durations)."""
import os
import sys
from unittest.mock import MagicMock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))
from session_names import session_durations  # noqa: E402
from conftest import BaseRouteTest  # noqa: E402


def s(date, name, minutes, completed=True):
    return {"date": date, "session_name": name, "duration_min": minutes, "completed": completed}


# Historique réel de Push B (prod, 2026-12-01) : 36 ; 14 + 25 ; 20 + 37 → (36 + 39 + 57) / 3 = 44.
PUSH_B = [s("2026-11-26", "Jeudi Push B", 36),
          s("2026-11-19", "Jeudi AM — Push B", 14), s("2026-11-19", "Jeudi PM — Push B", 25),
          s("2026-11-12", "Jeudi AM — Push B", 20), s("2026-11-12", "Jeudi PM — Push B", 37)]


def test_am_pm_summed_by_date_average_of_last_three_dates():
    older = [s("2026-11-05", "Jeudi Push B", 90)]
    assert session_durations(PUSH_B + older) == {"Push B": {"avg_min": 44, "n": 3}}


def test_incomplete_or_unmeasured_ignored_never_invented():
    out = session_durations([
        s("2026-11-30", "Push A", 50, completed=False),     # non terminée : ignorée
        s("2026-11-28", "Push A", None),                    # terminée sans durée : date écartée
        s("2026-11-21", "Lundi AM — Push A", 10), s("2026-11-21", "Lundi PM — Push A", None),  # morceau sans durée
        s("2026-11-14", "Push A", 41),
    ])
    assert out == {"Push A": {"avg_min": 41, "n": 1}}


def test_no_history_means_absent_key():
    assert session_durations([s("2026-11-30", "Legs A", 0), s("2026-11-29", "Legs B", 40, completed=False)]) == {}
    assert session_durations([]) == {}


class ProgrammeDataDurations(BaseRouteTest):
    def test_route_exposes_session_durations(self):
        db = sys.modules["db"]
        original = db.get_workout_sessions
        db.get_workout_sessions = MagicMock(return_value=PUSH_B)
        self.addCleanup(setattr, db, "get_workout_sessions", original)
        body = self.json(self.get("/api/programme_data"))
        self.assertEqual({"Push B": {"avg_min": 44, "n": 3}}, body["session_durations"])
        db.get_workout_sessions.assert_called_once_with(limit=200)
