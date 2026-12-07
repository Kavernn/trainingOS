"""Lot 4 Santé — moteur de conseils (api/health_advice.py)."""
import os
import sys
import unittest
from datetime import date, timedelta
from unittest.mock import MagicMock, patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import health_advice as ha

TODAY = "2026-12-06"
YESTERDAY = "2026-12-05"
TARGET = {"calories": 2600.0, "proteines": 180.0}

# Valeurs normales alternées (écart-type non nul) : moyenne au milieu.
_BASE = {"sleep_hours": (7.0, 7.6), "sleep_quality": (7, 8), "hrv": (48.0, 52.0), "resting_hr": (70, 72),
         "fatigue_perceived": (3, 4), "energy_pre": (6, 7)}


def _d(n):
    return (date.fromisoformat(TODAY) - timedelta(days=n)).isoformat()


def recovery(overrides=None, days=45):
    """Lignes recovery_logs normales ; overrides = {jours_avant: {clé: valeur}}."""
    rows = []
    for i in range(days):
        row = {"date": _d(i), **{k: v[i % 2] for k, v in _BASE.items()}}
        row.update((overrides or {}).get(i, {}))
        rows.append(row)
    return rows


def readiness(overrides=None, days=45):
    return [{"date": _d(i), "score": (overrides or {}).get(i, 78 + (i % 2) * 4)} for i in range(days)]


def nutrition(yesterday=(2600, 180), days=35):
    out = [{"date": _d(i), "calories": 2600.0, "proteines": 180.0} for i in range(2, days)]
    if yesterday is not None:
        out.append({"date": YESTERDAY, "calories": float(yesterday[0]), "proteines": float(yesterday[1])})
    return out


def run(rec=None, rd=None, nut=None, training=True, target=TARGET, correlations=()):
    return ha.compute_advice(TODAY, rec if rec is not None else recovery(), rd if rd is not None else readiness(),
                             nut if nut is not None else nutrition(), training, target,
                             list(correlations) if correlations is not None else None)


def ids(out):
    return [a["rule_id"] for a in out["advice"]]


def corr(cid, predictor, threshold, klass="confirmed", q=0.05):
    return {"id": cid, "class": klass, "q": q, "predictor": {"key": predictor},
            "groups": {"threshold": threshold},
            "sentence": "Quand ton énergie du matin est sous 6/10, ton volume de séance est plus bas : "
                        "18 308 lbs contre 23 551 lbs."}


