"""Récap de séance serveur (api/session_recap.py + GET /api/session_recap)."""
from unittest.mock import patch

import session_recap as engine
from conftest import BaseRouteTest

D = "2026-12-12"


def _sets(w, *reps, rir=None):
    return [{"weight": w, "reps": str(r), **({"rir": rir} if rir is not None else {})} for r in reps]


def _tagged(logs, histories):
    """Lot 2 : par défaut, exercice « barbell » au catalogue (D < 2026-12-17 → variante du catalogue)."""
    logs = [{"catalogue_weight_type": "barbell", **l} for l in logs]
    histories = {n: [{"variant": "barbell", "counts": True, "in_curve": True, **h} for h in hs]
                 for n, hs in (histories or {}).items()}
    return logs, histories


def _build(logs, histories=None, past=None, past_logs=None, schemes=None, sessions=None):
    logs, histories = _tagged(logs, histories)
    return engine.build(date=D, session_name="Push B", display_name="Push B",
                        sessions=sessions or [{"id": "s", "duration_min": 64, "rpe": 8}],
                        logs=logs, tracking={}, schemes=schemes or {}, histories=histories,
                        past_sessions=past or [], past_logs=past_logs or {})


class TestExerciseTitle:
    def test_heavier_load_titles_on_load_reps_drop_secondary(self):
        r = _build([{"exercise_name": "Bench", "sets_json": _sets(130, 8, 8, 8)}],
                   histories={"Bench": [{"date": "2026-12-05", "sets": _sets(110, 12, 12, 12)}]},
                   schemes={"Bench": "3x8-12"})
        ex = r["exercises"][0]
        assert ex["title"] == "+20 lb"
        assert ex["subtitle"] == "12 → 8 reps, bas de ta fourchette : normal après une hausse"
        assert ex["trend"] == "up" and not ex["regression"]
        assert "régression" not in (ex["subtitle"] or "") and "baisse" not in (ex["subtitle"] or "")

    def test_heavier_load_below_range_says_it_without_regression(self):
        r = _build([{"exercise_name": "Bench", "sets_json": _sets(150, 6, 5)}],
                   histories={"Bench": [{"date": "2026-12-05", "sets": _sets(140, 8, 8)}]},
                   schemes={"Bench": "3x8-12"})
        ex = r["exercises"][0]
        assert ex["title"] == "+10 lb"
        assert ex["subtitle"].startswith("8 → 6 reps, sous ta fourchette (8-12)")
        assert not ex["regression"] and ex["trend"] != "down"

    def test_same_load_one_rep_less_above_95_pct_is_not_red(self):
        r = _build([{"exercise_name": "Row", "sets_json": _sets(100, 10, 10, 9)}],
                   histories={"Row": [{"date": "2026-12-05", "sets": _sets(100, 10, 10, 10)}]})
        ex = r["exercises"][0]
        assert ex["title"] == "−1 rep"
        assert ex["trend"] == "stable" and not ex["regression"]

    def test_regression_only_from_e1rm_regression(self):
        r = _build([{"exercise_name": "Row", "sets_json": _sets(80, 8)}],
                   histories={"Row": [{"date": "2026-12-05", "sets": _sets(100, 10)}]})
        ex = r["exercises"][0]
        assert ex["regression"] and ex["trend"] == "down"
        assert "Garde 80 lbs" in ex["subtitle"]

    def test_comeback_after_7_months_never_regression(self):
        r = engine.build(date="2026-12-11", session_name="Push B", display_name="Push B",
                         sessions=[{"id": "s", "duration_min": 64, "rpe": 7}],
                         logs=[{"exercise_name": "Hack Squat", "sets_json": _sets(360, 10, 10),
                                "catalogue_weight_type": "machine"}],
                         tracking={}, schemes={}, past_sessions=[], past_logs={},
                         histories={"Hack Squat": [{"date": "2026-05-17", "sets": _sets(450, 9, 9),
                                                    "variant": "machine", "counts": True},
                                                   {"date": "2026-05-08", "sets": _sets(450, 8, 8, 8),
                                                    "variant": "machine", "counts": True}]})
        ex = r["exercises"][0]
        assert ex["title"] == "Reprise après 7 mois"
        assert not ex["regression"] and ex["trend"] == "stable" and ex["subtitle"] is None

    def test_other_variant_never_compared(self):
        # Lot 2 : deux variantes ne se comparent jamais ; un log NULL (≥ 2026-12-17) est hors calcul.
        def run(prev_variant, log_wt="dumbbell", date="2026-12-18"):
            return engine.build(date=date, session_name="Push B", display_name="Push B",
                                sessions=[{"id": "s", "duration_min": 50, "rpe": 7}],
                                logs=[{"exercise_name": "Curl", "sets_json": _sets(30, 8, 8),
                                       "weight_type": log_wt, "catalogue_weight_type": "dumbbell"}],
                                tracking={}, schemes={}, past_sessions=[], past_logs={},
                                histories={"Curl": [{"date": "2026-12-17", "sets": _sets(60, 8, 8),
                                                     "variant": prev_variant, "counts": True}]})["exercises"][0]
        assert run("dumbbell")["regression"] is True           # même variante : comparée
        other = run("cable_single")
        assert other["regression"] is False and other["record"] is None and other["last_date"] is None
        null = run("dumbbell", log_wt=None)                     # log du jour sans équipement : visible
        assert null["sets"] and null["e1rm"] is None and null["regression"] is False

    def test_hammer_curl_dumbbell_and_cable_same_day_one_line(self):
        # Deux variantes le même jour : une ligne (l'app l'identifie par son nom), toutes les séries
        # affichées et au volume ; comparaison sur la variante du catalogue seulement.
        r = engine.build(date="2026-12-18", session_name="Pull", display_name="Pull",
                         sessions=[{"id": "s", "duration_min": 50, "rpe": 7}],
                         logs=[{"exercise_name": "Hammer Curl", "sets_json": _sets(50, 10),
                                "weight_type": "dumbbell", "catalogue_weight_type": "dumbbell"},
                               {"exercise_name": "Hammer Curl", "sets_json": _sets(100, 10),
                                "weight_type": "cable_single", "catalogue_weight_type": "dumbbell"}],
                         tracking={}, schemes={}, past_sessions=[], past_logs={},
                         histories={"Hammer Curl": [
                             {"date": "2026-12-17", "sets": _sets(50, 10), "variant": "dumbbell", "counts": True},
                             {"date": "2026-12-17", "sets": _sets(120, 10), "variant": "cable_single", "counts": True}]})
        assert len(r["exercises"]) == 1
        ex = r["exercises"][0]
        assert len(ex["sets"]) == 2
        assert ex["best_set"] == {"weight": 50.0, "reps": 10}      # pas le câble à 100
        assert ex["regression"] is False
        assert ex["previous_e1rm"] == ex["e1rm"]                     # comparé aux 50 lb d'haltères, pas au câble

    def test_curve_is_chronological_e1rm_today_last(self):
        r = _build([{"exercise_name": "Row", "sets_json": _sets(100, 10)}],
                   histories={"Row": [{"date": "2026-12-05", "sets": _sets(95, 10)},
                                      {"date": "2026-11-28", "sets": _sets(90, 10)}]})
        curve = r["exercises"][0]["curve"]
        assert len(curve) == 3 and curve == sorted(curve) and curve[-1] == r["exercises"][0]["e1rm"]


