# progression.py
"""
Progression logic with RPE-based autoregulation.

Graduated RPE scale:
  ≤ 5.5   → increase full increment
  5.6–6.5 → increase half increment
  6.6–7.9 → maintain (nudge based on 4-week trend magnitude)
  8.0–8.9 → decrease half increment
  ≥ 9.0   → decrease full increment

Trend-modulated maintain zone:
  rate <  0.5 lbs/week → stalling    → half increment nudge

Régression (regression_advice, prioritaire) : jamais de hausse — garder la charge ;
2 régressions consécutives → baisser d'environ 5 %.
  rate >= 0.5 lbs/week → progressing → no nudge

Fatigue cap (post-processing):
  score >= 70 → block any increase (return maintain)
  score >= 50 → cap increase to half increment

RIR fallback: avg_rir provided → rpe_approx = 10 − avg_rir.
"""
from __future__ import annotations
import logging
from datetime import date as _date_cls, datetime

logger = logging.getLogger("trainingos.progression")

def rep_range(scheme: str | None) -> dict | None:
    """Plage de reps de la PRESCRIPTION réelle (scheme de la séance, sinon default_scheme).

    Source unique (C2) : plus de plages codées en dur par exercice ni par profil.
    Schéma illisible (« 1xmax », vide) ou en durée / distance (« 2x30-60s », « 2x30-40m ») → None :
    l'appelant n'invente aucune plage (secondes et mètres ne sont pas des reps).
    """
    from utils import parse_scheme_strict, scheme_has_unit
    parsed = None if scheme_has_unit(scheme) else parse_scheme_strict(scheme or "")
    if not parsed:
        return None
    _, rmin, rmax = parsed
    return {"min": rmin, "max": rmax}


# Unified increment matrix: (load_profile, equipment_type) → lbs
# Source unique de vérité — utilisée par get_increment() ci-dessous.
# Remplace l'ancienne INCREMENT_RULES et _increment_for_profile dans smart_progression.
_INCREMENT_MATRIX: dict[tuple[str, str], float] = {
    ("compound_heavy",       "barbell"):  5.0,
    ("compound_heavy",       "dumbbell"): 5.0,
    ("compound_heavy",       "machine"):  5.0,
    ("compound_heavy",       "cable"):         5.0,
    ("compound_heavy",       "cable_double"):  5.0,
    ("compound_hypertrophy", "barbell"):  5.0,
    ("compound_hypertrophy", "dumbbell"): 5.0,
    ("compound_hypertrophy", "machine"):  5.0,
    ("compound_hypertrophy", "cable"):    2.5,
    ("compound_hypertrophy", "cable_double"): 2.5,
    ("isolation",            "barbell"):  2.5,
    ("isolation",            "dumbbell"): 2.5,
    ("isolation",            "machine"):  2.5,
    ("isolation",            "cable"):    2.5,
    ("isolation",            "cable_double"):  2.5,
    ("endurance_strength",   "barbell"):  2.5,
    ("endurance_strength",   "dumbbell"): 2.5,
    ("endurance_strength",   "machine"):  2.5,
    ("endurance_strength",   "cable"):    2.5,
    ("endurance_strength",   "cable_double"):  2.5,
}
# Barre EZ fixe préchargée : sauts de 5 lb entre barres, quel que soit le profil.
_INCREMENT_MATRIX.update({(lp, "ez-bar"): 5.0 for lp in
                          ("compound_heavy", "compound_hypertrophy", "isolation", "endurance_strength")})
_DEFAULT_INCREMENT = 2.5


