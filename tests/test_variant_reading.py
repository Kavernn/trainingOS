"""Lot 2 « Types d'équipement » : lecture serveur par variante (règle unique progression.log_variant).

Cas obligatoires : Hammer Curl haltères + câble le même jour, log de décembre avec un type copié,
log NULL, variante sans historique, T-Bar Row d'avant le reclassement. Aucun log n'est modifié :
tout se joue à la lecture.
"""
from datetime import date
from unittest.mock import patch

import analytics_adapter
import db_sessions
import deload
import progression
import progressive_overload_engine
from metric_semantics import DateWindow


# ── Règle unique ─────────────────────────────────────────────────────────────────────────────

class TestRule:
    def test_from_dec_17_variant_is_the_log_weight_type(self):
        assert progression.log_variant("2026-12-17", "cable_single", "dumbbell") == ("cable_single", True)
        assert progression.log_variant("2026-12-18", "dumbbell", "dumbbell") == ("dumbbell", True)

    def test_null_log_is_visible_but_out_of_calculation(self):
        assert progression.log_variant("2026-12-18", None, "dumbbell") == (None, False)
        e = progression.tag_variant({"date": "2026-12-18"}, None, "dumbbell")
        assert (e["variant"], e["counts"], e["in_curve"]) == (None, False, False)

    def test_december_copied_type_is_ignored(self):
        # 14-16 décembre : weight_type copié du catalogue de l'époque → ignoré, catalogue ACTUEL.
        e = progression.tag_variant({"date": "2026-12-15"}, "dumbbell", "barbell")
        assert (e["variant"], e["counts"], e["in_curve"]) == ("barbell", True, True)

    def test_before_dec_17_only_same_total_types_count(self):
        for wt in ("barbell", "ez_bar", "cable_single", "machine", "bodyweight", "endurance"):
            assert progression.log_variant("2026-11-01", None, wt) == (wt, True)
        for wt in ("dumbbell", "dumbbell_single", "cable_double", "smith", "plate_machine",
                   "trap_bar", "landmine", "press", None):
            assert progression.log_variant("2026-11-01", None, wt) == (wt, False)

    def test_endurance_counts_before_and_after_dec_17(self):
        # Deadhang (endurance) : compte avant et après le 17, comme les types à total identique.
        assert progression.log_variant("2026-11-01", "endurance", "endurance") == ("endurance", True)
        assert progression.log_variant("2026-12-18", "endurance", "endurance") == ("endurance", True)
        old = progression.tag_variant({"date": "2026-12-10"}, None, "endurance")
        new = progression.tag_variant({"date": "2026-12-18"}, "endurance", "endurance")
        assert old["in_curve"] and new["in_curve"]
        assert progression.same_variant([old, new], "endurance") == [old, new]

    def test_t_bar_row_before_reclassification(self):
        # Loggé « machine » avant le 17 ; catalogue maintenant plate_machine → visible, hors calcul.
        e = progression.tag_variant({"date": "2026-11-20"}, "machine", "plate_machine")
        assert (e["variant"], e["counts"], e["in_curve"]) == ("plate_machine", False, False)

    def test_helpers_never_mix_variants(self):
        h = [{"variant": "dumbbell", "counts": True, "in_curve": True},
             {"variant": "cable_single", "counts": True, "in_curve": False},
             {"variant": None, "counts": False, "in_curve": False},
             {"date": "2026-12-01"}]                                   # sans annotation
        assert progression.curve_entries(h) == [h[0]]
        assert progression.same_variant(h, "cable_single") == [h[1]]
        assert progression.same_variant(h, None) == []


# ── Producteur : compactage (date, variante) ─────────────────────────────────────────────────

class _Rows:
    def __init__(self, rows):
        self.rows = rows

    def table(self, _):
        return self

    def select(self, *_a):
        return self

    def gte(self, *_a):
        return self

    def range(self, *_a):
        return self

    def execute(self):
        return type("R", (), {"data": self.rows})()


def _row(day, wt, weight, sets, cat="dumbbell"):
    return {"weight": weight, "reps": "10", "sets_json": sets, "weight_type": wt,
            "exercises": {"name": "Hammer Curl", "weight_type": cat},
            "workout_sessions": {"date": day, "session_type": "morning"}}


def _all_history(rows):
    with patch.object(db_sessions.db_core, "_client", _Rows(rows)), \
         patch.object(db_sessions.db_core, "MODE", "ONLINE"), \
         patch.object(db_sessions, "_today_mtl", return_value="2026-12-18"):
        return db_sessions.get_all_exercise_history(cutoff_days=60)["Hammer Curl"]


class TestProducer:
    def test_hammer_curl_dumbbell_and_cable_same_day_stay_two_entries(self):
        h = _all_history([_row("2026-12-18", "dumbbell", 50, [{"weight": 50, "reps": "10"}]),
                          _row("2026-12-18", "cable_single", 100, [])])     # sets vides : jadis écrasé
        assert sorted((e["variant"], e["counts"], e["in_curve"]) for e in h) == [
            ("cable_single", True, False), ("dumbbell", True, True)]

    def test_same_variant_clone_still_compacted(self):
        h = _all_history([_row("2026-12-18", "dumbbell", 50, [{"weight": 50, "reps": "10"}]),
                          _row("2026-12-18", "dumbbell", 50, [])])
        assert len(h) == 1 and h[0]["sets"]

    def test_null_log_kept_visible(self):
        h = _all_history([_row("2026-12-18", None, 50, [{"weight": 50, "reps": "10"}])])
        assert (h[0]["variant"], h[0]["counts"]) == (None, False)


# ── Lecteurs : pas assez de données, jamais de jugement ──────────────────────────────────────

