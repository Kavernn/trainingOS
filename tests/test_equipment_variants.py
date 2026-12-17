"""Lot 1 équipement (migration 129) : un log par variante (exercice, équipement) et par séance.

Faux client PostgREST en mémoire qui applique la clé de variante (NULLS NOT DISTINCT) et, au
choix, l'ancienne clé 097 (avant 129b). Aucune base réelle.
"""
from types import SimpleNamespace
from unittest.mock import patch

import pytest

from conftest import BaseRouteTest

import db_sessions
import progression

NEW_KEY = ("session_id", "exercise_id", "side", "occurrence_key", "weight_type")
OLD_KEY = ("session_id", "exercise_id", "side", "occurrence_key")


class FakeLogs:
    def __init__(self, old_key=False):
        self.rows, self.next_id, self.old_key = [], 1, old_key

    def add(self, **row):
        row = {"side": "both", "occurrence_key": "", "weight_type": None, **row, "id": self.next_id}
        self.next_id += 1
        self.rows.append(row)
        return row

    def table(self, _name):
        return _Query(self)


class _Query:
    def __init__(self, db):
        self.db, self.filters, self.op, self.payload = db, [], "select", None

    def select(self, _fields): return self
    def eq(self, k, v): self.filters.append((k, lambda x, v=v: x == v)); return self
    def in_(self, k, vs): self.filters.append((k, lambda x, vs=vs: x in vs)); return self
    def order(self, *_a, **_k): return self
    def range(self, *_a): return self
    def limit(self, *_a): return self

    def upsert(self, payload, on_conflict):
        assert on_conflict == ",".join(NEW_KEY)
        self.op, self.payload = "upsert", payload if isinstance(payload, list) else [payload]
        return self

    def update(self, fields): self.op, self.payload = "update", fields; return self
    def delete(self): self.op = "delete"; return self

    def _match(self, r):
        return all(f(r.get(k)) for k, f in self.filters)

    def execute(self):
        db = self.db
        if self.op == "upsert":
            staged = [dict(r) for r in db.rows]
            out = []
            for p in self.payload:
                key = tuple(p.get(k, "" if k in ("occurrence_key",) else None) for k in NEW_KEY)
                hit = next((r for r in staged if tuple(r.get(k) for k in NEW_KEY) == key), None)
                if hit:
                    hit.update(p)
                    out.append(hit)
                else:
                    row = {"side": "both", "occurrence_key": "", "weight_type": None, **p, "id": db.next_id}
                    db.next_id += 1
                    staged.append(row)
                    out.append(row)
            if db.old_key:
                seen = set()
                for r in staged:
                    k = tuple(r.get(c) for c in OLD_KEY)
                    if k in seen:   # tout ou rien, comme une requête PostgreSQL
                        raise RuntimeError('duplicate key value violates unique constraint '
                                           '"exercise_logs_occurrence_identity_key"')
                    seen.add(k)
            db.rows = staged
            return SimpleNamespace(data=out)
        hits = [r for r in db.rows if self._match(r)]
        if self.op == "update":
            for r in hits:
                r.update(self.payload)
        elif self.op == "delete":
            db.rows = [r for r in db.rows if r not in hits]
        return SimpleNamespace(data=[dict(r) for r in hits])


def _online(db):
    return [patch.object(db_sessions.db_core, "_client", db),
            patch.object(db_sessions.db_core, "MODE", "ONLINE"),
            patch.object(db_sessions, "get_or_create_exercise_id", return_value="hc"),
            patch.object(db_sessions, "get_exercise_id", return_value="hc")]


class _Ctx:
    def __init__(self, db, session_id="s1"):
        self.patches = _online(db) + [
            patch.object(db_sessions, "get_workout_session_by_type", return_value={"id": session_id}),
            patch.object(db_sessions, "get_workout_session", return_value={"id": session_id})]

    def __enter__(self):
        for p in self.patches:
            p.start()

    def __exit__(self, *exc):
        for p in reversed(self.patches):
            p.stop()