def get_increment(
    exercise: str,
    load_profile: str | None = None,
    equipment_type: str | None = None,
    inventory: dict | None = None,
) -> float:
    """Source unique de vérité pour les incréments de poids.

    Priorité :
      1. Override per-exercice dans inventory (champ 'increment')
      2. Matrice (load_profile × equipment_type)
      3. load_profile seul (equipment inconnu) → compound: 5 lbs, reste: 2.5 lbs
      4. Default conservateur : 2.5 lbs
    """
    if inventory:
        inc = (inventory.get(exercise) or {}).get("increment")
        if inc is not None:
            return float(inc)

    if load_profile and equipment_type:
        key = (load_profile.lower(), equipment_type.lower())
        if key in _INCREMENT_MATRIX:
            return _INCREMENT_MATRIX[key]

    if load_profile:
        lp = load_profile.lower()
        if lp in ("compound_heavy", "compound_hypertrophy"):
            return 5.0
        return _DEFAULT_INCREMENT

    return _DEFAULT_INCREMENT


def _get_increment(exercise: str, inventory: dict | None = None) -> float:
    """Shim interne — appelle get_increment avec les métadonnées de l'inventaire si disponibles."""
    if inventory:
        entry = inventory.get(exercise) or {}
        inc = entry.get("increment")
        if inc is not None:
            return float(inc)
        from deload import effective_load_profile
        lp = effective_load_profile(exercise, entry.get("load_profile"))
        eq = entry.get("type")
        if lp or eq:
            return get_increment(exercise, load_profile=lp, equipment_type=eq)
    return _DEFAULT_INCREMENT


# Graduated RPE thresholds
_RPE_INCREASE_FULL = 5.5
_RPE_INCREASE_HALF = 6.5
_RPE_DECREASE_HALF = 8.0
_RPE_DECREASE_FULL = 9.0

# Trend thresholds (lbs/week of 1RM gain)
_RATE_STALL     = 0.5   # below this = stalling

# Régression — définition UNIQUE (décision Vince 2026-12-13), utilisée par smart_progression
# et _suggest_uncapped : e1RM de la séance < 95 % du meilleur e1RM des 4 séances précédentes du
# même exercise_id. 5 % = seuil déjà utilisé par progression_comparison ; absorbe l'écart
# Epley/Brzycki et la variation d'un jour (~1 rep sur une série de 10). Charge en hausse avec
# reps au bas de la fourchette (110×12 → 130×8) : e1RM en hausse → jamais une régression.
REGRESSION_E1RM_RATIO = 0.95
REGRESSION_REFERENCE_SESSIONS = 4
REGRESSION_WINDOW_DAYS = 60


def _days_between(earlier, later) -> int | None:
    try:
        return (_date_cls.fromisoformat(str(later)[:10]) - _date_cls.fromisoformat(str(earlier)[:10])).days
    except (TypeError, ValueError):
        return None


# ── Instantané du contexte d'un log (migrations 127, 129) ────────────────────────────────
# Mode de saisie de la charge, déduit de l'équipement envoyé par l'app pour calculer le total
# (ExerciseCalculator.totalWeight, formule unique) : per_side = par côté ×2 + barre (barre droite,
# trap bar) ; per_arm = ×2 sans barre (haltères, câble ×2, Smith, machine à plaques) ; total = tel
# quel (landmine : plaques seules depuis le lot 1 du 2026-12-17, barre EZ, câble, machine, un haltère).
_INPUT_MODES = {"barbell": "per_side", "trap_bar": "per_side", "dumbbell": "per_arm",
                "cable_double": "per_arm", "smith": "per_arm", "plate_machine": "per_arm"}


def input_mode(equipment_type: str | None) -> str | None:
    """None si l'équipement est inconnu (log sans contexte), sinon le mode de saisie."""
    if not equipment_type:
        return None
    return _INPUT_MODES.get(equipment_type, "total")


# Ancien vocabulaire (colonne `type`) envoyé par les builds iOS antérieurs au lot 1, y compris
# les rejeux hors ligne : traduction exacte, rien d'autre n'est deviné.
_LEGACY_LOAD_TYPES = {"cable": "cable_single", "ez-bar": "ez_bar"}


