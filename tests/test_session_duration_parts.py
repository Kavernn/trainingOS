"""
Point 1 — reprise « Finir la séance » : durée = somme des parties (migration 113, duration_parts).
Règle unique matin / soir / bonus : sessions.merge_session_parts.
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import unittest
from conftest import BaseRouteTest, TODAY

P1, P2 = "2026-11-30T13:00:00Z", "2026-11-30T15:30:00Z"


class TestMergeSessionParts(unittest.TestCase):

    def merge(self, *args):
        from sessions import merge_session_parts
        return merge_session_parts(*args)

    def test_first_part_writes_values_and_its_part(self):
        out = self.merge(None, P1, 40, 7, "dur")
        self.assertEqual({"rpe": 7, "comment": "dur", "duration_min": 40, "duration_parts": {P1: 40}}, out)

    def test_two_parts_sum(self):
        row = {"completed": True, "duration_min": 40, "duration_parts": {P1: 40}, "rpe": 7, "comment": ""}
        out = self.merge(row, P2, 25, 8, "")
        self.assertEqual({P1: 40, P2: 25}, out["duration_parts"])
        self.assertEqual(65, out["duration_min"])

    def test_identical_resend_is_not_double_counted(self):
        row = {"completed": True, "duration_min": 65, "duration_parts": {P1: 40, P2: 25},
               "rpe": 8, "comment": "a\n\nb"}
        out = self.merge(row, P2, 25, 8, "b")
        self.assertEqual(65, out["duration_min"])
        self.assertEqual({P1: 40, P2: 25}, out["duration_parts"])
        self.assertNotIn("comment", out)                       # commentaire déjà là : rien à écrire

    def test_rpe_of_most_recent_part(self):
        row = {"completed": True, "duration_min": 65, "duration_parts": {P1: 40, P2: 25}, "rpe": 8}
        self.assertEqual(9, self.merge(row, P2, 25, 9, "")["rpe"])
        self.assertNotIn("rpe", self.merge(row, P1, 40, 5, ""))  # renvoi tardif de la 1re partie : RPE gardé

    def test_comments_concatenated_in_part_order_without_duplicate(self):
        row = {"completed": True, "duration_min": 40, "duration_parts": {P1: 40}, "comment": "matin lourd"}
        out = self.merge(row, P2, 25, None, "fin rapide")
        self.assertEqual("matin lourd\n\nfin rapide", out["comment"])
        row["comment"] = out["comment"]
        self.assertNotIn("comment", self.merge(row, P2, 25, None, "fin rapide"))
        self.assertNotIn("comment", self.merge(row, P1, 40, None, "matin lourd"))
        self.assertNotIn("comment", self.merge(row, P2, 25, None, "  "))

    def test_without_key_on_completed_row_keeps_first_write(self):
        row = {"completed": True, "duration_min": 40, "duration_parts": {P1: 40}}
        with self.assertLogs("trainingos.sessions", "WARNING"):
            self.assertIsNone(self.merge(row, None, 99, 9, "x"))

    def test_legacy_row_initialised_at_write_time(self):
        row = {"completed": True, "duration_min": 50, "duration_parts": {}, "rpe": 7}
        out = self.merge(row, P2, 20, 8, "")
        self.assertEqual({"legacy": 50, P2: 20}, out["duration_parts"])
        self.assertEqual(70, out["duration_min"])
        self.assertEqual(8, out["rpe"])

    def test_part_without_duration_invents_nothing(self):
        row = {"completed": True, "duration_min": 40, "duration_parts": {P1: 40}}
        out = self.merge(row, P2, None, None, "")
        self.assertEqual({P1: 40}, out["duration_parts"])
        self.assertEqual(40, out["duration_min"])


class TestLogSessionParts(BaseRouteTest):
    """Bout en bout matin (fake en mémoire de conftest)."""

    def finish(self, key, minutes, rpe=None, comment=""):
        body = {"date": TODAY, "duration_min": minutes, "comment": comment}
        if key:
            body["part_started_at"] = key
        if rpe is not None:
            body["rpe"] = rpe
        r = self.post("/api/log_session", body)
        self.assertEqual(200, r.status_code, self.json(r))
        return self.store["sessions"][TODAY]

    def test_morning_two_parts_resend_and_old_payload(self):
        self.store["sessions"].pop(TODAY, None)
        self.finish(P1, 40, rpe=7, comment="partie 1")
        row = self.finish(P2, 25, rpe=8, comment="partie 2")
        self.assertEqual(65, row["duration_min"])
        self.assertEqual({P1: 40, P2: 25}, row["duration_parts"])
        self.assertEqual(8, row["rpe"])
        self.assertEqual("partie 1\n\npartie 2", row["comment"])
        row = self.finish(P2, 25, rpe=8, comment="partie 2")       # renvoi de la file
        self.assertEqual(65, row["duration_min"])
        self.assertEqual("partie 1\n\npartie 2", row["comment"])
        row = self.finish(None, 120, rpe=3, comment="ancienne app")  # ancien payload
        self.assertEqual(65, row["duration_min"])
        self.assertEqual(8, row["rpe"])

    def test_morning_first_finish_without_key_writes_normally(self):
        """App installée (sans part_started_at) : 1re fin sur séance non terminée → écriture normale."""
        self.store["sessions"].pop(TODAY, None)
        row = self.finish(None, 45, rpe=7, comment="ancienne app")
        self.assertTrue(row["completed"])
        self.assertEqual((45, 7, "ancienne app"), (row["duration_min"], row["rpe"], row["comment"]))
        self.assertFalse(row.get("duration_parts"))

    def test_morning_legacy_row(self):
        self.store["sessions"][TODAY] = {"completed": True, "duration_min": 50, "rpe": 7, "comment": ""}
        row = self.finish(P2, 20, rpe=8)
        self.assertEqual({"legacy": 50, P2: 20}, row["duration_parts"])
        self.assertEqual(70, row["duration_min"])


if __name__ == "__main__":
    unittest.main()
