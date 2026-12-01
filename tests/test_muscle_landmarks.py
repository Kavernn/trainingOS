"""Lot 3 : une seule table de seuils (utils.MUSCLE_LANDMARKS), résolue aussi par nom d'affichage."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

from utils import MUSCLE_LANDMARKS, _LANDMARK_DISPLAY_FR, landmarks_for_muscle  # noqa: E402


def test_every_display_name_resolves_to_its_landmarks():
    for key, display in _LANDMARK_DISPLAY_FR.items():
        assert landmarks_for_muscle(display) == MUSCLE_LANDMARKS[key], display


def test_raw_aliases_still_resolve():
    assert landmarks_for_muscle("chest") == MUSCLE_LANDMARKS["chest"]
    assert landmarks_for_muscle("glutes") == MUSCLE_LANDMARKS["fessiers"]
    assert landmarks_for_muscle("Inconnu") is None


# Lot 3 — correctifs de correspondance (même classement que exercise_taxonomy_data).

def test_brachioradialis_counts_as_forearms():
    from utils import canonical_muscle_display
    assert canonical_muscle_display("Brachioradialis") == "Avant-bras"


def test_middle_trapezius_counts_as_trapezes():
    from utils import canonical_muscle_display
    assert canonical_muscle_display("Trapèze moyen") == "Trapèzes"
    assert landmarks_for_muscle("Trapèze moyen") == MUSCLE_LANDMARKS["trapezius"]


def test_hammer_and_reverse_curls_resolution():
    from analytics_adapter import _muscle_assignment
    rope = _muscle_assignment({"name": "Rope Hammer Curl", "muscle_group": "Avant-bras",
                               "muscle_specific": "Brachioradialis", "secondary_muscles": ["Biceps", "Brachial"]})
    assert rope.direct_muscles == ("Avant-bras",)
    assert rope.indirect_muscles == ("Biceps",)
    reverse = _muscle_assignment({"name": "Reverse curls", "muscle_group": "Avant-bras",
                                  "muscle_specific": "Brachioradialis", "secondary_muscles": []})
    assert reverse.direct_muscles == ("Avant-bras",)
    row = _muscle_assignment({"name": "Machine Chest Supported Row", "muscle_group": "Dos",
                              "muscle_specific": "Grand dorsal",
                              "secondary_muscles": ["Rhomboïdes", "Trapèze moyen", "Deltoïde postérieur", "Biceps"]})
    assert "Trapèzes" in row.indirect_muscles and "Trapèze moyen" not in row.indirect_muscles