def canonical_load_type(value) -> str | None:
    """weight_type envoyé par l'app → valeur de la taxonomie ; absent ou inconnu → None
    (avertissement journalisé, la séance n'est jamais perdue)."""
    from exercise_taxonomy import LOAD_TYPES
    if value is None or value == "":
        return None
    v = _LEGACY_LOAD_TYPES.get(value, value) if isinstance(value, str) else None
    if v in LOAD_TYPES:
        return v
    logger.warning("weight_type inconnu reçu de l'app : %r — log enregistré sans équipement", value)
    return None


def split_by_equipment(sets: list, card_weight_type) -> list[tuple[str | None, list]]:
    """Séries groupées par équipement, dans l'ordre de première apparition.
    Une série porte son `weight_type` (changement en cours de séance) ; clé absente → celui de la
    carte. Clé présente à null → log sans équipement (ancien log relu tel quel)."""
    card = canonical_load_type(card_weight_type)
    groups: dict = {}
    for s in sets:
        wt = canonical_load_type(s.get("weight_type")) if "weight_type" in s else card
        groups.setdefault(wt, []).append(s)
    return list(groups.items()) or [(card, [])]


# ── Variante d'un log (lot 2 « Types d'équipement », décision Vince 2026-12-17) ─────────────────
# RÈGLE UNIQUE de lecture : variante = (exercise_id, weight_type). Deux variantes ne se comparent
# jamais. Aucun log n'est modifié : la règle s'applique à la lecture.
VARIANT_RULE_START = "2026-12-17"
# Avant le 2026-12-17, le weight_type des logs n'est pas fiable (22 valeurs du 14 au 16 décembre
# copiées du catalogue) : variante = weight_type ACTUEL du catalogue, et seuls ces types comptent
# (même total qu'aujourd'hui). Les autres restent visibles, hors calcul.
_LEGACY_COUNTED = frozenset({"barbell", "ez_bar", "cable_single", "machine", "bodyweight", "endurance"})


def log_variant(session_date, log_weight_type, catalogue_weight_type) -> tuple[str | None, bool]:
    """(variante, compte) d'un log. Séance ≥ 2026-12-17 : weight_type du log (NULL = visible, hors
    calcul). Avant : weight_type actuel du catalogue, compté seulement s'il est dans _LEGACY_COUNTED."""
    if str(session_date or "")[:10] >= VARIANT_RULE_START:
        return log_weight_type, log_weight_type is not None
    return catalogue_weight_type, catalogue_weight_type in _LEGACY_COUNTED


def tag_variant(entry: dict, log_weight_type, catalogue_weight_type) -> dict:
    """Annote une entrée d'historique (clé `date` requise) : `variant`, `counts` (« compte / hors
    calcul ») et `in_curve` (compte ET variante par défaut = weight_type actuel du catalogue)."""
    v, counts = log_variant(entry.get("date"), log_weight_type, catalogue_weight_type)
    entry["variant"] = v
    entry["counts"] = counts
    entry["in_curve"] = counts and v == catalogue_weight_type
    return entry


def curve_entries(entries) -> list:
    """Entrées de la variante par défaut qui comptent : meilleur, courbe, tendance, plateau,
    stagnation, surcharge. Une entrée sans annotation n'est jamais comptée."""
    return [e for e in entries or [] if e.get("in_curve")]


def same_variant(entries, variant) -> list:
    """Entrées comparables à une variante donnée (régression d'un log précis). Variante inconnue →
    aucune : pas assez de données, jamais de jugement."""
    if variant is None:
        return []
    return [e for e in entries or [] if e.get("counts") and e.get("variant") == variant]


def log_snapshot(row: dict | None) -> tuple | None:
    """(weight_type, bar_weight, input_mode) d'un log ; None = log sans instantané (avant 127)."""
    row = row or {}
    wt, bw, im = row.get("weight_type"), row.get("bar_weight"), row.get("input_mode")
    if wt is None and bw is None and im is None:
        return None
    return (wt, float(bw) if bw is not None else None, im)


