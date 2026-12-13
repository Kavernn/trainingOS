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
            "Old Bench": {"id": str(uuid.uuid4()), "deleted_at": "2026-12-07", "replaced_by": BENCH_ID,
                          "weight_type": "barbell"}}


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
        # Prescription du badge effectif + séance (Upper A 4x5-7, Lower 3x8-10 → rep max le plus haut)
        # Prescription du badge effectif, SANS la séance (déjà en puce dans la liste)
        self.assertEqual("Barre · Poussée horizontale · 3×8-10", bench["subtitle"])
        self.assertEqual("Poids du corps · Squat / Quad · 3×5", by["Box Jump"]["subtitle"])  # hors programme : défaut
        # Badge EFFECTIF : programme actif Upper A 4x5-7 + Lower 3x8-10 → rep max le plus haut (8-10)
        # → Hypertrophie, alors que la colonne (défaut catalogue) vaut compound_heavy.
        self.assertEqual({"key": "compound_hypertrophy", "label": "Hypertrophie"}, bench["profile"])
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




class TestExerciseCard(_Base):
    def setUp(self):
        super().setUp()
        old_id = self.store["archived_exercises"]["Old Bench"]["id"]
        self.old_id = old_id
        self.store["archived_exercises"]["Gone"] = {"id": "gone-id", "deleted_at": "2026-12-01"}
        self.store["inventory"]["Bench Press"].update(muscle_specific="Pectoral moyen",
                                                      secondary_muscles=["Triceps"], rest_seconds=120)
        self.store["inventory"]["DB Bench"] = {"id": "db-id", "weight_type": "dumbbell", "movement_pattern": "push_horizontal",
                                               "muscle_group": "Pectoraux", "muscle_specific": "Pectoral moyen",
                                               "default_scheme": "3x8-12", "tracking_type": "reps"}
        self.store["exercise_logs_by_id"] = [
            {"exercise_id": BENCH_ID, "date": "2026-12-01", "weight": 188.3, "reps": "6,6,5",
             "sets_json": '[{"weight": 195, "reps": "6"}, {"weight": 185, "reps": "6"}, {"weight": 185, "reps": "5"}]'},
            {"exercise_id": old_id, "date": "2026-06-01", "weight": 175.0, "reps": "8,8", "sets_json": "[]"},
        ]

    def card(self, ex_id):
        with patch.object(sys.modules["db"], "get_all_programs",
                          return_value=[{"id": "test-program-id", "name": "Hiver 2027"}]):
            return self.get(f"/api/exercises/{ex_id}")

    def test_card_e1rm_with_merged_history(self):
        r = self.card(BENCH_ID)
        self.assertEqual(200, r.status_code, self.json(r))
        d = self.json(r)
        perf = d["performance"]
        self.assertEqual("e1rm", perf["kind"])
        self.assertEqual(234.0, perf["current"])                 # 195 × (1 + 6/30), série réelle (pas la moyenne)
        self.assertEqual(234.0, perf["best"])
        self.assertEqual(("234 lb", "234 lb"), (perf["current_text"], perf["best_text"]))
        self.assertEqual(["1 déc.", "1 juin"], [s["date_text"] for s in d["last_sessions"]])
        self.assertEqual(["2026-06-01", "2026-12-01"], [p["date"] for p in d["progression"]])
        self.assertEqual({"text": "Inclut l'historique de Old Bench"}, d["merged"])
        self.assertEqual([None, "Old Bench"], [s["from_name"] for s in d["last_sessions"]])
        self.assertEqual("195 lb × 6, 185 lb × 6, 185 lb × 5", d["last_sessions"][0]["summary"])
        self.assertEqual("175 lb × 8, 8", d["last_sessions"][1]["summary"])
        self.assertEqual([{"name": "Hiver 2027", "active": True,
                           "sessions": [{"name": "Lower", "prescription": "3×8-10"},
                                        {"name": "Upper A", "prescription": "4×5-7"}]}], d["programs"])
        self.assertEqual(["DB Bench"], [a["name"] for a in d["alternatives"]])
        attrs = {a["label"]: a["value"] for a in d["attributes"]}
        self.assertEqual("Pectoral moyen · secondaires : Triceps", attrs["Muscles"])
        self.assertEqual("3×8-10 · Lower · repos 2 min", attrs["Prescription"])

    def test_card_keeps_other_equipment_history_separate(self):
        # Règle A (Skull Crusher barre → EZ) : remplacé d'un autre équipement = historique séparé.
        self.store["archived_exercises"]["Old Bench"]["weight_type"] = "ez_bar"
        d = self.json(self.card(BENCH_ID))
        self.assertIsNone(d["merged"])
        self.assertEqual([None], [s["from_name"] for s in d["last_sessions"]])

    def test_equipment_change_with_history_409(self):
        r = self.post("/api/save_exercise", {"id": BENCH_ID, "name": "Bench Press", "weight_type": "dumbbell"})
        self.assertEqual(409, r.status_code)
        self.assertEqual("Cet exercice a un historique : crée un nouvel exercice pour cet équipement",
                         self.json(r)["error"])
        self.assertEqual("barbell", self.store["inventory"]["Bench Press"]["weight_type"])

    def test_equipment_unchanged_or_no_history_ok(self):
        same = self.post("/api/save_exercise", {"id": BENCH_ID, "name": "Bench Press", "weight_type": "barbell"})
        self.assertEqual(200, same.status_code, self.json(same))
        self.store["exercise_logs_by_id"] = []
        r = self.post("/api/save_exercise", {"id": BENCH_ID, "name": "Bench Press", "weight_type": "dumbbell"})
        self.assertEqual(200, r.status_code, self.json(r))

    def test_archived_replaced_redirects(self):
        r = self.card(self.old_id)
        self.assertEqual(200, r.status_code)
        self.assertEqual({"redirect_id": BENCH_ID}, self.json(r))

    def test_archived_alone_and_unknown_404(self):
        self.assertEqual(404, self.card("gone-id").status_code)
        self.assertEqual(404, self.card("nope").status_code)

    def test_no_data_performance_null(self):
        d = self.json(self.card("db-id"))
        self.assertIsNone(d["performance"]["kind"])
        self.assertEqual([], d["progression"])
        self.assertIsNone(d["merged"])


