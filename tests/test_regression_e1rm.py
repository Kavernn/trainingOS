"""Régression = définition unique (décision Vince 2026-12-13) : meilleur e1RM de la séance
< 95 % du meilleur e1RM des 4 séances précédentes du même exercice. La force se juge à l'e1RM,
jamais aux reps ni à la charge seules (double progression)."""
import sys, unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "api"))

import smart_progression as sp
import progression


def _log(date, weight, *reps):
    return {"date": date, "weight": weight, "reps": ",".join(map(str, reps)),
            "sets": [{"weight": weight, "reps": r} for r in reps]}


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
        self.assertEqual(200.0, progression.e1rm_regression(189.0, [150, 200, 180, 170]))
        self.assertIsNone(progression.e1rm_regression(190.0, [200]))      # exactement 95 %
        self.assertIsNone(progression.e1rm_regression(None, [200]))       # absence ≠ régression
        self.assertIsNone(progression.e1rm_regression(100.0, []))
        self.assertIsNone(progression.e1rm_regression(100.0, [None, 0]))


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