def same_context(a: tuple | None, b: tuple | None) -> bool:
    """Deux logs se comparent sauf si les DEUX ont un instantané et qu'ils diffèrent."""
    return a is None or b is None or a == b


def regression_reference(current_date: str, previous: list, snapshot: tuple | None = None) -> list:
    """e1RM de référence : `previous` = [(date, e1RM)] des séances précédentes du même exercise_id,
    la plus récente d'abord. Ne garde que les 4 dernières séances des 60 jours avant `current_date`.
    Séance sans date lisible → écartée (jamais jugée hors fenêtre)."""
    if not current_date:
        raise ValueError("e1rm_regression : date de la séance jugée requise")
    ref = []
    for entry in previous:
        d, v = entry[0], entry[1]
        if not same_context(snapshot, entry[2] if len(entry) > 2 else None):
            continue   # mode ou équipement différent : jamais comparé
        days = _days_between(d, current_date)
        if days is not None and 0 < days <= REGRESSION_WINDOW_DAYS and v:
            ref.append(float(v))
    return ref[:REGRESSION_REFERENCE_SESSIONS]


def e1rm_regression(current: float | None, previous: list, current_date: str,
                    snapshot: tuple | None = None) -> float | None:
    """Définition unique. `previous` = [(date, e1RM[, instantané])], la plus récente d'abord. Retourne
    le meilleur e1RM de référence (4 dernières séances des 60 jours, même contexte de saisie que
    `snapshot`) si la séance est une régression, sinon None. e1RM absent, ou aucune séance
    comparable dans les 60 jours (reprise) → None : aucune régression inventée."""
    ref = regression_reference(current_date, previous, snapshot)
    if not current or not ref:
        return None
    best = max(ref)
    return best if float(current) < REGRESSION_E1RM_RATIO * best else None


def comeback_label(current_date: str, previous_dates: list) -> str | None:
    """« Reprise après N mois / semaines » quand l'exercice a un historique mais aucune séance dans
    les 60 jours (pas de jugement de régression) ; None sinon."""
    gaps = [g for g in (_days_between(d, current_date) for d in previous_dates) if g is not None and g > 0]
    if not gaps or min(gaps) <= REGRESSION_WINDOW_DAYS:
        return None
    days = min(gaps)
    if days < 91:
        return f"Reprise après {round(days / 7)} semaines"
    return f"Reprise après {round(days / 30.44)} mois"


def regression_advice(sessions: list, current_weight: float | None) -> dict | None:
    """Conduite à tenir sur régression (décision Vince 2026-12-13). `sessions` = [(date, e1RM[, instantané])],
    la séance jugée d'abord puis les précédentes (la plus récente d'abord). Pas de régression → None.
    1 régression → garder la charge ; 2 consécutives → baisser d'environ 5 % (arrondi 0,5 lb)."""
    if not sessions or not current_weight:
        return None
    d0, e0 = sessions[0][0], sessions[0][1]
    snap0 = sessions[0][2] if len(sessions[0]) > 2 else None
    rest = list(sessions[1:])
    best = e1rm_regression(e0, rest, d0, snap0)
    if best is None:
        return None
    w = float(current_weight)
    w_txt = f"{w:g}"
    drop = (f"↓ 1RM estimé {float(e0):.0f} lbs vs {best:.0f} lbs "
            f"(meilleur des {REGRESSION_REFERENCE_SESSIONS} dernières séances, {REGRESSION_WINDOW_DAYS} jours)")
    snap1 = rest[0][2] if rest and len(rest[0]) > 2 else None
    if rest and rest[0][0] and e1rm_regression(rest[0][1], rest[1:], rest[0][0], snap1) is not None:
        new_w = round(w * REGRESSION_E1RM_RATIO * 2) / 2
        return {"weight": new_w, "action": "decrease", "best": best,
                "reason": f"{drop}, 2 séances de suite. Baisse d'environ 5 % : {new_w:g} lbs."}
    return {"weight": w, "action": "maintain", "best": best,
            "reason": f"{drop}. Garde {w_txt} lbs, récupère avant d'augmenter."}

