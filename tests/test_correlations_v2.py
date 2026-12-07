"""Corrélations V2 — catalogue fixe, données, statistiques, classement, phrases, endpoint."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import random
from datetime import date, timedelta

import correlations as c


def _days(n, start="2026-06-01"):
    d0 = date.fromisoformat(start)
    return [(d0 + timedelta(days=i)).isoformat() for i in range(n)]


def _series(pairs_xy, x="sleep_hours", y="rpe", lag=0):
    """{x: {...}, y: {...}} à partir de valeurs (x_j, y_j) placées à J et J+lag."""
    days = _days(len(pairs_xy) + lag)
    sx = {days[i]: xv for i, (xv, _) in enumerate(pairs_xy)}
    sy = {days[i + lag]: yv for i, (_, yv) in enumerate(pairs_xy)}
    return {x: sx, y: sy}


def _linked(n, seed=1, slope=-0.8, noise=0.3):
    rnd = random.Random(seed)
    out = []
    for _ in range(n):
        x = rnd.uniform(5.0, 8.5)
        out.append((round(x, 2), round(8.0 + slope * (x - 6.5) + rnd.gauss(0, noise), 2)))
    return out


def _noise(n, seed=2):
    rnd = random.Random(seed)
    return [(round(rnd.uniform(5.0, 8.5), 2), round(rnd.uniform(6.0, 9.0), 2)) for _ in range(n)]


SLEEP_RPE = c.Pair("sleep_hours_rpe", "sleep_hours", "rpe", 0, 6.5, 0.5)


class CatalogueTests(unittest.TestCase):
    def test_fixed_catalogue_of_unique_pairs(self):
        ids = [p.id for p in c.CATALOGUE]
        self.assertEqual(len(ids), 27)
        self.assertEqual(len(set(ids)), len(ids))

    def test_no_predictor_enters_its_outcome(self):
        self.assertNotIn("hrv_readiness", {p.id for p in c.CATALOGUE})
        self.assertNotIn("readiness", c.VARIABLES)                 # score calculé : jamais un résultat
        self.assertTrue({p.y for p in c.CATALOGUE} <= {"rpe", "volume", "hrv", "sleep_hours", "fatigue_perceived", "soreness"})

    def test_every_pair_is_fully_described(self):
        for p in c.CATALOGUE:
            with self.subTest(p.id):
                self.assertIn(p.x, c.VARIABLES)
                self.assertIn(p.y, c.VARIABLES)
                self.assertIn(p.lag, (0, 1))
                self.assertGreater(p.min_diff, 0)
                self.assertTrue(set(p.domains) <= {"sommeil", "récupération", "entraînement", "nutrition", "activité", "santé mentale"})

    def test_lags_and_thresholds(self):
        by = {p.id: p for p in c.CATALOGUE}
        self.assertEqual((by["sleep_hours_rpe"].lag, by["sleep_hours_rpe"].threshold), (0, 6.5))
        self.assertEqual(by["steps_sleep"].lag, 1)                       # nuit suivante
        self.assertEqual(by["volume_hrv"].lag, 1)
        self.assertTrue(by["sleep_hours_volume"].min_diff_pct)
        self.assertEqual(by["energy_morning_rpe"].x, "energy_morning")    # énergie du matin, jamais de séance


DATES = {f"2026-11-{d:02d}" for d in range(1, 31)}


class DataTests(unittest.TestCase):
    def test_exclusions_applied(self):
        recovery = [{"date": "2026-11-01", "sleep_hours": 2.5, "energy_pre": 7},
                    {"date": "2026-11-02", "sleep_hours": 11.5}, {"date": "2026-11-03", "sleep_hours": 7.2}]
        sessions = [{"date": "2026-11-27", "rpe": 8, "duration_min": 20, "total_volume": 5000, "energy_pre": 3},
                    {"date": "2026-11-29", "rpe": 7, "duration_min": 50, "total_volume": 0}]
        s = c.build_series(recovery, sessions, [], DATES)
        self.assertEqual(s["sleep_hours"], {"2026-11-03": 7.2})            # < 3 h et > 11 h exclues
        self.assertEqual(s["energy_morning"], {"2026-11-01": 7.0})          # recovery_logs seulement
        self.assertNotIn("energy_pre", s)                                   # énergie de séance jamais lue
        self.assertEqual(s["duration_min"], {"2026-11-29": 50.0})           # durées avant le 29 nov. exclues
        self.assertEqual(s["volume"], {"2026-11-27": 5000.0})               # volume nul = pas d'observation

    def test_daily_aggregation_of_sessions_and_nutrition(self):
        sessions = [{"date": "2026-11-10", "rpe": 8, "total_volume": 4000},
                    {"date": "2026-11-10", "rpe": 6, "total_volume": 1000},
                    {"date": "2026-11-10", "rpe": None, "total_volume": None}]
        nutrition = [{"date": "2026-11-10", "calories": 2500, "proteines": 0}]
        s = c.build_series([], sessions, nutrition, DATES)
        self.assertEqual(s["rpe"]["2026-11-10"], 7.0)
        self.assertEqual(s["volume"]["2026-11-10"], 5000.0)
        self.assertEqual(s["calories"], {"2026-11-10": 2500.0})
        self.assertEqual(s["proteines"], {})

    def test_estimated_nutrition_days_never_in_series(self):
        nutrition = [{"date": "2026-11-10", "calories": 2500, "proteines": 150, "estimated": True},
                     {"date": "2026-11-11", "calories": 2600, "proteines": 160, "estimated": False}]
        s = c.build_series([], [], nutrition, DATES)
        self.assertEqual((s["calories"], s["proteines"]), ({"2026-11-11": 2600.0}, {"2026-11-11": 160.0}))

    def test_lag_zero_and_one(self):
        series = {"sleep_hours": {"2026-11-10": 7.0, "2026-11-11": 6.0},
                  "rpe": {"2026-11-10": 8.0, "2026-11-12": 9.0}}
        same = c.Pair("t0", "sleep_hours", "rpe", 0, None, 0.5)
        nxt = c.Pair("t1", "sleep_hours", "rpe", 1, None, 0.5)
        self.assertEqual(c.paired(series, same), [("2026-11-10", 7.0, 8.0)])  # 11 sans RPE : ignoré
        self.assertEqual(c.paired(series, nxt), [("2026-11-11", 6.0, 9.0)])   # 10 → 11 sans RPE : ignoré

    def test_mood_is_daily_mean(self):
        mood = [{"date": "2026-11-10", "score": 4}, {"date": "2026-11-10", "score": 8},
                {"date": "2026-11-11", "score": None}]
        self.assertEqual(c.build_series([], [], [], DATES, mood)["mood"], {"2026-11-10": 6.0})

    def test_reintegrated_pairs_and_sentence(self):
        by = {p.id: p for p in c.CATALOGUE}
        self.assertTrue({"mood_rpe", "mood_volume", "soreness_rpe", "soreness_volume"} <= set(by))
        self.assertEqual(c.sentence(by["mood_rpe"], {"threshold": 6, "low_mean": 8.1, "high_mean": 7.6}),
                         "Quand ton humeur est sous 6/10, ton RPE est plus élevé : 8,1 contre 7,6.")

    def test_load_is_strict(self):
        from unittest.mock import patch
        with patch.object(c.db, "get_recovery_logs", side_effect=RuntimeError("down")):
            with self.assertRaises(RuntimeError):
                c.load_series("2026-12-01")


class StatsTests(unittest.TestCase):
    def test_spearman_ranks_and_ties(self):
        self.assertAlmostEqual(c.spearman([1, 2, 3, 4, 5], [10, 20, 30, 40, 50]), 1.0)
        self.assertAlmostEqual(c.spearman([1, 2, 3, 4, 5], [1, 4, 9, 16, 25]), 1.0)   # monotone non linéaire
        self.assertAlmostEqual(c.spearman([1, 2, 3, 4, 5], [5, 4, 3, 2, 1]), -1.0)
        self.assertEqual(c._ranks([3, 1, 3, 2]), [3.5, 1.0, 3.5, 2.0])
        self.assertIsNone(c.spearman([1, 1, 1, 1], [1, 2, 3, 4]))

    def test_p_value_matches_student_t(self):
        # rho 0,5, n 20 → t = 2,449, 18 ddl → p ≈ 0,0248 (référence scipy.stats.t)
        self.assertAlmostEqual(c.spearman_p(0.5, 20), 0.0248, places=3)
        self.assertAlmostEqual(c.spearman_p(0.0, 30), 1.0, places=6)
        self.assertAlmostEqual(c.spearman_p(0.3, 50), 0.0343, places=3)

    def test_benjamini_hochberg(self):
        qs = c.benjamini_hochberg([0.01, 0.04, 0.03, 0.20])
        self.assertEqual([round(q, 4) for q in qs], [0.04, 0.0533, 0.0533, 0.2])

    def test_stability_requires_same_sign_in_both_halves(self):
        up = [(f"d{i:03d}", float(i), float(i)) for i in range(20)]
        down = [(f"d{i:03d}", float(i), float(-i)) for i in range(20, 40)]
        self.assertTrue(c.stability(up + up)["stable"])
        flip = c.stability(up + down)
        self.assertFalse(flip["stable"])
        self.assertGreater(flip["rho_first_half"], 0)
        self.assertLess(flip["rho_second_half"], 0)

    def test_median_threshold_is_readable(self):
        cases = [(80.4, "bpm", 80), (6.61, "h", 6.5), (2437.0, "kcal", 2400), (11523, "pas", 11500),
                 (19970, "lbs", 20000), (173.0, "g", 175), (6.3, "/10", 6.5), (45.4, "ms", 45)]
        for v, unit, want in cases:
            with self.subTest(unit):
                self.assertEqual(c.readable_threshold(v, unit), want)
        self.assertEqual(c.fmt_threshold(80.0, "bpm"), "80 bpm")
        self.assertEqual(c.fmt_threshold(6.5, "h"), "6 h 30")
        self.assertEqual(c.fmt_threshold(2400.0, "kcal"), "2\u202f400 kcal")
        self.assertEqual(c.fmt_threshold(6.5, "/10"), "6,5/10")
        # Les groupes sont faits avec le seuil arrondi (celui qu'on affiche).
        pts = [(f"d{i}", 78.0 + i * 0.3, float(i)) for i in range(20)]   # médiane 80,85 → 81
        g = c.compare_groups(pts, None, "bpm")
        self.assertEqual(g["threshold"], 81)
        self.assertEqual(g["low_n"], sum(1 for p in pts if p[1] < 81))

    def test_compare_groups_threshold_or_median(self):
        pts = [(str(i), x, y) for i, (x, y) in enumerate([(5.5, 9)] * 6 + [(7.5, 8)] * 6)]
        g = c.compare_groups(pts, 6.5)
        self.assertEqual((g["threshold_source"], g["low_mean"], g["high_mean"], g["diff"]), ("pair", 9.0, 8.0, -1.0))
        self.assertAlmostEqual(g["diff_pct"], -11.11, places=2)
        self.assertEqual(c.compare_groups(pts, None)["threshold_source"], "median")
        self.assertIsNone(c.compare_groups(pts, 9.0))                      # groupe haut vide


class ClassificationTests(unittest.TestCase):
    def _one(self, pts, pair=SLEEP_RPE, lag=0):
        rows = c.evaluate(_series(pts, pair.x, pair.y, lag), (pair,))
        return rows[0] if rows else None

    def test_known_correlation_is_confirmed(self):
        row = self._one(_linked(60))
        self.assertEqual(row["class"], "confirmed")
        self.assertLess(row["rho"], -0.5)
        self.assertEqual(row["magnitude"], "forte")
        self.assertTrue(row["stable"] and row["practical"])

    def test_pure_noise_is_not_shown(self):
        row = self._one(_noise(60))
        self.assertIsNone(row["class"])

    def test_effect_reversing_between_halves_is_not_confirmed(self):
        pts = _linked(40, seed=3, slope=-0.8) + _linked(40, seed=4, slope=+0.8)
        row = self._one(pts)
        self.assertFalse(row["stable"])
        self.assertNotEqual(row["class"], "confirmed")

    def test_under_twenty_days_not_evaluated(self):
        self.assertIsNone(self._one(_linked(19)))
        self.assertIsNotNone(self._one(_linked(20)))

    def test_twenty_to_thirty_days_is_at_most_a_piste(self):
        row = self._one(_linked(25, seed=5))
        self.assertLessEqual(row["p"], 0.05)
        self.assertEqual(row["class"], "piste")

    def test_practical_gap_required(self):
        # Corrélation nette mais écart de RPE minuscule (pente faible) → pas confirmée.
        row = self._one(_linked(80, seed=6, slope=-0.1, noise=0.02))
        self.assertLess(abs(row["groups"]["diff"]), 0.5)
        self.assertLessEqual(row["p"], 0.05)            # significative…
        self.assertIsNone(row["class"])                 # …mais ni confirmée ni piste

    def test_bh_over_many_noisy_pairs(self):
        catalogue, series = [], {}
        for i in range(40):
            pts = _noise(60, seed=100 + i)
            x, y = f"x{i}", f"y{i}"
            series.update(_series(pts, x, y))
            catalogue.append(c.Pair(f"noise{i}", x, y, 0, None, 0.01))
        rows = c.evaluate(series, tuple(catalogue))
        self.assertEqual(len(rows), 40)
        self.assertLessEqual(sum(r["class"] == "confirmed" for r in rows), 1)
        self.assertTrue(all(r["q"] >= r["p"] for r in rows))

    def test_lag_one_detected_only_with_lag_one(self):
        pts = _linked(60, seed=7)
        nxt = c.Pair("n", "sleep_hours", "rpe", 1, 6.5, 0.5)
        same = c.Pair("s", "sleep_hours", "rpe", 0, 6.5, 0.5)
        series = _series(pts, lag=1)
        self.assertEqual(c.evaluate(series, (nxt,))[0]["class"], "confirmed")
        self.assertNotEqual(c.evaluate(series, (same,))[0]["class"], "confirmed")

    def test_each_row_keeps_its_own_values(self):
        # Deux paires aux valeurs différentes : chaque champ doit être celui de SA paire
        # (régression : l'ampleur héritait du rho de la dernière paire évaluée).
        strong = c.Pair("a", "xa", "ya", 0, None, 0.5)
        weak = c.Pair("b", "xb", "yb", 0, None, 0.5)
        series = {**_series(_linked(60, seed=1), "xa", "ya"),
                  **_series(_linked(40, seed=11, slope=-0.15, noise=0.4), "xb", "yb")}
        both = {r["pair"].id: r for r in c.evaluate(series, (strong, weak))}
        for pair in (strong, weak):
            alone = c.evaluate(series, (pair,))[0]
            with self.subTest(pair.id):
                for key in ("n", "rho", "p", "stable", "rho_first_half", "rho_second_half",
                            "groups", "practical"):
                    self.assertEqual(both[pair.id][key], alone[key], key)
                self.assertEqual(both[pair.id]["magnitude"], c.magnitude(both[pair.id]["rho"]))
        self.assertNotEqual(both["a"]["n"], both["b"]["n"])
        self.assertEqual(both["a"]["magnitude"], "forte")
        self.assertNotEqual(both["b"]["magnitude"], "forte")

    def test_magnitude_labels(self):
        self.assertEqual([c.magnitude(r) for r in (0.05, -0.2, 0.4, -0.7)],
                         ["négligeable", "faible", "modérée", "forte"])


class SentenceTests(unittest.TestCase):
    def _g(self, t, low, high):
        return {"threshold": t, "low_mean": low, "high_mean": high}

    def test_reference_sentence(self):
        self.assertEqual(c.sentence(SLEEP_RPE, self._g(6.5, 8.6, 8.0)),
                         "Quand tu dors moins de 6 h 30, ton RPE est plus élevé : 8,6 contre 8,0.")

    def test_lag_wording_units_and_agreement(self):
        by = {p.id: p for p in c.CATALOGUE}
        self.assertEqual(c.sentence(by["volume_hrv"], self._g(12000, 48.24, 52.0)),
                         "Quand ton volume de séance est sous 12 000 lbs, ta HRV le lendemain est plus basse : 48,2 ms contre 52,0 ms.")
        self.assertEqual(c.sentence(by["steps_sleep"], self._g(8000, 7.5, 7.0)),
                         "Quand tu fais moins de 8 000 pas, ta durée de sommeil la nuit suivante est plus élevée : 7 h 30 contre 7 h 00.")
        self.assertEqual(c.sentence(by["proteines_soreness"], self._g(150, 4.2, 3.1)),
                         "Quand tu manges moins de 150 g de protéines, tes courbatures le lendemain sont plus élevées : 4,2 contre 3,1.")
        self.assertEqual(c.sentence(by["sleep_quality_rpe"], self._g(6, 8.0, 8.02)),
                         "Quand ta qualité de sommeil est sous 6/10, ton RPE est comparable : 8,0 contre 8,0.")

    def test_no_causal_wording(self):
        txt = c.sentence(SLEEP_RPE, self._g(6.5, 8.6, 8.0)).lower()
        for word in ("cause", "provoque", "entraîne", "à cause", "parce que", "→"):
            self.assertNotIn(word, txt)

    def test_piste_never_affirmed(self):
        by = {p.id: p for p in c.CATALOGUE}
        self.assertEqual(c.sentence(SLEEP_RPE, self._g(6.5, 8.6, 8.0), piste=True),
                         "Quand tu dors moins de 6 h 30, ton RPE semble plus élevé : 8,6 contre 8,0. À confirmer.")
        self.assertEqual(c.sentence(by["proteines_soreness"], self._g(150, 4.2, 3.1), piste=True),
                         "Quand tu manges moins de 150 g de protéines, tes courbatures le lendemain "
                         "semblent plus élevées : 4,2 contre 3,1. À confirmer.")
        for pair in c.CATALOGUE:
            txt = c.sentence(pair, self._g(pair.threshold or 5, 4.0, 3.0), piste=True)
            main = txt.split(", ", 1)[1]                                    # après la condition
            self.assertNotRegex(main, r"\b(est|sont)\b", pair.id)
            self.assertRegex(main, r"\bsemble(nt)?\b", pair.id)
            self.assertTrue(txt.endswith("À confirmer."), pair.id)

    def test_filter_domains(self):
        self.assertEqual(c.filter_domains(("santé mentale", "entraînement")), ["entraînement"])
        self.assertEqual(c.filter_domains(("activité", "sommeil")), ["sommeil"])
        self.assertEqual(c.filter_domains(("activité", "récupération")), ["récupération"])
        self.assertEqual(c.filter_domains(("santé mentale",)), [])
        # Toute paire du catalogue a au moins un filtre, sauf si ses deux domaines n'en ont pas.
        keys = {k for k, _ in c.FILTERS}
        for pair in c.CATALOGUE:
            self.assertEqual(bool(c.filter_domains(pair.domains)), bool(set(pair.domains) & keys), pair.id)

    def test_group_labels(self):
        self.assertEqual(c.group_labels(SLEEP_RPE, 6.5), ("moins de 6 h 30", "6 h 30 et plus"))


class EndpointTests(unittest.TestCase):
    def setUp(self):
        from unittest.mock import patch
        from flask import Flask
        from routes.analytics_coach import analytics_coach_bp
        c._CACHE.clear()
        series = {}
        series.update(_series(_linked(60), "sleep_hours", "rpe"))
        series.update(_series(_noise(60, seed=9), "calories", "hrv", lag=1))
        self.load = patch.object(c, "load_series", return_value=series)
        self.today = patch.object(c, "_today_mtl", return_value="2026-12-01")
        self.mock_load = self.load.start(); self.today.start()
        app = Flask(__name__)
        app.register_blueprint(analytics_coach_bp)
        self.client = app.test_client()

    def tearDown(self):
        self.load.stop(); self.today.stop(); c._CACHE.clear()

    def test_payload_fields(self):
        body = self.client.get("/api/insights/correlations").get_json()
        self.assertEqual(body["catalogue_size"], 27)
        self.assertGreaterEqual(body["evaluated_pairs"], 2)              # croisements du catalogue sur ces séries
        self.assertEqual(body["window_days"], 180)
        item = body["correlations"][0]
        self.assertEqual(item["id"], "sleep_hours_rpe")
        self.assertEqual(item["class"], "confirmed")
        self.assertEqual(item["indicators"], ["sleep_hours", "rpe"])
        self.assertEqual(item["domains"], ["sommeil", "entraînement"])
        self.assertTrue(item["sentence"].startswith("Quand tu dors moins de 6 h 30, ton RPE est plus élevé : "))
        self.assertEqual(item["groups"]["low"]["label"], "moins de 6 h 30")
        for key in ("n", "rho", "p", "q", "stable", "magnitude", "lag", "predictor", "outcome"):
            self.assertIn(key, item)
        classes = {i["id"]: i["class"] for i in body["correlations"]}
        self.assertNotEqual(classes.get("calories_hrv"), "confirmed")   # bruit : jamais confirmé

    def test_v3_texts_from_server(self):
        body = self.client.get("/api/insights/correlations").get_json()
        self.assertEqual(body["schema"], 3)
        item = body["correlations"][0]
        g = item["groups"]
        self.assertEqual(g["low"]["value_text"], c.fmt_value(g["low"]["mean"], "/10"))
        self.assertEqual(item["meta_text"], f"{item['n']} jours · corrélation {item['magnitude']}")
        self.assertEqual(item["filter_domains"], ["sommeil", "entraînement"])
        self.assertTrue(item["sentence"].startswith("Quand "))                # confirmée : affirmée
        self.assertEqual([f["label"] for f in body["filters"]],
                         ["Toutes", "Sommeil", "Récupération", "Entraînement", "Nutrition"])
        self.assertEqual(body["filters"][0], {"key": None, "label": "Toutes", "count": len(body["correlations"])})
        counts = {f["key"]: f["count"] for f in body["filters"]}
        self.assertEqual(counts["sommeil"], sum("sommeil" in i["filter_domains"] for i in body["correlations"]))
        self.assertEqual([(x["class"], x["title"]) for x in body["sections"]],
                         [("confirmed", "Confirmées"), ("piste", "Pistes à surveiller")])
        self.assertTrue(all(x["empty_text"] for x in body["sections"]))
        self.assertEqual(body["how_to_read"]["title"], "Comment lire ces résultats")
        self.assertTrue(body["how_to_read"]["lines"])

    def test_zero_confirmed_is_a_valid_state(self):
        # Une piste (n = 25 : jamais confirmée) + du bruit : aucune confirmée, le moteur répond quand même.
        series = {**_series(_linked(25, seed=5), "sleep_hours", "rpe"),
                  **_series(_noise(60, seed=9), "calories", "hrv", lag=1)}
        self.mock_load.return_value = series
        r = self.client.get("/api/insights/correlations?refresh=1")
        self.assertEqual(r.status_code, 200)
        body = r.get_json()
        self.assertEqual(body["confirmed_count"], 0)
        self.assertNotIn("confirmed", [i["class"] for i in body["correlations"]])
        self.assertEqual([i["class"] for i in body["correlations"] if i["id"] == "sleep_hours_rpe"], ["piste"])
        piste = next(i for i in body["correlations"] if i["id"] == "sleep_hours_rpe")
        self.assertTrue(piste["sentence"].startswith("Quand "))
        self.assertTrue(piste["sentence"].endswith(" À confirmer."))
        self.assertTrue(piste["sentence"].endswith("À confirmer."))

    def test_cached_per_day_and_explicit_refresh(self):
        self.client.get("/api/insights/correlations")
        self.client.get("/api/insights/correlations")
        self.assertEqual(self.mock_load.call_count, 1)
        self.client.get("/api/insights/correlations?refresh=1")
        self.assertEqual(self.mock_load.call_count, 2)

    def test_db_error_is_explicit_503(self):
        self.mock_load.side_effect = RuntimeError("down")
        r = self.client.get("/api/insights/correlations?refresh=1")
        self.assertEqual(r.status_code, 503)
        self.assertEqual(r.get_json()["error"], "correlations_unavailable")


if __name__ == "__main__":
    unittest.main()
