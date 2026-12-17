"""Régression = définition unique (décision Vince 2026-12-13) : meilleur e1RM de la séance
< 95 % du meilleur e1RM des 4 séances précédentes du même exercice, dans les 60 derniers jours. La force se juge à l'e1RM,
jamais aux reps ni à la charge seules (double progression)."""
import sys, unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "api"))

import smart_progression as sp
import progression


def _log(date, weight, *reps):
    return {"date": date, "weight": weight, "reps": ",".join(map(str, reps)),
            "sets": [{"weight": weight, "reps": r} for r in reps],
            "variant": "barbell", "counts": True, "in_curve": True}   # lot 2 : variante par défaut


def _types(*sessions, scheme="3x8-12"):
    """Rejoue chaque séance (la plus ancienne d'abord) ; retourne le suggestion_type de chacune."""
    info = {"Curl": {"load_profile": "isolation", "category": "pull"}}
    out = []
    with patch("deload.effective_load_profile", side_effect=lambda n, s=None: s):
        for i in range(1, len(sessions)):
            history = list(reversed(sessions[:i + 1]))          # la plus récente d'abord
            res = sp.generate_exercise_suggestions_bulk(["Curl"], {"Curl": {"history": history}},
                                                        info, {"Curl": scheme})
            out.append((res.get("Curl") or {}).get("suggestion_type"))
    return out


class RegressionE1RM(unittest.TestCase):
    def test_heavier_lower_in_range_is_progression(self):
        self.assertNotIn("regression", _types(_log("2026-12-01", 110, 12, 12, 12),
                                              _log("2026-12-04", 130, 8, 8, 8)))

    def test_reps_up_same_load_is_progression(self):
        self.assertNotIn("regression", _types(_log("2026-12-01", 130, 8, 8, 8),
                                              _log("2026-12-04", 130, 10, 10, 10),
                                              _log("2026-12-07", 130, 12, 12, 12)))

    def test_lighter_more_reps_not_regression(self):
        # 130×8 (e1RM 164.7) → 125×12 (e1RM 172.0) : charge en baisse, force en hausse.
        self.assertNotIn("regression", _types(_log("2026-12-01", 130, 8, 8, 8),
                                              _log("2026-12-04", 125, 12, 12, 12)))

    def test_same_load_fewer_reps_beyond_5pct_is_regression(self):
        # 130×10 (173.3) → 130×6 (156.0) : −10 % → régression, texte écrit par le serveur.
        self.assertEqual(["regression"], _types(_log("2026-12-01", 130, 10, 10, 10),
                                                _log("2026-12-04", 130, 6, 6, 6)))

    def test_same_load_one_rep_less_within_margin(self):
        # 130×10 (173.3) → 130×9 (169.0) : −2,5 % → dans la marge, pas de régression.
        self.assertNotIn("regression", _types(_log("2026-12-01", 130, 10, 10, 10),
                                              _log("2026-12-04", 130, 9, 9, 9)))

    def test_reference_is_best_of_last_4_sessions(self):
        best, rest = _log("2026-11-20", 130, 10), [_log(f"2026-11-2{i}", 130, 7) for i in (2, 4, 6)]
        current = _log("2026-12-01", 130, 7)                    # 160.3 < 95 % × 173.3
        self.assertEqual("regression", _types(best, *rest, current)[-1])
        older = [_log("2026-11-18", 130, 10)] + [_log(f"2026-11-2{i}", 130, 7) for i in (0, 2, 4, 6)]
        self.assertNotEqual("regression", _types(*older, current)[-1])   # 5e séance : hors fenêtre

    def test_definition_contract(self):
        d = "2026-12-11"
        p = lambda *v: [(f"2026-12-0{i + 1}", x) for i, x in enumerate(v)]
        self.assertEqual(200.0, progression.e1rm_regression(189.0, p(150, 200, 180, 170), d))
        self.assertIsNone(progression.e1rm_regression(190.0, p(200), d))      # exactement 95 %
        self.assertIsNone(progression.e1rm_regression(None, p(200), d))       # absence ≠ régression
        self.assertIsNone(progression.e1rm_regression(100.0, [], d))
        self.assertIsNone(progression.e1rm_regression(100.0, p(None, 0), d))
        self.assertIsNone(progression.e1rm_regression(100.0, [(None, 200)], d))  # séance sans date : non jugée
        with self.assertRaises(ValueError):
            progression.e1rm_regression(100.0, p(200), None)

    def test_window_60_days(self):
        # Hack Squat réel : 360×10 (480) le 2026-12-11 vs 450×9 (585) le 2026-05-17 → hors fenêtre.
        self.assertIsNone(progression.e1rm_regression(480.0, [("2026-05-17", 585.0), ("2026-05-08", 570.0)],
                                                      "2026-12-11"))
        self.assertEqual("Reprise après 7 mois",
                         progression.comeback_label("2026-12-11", ["2026-05-17", "2026-05-08"]))
        # Dans la fenêtre : toujours détectée (59 jours), même avec une séance plus ancienne hors fenêtre.
        self.assertEqual(585.0, progression.e1rm_regression(480.0, [("2026-10-13", 585.0), ("2026-05-17", 700.0)],
                                                            "2026-12-11"))
        self.assertIsNone(progression.comeback_label("2026-12-11", ["2026-10-13"]))
        self.assertEqual("Reprise après 9 semaines", progression.comeback_label("2026-12-11", ["2026-10-10"]))
        # Bulk : écart de 70 jours → pas de suggestion de régression.
        self.assertNotIn("regression", _types(_log("2026-09-20", 130, 10, 10, 10), _log("2026-11-29", 130, 6, 6, 6)))