# Legacy aliases
_RPE_INCREASE = _RPE_INCREASE_FULL
_RPE_DECREASE = _RPE_DECREASE_FULL




def parse_reps(reps_str: str) -> list[int]:
    if not reps_str or reps_str.isspace():
        raise ValueError("Champ reps vide")
    cleaned = "".join(reps_str.split())
    for sep in [",", ";"]:
        if sep in cleaned:
            parts = cleaned.split(sep)
            break
    else:
        parts = [cleaned]
    try:
        return [int(p) for p in parts if p.strip()]
    except ValueError:
        raise ValueError(f"Format invalide '{reps_str}' → ex: 7,6,5,5")


def compute_progression_rate(history: list[dict]) -> float | None:
    """
    Weekly e1RM gain rate (lbs/week) via linear regression on last 28 days.
    Positive = gaining, negative = regressing. None if < 2 data points.
    """
    if not history or len(history) < 2:
        return None
    from utils import _today_mtl
    today = _date_cls.fromisoformat(_today_mtl())
    entries: list[tuple[float, float]] = []
    for e in history:
        try:
            d = _date_cls.fromisoformat(str(e.get("date", ""))[:10])
            age_days = (today - d).days
            if age_days <= 28 and e.get("1rm"):
                entries.append((age_days, float(e["1rm"])))
        except Exception as e:
            logger.exception("compute_progression_rate entry failed: %s", e)
    if len(entries) < 2:
        return None
    n = len(entries)
    x_vals = [e[0] for e in entries]
    y_vals = [e[1] for e in entries]
    x_mean = sum(x_vals) / n
    y_mean = sum(y_vals) / n
    num  = sum((x - x_mean) * (y - y_mean) for x, y in zip(x_vals, y_vals))
    den  = sum((x - x_mean) ** 2 for x in x_vals)
    if den == 0:
        return None
    return round(-num / den * 7, 2)   # positive = gaining lbs/week


def _suggest_uncapped(
    exercise: str,
    current_weight: float,
    last_reps: str,
    rpe: float | None,
    inc: float,
    history: list[dict] | None,
    avg_rir: float | None,
    scheme: str | None,
) -> tuple[float, str]:
    """Core suggestion logic — no fatigue cap applied here."""
    # RIR → approximate RPE fallback
    if rpe is None and avg_rir is not None:
        rpe = round(10.0 - avg_rir, 1)

    if rpe is not None:
        if rpe <= _RPE_INCREASE_FULL:
            return (round(current_weight + inc, 1), "increase")

        elif rpe <= _RPE_INCREASE_HALF:
            return (round(current_weight + inc * 0.5, 1), "increase")

        elif rpe < _RPE_DECREASE_HALF:
            # Maintain zone — tendance 4 semaines (la régression est traitée dans suggest_next_weight)
            rate = compute_progression_rate(history) if history else None
            if rate is not None:
                if rate < _RATE_STALL:
                    # Stalling → half increment nudge
                    return (round(current_weight + inc * 0.5, 1), "increase")
            return (current_weight, "maintain")

        elif rpe < _RPE_DECREASE_FULL:
            return (round(max(0.0, current_weight - inc * 0.5), 1), "decrease")

        else:
            return (round(max(0.0, current_weight - inc), 1), "decrease")

    # Reps-based fallback — plage de la prescription ; illisible → maintien (rien d'inventé)
    rule = rep_range(scheme)
    if rule is None or not last_reps or last_reps.isspace():
        return (current_weight, "maintain")
    try:
        reps = parse_reps(last_reps)
        if reps and all(r >= rule["min"] for r in reps):
            return (round(current_weight + inc, 1), "increase")
    except Exception as e:
        logger.warning("_suggest_uncapped reps parse failed: %s", e)
    return (current_weight, "maintain")