def _v(wt, weight, reps="10", sets=None):
    return {"weight_type": wt, "weight": weight, "reps": reps, "sets_json": sets}


def _write(db, variants, complete=True, session_id="s1", loaded=None):
    # loaded = variantes que la carte a chargées (card_variants) ; par défaut celles de l'envoi.
    loaded = {v["weight_type"] for v in variants} if loaded is None else loaded
    return db_sessions.upsert_exercise_log_direct(session_id, "Hammer Curl", variants[0]["weight"], "10",
                                                  variants=variants, card_complete=complete,
                                                  card_variants=loaded)


# ── Découpage et vocabulaire ──────────────────────────────────────────────────────────────

class TestSplitAndVocabulary:
    def test_dumbbell_then_cable_same_card(self):
        sets = [{"weight": 50, "reps": "10", "weight_type": "dumbbell"},
                {"weight": 100, "reps": "10", "weight_type": "cable_single"},
                {"weight": 100, "reps": "8"}]                   # sans clé → équipement de la carte
        groups = progression.split_by_equipment(sets, "cable_single")
        assert [(wt, [s["weight"] for s in g]) for wt, g in groups] == [
            ("dumbbell", [50]), ("cable_single", [100, 100])]

    def test_unknown_or_missing_equipment_is_null_with_warning(self, caplog):
        assert progression.canonical_load_type(None) is None
        assert progression.canonical_load_type("") is None
        with caplog.at_level("WARNING", logger="trainingos.progression"):
            assert progression.canonical_load_type("kettlebell") is None
        assert "kettlebell" in caplog.text

    def test_explicit_null_set_stays_without_equipment(self):
        groups = progression.split_by_equipment([{"weight": 40, "reps": "8", "weight_type": None}], "dumbbell")
        assert groups == [(None, [{"weight": 40, "reps": "8", "weight_type": None}])]

    def test_legacy_vocabulary_from_older_builds(self):
        assert progression.canonical_load_type("cable") == "cable_single"
        assert progression.canonical_load_type("ez-bar") == "ez_bar"
        for wt in ("smith", "plate_machine", "trap_bar", "dumbbell_single"):
            assert progression.canonical_load_type(wt) == wt

    def test_snapshot_from_app_not_catalogue(self):
        assert db_sessions.log_context("barbell") == {"weight_type": "barbell", "bar_weight": 45.0,
                                                       "input_mode": "per_side"}
        assert db_sessions.log_context("trap_bar", 55) == {"weight_type": "trap_bar", "bar_weight": 55.0,
                                                            "input_mode": "per_side"}
        assert db_sessions.log_context("smith")["input_mode"] == "per_arm"
        assert db_sessions.log_context("dumbbell_single")["input_mode"] == "total"
        assert db_sessions.log_context(None) == {"weight_type": None, "bar_weight": None, "input_mode": None}


# ── Écriture d'une carte ──────────────────────────────────────────────────────────────────

