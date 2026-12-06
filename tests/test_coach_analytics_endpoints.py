"""
Tests: doctrine anti-fantôme — endpoints /api/mesocycle_status et /api/overtraining_risk.

Le contrat :
  - mesocycle_status : phase=null + reason ("no_cycle_start"|"error") quand aucun
    cycle réel ; JAMAIS de phase calendaire inventée.
  - overtraining_risk : data_coverage (0-4 sources évaluables) +
    insufficient_data=True SEULEMENT à coverage 0 (seul cas indistinguable
    d'un vrai "low").

Ancre : CLAUDE.md « Anti-fantôme backend », correction juillet 2026.
"""
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from unittest.mock import MagicMock, patch
from conftest import BaseRouteTest, TODAY


class _MtlBaseTest(BaseRouteTest):
    """conftest patches planner.get_today_date mais pas utils._today_mtl.
    Ces 2 endpoints utilisent _today_mtl → on le patche dans le namespace
    d'analytics_load (import direct)."""

    def setUp(self):
        super().setUp()
        self._mtl_patch = patch("routes.analytics_load._today_mtl", return_value=TODAY)
        self._mtl_patch.start()
        # get_mesocycle_info appelle utils._today_mtl directement — même TODAY requis
        self._utils_mtl_patch = patch("utils._today_mtl", return_value=TODAY)
        self._utils_mtl_patch.start()

    def tearDown(self):
        self._utils_mtl_patch.stop()
        self._mtl_patch.stop()
        super().tearDown()


# ── Garde anti-régression : la vraie API existe dans db ─────────────────────
# Sans cette garde, MagicMock accepte silencieusement N'IMPORTE quel attribut,
# masquant les typos comme get_active_program (n'existait pas, prod throw
# AttributeError capturé par try/except → phase:null en permanence).

class TestDbCycleStartDateExists(BaseRouteTest):
    def test_get_cycle_start_date_is_real_attribute(self):
        db_mod = sys.modules["db"]
        self.assertTrue(hasattr(db_mod, "get_cycle_start_date"),
                        "db.get_cycle_start_date manquant — mesocycle_status ne peut pas lire le cycle")
        self.assertTrue(callable(getattr(db_mod, "get_cycle_start_date")))


# ── /api/mesocycle_status ────────────────────────────────────────────────────

class TestMesocycleStatusNoCycle(_MtlBaseTest):
    """Absence explicite : ni active_program, ni deload historique."""

    def test_no_deload_no_active_program_returns_phase_null(self):
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(return_value=None)

        r = self.get("/api/mesocycle_status")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertIsNone(payload["phase"])
        self.assertEqual("no_cycle_start", payload["reason"])
        self.assertIn("current_week", payload)
        # Aucun champ fantôme (phase_label, description, icon...) dans ce cas
        for ghost_key in ("phase_label", "description", "icon", "rpe_target", "vol_guidance"):
            self.assertNotIn(ghost_key, payload)


class TestGetMesocycleInfoNoPhantom(_MtlBaseTest):
    """Lot 0 point 5 : plus de date fantôme 2026-04-25 — pas de date = pas de mésocycle."""

    def test_no_cycle_start_returns_none(self):
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(return_value=None)
        from utils import get_mesocycle_info
        self.assertIsNone(get_mesocycle_info())

    def test_cycle_start_returns_week_and_phase(self):
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(return_value="2026-02-21")
        from utils import get_mesocycle_info
        info = get_mesocycle_info()
        self.assertEqual(4, info["week"])  # 21 j → S4
        self.assertEqual("intensification", info["phase"])


class TestMesocycleStatusActiveProgram(_MtlBaseTest):
    """Cycle réel via active_program.cycle_start_date → phase valide (chemin nominal)."""

    def test_active_program_cycle_start_returns_valid_phase(self):
        db_mod = sys.modules["db"]
        # Cycle démarré il y a 3 semaines → week_in_cycle=3 → phase "intensification"
        db_mod.get_cycle_start_date = MagicMock(return_value="2026-02-21")  # ~3 semaines avant TODAY=2026-03-14

        r = self.get("/api/mesocycle_status")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertIsNotNone(payload["phase"])
        self.assertEqual("intensification", payload["phase"])
        self.assertEqual(3, payload["weeks_since_deload"])
        self.assertIn("phase_label", payload)
        self.assertNotIn("reason", payload)


