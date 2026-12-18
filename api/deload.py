# deload.py
import json
import logging
from pathlib import Path
from sessions import load_sessions
import db as _db
from utils import _today_mtl

logger = logging.getLogger("trainingos")


BASE_DIR      = Path(__file__).parent
DATA_FILE     = BASE_DIR / "data" / "weights.json"
DELOAD_FILE   = BASE_DIR / "data" / "deload.json"

STAGNATION_THRESHOLD  = 3    # 2-3 séances consensus littérature (Israetel, Zourdos) — aligné sur smart_progression.py
RPE_FATIGUE_THRESHOLD = 8.5  # RPE moyen au dessus de ça = fatigue
DELOAD_WEIGHT_FACTOR  = 0.90 # -10% max sur le poids (maintien des adaptations neurales)
DELOAD_SETS_FACTOR    = 0.50 # -50% des sets (réduction du volume = mécanisme réel du deload)

# Prescriptions différenciées selon le type de fatigue (Meeusen et al. 2013, ECSS/ACSM consensus)
_DELOAD_PRESCRIPTION = {
    "peripheral": {
        "weight_factor":          0.90,   # -10% — maintien neural
        "sets_factor":            0.50,   # -50% volume
        "duration_days":          7,
        "exclude_compound_heavy": False,
    },
    "central": {
        "weight_factor":          0.65,   # -35% — le SNC a besoin de repos
        "sets_factor":            0.40,   # -60% volume
        "duration_days":          10,
        "exclude_compound_heavy": True,   # éviter la stimulation neurale lourde
    },
    "overreaching": {
        "weight_factor":          0.0,    # repos complet
        "sets_factor":            0.0,
        "duration_days":          14,
        "exclude_compound_heavy": True,
    },
}

_DELOAD_WEEKS_BY_LEVEL = {
    "beginner":      8,  # Israetel : 6-8 semaines (learning curve + dommages sans RBE)
    "intermediate":  6,  # recommandation principale (Israetel, Baker)
    "advanced":      4,  # charge élevée → deload plus fréquent
}
_DELOAD_WEEKS_DEFAULT = 6   # profil intermédiaire = cas le plus courant


def _planned_deload_weeks() -> int:
    """Retourne l'intervalle de deload planifié selon training_experience du profil user."""
    try:
        from user_profile import load_user_profile
        level = (load_user_profile().get("training_experience") or "").lower()
        return _DELOAD_WEEKS_BY_LEVEL.get(level, _DELOAD_WEEKS_DEFAULT)
    except Exception:
        return _DELOAD_WEEKS_DEFAULT


# ─────────────────────────────────────────────────────────────
# DÉTECTION STAGNATION PAR EXERCICE
# ─────────────────────────────────────────────────────────────

SIGNAL_WINDOW_DAYS = 42   # les 3 séances utilisées datent des 6 dernières semaines


def signal_weights(weights: dict, today: str | None = None) -> dict | None:
    """Exercices éligibles aux signaux stagnation / chute de 1RM (même filtre pour les deux) :
    - exercice du programme ACTIF ;
    - force chargée : suivi en reps, hors poids du corps (mobilité / temps / plyo ont un
      autre suivi) et séances avec poids (1RM estimé présent) ;
    - 3 séances dans les SIGNAL_WINDOW_DAYS derniers jours.
    Retourne {exercice: {"history": 3 dernières séances}}. Programme ou catalogue
    illisible ⇒ None : l'appelant n'invente aucun signal."""
    from datetime import date as _date, timedelta as _td
    from inventory import load_inventory
    schemes = active_program_session_schemes()
    inventory = load_inventory()
    if schemes is None or inventory is None:
        return None
    floor = (_date.fromisoformat(today or _today_mtl()) - _td(days=SIGNAL_WINDOW_DAYS)).isoformat()
    eligible = {}
    for ex in dict.fromkeys(e for exos in schemes.values() for e in exos):
        info = inventory.get(ex) or {}
        if info.get("tracking_type", "reps") != "reps" or (info.get("type") or "machine") == "bodyweight":
            continue
        # Lot 2 : une seule variante (celle du catalogue), seulement les logs qui comptent.
        from progression import curve_entries
        last = [e for e in curve_entries((weights.get(ex) or {}).get("history", [])) if e.get("1rm")][:STAGNATION_THRESHOLD]
        if len(last) < STAGNATION_THRESHOLD or any(str(e.get("date") or "")[:10] < floor for e in last):
            continue
        eligible[ex] = {"history": last}
    return eligible


