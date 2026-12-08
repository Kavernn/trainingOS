"""Lot 6 : édition de séance PAR IDENTIFIANT (session_id + program_block_exercises.id).

Faux fidèle aux fonctions SQL de la migration 116 (reorder par bloc, paire de superset,
duplication complète) : une écriture multi-lignes est tout ou rien.
"""
import copy
import sys
from unittest.mock import patch

from conftest import BaseRouteTest


class FakeRows:
    def __init__(self):
        self.sessions = {"s-push": {"id": "s-push", "name": "Push A", "program_id": "p1", "session_type": "moderate"},
                         "s-pull": {"id": "s-pull", "name": "Pull A", "program_id": "p1", "session_type": "moderate"}}
        self.catalog = {"Bench Press": "e-bench", "Cable Fly": "e-fly", "Lateral Raise": "e-lat",
                        "Dumbbell Fly": "e-dbfly", "Row": "e-row"}
        meta = {"rest_seconds": 120, "target_rir_min": 1, "target_rir_max": 2, "is_optional": False}
        self.rows = [
            {"id": "r1", "session": "s-push", "block_id": "b-push", "block_order": 0, "block_type": "strength",
             "order_index": 0, "exercise_id": "e-bench", "exercise": "Bench Press", "scheme": "3x5-8",
             "superset_group": None, "superset_position": None, **meta},
            {"id": "r2", "session": "s-push", "block_id": "b-push", "block_order": 0, "block_type": "strength",
             "order_index": 1, "exercise_id": "e-fly", "exercise": "Cable Fly", "scheme": "2x10-15",
             "superset_group": None, "superset_position": None, **meta, "rest_seconds": 75},
            {"id": "r3", "session": "s-push", "block_id": "b-push", "block_order": 0, "block_type": "strength",
             "order_index": 2, "exercise_id": "e-lat", "exercise": "Lateral Raise", "scheme": "3x12-15",
             "superset_group": None, "superset_position": None, **meta, "is_optional": True},
            {"id": "r9", "session": "s-pull", "block_id": "b-pull", "block_order": 0, "block_type": "strength",
             "order_index": 0, "exercise_id": "e-row", "exercise": "Row", "scheme": "3x8",
             "superset_group": None, "superset_position": None, **meta},
        ]
        self.fail_rpc = False

    def by_id(self, row_id):
        return next((r for r in self.rows if r["id"] == row_id), None)

    # ── db fakes ──
    def get_program_session(self, session_id):
        return copy.deepcopy(self.sessions.get(session_id))

    def get_session_rows(self, session_id):
        rows = [copy.deepcopy(r) for r in self.rows if r["session"] == session_id]
        return sorted(rows, key=lambda r: (r["block_order"], r["order_index"]))

    def update_program_row(self, row_id, fields):
        row = self.by_id(row_id)
        if row is None:
            return False
        if "exercise_id" in fields:
            row["exercise"] = next(n for n, i in self.catalog.items() if i == fields["exercise_id"])
        row.update(fields)
        return True

    def delete_program_row(self, row_id):
        before = len(self.rows)
        self.rows = [r for r in self.rows if r["id"] != row_id]
        return len(self.rows) < before

    def clear_superset(self, block_id, group):
        hit = [r for r in self.rows if r["block_id"] == block_id and r["superset_group"] == group]
        for r in hit:
            r["superset_group"] = r["superset_position"] = None
        return bool(hit)

    def _rpc(self):
        if self.fail_rpc:
            raise RuntimeError("rpc down")   # la fonction SQL est une transaction : rien d'écrit

    def reorder_program_rows(self, ids):
        self._rpc()
        positions = {}
        for row_id in ids:
            r = self.by_id(row_id)
            r["order_index"] = positions.get(r["block_id"], 0)
            positions[r["block_id"]] = r["order_index"] + 1

    def set_superset_pair(self, first, second, group):
        self._rpc()
        self.by_id(first).update(superset_group=group, superset_position=1)
        self.by_id(second).update(superset_group=group, superset_position=2)

    def duplicate_program_session(self, session_id, name):
        self._rpc()
        new = f"s-copy-{len(self.sessions)}"
        self.sessions[new] = {**self.sessions[session_id], "id": new, "name": name}
        for r in [r for r in self.rows if r["session"] == session_id]:
            self.rows.append({**copy.deepcopy(r), "id": f"{r['id']}-copy", "session": new,
                              "block_id": f"{r['block_id']}-copy"})
        return new

    def get_exercise_id(self, name):
        return self.catalog.get(name)

    def set_program_session_type(self, session_id, session_type):
        self.sessions[session_id]["session_type"] = session_type

    def get_full_program(self, program_id=None, **_):
        return {s["name"]: {"blocks": []} for s in self.sessions.values() if s["program_id"] == program_id}