def _e(day, w, reps, variant="barbell", counts=True, in_curve=True):
    return {"date": day, "weight": w, "reps": reps, "1rm": round(w * (1 + int(reps) / 30), 1),
            "variant": variant, "counts": counts, "in_curve": in_curve}


class TestReaders:
    def test_stagnation_ignores_other_variants_and_out_of_calculation_logs(self):
        mixed = {"Bench": {"history": [_e("2026-12-18", 100, "5"),
                                       _e("2026-12-17", 150, "5", "smith", True, False),
                                       _e("2026-12-10", 100, "5", None, False, False)]}}
        assert deload.detect_stagnation(mixed) == []          # 1 seul log comparable : pas assez

    def test_variant_without_history_never_regression(self):
        hist = [_e("2026-12-10", 50, "10", "dumbbell", True, True)]
        with patch("utils._today_mtl", return_value="2026-12-18"):
            # câble à 30×6 : aucune référence câble → pas de régression, comportement normal
            assert progression.suggest_next_weight("Hammer Curl", 30, "6,6,6", 5.0, scheme="3x8-12",
                                                   history=hist, variant="cable_single")[1] == "increase"
            assert progression.suggest_next_weight("Hammer Curl", 30, "6,6,6", 5.0, scheme="3x8-12",
                                                   history=hist, variant="dumbbell")[1] == "maintain"

    def test_overload_does_not_compare_two_variants(self):
        # Récent : câble lourd ; ancien : haltères. Aucune variante seule n'a les deux périodes.
        hist = {"Hammer Curl": [_e("2026-12-18", 120, "10", "cable_single", True, False),
                                _e("2026-12-17", 120, "10", "cable_single", True, False),
                                _e("2026-11-01", 50, "10", "dumbbell", True, True),
                                _e("2026-10-28", 50, "10", "dumbbell", True, True)],
                "Bench": [_e("2026-12-18", 100, "5"), _e("2026-12-10", 100, "5"),
                          _e("2026-11-10", 100, "5"), _e("2026-11-01", 100, "5")]}
        with patch.object(progressive_overload_engine.db, "get_all_exercise_history", return_value=hist), \
             patch.object(progressive_overload_engine, "_today_iso", return_value="2026-12-18"):
            out = progressive_overload_engine.compute()
        # Sans la règle, Hammer Curl serait suivi (+140 % « gagnant ») : seul Bench l'est.
        assert out["exercises_tracked"] == 1


# ── Stats e1RM (pipeline cockpit) : force = variante par défaut, charge = tous les logs ──────

def _raw(log_id, day, wt, cat):
    return {"id": log_id, "session_id": f"s-{day}", "exercise_id": "tb", "weight": 90, "reps": "8",
            "sets_json": [{"weight": 90, "reps": 8}], "weight_type": wt,
            "workout_sessions": {"date": day},
            "exercises": {"name": "T-Bar Row", "tracking_type": "reps", "muscle_group": "Dos",
                          "muscle_specific": None, "secondary_muscles": [], "weight_type": cat}}


def test_cockpit_strength_excludes_t_bar_row_before_reclassification_but_load_keeps_it():
    period = DateWindow(date(2026, 11, 1), date(2026, 12, 31))
    res = analytics_adapter.adapt_analytics_rows(
        [_raw("old", "2026-11-20", "machine", "plate_machine"),       # avant le 17 : hors calcul
         _raw("new", "2026-12-18", "plate_machine", "plate_machine")], period=period)
    assert [s.exposure_id for s in res.strength_exposures] == ["new"]
    assert sorted(l.exposure_id for l in res.training_load_exposures) == ["new", "old"]


def test_fiche_shows_every_log_with_variant_flag_and_default_variant():
    import weights
    rows = {"Hammer Curl": [
        progression.tag_variant({"date": "2026-12-18", "weight": 50, "reps": "10"}, "dumbbell", "dumbbell"),
        progression.tag_variant({"date": "2026-12-18", "weight": 100, "reps": "10"}, "cable_single", "dumbbell"),
        progression.tag_variant({"date": "2026-12-18", "weight": 40, "reps": "10"}, None, "dumbbell"),
        progression.tag_variant({"date": "2026-12-15", "weight": 45, "reps": "10"}, "barbell", "dumbbell")]}
    with patch.object(weights.db, "get_exercise_history_bulk", return_value=rows):
        w = weights.load_weights(["Hammer Curl"])["Hammer Curl"]
    assert w["variant"] == "dumbbell"
    assert [(e["variant"], e["counts"], e["in_curve"]) for e in w["history"]] == [
        ("dumbbell", True, True), ("cable_single", True, False), (None, False, False),
        ("dumbbell", False, False)]          # décembre, type copié ignoré : haltères avant le 17 → hors calcul


def test_catalogue_card_reads_default_variant_only_but_lists_every_log():
    """Fiche du Catalogue (GET /api/exercises/<id>) : haltères et câble le même jour."""
    from catalogue_view import build_detail, build_history_detail
    row = {"id": "x", "name": "Hammer Curl", "weight_type": "dumbbell", "tracking_type": "reps"}
    logs = [{"exercise_id": "x", "date": "2026-12-18", "weight": w, "reps": "10", "weight_type": t,
             "sets_json": [{"weight": w, "reps": "10"}]} for w, t in ((50, "dumbbell"), (100, "cable_single"))]
    d = build_detail("Hammer Curl", row, [], logs, [], {"Hammer Curl": row})
    assert d["performance"]["best"] == d["performance"]["current"] == 66.7
    assert [p["value"] for p in d["progression"]] == [66.7]
    assert [s["variant"] for s in d["last_sessions"]] == ["dumbbell", "cable_single"]
    assert [h["in_curve"] for h in build_history_detail(row, [], logs)] == [True, False]
