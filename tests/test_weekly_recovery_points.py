"""Lot 5f C7 : barème récupération du score hebdo sur 100 (seuils 70 / 50 / 30)."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from routes.analytics_coach import recovery_points


class WeeklyRecoveryPointsTests(unittest.TestCase):
    def test_thresholds_on_100(self):
        for avg, pts in ((86, 20), (70, 20), (69.9, 15), (50, 15), (49, 10), (30, 10), (29, 5), (7, 5)):
            self.assertEqual(recovery_points(avg), pts, avg)

    def test_missing_average_keeps_neutral_points(self):
        self.assertEqual(recovery_points(None), 10)


if __name__ == "__main__":
    unittest.main()
