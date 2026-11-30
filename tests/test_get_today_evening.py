"""Tests get_today_evening — soir vide = aucune séance du soir (24 nov 2026).

4 cas :
 - evening vide + matin défini → None (plus d'héritage du matin)
 - evening Repos + matin défini → None
 - evening planifié → renvoie la séance du soir, matin ignoré
 - changement daté du soir → gagne sur le planning hebdomadaire
 - evening vide + matin Repos → renvoie None (vrai repos)

Refactor planner : get_today_evening route via sessions_for_date qui lit
directement db (_db.get_relational_week_schedule, _db.get_evening_week_schedule,
_db.get_planning_changes). Mock de ces 3 sources, pas de planner.get_today
ni planner.get_evening_schedule (surfaces plus utilisées par la route).
"""
import os
import sys
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import planner  # noqa: E402


# Lundi 2026-03-09 arbitraire — _today_mtl figé pour que sessions_for_date
# produise toujours day = "Lun".
_MONDAY = "2026-03-09"


def _patches(morning_schedule, evening_schedule, changes=None):
    """Patche les 3 sources DB consommées par sessions_for_date, plus la date."""
    def apply(stack):
        stack.enter_context(patch.object(planner, "get_today_date", return_value=_MONDAY))
        import db as _db
        stack.enter_context(patch.object(_db, "get_relational_week_schedule",
                                         return_value=morning_schedule))
        stack.enter_context(patch.object(_db, "get_evening_week_schedule",
                                         return_value=evening_schedule))
        stack.enter_context(patch.object(_db, "get_planning_changes", return_value=changes or {}))
    return apply


def _run(morning_schedule, evening_schedule, changes=None):
    from contextlib import ExitStack
    with ExitStack() as stack:
        _patches(morning_schedule, evening_schedule, changes)(stack)
        return planner.get_today_evening()


def test_evening_vide_renvoie_none():
    assert _run({"Lun": "Upper A"}, {}) is None


def test_evening_repos_renvoie_none():
    assert _run({"Lun": "Upper A"}, {"Lun": "Repos"}) is None


def test_evening_override_gagne():
    assert _run({"Lun": "Upper A"}, {"Lun": "Yoga"}) == "Yoga"


def test_les_deux_repos_renvoie_none():
    assert _run({"Lun": "Repos"}, {}) is None


def test_changement_date_du_soir_gagne():
    assert _run({"Lun": "Upper A"}, {"Lun": "Yoga"}, {_MONDAY: {"evening": "Upper A"}}) == "Upper A"


if __name__ == "__main__":
    test_evening_vide_renvoie_none()
    test_evening_repos_renvoie_none()
    test_evening_override_gagne()
    test_les_deux_repos_renvoie_none()
    print("OK — 4 cas soir validés")
