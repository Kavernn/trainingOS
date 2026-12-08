"""Catalogue (C3) — mise en forme serveur : tous les libellés que l'app affiche viennent d'ici.

Module pur (aucun accès base) : les routes lui passent les lignes déjà lues.
"""
from __future__ import annotations

from exercise_taxonomy import GROUPS, PATTERNS

EQUIPMENT_LABELS = {
    "barbell": "Barre", "landmine": "Landmine", "dumbbell": "Haltères", "cable_single": "Câble",
    "cable_double": "Câble ×2", "machine": "Machine", "press": "Presse", "fixed_weight": "Poids fixe",
    "bodyweight": "Poids du corps", "endurance": "Sans charge",
}
PROFILE_LABELS = {
    "compound_heavy": "Lourd", "compound_hypertrophy": "Hypertrophie",
    "isolation": "Isolation", "endurance": "Endurance",
}
_FAMILY_COMPOUND = {"push_horizontal", "push_vertical", "pull_horizontal", "pull_vertical",
                    "squat", "hinge", "unilateral_leg", "press_machine"}


def movement_family(pattern: str) -> str:
    if pattern in _FAMILY_COMPOUND:
        return "Polyarticulaire"
    if pattern.startswith("isolation_") or pattern == "accessory_wrist":
        return "Isolation"
    return "Gainage et autres"


def prescription(scheme: str | None) -> str | None:
    return scheme.strip().replace("x", "×", 1) if scheme and scheme.strip() else None


def profile(row: dict) -> dict | None:
    """Badge stocké (écrit par deduce_load_profile) ; explosif sans badge → « Explosif »."""
    key = row.get("load_profile")
    if key in PROFILE_LABELS:
        return {"key": key, "label": PROFILE_LABELS[key]}
    if row.get("tracking_type") == "plyo":
        return {"key": "explosive", "label": "Explosif"}
    return None


def subtitle(row: dict) -> str:
    parts = [EQUIPMENT_LABELS.get(row.get("weight_type")), PATTERNS.get(row.get("movement_pattern")),
             prescription(row.get("default_scheme"))]
    return " · ".join(p for p in parts if p)


def catalogue_item(name: str, row: dict, aliases: list[str], active_sessions: list[str]) -> dict:
    return {
        "id": row.get("id"), "name": name, "aliases": aliases,
        "muscle_group": row.get("muscle_group"), "equipment": row.get("weight_type"),
        "movement": row.get("movement_pattern"), "subtitle": subtitle(row),
        "profile": profile(row), "active_sessions": active_sessions,
    }


def build_catalogue(exercises: dict, replaced: list[dict], active_program: dict | None,
                    active_sessions: dict) -> dict:
    """exercises {nom: ligne active} ; replaced [{name, replaced_by}] ; active_sessions {séance: {exercice: scheme}}."""
    by_id = {row.get("id"): name for name, row in exercises.items()}
    aliases: dict[str, list[str]] = {name: [] for name in exercises}
    for r in replaced:
        target = by_id.get(r.get("replaced_by"))
        if target:
            aliases[target].append(r["name"])
    for name, row in exercises.items():
        if row.get("alternate_name"):
            aliases[name].append(row["alternate_name"])
    sessions_of: dict[str, list[str]] = {}
    for session, exos in active_sessions.items():
        for ex in exos:
            sessions_of.setdefault(ex, []).append(session)
    items = [catalogue_item(n, r, sorted(aliases[n]), sorted(sessions_of.get(n, [])))
             for n, r in sorted(exercises.items(), key=lambda kv: kv[0].casefold())]
    used_groups = {r.get("muscle_group") for r in exercises.values()}
    used_eq = {r.get("weight_type") for r in exercises.values()}
    used_mv = {r.get("movement_pattern") for r in exercises.values()}
    return {
        "active_program": active_program,
        "filters": {
            "muscles": [{"key": g, "label": g} for g in GROUPS if g in used_groups],
            "equipment": [{"key": k, "label": v} for k, v in EQUIPMENT_LABELS.items() if k in used_eq],
            "movements": [{"key": k, "label": v, "family": movement_family(k)}
                          for k, v in PATTERNS.items() if k in used_mv],
        },
        "exercises": items,
    }