class TestMesocycleStatusDeloadSessionIsMetadata(_MtlBaseTest):
    """Doctrine 2026-11 : une séance nommée 'Deload' n'est PLUS source de
    cycle_start — seul deload_periods compte. La séance remonte en
    last_deload_date (métadata UI) mais sans cycle_start → phase=null."""

    def test_deload_session_without_period_has_null_phase(self):
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(return_value=None)
        self.store["sessions"]["2026-02-28"] = {
            "rpe": 5, "comment": "", "session_name": "Deload semaine récup",
        }

        r = self.get("/api/mesocycle_status")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertIsNone(payload["phase"])
        self.assertEqual("no_cycle_start", payload["reason"])


class TestMesocycleStatusActiveProgramError(_MtlBaseTest):
    """Exception à la lecture active_program + pas de fallback → phase=null + reason='error'."""

    def test_active_program_exception_fails_loud(self):
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(side_effect=RuntimeError("db timeout"))

        r = self.get("/api/mesocycle_status")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertIsNone(payload["phase"])
        self.assertEqual("error", payload["reason"])


class TestMesocycleStatusBeyondS11(_MtlBaseTest):
    """Doctrine 2026-11 : plus de 'cycle_complete' calendaire. S11+ sans décharge
    active → Peak prolongé, libellé honnête 'Peak · semaine N'. Le cycle ne se
    ferme qu'au geste décharge (deload_periods) — pas par semaine calendaire."""

    def test_beyond_week_11_extends_peak(self):
        db_mod = sys.modules["db"]
        # Cycle démarré il y a 12 semaines → week=13 → Peak prolongé
        db_mod.get_cycle_start_date = MagicMock(return_value="2025-12-20")

        r = self.get("/api/mesocycle_status")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertEqual("peak",             payload["phase"])
        self.assertEqual("Peak · semaine 13", payload["phase_label"])
        self.assertFalse(payload["is_deload_today"])
        self.assertNotIn("reason", payload)


class TestMesocycleStatusFivePhases(_MtlBaseTest):
    """Doctrine 2026-11 : cycle_start = fin de la dernière décharge terminée,
    sinon programs.cycle_start_date. phase='deload' seulement si is_deload_day.
    TODAY = 2026-03-14 (conftest)."""

    def _phase_for(self, cycle_start: str) -> str:
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(return_value=cycle_start)
        r = self.get("/api/mesocycle_status")
        return self.json(r)["phase"]

    def test_s1_maps_to_accumulation(self):
        self.assertEqual("accumulation", self._phase_for("2026-03-14"))

    def test_s3_maps_to_intensification(self):
        self.assertEqual("intensification", self._phase_for("2026-02-28"))

    def test_s5_maps_to_force(self):
        self.assertEqual("force", self._phase_for("2026-02-14"))

    def test_s9_maps_to_peak(self):
        self.assertEqual("peak", self._phase_for("2026-01-17"))

    def test_s11_no_deload_stays_peak(self):
        # S11 sans décharge active → Peak prolongé (plus de 'deload' calendaire)
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(return_value="2026-01-03")  # 10 sem avant TODAY
        r = self.get("/api/mesocycle_status")
        payload = self.json(r)
        self.assertEqual("peak",              payload["phase"])
        self.assertEqual("Peak · semaine 11", payload["phase_label"])


class TestMesocycleStatusActiveDeloadWins(_MtlBaseTest):
    """Une deload_period active force phase='deload' quelle que soit la semaine.
    Source unique = is_deload_day (même prédicat que Stats / DNA)."""

    def test_active_deload_in_s7_returns_deload(self):
        db_mod = sys.modules["db"]
        db_mod.get_cycle_start_date = MagicMock(return_value="2026-02-07")  # ~S6-S7
        # Décharge en cours : started_at hier, scheduled_end dans 6j, completed_at=None
        self.store["deload_periods"] = [{
            "started_at":    "2026-03-13",
            "scheduled_end": "2026-03-20",
            "completed_at":  None,
            "reason":        "fatigue",
            "duration_days": 7,
        }]

        r = self.get("/api/mesocycle_status")
        payload = self.json(r)
        self.assertEqual("deload", payload["phase"])
        self.assertTrue(payload["is_deload_today"])