class TestPerformanceKind(BaseRouteTest):
    def test_kinds_and_values(self):
        from catalogue_view import performance_kind, log_value
        cases = [
            ({"tracking_type": "reps", "weight_type": "barbell"}, "e1rm"),
            ({"tracking_type": "plyo", "weight_type": "barbell"}, "best_load"),
            ({"tracking_type": "carry", "weight_type": "dumbbell"}, "best_load"),
            ({"tracking_type": "time", "weight_type": "dumbbell"}, "best_load"),
            ({"tracking_type": "time", "weight_type": "endurance"}, "best_duration"),
            ({"tracking_type": "reps", "weight_type": "bodyweight"}, "best_reps"),
            ({"tracking_type": "plyo", "weight_type": "bodyweight"}, "best_reps"),
            ({"tracking_type": "carry", "weight_type": "dumbbell", "default_scheme": "3x30s"}, "best_load"),
        ]
        for row, kind in cases:
            with self.subTest(row=row):
                self.assertEqual(kind, performance_kind(row))
        hang = {"weight": 0, "reps": "30,60", "sets_json": None}
        self.assertEqual(60, log_value("best_duration", hang))
        self.assertEqual(12, log_value("best_reps", {"weight": 0, "reps": "10,12", "sets_json": "[]"}))
        self.assertIsNone(log_value("best_load", hang))                      # aucune charge → rien d'inventé
        self.assertIsNone(log_value("e1rm", {"weight": 135, "reps": "30s", "sets_json": None}))


