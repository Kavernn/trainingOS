import db
import uuid
from datetime import datetime, timezone, timedelta
from utils import _today_mtl


# ── Settings ─────────────────────────────────────────────────────────────────

def load_settings() -> dict:
    """Phase B2.5 : retour réduit à {objectif_proteines, nutrition_end_time}
    + telemetry TDEE lue depuis le profil. Les champs calories/glucides/
    lipides/day_type_targets ne sont plus émis — cible calorique = adaptative,
    suivi macros glucides/lipides coupé."""
    raw = db.get_nutrition_settings()
    if not isinstance(raw, dict):
        raw = {}
    prot = raw.get("objectif_proteines") or raw.get("protein_target") or 180
    return {
        "objectif_proteines": int(prot),
        "bmr_kcal":           raw.get("bmr_kcal"),
        "tdee_kcal":          raw.get("tdee_kcal"),
        "activity_factor":    raw.get("activity_factor"),
        "formula_used":       raw.get("formula_used"),
        "goal_phase":         raw.get("goal_phase"),
        "nutrition_end_time": str(raw.get("nutrition_end_time") or "")[:5] or None,
    }


def save_settings(objectif_proteines=None, nutrition_end_time: str | None = None):
    """Patch minimal : seuls les champs explicitement passés sont écrits.
    Les colonnes legacy (calorie_limit, glucides, lipides, day_type_targets,
    glucides_target, lipides_target) ne sont plus touchées par le handler —
    cible calorique = adaptative (compute_target_calories), macros glucides/
    lipides retirées du suivi. Phase 2 B2.1."""
    patch: dict = {}
    if objectif_proteines is not None:
        patch["protein_target"] = int(objectif_proteines)
    if nutrition_end_time is not None:
        patch["nutrition_end_time"] = nutrition_end_time
    if patch:
        db.update_nutrition_settings(patch)


def _get_day_intensity(date: str | None = None, *, strict: bool = False) -> tuple[str, str]:
    """Type de journée nutrition (heavy | moderate | light | rest) = type de séance choisi par
    Vince (program_sessions.session_type, migration 120), jamais deviné par le nom.
    Séance loggée du matin d'abord (bonus hors programme → type de la séance prévue, sinon
    moderate : jamais rest), sinon séance prévue (matin puis soir), sinon rest.
    recovery → rest. Le planning historique est celui du programme actif (pas d'archive).
    Strict callers must never turn failed planning reads into a moderate target.
    """
    try:
        from planner import (load_program, sessions_for_date, get_today_date,
                             program_session_type, logged_session_type)

        target_date = date or get_today_date()
        actual = db.get_workout_session_by_type(target_date, "morning")
        program = load_program()
        if strict and not program:
            raise ValueError("Programme actif indisponible")
        morning, evening = sessions_for_date(target_date, program)
        planned = [p for p in (None if morning == "Repos" else morning, evening) if p]
        logged = (actual or {}).get("session_name")
        if logged:
            session_name, session_type = logged, logged_session_type(logged, planned, program)
        elif planned:
            session_name, session_type = planned[0], program_session_type(planned[0], program)
        else:
            return "rest", ""
        return ("rest" if session_type == "recovery" else session_type), session_name
    except Exception:
        if strict:
            raise
        return "moderate", ""


def resolve_daily_target(date: str) -> dict:
    """Calories = cible adaptative unique (tdee.compute_target_calories).
    Protéines = objectif fixe (settings). Glucides/lipides retirés du retour
    (phase B2.3 : plus consommés par le client, le suivi macros a été coupé)."""
    import math
    from datetime import date as calendar_date

    if calendar_date.fromisoformat(date).isoformat() != date:
        raise ValueError("Date invalide")
    day_type, session = _get_day_intensity(date, strict=True)
    settings = db.get_nutrition_settings()
    if not isinstance(settings, dict):
        raise ValueError("Réglages nutrition indisponibles")

    prot_raw = settings.get("objectif_proteines") or settings.get("protein_target")
    try:
        prot = float(prot_raw)
    except (TypeError, ValueError):
        raise ValueError("Cibles nutrition non configurées")
    if not math.isfinite(prot) or prot <= 0:
        raise ValueError("Cibles nutrition invalides")

    from tdee import compute_target_calories
    adaptive_cal = compute_target_calories(date)
    if adaptive_cal is None:
        raise ValueError("Historique TDEE insuffisant (<7j) — cible adaptative indisponible")

    return {
        "date": date, "day_type": day_type, "workout_label": session,
        "calories": float(adaptive_cal),
        "proteines": prot,
    }


# ── Entries ───────────────────────────────────────────────────────────────────

def get_today_entries() -> list:
    today = _today_mtl()
    return db.get_nutrition_entries(today)


def get_today_totals() -> dict:
    entries = get_today_entries()
    return {
        "calories":  round(sum(e.get("calories", 0) for e in entries)),
        "proteines": round(sum(e.get("proteines", 0) for e in entries), 1),
        "glucides":  round(sum(e.get("glucides",  0) for e in entries), 1),
        "lipides":   round(sum(e.get("lipides",   0) for e in entries), 1),
    }


