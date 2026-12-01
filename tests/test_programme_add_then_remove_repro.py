"""Non-régression bug prod 2026-12-01 : Push A, ajouter « Dumbbell Lateral
Raise » PUIS retirer « Cable Lateral Raise » (membre d'un superset avec Cable Fly / Pec Dec).

Le faux save_full_program du conftest ne reproduit pas la RPC. Ici, un faux FIDÈLE à
docs/migrations/101_save_full_program_atomic.sql :
  - bloc retrouvé par (type, order_index) LIMIT 1 ;
  - upsert (block_id, exercise_id) : scheme + order_index mis à jour, superset_group CONSERVÉ ;
  - DELETE des exercices du bloc absents de la liste envoyée ;
et un get_full_program qui reconstruit depuis ces lignes (comme db_programs.get_full_program).
"""
import sys
from unittest.mock import patch

from conftest import BaseRouteTest

SESSION = "Push A"


class FaithfulProgramStore:
    def __init__(self):
        # Lignes : (block_type, block_order) -> liste ordonnée de dicts.
        self.blocks = {("strength", 0): [
            {"name": "Bench Press", "scheme": "3x5-8", "superset_group": None},
            {"name": "Incline DB Press", "scheme": "3x8-10", "superset_group": None},
            {"name": "Cable Fly / Pec Dec", "scheme": "2x10-15", "superset_group": "A"},
            {"name": "Cable Lateral Raise", "scheme": "3x12-15", "superset_group": "A"},
            {"name": "Overhead Triceps Extension", "scheme": "3x10-15", "superset_group": None},
        ]}

    def get_full_program(self, program_id=None, **_):
        blocks = []
        for (btype, order), rows in sorted(self.blocks.items(), key=lambda kv: kv[0][1]):
            blocks.append({"type": btype, "order": order,
                           "exercises": {r["name"]: r["scheme"] for r in rows},
                           "exercise_ids": {r["name"]: r["name"] for r in rows},
                           "exercise_meta": {r["name"]: {"rest_seconds": 60, "target_rir_min": None,
                                                         "target_rir_max": None, "is_optional": False}
                                             for r in rows}})
        return {SESSION: {"blocks": blocks}}

    def save_full_program(self, program, program_id=None, allow_empty_blocks=False, rename=None):
        for _sname, sdef in program.items():
            for block in sorted(sdef.get("blocks", []), key=lambda b: b.get("order", 0)):
                key = (block.get("type", "strength"), block.get("order", 0))
                rows = self.blocks.setdefault(key, [])
                exos = list((block.get("exercises") or {}).items())
                if not exos:
                    if rows and not allow_empty_blocks:
                        continue
                    rows.clear()
                    continue
                by_name = {r["name"]: r for r in rows}
                new_rows = []
                for name, scheme in exos:                      # upsert, superset conservé
                    row = by_name.get(name) or {"name": name, "superset_group": None}
                    row["scheme"] = scheme
                    new_rows.append(row)
                self.blocks[key] = new_rows                    # DELETE des absents
        return {"skipped_empty_blocks": [], "renamed_exercise": None}

    def names(self):
        return [r["name"] for rows in self.blocks.values() for r in rows]


class AddThenRemoveSupersetMember(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.fake = FaithfulProgramStore()
        db = sys.modules["db"]
        for name in ("get_full_program", "save_full_program"):
            p = patch.object(db, name, getattr(self.fake, name)); p.start(); self.addCleanup(p.stop)
        p = patch.object(db, "set_program_exercise_meta", return_value=True); p.start(); self.addCleanup(p.stop)
        self.store["inventory"].update({n: {"default_scheme": "3x10", "rest_seconds": 60} for n in
                                        ("Cable Lateral Raise", "Dumbbell Lateral Raise", "Cable Fly / Pec Dec")})

    def test_add_then_remove_superset_member(self):
        r_add = self.post("/api/programme", {"action": "add", "jour": SESSION,
                                             "exercise": "Dumbbell Lateral Raise", "scheme": "3x8-12"})
        self.assertEqual(200, r_add.status_code, r_add.get_data(as_text=True))
        after_add = self.fake.names()
        self.assertIn("Cable Lateral Raise", after_add, "l'ajout ne doit rien retirer")
        self.assertEqual("Dumbbell Lateral Raise", after_add[-1])

        r_rm = self.post("/api/programme", {"action": "remove", "jour": SESSION,
                                            "exercise": "Cable Lateral Raise"})
        self.assertEqual(200, r_rm.status_code, r_rm.get_data(as_text=True))
        self.assertNotIn("Cable Lateral Raise", self.fake.names())
        self.assertIn("Dumbbell Lateral Raise", self.fake.names())

    def test_reorder_with_a_ghost_name_is_refused_and_changes_nothing(self):
        """Ordre local contenant un nom ABSENT du serveur (écran périmé). Avant le correctif,
        le serveur l'ignorait et plaçait le suivant à sa position (signature prod :
        Dumbbell en 4e place, puis retrait 404). Désormais : refus 409, rien ne bouge."""
        self.fake.blocks[("strength", 0)] = [r for r in self.fake.blocks[("strength", 0)]
                                             if r["name"] != "Cable Lateral Raise"]
        self.post("/api/programme", {"action": "add", "jour": SESSION,
                                     "exercise": "Dumbbell Lateral Raise", "scheme": "3x8-12"})
        before = self.fake.names()
        local_order = ["Bench Press", "Incline DB Press", "Cable Fly / Pec Dec", "Cable Lateral Raise",
                       "Dumbbell Lateral Raise", "Overhead Triceps Extension"]
        r = self.post("/api/programme", {"action": "reorder", "jour": SESSION, "ordre": local_order})
        self.assertEqual(409, r.status_code)
        self.assertIn("Cable Lateral Raise", r.get_json()["error"])
        self.assertEqual(before, self.fake.names(), "aucun ordre partiel appliqué")

    def test_reorder_missing_or_duplicate_is_refused(self):
        names = self.fake.names()
        r = self.post("/api/programme", {"action": "reorder", "jour": SESSION, "ordre": names[:-1]})
        self.assertEqual(409, r.status_code)
        self.assertIn("manque", r.get_json()["error"])
        r = self.post("/api/programme", {"action": "reorder", "jour": SESSION, "ordre": names + names[:1]})
        self.assertEqual(400, r.status_code)
        self.assertEqual(names, self.fake.names())

    def test_reorder_complete_order_is_applied(self):
        names = self.fake.names()
        r = self.post("/api/programme", {"action": "reorder", "jour": SESSION, "ordre": names[::-1]})
        self.assertEqual(200, r.status_code)
        self.assertEqual(names[::-1], self.fake.names())