class TestExercisePicker(_Base):
    def setUp(self):
        super().setUp()
        inv = self.store["inventory"]
        inv["Bench Press"]["muscle_specific"] = "Pectoral moyen"
        inv["DB Bench"] = {"id": "db-id", "weight_type": "dumbbell", "movement_pattern": "push_horizontal",
                           "muscle_group": "Pectoraux", "muscle_specific": "Pectoral moyen", "default_scheme": "3x8-12"}
        inv["Cable Fly"] = {"id": "fly-id", "weight_type": "cable_double", "movement_pattern": "isolation_chest",
                            "muscle_group": "Pectoraux", "muscle_specific": "Pectoral moyen", "default_scheme": "3x12-15"}
        inv["Rear Pull"] = {"id": "rear-id", "weight_type": "cable_single", "movement_pattern": "isolation_shoulder",
                            "muscle_group": "Pectoraux", "muscle_specific": "Deltoïde postérieur", "default_scheme": "3x12-15"}
        old_id = self.store["archived_exercises"]["Old Bench"]["id"]
        self.store["exercise_logs_by_id"] = [
            {"exercise_id": "db-id", "date": "2026-12-01"},
            {"exercise_id": "fly-id", "date": "2026-11-30"}, {"exercise_id": "fly-id", "date": "2026-11-20"},
            {"exercise_id": old_id, "date": "2026-01-10"},          # compte pour Bench Press, trop vieux pour Récents
        ] + [{"exercise_id": "rear-id", "date": "2026-11-23"}] * 5  # le plus fait, même groupe, autre muscle précis

    def pick(self, query, session=("s1", "Upper A"), rows=("Bench Press",)):
        db = sys.modules["db"]
        with patch.object(db, "get_program_session", create=True,
                          return_value={"id": session[0], "name": session[1], "program_id": "p"}), \
             patch.object(db, "get_session_rows", create=True, return_value=[{"exercise": n} for n in rows]), \
             patch("utils._now_mtl", return_value=__import__("datetime").datetime(2026, 12, 8)):
            r = self.get("/api/exercise_picker?" + query)
        return r, self.json(r)

    def sections(self, d):
        return {s["key"]: s for s in d["sections"]}

    def test_programme_context(self):
        r, d = self.pick("context=programme&session_id=s1")
        self.assertEqual(200, r.status_code, d)
        self.assertEqual("Ajouter à Upper A", d["target"]["title"])
        self.assertEqual(["Pectoral moyen"], d["target"]["muscles"])
        s = self.sections(d)
        self.assertEqual(["suggested", "recent", "all"], [x["key"] for x in d["sections"]])
        sug = s["suggested"]["items"]
        self.assertEqual(["Cable Fly", "DB Bench"], [i["name"] for i in sug][:2])   # 2 fois > 1 fois
        self.assertEqual("Pectoral moyen · fait 2 fois", sug[0]["reason"])
        self.assertNotIn("Rear Pull", [i["name"] for i in sug])                 # muscle précis différent
        self.assertNotIn("Bench Press", [i["name"] for i in sug])               # présent → pas suggéré
        bench = next(i for i in s["all"]["items"] if i["name"] == "Bench Press")
        self.assertTrue(bench["present"])                                       # marqué, pas masqué
        self.assertEqual(["DB Bench", "Cable Fly"], [i["name"] for i in s["recent"]["items"]])  # Rear Pull : 15 j
        self.assertEqual("Dernière fois : 1 déc.", s["recent"]["items"][0]["reason"])

    def test_replace_puts_alternatives_first(self):
        _, d = self.pick(f"context=active&session_id=s1&replace_id={BENCH_ID}")
        self.assertEqual("alternatives", d["sections"][0]["key"])
        self.assertEqual("Remplacer Bench Press", d["target"]["title"])
        self.assertEqual(["DB Bench"], [i["name"] for i in d["sections"][0]["items"]])

    def test_bonus_without_muscles_has_no_suggested(self):
        self.store["logged_today"] = ["DB Bench"]
        _, d = self.pick("context=bonus")
        self.assertEqual(["recent", "all"], [x["key"] for x in d["sections"]])
        present = [i["name"] for i in d["sections"][-1]["items"] if i["present"]]
        self.assertEqual(["DB Bench"], present)                                  # loggé aujourd'hui

    def test_active_present_is_logged_today_not_plan(self):
        self.store["logged_today"] = ["Cable Fly"]
        _, d = self.pick("context=active&session_id=s1")
        s = self.sections(d)
        self.assertEqual(["Cable Fly"], [i["name"] for i in s["all"]["items"] if i["present"]])
        self.assertEqual(["DB Bench"], [i["name"] for i in s["suggested"]["items"] if "Pectoral" in i["reason"]])

    def test_recent_capped_at_8(self):
        from catalogue_view import build_picker
        from datetime import date
        cat = {f"E{i}": {"id": str(i)} for i in range(12)}
        usage = {f"E{i}": {"count": 1, "last": f"2026-12-{i + 1:02d}"} for i in range(12)}
        d = build_picker("bonus", cat, usage, date(2026, 12, 13))
        recent = d["sections"][0]["items"]
        self.assertEqual([f"E{i}" for i in range(11, 3, -1)], [i["name"] for i in recent])
        self.assertEqual("Ajouter à la séance bonus", d["target"]["title"])

    def test_merged_usage_counts_for_replacement(self):
        from catalogue_view import usage_by_name
        u = usage_by_name(self.store["inventory"], [{"id": "old", "replaced_by": BENCH_ID}],
                          [{"exercise_id": "old", "date": "2026-01-10"}])
        self.assertEqual({"Bench Press": {"count": 1, "last": "2026-01-10"}}, u)

    def test_bad_requests(self):
        self.assertEqual(400, self.pick("context=nope")[0].status_code)
        self.assertEqual(400, self.pick("context=programme")[0].status_code)
        with patch.object(sys.modules["db"], "get_program_session", create=True, return_value=None):
            self.assertEqual(404, self.get("/api/exercise_picker?context=programme&session_id=x").status_code)
        self.assertEqual(404, self.pick("context=bonus&replace_id=nope")[0].status_code)