def add_entry(nom: str, calories: float, proteines: float = 0,
              glucides: float = 0, lipides: float = 0, meal_type: str = None,
              source: str = "manual", date: str | None = None,
              pct_calories_declared: float | None = None,
              pct_proteines_declared: float | None = None,
              target_calories_snapshot: int | None = None,
              target_proteines_snapshot: int | None = None,
              forced_real: bool = False, heure: str | None = None) -> dict:
    """heure = « HH:MM » de la saisie (rejeu hors ligne : heure d'origine), sinon maintenant."""
    now_mtl = datetime.now(timezone.utc)
    try:
        from zoneinfo import ZoneInfo
        now_mtl = datetime.now(ZoneInfo("America/Montreal"))
    except Exception:
        pass
    if calories == 0 and (proteines > 0 or glucides > 0 or lipides > 0):
        calories = proteines * 4 + glucides * 4 + lipides * 9
    entry = {
        "id":        str(uuid.uuid4()),
        "date":      date or _today_mtl(),
        "nom":       nom,
        "calories":  round(calories),
        "proteines": round(proteines, 1),
        "glucides":  round(glucides,  1),
        "lipides":   round(lipides,   1),
        "heure":     heure or now_mtl.strftime("%H:%M"),
        "source":    source,
    }
    if meal_type:
        entry["meal_type"] = meal_type
    if pct_calories_declared is not None:
        entry["pct_calories_declared"] = float(pct_calories_declared)
    if pct_proteines_declared is not None:
        entry["pct_proteines_declared"] = float(pct_proteines_declared)
    if target_calories_snapshot is not None:
        entry["target_calories_snapshot"] = int(target_calories_snapshot)
    if target_proteines_snapshot is not None:
        entry["target_proteines_snapshot"] = int(target_proteines_snapshot)
    if forced_real:
        entry["forced_real"] = True
    return db.insert_nutrition_entry(entry)


def delete_entry(entry_id: str) -> bool:
    return db.delete_nutrition_entry(entry_id)


def get_recent_days(n: int = 7) -> list:
    return db.get_nutrition_entries_recent(n)


# ── Retroactive estimate ─────────────────────────────────────────────────────

_ESTIMATE_MAX_PCT = 200  # borne haute permissive (surestimation possible)


class RealMealsExist(Exception):
    """Le jour a des repas réels (manual, scan) : l'estimation ne les écrase que sur replace=True."""
    def __init__(self, count: int):
        self.count = count
        super().__init__(f"Ce jour a déjà {count} repas saisi{'s' if count > 1 else ''}")


def replace_day_with_estimate(pct_calories: float, pct_proteines: float, *,
                              date: str | None = None, calories=None, proteines=None,
                              replace: bool = False, real: bool = False) -> dict:
    """Keep replacement semantics; explicit-date clients persist their visible estimate.

    Legacy percentage-only clients resolve the recovered day's configured target.
    All validation precedes the existing delete/insert sequence.
    Lot 6b : des repas réels (toute source autre que estimated_percent) ne sont jamais
    supprimés sans replace=True (sinon RealMealsExist) ; real=True → forced_real (« ce sont
    mes vrais chiffres » : le jour n'est plus estimé).
    """
    if not isinstance(replace, bool) or not isinstance(real, bool):
        raise ValueError("replace et real doivent être des booléens")
    for name, v in (("pct_calories", pct_calories), ("pct_proteines", pct_proteines)):
        if not (0 <= v <= _ESTIMATE_MAX_PCT):
            raise ValueError(f"{name} hors bornes [0, {_ESTIMATE_MAX_PCT}] : {v}")

    from datetime import date as _date, timedelta
    yesterday = (_date.fromisoformat(_today_mtl()) - timedelta(days=1)).isoformat()

    if date is not None:
        if not isinstance(date, str) or _date.fromisoformat(date).isoformat() != date or date > yesterday:
            raise ValueError("La date doit être une journée passée")
        yesterday = date
    # Snapshots : écrits seulement si la cible du jour est résolue ici
    # (branche implicite). En explicite, le client fournit cal/prot directs,
    # on ne peut pas inférer quelle cible il avait affichée → NULL.
    target_cal_snapshot: int | None = None
    target_prot_snapshot: int | None = None

    if calories is not None or proteines is not None:
        import math
        if date is None:
            raise ValueError("Date requise pour une estimation explicite")
        try:
            cal, prot = float(calories), float(proteines)
        except (TypeError, ValueError):
            raise ValueError("Estimation invalide")
        if not (math.isfinite(cal) and math.isfinite(prot) and 0 <= cal <= 100000 and 0 <= prot <= 10000):
            raise ValueError("Estimation hors bornes")
    else:
        target = resolve_daily_target(yesterday)
        cal = round(target["calories"] * pct_calories / 100)
        prot = round(target["proteines"] * pct_proteines / 100, 1)
        target_cal_snapshot = int(round(target["calories"]))
        target_prot_snapshot = int(round(target["proteines"]))

    # Conversion 0-100 → ratio 0-1 côté backend uniquement (contrat API inchangé).
    pct_cal_ratio  = float(pct_calories)  / 100.0
    pct_prot_ratio = float(pct_proteines) / 100.0

    # Lecture stricte : une erreur base ne vaut jamais « aucun repas réel ».
    real_meals = [e for e in db.get_nutrition_entries(yesterday, strict=True)
                  if e.get("source") != "estimated_percent"]
    if real_meals and not replace:
        raise RealMealsExist(len(real_meals))

    if not db.delete_nutrition_entries_for_date(yesterday):
        raise ValueError(
            f"delete_nutrition_entries_for_date({yesterday}) a échoué — "
            "état inchangé, réessaie plus tard"
        )

    try:
        entry = add_entry(
            nom="Estimation rétroactive",
            calories=cal, proteines=prot,
            source="estimated_percent", date=yesterday,
            pct_calories_declared=pct_cal_ratio,
            pct_proteines_declared=pct_prot_ratio,
            target_calories_snapshot=target_cal_snapshot,
            target_proteines_snapshot=target_prot_snapshot,
            forced_real=real,
        )
    except Exception as e:
        raise ValueError(
            f"delete OK mais insert échoué pour {yesterday} — journée à 0 : {e}"
        ) from e

    return {
        "date":      yesterday,
        "calories":  cal,
        "proteines": prot,
        "entry":     entry,
    }
