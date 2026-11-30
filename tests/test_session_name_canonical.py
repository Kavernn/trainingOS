"""Règle unique de normalisation des noms de séance (cas partagés avec l'app iOS)."""
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from session_names import canonical_session_name  # noqa: E402

CASES = json.loads((Path(__file__).parent / "fixtures/session_name_canonical.json").read_text())["cases"]


def test_shared_cases():
    for raw, expected in CASES:
        assert canonical_session_name(raw) == expected, raw


def test_none_is_empty():
    assert canonical_session_name(None) == ""