class TestCardWriter:
    def test_two_variants_two_rows(self):
        db = FakeLogs()
        with _Ctx(db):
            assert _write(db, [_v("dumbbell", 50), _v("cable_single", 100)])
        assert sorted((r["weight_type"], r["weight"], r["input_mode"]) for r in db.rows) == [
            ("cable_single", 100, "total"), ("dumbbell", 50, "per_arm")]

    def test_relog_complete_card_removes_orphan_variant(self):
        db = FakeLogs()
        with _Ctx(db):
            _write(db, [_v("dumbbell", 50), _v("cable_single", 100)])
            _write(db, [_v("dumbbell", 55)], loaded={"dumbbell", "cable_single"})   # câble retiré de la carte
        assert [(r["weight_type"], r["weight"]) for r in db.rows] == [("dumbbell", 55)]

    # Point A : carte rouverte sans le câble (reprise locale, reprise serveur d'avant, file rejouée
    # dans le désordre) → envoi « complet » des haltères seuls : le câble reste.
    def test_complete_card_never_deletes_a_variant_it_did_not_load(self):
        db = FakeLogs()
        with _Ctx(db):
            _write(db, [_v("dumbbell", 50), _v("cable_single", 100)])
            _write(db, [_v("dumbbell", 55)], loaded={"dumbbell"})
        assert sorted((r["weight_type"], r["weight"]) for r in db.rows) == [("cable_single", 100), ("dumbbell", 55)]

    def test_complete_card_from_installed_app_deletes_nothing(self):
        db = FakeLogs()                                   # ancien format : card_complete sans card_variants
        with _Ctx(db):
            _write(db, [_v("dumbbell", 50), _v("cable_single", 100)])
            db_sessions.upsert_exercise_log_direct("s1", "Hammer Curl", 55, "10",
                                                   variants=[_v("dumbbell", 55)], card_complete=True)
        assert sorted(r["weight_type"] for r in db.rows) == ["cable_single", "dumbbell"]

    def test_partial_send_deletes_nothing(self):
        db = FakeLogs()
        with _Ctx(db):
            _write(db, [_v("dumbbell", 50), _v("cable_single", 100)])
            _write(db, [_v("dumbbell", 55)], complete=False)
        assert sorted(r["weight_type"] for r in db.rows) == ["cable_single", "dumbbell"]

    def test_old_null_row_of_same_card_is_orphan(self):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=40, reps="10")          # log d'avant 127
        db.add(session_id="s2", exercise_id="hc", weight=45, reps="10")          # autre séance
        db.add(session_id="s1", exercise_id="hc", weight=30, reps="10", occurrence_key="A")  # autre carte
        with _Ctx(db):
            _write(db, [_v("dumbbell", 50)], loaded={"dumbbell"})               # NULL non chargée : gardée
            assert sorted(r["weight_type"] or "" for r in db.rows if r["session_id"] == "s1"
                          and r["occurrence_key"] == "") == ["", "dumbbell"]
            _write(db, [_v("dumbbell", 50)], loaded={None, "dumbbell"})         # NULL relue par la carte
        assert sorted((r["session_id"], r["occurrence_key"], r["weight_type"]) for r in db.rows) == [
            ("s1", "", "dumbbell"), ("s1", "A", None), ("s2", "", None)]

    def test_orphans_kept_when_upsert_fails(self):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=40, reps="10", weight_type="dumbbell")
        boom = patch.object(db_sessions, "_upsert_variant_rows", side_effect=RuntimeError("réseau"))
        with _Ctx(db), boom:
            assert not _write(db, [_v("cable_single", 100)])
        assert [r["weight_type"] for r in db.rows] == ["dumbbell"]

    def test_before_129b_second_variant_refused_nothing_written(self):
        db = FakeLogs(old_key=True)
        with _Ctx(db):
            try:
                _write(db, [_v("dumbbell", 50), _v("cable_single", 100)])
                raise AssertionError("VariantKeyPending attendu")
            except db_sessions.VariantKeyPending:
                pass
            assert db.rows == []
            assert _write(db, [_v("dumbbell", 50)])        # une seule variante : passe
        assert [r["weight_type"] for r in db.rows] == ["dumbbell"]


# ── Écrivains hors carte : l'équipement existant n'est jamais effacé ─────────────────────

