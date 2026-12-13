"""Aucun repli « 3x8-12 » (décision Vince 2026-12-13) : schéma absent ou illisible
= erreur explicite ; un remplacement hérite de la prescription du créneau."""
from conftest import BaseRouteTest
from utils import parse_scheme_strict, scheme_is_readable


def _exos(store, jour):
    return store["program"][jour]["blocks"][0]["exercises"]


def test_readable_and_strict_parse_never_invent():
    assert scheme_is_readable("1xmax") and scheme_is_readable("2x30s") and scheme_is_readable("3x8-12")
    assert not any(scheme_is_readable(s) for s in (None, "", "max", "x8"))
    assert parse_scheme_strict("9x3") == (9, 3, 3)          # aucun plafond
    assert parse_scheme_strict("abc") is None               # aucun (3, 8, 12)


class TestProgrammeSchemeRequired(BaseRouteTest):
    def test_add_without_scheme_nor_catalogue_default_is_rejected(self):
        self.store["inventory"]["Cable Fly"].pop("default_scheme", None)
        r = self.post("/api/programme", {"action": "add", "jour": "Upper A", "exercise": "Cable Fly"})
        self.assertEqual(400, r.status_code)
        self.assertIn("Schéma requis", self.json(r)["error"])
        self.assertNotIn("Cable Fly", _exos(self.store, "Upper A"))

    def test_replace_without_scheme_inherits_slot_prescription(self):
        r = self.post("/api/programme", {"action": "replace", "jour": "Upper A",
                                         "old_exercise": "Barbell Row", "new_exercise": "Cable Fly"})
        self.assertEqual(200, r.status_code)
        self.assertEqual("4x6-8", _exos(self.store, "Upper A")["Cable Fly"])

    def test_scheme_action_rejects_unreadable(self):
        r = self.post("/api/programme", {"action": "scheme", "jour": "Upper A",
                                         "exercise": "Bench Press", "scheme": "beaucoup"})
        self.assertEqual(400, r.status_code)
        self.assertEqual("4x5-7", _exos(self.store, "Upper A")["Bench Press"])