def detect_stagnation(weights: dict) -> list[dict]:
    """Stagnation = 1RM estimé non croissant sur les 3 dernières séances (les reps comptent) :
    aucune des 2 séances suivantes ne dépasse le 1RM estimé de la plus ancienne des 3."""
    stagnants = []
    for ex, data in weights.items():
        if ex == "sessions":
            continue
        from progression import curve_entries
        last = [float(e["1rm"]) for e in curve_entries(data.get("history", []))[:STAGNATION_THRESHOLD] if e.get("1rm")]
        if len(last) < STAGNATION_THRESHOLD:
            continue
        if max(last[:-1]) <= last[-1]:          # last[0] = plus récente, last[-1] = plus ancienne
            stagnants.append({"exercise": ex, "1rm": last, "stagnation": STAGNATION_THRESHOLD})
    return stagnants


# ─────────────────────────────────────────────────────────────
# DÉTECTION FATIGUE VIA RPE
# ─────────────────────────────────────────────────────────────

def detect_fatigue_rpe() -> dict:
    """Analyse le RPE des 3 dernières séances."""
    sessions = load_sessions()
    if not sessions:
        return {"fatigue": False, "rpe_moyen": None, "nb_seances": 0}

    rpes = []
    for date_key in sorted(sessions.keys(), reverse=True)[:3]:
        rpe = sessions[date_key].get("rpe")
        if rpe:
            rpes.append(rpe)

    if not rpes:
        return {"fatigue": False, "rpe_moyen": None, "nb_seances": 0}

    rpe_moyen = sum(rpes) / len(rpes)
    return {
        "fatigue":    rpe_moyen >= RPE_FATIGUE_THRESHOLD,
        "rpe_moyen":  round(rpe_moyen, 1),
        "nb_seances": len(rpes)
    }


# ─────────────────────────────────────────────────────────────
# DÉTECTION CHUTE DE PERFORMANCE (1RM)
# ─────────────────────────────────────────────────────────────

def detect_performance_drop(weights: dict, threshold: float = 0.10) -> list[dict]:
    """
    Détecte les exercices où le 1RM a chuté d'au moins `threshold` (défaut 10%)
    sur les 3 dernières séances.
    """
    drops = []
    for ex, data in weights.items():
        if ex == "sessions":
            continue
        hist = data.get("history", [])
        onerm_vals = [float(e["1rm"]) for e in hist[:3] if e.get("1rm")]
        if len(onerm_vals) < 2:
            continue
        best_recent = onerm_vals[0]   # séance la plus récente
        oldest      = onerm_vals[-1]  # la plus ancienne des 3
        if oldest > 0 and (oldest - best_recent) / oldest >= threshold:
            drops.append({
                "exercise":   ex,
                "drop_pct":   round((oldest - best_recent) / oldest * 100, 1),
                "1rm_recent": best_recent,
                "1rm_prev":   oldest,
            })
    return drops


# ─────────────────────────────────────────────────────────────
# CALCUL DES POIDS DE DELOAD
# ─────────────────────────────────────────────────────────────

def active_program_session_schemes() -> dict:
    """{séance: {exercice: scheme}} du programme actif. {} si aucun programme actif ;
    None si le programme est illisible (l'appelant n'invente alors aucune prescription)."""
    from blocks import get_strength_exercises
    pid = _db.get_active_program_id()
    if not pid:
        return {}
    program = _db.get_full_program(pid)
    if program is None:
        return None
    return {name: get_strength_exercises(sdef) for name, sdef in program.items()}


def effective_load_profile(exercise: str, stored: str | None = None) -> str | None:
    """Badge EFFECTIF d'un exercice (seule porte d'entrée des lecteurs du badge) : déduit de la
    prescription du programme actif, sinon badge par défaut du catalogue (colonne load_profile).
    `stored` = valeur déjà lue par l'appelant, rendue si l'exercice est inconnu du catalogue."""
    return _effective_load_profiles().get(exercise, stored)


def _effective_load_profiles() -> dict:
    """{nom: badge effectif} pour le catalogue actif — une lecture catalogue + programme par requête.
    Catalogue ou programme illisible → {} (warning) : chaque lecteur garde la colonne lue."""
    from flask import g, has_request_context
    from exercise_taxonomy import effective_badge
    if has_request_context() and "effective_load_profiles" in g:
        return g.effective_load_profiles
    out: dict = {}
    rows = _db.get_exercises()
    schemes = active_program_session_schemes()
    if rows is None or schemes is None:
        logger.warning("effective_load_profile : catalogue ou programme illisible — badge par défaut")
    else:
        for name, row in rows.items():
            try:
                out[name] = effective_badge(name, row, schemes)
            except ValueError as e:
                logger.warning("effective_load_profile(%s) : %s — badge par défaut", name, e)
                out[name] = row.get("load_profile")
    if has_request_context():
        g.effective_load_profiles = out
    return out


