"""Lot 2 : les lectures par nom comparent le nom CANONIQUE des deux côtés.

Un historique « Lundi Push A » est retrouvé pour une séance nommée « Push A ».
workout_sessions.session_name n'est jamais modifié (aucune écriture ici).
"""
import os
import sys
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db_core  # noqa: E402
import db_sessions  # noqa: E402


class _Query:
    """Faux client PostgREST : enregistre les filtres, renvoie des lignes fixes, refuse toute écriture."""

    def __init__(self, rows, calls):
        self.rows, self.calls = rows, calls

    def __getattr__(self, name):
        if name in ("insert", "update", "upsert", "delete"):
            raise AssertionError("écriture interdite : l'historique n'est jamais modifié")

        def chain(*args, **kwargs):
            self.calls.append((name, args))
            return self
        return chain

    def execute(self):
        return SimpleNamespace(data=list(self.rows))


class _Client:
    def __init__(self, rows):
        self.rows, self.calls = rows, []

    def table(self, name):
        self.calls.append(("table", (name,)))
        return _Query(self.rows, self.calls)


def _with_client(rows):
    client = _Client(rows)
    return client, patch.multiple(db_core, _client=client, MODE="ONLINE")


def test_previous_session_by_name_finds_weekday_history():
    rows = [{"id": 3, "date": "2026-11-25", "session_name": "Super Push A"},
            {"id": 2, "date": "2026-11-23", "session_name": "Lundi Push A"},
            {"id": 1, "date": "2026-11-16", "session_name": "Push A"}]
    client, ctx = _with_client(rows)
    with ctx:
        found = db_sessions.get_previous_session_by_name("2026-11-30", "Push A")
    assert found["id"] == 2
    assert ("ilike", ("session_name", "%Push A")) in client.calls


def test_previous_session_by_name_symmetric():
    # Le programme porte encore l'ancien nom, l'historique le nouveau : même séance.
    client, ctx = _with_client([{"id": 9, "date": "2026-11-29", "session_name": "Push A"}])
    with ctx:
        assert db_sessions.get_previous_session_by_name("2026-11-30", "Lundi AM — Push A")["id"] == 9


def test_previous_session_by_name_escapes_like_wildcards():
    client, ctx = _with_client([])
    with ctx:
        db_sessions.get_previous_session_by_name("2026-11-30", "Lundi 100%_test")
    assert ("ilike", ("session_name", "%100\\%\\_test")) in client.calls


def test_progression_session_exact_match_is_canonical():
    rows = [{"id": 7, "date": "2026-11-23", "session_type": "morning", "session_name": "Lundi Push A"}]
    client, ctx = _with_client(rows)
    with ctx, patch.object(db_sessions, "get_exercise_logs_for_session_with_names",
                           side_effect=AssertionError("le match exact suffit")):
        found = db_sessions.get_progression_session("2026-11-30", "morning", "Push A", ["Bench"], previous=True)
    assert found["id"] == 7


def test_session_progression_engine_groups_old_and_new_names():
    import session_progression_engine as engine
    sessions = [
        {"date": "2026-11-29", "completed": True, "session_name": "Push A", "duration_min": 60},
        {"date": "2026-11-22", "completed": True, "session_name": "Lundi Push A", "duration_min": 55},
        {"date": "2026-11-15", "completed": True, "session_name": "Lundi Push A", "duration_min": 50},
    ]
    with patch.object(engine.db, "get_workout_sessions", return_value=sessions, create=True), \
         patch.object(engine.db, "get_session_volume_map", return_value={}, create=True), \
         patch.object(engine, "_today_iso", return_value="2026-11-30"):
        result = engine.compute()
    names = [r["session_name"] for r in result["sessions"]]
    assert names == ["Push A"]


def test_coach_volume_delta_uses_weekday_history():
    import types
    from routes import coach_insights
    history = [{"date": f"2026-11-{d}", "session_name": "Lundi Push A", "rpe": 8} for d in (9, 16, 23)]
    fake_db = types.SimpleNamespace(get_workout_sessions=lambda limit: history)
    with patch.dict(sys.modules, {"db": fake_db}):
        delta = coach_insights._compute_volume_delta("s1", "Push A", 9, "2026-11-30")
    assert delta == 12  # (9 - 8) / 8 → 12,5 % arrondi


def test_readiness_days_since_keys_are_canonical():
    import inspect
    import readiness
    src = inspect.getsource(readiness)
    assert 'canonical_session_name(s.get("session_name"))' in src