class TriggerTests(unittest.TestCase):
    def test_nothing_out_of_normal_means_no_advice(self):
        out = run()
        self.assertEqual(out["advice"], [])
        self.assertEqual(out["missing_data"], [])

    def test_recovery_streaks(self):
        self.assertEqual(ids(run(recovery({0: {"hrv": 38}}))), [])                         # 1 jour : rien
        two = run(recovery({0: {"hrv": 38}, 1: {"hrv": 39}}))
        self.assertEqual(ids(two), ["recovery_streak_2"])
        self.assertEqual(two["advice"][0]["title"], "Garde 1 à 2 reps en réserve")
        self.assertEqual(two["advice"][0]["streak_days"], 2)
        three = run(recovery({0: {"hrv": 38}, 1: {"hrv": 39}, 2: {"hrv": 40}}))
        a = three["advice"][0]
        self.assertEqual((a["rule_id"], a["title"]), ("recovery_streak_3", "Allège ton volume de 20 % aujourd'hui"))
        self.assertIn("Une décharge reste ta décision.", a["why"])
        self.assertTrue(a["why"].startswith("Ta HRV est sous ta normale depuis 3 jours (38 ms aujourd'hui ; normale "))

    def test_streak_family_longest_wins_single_advice(self):
        out = run(recovery({0: {"hrv": 38}, 1: {"hrv": 39}}), readiness({0: 60, 1: 61, 2: 62}))
        self.assertEqual(ids(out), ["recovery_streak_3"])
        self.assertEqual(out["advice"][0]["indicator"], "readiness")

    def test_training_rules(self):
        out = run(recovery({0: {"resting_hr": 80, "fatigue_perceived": 8, "energy_pre": 3}}))
        self.assertEqual(ids(out), ["resting_hr_high", "fatigue_high", "energy_low"])
        self.assertEqual(out["advice"][0]["title"], "Allonge ton échauffement, puis juge tes 2 premières séries")
        self.assertEqual(out["advice"][1]["title"], "Retire 1 série par exercice si les premières séries sont lourdes")
        self.assertEqual(out["advice"][2]["title"], "Vise tes charges habituelles, accepte moins de volume")
        self.assertIn("au-dessus de ta normale", out["advice"][0]["why"])

    def test_rest_day_silences_training_rules(self):
        rec = recovery({0: {"hrv": 38, "resting_hr": 80, "fatigue_perceived": 8, "energy_pre": 3, "sleep_hours": 5.0},
                        1: {"hrv": 39}, 2: {"hrv": 40}})
        out = run(rec, readiness({0: 60, 1: 61, 2: 62}), training=False)
        self.assertEqual(ids(out), ["sleep_short"])                                        # sommeil : pas une règle d'entraînement
        self.assertFalse(out["training_today"])
        self.assertEqual(len(ids(run(rec, readiness({0: 60, 1: 61, 2: 62})))), 3)          # même jour, séance prévue

    def test_sleep_family_single_advice_largest_relative_gap(self):
        dur = run(recovery({0: {"sleep_hours": 4.0, "sleep_quality": 6}}))                # durée −45 %, qualité −20 %
        self.assertEqual(ids(dur), ["sleep_short"])
        self.assertEqual(dur["advice"][0]["title"], "Vise 30 min de plus au lit ce soir")
        self.assertIn("Tu as dormi 4 h 00, sous ta normale (", dur["advice"][0]["why"])
        qual = run(recovery({0: {"sleep_hours": 6.7, "sleep_quality": 2}}))               # durée −8 %, qualité −73 %
        self.assertEqual(ids(qual), ["sleep_quality_low"])
        self.assertEqual(qual["advice"][0]["title"], "Vise 30 min de plus au lit ce soir")

    def test_cap_of_three_sorted_by_priority(self):
        rec = recovery({0: {"hrv": 38, "sleep_hours": 4.0, "resting_hr": 80, "fatigue_perceived": 8, "energy_pre": 3},
                        1: {"hrv": 39}, 2: {"hrv": 40}})
        out = run(rec, nut=nutrition(yesterday=(1500, 80)))
        self.assertEqual(ids(out), ["recovery_streak_3", "sleep_short", "resting_hr_high"])
        self.assertEqual([a["priority"] for a in out["advice"]], [1, 3, 4])

    def test_no_medical_wording(self):
        rec = recovery({0: {"hrv": 38, "sleep_hours": 4.0, "resting_hr": 80, "fatigue_perceived": 8, "energy_pre": 3},
                        1: {"hrv": 39}, 2: {"hrv": 40}})
        text = " ".join(a["title"] + " " + a["why"] for a in run(rec, nut=nutrition(yesterday=(1500, 80)))["advice"])
        for w in ("maladie", "infection", "médecin", "symptôme", "diagnostic", "supplément", "médicament", "fièvre"):
            self.assertNotIn(w, text.lower())