def calculer_poids_deload(weights: dict, exercices: list[str] = None,
                           fatigue_type: str = "peripheral",
                           session_schemes: dict | None = None) -> dict:
    """
    Prescription de deload selon le type de fatigue détecté.

    peripheral  : -10% poids, -50% sets, 7j (Israetel, Helms)
    central     : -35% poids, -60% sets, 10j — pas de compound heavy
                  (Meeusen et al. 2013 — SNC a besoin de repos, pas de stimulation)
    overreaching: repos complet — aucun exercice prescrit
    """
    if fatigue_type not in _DELOAD_PRESCRIPTION:
        fatigue_type = "peripheral"

    presc = _DELOAD_PRESCRIPTION[fatigue_type]

    if fatigue_type == "overreaching":
        return {}  # repos complet — coach_message dans le rapport explique

    from utils import parse_scheme_strict
    result = {}
    cibles = exercices or [k for k in weights if k != "sessions"]
    session_schemes = session_schemes or {}

    for ex in cibles:
        data = weights.get(ex, {})
        poids_actuel = data.get("current_weight", data.get("weight", 0))
        if not poids_actuel and not data.get("history"):
            continue                                  # jamais loggé ; poids inconnu → séries seules

        if presc["exclude_compound_heavy"]:
            if effective_load_profile(ex, data.get("load_profile")) == "compound_heavy":
                continue

        # Séries PAR SÉANCE du programme actif (un exercice peut avoir 3x5-8 un jour et
        # 3x6-8 un autre) ; la charge reste par exercice (une seule current_weight, appliquée
        # telle quelle par /api/apply_deload). Hors programme actif ou scheme illisible
        # (« 1xmax ») : aucune ligne — plus de « 3 séries » inventées.
        by_session = {}
        for session, schemes in session_schemes.items():
            parsed = parse_scheme_strict(str(schemes.get(ex))) if ex in schemes else None
            if parsed:
                normaux, reduits = parsed[0], max(1, round(parsed[0] * presc["sets_factor"]))
                by_session[session] = {"sets_normaux": normaux, "sets_deload": reduits,
                                       # Texte affiché tel quel par la séance (iOS) : la réduction est annoncée.
                                       "annonce": f"Décharge : {reduits} série{'s' if reduits > 1 else ''} au lieu de {normaux}"}
        if not by_session:
            continue
        result[ex] = {
            "poids_actuel":  round(poids_actuel, 1) if poids_actuel else None,
            "poids_deload":  round(poids_actuel * presc["weight_factor"], 1) if poids_actuel else None,
            "sets_by_session": by_session,
            "fatigue_type":  fatigue_type,
            "duration_days": presc["duration_days"],
            "note": (
                f"Fatigue centrale — -35% poids, -60% sets, {presc['duration_days']}j"
                if fatigue_type == "central"
                else f"Fatigue musculaire — -10% poids, -50% sets"
            ),
        }

    return result


# ─────────────────────────────────────────────────────────────
# DÉCHARGES VOLONTAIRES — source unique deload_periods (migration 080)
# ─────────────────────────────────────────────────────────────
# L'ancien état single-row deload_state est remplacé par un historique.
# Toute la logique de "décharge active aujourd'hui ?" passe par
# db.get_active_deload_period() (completed_at IS NULL).

_fatigue_cache: dict = {}

def get_cached_fatigue_score() -> int:
    """Return today's fatigue score (0–100). Cached in memory for the request lifetime."""
    today = _today_mtl()
    if _fatigue_cache.get("date") == today:
        return int(_fatigue_cache.get("score", 0))
    result = compute_fatigue_score()
    _fatigue_cache["date"] = today
    _fatigue_cache["score"] = result["score"]
    return result["score"]


def check_planned_deload() -> dict:
    """
    Décharge « due » selon les semaines écoulées depuis le début du MÉSOCYCLE
    (horloge unique utils._resolve_cycle_start — plus d'horloge propre ici).
    Returns {due: bool, weeks_since: float | None, weeks_target: int}.
    Pas de mésocycle (pas de date) → weeks_since None, due False.
    weeks_target = seuil existant par niveau (_planned_deload_weeks).
    """
    from utils import weeks_since_cycle_start
    weeks_target = _planned_deload_weeks()
    weeks_since = weeks_since_cycle_start()
    return {
        "due":          weeks_since is not None and weeks_since >= weeks_target,
        "weeks_since":  weeks_since,
        "weeks_target": weeks_target,
    }


