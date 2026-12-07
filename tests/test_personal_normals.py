"""« Ta normale » — fenêtre 30 j sans le jour, minimum 14 jours, exclusions, statut."""
import os
import sys
import unittest
from datetime import date, timedelta

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import personal_normals as pn

DAY = "2026-11-30"
TODAY = "2026-12-01"


def _ago(n, base=DAY):
    return (date.fromisoformat(base) - timedelta(days=n)).isoformat()


def _rows(key, values, base=DAY):
    """values[i] = valeur à J-(i+1)."""
    return [{"date": _ago(i + 1, base), key: v} for i, v in enumerate(values)]


def _ind(result, key):
    return next(i for i in result["indicators"] if i["key"] == key)


class PersonalNormalsTests(unittest.TestCase):
    def test_window_excludes_target_day_and_older_than_30(self):
        rows = _rows("hrv", [50.0] * 30)
        rows += [{"date": DAY, "hrv": 999.0}, {"date": _ago(31), "hrv": 999.0}]
        ind = _ind(pn.compute_normals(DAY, rows, [], today=TODAY), "hrv")
        self.assertEqual(ind["reference_days"], 30)
        self.assertEqual(ind["normal"]["mean"], 50.0)          # ni J ni J-31
        self.assertEqual(ind["value"], 999.0)
        self.assertEqual(ind["status"], "above")

    def test_minimum_fourteen_days(self):
        thirteen = _ind(pn.compute_normals(DAY, _rows("resting_hr", [60] * 13) + [{"date": DAY, "resting_hr": 60}],
                                           [], today=TODAY), "resting_hr")
        self.assertIsNone(thirteen["normal"])
        self.assertIsNone(thirteen["status"])
        self.assertEqual(thirteen["reason"], "insufficient_history")
        self.assertEqual(thirteen["reference_days"], 13)
        fourteen = _ind(pn.compute_normals(DAY, _rows("resting_hr", [60] * 14), [], today=TODAY), "resting_hr")
        self.assertIsNotNone(fourteen["normal"])

    def test_status_below_within_above(self):
        vals = [50.0, 60.0] * 10                                # moyenne 55, écart-type ≈ 5.13
        b = pn.band(vals)
        self.assertEqual(pn.status(55.0, b), "within")
        self.assertEqual(pn.status(49.0, b), "below")
        self.assertEqual(pn.status(61.0, b), "above")
        self.assertEqual(pn.status(b["high"], b), "within")     # bornes incluses

    def test_implausible_nights_excluded(self):
        rows = _rows("sleep_hours", [7.0] * 14 + [2.5, 11.5, 12.0])
        rows.append({"date": DAY, "sleep_hours": 2.0})
        ind = _ind(pn.compute_normals(DAY, rows, [], today=TODAY), "sleep_hours")
        self.assertEqual(ind["reference_days"], 14)
        self.assertEqual(ind["normal"]["mean"], 7.0)
        self.assertIsNone(ind["value"])                         # nuit de 2 h : pas une valeur
        self.assertEqual(ind["reason"], "no_value")

    def test_energy_is_morning_checkin_only(self):
        keys = {i[0] for i in pn.INDICATORS}
        self.assertIn("energy_pre", keys)
        src = {i[0]: i[3] for i in pn.INDICATORS}
        self.assertEqual(src["energy_pre"], "recovery")        # recovery_logs, jamais workout_sessions

    def test_cumulative_today_has_no_status(self):
        rows = _rows("steps", [9000] * 20, base=TODAY) + [{"date": TODAY, "steps": 1200}]
        ind = _ind(pn.compute_normals(TODAY, rows, [], today=TODAY), "steps")
        self.assertIsNotNone(ind["normal"])
        self.assertIsNone(ind["status"])
        self.assertEqual(ind["reason"], "day_in_progress")
        hrv = _ind(pn.compute_normals(TODAY, _rows("hrv", [50.0] * 20, base=TODAY) + [{"date": TODAY, "hrv": 30.0}],
                                      [], today=TODAY), "hrv")
        self.assertEqual(hrv["status"], "below")               # non cumulatif : statut dès le jour même

    def test_nutrition_days_and_missing_days(self):
        nutr = [{"date": _ago(i + 1), "calories": 2400.0 + (i % 3) * 100, "proteines": 160.0} for i in range(16)]
        nutr.append({"date": DAY, "calories": 1500.0, "proteines": 90.0})
        res = pn.compute_normals(DAY, [], nutr, today=TODAY)
        cal, prot = _ind(res, "calories"), _ind(res, "proteines")
        self.assertEqual(cal["reference_days"], 16)
        self.assertEqual(cal["status"], "below")
        self.assertEqual(prot["normal"]["sd"], 0.0)
        hrv = _ind(res, "hrv")
        self.assertEqual((hrv["reference_days"], hrv["normal"], hrv["value"]), (0, None, None))

    def test_estimated_days_excluded_from_reference_but_day_value_kept(self):
        # Lot 6b : 16 jours de référence dont 3 estimés → 13 < 14, pas de normale ; la valeur du jour reste.
        nutr = [{"date": _ago(i + 1), "calories": 2400.0, "proteines": 160.0, "estimated": i < 3} for i in range(16)]
        nutr.append({"date": DAY, "calories": 1500.0, "proteines": 90.0, "estimated": True})
        cal = _ind(pn.compute_normals(DAY, [], nutr, today=TODAY), "calories")
        self.assertEqual((cal["reference_days"], cal["normal"], cal["value"]), (13, None, 1500.0))
        self.assertEqual(cal["reason"], "insufficient_history")
        hrv_rows = [dict(r, hrv=50.0 + i % 3) for i, r in enumerate(_rows("hrv", [0] * 16))]
        hrv = _ind(pn.compute_normals(DAY, hrv_rows, nutr, today=TODAY), "hrv")
        self.assertEqual(hrv["reference_days"], 16)                       # recovery jamais filtrée

    def test_every_indicator_present(self):
        keys = [i["key"] for i in pn.compute_normals(DAY, [], [], today=TODAY)["indicators"]]
        self.assertEqual(keys, ["sleep_hours", "sleep_quality", "hrv", "resting_hr", "hr_morning", "hr_evening",
                                "steps", "active_energy", "energy_pre", "fatigue_perceived", "spo2", "wrist_temp",
                                "calories", "proteines"])


if __name__ == "__main__":
    unittest.main()