class NutritionTests(unittest.TestCase):
    def test_below_target_thresholds(self):
        self.assertEqual(ids(run(nut=nutrition(yesterday=(2600, 163)))), [])              # 163 ≥ 90 % de 180
        out = run(nut=nutrition(yesterday=(2200, 150)))                                   # 2200 < 85 % de 2600 (2210)
        self.assertEqual(ids(out), ["protein_low_yesterday", "calories_low_yesterday"])
        self.assertEqual(out["advice"][0]["why"], "Hier : 150 g de protéines, soit 83 % de ta cible (180 g).")
        self.assertEqual(out["advice"][1]["why"], "Hier : 2 200 kcal, soit 84 % de ta cible (2 600 kcal).")
        self.assertEqual(out["advice"][0]["sources"], ["cible"])

    def test_estimated_day_counts_and_says_so(self):
        nut = nutrition(yesterday=(2200, 150))
        nut[-1]["estimated"] = True
        out = run(nut=nut)
        self.assertEqual(ids(out), ["protein_low_yesterday", "calories_low_yesterday"])
        self.assertEqual(out["advice"][0]["why"], "Hier : 150 g de protéines (estimé), soit 83 % de ta cible (180 g).")
        self.assertEqual(out["advice"][1]["why"], "Hier : 2\u202f200 kcal (estimé), soit 84 % de ta cible (2\u202f600 kcal).")
        self.assertTrue(all(a["estimated"] for a in out["advice"]))
        self.assertFalse(any(a["estimated"] for a in run(nut=nutrition(yesterday=(2200, 150)))["advice"]))

    def test_loader_estimated_flag_and_forced_real(self):
        import db_core
        import db_stats
        client = MagicMock()
        (client.table.return_value.select.return_value.gte.return_value.order.return_value
         .execute.return_value.data) = [
            {"date": "2026-12-05", "calories": 2500, "proteines": 170, "source": "estimated_percent"},
            {"date": "2026-12-04", "calories": 2500, "proteines": 170, "source": "estimated_percent", "forced_real": True},
            {"date": "2026-12-03", "calories": 2500, "proteines": 170, "source": "estimated_percent", "forced_real": False},
            {"date": "2026-12-02", "calories": 2500, "proteines": 170, "source": "manual"},
        ]
        with patch.object(db_core, "_client", client), patch.object(db_core, "MODE", "ONLINE"):
            days = {d["date"]: d for d in db_stats.get_nutrition_daily_full(days=10, strict=True)}
        self.assertEqual({d: v["estimated"] for d, v in days.items()},
                         {"2026-12-05": True, "2026-12-04": False, "2026-12-03": True, "2026-12-02": False})
        self.assertEqual(days["2026-12-04"]["source"], "estimated")       # source inchangée (traçabilité pct)

    def test_day_without_meals_is_missing_data_not_zero(self):
        out = run(nut=nutrition(yesterday=None))
        self.assertEqual(ids(out), [])
        self.assertIn("meals_yesterday", out["missing_data"])

    def test_target_unavailable_is_explicit(self):
        out = run(nut=nutrition(yesterday=(1000, 50)), target=None)
        self.assertEqual(ids(out), [])
        self.assertIn("nutrition_target", out["missing_data"])

    def test_loader_drops_days_without_meals(self):
        # Garantie amont des normales nutrition : un jour 100 % vide n'existe pas (jamais 0).
        import db_core
        import db_stats
        client = MagicMock()
        (client.table.return_value.select.return_value.gte.return_value.order.return_value
         .execute.return_value.data) = [
            {"date": "2026-12-04", "calories": 0, "proteines": 0},
            {"date": "2026-12-03", "calories": 2500, "proteines": 170},
        ]
        with patch.object(db_core, "_client", client), patch.object(db_core, "MODE", "ONLINE"):
            days = db_stats.get_nutrition_daily_full(days=5, strict=True)
        self.assertEqual([d["date"] for d in days], ["2026-12-03"])