def activer_deload(reason: str, duration_days: int = 7, started_at: str | None = None):
    """Insère une nouvelle période (completed_at NULL). L'index partiel
    sur (completed_at IS NULL) rejette toute activation si une est déjà en cours."""
    _db.insert_deload_period(
        started_at=started_at or _today_mtl(),
        duration_days=duration_days,
        reason=reason,
    )


def desactiver_deload():
    """Clôt la période active (completed_at = today). No-op si aucune en cours."""
    _db.complete_active_deload_period(completed_at=_today_mtl())


# ─────────────────────────────────────────────────────────────
# SCORE DE FATIGUE CONTINU (0–100)
# ─────────────────────────────────────────────────────────────

def compute_fatigue_score() -> dict:
    """
    Score de fatigue 0–100 basé sur 4 composantes :
      - RPE 7j vs baseline 30j         (0–40 pts)
      - Streak consécutif sans repos   (0–20 pts)
      - Volume 7j vs moyenne hebdo 4s  (0–20 pts)
      - Fréquence 7j vs baseline 30j   (0–20 pts)
    """
    from datetime import date, timedelta

    sessions = load_sessions()
    if not sessions:
        return {"score": 0, "components": {"rpe": 0, "streak": 0, "volume": 0, "frequency": 0}, "streak_days": 0}

    today = date.fromisoformat(_today_mtl())
    dates_7j  = [(today - timedelta(days=i)).isoformat() for i in range(7)]
    dates_30j = [(today - timedelta(days=i)).isoformat() for i in range(30)]

    # ── RPE (0–40 pts) ───────────────────────────────────────
    rpes_7j  = [float(sessions[d]["rpe"]) for d in dates_7j  if d in sessions and sessions[d].get("rpe")]
    rpes_30j = [float(sessions[d]["rpe"]) for d in dates_30j if d in sessions and sessions[d].get("rpe")]
    rpe_score = 0
    rpe_avg_7j = None
    if rpes_7j:
        rpe_avg_7j = sum(rpes_7j) / len(rpes_7j)
        if rpes_30j:
            baseline = sum(rpes_30j) / len(rpes_30j)
            delta = rpe_avg_7j - baseline
            rpe_score = min(40, max(0, int(delta * 20)))
        # Plancher absolu selon le RPE moyen récent
        if rpe_avg_7j >= 9.0:
            rpe_score = max(rpe_score, 40)
        elif rpe_avg_7j >= 8.5:
            rpe_score = max(rpe_score, 30)
        elif rpe_avg_7j >= 8.0:
            rpe_score = max(rpe_score, 20)

    # ── Streak consécutif (0–20 pts) ─────────────────────────
    streak = 0
    check = today
    for _ in range(31):
        if check.isoformat() in sessions:
            streak += 1
            check = check - timedelta(days=1)
        else:
            break
    streak_score = min(20, streak * 2)

    # ── Volume hebdo vs moyenne 4 semaines (0–20 pts) ────────
    vol_7j = sum(float(sessions[d].get("session_volume") or 0) for d in dates_7j if d in sessions)
    dates_28j = [(today - timedelta(days=i)).isoformat() for i in range(28)]
    vol_28j = sum(float(sessions[d].get("session_volume") or 0) for d in dates_28j if d in sessions)
    avg_weekly_vol = vol_28j / 4
    vol_score = 0
    if avg_weekly_vol > 0 and vol_7j > 0:
        ratio = vol_7j / avg_weekly_vol
        vol_score = min(20, max(0, int((ratio - 1.0) * 30)))

    # ── Fréquence (0–20 pts) ─────────────────────────────────
    n_7j  = sum(1 for d in dates_7j  if d in sessions)
    n_30j = sum(1 for d in dates_30j if d in sessions)
    freq_score = 0
    if n_30j > 0:
        avg_per_week = (n_30j / 30) * 7
        if avg_per_week > 0:
            ratio_freq = n_7j / avg_per_week
            freq_score = min(20, max(0, int((ratio_freq - 1.0) * 20)))

    total = min(100, rpe_score + streak_score + vol_score + freq_score)

    return {
        "score": total,
        "components": {
            "rpe":       rpe_score,
            "streak":    streak_score,
            "volume":    vol_score,
            "frequency": freq_score,
        },
        "rpe_avg_7j":  round(rpe_avg_7j, 1) if rpe_avg_7j else None,
        "streak_days": streak,
    }


# ─────────────────────────────────────────────────────────────
# DIAGNOSTIC FATIGUE CENTRALE VS PÉRIPHÉRIQUE
# ─────────────────────────────────────────────────────────────

_CENTRAL_FATIGUE_THRESHOLD  = 3   # ≥3 marqueurs → fatigue centrale
_OVERREACHING_THRESHOLD     = 4   # ≥4 marqueurs + durée >14j → overreaching


