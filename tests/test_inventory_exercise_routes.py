"""
Tests: inventory and exercise CRUD routes.
Also verifies the P1/P2 audit fixes (rename propagation, delete cleanup).

Routes covered:
  POST /api/save_exercise  (création stricte ; modification par id : test_exercise_variant_and_id)
  POST /api/delete_exercise
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from conftest import BaseRouteTest


# ── /api/save_exercise ────────────────────────────────────────────────────────

class TestSaveExerciseCreate(BaseRouteTest):
    """C0c : création stricte — jamais d'upsert sur le nom ; `type` déduit de weight_type."""

    def test_create_new_exercise(self):
        r = self.post("/api/save_exercise", {"rest_seconds": 90,
            "name": "Dumbbell Curl", "weight_type": "dumbbell", "increment": 2.5,
            "default_scheme": "3x10-12",
        })
        self.assertEqual(200, r.status_code)
        self.assertIn("Dumbbell Curl", self.store["inventory"])
        self.assertEqual(self.json(r)["id"], self.store["inventory"]["Dumbbell Curl"]["id"])

    def test_type_derived_never_read(self):
        self.post("/api/save_exercise", {"rest_seconds": 90,
            "name": "Rope Curl", "weight_type": "cable_single", "type": "machine", "default_scheme": "3x12",
        })
        self.assertEqual("cable", self.store["inventory"]["Rope Curl"]["type"])

    def test_missing_name_returns_400(self):
        r = self.post("/api/save_exercise", {"rest_seconds": 90, "weight_type": "machine"})
        self.assertEqual(400, r.status_code)

    def test_unknown_or_missing_weight_type_422(self):
        for wt in (None, "Haltères", "cable"):
            r = self.post("/api/save_exercise", {"rest_seconds": 90, "name": "X Move", "weight_type": wt})
            self.assertEqual(422, r.status_code, wt)
        self.assertNotIn("X Move", self.store["inventory"])

    def test_existing_name_409_any_case_original_intact(self):
        before = dict(self.store["inventory"]["Bench Press"])
        r = self.post("/api/save_exercise", {"rest_seconds": 30,
            "name": "bench press", "weight_type": "machine", "default_scheme": "9x9",
        })
        self.assertEqual(409, r.status_code)
        self.assertEqual("Un exercice porte déjà ce nom", self.json(r)["error"])
        self.assertEqual(before, self.store["inventory"]["Bench Press"])

    def test_archived_name_409(self):
        self.store["archived_exercises"] = {"Old Press": {"id": "a1", "deleted_at": "2026-11-01"}}
        r = self.post("/api/save_exercise", {"rest_seconds": 90, "name": "old press", "weight_type": "barbell", "default_scheme": "3x5",
                                             "bar_weight": 45})
        self.assertEqual(409, r.status_code)
        self.assertIn("archivé", self.json(r)["error"])

    def test_original_name_rejected_nothing_created(self):
        """Ancien envoi par nom (file hors ligne < C0b) : échec fort, ni renommage ni doublon."""
        before = dict(self.store["inventory"])
        r = self.post("/api/save_exercise", {"rest_seconds": 90, "original_name": "Bench Press",
                                             "name": "Barbell Bench Press", "weight_type": "barbell"})
        self.assertEqual(400, r.status_code)
        self.assertEqual(before, self.store["inventory"])

class TestDeleteExercise(BaseRouteTest):

    def test_delete_removes_from_inventory(self):
        r = self.post("/api/delete_exercise", {"name": "Cable Fly"})
        self.assertEqual(200, r.status_code)
        self.assertNotIn("Cable Fly", self.store["inventory"])

    def test_delete_unknown_returns_404(self):
        r = self.post("/api/delete_exercise", {"name": "Does Not Exist"})
        self.assertEqual(404, r.status_code)

    def test_delete_removes_from_program_strength_block(self):
        """P2 fix: deleting from inventory must also clean up program references."""
        # Bench Press is in Upper A
        r = self.post("/api/delete_exercise", {"name": "Bench Press"})
        self.assertEqual(200, r.status_code)
        strength = next(
            b for b in self.store["program"]["Upper A"]["blocks"]
            if b["type"] == "strength"
        )
        self.assertNotIn("Bench Press", strength["exercises"])

    def test_delete_preserves_other_exercises_in_program(self):
        self.post("/api/delete_exercise", {"name": "Bench Press"})
        strength = next(
            b for b in self.store["program"]["Upper A"]["blocks"]
            if b["type"] == "strength"
        )
        self.assertIn("Barbell Row", strength["exercises"])

    def test_delete_does_not_touch_weights_history(self):
        """Deleting from inventory must NOT remove exercise history from weights."""
        self.post("/api/delete_exercise", {"name": "Bench Press"})
        self.assertIn("Bench Press", self.store["weights"])
        self.assertEqual(2, len(self.store["weights"]["Bench Press"]["history"]))

    def test_delete_exercise_not_in_program_succeeds(self):
        """Deleting Cable Fly (not in any session) should still succeed cleanly."""
        r = self.post("/api/delete_exercise", {"name": "Cable Fly"})
        self.assertEqual(200, r.status_code)


if __name__ == "__main__":
    import unittest
    unittest.main(verbosity=2)

class TestCatalogueTrackingPreservation(BaseRouteTest):
    def test_non_strength_and_plyo_tracking_survive_endurance_metadata(self):
        for modality in ('cardio', 'interval', 'mobility', 'protocol', 'plyo', 'carry'):
            name = 'Catalogue modality ' + modality
            # C2 : un carry est un exercice de charge — son badge vient d'un schéma en reps.
            scheme = '3x8-12' if modality == 'carry' else '8x30s'
            response = self.post('/api/save_exercise', {'rest_seconds': 90, 
                'name': name, 'type': 'machine', 'weight_type': 'endurance',
                'tracking_type': modality, 'default_scheme': scheme,
            })
            self.assertEqual(response.status_code, 200)
            self.assertEqual(self.store['inventory'][name]['tracking_type'], modality)
            self.assertEqual(self.store['inventory'][name]['default_scheme'], scheme)

    def test_legacy_endurance_without_modality_still_means_time(self):
        self.post('/api/save_exercise', {'rest_seconds': 90, 'name': 'Legacy timer', 'weight_type': 'endurance', 'default_scheme': '3x30s'})
        self.assertEqual(self.store['inventory']['Legacy timer']['tracking_type'], 'time')