class TestMixedEquipment:
    """Lot 3.3 : séries regroupées par équipement, aucune comparaison entre équipements."""
    DAY = "2026-12-18"

    def _run(self, past_logs=None, logs=None):
        logs = logs or [{"exercise_name": "Hammer Curl", "sets_json": _sets(50, 10), "weight_type": "dumbbell",
                         "catalogue_weight_type": "dumbbell"},
                        {"exercise_name": "Hammer Curl", "sets_json": _sets(100, 10, 9), "weight_type": "cable_single",
                         "catalogue_weight_type": "dumbbell"}]
        past = [{"id": "p", "date": "2026-12-17", "duration_min": 50, "rpe": 7}] if past_logs else []
        return engine.build(date=self.DAY, session_name="Pull", display_name="Pull",
                            sessions=[{"id": "s", "duration_min": 50, "rpe": 7}], logs=logs, tracking={}, schemes={},
                            histories={}, past_sessions=past, past_logs={"p": past_logs or []})

    def test_sets_grouped_by_equipment(self):
        ex = self._run()["exercises"][0]
        assert [(g["equipment"], [(s["weight"], s["reps"]) for s in g["sets"]]) for g in ex["equipment_groups"]] == [
            ("Haltères", [(50.0, 10)]), ("Câble", [(100.0, 10), (100.0, 9)])]
        assert ex["compared_equipment"] == "Haltères"

    def test_log_without_equipment_says_so_after_rule_only(self):
        null = [{"exercise_name": "Curl", "sets_json": _sets(30, 8), "weight_type": None, "catalogue_weight_type": "dumbbell"}]
        assert self._run(logs=null)["exercises"][0]["equipment_groups"][0]["equipment"] == "Équipement inconnu"
        old = _build([{"exercise_name": "Row", "sets_json": _sets(100, 10)}])["exercises"][0]
        assert old["equipment_groups"][0]["equipment"] is None      # ancien log : rien d'affirmé

    def test_session_volume_and_sets_never_cross_equipment(self):
        def past(wt, w):
            return [{"exercise": "Hammer Curl", "sets": _sets(w, 10), "weight_type": wt, "catalogue_weight_type": "dumbbell"}]
        same = self._run(past("dumbbell", 50))
        assert same["volume_delta_pct"] == 0 and same["volume_delta_on_common_exercises"] is True
        assert [r for r in same["comparison"]["rows"] if r["kind"] == "sets"] == [{"kind": "sets", "previous": 1, "today": 1}]
        other = self._run(past("barbell", 80))
        assert other["volume_delta_pct"] is None
        assert not [r for r in other["comparison"]["rows"] if r["kind"] in ("volume", "sets")]
        assert other["verdict"] is None      # rien de comparable : ni « Première », ni « Ta meilleure »