def _load_weights_safe() -> dict:
    """Charge weights.json sans crasher si absent."""
    try:
        import json
        with open(DATA_FILE) as f:
            return json.load(f)
    except Exception:
        return {}


def _estimate_fatigue_duration(sessions: dict, log_by_date: dict, today) -> int:
    """Estime depuis combien de jours les signaux de fatigue sont présents (max 28j)."""
    from datetime import timedelta
    for i in range(28, 0, -1):
        d   = (today - timedelta(days=i)).isoformat()
        s   = sessions.get(d, {})
        rec = log_by_date.get(d, {})
        rpe     = float(s.get("rpe") or 0)
        sleep   = _adjusted_sleep_quality(rec) if rec else 10.0
        fatigue = float(rec.get("fatigue_perceived") or 5)
        if rpe >= 8.5 or sleep <= 4.0 or fatigue >= 8.0:
            return i
    return 0


def _adjusted_sleep_quality(rec: dict) -> float:
    """Retourne la qualité de sommeil ajustée avec priorité aux données HealthKit.

    Si HealthKit fournit une durée objective très courte, le score subjectif est
    plafonné pour refléter la réalité physiologique — indépendamment du slider.

    Seuils de durée (Watson et al. 2015, AASM) :
      <5h → qualité forcée à ≤4.0 (mauvais)
      <6h → qualité plafonnée à ≤6.0 (dégradé)
    """
    quality = float(rec.get("sleep_quality") or 10)
    sleep_hours = float(rec.get("sleep_hours") or 0)
    source = rec.get("sleep_source", "manual")
    if source == "healthkit" and sleep_hours > 0:
        if sleep_hours < 5:
            quality = min(quality, 4.0)
        elif sleep_hours < 6:
            quality = min(quality, 6.0)
    return quality


