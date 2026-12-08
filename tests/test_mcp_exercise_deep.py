"""C6c : get_exercise_deep lit la fiche du Catalogue (?include=sets), plus /api/exercise_detail."""
import asyncio
import importlib.util
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import patch


def _load_server():
    fastmcp = types.ModuleType("mcp.server.fastmcp")
    fastmcp.FastMCP = lambda *a, **k: types.SimpleNamespace(tool=lambda *a, **k: (lambda f: f))
    stubs = {"mcp": types.ModuleType("mcp"), "mcp.server": types.ModuleType("mcp.server"),
             "mcp.server.fastmcp": fastmcp}
    with patch.dict(sys.modules, stubs):
        spec = importlib.util.spec_from_file_location("mcp_server_c6c",
                                                      Path(__file__).parent.parent / "mcp" / "server.py")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
    return mod


class TestExerciseDeep(unittest.TestCase):
    def test_reads_card_with_sets(self):
        srv = _load_server()
        calls = []
        card = {"performance": {"kind": "e1rm", "label": "e1RM estimé", "current": 230, "best": 250},
                "programs": [{"name": "P", "active": True, "sessions": [{"name": "Push A", "prescription": "3×8"}]}],
                "history_detail": [
                    {"date": "2099-01-02", "summary": "185 lb × 8, 8", "rpe": 8.5, "value": 230, "value_text": "230 lb",
                     "from_name": None},
                    {"date": "2099-01-01", "summary": "180 lb × 8", "rpe": None, "value": 225, "value_text": "225 lb",
                     "from_name": "Flat Bench"}]}

        async def fake_fetch(client, path, params=None):
            calls.append((path, params))
            if path == "/api/catalogue":
                return {"exercises": [{"id": "x1", "name": "Bench Press", "aliases": ["Développé couché"]}]}
            if path == "/api/exercises/x1":
                return card
            return {"_error": "hors test"}

        with patch.object(srv, "_fetch", fake_fetch):
            out = asyncio.run(srv.get_exercise_deep("développé couché", days=36500))
        self.assertIn(("/api/exercises/x1", {"include": "sets"}), calls)
        self.assertNotIn("/api/exercise_detail", [c[0] for c in calls])
        for text in ("e1RM actuel  : 230 lbs", "PR all-time  : 250 lbs", "Présent dans : Push A",
                     "2099-01-02  185 lb × 8, 8  RPE 8.5  → 230 lb", "(ex-Flat Bench)", "Trend e1RM période : +5"):
            self.assertIn(text, out)

    def test_unknown_exercise_is_explicit(self):
        srv = _load_server()

        async def fake_fetch(client, path, params=None):
            return {"exercises": []} if path == "/api/catalogue" else {"_error": "x"}

        with patch.object(srv, "_fetch", fake_fetch):
            out = asyncio.run(srv.get_exercise_deep("Inconnu"))
        self.assertIn("absent du catalogue", out)
