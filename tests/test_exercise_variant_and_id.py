"""C0a — variante par id de source, création stricte, modification par id, inventory_ids."""
import copy
import os
import sys
import uuid

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from conftest import BaseRouteTest

SRC_ID = str(uuid.uuid4())
ARCH_ID = str(uuid.uuid4())
SOURCE = {
    "id": SRC_ID, "type": "barbell", "weight_type": "barbell", "increment": 5, "bar_weight": 45,
    "default_scheme": "3x5-8", "rest_seconds": 150, "tracking_type": "reps",
    "muscle_group": "Pectoraux", "muscle_specific": "Pectoral moyen",
    "secondary_muscles": ["Triceps", "Deltoïde antérieur"], "movement_pattern": "push_horizontal",
    "load_profile": "compound_heavy", "category": "push", "pattern": "push", "muscles": ["chest"],
    "equipment": ["Barre"],
}


class _Base(BaseRouteTest):
    def setUp(self):
        super().setUp()
        self.store["inventory"]["Bench Press"] = copy.deepcopy(SOURCE)
        self.store["archived_exercises"] = {"Old Press": {"id": ARCH_ID, "deleted_at": "2026-11-01"}}

    def variant(self, name, equipment="dumbbell", source=SRC_ID):
        return self.post(f"/api/exercises/{source}/variant", {"name": name, "equipment": equipment})


class TestVariant(_Base):
    def test_copies_source_classification(self):
        r = self.variant("DB Bench Variant")
        self.assertEqual(201, r.status_code, self.json(r))
        row = self.store["inventory"]["DB Bench Variant"]
        for k in ("muscle_group", "muscle_specific", "secondary_muscles", "movement_pattern",
                  "tracking_type", "rest_seconds", "default_scheme"):
            self.assertEqual(SOURCE[k], row[k], k)
        self.assertEqual("dumbbell", row["weight_type"])
        self.assertEqual("dumbbell", row["type"])       # déduit, jamais saisi
        self.assertEqual("compound_heavy", row["load_profile"])   # déduit (C2) : 3x5-8, jamais copié
        self.assertNotIn("equipment", row)

    def test_type_derived_from_equipment(self):
        self.variant("Cable Bench", equipment="cable_single")
        self.assertEqual("cable", self.store["inventory"]["Cable Bench"]["type"])

    def test_source_untouched(self):
        self.variant("DB Bench Variant")
        self.assertEqual(SOURCE, self.store["inventory"]["Bench Press"])

    def test_existing_name_409_any_case_source_intact(self):
        r = self.variant("bench press")
        self.assertEqual(409, r.status_code)
        self.assertEqual("Un exercice porte déjà ce nom", self.json(r)["error"])
        self.assertEqual(SOURCE, self.store["inventory"]["Bench Press"])

    def test_archived_name_409_dedicated_message(self):
        r = self.variant("OLD PRESS")
        self.assertEqual(409, r.status_code)
        self.assertIn("archivé", self.json(r)["error"])

    def test_unknown_or_archived_source_404_nothing_created(self):
        before = set(self.store["inventory"])
        for source in (str(uuid.uuid4()), ARCH_ID, "pas-un-uuid"):
            self.assertEqual(404, self.variant("X Variant", source=source).status_code, source)
        self.assertEqual(before, set(self.store["inventory"]))

    def test_non_canonical_equipment_422(self):
        for eq in ("Haltères", "cable", None, "ez-bar"):
            self.assertEqual(422, self.variant("Y Variant", equipment=eq).status_code, eq)
        self.assertNotIn("Y Variant", self.store["inventory"])

    def test_weekly_volume_maps_variant(self):
        self.variant("DB Bench Variant")
        from weekly_volume import compute_weekly_volume
        day = {"date": "2026-03-10", "morning": {"session": "Push A"}, "evening": {"session": None}}
        out = compute_weekly_volume(week_start="2026-03-09", week_end="2026-03-15", effective_days=[day],
                                    program={"Push A": {"DB Bench Variant": "3x8"}},
                                    catalog=self.store["inventory"], done_rows=[])
        self.assertEqual([], out["unmapped"])
        planned = {m["muscle"]: m["planned"] for m in out["muscles"]}
        self.assertEqual(3.0, planned["Pectoraux"])