class TestFormats:
    def test_carry_distances_from_reps_csv(self):
        assert engine.parse_sets({"weight": 225, "reps": "40,30"}, "carry") == [
            {"weight": 225.0, "reps": 0, "rir": None, "distance": 40},
            {"weight": 225.0, "reps": 0, "rir": None, "distance": 30}]

    def test_unilateral_timed_sides_when_stored(self):
        sides = engine.parse_sets({"sets_json": [{"reps": "40", "weight": 0, "left": {"time": 20},
                                                  "right": {"time": 20}}]}, "time")
        assert sides == [{"weight": 0.0, "reps": 40, "rir": None, "left": 20, "right": 20}]
        old = engine.parse_sets({"sets_json": [{"reps": "30", "weight": 0}]}, "time")
        assert "left" not in old[0], "ancienne séance sans côtés : inchangée"

    def test_weight_record_carries_gain(self):
        rec = engine.record("Bench", _sets_parsed(205, 5), [("2026-12-05", _sets_parsed(195, 8))])
        assert rec["kind"] == "weight" and rec["gain_lbs"] == 10


def _sets_parsed(w, *reps):
    return [{"weight": float(w), "reps": r, "rir": None} for r in reps]


class TestTwoPartSession:
    def test_resumed_exercise_keeps_all_sets(self):
        # Partie 1 : 3 séries ; partie 2 (reprise) : 2 de plus → un seul log, 5 séries.
        r = _build([{"exercise_name": "Bench", "sets_json": _sets(185, 8, 8, 8) + _sets(185, 6, 6)}])
        assert r["exercises"][0]["set_count"] == 5
        assert r["set_count"] == 5
        assert r["volume"] == 185 * 36

    def test_verdict_on_total_of_two_parts(self):
        past = [{"id": "p1", "date": "2026-12-05", "duration_min": 60, "rpe": 8}]
        past_logs = {"p1": [{"exercise": "Bench", "sets": _sets(185, 8, 8, 8), "catalogue_weight_type": "barbell"},
                            {"exercise": "Dips", "sets": _sets(0, 10)}]}
        # Partie 1 seule (Bench 3×8) = identique ; + partie 2 (Bench 2 séries de plus) → plus lourde.
        r = _build([{"exercise_name": "Bench", "sets_json": _sets(185, 8, 8, 8, 6, 6)}],
                   past=past, past_logs=past_logs,
                   sessions=[{"id": "s", "duration_min": 64, "rpe": 9}])
        assert r["verdict"]["kind"] == "best"
        assert r["verdict"]["title"] == "Ta meilleure Push B"
        assert r["duration_min"] == 64 and r["rpe"] == 9
        assert r["volume_delta_pct"] > 0
        assert r["comparison"]["previous_date"] == "2026-12-05"


class TestRoute(BaseRouteTest):
    def test_route_reads_one_session_row_with_cumulated_logs(self):
        session = {"id": "s1", "date": D, "session_type": "morning", "session_name": "Vendredi Push B",
                   "duration_min": 64.0, "rpe": 8.5}
        logs = [{"exercise_name": "Bench", "weight": 185, "reps": "8,8,8,6,6",
                 "sets_json": _sets(185, 8, 8, 8, 6, 6)}]
        with patch("db.get_today_sessions_all", return_value=[session]), \
             patch("db.get_exercise_logs_for_session_with_names", return_value=logs), \
             patch("db.get_exercises_info_bulk", return_value={"Bench": {"tracking_type": "reps"}}), \
             patch("db.get_previous_sessions_by_name", return_value=[]), \
             patch("db.get_exercise_history_bulk", return_value={}), \
             patch("deload.active_program_session_schemes", return_value={}):
            r = self.get(f"/api/session_recap?date={D}")
        self.assertEqual(200, r.status_code)
        body = self.json(r)
        self.assertEqual("Push B", body["session_name"])
        self.assertEqual(5, body["exercises"][0]["set_count"])
        self.assertEqual(64.0, body["duration_min"])
        self.assertEqual("first", body["verdict"]["kind"])

    def test_no_session_is_explicit_404(self):
        with patch("db.get_today_sessions_all", return_value=[]):
            r = self.get(f"/api/session_recap?date={D}")
        self.assertEqual(404, r.status_code)
        self.assertEqual("no_session", self.json(r)["error"])