class SessionEditById(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.fake = FakeRows()
        db = sys.modules["db"]
        for name in ("get_program_session", "get_session_rows", "update_program_row", "delete_program_row",
                     "clear_superset", "reorder_program_rows", "set_superset_pair",
                     "duplicate_program_session", "get_exercise_id", "get_full_program",
                     "set_program_session_type"):
            p = patch.object(db, name, getattr(self.fake, name)); p.start(); self.addCleanup(p.stop)

    def edit(self, action, **body):
        return self.post("/api/programme", {"action": action, "session_id": "s-push", **body})

    # ── identification ──
    def test_unknown_ids_are_404(self):
        self.assertEqual(404, self.post("/api/programme", {"action": "session_row_remove",
                                                           "session_id": "nope", "row_id": "r1"}).status_code)
        self.assertEqual(404, self.edit("session_row_remove", row_id="nope").status_code)
        # Une ligne d'une AUTRE séance n'est pas dans cette séance.
        self.assertEqual(404, self.edit("session_row_remove", row_id="r9").status_code)
        self.assertEqual(4, len(self.fake.rows))

    def test_update_builds_canonical_scheme_and_meta_in_one_write(self):
        r = self.edit("session_row_update", row_id="r1", sets=4, rep_min=6, rep_max=8,
                      rest_seconds=150, target_rir_min=1, target_rir_max=1, is_optional=True)
        self.assertEqual(200, r.status_code)
        row = self.fake.by_id("r1")
        self.assertEqual(("4x6-8", 150, 1, 1, True),
                         (row["scheme"], row["rest_seconds"], row["target_rir_min"],
                          row["target_rir_max"], row["is_optional"]))
        self.edit("session_row_update", row_id="r1", sets=3, rep_min=10, rep_max=10)
        self.assertEqual("3x10", self.fake.by_id("r1")["scheme"])

    def test_update_refuses_invalid_scheme(self):
        for body in ({"sets": 0, "rep_min": 8, "rep_max": 10}, {"sets": 3, "rep_min": 12, "rep_max": 8},
                     {"sets": 3, "rep_min": 8}):
            self.assertEqual(400, self.edit("session_row_update", row_id="r1", **body).status_code)
        self.assertEqual("3x5-8", self.fake.by_id("r1")["scheme"])

    def test_remove_by_row_id(self):
        self.assertEqual(200, self.edit("session_row_remove", row_id="r2").status_code)
        self.assertIsNone(self.fake.by_id("r2"))

    def test_replace_keeps_settings_and_position(self):
        before = dict(self.fake.by_id("r2"))
        self.assertEqual(200, self.edit("session_row_replace", row_id="r2", exercise="Dumbbell Fly").status_code)
        after = self.fake.by_id("r2")
        self.assertEqual(("e-dbfly", "Dumbbell Fly"), (after["exercise_id"], after["exercise"]))
        for key in ("scheme", "rest_seconds", "target_rir_min", "target_rir_max", "is_optional",
                    "order_index", "superset_group"):
            self.assertEqual(before[key], after[key], key)
        self.assertEqual("e-row", self.fake.by_id("r9")["exercise_id"], "autre séance intacte")

    def test_replace_with_exercise_already_in_session_is_409(self):
        self.assertEqual(409, self.edit("session_row_replace", row_id="r2", exercise="Bench Press").status_code)

    def test_reorder_by_ids_exact_set(self):
        self.assertEqual(200, self.edit("session_rows_reorder", row_ids=["r3", "r1", "r2"]).status_code)
        self.assertEqual(["r3", "r1", "r2"], [r["id"] for r in self.fake.get_session_rows("s-push")])
        self.assertEqual(409, self.edit("session_rows_reorder", row_ids=["r3", "r1"]).status_code)
        self.assertEqual(409, self.edit("session_rows_reorder", row_ids=["r3", "r1", "r2", "r9"]).status_code)
        self.assertEqual(400, self.edit("session_rows_reorder", row_ids=["r3", "r3", "r1"]).status_code)

    def test_superset_link_then_unlink(self):
        r = self.edit("session_superset_link", row_id="r1")
        self.assertEqual(200, r.status_code)
        self.assertEqual("SS1", self.json(r)["group"])
        self.assertEqual([("SS1", 1), ("SS1", 2)],
                         [(self.fake.by_id(i)["superset_group"], self.fake.by_id(i)["superset_position"])
                          for i in ("r1", "r2")])
        self.assertEqual(409, self.edit("session_superset_link", row_id="r2").status_code, "déjà en superset")
        self.assertEqual(409, self.edit("session_superset_link", row_id="r3").status_code, "pas de suivant")
        self.assertEqual(200, self.edit("session_superset_unlink", row_id="r2").status_code)
        self.assertEqual([None, None], [self.fake.by_id(i)["superset_group"] for i in ("r1", "r2")])
        self.assertEqual(409, self.edit("session_superset_unlink", row_id="r1").status_code)

    def test_duplicate_copies_everything_under_a_free_name(self):
        self.edit("session_superset_link", row_id="r1")
        r = self.edit("session_duplicate")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertEqual("Push A (copie)", payload["name"])
        copied = self.fake.get_session_rows(payload["session_id"])
        original = self.fake.get_session_rows("s-push")
        strip = lambda rows: [{k: v for k, v in r.items() if k not in ("id", "session", "block_id")} for r in rows]
        self.assertEqual(strip(original), strip(copied))
        self.assertEqual(409, self.edit("session_duplicate", name="Pull A").status_code, "nom déjà pris")
        self.assertEqual(409, self.edit("session_duplicate", name="Lundi Pull A").status_code, "sens canonique")

    def test_set_type_by_session_id(self):
        r = self.edit("session_set_type", session_type="recovery")
        self.assertEqual(200, r.status_code, r.get_data(as_text=True))
        self.assertEqual("recovery", self.fake.sessions["s-push"]["session_type"])
        self.assertEqual("moderate", self.fake.sessions["s-pull"]["session_type"])
        for bad in ("rest", "Heavy", None, ""):
            self.assertEqual(400, self.edit("session_set_type", session_type=bad).status_code, bad)
        self.assertEqual("recovery", self.fake.sessions["s-push"]["session_type"])
        self.assertEqual(404, self.post("/api/programme", {"action": "session_set_type", "session_id": "nope",
                                                           "session_type": "heavy"}).status_code)

    def test_set_type_write_failure_is_500(self):
        with patch.object(sys.modules["db"], "set_program_session_type", side_effect=RuntimeError("down")):
            self.assertEqual(500, self.edit("session_set_type", session_type="heavy").status_code)

    def test_duplicate_keeps_session_type(self):
        self.edit("session_set_type", session_type="heavy")
        new_id = self.json(self.edit("session_duplicate"))["session_id"]
        self.assertEqual("heavy", self.fake.sessions[new_id]["session_type"])

    def test_multi_row_writes_are_all_or_nothing(self):
        self.fake.fail_rpc = True
        before = copy.deepcopy(self.fake.rows)
        self.assertEqual(500, self.edit("session_rows_reorder", row_ids=["r3", "r1", "r2"]).status_code)
        self.assertEqual(500, self.edit("session_superset_link", row_id="r1").status_code)
        self.assertEqual(500, self.edit("session_duplicate").status_code)
        self.assertEqual(before, self.fake.rows)
        self.assertEqual(2, len(self.fake.sessions))

    def test_session_rename_and_delete_resolve_session_by_id(self):
        with patch.object(sys.modules["db"], "rename_program_session", return_value=True) as rename, \
             patch.object(sys.modules["db"], "get_full_program",
                          return_value={"Push A": {"blocks": []}, "Pull A": {"blocks": []}}):
            r = self.edit("session_rename", new_name="Push Lourd")
        self.assertEqual(200, r.status_code, r.get_data(as_text=True))
        rename.assert_called_once_with("p1", "Push A", "Push Lourd")
        with patch.object(sys.modules["db"], "delete_program_session", return_value=True) as delete:
            self.assertEqual(200, self.edit("session_delete").status_code)
        delete.assert_called_once_with("Push A", "p1")
        self.assertEqual(404, self.post("/api/programme", {"action": "session_delete",
                                                           "session_id": "nope"}).status_code)


class ProgrammeDataExposesIds(BaseRouteTest):
    def test_session_rows_carry_session_and_row_ids_in_display_order(self):
        row = lambda i, name, order: {"id": i, "exercise": name, "exercise_id": f"e-{i}", "scheme": "3x8",
                                      "rest_seconds": 90, "target_rir_min": None, "target_rir_max": None,
                                      "is_optional": False, "superset_group": None, "superset_position": None}
        program = {"Push A": {"session_id": "s-push", "session_type": "heavy", "blocks": [
            {"type": "isolation", "order": 1, "exercises": {"Fly": "3x8"}, "rows": [row("r2", "Fly", 0)]},
            {"type": "strength", "order": 0, "exercises": {"Bench": "3x8"}, "rows": [row("r1", "Bench", 0)]},
        ]}}
        with patch.object(sys.modules["db"], "get_full_program", return_value=program):
            data = self.json(self.get("/api/programme_data"))
        detail = data["session_rows"]["Push A"]
        self.assertEqual("s-push", detail["session_id"])
        self.assertEqual("heavy", detail["session_type"])
        self.assertEqual(["r1", "r2"], [r["id"] for r in detail["rows"]])
        self.assertEqual(["strength", "isolation"], [r["block_type"] for r in detail["rows"]])


class ProgramDuplicate(BaseRouteTest):
    """Lot 6 : « Dupliquer » du menu programme — copie complète atomique (fonction SQL 116)."""

    def setUp(self):
        super().setUp()
        self.programs = [{"id": "p1", "name": "Hiver 2027"}, {"id": "p2", "name": "Été"}]
        self.calls = []
        db = sys.modules["db"]

        def duplicate(pid, name):
            self.calls.append((pid, name))
            return "p-new"
        for name, fn in (("get_all_programs", lambda: copy.deepcopy(self.programs)),
                         ("duplicate_program", duplicate)):
            p = patch.object(db, name, fn, create=True); p.start(); self.addCleanup(p.stop)

    def dup(self, **body):
        return self.post("/api/programs", {"action": "duplicate", **body})

    def test_default_name_is_copy_and_new_id_returned(self):
        r = self.dup(program_id="p1")
        self.assertEqual(200, r.status_code)
        self.assertEqual({"success": True, "id": "p-new", "name": "Hiver 2027 (copie)"}, r.get_json())
        self.assertEqual([("p1", "Hiver 2027 (copie)")], self.calls)

    def test_refusals_write_nothing(self):
        self.assertEqual(400, self.dup().status_code)
        self.assertEqual(404, self.dup(program_id="nope").status_code)
        self.assertEqual(409, self.dup(program_id="p1", name=" été ").status_code)
        self.programs = []
        self.assertEqual(503, self.dup(program_id="p1").status_code)
        self.assertEqual([], self.calls)

    def test_sql_failure_is_500_not_success(self):
        def boom(pid, name):
            raise RuntimeError("rpc down")
        with patch.object(sys.modules["db"], "duplicate_program", boom):
            r = self.dup(program_id="p1")
        self.assertEqual(500, r.status_code)
        self.assertEqual("Programme non dupliqué", r.get_json()["error"])