class TestSaveById(_Base):
    def body(self, **kw):
        return {"id": SRC_ID, "name": "Bench Press", "weight_type": "barbell", "rest_seconds": 120,
                "default_scheme": "4x5", **kw}

    def test_update_by_id_derives_type(self):
        r = self.post("/api/save_exercise", self.body(type="machine"))
        self.assertEqual(200, r.status_code, self.json(r))
        row = self.store["inventory"]["Bench Press"]
        self.assertEqual("4x5", row["default_scheme"])
        self.assertEqual("barbell", row["type"])        # le `type` envoyé est ignoré

    def test_rename_by_id(self):
        self.post("/api/save_exercise", self.body(name="Barbell Bench Press"))
        self.assertIn("Barbell Bench Press", self.store["inventory"])
        self.assertNotIn("Bench Press", self.store["inventory"])
        self.assertEqual(SRC_ID, self.store["inventory"]["Barbell Bench Press"]["id"])

    def test_rename_onto_other_exercise_409(self):
        r = self.post("/api/save_exercise", self.body(name="back squat"))
        self.assertEqual(409, r.status_code)
        self.assertIn("Bench Press", self.store["inventory"])

    def test_unknown_or_archived_id_404(self):
        for i in (str(uuid.uuid4()), ARCH_ID, "nope"):
            self.assertEqual(404, self.post("/api/save_exercise", self.body(id=i)).status_code, i)

    def test_bad_weight_type_422(self):
        self.assertEqual(422, self.post("/api/save_exercise", self.body(weight_type="Barre")).status_code)


class TestProgrammeDataIds(_Base):
    def test_inventory_ids_exposed(self):
        d = self.json(self.get("/api/programme_data"))
        self.assertEqual(SRC_ID, d["inventory_ids"]["Bench Press"])
        self.assertNotIn("Back Squat", d["inventory_ids"])   # fixture sans id → absent, rien d'inventé


class TestLoadProfileDeduced(_Base):
    """C2 : badge déduit par deduce_load_profile, jamais lu dans la requête."""
    def test_request_badge_ignored(self):
        self.post("/api/save_exercise", {"name": "Cable Fly X", "weight_type": "cable_double", "rest_seconds": 60,
                                         "movement_pattern": "isolation_chest", "default_scheme": "3x5",
                                         "load_profile": "compound_heavy"})
        self.assertEqual("isolation", self.store["inventory"]["Cable Fly X"]["load_profile"])

    def test_unreadable_scheme_422_nothing_created(self):
        r = self.post("/api/save_exercise", {"name": "Odd Row", "weight_type": "barbell", "rest_seconds": 60,
                                             "movement_pattern": "pull_horizontal", "default_scheme": "AMRAP"})
        self.assertEqual(422, r.status_code)
        self.assertNotIn("Odd Row", self.store["inventory"])

    def test_timed_carry_is_endurance(self):
        """Prescription chronométrée valide → endurance, jamais 422."""
        r = self.post("/api/save_exercise", {"name": "Suitcase Carry", "weight_type": "dumbbell", "rest_seconds": 60,
                                             "tracking_type": "carry", "movement_pattern": "carry",
                                             "default_scheme": "3x30s"})
        self.assertEqual(200, r.status_code, self.json(r))
        self.assertEqual("endurance", self.store["inventory"]["Suitcase Carry"]["load_profile"])

    def test_distance_carry_is_endurance(self):
        """Prescription en distance (« 2x30-40m ») → endurance, jamais 422."""
        r = self.post("/api/save_exercise", {"name": "Yoke Carry", "weight_type": "dumbbell", "rest_seconds": 60,
                                             "tracking_type": "carry", "movement_pattern": "carry",
                                             "default_scheme": "2x30-40m"})
        self.assertEqual(200, r.status_code, self.json(r))
        self.assertEqual("endurance", self.store["inventory"]["Yoke Carry"]["load_profile"])

    def test_rule(self):
        from exercise_taxonomy import deduce_load_profile as d
        base = {"tracking_type": "reps", "weight_type": "barbell", "movement_pattern": "squat"}
        cases = [
            ({"default_scheme": "3x5"}, "compound_heavy"),
            ({"default_scheme": "3x6-8"}, "compound_heavy"),            # milieu 7
            ({"default_scheme": "3x8-10"}, "compound_hypertrophy"),     # milieu 9
            ({"movement_pattern": "core", "default_scheme": "3x5"}, "isolation"),
            ({"movement_pattern": "isolation_back", "default_scheme": "3x5"}, "isolation"),
            ({"tracking_type": "time", "default_scheme": "1xmax"}, "endurance"),
            ({"tracking_type": "mobility", "default_scheme": ""}, "endurance"),
            ({"tracking_type": "plyo", "weight_type": "bodyweight", "default_scheme": "3x5"}, None),
            ({"tracking_type": "plyo", "weight_type": "endurance", "default_scheme": "4x5"}, None),
            ({"tracking_type": "plyo", "weight_type": "barbell", "default_scheme": "4x3"}, "compound_heavy"),
            ({"tracking_type": "carry", "default_scheme": "3x30-45s"}, "endurance"),
            ({"tracking_type": "carry", "weight_type": "dumbbell", "default_scheme": "2x30-40m"}, "endurance"),
            ({"tracking_type": "reps", "default_scheme": "1x2km"}, "endurance"),
            ({"tracking_type": "reps", "default_scheme": "1x30min"}, "endurance"),
        ]
        for patch, want in cases:
            self.assertEqual(want, d({**base, **patch}), patch)
