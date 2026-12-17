import db


def load_inventory() -> dict | None:
    """Returns {name: {type, default_scheme, increment, bar_weight, ...}}

    Source unique : table Supabase `exercises`.
    Returns None on connection error — callers must NOT overwrite data based on a None result.
    Returns {} if the table is genuinely empty.
    """
    try:
        result = db.get_exercises()
        return result  # None on error, {} on empty, dict on success
    except Exception:
        return None


def save_inventory(inv: dict) -> bool:
    """Persist the full inventory dict to the exercises table (source unique)."""
    success = True
    try:
        for name, info in inv.items():
            if isinstance(info, dict):
                db.upsert_exercise({**info, "name": name})
        # Delete exercises removed from inv
        try:
            current = db.get_exercises()
            if isinstance(current, dict):
                for name in list(current.keys()):
                    if name not in inv:
                        db.delete_exercise_by_name(name)
        except Exception:
            pass
    except Exception:
        success = False
    return success


def rename_inventory_exercise(old_name: str, new_name: str, info: dict = None):
    """Rename an exercise in the Supabase exercises table.
    If old_name doesn't exist yet (never upserted), insert new_name directly.
    """
    renamed = db.rename_exercise_table(old_name, new_name)
    if not renamed:
        # old_name not in Supabase — upsert new_name directly
        entry = info or {"type": "machine", "increment": 5}  # sans défaut de catalogue inventé
        db.upsert_exercise({**entry, "name": new_name})


def add_exercise(name: str, info: dict):
    """Insert or update an exercise in the Supabase exercises table."""
    db.upsert_exercise({**info, "name": name})


def calculate_plates(total: float, bar: float = 45.0) -> list:
    if total <= bar:
        return []
    side   = (total - bar) / 2
    plates = [45, 35, 25, 10, 5, 2.5]
    result = []
    temp   = round(float(side), 2)
    for p in plates:
        while temp >= p:
            result.append(p)
            temp = round(temp - p, 2)
    return result


def attach_load_metadata(weights: dict, inventory: dict) -> None:
    """Carry catalog bar configuration with existing per-exercise weight data.

    Totals and history remain untouched; no weight is inferred from a bar.
    """
    for name, info in inventory.items():
        # Trap bar : total = ×2 + poids de la barre du catalogue (barre droite : 45 fixe côté app).
        if info.get("weight_type") == "trap_bar" and info.get("bar_weight"):
            weights.setdefault(name, {})["bar_weight"] = float(info["bar_weight"])