def suggest_next_weight(
    exercise: str,
    current_weight: float,
    last_reps: str,
    rpe: float | None = None,
    *,
    scheme: str | None,
    inventory: dict | None = None,
    history: list[dict] | None = None,
    avg_rir: float | None = None,
    fatigue_score: int | None = None,
    hrv_zone: str | None = None,
    variant: str | None = None,
) -> tuple[float, str]:
    """
    Returns (suggested_weight, action) where action ∈ {increase, maintain, decrease}.

    Priority order for caps (highest wins) :
      1. hrv_zone == 'red'   → block any increase (HRV override)
      2. fatigue_score >= 70 → block any increase
      3. fatigue_score >= 50 → cap to half increment
    """
    inc = _get_increment(exercise, inventory)
    new_w, action = _suggest_uncapped(exercise, current_weight, last_reps, rpe, inc, history, avg_rir, scheme)

    # Régression (définition unique) : jamais de hausse. Une baisse RPE plus forte reste.
    # RIR ≥ 3 = réduction intentionnelle → pas de régression (même règle que smart_progression).
    if history and not (avg_rir is not None and avg_rir >= 3):
        from utils import _today_mtl
        today = _today_mtl()
        # Lot 2 : seulement la variante du log jugé (inconnue → aucune référence, aucun jugement).
        prior = sorted((e for e in same_variant(history, variant) if str(e.get("date", ""))[:10] < today),
                       key=lambda e: str(e.get("date", "")), reverse=True)
        adv = regression_advice([(today, estimate_1rm(current_weight, last_reps))]
                                + [(str(e.get("date", ""))[:10], e.get("1rm")) for e in prior], current_weight)
        if adv and not (action == "decrease" and new_w <= adv["weight"]):
            return adv["weight"], adv["action"]

    # HRV red zone — block weight increase regardless of RPE
    if hrv_zone == "red" and action == "increase":
        return (current_weight, "maintain")

    # Fatigue cap
    if fatigue_score is not None and action == "increase":
        if fatigue_score >= 70:
            return (current_weight, "maintain")
        if fatigue_score >= 50:
            max_w = round(current_weight + inc * 0.5, 1)
            return (min(new_w, max_w), action)

    return new_w, action


# ── Legacy helpers ─────────────────────────────────────────────────────────

def next_weight(exercise: str, current_weight: float) -> float:
    return round(current_weight + _get_increment(exercise), 1)


def estimate_1rm(weight: float, reps_str: str) -> float | None:
    """Estime le 1RM via le meilleur set (max reps du string).

    ≤10 reps → Epley   weight × (1 + reps/30)       — Epley (1985)
    11-15    → Brzycki  weight × (36 / (37 - reps))  — Brzycki (1993), conservateur
    >15 reps → None    — trop imprécis; les engines per-set itèrent avant d'appeler
    """
    try:
        reps = parse_reps(reps_str)
        if not reps:
            return 0.0
        max_r = max(reps)
        if max_r > 15:
            return None
        if max_r > 10:
            return round(weight * (36 / (37 - max_r)), 1)
        return round(weight * (1 + max_r / 30), 1)
    except Exception as e:
        logger.exception("estimate_1rm failed: %s", e)
        return 0.0


def estimate_1rm_confidence(reps: float) -> str:
    """Niveau de confiance de l'estimation 1RM.

    "high"   : ≤10 reps  — Epley précis
    "medium" : 11-15 reps — Brzycki, afficher avec avertissement
    """
    if reps <= 10:
        return "high"
    if reps <= 15:
        return "medium"
    return "medium"


def progression_status(reps_str: str, scheme: str | None) -> str | None:
    """Séries au niveau de la prescription. Prescription illisible → None (pas de cible inventée)."""
    rule = rep_range(scheme)
    if rule is None:
        return None
    try:
        reps = parse_reps(reps_str)
        hit = sum(1 for r in reps if r >= rule["min"])
        return f"{hit}/{len(reps)} séries au target ({rule['min']}-{rule['max']} reps)"
    except Exception:
        return "Erreur format reps"