class TestDeduceRoute(BaseRouteTest):
    def deduce(self, body):
        before = {k: dict(v) for k, v in self.store["inventory"].items()}
        r = self.post("/api/exercises/deduce", body)
        self.assertEqual(before, self.store["inventory"])            # aucune écriture
        self.assertEqual(200, r.status_code)
        d = self.json(r)
        return {i["label"]: i["value"] for i in d["items"]}, d["errors"]

    def test_texts_from_choices(self):
        items, errors = self.deduce({"movement_pattern": "push_horizontal", "muscle_specific": "Pectoral moyen",
                                     "secondary_muscles": ["Triceps", "Deltoïde antérieur"], "weight_type": "barbell",
                                     "tracking_type": "reps", "default_scheme": "4x5-7"})
        self.assertEqual([], errors)
        self.assertEqual({"Groupe": "Pectoraux", "Catégorie": "Poussée", "Profil": "Lourd",
                          "Volume par série": "Pectoral moyen : 1 · Triceps : 0,5 · Deltoïde antérieur : 0,5"}, items)

    def test_distance_carry_and_mobility(self):
        items, errors = self.deduce({"movement_pattern": "carry", "muscle_specific": "Trapèzes supérieurs",
                                     "weight_type": "dumbbell", "tracking_type": "carry", "default_scheme": "2x30-40m"})
        self.assertEqual("Endurance", items["Profil"])
        items, _ = self.deduce({"movement_pattern": "rotation", "muscle_specific": "Obliques",
                                "tracking_type": "mobility", "default_scheme": "1x10"})
        self.assertEqual("Mobilité", items["Catégorie"])

    def test_errors_are_texts_not_writes(self):
        _, errors = self.deduce({"movement_pattern": "push_horizontal", "weight_type": "barbell",
                                 "tracking_type": "reps", "default_scheme": "1xmax",
                                 "secondary_muscles": ["Triceps", "Biceps", "Trapèzes", "Core"]})
        self.assertIn("Choisis le muscle principal", errors)
        self.assertIn("3 muscles secondaires au maximum", errors)
        self.assertTrue(any(e.startswith("Prescription illisible") for e in errors))

    def test_category_muscle_first(self):
        from exercise_taxonomy import deduce_category, GROUPS
        # Chaque muscle du groupe Épaules a une catégorie (aucun trou)
        for m in GROUPS["Épaules"]:
            self.assertIn(deduce_category("other", "reps", m), ("push", "pull"), m)
        cases = [("isolation_arm", "Biceps", "pull"), ("isolation_arm", "Triceps", "push"),
                 ("isolation_shoulder", "Deltoïde médial", "push"), ("rotation", "Coiffe des rotateurs", "pull"),
                 ("other", "Sous-épineux", "pull"), ("other", "Deltoïdes", "push"),
                 ("hinge", "Érecteurs du rachis", "pull"), ("core", "Adducteurs", "legs"),
                 ("other", "Splénius", ""), ("cardio", "Pectoral moyen", "cardio")]
        for mp, muscle, cat in cases:
            self.assertEqual(cat, deduce_category(mp, "reps", muscle), (mp, muscle))
        self.assertEqual("mobility", deduce_category("rotation", "mobility", "Thoracique"))

    def test_save_ignores_app_group_and_category(self):
        r = self.post("/api/save_exercise", {"name": "Test Curl", "rest_seconds": 60, "weight_type": "dumbbell",
                                         "movement_pattern": "isolation_arm", "muscle_specific": "Biceps",
                                         "muscle_group": "Quadriceps", "category": "legs", "default_scheme": "3x10-12"})
        self.assertEqual(200, r.status_code, self.json(r))
        row = self.store["inventory"]["Test Curl"]
        self.assertEqual(("Biceps", "pull"), (row["muscle_group"], row["category"]))
        r = self.post("/api/save_exercise", {"name": "Bad", "rest_seconds": 60, "weight_type": "dumbbell",
                                         "muscle_specific": "Inconnu"})
        self.assertEqual(422, r.status_code)


