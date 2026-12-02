"""Corrélations V2 — catalogue fixe, données, statistiques, classement, phrases, endpoint."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import correlations as c


class CatalogueTests(unittest.TestCase):
    def test_fixed_catalogue_of_24_unique_pairs(self):
        ids = [p.id for p in c.CATALOGUE]
        self.assertEqual(len(ids), 24)
        self.assertEqual(len(set(ids)), 24)

    def test_every_pair_is_fully_described(self):
        for p in c.CATALOGUE:
            with self.subTest(p.id):
                self.assertIn(p.x, c.VARIABLES)
                self.assertIn(p.y, c.VARIABLES)
                self.assertIn(p.lag, (0, 1))
                self.assertGreater(p.min_diff, 0)
                self.assertTrue(set(p.domains) <= {"sommeil", "récupération", "entraînement", "nutrition", "activité"})

    def test_lags_and_thresholds(self):
        by = {p.id: p for p in c.CATALOGUE}
        self.assertEqual((by["sleep_hours_rpe"].lag, by["sleep_hours_rpe"].threshold), (0, 6.5))
        self.assertEqual(by["steps_sleep"].lag, 1)                       # nuit suivante
        self.assertEqual(by["volume_hrv"].lag, 1)
        self.assertTrue(by["sleep_hours_volume"].min_diff_pct)
        self.assertEqual(by["energy_morning_rpe"].x, "energy_morning")    # énergie du matin, jamais de séance


if __name__ == "__main__":
    unittest.main()