class TestKeepingWriters:
    def test_edit_null_row_updates_by_id_and_keeps_null(self):
        db = FakeLogs()
        old = db.add(session_id="s1", exercise_id="hc", weight=40, reps="10")
        with _Ctx(db):
            assert db_sessions.upsert_exercise_log_by_type("2026-12-15", "morning", "Hammer Curl", 42, "10",
                                                           weight_type="dumbbell")
        assert len(db.rows) == 1
        assert db.rows[0]["id"] == old["id"] and db.rows[0]["weight"] == 42
        assert db.rows[0]["weight_type"] is None

    def test_edit_targets_one_variant(self):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=50, reps="10", weight_type="dumbbell")
        db.add(session_id="s1", exercise_id="hc", weight=100, reps="10", weight_type="cable_single")
        with _Ctx(db):
            assert db_sessions.upsert_exercise_log_by_type("2026-12-15", "morning", "Hammer Curl", 110, "8",
                                                           weight_type="cable_single")
        assert sorted((r["weight_type"], r["weight"]) for r in db.rows) == [
            ("cable_single", 110), ("dumbbell", 50)]

    def test_edit_ambiguous_writes_nothing(self):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=50, reps="10", weight_type="dumbbell")
        db.add(session_id="s1", exercise_id="hc", weight=100, reps="10", weight_type="cable_single")
        with _Ctx(db):
            try:
                db_sessions.upsert_exercise_log_by_type("2026-12-15", "morning", "Hammer Curl", 1, "1")
                raise AssertionError("AmbiguousVariant attendu")
            except db_sessions.AmbiguousVariant:
                pass
        assert sorted(r["weight"] for r in db.rows) == [50, 100]

    def test_save_weights_writer_keeps_equipment(self):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=50, reps="10", weight_type="dumbbell")
        with _Ctx(db):
            assert db_sessions.upsert_exercise_log("2026-12-15", "Hammer Curl", 52, "10")
        assert [(r["weight_type"], r["weight"]) for r in db.rows] == [("dumbbell", 52)]

    def test_new_row_without_equipment_is_null_with_warning(self, caplog):
        db = FakeLogs()
        with _Ctx(db), caplog.at_level("WARNING"):
            assert db_sessions.upsert_exercise_log("2026-12-15", "Hammer Curl", 52, "10")
        assert db.rows[0]["weight_type"] is None and db.rows[0]["input_mode"] is None
        assert "sans équipement" in caplog.text

    def test_batch_patches_keep_equipment(self):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=50, reps="10", weight_type="dumbbell")
        client = SimpleNamespace(table=lambda name: _Exercises() if name == "exercises" else db.table(name))
        with _Ctx(db), patch.object(db_sessions.db_core, "_client", client):
            ok, errors = db_sessions.bulk_apply_session_exercise_patches(
                "2026-12-15", "morning", [{"exercise_name": "Hammer Curl", "action": "update",
                                           "weight": 55, "reps": "10"}])
        assert ok and errors == []
        assert [(r["weight_type"], r["weight"]) for r in db.rows] == [("dumbbell", 55)]

    def test_relog_null_value_on_existing_null_row(self):
        db = FakeLogs()
        old = db.add(session_id="s1", exercise_id="hc", weight=40, reps="10")
        with _Ctx(db):
            _write(db, [_v(None, 45)], complete=False)
        assert [(r["id"], r["weight_type"], r["weight"]) for r in db.rows] == [(old["id"], None, 45)]


