"""RPE d'un log (workout_logging) : la mise à jour d'un log existant sans RPE envoyé garde le RPE en
base ; le RPE de la séance précédente ne sert qu'à un NOUVEAU log."""
from unittest.mock import patch
from conftest import BaseRouteTest

_PREV = {"Bench Press": {"current_weight": 185, "history": [
    {"date": "2026-12-01", "weight": 185, "reps": "8,8,8", "rpe": 9.5, "1rm": 234.3}]}}


class TestLogRpeUpdate(BaseRouteTest):
    def _log(self, existing_sets):
        with patch("weights.load_weights", return_value=_PREV), \
             patch("db.get_exercise_by_name", return_value={"tracking_type": "reps"}), \
             patch("db.get_exercise_log_sets_json", return_value=existing_sets), \
             patch("db.upsert_exercise_log_direct", return_value=True) as save, \
             patch("db.update_exercise_current_weight"), patch("db.upsert_exercise_pr"), \
             patch("db.recompute_exercise_pr"):
            r = self.post("/api/log", dict(exercise="Bench Press", weight=185, reps="8,8,8,6",
                                           sets=[dict(weight=185, reps=r) for r in ("8", "8", "8", "6")],
                                           force=True))
            self.assertEqual(200, r.status_code, self.json(r))
            return save.call_args.kwargs["rpe"]

    def test_update_existing_log_keeps_db_rpe(self):
        # Log du jour déjà en base (reprise) : rpe=None → la colonne n'est pas réécrite.
        self.assertIsNone(self._log(existing_sets=[{"weight": 185, "reps": "8"}]))

    def test_new_log_takes_previous_session_rpe(self):
        self.assertEqual(9.5, self._log(existing_sets=None))

    def test_sent_rpe_always_written(self):
        with patch("weights.load_weights", return_value=_PREV), \
             patch("db.get_exercise_by_name", return_value={"tracking_type": "reps"}), \
             patch("db.get_exercise_log_sets_json", return_value=[{"weight": 185, "reps": "8"}]), \
             patch("db.upsert_exercise_log_direct", return_value=True) as save, \
             patch("db.update_exercise_current_weight"), patch("db.upsert_exercise_pr"), \
             patch("db.recompute_exercise_pr"):
            self.post("/api/log", dict(exercise="Bench Press", weight=185, reps="8", rpe=7,
                                       sets=[dict(weight=185, reps="8")], force=True))
            self.assertEqual(7.0, save.call_args.kwargs["rpe"])