class SnapshotContext(unittest.TestCase):
    """Instantané (migration 127) : jamais comparer deux logs de mode / équipement différents."""
    BAR = ("barbell", 45.0, "per_side")
    TOTAL = ("barbell", 45.0, "total")

    def test_different_mode_never_compared(self):
        prev = [("2026-12-04", 200.0, self.TOTAL)]
        self.assertIsNone(progression.e1rm_regression(150.0, prev, "2026-12-11", self.BAR))
        self.assertEqual(200.0, progression.e1rm_regression(150.0, [("2026-12-04", 200.0, self.BAR)],
                                                            "2026-12-11", self.BAR))
        other_bar = ("barbell", 35.0, "per_side")   # équipement différent (barre)
        self.assertIsNone(progression.e1rm_regression(150.0, [("2026-12-04", 200.0, other_bar)],
                                                      "2026-12-11", self.BAR))

    def test_logs_without_snapshot_keep_current_behaviour(self):
        self.assertEqual(200.0, progression.e1rm_regression(150.0, [("2026-12-04", 200.0, None)],
                                                            "2026-12-11", self.BAR))
        self.assertEqual(200.0, progression.e1rm_regression(150.0, [("2026-12-04", 200.0, self.TOTAL)],
                                                            "2026-12-11", None))

    def test_suggestions_skip_other_variant(self):
        # Lot 2 : deux variantes ne se comparent jamais ; un log hors calcul ne juge rien.
        a, b = _log("2026-12-01", 130, 10, 10, 10), _log("2026-12-04", 130, 6, 6, 6)
        self.assertEqual(["regression"], _types(a, b))
        a2 = {**a, "variant": "dumbbell", "in_curve": False}
        self.assertNotIn("regression", _types(a2, b))
        b_null = {**b, "variant": None, "counts": False, "in_curve": False}
        self.assertNotIn("regression", _types(a, b_null))

    def test_input_mode_from_equipment(self):
        # Lot 1 équipement : landmine = plaques seules ; Smith / machine à plaques ×2 ; inconnu → None.
        self.assertEqual(["per_side", "per_side", "total", "per_arm", "per_arm", "per_arm", "per_arm",
                          "total", "total", "total", None],
                         [progression.input_mode(t) for t in
                          ("barbell", "trap_bar", "landmine", "dumbbell", "cable_double", "smith",
                           "plate_machine", "dumbbell_single", "machine", "cable_single", None)])


class RegressionAdvice(unittest.TestCase):
    """Régression : jamais de hausse ; 1 → garder la charge ; 2 consécutives → −5 %."""

    def _suggest(self, *sessions):
        info = {"Curl": {"load_profile": "isolation", "category": "pull"}}
        history = list(reversed(sessions))
        with patch("deload.effective_load_profile", side_effect=lambda n, s=None: s):
            return sp.generate_exercise_suggestions_bulk(["Curl"], {"Curl": {"history": history}},
                                                         info, {"Curl": "3x8-12"}).get("Curl")

    def test_single_regression_keeps_load(self):
        s = self._suggest(_log("2026-12-01", 130, 10, 10, 10), _log("2026-12-04", 130, 6, 6, 6))
        self.assertEqual(("regression", 130), (s["suggestion_type"], s["suggested_weight"]))
        self.assertIn("Garde 130 lbs", s["reason"])

    def test_two_consecutive_regressions_drop_5pct(self):
        s = self._suggest(_log("2026-11-28", 130, 10, 10, 10), _log("2026-12-01", 130, 6, 6, 6),
                          _log("2026-12-04", 130, 5, 5, 5))
        self.assertEqual(("regression", 123.5), (s["suggestion_type"], s["suggested_weight"]))
        self.assertIn("Baisse d'environ 5 % : 123.5 lbs", s["reason"])

    def test_suggest_next_weight_never_increases_on_regression(self):
        t = {"variant": "barbell", "counts": True}
        hist = [{"date": "2026-12-01", "1rm": 173.3, **t}]
        with patch("utils._today_mtl", return_value="2026-12-04"):
            # RPE 5 → hausse pleine sans régression ; 130×6 (156) < 95 % × 173.3 → garder
            self.assertEqual((130, "maintain"),
                             progression.suggest_next_weight("Curl", 130, "6,6,6", 5.0, scheme="3x8-12",
                                                             history=hist, variant="barbell"))
            # 2 régressions consécutives → −5 %
            hist2 = [{"date": "2026-12-01", "1rm": 156.0, **t}, {"date": "2026-11-28", "1rm": 173.3, **t}]
            self.assertEqual((123.5, "decrease"),
                             progression.suggest_next_weight("Curl", 130, "5,5,5", 5.0, scheme="3x8-12",
                                                             history=hist2, variant="barbell"))
            # Pas de régression → comportement RPE inchangé (hausse)
            self.assertEqual("increase", progression.suggest_next_weight(
                "Curl", 130, "10,10,10", 5.0, scheme="3x8-12", history=hist, variant="barbell")[1])
            # Lot 2 : autre variante ou variante inconnue → aucune référence, aucune régression
            self.assertEqual("increase", progression.suggest_next_weight(
                "Curl", 130, "6,6,6", 5.0, scheme="3x8-12", history=hist, variant="cable_single")[1])
            self.assertEqual("increase", progression.suggest_next_weight(
                "Curl", 130, "6,6,6", 5.0, scheme="3x8-12", history=hist, variant=None)[1])