class TestSendWithoutEquipment:
    """Watch, ancienne file hors ligne : aucun équipement fourni → jamais de suppression."""

    def _send(self, db, weight=60, occurrence_key=""):
        return db_sessions.upsert_exercise_log_direct(
            "s1", "Hammer Curl", weight, "8", occurrence_key=occurrence_key,
            variants=[_v(None, weight, "8")], keep_existing=True)

    def test_no_row_creates_null_row_with_warning(self, caplog):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=30, reps="10", weight_type="dumbbell",
               occurrence_key="A")                                     # autre carte : ignorée
        with _Ctx(db), caplog.at_level("WARNING"):
            assert self._send(db)
        assert sorted((r["occurrence_key"], r["weight_type"], r["weight"]) for r in db.rows) == [
            ("", None, 60), ("A", "dumbbell", 30)]
        assert "sans équipement" in caplog.text

    def test_single_row_updated_by_id_keeps_equipment(self):
        db = FakeLogs()
        row = db.add(session_id="s1", exercise_id="hc", weight=50, reps="10", weight_type="dumbbell",
                     bar_weight=None, input_mode="per_arm")
        with _Ctx(db):
            assert self._send(db, 70)
        assert len(db.rows) == 1
        assert (db.rows[0]["id"], db.rows[0]["weight_type"], db.rows[0]["input_mode"], db.rows[0]["weight"]) == (
            row["id"], "dumbbell", "per_arm", 70)

    def test_several_rows_refused_nothing_written_or_deleted(self):
        db = FakeLogs()
        db.add(session_id="s1", exercise_id="hc", weight=50, reps="10", weight_type="dumbbell")
        db.add(session_id="s1", exercise_id="hc", weight=100, reps="10", weight_type="cable_single")
        before = [dict(r) for r in db.rows]
        with _Ctx(db), pytest.raises(db_sessions.AmbiguousVariant):
            self._send(db)
        assert db.rows == before


class _Exercises:
    def select(self, _f): return self
    def in_(self, *_a): return self
    def is_(self, *_a): return self
    def execute(self):
        return SimpleNamespace(data=[{"id": "hc", "name": "Hammer Curl", "tracking_type": "reps"}])


# ── Routes ───────────────────────────────────────────────────────────────────────────────