def diagnose_fatigue_type(weights: dict | None = None) -> dict:
    """
    Distingue fatigue périphérique (musculaire) vs centrale (SNC).

    Marqueurs centraux (Meeusen et al. 2013 — ECSS/ACSM consensus) :
      RPE élevé malgré charge stable, humeur basse persistante,
      sommeil perturbé persistant, HRV sous baseline, RHR au-dessus
      baseline, performance en baisse malgré repos suffisant.

    Retourne :
        fatigue_type    : "peripheral" | "central" | "overreaching" | "none"
        central_markers : int
        markers_detail  : dict
        duration_days   : int
    """
    from datetime import date, timedelta
    from health_data import _load_recovery_log
    # Import lazily pour éviter la circularité (life_stress_engine importe deload)
    from life_stress_engine import detect_hrv_drop

    if weights is None:
        weights = _load_weights_safe()

    today    = date.fromisoformat(_today_mtl())
    sessions = load_sessions()
    log_by_date = {e["date"]: e for e in _load_recovery_log() if "date" in e}

    markers: dict[str, bool] = {
        "rpe_high_stable_load": False,
        "fatigue_high":         False,
        "sleep_poor":           False,
        "hrv_below_baseline":   False,
        "rhr_above_baseline":   False,
        "performance_decline":  False,
    }

    dates_14j = [(today - timedelta(days=i)).isoformat() for i in range(14)]

    # ── Marqueur 1 : RPE ≥8.5 malgré charge stable ───────────────────────────
    rpes_recent = [float(sessions[d]["rpe"]) for d in dates_14j[:7]
                   if d in sessions and sessions[d].get("rpe")]
    vols_recent = [float(sessions[d].get("session_volume") or 0)
                   for d in dates_14j[:7] if d in sessions]
    vols_prior  = [float(sessions[d].get("session_volume") or 0)
                   for d in dates_14j[7:] if d in sessions]
    if rpes_recent and sum(rpes_recent) / len(rpes_recent) >= 8.5:
        if not vols_prior:
            markers["rpe_high_stable_load"] = True
        else:
            vol_ratio = (sum(vols_recent) / max(len(vols_recent), 1)) / (sum(vols_prior) / max(len(vols_prior), 1) or 1)
            if vol_ratio <= 1.1:
                markers["rpe_high_stable_load"] = True

    # ── Marqueur 2 : Fatigue perçue élevée persistante (≥3 jours sur 7) ────────
    # fatigue_perceived : 1-10 (10 = épuisé — Hooper Index, Hooper & Mackinnon 1995)
    # ⚠️  Ce marqueur seul ne suffit PAS à diagnostiquer la fatigue centrale.
    #     Il faut ≥3 marqueurs cumulés (Meeusen et al. 2013 — ECSS/ACSM consensus).
    fatigue_7j = [
        float(log_by_date[d].get("fatigue_perceived") or 0)
        for d in dates_14j[:7]
        if d in log_by_date and log_by_date[d].get("fatigue_perceived") is not None
    ]
    if len(fatigue_7j) >= 3 and sum(fatigue_7j) / len(fatigue_7j) >= 7.0:
        markers["fatigue_high"] = True

    # ── Marqueur 3 : Sommeil perturbé persistant (≥5 jours sur 7) ───────────
    # Échelle : 1–10. Seuil : moyenne ≤4.0 = "mauvaise qualité persistante".
    # Priorité aux données objectives HealthKit : si la durée est <5h, la qualité
    # est plafonnée à 4 même si le slider subjektif est plus élevé.
    # Référence durée : Watson et al. 2015, AASM — <6h = dégradé, <5h = mauvais.
    sleeps_7j = [
        _adjusted_sleep_quality(log_by_date[d])
        for d in dates_14j[:7]
        if d in log_by_date and log_by_date[d].get("sleep_quality") is not None
    ]
    if len(sleeps_7j) >= 5 and sum(sleeps_7j) / len(sleeps_7j) <= 4.0:
        markers["sleep_poor"] = True

    # ── Marqueur 4 : HRV sous la baseline personnelle ────────────────────────
    try:
        markers["hrv_below_baseline"] = detect_hrv_drop(today.isoformat())
    except Exception:
        pass

    # ── Marqueur 5 : RHR au-dessus de la baseline (+5%) ─────────────────────
    rhr_window = [(today - timedelta(days=i)).isoformat() for i in range(8)]
    rhr_vals = [
        float(log_by_date[d]["resting_hr"])
        for d in rhr_window
        if d in log_by_date and log_by_date[d].get("resting_hr") is not None
    ]
    if len(rhr_vals) >= 4:
        baseline_rhr = sum(rhr_vals[1:]) / len(rhr_vals[1:])
        if rhr_vals[0] > baseline_rhr * 1.05:
            markers["rhr_above_baseline"] = True

    # ── Marqueur 6 : Performance en baisse malgré RPE non explosif ───────────
    if weights:
        drops = detect_performance_drop(weights, threshold=0.05)
        if drops and not markers["rpe_high_stable_load"]:
            markers["performance_decline"] = True

    n_central     = sum(markers.values())
    duration_days = _estimate_fatigue_duration(sessions, log_by_date, today)

    if n_central == 0:
        fatigue_type = "none"
    elif n_central >= _OVERREACHING_THRESHOLD and duration_days >= 14:
        fatigue_type = "overreaching"
    elif n_central >= _CENTRAL_FATIGUE_THRESHOLD:
        fatigue_type = "central"
    else:
        fatigue_type = "peripheral"

    return {
        "fatigue_type":    fatigue_type,
        "central_markers": n_central,
        "markers_detail":  markers,
        "duration_days":   duration_days,
    }


_COACH_MESSAGES = {
    "peripheral": (
        "Fatigue musculaire accumulée. On réduit le volume, on garde l'intensité. "
        "Tu reviens plus fort dans 7 jours."
    ),
    "central": (
        "Ton corps montre des signes de fatigue profonde — pas musculaire, nerveuse. "
        "On baisse tout pendant 10 jours. C'est pas de la faiblesse, c'est de la stratégie. "
        "Les athlètes pro font ça."
    ),
    "overreaching": (
        "Tes données montrent un pattern de surmenage depuis plus de 2 semaines. "
        "Repos complet recommandé — pas de deload, du repos. "
        "Si les symptômes persistent, consulte un professionnel de santé."
    ),
    "none": None,
}


def _deload_coach_message(fatigue_type: str) -> str | None:
    return _COACH_MESSAGES.get(fatigue_type)


# ─────────────────────────────────────────────────────────────
# ANALYSE COMPLÈTE + RAPPORT
# ─────────────────────────────────────────────────────────────

