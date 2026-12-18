"""
Adapter: translates between old weights dict format and new exercise_logs table.

Old format (KV):
{
  "Bench Press": {
    "current_weight": 185.0,   # COMPUTED - dernier log de l'équipement du catalogue
    "last_reps": "6,6,5,5",    # COMPUTED - derive from latest history entry
    "history": [
      {"date": "2026-03-10", "weight": 185.0, "reps": "6,6,5,5", "1rm": 210.0}
    ]
  }
}

New format (relational): exercise_logs table with exercise_id FK, no computed fields.
"""
import db
import logging
from datetime import datetime, timezone, timedelta
from utils import _today_mtl as _today_local
from volume import calc_exercise_volume

_logger = logging.getLogger(__name__)


def _calc_1rm(weight, reps_str):
    """1RM estimate: Epley ≤10 reps, Brzycki >10 reps, 0 if >20 reps (too imprecise).

    Delegates to progression.estimate_1rm — single source of truth.
    Returns 0 when the estimate is unreliable (>20 reps) so callers treat 0
    as "no estimate available" rather than storing a dangerously wrong value.
    """
    try:
        if not weight or not reps_str:
            return 0
        from progression import estimate_1rm
        result = estimate_1rm(float(weight), str(reps_str))
        return result if result is not None else 0
    except Exception:
        return 0


def set_current_weight(data: dict, weight, equipment: str | None) -> dict:
    """Copie de l'entrée d'un exercice avec un nouveau poids actuel pour SON équipement du catalogue."""
    out = {**data, "current_weight": weight}
    if equipment:
        by = out.get("by_equipment") or {}
        out["by_equipment"] = {**by, equipment: {**by.get(equipment, {"last_reps": "", "history": []}),
                                                 "current_weight": weight}}
    return out


def load_weights(exercise_names: list[str] | None = None, limit_per: int = 20) -> dict:
    """
    Build the old weights dict from exercise_logs in a single bulk query.
    Returns {} if no history found (new user or empty DB).
    """
    try:
        if exercise_names:
            all_history = db.get_exercise_history_bulk(exercise_names, limit_per=limit_per)
        else:
            all_history = db.get_all_exercise_history(cutoff_days=180)
        if not isinstance(all_history, dict):
            return {}

        weights = {}
        for name, history_rows in all_history.items():
            if not isinstance(history_rows, list) or not history_rows:
                continue
            history = []
            for row in history_rows:
                if not isinstance(row, dict):
                    continue
                entry = {
                    "date":   row.get("date"),
                    "weight": row.get("weight"),
                    "reps":   row.get("reps"),
                }
                if entry["weight"] and entry["reps"]:
                    entry["1rm"] = _calc_1rm(entry["weight"], entry["reps"])
                if row.get("sets"):
                    entry["sets"] = row["sets"]
                # session_type porté depuis db_sessions.get_all_exercise_history —
                # consommé par restoreLogResults iOS pour filtrer par contexte de séance.
                if row.get("session_type"):
                    entry["session_type"] = row["session_type"]
                # Instantané du contexte de saisie (migration 127) : jamais comparer deux contextes.
                for k in ("weight_type", "bar_weight", "input_mode"):
                    if row.get(k) is not None:
                        entry[k] = row[k]
                # Lot 2 : variante (règle unique progression.log_variant), « compte / hors calcul »,
                # variante par défaut. Tous les logs restent dans `history` (fiche, reprise iOS).
                for k in ("variant", "counts", "in_curve"):
                    if k in row:
                        entry[k] = row[k]
                # Volume dérivé à la lecture : source unique côté client pour la
                # cible progressive-overload. Jamais persisté en DB (le schéma
                # exercise_logs n'a pas de colonne dédiée ; set_volume vit dans
                # sets_json). Fail loud si le calcul plante — l'entry sort sans
                # la clé, iOS traite l'absence comme "pas de cible".
                w_val = entry.get("weight")
                r_val = entry.get("reps")
                if w_val is not None and r_val is not None:
                    try:
                        entry["exercise_volume"] = calc_exercise_volume(
                            w_val, r_val, sets_json=row.get("sets")
                        )
                    except Exception as e:
                        _logger.warning(
                            "load_weights: exercise_volume calc failed for %s (date=%s): %s",
                            name, entry.get("date"), e
                        )
                history.append(entry)

            if not history:
                continue

            # Poids actuel PAR ÉQUIPEMENT (lot 3.1) : dernier log qui compte de la même variante.
            # Équipement absent d'ici = aucun pré-remplissage ; jamais le poids d'un autre.
            # ponytail: 5 séances suffisent au pré-remplissage et à la surcharge ; l'historique
            # complet reste dans `history`.
            by_equipment: dict = {}
            for e in history:
                if e.get("counts"):
                    v = by_equipment.setdefault(e["variant"], {"current_weight": e.get("weight") or 0,
                                                               "last_reps": e.get("reps") or "", "history": []})
                    if len(v["history"]) < 5:
                        v["history"].append(e)
            current = next((e for e in history if e.get("in_curve")), {})     # équipement du catalogue
            weights[name] = {
                "current_weight": current.get("weight") or 0,
                "last_reps":      current.get("reps") or "",
                "history":        history,
                "by_equipment":   by_equipment,
            }
            # Variante par défaut (= weight_type actuel du catalogue) : celle de la courbe.
            default = next((e["variant"] for e in history if e.get("in_curve")), None)
            if default is not None:
                weights[name]["variant"] = default

        return weights
    except Exception:
        return {}


def save_weights(weights: dict) -> bool:
    """
    Persist the most recent history entry per exercise to exercise_logs.
    Only writes history[0] — the entry that was just added or modified.
    """
    try:
        for exercise_name, ex_data in weights.items():
            if not isinstance(ex_data, dict):
                continue
            history = ex_data.get("history", [])
            if not history or not isinstance(history[0], dict):
                continue
            entry     = history[0]
            date      = entry.get("date")
            weight    = entry.get("weight")
            reps      = entry.get("reps")
            sets_json = entry.get("sets") or None
            if date and (weight is not None or reps is not None):
                db.upsert_exercise_log(date, exercise_name, weight, reps, sets_json=sets_json)
        return True
    except Exception:
        return False


def coaching_references(names):
    """Explicitly applied references only; classic workout routes opt in.

    Keep other consumers (including Day Composer) on their existing contract.
    A missing migration fails the classic read rather than returning stale values.
    """
    import db_core
    if not names: return {}
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Progression references unavailable")
    rows = db_core._client.table("exercises").select("name,weight_type,current_weight,default_scheme,progression_schemes").in_("name",list(names)).eq("progression_reference",True).is_("deleted_at","null").execute().data
    if rows is None: raise RuntimeError("Invalid reference response")
    return {r["name"]:r for r in rows}


def overlay_coaching_weights(weights, suggestions, references):
    """Run after automatic suggestions: an accepted reference owns the prefill."""
    for name, ref in references.items():
        if ref.get("current_weight") is not None:
            weights[name] = set_current_weight(weights.get(name, {"history": []}), ref["current_weight"], ref.get("weight_type"))
            for item in suggestions:
                if item.get("exercise") == name:
                    item["display"] = f"{ref['current_weight']:g} lbs (référence)"
