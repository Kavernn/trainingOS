"""Brief du matin et insight D1 — une absence ne vaut jamais une recommandation (build 2b)."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from morning_brief import _evaluate, reveal_texts
from routes.proactive_insights import _check_d1


REC = {"score": 86, "verdict": "go", "verdict_label": "Prêt",
       "weighs": ["Charge d'entraînement : −2,8 pts", "Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"],
       "holds": ["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts"],
       "weighs_brief": ["charge d'entraînement (−2,8 pts)"], "holds_brief": ["HRV 63 ms (+4,3 pts)"]}


class MorningBriefEvaluateTests(unittest.TestCase):
    """Lot 5b : le brief repose sur la readiness ; absence → « unknown », jamais inventé."""

    def test_unreadable_readiness_is_unknown(self):
        self.assertEqual(_evaluate(None)[0], "unknown")

    def test_no_score_is_unknown_with_server_text(self):
        rec, msg = _evaluate({"score": None, "verdict": None, "text": "Pas de HRV… fais ton check-in.",
                              "weighs": [], "holds": []})
        self.assertEqual((rec, msg), ("unknown", "Pas de HRV… fais ton check-in."))

    def test_rest_day_never_says_partir_au_combat(self):
        for rec in ("go", "go_caution", "defer", "unknown"):
            t = reveal_texts(rec, False)
            self.assertEqual((t["reveal_kind"], t["title"]), ("rest", "Jour de repos"), rec)
            self.assertNotEqual(t["cta"], "Partir au combat")

    def test_training_day_titles(self):
        self.assertEqual(reveal_texts("go", True),
                         {"reveal_kind": "go", "title": "Journée optimale", "cta": "Partir au combat"})
        self.assertEqual(reveal_texts("go_caution", True)["reveal_kind"], "caution")
        self.assertEqual(reveal_texts("defer", True)["title"], "Repos conseillé")
        self.assertEqual(reveal_texts("unknown", True)["reveal_kind"], "unknown")

    def test_unreadable_planning_keeps_neutral_button(self):
        for rec in ("go", "go_caution", "defer", "unknown"):
            self.assertEqual(reveal_texts(rec, None)["cta"], "Commencer ma journée", rec)

    def test_verdict_mapping(self):
        for verdict, expected in (("go", "go"), ("moderate", "go_caution"), ("rest", "defer")):
            self.assertEqual(_evaluate({**REC, "verdict": verdict})[0], expected)

    def test_message_brief_form_from_formatter_and_no_life_balance(self):
        """Lot 6i : « Pèse le plus : fatigue perçue 7/10 (−4,8 pts). Tient le plus : HRV 58 ms (+4,4 pts). »"""
        from health_today import build_recovery
        normals = {"hrv": {"key": "hrv", "value": 58.0, "unit": "ms", "status": "within",
                           "normal": {"mean": 46.0, "sd": 9.0, "low": 29.0, "high": 64.0}},
                   "fatigue_perceived": {"key": "fatigue_perceived", "value": 7.0, "unit": "/10", "status": "above",
                                         "normal": {"mean": 3.5, "sd": 1.5, "low": 2.0, "high": 5.0}}}
        comps = [{"key": "subjective", "signal": "fatigue_perceived", "impact": -4.8, "side": "weighs",
                  "indicator": {"key": "fatigue_perceived"}},
                 {"key": "acwr", "impact": -2.7, "side": "weighs", "indicator": None},
                 {"key": "hrv", "impact": 4.4, "side": "holds", "indicator": {"key": "hrv"}}]
        recovery = build_recovery({"score": 79, "verdict": "go", "verdict_label": "Prêt",
                                   "components": comps, "normal": None}, normals, None)
        rec, msg = _evaluate(recovery)
        self.assertEqual(rec, "go")
        self.assertEqual(msg, "Prêt — récupération 79. Pèse le plus : fatigue perçue 7/10 (−4,8 pts). "
                              "Tient le plus : HRV 58 ms (+4,4 pts).")
        self.assertEqual(recovery["weighs"][0], "Fatigue perçue 7/10 : −4,8 pts")      # listes inchangées
        self.assertNotIn("Équilibre de vie", msg)

    def test_empty_lists_are_omitted(self):
        self.assertEqual(_evaluate({**REC, "weighs_brief": [], "holds_brief": []})[1], "Prêt — récupération 86.")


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
