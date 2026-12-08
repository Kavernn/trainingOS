"""Focused catch-up tests; type de journée = type de séance (migration 120) + canonical date planning.
Run: .venv/bin/python tests/test_nutrition_catchup_targets.py
"""
import copy
import sys
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "api"))

from flask import Flask
import nutrition
import tdee
import energy
from routes.nutrition_entries import nutrition_bp


# Baseline adaptive target : 8 jours de TDEE=2600 → compute_target_calories = 2600 (goal=maintain, _GOAL_ADJ=0).
_ADAPTIVE_HISTORY = [{"tdee": 2600} for _ in range(8)]
_ADAPTIVE_CAL = 2600.0


class CatchupTargetsTests(unittest.TestCase):
    def setUp(self):
        self.settings = {
            "limite_calories": 2400, "objectif_proteines": 180, "lipides": 75,
            "day_type_targets": {
                kind: {"calories": cal, "glucides": carbs}
                for kind, cal, carbs in [("heavy", 2800, 330), ("moderate", 2500, 270),
                                          ("light", 2250, 210), ("rest", 2000, 160)]
            },
        }
        self.db = MagicMock()
        self.db.get_nutrition_settings.side_effect = lambda: copy.deepcopy(self.settings)
        self.db.get_profile.return_value = {"goal": "maintain"}  # pour tdee._GOAL_ADJ
        self.db.get_active_program_id.return_value = "active"
        # Type choisi dans l'éditeur (session_type), jamais deviné par le nom.
        self.db.get_full_program.return_value = {"Lower B": {"session_type": "heavy"},
                                                 "Upper A": {"session_type": "light"},
                                                 "Conditioning": {"session_type": "moderate"},
                                                 "Mobilité": {"session_type": "recovery"}}
        self.db.get_relational_week_schedule.return_value = {
            "Dim": "Lower B", "Lun": "Repos", "Mar": "Upper A", "Mer": "Conditioning"}
        self.db.get_evening_week_schedule.return_value = {}
        self.db.get_planning_changes.return_value = {}
        self.db.get_workout_session_by_type.return_value = None
        # Estimation antérieure du jour : la ré-estimer ne demande pas replace (lot 6b).
        self.db.get_nutrition_entries.return_value = [
            {"calories": 400, "proteines": 25, "source": "estimated_percent"}]
        self.db.delete_nutrition_entries_for_date.return_value = True
        self.db.insert_nutrition_entry.side_effect = lambda entry: entry
        self.addCleanup(patch.stopall)
        patch.dict(sys.modules, {"db": self.db}).start()
        patch.object(nutrition, "db", self.db).start()
        patch.object(tdee, "db", self.db).start()
        patch.object(nutrition, "_today_mtl", return_value="2026-09-28").start()
        patch("planner.get_today_date", return_value="2026-09-28").start()
        # Cible calories adaptative baseline — override via self.energy_history_mock dans les tests.
        self.energy_history_mock = patch.object(
            energy, "compute_energy_history", return_value=_ADAPTIVE_HISTORY
        ).start()
        app = Flask(__name__)
        app.register_blueprint(nutrition_bp)
        self.client = app.test_client()

    # ── Classifier (day_type) ─────────────────────────────────────────────────

    def test_four_day_types_resolve_through_active_program_planning(self):
        for date, kind in [("2026-09-27", "heavy"), ("2026-09-28", "rest"),
                           ("2026-09-29", "light"), ("2026-09-30", "moderate")]:
            with self.subTest(date=date):
                target = nutrition.resolve_daily_target(date)
                self.assertEqual((target["date"], target["day_type"]), (date, kind))
                self.assertEqual(target["calories"], _ADAPTIVE_CAL)
                self.assertEqual(target["proteines"], 180)
        self.db.get_full_program.assert_called_with(program_id="active")

    def test_yesterday_heavy_today_rest_and_existing_entries_unchanged(self):
        response = self.client.get("/api/nutrition?date=2026-09-27&include_target=true")
        self.assertEqual(response.status_code, 200)
        data = response.get_json()
        self.assertEqual(data["target"]["day_type"], "heavy")
        self.assertEqual(data["target"]["calories"], _ADAPTIVE_CAL)
        # Phase B2.3 : glucides/lipides retirés du payload target.
        self.assertNotIn("glucides", data["target"])
        self.assertNotIn("lipides", data["target"])
        self.assertEqual((data["calories"], data["proteines"], data["entries_count"]), (400, 25, 1))
        self.db.get_workout_session_by_type.assert_called_with("2026-09-27", "morning")
        self.db.delete_nutrition_entries_for_date.assert_not_called()

    def test_logged_name_with_weekday_still_belongs_to_renamed_program(self):
        # Lot 2 : séance loggée « Mercredi Conditioning », programme renommé « Conditioning ».
        self.db.get_workout_session_by_type.return_value = {"session_name": "Conditioning"}
        expected = nutrition.resolve_daily_target("2026-09-27")["day_type"]
        self.db.get_workout_session_by_type.return_value = {"session_name": "Mercredi Conditioning"}
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], expected)
        self.assertNotEqual(expected, "rest")

    def test_actual_historical_session_precedes_current_schedule(self):
        self.db.get_workout_session_by_type.return_value = {"session_name": "Upper A"}
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], "light")

    def test_type_comes_from_session_type_not_name(self):
        # Même nom « Lower B » : le type choisi fait foi (plus aucune règle par mot-clé).
        self.db.get_full_program.return_value["Lower B"]["session_type"] = "light"
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], "light")

    def test_recovery_session_is_rest_day(self):
        self.db.get_relational_week_schedule.return_value = {"Dim": "Mobilité"}
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], "rest")

    def test_bonus_outside_program_takes_planned_type_else_moderate_never_rest(self):
        self.db.get_workout_session_by_type.return_value = {"session_name": "Bonus"}
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], "heavy")     # Dim : Lower B
        self.assertEqual(nutrition.resolve_daily_target("2026-09-28")["day_type"], "moderate")  # Lun : Repos
        self.db.get_relational_week_schedule.return_value = {"Dim": "Mobilité"}
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], "moderate")  # jour récup

    def test_evening_only_day_uses_evening_session(self):
        self.db.get_evening_week_schedule.return_value = {"Lun": "Upper A"}
        self.assertEqual(nutrition.resolve_daily_target("2026-09-28")["day_type"], "light")

    def test_foreign_inactive_program_session_does_not_classify_heavy(self):
        self.db.get_relational_week_schedule.return_value = {"Dim": "Lower inactive"}
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], "rest")

    def test_date_scoped_override(self):
        # Changement daté (planning_changes) : ne vaut que pour SA date.
        self.db.get_planning_changes.side_effect = lambda start, end, program_id=None: (
            {"2026-09-27": {"morning": "Upper A"}} if start <= "2026-09-27" <= end else {})
        self.assertEqual(nutrition.resolve_daily_target("2026-09-27")["day_type"], "light")
        self.assertEqual(nutrition.resolve_daily_target("2026-09-28")["day_type"], "rest")

    # ── Erreurs explicites, pas de fallback ───────────────────────────────────

    def test_invalid_explicit_date_never_uses_today(self):
        response = self.client.get("/api/nutrition?date=invalid&include_target=true")
        self.assertEqual(response.status_code, 422)
        self.db.get_nutrition_entries.assert_not_called()

    def test_missing_protein_never_supplies_180(self):
        self.settings.pop("objectif_proteines")
        with self.assertRaises(ValueError):
            nutrition.resolve_daily_target("2026-09-27")

    def test_program_failure_does_not_fall_back_to_moderate(self):
        self.db.get_full_program.return_value = None
        with self.assertRaises(ValueError):
            nutrition.resolve_daily_target("2026-09-27")

    def test_insufficient_tdee_history_raises_explicit_error(self):
        """<7j d'historique TDEE → ValueError dédiée, pas de fallback silencieux."""
        self.energy_history_mock.return_value = []
        with self.assertRaisesRegex(ValueError, "Historique TDEE insuffisant"):
            nutrition.resolve_daily_target("2026-09-27")
        # Côté route: le except Exception renvoie target=None + target_error.
        data = self.client.get("/api/nutrition?date=2026-09-27&include_target=true").get_json()
        self.assertIsNone(data["target"])
        self.assertTrue(data["target_error"])
        # Legacy replace_day_with_estimate: ValueError remonte, aucune suppression.
        with self.assertRaises(ValueError):
            nutrition.replace_day_with_estimate(100, 100)
        self.db.delete_nutrition_entries_for_date.assert_not_called()

    # ── Adaptative : fenêtre respecte la date ──────────────────────────────────

    def test_adaptive_calories_date_window_respected(self):
        """compute_target_calories(J-2) ≠ compute_target_calories(J-1) quand TDEE diffèrent.
        Preuve que `end_date` est effectivement forwardé jusqu'à compute_energy_history."""
        def history_by_end_date(days, end_date=None):
            tdees = {"2026-09-27": [2500] * 8, "2026-09-26": [2800] * 8}.get(end_date, [0] * 8)
            return [{"tdee": t} for t in tdees]

        self.energy_history_mock.side_effect = history_by_end_date
        cal_j1 = tdee.compute_target_calories("2026-09-27")
        cal_j2 = tdee.compute_target_calories("2026-09-26")
        self.assertEqual(cal_j1, 2500)
        self.assertEqual(cal_j2, 2800)
        self.assertNotEqual(cal_j1, cal_j2)

    # ── Estimations rétroactives ──────────────────────────────────────────────

    def test_slider_math_and_legacy_yesterday_resolution(self):
        # 2600 * 0.75 = 1950 ; 180 * 0.80 = 144
        result = nutrition.replace_day_with_estimate(75, 80)
        self.assertEqual((result["date"], result["calories"], result["proteines"]), ("2026-09-27", 1950, 144))
        self.db.delete_nutrition_entries_for_date.assert_called_once_with("2026-09-27")

    def test_confirmation_persists_snapshot_even_if_settings_change(self):
        # Snapshot explicite — ne passe pas par resolve_daily_target / compute_target_calories.
        self.settings["day_type_targets"]["heavy"]["calories"] = 3100
        with patch.dict(sys.modules, {"readiness": MagicMock(), "routes.daily_brief": MagicMock()}):
            response = self.client.post("/api/nutrition/estimate_yesterday", json={
                "date": "2026-09-20", "pct_calories": 75, "pct_proteines": 80,
                "calories": 2100, "proteines": 144,
            })
        self.assertEqual(response.status_code, 200)
        data = response.get_json()
        self.assertEqual((data["date"], data["calories"], data["proteines"]), ("2026-09-20", 2100, 144))
        self.db.delete_nutrition_entries_for_date.assert_called_once_with("2026-09-20")
        entry = self.db.insert_nutrition_entry.call_args.args[0]
        self.assertEqual((entry["calories"], entry["proteines"]), (2100, 144))
        self.assertEqual((entry["glucides"], entry["lipides"]), (0, 0))

    def test_invalid_confirmation_never_deletes_entries(self):
        for kwargs in [{"date": "2026-09-28"}, {"date": "2026-09-27", "calories": float("nan"), "proteines": 144},
                       {"date": "2026-09-27", "calories": 2100}, {"calories": 2100, "proteines": 144}]:
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                nutrition.replace_day_with_estimate(75, 80, **kwargs)
        self.db.delete_nutrition_entries_for_date.assert_not_called()

    # ── Traçabilité pct déclaré + cible historique (migration 098) ────────────

    def test_estimate_writes_pct_declared_and_target_snapshots(self):
        """Estimation implicite : stocke pct en ratio 0-1 + snapshots cibles.
        Scale 0-100 → 0-1 convertie côté backend uniquement (contrat API inchangé)."""
        nutrition.replace_day_with_estimate(75, 80)
        entry = self.db.insert_nutrition_entry.call_args.args[0]
        self.assertAlmostEqual(entry["pct_calories_declared"],  0.75)
        self.assertAlmostEqual(entry["pct_proteines_declared"], 0.80)
        self.assertEqual(entry["target_calories_snapshot"],  2600)
        self.assertEqual(entry["target_proteines_snapshot"], 180)

    def test_slider_max_200_percent_within_check_bounds(self):
        """200 % slider → ratio 2.0, dans la plage CHECK [0, 2.0] (migration 099)."""
        nutrition.replace_day_with_estimate(200, 200)
        entry = self.db.insert_nutrition_entry.call_args.args[0]
        self.assertEqual(entry["pct_calories_declared"],  2.0)
        self.assertEqual(entry["pct_proteines_declared"], 2.0)

    def test_api_contract_unchanged_despite_internal_ratio_and_snapshots(self):
        """Le payload (pct 0-100) et la réponse HTTP ne changent pas malgré
        la conversion interne 0-1 et l'ajout des snapshots."""
        with patch.dict(sys.modules, {"readiness": MagicMock(), "routes.daily_brief": MagicMock()}):
            response = self.client.post("/api/nutrition/estimate_yesterday", json={
                "pct_calories": 75, "pct_proteines": 80,
            })
        self.assertEqual(response.status_code, 200)
        data = response.get_json()
        self.assertEqual(data["calories"],  1950)
        self.assertEqual(data["proteines"], 144)
        self.assertNotIn("pct_calories_declared",    data)
        self.assertNotIn("target_calories_snapshot", data)

    def test_explicit_estimate_stores_pct_but_null_target_snapshots(self):
        """Mode explicite : pct déclaré stocké (slider connu), snapshots cibles
        NULL (client fournit cal/prot directs, cible non résolue ici)."""
        with patch.dict(sys.modules, {"readiness": MagicMock(), "routes.daily_brief": MagicMock()}):
            self.client.post("/api/nutrition/estimate_yesterday", json={
                "date": "2026-09-20", "pct_calories": 75, "pct_proteines": 80,
                "calories": 2100, "proteines": 144,
            })
        entry = self.db.insert_nutrition_entry.call_args.args[0]
        self.assertAlmostEqual(entry["pct_calories_declared"],  0.75)
        self.assertAlmostEqual(entry["pct_proteines_declared"], 0.80)
        self.assertNotIn("target_calories_snapshot",  entry)
        self.assertNotIn("target_proteines_snapshot", entry)

    # ── Lot 6b : repas réels protégés, forçage « réel » ───────────────────────

    def _post(self, **extra):
        with patch.dict(sys.modules, {"readiness": MagicMock(), "routes.daily_brief": MagicMock()}):
            return self.client.post("/api/nutrition/estimate_yesterday", json={
                "date": "2026-09-20", "pct_calories": 75, "pct_proteines": 80,
                "calories": 2100, "proteines": 144, **extra})

    def test_real_meals_refused_without_replace_nothing_deleted(self):
        for source in ("manual", "scan", None):
            with self.subTest(source=source):
                self.db.reset_mock()
                self.db.get_nutrition_entries.return_value = [
                    {"calories": 400, "source": source}, {"calories": 300, "source": "manual"}]
                r = self._post()
                self.assertEqual(r.status_code, 409)
                self.assertEqual(r.get_json(), {"code": "real_meals_exist", "count": 2,
                                                "error": "Ce jour a déjà 2 repas saisis"})
                self.db.delete_nutrition_entries_for_date.assert_not_called()
                self.db.insert_nutrition_entry.assert_not_called()
        self.db.get_nutrition_entries.return_value = [{"calories": 400, "source": "manual"}]
        self.assertEqual(self._post().get_json()["error"], "Ce jour a déjà 1 repas saisi")

    def test_replace_true_overwrites_real_meals(self):
        self.db.get_nutrition_entries.return_value = [{"calories": 400, "source": "manual"}]
        self.assertEqual(self._post(replace=True).status_code, 200)
        self.db.delete_nutrition_entries_for_date.assert_called_once_with("2026-09-20")
        self.db.insert_nutrition_entry.assert_called_once()

    def test_meals_read_failure_never_deletes(self):
        self.db.get_nutrition_entries.side_effect = RuntimeError("base indisponible")
        with self.assertRaises(RuntimeError):
            nutrition.replace_day_with_estimate(75, 80, date="2026-09-20", calories=2100, proteines=144)
        self.db.get_nutrition_entries.assert_called_with("2026-09-20", strict=True)
        self.db.delete_nutrition_entries_for_date.assert_not_called()

    def test_real_flag_sets_forced_real_only_when_true(self):
        self._post(real=True)
        self.assertIs(self.db.insert_nutrition_entry.call_args.args[0]["forced_real"], True)
        self.db.reset_mock()
        self._post()
        self.assertNotIn("forced_real", self.db.insert_nutrition_entry.call_args.args[0])

    def test_non_boolean_flags_rejected_before_any_write(self):
        for extra in ({"real": "true"}, {"replace": 1}):
            with self.subTest(extra=extra):
                self.db.reset_mock()
                self.assertEqual(self._post(**extra).status_code, 422)
                self.db.delete_nutrition_entries_for_date.assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