def analyser_deload(weights: dict) -> dict:
    """
    Analyse complète — retourne un rapport avec :
    - stagnations détectées
    - fatigue RPE
    - diagnostic fatigue centrale vs périphérique (Meeusen et al. 2013)
    - ACWR EWMA (Gabbett 2016) — trigger additionnel si ratio > 1.5
    - recommandation deload oui/non
    - poids suggérés adaptés au type de fatigue
    """
    # Stagnation et chute : même filtre (programme actif, force chargée, données récentes).
    eligible     = signal_weights(weights)
    if eligible is None:
        logger.warning("deload: programme ou catalogue illisible — signaux stagnation/chute indisponibles")
    stagnants    = detect_stagnation(eligible) if eligible is not None else []
    fatigue      = detect_fatigue_rpe()
    fatigue_data = compute_fatigue_score()
    fatigue_diag = diagnose_fatigue_type(weights)
    drops        = detect_performance_drop(eligible) if eligible is not None else []
    planned      = check_planned_deload()
    active       = _db.get_active_deload_period() or {}
    deload_actif = bool(active)

    # ── ACWR EWMA (Gabbett 2016, Williams et al. 2017) ──────────────────────
    acwr_ratio = 0.0
    acwr_zone  = "unknown"
    acwr_confidence = "low"
    try:
        from acwr import calc_acwr
        acwr_data       = calc_acwr()
        acwr_ratio      = float(acwr_data.get("ratio") or 0)
        acwr_zone       = (acwr_data.get("zone") or {}).get("code", "unknown")
        acwr_confidence = acwr_data.get("confidence", "low")
    except Exception:
        pass

    # ACWR danger (>1.5) avec données fiables → trigger de déload additionnel
    acwr_trigger = (
        acwr_zone == "danger"
        and acwr_confidence in ("moderate", "high")
    )

    recommande = (
        fatigue_data["score"] >= 75
        or len(stagnants) >= 2
        or fatigue["fatigue"]
        or len(drops) > 0
        or planned["due"]
        or acwr_trigger
    )

    stagnant_names = [s["exercise"] for s in stagnants]
    drop_names     = [d["exercise"] for d in drops]
    deload_targets = list(dict.fromkeys(stagnant_names + drop_names))

    fatigue_type = fatigue_diag["fatigue_type"]
    # Décharge ACTIVE (décidée par Vince, recommandée ou non) : tout le programme actif.
    # Sinon, recommandation seulement : exercices stagnants / en baisse. Ni l'un ni l'autre : rien.
    prescription = {}
    if deload_actif or recommande:
        schemes = active_program_session_schemes()
        if schemes is None:
            logger.warning("deload: programme actif illisible — aucune prescription")
        else:
            targets = (list(dict.fromkeys(ex for exos in schemes.values() for ex in exos))
                       if deload_actif else deload_targets)
            prescription = calculer_poids_deload(weights, targets, fatigue_type=fatigue_type,
                                                 session_schemes=schemes)

    rapport = {
        "deload_actif":          deload_actif,
        "deload_since":          active.get("started_at"),
        "deload_reason":         active.get("reason"),
        "signal_exercises_unavailable": eligible is None,
        "stagnants":             stagnant_names,
        "performance_drops":     drop_names,
        "fatigue_rpe":           fatigue["fatigue"],
        "recommande":            recommande,
        "planned_deload_due":    planned["due"],
        "weeks_since_deload":    planned.get("weeks_since"),
        "weeks_target":          planned.get("weeks_target"),
        "rpe_moyen_3":           fatigue.get("rpe_moyen"),
        "deload_prescription":   prescription,
        "poids_deload":          {ex: data["poids_deload"] for ex, data in prescription.items()
                                  if data["poids_deload"] is not None},
        "fatigue_score":         fatigue_data["score"],
        "fatigue_components":    fatigue_data["components"],
        "streak_days":           fatigue_data["streak_days"],
        "rpe_avg_7j":            fatigue_data.get("rpe_avg_7j"),
        "fatigue_type":          fatigue_type,
        "central_markers":       fatigue_diag["central_markers"],
        "markers_detail":        fatigue_diag["markers_detail"],
        "fatigue_duration_days": fatigue_diag["duration_days"],
        "coach_message":         _deload_coach_message(fatigue_type),
        "acwr":                  round(acwr_ratio, 2),
        "acwr_zone":             acwr_zone,
        "acwr_trigger":          acwr_trigger,
    }

    return rapport


