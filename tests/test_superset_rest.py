"""Lot 6 : repos de fin de tour du superset (rest_after_superset) — réglable, lu par la Séance.

Avant : get_session_supersets renvoyait 120 en dur. Après : la valeur réglée, ou None
(l'app garde alors son défaut, SupersetRest.defaultSeconds).
"""
import os
import sys
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))
import db_programs  # noqa: E402

from conftest import BaseRouteTest  # noqa: E402
from test_session_edit_by_id import FakeRows  # noqa: E402


class _Query:
    def __init__(self, data):
        self._data = data

    def __getattr__(self, _name):          # select / eq / in_ / not_ / is_ / order …
        return lambda *a, **k: self

    @property
    def not_(self):
        return self

    def execute(self):
        return type("R", (), {"data": self._data})()


class _Client:
    def __init__(self, rows):
        self.rows = rows

    def table(self, name):
        return _Query({"program_sessions": [{"id": "s1", "name": "Push A"}],
                       "program_blocks": [{"id": "b1"}],
                       "program_block_exercises": self.rows}[name])


def _supersets(rows):
    with patch.object(db_programs, "db_core") as dbc:
        dbc._client = _Client(rows)
        dbc.MODE = "ONLINE"
        return db_programs.get_session_supersets()


def test_rest_is_the_configured_value():
    rows = [{"superset_group": "SS1", "superset_position": 1, "rest_after_superset": 90, "exercises": {"name": "Fly"}},
            {"superset_group": "SS1", "superset_position": 2, "rest_after_superset": 90, "exercises": {"name": "Raise"}}]
    assert _supersets(rows) == {"Push A": {"SS1": {"A": "Fly", "B": "Raise", "rest": 90}}}


def test_rest_unset_is_none_never_invented():
    rows = [{"superset_group": "SS1", "superset_position": 1, "rest_after_superset": None, "exercises": {"name": "Fly"}},
            {"superset_group": "SS1", "superset_position": 2, "rest_after_superset": None, "exercises": {"name": "Raise"}}]
    assert _supersets(rows)["Push A"]["SS1"]["rest"] is None


class SupersetRestEdit(BaseRouteTest):
    """Classe autonome (pas d'héritage d'une classe de tests : ses tests seraient rejoués)."""

    def setUp(self):
        super().setUp()
        self.fake = FakeRows()
        self.fake.rest_writes = []
        db = sys.modules["db"]
        for name in ("get_program_session", "get_session_rows", "set_superset_pair"):
            p = patch.object(db, name, getattr(self.fake, name)); p.start(); self.addCleanup(p.stop)

        def set_superset_rest(block_id, group, seconds):
            hit = [r for r in self.fake.rows if r["block_id"] == block_id and r["superset_group"] == group]
            for r in hit:
                r["rest_after_superset"] = seconds
            self.fake.rest_writes.append((block_id, group, seconds))
            return bool(hit)
        p = patch.object(sys.modules["db"], "set_superset_rest", set_superset_rest, create=True)
        p.start()
        self.addCleanup(p.stop)
        self.edit("session_superset_link", row_id="r1")      # r1 + r2 → SS1

    def edit(self, action, **body):
        return self.post("/api/programme", {"action": action, "session_id": "s-push", **body})

    def test_sets_rest_on_whole_superset_by_id(self):
        r = self.edit("session_superset_rest", row_id="r2", rest_seconds=90)
        self.assertEqual(200, r.status_code)
        self.assertEqual([("b-push", "SS1", 90)], self.fake.rest_writes)
        self.assertEqual([90, 90], [self.fake.by_id(i)["rest_after_superset"] for i in ("r1", "r2")])
        self.assertEqual(200, self.edit("session_superset_rest", row_id="r1", rest_seconds=None).status_code)
        self.assertIsNone(self.fake.by_id("r2")["rest_after_superset"], "null = défaut de l'app")

    def test_refusals(self):
        self.assertEqual(409, self.edit("session_superset_rest", row_id="r3", rest_seconds=90).status_code)
        for bad in (0, 601, True, "90"):
            self.assertEqual(400, self.edit("session_superset_rest", row_id="r1", rest_seconds=bad).status_code)
        self.assertEqual(404, self.edit("session_superset_rest", row_id="nope", rest_seconds=90).status_code)
        self.assertEqual([], self.fake.rest_writes)
