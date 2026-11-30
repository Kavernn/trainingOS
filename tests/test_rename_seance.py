"""Lot 2 : renommer une séance (program_sessions.name), unicité dans le programme."""
from conftest import BaseRouteTest


class TestRenameSeance(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.store["program"] = {"Lundi Push A": {}, "Jeudi Push B": {}, "Core": {}}
        self.store["history"] = [{"date": "2026-11-23", "session_name": "Lundi Push A"}]

    def rename(self, old, new):
        return self.post("/api/programme", {"action": "rename_seance", "jour": old, "new_name": new})

    def test_rename_removes_weekday(self):
        r = self.rename("Lundi Push A", "Push A")
        self.assertEqual(200, r.status_code)
        self.assertEqual({"success": True, "renamed": True}, self.json(r))
        self.assertEqual({"Push A", "Jeudi Push B", "Core"}, set(self.store["program"]))
        # L'historique n'est pas touché.
        self.assertEqual("Lundi Push A", self.store["history"][0]["session_name"])

    def test_exact_duplicate_is_409(self):
        r = self.rename("Lundi Push A", "Core")
        self.assertEqual(409, r.status_code)
        self.assertIn("« Core » existe déjà", self.json(r)["error"])
        self.assertIn("Lundi Push A", self.store["program"])

    def test_canonical_duplicate_is_409(self):
        # « Push B » ≡ « Jeudi Push B » une fois le jour retiré.
        r = self.rename("Lundi Push A", "Push B")
        self.assertEqual(409, r.status_code)
        self.assertIn("Jeudi Push B", self.json(r)["error"])

    def test_unknown_session_is_404_and_empty_names_400(self):
        self.assertEqual(404, self.rename("Inconnue", "X").status_code)
        self.assertEqual(400, self.rename("Core", "  ").status_code)

    def test_same_name_is_noop(self):
        self.assertEqual({"success": True, "renamed": False}, self.json(self.rename("Core", "Core")))

    def test_db_failure_is_explicit(self):
        import sys
        from unittest.mock import patch
        with patch.object(sys.modules["db"], "rename_program_session", return_value=False):
            r = self.rename("Core", "Gainage")
        self.assertEqual(500, r.status_code)
        self.assertIn("Core", self.store["program"])