class TestRoutes(BaseRouteTest):
    def _log(self, body, side_effect=None):
        with patch("db.upsert_exercise_log_direct", return_value=True, side_effect=side_effect) as save, \
             patch("db.get_exercise_by_name", return_value={"tracking_type": "reps"}), \
             patch("db.update_exercise_current_weight"), patch("db.upsert_exercise_pr"), \
             patch("db.recompute_exercise_pr"):
            return self.post("/api/log", body), save

    def test_hammer_curl_dumbbell_then_cable(self):
        r, save = self._log({"exercise": "Bench Press", "weight": 75, "reps": "10,10", "force": True,
                             "equipment_type": "cable_single", "card_complete": True,
                             "sets": [{"weight": 50, "reps": "10", "weight_type": "dumbbell"},
                                      {"weight": 100, "reps": "10", "weight_type": "cable_single"}]})
        self.assertEqual(r.status_code, 200)
        kw = save.call_args.kwargs
        self.assertTrue(kw["card_complete"])
        self.assertIsNone(kw["card_variants"])            # app installée : aucune variante déclarée
        self.assertEqual([(v["weight_type"], v["weight"], v["reps"]) for v in kw["variants"]],
                         [("dumbbell", 50.0, "10"), ("cable_single", 100.0, "10")])

    def test_card_variants_forwarded_canonical_null_included(self):
        r, save = self._log({"exercise": "Bench Press", "weight": 50, "reps": "10", "force": True,
                             "equipment_type": "dumbbell", "card_complete": True,
                             "card_variants": ["dumbbell", "cable", ""],
                             "sets": [{"weight": 50, "reps": "10", "weight_type": "dumbbell"}]})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(save.call_args.kwargs["card_variants"], {"dumbbell", "cable_single", None})

    def test_unknown_equipment_logged_without_losing_session(self):
        r, save = self._log({"exercise": "Bench Press", "weight": 80, "reps": "8", "force": True,
                             "equipment_type": "kettlebell", "sets": [{"weight": 80, "reps": "8"}]})
        self.assertEqual(r.status_code, 200)
        self.assertEqual([v["weight_type"] for v in save.call_args.kwargs["variants"]], [None])
        self.assertFalse(save.call_args.kwargs["card_complete"])     # drapeau absent

    def test_send_without_equipment_keeps_existing_never_complete(self):
        # Watch : ni equipment_type ni weight_type par série, même avec un drapeau parasite.
        r, save = self._log({"exercise": "Bench Press", "weight": 80, "reps": "8", "force": True,
                             "card_complete": True, "sets": [{"weight": 80, "reps": "8"}]})
        self.assertEqual(r.status_code, 200)
        kw = save.call_args.kwargs
        self.assertTrue(kw["keep_existing"])
        self.assertFalse(kw["card_complete"])

    def test_explicit_null_set_is_a_variant_choice_not_keep_existing(self):
        r, save = self._log({"exercise": "Bench Press", "weight": 80, "reps": "8", "force": True,
                             "equipment_type": "barbell",
                             "sets": [{"weight": 80, "reps": "8", "weight_type": ""}]})
        self.assertEqual(r.status_code, 200)
        self.assertFalse(save.call_args.kwargs["keep_existing"])

    def test_send_without_equipment_ambiguous_is_409(self):
        r, _ = self._log({"exercise": "Bench Press", "weight": 80, "reps": "8", "force": True},
                         side_effect=db_sessions.AmbiguousVariant("2"))
        self.assertEqual(r.status_code, 409)
        self.assertEqual(self.json(r)["error"], "variant_ambiguous")

    def test_old_app_legacy_vocabulary_understood(self):
        # Ancienne app installée : equipment_type en ancien vocabulaire, séries sans weight_type,
        # jamais de card_complete.
        for legacy, canon in [("cable", "cable_single"), ("ez-bar", "ez_bar"), ("barbell", "barbell")]:
            r, save = self._log({"exercise": "Bench Press", "weight": 80, "reps": "8", "force": True,
                                 "equipment_type": legacy, "sets": [{"weight": 80, "reps": "8"}]})
            self.assertEqual(r.status_code, 200)
            kw = save.call_args.kwargs
            self.assertEqual([v["weight_type"] for v in kw["variants"]], [canon])
            self.assertFalse(kw["keep_existing"])
            self.assertFalse(kw["card_complete"])

    def test_empty_send_never_complete(self):
        r, save = self._log({"exercise": "Bench Press", "weight": 80, "reps": "8", "force": True,
                             "equipment_type": "barbell", "card_complete": True})
        self.assertEqual(r.status_code, 200)
        self.assertFalse(save.call_args.kwargs["card_complete"])

    def test_pending_129b_is_explicit_503(self):
        r, _ = self._log({"exercise": "Bench Press", "weight": 80, "reps": "8", "force": True,
                          "sets": [{"weight": 50, "reps": "8", "weight_type": "dumbbell"},
                                   {"weight": 100, "reps": "8", "weight_type": "cable_single"}]},
                         side_effect=db_sessions.VariantKeyPending("old key"))
        self.assertEqual(r.status_code, 503)
        self.assertEqual(self.json(r)["error"], "variant_key_pending")

    def test_session_edit_ambiguous_is_409(self):
        self.store.setdefault("sessions", {})["2026-03-10"] = {"rpe": 7}
        with patch("db.get_workout_session_by_type", return_value={"id": "s1"}), \
             patch("db.upsert_exercise_log_by_type", side_effect=db_sessions.AmbiguousVariant("2")):
            r = self.post("/api/session/edit", {"date": "2026-03-10", "session_type": "morning",
                                                "exercises": [{"exercise": "Bench Press", "weight": 80, "reps": "8"}]})
        self.assertEqual(r.status_code, 409)
        self.assertEqual(self.json(r)["error"], "variant_ambiguous")

    def test_session_edit_forwards_variant_selector(self):
        with patch("db.get_workout_session_by_type", return_value={"id": "s1"}), \
             patch("db.upsert_exercise_log_by_type", return_value=True) as up, \
             patch("db.recompute_exercise_pr"):
            r = self.post("/api/session/edit", {"date": "2026-03-10", "session_type": "morning",
                                                "exercises": [{"exercise": "Bench Press", "weight": 80, "reps": "8",
                                                               "weight_type": "cable"}]})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(up.call_args.kwargs["weight_type"], "cable_single")