def deload_suggestion(rapport: dict) -> dict:
    """Suggestion de décharge VOLONTAIRE (lot 4) : « suggérée oui/non » + signaux lisibles.

    Réutilise EXACTEMENT les déclencheurs d'analyser_deload (aucun nouveau seuil) :
    score de fatigue ≥ 75, ≥ 2 stagnations, RPE moyen des 3 dernières séances ≥
    RPE_FATIGUE_THRESHOLD, chute de 1RM ≥ 10 %, semaines du mésocycle ≥ seuil par niveau
    (_planned_deload_weeks), ACWR en zone danger avec données fiables.
    suggested == rapport["recommande"] par construction.
    """
    weeks_target = rapport.get("weeks_target")
    na = bool(rapport.get("signal_exercises_unavailable"))   # illisible : valeur nulle, jamais 0
    signals = [
        {"key": "fatigue_score", "label": "Score de fatigue", "value": rapport.get("fatigue_score"),
         "threshold": "≥ 75", "active": (rapport.get("fatigue_score") or 0) >= 75},
        {"key": "stagnation", "label": "Exercices en stagnation",
         "value": None if na else len(rapport.get("stagnants") or []),
         "threshold": "≥ 2", "active": len(rapport.get("stagnants") or []) >= 2,
         "detail": None if na else rapport.get("stagnants") or []},
        {"key": "rpe", "label": "RPE moyen des 3 dernières séances", "value": rapport.get("rpe_moyen_3"),
         "threshold": f"≥ {RPE_FATIGUE_THRESHOLD}", "active": bool(rapport.get("fatigue_rpe"))},
        {"key": "performance_drop", "label": "Chute de 1RM sur les 3 dernières séances",
         "value": None if na else len(rapport.get("performance_drops") or []), "threshold": "≥ 10 % sur un exercice",
         "active": bool(rapport.get("performance_drops")),
         "detail": None if na else rapport.get("performance_drops") or []},
        {"key": "weeks", "label": "Semaines depuis le début du mésocycle", "value": rapport.get("weeks_since_deload"),
         "threshold": f"≥ {weeks_target}" if weeks_target else None, "active": bool(rapport.get("planned_deload_due"))},
        {"key": "acwr", "label": "Charge aiguë / chronique (ACWR)", "value": rapport.get("acwr"),
         "threshold": "zone danger, données fiables", "active": bool(rapport.get("acwr_trigger"))},
    ]
    return {"suggested": bool(rapport.get("recommande")), "signals": signals}


# ─────────────────────────────────────────────────────────────
# AFFICHAGE TERMINAL
# ─────────────────────────────────────────────────────────────

def afficher_rapport_deload(weights: dict):
    from menu_select import selectionner

    rapport = analyser_deload(weights)

    print(f"\n{'═' * 60}")
    print(f"   ANALYSE DELOAD")
    print(f"{'═' * 60}\n")

    # Statut actuel
    if rapport["deload_actif"]:
        print(f"  🔄 DELOAD EN COURS depuis le {rapport['deload_since']}")
        print(f"     Raison : {rapport['deload_reason']}")
        print()
        choix = selectionner(
            "Le deload est terminé ?",
            ["Oui, reprendre l'entraînement normal", "Non, continuer le deload"]
        )
        if choix == "Oui, reprendre l'entraînement normal":
            desactiver_deload()
            print("✅ Deload terminé – retour aux poids normaux !")
        return

    # Stagnation
    if rapport["stagnants"]:
        print(f"  ⚠️  STAGNATION DÉTECTÉE sur {len(rapport['stagnants'])} exercice(s) :\n")
        for item in rapport["stagnants"]:
            name = item["exercise"] if isinstance(item, dict) else item
            print(f"    • {name}")
        print()
    else:
        print("  ✅ Aucune stagnation détectée\n")

    # Fatigue
    score = rapport.get("fatigue_score", 0)
    rpe_avg = rapport.get("rpe_avg_7j")
    if rpe_avg:
        emoji = "🔴" if rapport["fatigue_rpe"] else "🟢"
        print(f"  {emoji} RPE moyen 7j : {rpe_avg}/10  |  Score fatigue : {score}/100")
        if rapport["fatigue_rpe"]:
            print(f"     → RPE élevé, signe de fatigue accumulée")
        print()
    else:
        print(f"  ℹ️  Score fatigue : {score}/100\n")

    # Recommandation
    if rapport["recommande"]:
        print(f"  💡 RECOMMANDATION : Semaine de deload suggérée\n")
        print(f"  Prescription (même poids -10%, 50% des sets) :\n")
        for ex, presc in rapport["deload_prescription"].items():
            sets = ", ".join(f"{s} {v['sets_deload']}" for s, v in presc["sets_by_session"].items())
            print(f"    • {ex:<25} → {presc['poids_deload']} lbs ; séries : {sets} ({presc['note']})")
        print()

        choix = selectionner(
            "Activer la semaine de deload ?",
            ["Oui, activer le deload", "Non, continuer normal"]
        )

        if choix == "Oui, activer le deload":
            raison = "stagnation + RPE élevé" if rapport["fatigue_rpe"] else "stagnation"
            activer_deload(raison)
            print(f"\n✅ Deload activé ! Les poids recommandés sont à -15%.")
            print(f"   Reviens ici en fin de semaine pour le désactiver.")
        else:
            print("OK – on continue à pousser ! 💪")
    else:
        print("  ✅ Pas besoin de deload pour l'instant – continue le grind ! 🔥")

    print(f"\n{'═' * 60}")