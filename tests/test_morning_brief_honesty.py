"""Brief du matin et insight D1 — une absence ne vaut jamais une recommandation (build 2b)."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from morning_brief import _evaluate
from routes.proactive_insights import _check_d1


REC = {"score": 86, "verdict": "go", "verdict_label": "Prêt",
       "weighs": ["Charge d'entraînement : −2,8 pts", "Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"],
       "holds": ["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts"]}


class MorningBriefEvaluateTests(unittest.TestCase):
    """Lot 5b : le brief repose sur la readiness ; absence → « unknown », jamais inventé."""

    def test_unreadable_readiness_is_unknown(self):
        self.assertEqual(_evaluate(None)[0], "unknown")

    def test_no_score_is_unknown_with_server_text(self):
        rec, msg = _evaluate({"score": None, "verdict": None, "text": "Pas de HRV… fais ton check-in.",
                              "weighs": [], "holds": []})
        self.assertEqual((rec, msg), ("unknown", "Pas de HRV… fais ton check-in."))

    def test_verdict_mapping(self):
        for verdict, expected in (("go", "go"), ("moderate", "go_caution"), ("rest", "defer")):
            self.assertEqual(_evaluate({**REC, "verdict": verdict})[0], expected)

    def test_message_uses_server_texts_verbatim_and_no_life_balance(self):
        rec, msg = _evaluate(REC)
        self.assertEqual(rec, "go")
        self.assertEqual(msg, "Prêt — récupération 86. Pèse le plus : Charge d'entraînement : −2,8 pts. "
                              "Tient le plus : HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts.")
        self.assertNotIn("Équilibre de vie", msg)

    def test_empty_lists_are_omitted(self):
        self.assertEqual(_evaluate({**REC, "weighs": [], "holds": []})[1], "Prêt — récupération 86.")


class CheckD1ReadinessTests(unittest.TestCase):
    HRV = {"baseline_available": True, "hrv_zone": "green", "hrv_trend": "up", "hrv_score": 110}
    ACWR = {"ratio": 1.0}

    def test_absent_readiness_never_fulfils_the_condition(self):
        self.assertIsNone(_check_d1([], self.ACWR, self.HRV, None))

    def test_low_readiness_blocks(self):
        self.assertIsNone(_check_d1([], self.ACWR, self.HRV, 60.0))

    def test_high_readiness_with_all_green_gives_insight(self):
        insight = _check_d1([], self.ACWR, self.HRV, 82.0)
        self.assertIsNotNone(insight)
        self.assertEqual(insight["dimension"], "optimal_window")


if __name__ == "__main__":
    unittest.main()
