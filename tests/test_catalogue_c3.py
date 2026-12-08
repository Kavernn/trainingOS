"""C3 — routes Catalogue (liste, fiche, sélecteur) : libellés serveur, programme ACTIF seulement."""
import os, sys, uuid
from unittest.mock import patch
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from conftest import BaseRouteTest

BENCH_ID = str(uuid.uuid4())


class _Base(BaseRouteTest):
    def setUp(self):
        super().setUp()
        inv = self.store["inventory"]
        inv["Bench Press"].update(id=BENCH_ID, weight_type="barbell", movement_pattern="push_horizontal",
                                  default_scheme="4x5-7", load_profile="compound_heavy",
                                  muscle_group="Pectoraux", tracking_type="reps", alternate_name="Développé couché")
        inv["Box Jump"] = {"id": str(uuid.uuid4()), "weight_type": "bodyweight", "movement_pattern": "squat",
                           "default_scheme": "3x5", "load_profile": None, "tracking_type": "plyo",
                           "muscle_group": "Quadriceps"}
        self.store["archived_exercises"] = {
            "Old Bench": {"id": str(uuid.uuid4()), "deleted_at": "2026-12-07", "replaced_by": BENCH_ID}}


class TestCatalogueList(_Base):
    def get_catalogue(self):
        with patch.object(sys.modules["db"], "get_all_programs",
                          return_value=[{"id": "test-program-id", "name": "Hiver 2027"}]):
            r = self.get("/api/catalogue")
        self.assertEqual(200, r.status_code, self.json(r))
        d = self.json(r)
        return d, {e["name"]: e for e in d["exercises"]}

    def test_item_labels_from_server(self):
        d, by = self.get_catalogue()
        bench = by["Bench Press"]
        self.assertEqual(BENCH_ID, bench["id"])
        self.assertEqual("Barre · Poussée horizontale · 4×5-7", bench["subtitle"])
        self.assertEqual({"key": "compound_heavy", "label": "Lourd"}, bench["profile"])
        self.assertEqual({"key": "explosive", "label": "Explosif"}, by["Box Jump"]["profile"])
        self.assertEqual({"id": "test-program-id", "name": "Hiver 2027"}, d["active_program"])

    def test_aliases_include_replaced_and_alternate_name(self):
        _, by = self.get_catalogue()
        self.assertEqual(["Développé couché", "Old Bench"], by["Bench Press"]["aliases"])
        self.assertNotIn("Old Bench", by)                       # l'archivé n'est pas listé

    def test_active_sessions_only_active_program(self):
        _, by = self.get_catalogue()
        self.assertIn("Upper A", by["Bench Press"]["active_sessions"])
        self.assertEqual([], by["Box Jump"]["active_sessions"])

    def test_filters_only_used_values(self):
        d, _ = self.get_catalogue()
        movements = {m["key"]: m for m in d["filters"]["movements"]}
        self.assertEqual("Polyarticulaire", movements["push_horizontal"]["family"])
        self.assertNotIn("isolation_chest", movements)
        self.assertIn({"key": "barbell", "label": "Barre"}, d["filters"]["equipment"])

    def test_unreadable_catalogue_503(self):
        with patch.object(sys.modules["db"], "get_exercises", return_value=None):
            self.assertEqual(503, self.get("/api/catalogue").status_code)