class PlateauStatus(unittest.TestCase):
    """detect() rend le statut stocké : une alerte écartée (< 21 j) ne revient pas."""

    def _client(self, last_rows):
        from unittest.mock import MagicMock
        cli = MagicMock()
        q = cli.table.return_value.select.return_value.eq.return_value.order.return_value.limit.return_value
        q.execute.return_value.data = last_rows
        cli.table.return_value.insert.return_value.execute.return_value.data = [{"id": "new"}]
        return cli

    def _persist(self, rows):
        import plateau
        cli = self._client(rows)
        alert = {"exercise_name": "Curl", "plateau_score": 70, "plateau_weeks": 3, "root_cause": "x",
                 "severity": "warning"}
        with patch.object(plateau.db, "_client", cli), patch.object(plateau, "_today_mtl", return_value="2026-12-13"):
            return plateau._persist(alert), cli.table.return_value.insert.called

    def test_recent_dismissal_respected(self):
        (aid, status), inserted = self._persist([{"id": "a1", "status": "dismissed",
                                                  "dismissed_at": "2026-12-10T08:00:00-05:00"}])
        self.assertEqual(("a1", "dismissed", False), (aid, status, inserted))

    def test_old_dismissal_is_new_episode(self):
        (aid, status), inserted = self._persist([{"id": "a1", "status": "dismissed",
                                                  "dismissed_at": "2026-11-01T08:00:00-05:00"}])
        self.assertEqual(("new", "pending", True), (aid, status, inserted))

    def test_live_status_kept(self):
        (aid, status), inserted = self._persist([{"id": "a2", "status": "accepted"}])
        self.assertEqual(("a2", "accepted", False), (aid, status, inserted))

    def test_dismissed_alert_not_active(self):
        import plateau
        alert = {"exercise_name": "Curl", "severity": "warning", "status": "dismissed"}
        with patch.object(plateau, "detect", return_value={"alerts": [alert]}):
            self.assertEqual([], plateau.active_plateaus())


class PlateauUnique(unittest.TestCase):
    """Plateau = plateau.active_plateaus (score e1RM 21 j) ; D4, /api/insights et phoenix rebranchés."""

    def _sessions(self, *sets):
        from datetime import date, timedelta
        import plateau
        today = date.fromisoformat(plateau._today_mtl())
        return [{"date": (today - timedelta(days=3 * (len(sets) - i))).isoformat(), "weight_lbs": w, "reps": r,
                 "e1rm_lbs": round(plateau._epley(w, r), 1)} for i, (w, r) in enumerate(sets)]

    def test_reps_up_same_load_not_plateau(self):
        import plateau
        info = plateau._score(self._sessions((130, 8), (130, 10), (130, 12)), "Curl", "isolation", "Biceps", "3x8-12")
        self.assertLess(info.get("score", 0), 60)
        self.assertNotIn("regression", info.get("flags", []))

    def test_heavier_fewer_reps_not_plateau(self):
        import plateau
        info = plateau._score(self._sessions((110, 12), (120, 10), (130, 8)), "Curl", "isolation", "Biceps", "3x8-12")
        self.assertLess(info.get("score", 0), 60)

    def test_consumers_read_active_plateaus(self):
        import plateau, phoenix_engine
        from routes import proactive_insights
        alert = {"exercise_name": "Curl", "severity": "warning", "status": "pending",
                 "plateau_weeks": 3, "working_weight_lbs": 130.0}
        advisory = {**alert, "exercise_name": "Row", "severity": "advisory"}
        with patch.object(plateau, "detect", return_value={"alerts": [advisory, alert]}):
            self.assertEqual("Curl", phoenix_engine._find_stagnant_exercise())
            d4 = proactive_insights._check_d4()
        self.assertEqual("Plateau — Curl", d4["title"])
        self.assertIn("1RM estimé", d4["message"])
        with patch.object(plateau, "detect", return_value={"alerts": [advisory]}):
            self.assertIsNone(phoenix_engine._find_stagnant_exercise())
            self.assertIsNone(proactive_insights._check_d4())


if __name__ == "__main__":
    unittest.main()