class TestMesocycleStatusDeloadRestartsCycle(_MtlBaseTest):
    """Fin d'une décharge terminée → nouveau cycle en S1 (cycle_start redéfini
    à completed_at, ignorant programs.cycle_start_date antérieur)."""

    def test_completed_deload_resets_to_s1(self):
        db_mod = sys.modules["db"]
        # cycle_start historique très ancien (serait >>S11 en calendaire)
        db_mod.get_cycle_start_date = MagicMock(return_value="2025-10-01")
        # Décharge terminée hier → aujourd'hui = premier jour du nouveau cycle (S1)
        self.store["deload_periods"] = [{
            "started_at":    "2026-03-06",
            "scheduled_end": "2026-03-13",
            "completed_at":  "2026-03-13",
            "reason":        "fatigue",
            "duration_days": 7,
        }]

        r = self.get("/api/mesocycle_status")
        payload = self.json(r)
        self.assertEqual("accumulation", payload["phase"])
        self.assertEqual("S1-S2",        payload["phase_label"])
        self.assertEqual(1,               payload["week_in_cycle"])


# ── /api/overtraining_risk ───────────────────────────────────────────────────

class TestOvertrainingRiskInsufficient(_MtlBaseTest):
    """coverage=0 : aucune source évaluable → insufficient_data=True."""

    def test_all_sources_absent_marks_insufficient(self):
        db_mod = sys.modules["db"]
        db_mod.get_mood_logs = MagicMock(return_value=[])
        # Fixture par défaut : recovery_log vide, sessions=2 avec RPE mais <2 dans les 7j
        # → RPE trend non évaluable, mood vide, HRV baseline sans data, recovery today absent

        r = self.get("/api/overtraining_risk")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertEqual(0, payload["data_coverage"])
        self.assertTrue(payload["insufficient_data"])
        # Payload "low" reste présent mais l'iOS saura l'ignorer via insufficient_data
        self.assertEqual("low", payload["level"])
        self.assertEqual(0, payload["risk_score"])


class TestOvertrainingRiskPartialCoverage(_MtlBaseTest):
    """coverage>=1 : au moins une source évaluable → insufficient_data=False."""

    def test_recovery_only_marks_evaluable(self):
        db_mod = sys.modules["db"]
        db_mod.get_mood_logs = MagicMock(return_value=[])
        # Ajouter une recovery pour aujourd'hui — la source "recovery" devient évaluable.
        self.store["recovery_log"] = [{
            "date": TODAY, "sleep_hours": 7.5, "sleep_quality": 4,
            "hrv": 55, "resting_hr": 62, "soreness": 2,
        }]

        r = self.get("/api/overtraining_risk")
        self.assertEqual(200, r.status_code)
        payload = self.json(r)
        self.assertGreaterEqual(payload["data_coverage"], 1)
        self.assertFalse(payload["insufficient_data"])



class TestOvertrainingRiskRecoveryFromReadiness(_MtlBaseTest):
    """Lot 5c : le critère « récupération » lit la readiness persistée du jour (readiness_daily)."""

    def setUp(self):
        super().setUp()
        sys.modules["db"].get_mood_logs = MagicMock(return_value=[])

    def test_low_readiness_today_raises_risk(self):
        with patch.object(sys.modules["db"], "get_readiness_history",
                          return_value=[{"date": "2026-01-01", "score": 90}, {"date": TODAY, "score": 35}]):
            payload = self.json(self.get("/api/overtraining_risk"))
        self.assertEqual(35, payload["detail"]["recovery_score"])
        self.assertIn("Récupération faible (35/100)", payload["flags"])

    def test_no_readiness_today_is_not_evaluated(self):
        with patch.object(sys.modules["db"], "get_readiness_history",
                          return_value=[{"date": "2026-01-01", "score": 20}]):
            payload = self.json(self.get("/api/overtraining_risk"))
        self.assertNotIn("recovery_score", payload["detail"])


if __name__ == "__main__":
    import unittest
    unittest.main(verbosity=2)
