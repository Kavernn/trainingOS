"""Suggestions de progression : partent de la prescription de CETTE séance, jamais du
default_scheme du catalogue (décision Vince 2026-12-13)."""
from unittest.mock import patch

import smart_progression as sp


def _captured(session_schemes):
    seen = {}
    def fake(name, log, prev, info, hist, *a, **k):
        seen[name] = info["default_scheme"]
    info = {"Row": {"load_profile": "compound_hypertrophy", "default_scheme": "3x8-12"}}
    weights = {"Row": {"history": [{"weight": 130, "reps": "8,8,8", "in_curve": True},
                                   {"weight": 110, "reps": "12,12,12", "in_curve": True}]}}
    with patch.object(sp, "_suggest_for_exercise", side_effect=fake):
        sp.generate_exercise_suggestions_bulk(["Row"], weights, info, session_schemes)
    return seen["Row"]


def test_suggestion_uses_session_prescription_not_catalogue():
    assert _captured({"Row": "3x6-10"}) == "3x6-10"


def test_exercise_absent_from_session_gets_no_scheme_never_catalogue():
    assert _captured({}) == ""
