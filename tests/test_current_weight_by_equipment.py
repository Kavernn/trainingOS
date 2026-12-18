"""Lot 3.1 : « poids actuel » = dernier log du MÊME exercice ET du même équipement.
Aucun log comparable pour cet équipement → aucun pré-remplissage, jamais le poids d'un autre."""
from unittest.mock import patch

import progression
import smart_progression
import weights
from conftest import BaseRouteTest
from deload import calculer_poids_deload


def _row(day, w, wt, catalogue="dumbbell", reps="10"):
    return progression.tag_variant({"date": day, "weight": w, "reps": reps, "sets": [{"weight": w, "reps": reps}]},
                                   wt, catalogue)


def _load(*rows):
    with patch.object(weights.db, "get_exercise_history_bulk", return_value={"Hammer Curl": list(rows)}):
        return weights.load_weights(["Hammer Curl"])["Hammer Curl"]


def test_current_weight_is_per_equipment():
    w = _load(_row("2026-12-19", 100, "cable_single", reps="12"), _row("2026-12-18", 50, "dumbbell"))
    assert (w["current_weight"], w["last_reps"]) == (50, "10")                 # équipement du catalogue
    by = w["by_equipment"]
    assert {k: (v["current_weight"], v["last_reps"]) for k, v in by.items()} == {
        "cable_single": (100, "12"), "dumbbell": (50, "10")}
    assert [e["weight"] for e in by["dumbbell"]["history"]] == [50]
    assert len(w["history"]) == 2                                              # historique affiché intact


def test_no_log_for_the_default_equipment_means_no_prefill():
    w = _load(_row("2026-12-18", 100, "cable_single"))
    assert (w["current_weight"], w["last_reps"]) == (0, "")
    assert "dumbbell" not in w["by_equipment"]


def test_out_of_calculation_logs_never_prefill():
    # Sans équipement, ou haltères d'avant le 2026-12-17 (règle du lot 2 : total non comparable).
    w = _load(_row("2026-12-18", 60, None), _row("2026-12-15", 45, None))
    assert (w["current_weight"], w["by_equipment"]) == (0, {})


def test_set_current_weight_touches_one_equipment_only():
    w = _load(_row("2026-12-19", 100, "cable_single"), _row("2026-12-18", 50, "dumbbell"))
    out = weights.set_current_weight(w, 55, "dumbbell")
    assert (out["current_weight"], out["by_equipment"]["dumbbell"]["current_weight"],
            out["by_equipment"]["cable_single"]["current_weight"]) == (55, 55, 100)
    assert w["by_equipment"]["dumbbell"]["current_weight"] == 50               # original intact


def test_session_suggestion_ignores_the_other_equipment():
    hist = [_row("2026-12-20", 100, "cable_single"), _row("2026-12-19", 50, "dumbbell"),
            _row("2026-12-18", 50, "dumbbell")]
    s = smart_progression.generate_exercise_suggestions_bulk(
        ["Hammer Curl"], {"Hammer Curl": {"history": hist}},
        {"Hammer Curl": {"load_profile": "isolation", "type": "dumbbell"}}, {"Hammer Curl": "1x8-10"})
    assert s["Hammer Curl"]["current_weight"] == 50


def test_deload_still_announces_sets_when_weight_is_unknown():
    out = calculer_poids_deload({"Hammer Curl": {"current_weight": 0, "history": [{"date": "2026-12-01"}]}},
                                ["Hammer Curl"], "peripheral", session_schemes={"Lundi": {"Hammer Curl": "4x8-10"}})
    assert out["Hammer Curl"]["poids_deload"] is None
    assert out["Hammer Curl"]["sets_by_session"]["Lundi"]["sets_deload"] == 2


class TestStoredReference(BaseRouteTest):
    """exercises.current_weight = référence de l'équipement du catalogue seulement."""

    def _log(self, *sets):
        body = {"exercise": "Bench Press", "weight": sets[0][1], "reps": ",".join("8" for _ in sets),
                "force": True, "equipment_type": sets[-1][0],
                "sets": [{"weight": w, "reps": "8", "weight_type": wt} for wt, w in sets]}
        with patch("db.upsert_exercise_log_direct", return_value=True), \
             patch("db.get_exercise_by_name", return_value={"tracking_type": "reps", "weight_type": "dumbbell"}), \
             patch("db.update_exercise_current_weight") as update, patch("db.upsert_exercise_pr"), \
             patch("db.recompute_exercise_pr"):
            self.assertEqual(self.post("/api/log", body).status_code, 200)
        return update

    def test_other_equipment_never_overwrites_reference(self):
        self._log(("cable_single", 100)).assert_not_called()

    def test_default_equipment_updates_reference(self):
        self._log(("dumbbell", 50)).assert_called_once()

    def test_mixed_card_stores_the_default_equipment_weight(self):
        self.assertEqual(self._log(("cable_single", 100), ("dumbbell", 50)).call_args.args, ("Bench Press", 50.0))
