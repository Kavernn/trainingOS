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