class DisplayRoundingTests(unittest.TestCase):
    @staticmethod
    def _parse(txt, unit):
        """Texte affiché → nombre (minutes pour les heures)."""
        if unit == "h":
            h, m = txt.replace(" ", "").split("h")
            return int(h) * 60 + int(m)
        return float(txt.replace(unit, "").replace("\u202f", "").strip().replace(",", "."))

    def _band(self, band, unit):
        lo, hi = band.split(" – " if unit == "h" else "–")
        return self._parse(lo, unit), self._parse(hi, unit)

    def test_reference_cases(self):
        self.assertEqual(ha.value_and_band(5.97, {"low": 1.5, "high": 5.9}, "/10", "above"), ("6/10", "2–5/10"))
        self.assertEqual(ha.value_and_band(32.9, {"low": 33.2, "high": 70.7}, "ms", "below"), ("32 ms", "34–70 ms"))
        self.assertEqual(ha.value_and_band(5.1, {"low": 5.55, "high": 8.19}, "h", "below"), ("5 h 06", "5 h 33 – 8 h 11"))
        self.assertEqual(ha.value_and_band(87.2, {"low": 72.9, "high": 86.4}, "bpm", "above"), ("88 bpm", "73–86 bpm"))

    def test_triggering_value_never_looks_inside_displayed_band(self):
        import random
        rnd = random.Random(42)
        for unit, lo_range, width in (("ms", (20, 60), (2, 40)), ("bpm", (55, 80), (2, 15)), ("/10", (1, 6), (0.3, 4)),
                                      ("h", (4.5, 7.5), (0.1, 3)), ("", (50, 80), (3, 30))):
            with self.subTest(unit=unit):
                for _ in range(400):
                    low = rnd.uniform(*lo_range)
                    high = low + rnd.uniform(*width)
                    v, band = ha.value_and_band(low - rnd.uniform(0.001, 2), {"low": low, "high": high}, unit, "below")
                    dlo, dhi = self._band(band, unit)
                    self.assertLessEqual(dlo, dhi, band)
                    self.assertLess(self._parse(v, unit), dlo, (v, band))
                    v, band = ha.value_and_band(high + rnd.uniform(0.001, 2), {"low": low, "high": high}, unit, "above")
                    self.assertGreater(self._parse(v, unit), self._band(band, unit)[1], (v, band))

    def test_percent_truncated_at_threshold(self):
        self.assertEqual(ha.pct_truncated(2231, 2625), 84)          # 84,99 %
        self.assertEqual(ha.pct_truncated(2210, 2600), 85)          # exactement 85 %
        out = run(nut=nutrition(yesterday=(2231, 180)), target={"calories": 2625.0, "proteines": 180.0})
        self.assertEqual(ids(out), ["calories_low_yesterday"])
        self.assertIn("soit 84 % de ta cible", out["advice"][0]["why"])
        self.assertEqual(ids(run(nut=nutrition(yesterday=(2210, 180)), target={"calories": 2600.0, "proteines": 180.0})), [])


class MissingDataTests(unittest.TestCase):
    def test_missing_data_outside_cap(self):
        rec = recovery({0: {"hrv": 38, "sleep_hours": 4.0, "resting_hr": 80, "energy_pre": None,
                            "fatigue_perceived": None}, 1: {"hrv": 39}, 2: {"hrv": 40}})
        out = run(rec, nut=nutrition(yesterday=None))
        self.assertEqual(len(out["advice"]), 3)
        self.assertEqual(out["missing_data"], ["meals_yesterday", "checkin_today"])

    def test_indicator_without_normal_is_listed_not_triggered(self):
        out = run(recovery({0: {"hrv": 38}, 1: {"hrv": 39}}, days=10))
        self.assertEqual(ids(out), [])
        self.assertIn("hrv", out["indicators_without_normal"])


class CorrelationTests(unittest.TestCase):
    LOW_ENERGY = {0: {"energy_pre": 3}}

    def test_zero_confirmed_advice_on_normals_only(self):
        out = run(recovery(self.LOW_ENERGY), correlations=[])
        a = out["advice"][0]
        self.assertEqual((a["rule_id"], a["sources"]), ("energy_low", ["normale"]))
        self.assertNotIn("Chez toi", a["why"])
        self.assertTrue(out["correlations_available"])

    def test_confirmed_correlation_cited(self):
        out = run(recovery(self.LOW_ENERGY), correlations=[corr("energy_morning_volume", "energy_morning", 6)])
        a = out["advice"][0]
        self.assertEqual(a["sources"], ["normale", "corrélation confirmée"])
        self.assertIn("Chez toi, quand ton énergie du matin est sous 6/10, ton volume de séance est plus bas", a["why"])
        self.assertEqual(a["correlation_ids"], ["energy_morning_volume"])

    def test_piste_near_threshold_never_cited(self):
        piste = corr("sleep_hrv", "sleep_hours", 6.5, klass="piste", q=0.109)
        out = run(recovery({0: {"sleep_hours": 4.0}}), correlations=[piste])
        a = out["advice"][0]
        self.assertEqual(a["rule_id"], "sleep_short")
        self.assertNotIn("Chez toi", a["why"])
        self.assertNotIn("correlation_ids", a)

    def test_correlations_unreadable_is_explicit(self):
        out = run(recovery(self.LOW_ENERGY), correlations=None)
        self.assertFalse(out["correlations_available"])
        self.assertEqual(ids(out), ["energy_low"])


if __name__ == "__main__":
    unittest.main()