class TestSaveExercisePartial(_Base):
    def test_name_only_edit_keeps_every_column(self):
        name, row = "Bench Press", self.store["inventory"]["Bench Press"]
        before = dict(row)
        r = self.post("/api/save_exercise", {"id": row["id"], "name": name + " bis"})
        self.assertEqual(200, r.status_code, self.json(r))
        self.assertEqual(before, self.store["inventory"][name + " bis"])

    def test_edit_rederives_only_from_sent_sources(self):
        name, row = "Bench Press", self.store["inventory"]["Bench Press"]
        r = self.post("/api/save_exercise", {"id": row["id"], "name": name, "muscle_specific": "Triceps",
                                             "movement_pattern": "isolation_arm", "muscle_group": "Dos",
                                             "category": "legs", "pattern": "squat", "muscles": ["calves"]})
        self.assertEqual(200, r.status_code, self.json(r))
        got = self.store["inventory"][name]
        self.assertEqual(("Triceps", "push", "isolation", ["triceps"]),
                         (got["muscle_group"], got["category"], got["pattern"], got["muscles"]))
        self.assertEqual(row.get("bar_weight"), got.get("bar_weight"))

    def test_create_defaults_and_unilateral(self):
        r = self.post("/api/save_exercise", {"name": "Uni Row", "rest_seconds": 90, "weight_type": "dumbbell",
                                             "movement_pattern": "pull_horizontal", "muscle_specific": "Grand dorsal",
                                             "is_unilateral": True, "tips": "Coude serré", "default_scheme": " 3x10-12 "})
        self.assertEqual(200, r.status_code, self.json(r))
        got = self.store["inventory"]["Uni Row"]
        self.assertEqual((True, "Coude serré", 0.0, "3x10-12", "pull", ["back"]),
                         (got["is_unilateral"], got["tips"], got["bar_weight"], got["default_scheme"],
                          got["pattern"], got["muscles"]))

    def test_rest_still_required_on_create_and_never_null_on_edit(self):
        self.assertEqual(400, self.post("/api/save_exercise", {"name": "No Rest"}).status_code)
        name, row = "Bench Press", self.store["inventory"]["Bench Press"]
        self.assertEqual(400, self.post("/api/save_exercise",
                                        {"id": row["id"], "name": name, "rest_seconds": None}).status_code)


class TestFormOptions(BaseRouteTest):
    def test_every_choice_is_listed_and_deducible(self):
        from exercise_taxonomy import PATTERNS, deduce_group
        d = self.json(self.get("/api/exercises/form_options"))
        keys = [o["key"] for f in d["movements"] for o in f["options"]]
        self.assertEqual(sorted(PATTERNS), sorted(keys))
        self.assertEqual(["Polyarticulaire", "Isolation", "Gainage et autres"], [f["family"] for f in d["movements"]])
        for g in d["muscles"]:
            for m in g["muscles"]:
                self.assertEqual(g["group"], deduce_group(m), m)
        self.assertIn("Thoracique", next(g for g in d["muscles"] if g["group"] == "Dos")["muscles"])
        self.assertEqual({"key": "barbell", "label": "Barre"}, d["equipment"][0])


class TestCardTexts(BaseRouteTest):
    def test_rest_and_perf_texts(self):
        from catalogue_view import rest_text, perf_text, short_date
        self.assertEqual(["Aucun", "45 s", "1 min", "1 min 30", "2 min", "4 min"],
                         [rest_text(x) for x in (0, 45, 60, 90, 120, 240)])
        self.assertEqual("389 lb", perf_text("e1rm", 389.33, "lb"))
        self.assertEqual("82,5 lb", perf_text("best_load", 82.5, "lb"))
        from catalogue_view import log_summary
        self.assertEqual("82,5 lb × 8, 6", log_summary("e1rm", {"sets_json": [{"weight": 82.5, "reps": 8}, {"weight": 82.5, "reps": 6}]}))
        self.assertEqual("22,5 s", log_summary("best_duration", {"sets_json": [{"weight": 0, "reps": 22.5}]}))
        self.assertEqual("21 nov.", short_date("2026-11-21"))
        opts = self.json(self.get("/api/exercises/form_options"))["rest"]
        self.assertIn({"seconds": 120, "label": "2 min"}, opts)


class TestC6a(_Base):
    def test_card_form_values_and_picker_scheme(self):
        from catalogue_view import FORM_FIELDS
        self.store["exercise_logs_by_id"] = []
        d = self.json(self.get(f"/api/exercises/{BENCH_ID}"))
        fv = d["form_values"]
        self.assertEqual(set(FORM_FIELDS), set(fv))
        self.assertEqual((BENCH_ID, "barbell", "push_horizontal"), (fv["id"], fv["weight_type"], fv["movement_pattern"]))
        r = self.json(self.get("/api/exercise_picker?context=bonus"))
        items = {i["name"]: i for sec in r["sections"] for i in sec["items"]}
        self.assertEqual(self.store["inventory"]["Bench Press"].get("default_scheme"), items["Bench Press"]["scheme"])


class TestBarWeightRequired(_Base):
    BODY = {"rest_seconds": 120, "movement_pattern": "hinge", "muscle_specific": "Ischio-jambiers",
            "default_scheme": "3x6-10"}

    def test_barbell_and_landmine_need_positive_bar_weight(self):
        for wt in ("barbell",):
            r = self.post("/api/save_exercise", {**self.BODY, "name": f"New {wt}", "weight_type": wt})
            self.assertEqual(422, r.status_code, wt)                        # défaut 0 à la création
            self.assertEqual("Indique le poids de la barre", self.json(r)["error"])
            r = self.post("/api/save_exercise", {**self.BODY, "name": f"New {wt}", "weight_type": wt, "bar_weight": 0})
            self.assertEqual(422, r.status_code, wt)
            r = self.post("/api/save_exercise", {**self.BODY, "name": f"New {wt}", "weight_type": wt, "bar_weight": 45})
            self.assertEqual(200, r.status_code, self.json(r))
        r = self.post("/api/save_exercise", {**self.BODY, "name": "New LM", "weight_type": "landmine", "bar_weight": 0})
        self.assertEqual(200, r.status_code, self.json(r))                  # landmine 0 : voulu (en attente)
        r = self.post("/api/save_exercise", {**self.BODY, "name": "New DB", "weight_type": "dumbbell"})
        self.assertEqual(200, r.status_code, self.json(r))                  # haltères : pas de barre

    def test_edit_without_bar_fields_is_not_blocked(self):
        self.store["inventory"]["Bench Press"]["bar_weight"] = 0.0
        r = self.post("/api/save_exercise", {"id": BENCH_ID, "name": "Bench Press"})
        self.assertEqual(200, r.status_code)                                # rien de la barre envoyé
        r = self.post("/api/save_exercise", {"id": BENCH_ID, "name": "Bench Press", "weight_type": "barbell"})
        self.assertEqual(422, r.status_code)                                # équipement envoyé → règle


class TestHistoryDetail(_Base):
    """C6c : ?include=sets remplace /api/exercise_detail (outil MCP get_exercise_deep)."""

    def test_include_sets_per_session_same_rules_as_card(self):
        self.store["exercise_logs_by_id"] = [
            {"exercise_id": BENCH_ID, "date": "2026-12-01", "weight": 185, "reps": "8,8",
             "sets_json": [{"weight": 185, "reps": 8}, {"weight": 185, "reps": 8}], "rpe": 8.5},
            {"exercise_id": BENCH_ID, "date": "2026-11-24", "weight": 0, "reps": "10", "sets_json": None, "rpe": None},
        ]
        plain = self.json(self.get(f"/api/exercises/{BENCH_ID}"))
        self.assertNotIn("history_detail", plain)                      # opt-in seulement
        d = self.json(self.get(f"/api/exercises/{BENCH_ID}?include=sets"))
        h = d["history_detail"]
        self.assertEqual(["2026-12-01", "2026-11-24"], [x["date"] for x in h])
        self.assertEqual([{"weight": 185, "reps": 8}] * 2, h[0]["sets"])
        self.assertEqual((8.5, "185 lb × 8, 8"), (h[0]["rpe"], h[0]["summary"]))
        self.assertEqual(d["performance"]["current"], h[0]["value"])   # même calcul que la fiche
        self.assertIsNone(h[1]["value"])                               # sans charge : pas d'e1RM
        self.assertIsNone(h[1]["value_text"])


class TestEzBar(_Base):
    """Barre EZ fixe : le poids inscrit est le TOTAL — pas de poids de barre, pas de 422."""
    BODY = {"rest_seconds": 90, "movement_pattern": "isolation_arm", "muscle_specific": "Biceps",
            "default_scheme": "3x10-12"}

    def test_create_without_bar_weight_is_total_mode(self):
        r = self.post("/api/save_exercise", {**self.BODY, "name": "EZ New", "weight_type": "ez_bar"})
        self.assertEqual(200, r.status_code, self.json(r))
        row = self.store["inventory"]["EZ New"]
        self.assertEqual(("ez_bar", "ez-bar"), (row["weight_type"], row["type"]))

    def test_form_options_label_and_no_bar_field(self):
        o = self.json(self.get("/api/exercises/form_options"))
        self.assertIn({"key": "ez_bar", "label": "Barre EZ"}, o["equipment"])
        self.assertNotIn("ez_bar", o["bar_weight_equipment"])

    def test_catalogue_edit_keeps_ez_never_barbell(self):
        self.post("/api/save_exercise", {**self.BODY, "name": "EZ Curl", "weight_type": "ez_bar"})
        ex_id = self.store["inventory"]["EZ Curl"]["id"]
        card = self.json(self.get(f"/api/exercises/{ex_id}"))
        fv = card["form_values"]
        self.assertEqual("ez_bar", fv["weight_type"])                     # formulaire pré-rempli Barre EZ
        r = self.post("/api/save_exercise", {**self.BODY, "id": ex_id, "name": "EZ Curl",
                                             "weight_type": fv["weight_type"], "tips": "x"})
        self.assertEqual(200, r.status_code, self.json(r))
        row = self.store["inventory"]["EZ Curl"]
        self.assertEqual(("ez_bar", "ez-bar"), (row["weight_type"], row["type"]))


class TestEzBarIncrement(_Base):
    def test_new_ez_bar_exercise_increment_5(self):
        r = self.post("/api/save_exercise", {"rest_seconds": 90, "name": "EZ Inc", "weight_type": "ez_bar",
                                             "movement_pattern": "isolation_arm", "muscle_specific": "Biceps",
                                             "default_scheme": "3x10"})
        self.assertEqual(200, r.status_code, self.json(r))
        self.assertEqual(5.0, self.store["inventory"]["EZ Inc"]["increment"])
        from progression import _get_increment
        inv = {"EZ Inc": {"type": "ez-bar", "load_profile": "isolation"}}    # incrément absent → défaut équipement
        self.assertEqual(5.0, _get_increment("EZ Inc", inv))


class TestPickerAliases(_Base):
    def test_items_carry_aliases(self):
        self.store["inventory"]["Bench Press"]["alternate_name"] = "Développé couché"
        r = self.json(self.get("/api/exercise_picker?context=bonus"))
        items = {i["name"]: i for sec in r["sections"] for i in sec["items"]}
        self.assertIn("Développé couché", items["Bench Press"]["aliases"])
        self.assertTrue(all(isinstance(i["aliases"], list) for i in items.values()))


class TestPrescriptionRequired(_Base):
    BODY = {"rest_seconds": 90, "weight_type": "dumbbell", "movement_pattern": "pull_horizontal",
            "muscle_specific": "Grand dorsal"}

    def test_create_without_or_blank_prescription_422_no_fallback(self):
        for extra in ({}, {"default_scheme": ""}, {"default_scheme": "   "}, {"default_scheme": None}):
            r = self.post("/api/save_exercise", {**self.BODY, "name": "No Scheme", **extra})
            self.assertEqual(422, r.status_code, extra)
            self.assertEqual("Indique une prescription", self.json(r)["error"])
        self.assertNotIn("No Scheme", self.store["inventory"])

    def test_edit_rules(self):
        before = self.store["inventory"]["Bench Press"].get("default_scheme")
        self.assertEqual(200, self.post("/api/save_exercise", {"id": BENCH_ID, "name": "Bench Press"}).status_code)
        self.assertEqual(before, self.store["inventory"]["Bench Press"].get("default_scheme"))   # absent = inchangé
        r = self.post("/api/save_exercise", {"id": BENCH_ID, "name": "Bench Press", "default_scheme": ""})
        self.assertEqual(422, r.status_code)                                                    # vidée → refusée
