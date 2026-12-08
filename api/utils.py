# api/utils.py — shared helpers used by blueprints and index.py
from __future__ import annotations
import os, re as _re
from datetime import datetime, date, timedelta


# ── Timezone Montréal (gère l'heure d'été) ───────────────────
def _now_mtl() -> datetime:
    # 1. zoneinfo + tzdata
    try:
        from zoneinfo import ZoneInfo
        return datetime.now(ZoneInfo("America/Montreal"))
    except Exception:
        pass
    # 2. pytz
    try:
        import pytz
        return datetime.now(pytz.timezone("America/Montreal"))
    except Exception:
        pass
    # 3. Calcul DST manuel (aucune dépendance)
    from datetime import timezone, timedelta as td
    utc = datetime.now(timezone.utc)
    def nth_sunday(y, m, n):
        first = datetime(y, m, 1)
        return first + td(days=(6 - first.weekday()) % 7 + 7 * (n - 1))
    y = utc.year
    dst_start = nth_sunday(y, 3,  2).replace(hour=7, tzinfo=timezone.utc)
    dst_end   = nth_sunday(y, 11, 1).replace(hour=6, tzinfo=timezone.utc)
    offset = -4 if dst_start <= utc < dst_end else -5
    return utc.astimezone(timezone(td(hours=offset)))

def _today_mtl() -> str:
    return _now_mtl().strftime("%Y-%m-%d")

def _today_mtl_date() -> date:
    """Return today's date as a date object in Montreal timezone."""
    return date.fromisoformat(_today_mtl())

def _hour_mtl() -> int:
    return _now_mtl().hour


def _parse_iso_aware(ts: str) -> datetime:
    """Parse ISO 8601. Lève ValueError si vide, invalide ou sans fuseau horaire."""
    if not isinstance(ts, str) or not ts:
        raise ValueError("timestamp ISO 8601 requis")
    dt = datetime.fromisoformat(ts.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        raise ValueError("timestamp doit inclure un fuseau horaire")
    return dt


def mtl_date_of(ts: str) -> str:
    """Date civile America/Montreal (YYYY-MM-DD) d'un ISO 8601 aware."""
    from zoneinfo import ZoneInfo
    return _parse_iso_aware(ts).astimezone(ZoneInfo("America/Montreal")).date().isoformat()


def mtl_hour_of(ts: str) -> int:
    """Heure civile America/Montreal (0-23) d'un ISO 8601 aware."""
    from zoneinfo import ZoneInfo
    return _parse_iso_aware(ts).astimezone(ZoneInfo("America/Montreal")).hour


def get_nutrition_time_context(target_date: str | None = None) -> dict:
    """Temporal context for nutrition scoring.

    progress: 0.0 (wake) → 1.0 (nutrition end time, default 21:00)
    is_too_early:  progress < 0.20 — skip today's data to avoid false deficits
    is_end_of_day: progress > 0.80 — day is reliable enough to score fully
    """
    today = _today_mtl()
    if target_date and target_date < today:
        return {"progress": 1.0, "is_too_early": False, "is_end_of_day": True,
                "wake_time": "07:00", "end_time": "21:00", "current_hour": 23}

    now = _now_mtl()
    current_minutes = now.hour * 60 + now.minute

    wake_time_str = "07:00"
    try:
        import db as _db
        recs = _db.get_recovery_logs(limit=7) or []
        recent = next((r for r in recs if r.get("wake_time")), None)
        if recent:
            wake_time_str = str(recent["wake_time"])[:5]
    except Exception:
        pass

    end_time_str = "21:00"
    try:
        import db as _db
        settings = _db.get_nutrition_settings() or {}
        if settings.get("nutrition_end_time"):
            end_time_str = str(settings["nutrition_end_time"])[:5]
    except Exception:
        pass

    def _hhmm_to_min(s: str) -> int:
        try:
            h, m = s.split(":")
            return int(h) * 60 + int(m)
        except Exception:
            return 0

    wake_min = _hhmm_to_min(wake_time_str)
    end_min  = _hhmm_to_min(end_time_str)
    window   = max(1, end_min - wake_min)
    elapsed  = current_minutes - wake_min
    progress = max(0.0, min(1.0, elapsed / window))

    return {
        "progress":      round(progress, 3),
        "is_too_early":  progress < 0.20,
        "is_end_of_day": progress > 0.80,
        "wake_time":     wake_time_str,
        "end_time":      end_time_str,
        "current_hour":  now.hour,
    }


def cap_scheme_sets(scheme: str, max_sets: int = 3) -> str:
    """Cap the set count in a scheme string. '4x8' → '3x8', '3x8-12' unchanged."""
    m = _re.match(r'^(\d+)(x.+)$', scheme or "", _re.IGNORECASE)
    return f"{max_sets}{m.group(2)}" if m and int(m.group(1)) > max_sets else (scheme or "")


# ── Input validation ─────────────────────────────────────────

def require_fields(data: dict, *fields: str):
    """Return (data, None) when all fields are present and non-None/empty.
    Return (None, (response, status)) when any field is missing — caller should
    immediately return the error tuple:
        data, err = require_fields(body, "exercise", "reps")
        if err: return err
    """
    from flask import jsonify
    missing = [f for f in fields if not data.get(f) and data.get(f) != 0]
    if missing:
        return None, (jsonify({"error": f"Champs requis manquants : {', '.join(missing)}"}), 400)
    return data, None


# ── Helpers ─────────────────────────────────────────────────

def get_current_week() -> int:
    """Week number since user creation. Reads created_at from user_profile; falls back to 2026-03-03."""
    try:
        import db as _db
        profile     = _db.get_profile()
        created_str = (profile.get("created_at") or "2026-03-03T00:00:00")[:10]
        start       = date.fromisoformat(created_str)
    except Exception:
        start = date(2026, 3, 3)
    delta = date.fromisoformat(_today_mtl()) - start
    return max(1, (delta.days // 7) + 1)


def _monday_on_or_after(day: date) -> date:
    return day + timedelta(days=(7 - day.weekday()) % 7)


def deload_period_end(period: dict) -> date | None:
    """Fin effective d'une décharge : completed_at (arrêt) sinon scheduled_end."""
    raw = period.get("completed_at") or period.get("scheduled_end")
    try:
        return date.fromisoformat(str(raw)[:10]) if raw else None
    except Exception:
        return None


def _resolve_cycle_start(today: date | None = None) -> tuple[date | None, bool]:
    """HORLOGE UNIQUE du mésocycle (lot 4). Return (cycle_start, db_error).

    Début = programs.cycle_start_date du programme actif ; pas de date = pas de
    mésocycle (None, jamais de valeur inventée). Une décharge TERMINÉE après ce
    début ouvre un nouveau cycle au lundi qui suit sa fin (lundi même si elle finit
    un lundi) — calculé à la lecture, aucune tâche planifiée.
    `db_error` = True seulement si une lecture DB a levé une exception.
    """
    import db as _db
    today = today or date.fromisoformat(_today_mtl())
    try:
        start_str = _db.get_cycle_start_date()
    except Exception:
        return None, True
    if not start_str:
        return None, False
    try:
        start = date.fromisoformat(str(start_str)[:10])
    except Exception:
        return None, False
    try:
        periods = _db.get_deload_periods() or []
    except Exception:
        return None, True
    for period in periods:
        end = deload_period_end(period)
        if end is None or end >= today:
            continue  # décharge en cours ou à venir : le cycle courant continue
        start = max(start, _monday_on_or_after(end))
    return start, False


def weeks_since_cycle_start(today: date | None = None) -> float | None:
    """Semaines écoulées depuis le début du cycle courant (horloge unique) ; None sans cycle."""
    start, _ = _resolve_cycle_start(today)
    if start is None:
        return None
    today = today or date.fromisoformat(_today_mtl())
    return round((today - start).days / 7, 1)


def get_mesocycle_info() -> dict | None:
    """Return current mesocycle week + phase, or None when no cycle exists.

    Sources (décision 2026-11 : la décharge volontaire est la seule chose qui
    clôt le cycle, pas la semaine calendaire) :
      - cycle_start = horloge unique _resolve_cycle_start : programs.cycle_start_date
        du programme actif, avancée au lundi qui suit une décharge terminée ;
        None sans date (pas de mésocycle, jamais de date inventée).
      - phase = 'deload' si is_deload_day(today), sinon par semaine :
        S1-S2 accumulation / S3-S4 intensification / S5-S8 force /
        S9-S10 peak / S11+ Peak prolongé (label "Peak · semaine N").

    Le cycle ne s'auto-ferme plus — pas de phase "completed" ici.
    """
    from analytics_adapter import is_deload_day
    today = date.fromisoformat(_today_mtl())
    start, _db_err = _resolve_cycle_start()
    if start is None:
        return None
    week = max(1, ((today - start).days // 7) + 1)
    is_deload = is_deload_day(today)

    if is_deload:
        return {
            "week":             week,
            "phase":            "deload",
            "phase_label":      "Décharge",
            "rpe_target":       "5-6",
            "note":             "Vider la fatigue, préparer le prochain cycle.",
            "is_deload_today":  True,
        }

    if week <= 2:
        phase, phase_label, rpe_target = "accumulation", "S1-S2", "7"
        note = "Poser la base — préparer les tissus."
    elif week <= 4:
        phase, phase_label, rpe_target = "intensification", "S3-S4", "8"
        note = "Adapter le système nerveux."
    elif week <= 8:
        phase, phase_label, rpe_target = "force", "S5-S8", "8-9"
        note = "Recruter les fibres, gagner du kilo."
    elif week <= 10:
        phase, phase_label, rpe_target = "peak", "S9-S10", "9"
        note = "Test max, expression de la force."
    else:
        # S11+ sans décharge active : Peak prolongé. Libellé honnête "Peak · semaine N"
        # — pas "S9-S10" (mensonger), pas "completed" (plus d'auto-wrap).
        phase, phase_label, rpe_target = "peak", f"Peak · semaine {week}", "9"
        note = "Peak prolongé — décharge au moment choisi."

    return {
        "week":             week,
        "phase":            phase,
        "phase_label":      phase_label,
        "rpe_target":       rpe_target,
        "note":             note,
        "is_deload_today":  False,
    }


# ── Périodisation par phase (opt-in) ────────────────────────────────────────
# Seuils de hit rate ajustés selon la phase. Utilisés par smart_progression.py
# via get_phase_params(). Défaut (phase=None) → 0.90 compound / 1.00 isolation.
#
# Purge commit unif 11 sem : max_sets et rpe_deload_trigger étaient définis
# mais lus nulle part — dead code. Doctrine projet : delete not fix. Un futur
# cap de sets par phase se construira consciemment depuis la doctrine vivante
# (enum iOS Phase + schemes), pas depuis un vestige.
#
# Source : Israetel et al. (RP Hypertrophy).

_PHASE_PARAMS: dict[str, dict] = {
    "accumulation": {
        "hit_rate_compound":  0.85,   # Tolérant — reprise, apprentissage
        "hit_rate_isolation": 0.90,
    },
    "intensification": {
        "hit_rate_compound":  0.90,   # Standard, pic volume
        "hit_rate_isolation": 1.00,
    },
    "force": {
        "hit_rate_compound":  0.95,   # Strict — charges lourdes, chaque rep compte
        "hit_rate_isolation": 1.00,
    },
    "peak": {
        "hit_rate_compound":  0.95,   # Strict, expression max
        "hit_rate_isolation": 1.00,
    },
    "deload": {
        "hit_rate_compound":  0.80,   # On ne progresse pas — vider la fatigue
        "hit_rate_isolation": 0.80,
    },
}

_PHASE_PARAMS_DEFAULT: dict = {
    "hit_rate_compound":  0.90,
    "hit_rate_isolation": 1.00,
}


def get_phase_params(phase: str | None = None) -> dict:
    """Retourne les paramètres de progression pour la phase courante.

    Appelé par smart_progression quand la périodisation est activée.
    phase=None → paramètres par défaut (comportement actuel).
    """
    if not phase:
        return _PHASE_PARAMS_DEFAULT
    return _PHASE_PARAMS.get(phase, _PHASE_PARAMS_DEFAULT)


# ── Warm-up guidance (recommandations textuelles) ────────────────────────────
# Guidance préventive basée sur les patterns d'exercice de la séance.
# C'est une recommandation textuelle — pas de tracking, pas de blocage.

_WARMUP_GUIDANCE: dict[str, str] = {
    "squat":            "Barre vide × 10 → 50% × 5 → 70% × 3, puis working sets",
    "hinge":            "Barre vide × 10 → 50% × 5 → 70% × 3, puis working sets",
    "horizontal_push":  "Band pull-aparts × 15, barre vide × 10 → 50% × 5, puis working sets",
    "vertical_push":    "Rotations d'épaules × 15, 50% × 8 → 70% × 5, puis working sets",
    "horizontal_pull":  "Band pull-aparts × 15, 50% × 8 → 70% × 5, puis working sets",
    "vertical_pull":    "Mobilité épaules × 10, 50% × 8 → 70% × 5, puis working sets",
    "carry":            "Mobilité hanches × 10, 50% × 5, puis working sets",
    "core":             "Activation : dead bug × 10, planche 20s, puis working sets",
}

_WARMUP_DEFAULT = "2 sets progressifs : 50% × 8 puis 70% × 5 avant les working sets"


def get_warmup_guidance(patterns: list[str]) -> str:
    """Retourne une recommandation d'échauffement selon les patterns dominants de la séance.

    patterns : liste des patterns d'exercice (ex. ['horizontal_push', 'vertical_pull'])
    Retourne le guidage du premier pattern reconnu, sinon le défaut.
    """
    for p in patterns:
        if p in _WARMUP_GUIDANCE:
            return _WARMUP_GUIDANCE[p]
    return _WARMUP_DEFAULT


def allowed_file(filename):
    ALLOWED_EXTENSIONS = {'png', 'jpg', 'jpeg', 'gif'}
    return '.' in filename and filename.rsplit('.', 1)[1].lower() in ALLOWED_EXTENSIONS


def load_hiit_log() -> list:
    import db as _db
    return _db.get_hiit_logs(limit=200) or []


# Alias rétrocompatibilité — à supprimer quand tous les call sites sont migrés
load_hiit_log_local = load_hiit_log


# ── Scheme / Muscle helpers ───────────────────────────────────

def _parse_scheme(scheme: str) -> tuple[int, int, int]:
    """Parse '3x8-10' or '4×6' → (sets, rep_min, rep_max). Defaults: (3, 8, 12)."""
    m = _re.match(r'(\d+)\s*[xX×]\s*(\d+)(?:\s*[-–]\s*(\d+))?', scheme or "")
    if m:
        sets = max(1, min(int(m.group(1)), 8))
        rmin = int(m.group(2))
        rmax = int(m.group(3)) if m.group(3) else rmin
        return sets, rmin, rmax
    return 3, 8, 12


_UNIT_SCHEME = _re.compile(r'\s*\d+\s*[xX×]\s*\d+(?:\s*-\s*\d+)?\s*(?:s|sec|min|m|km)\s*', _re.I)


def scheme_has_unit(scheme: str | None) -> bool:
    """« 3x30s », « 1x30min », « 2x30-40m », « 1x2km » : prescription en durée ou distance, pas en reps."""
    return bool(_UNIT_SCHEME.fullmatch(scheme or ""))


def parse_scheme_strict(scheme: str) -> tuple[int, int, int] | None:
    """Comme _parse_scheme, mais None si le schéma est illisible (« 1xmax ») :
    jamais de 3×8-12 inventé."""
    if not _re.match(r'\s*\d+\s*[xX×]\s*\d+', scheme or ""):
        return None
    return _parse_scheme(scheme)


def prescriptions_by_session(flat_program: dict, weights: dict, fatigue_score) -> dict:
    """{séance: {exercice: prescription}} — un même exercice peut avoir un schéma
    différent selon la séance. Schéma illisible → pas de prescription (la carte
    utilise le schéma)."""
    from progression import prescribe_volume
    out = {}
    for session, exos in flat_program.items():
        per = {}
        for ex_name, scheme in exos.items():
            parsed = parse_scheme_strict(str(scheme))
            if parsed is None:
                continue
            base_sets, rmin, rmax = parsed
            per[ex_name] = prescribe_volume(
                exercise=ex_name, base_sets=base_sets, rep_min=rmin, rep_max=rmax,
                fatigue_score=fatigue_score, history=weights.get(ex_name, {}).get("history", []),
            )
        out[session] = per
    return out


_MUSCLE_ALIASES: dict = {
    # Quads
    "quads":           "quadriceps",
    "quad":            "quadriceps",
    # Delts
    "delts":              "deltoids",
    "delt":               "deltoids",
    "shoulders":          "deltoids",
    "shoulder":           "deltoids",
    "anterior deltoid":   "deltoids",
    "lateral deltoid":    "deltoids",
    # rear delt — canonical key matches MUSCLE_LANDMARKS
    "rear deltoid":       "rear delt",
    "rear delts":         "rear delt",
    "rear_delts":         "rear delt",
    "posterior deltoid":  "rear delt",
    "rotator_cuff":       "rear delt",
    # Chest
    "pectorals":       "chest",
    "pectoral":        "chest",
    "upper chest":     "chest",
    "lower chest":     "chest",
    "pecs":            "chest",
    # Traps
    "traps":           "trapezius",
    "trap":            "trapezius",
    # Back (accessoires → lats parent, Option A)
    "back":            "lats",
    "upper back":      "lats",
    "lower back":      "lats",
    "rhomboids":       "lats",
    # Calves (soleus fait partie du complexe → calves parent)
    "calf":            "calves",
    "soleus":          "calves",
    # Arms
    "brachialis":      "biceps",
    # Brachio-radial = avant-bras (même classement que exercise_taxonomy_data : Avant-bras).
    "brachioradialis": "forearms",
    "avant bras":      "forearms",
    # External rotators → rear deltoid canonical
    "external rotators": "rear delt",
    # Core (rectus abdominis + obliques → core parent, Option A)
    "abdominaux":          "core",
    "abdominaux obliques": "core",
    "gainage":             "core",
    "abs":                 "core",
    "rectus abdominis":    "core",
    "obliques":            "core",
    # Glutes (canonical: "fessiers" — matches MUSCLE_LANDMARKS)
    "glutes":              "fessiers",
    "glute":               "fessiers",
    "gluteus":             "fessiers",
    "gluteus maximus":     "fessiers",
    "gluteus medius":      "fessiers",
    "fessier":             "fessiers",
    "hip thrust":          "fessiers",
    "adductors":           "fessiers",
    "biceps fémoral":      "hamstrings",
    # Hamstrings — variantes courantes
    "hams":                "hamstrings",
    "ham":                 "hamstrings",
    "ischio-jambiers":     "hamstrings",
    "ischiojambiers":      "hamstrings",
    # ── Variantes FR Title Case du catalogue (migrations 070/088/090/093) ──
    # Pectoraux + sous-régions → chest
    "pectoraux":           "chest",
    "pectoral supérieur":  "chest",
    "pectoral moyen":      "chest",
    "pectoral inférieur":  "chest",
    # Dos + accessoires → lats
    "dos":                 "lats",
    "grand dorsal":        "lats",
    # Trapèzes + sous-régions → trapezius
    "trapèzes":            "trapezius",
    "trapèze supérieur":   "trapezius",
    "trapèze inférieur":   "trapezius",
    "trapèze moyen":       "trapezius",
    # Deltoïdes FR
    "deltoïde antérieur":  "deltoids",
    "deltoïde médial":     "deltoids",
    "deltoïde postérieur": "rear delt",
    "coiffe des rotateurs": "deltoids",
    # Fessiers FR
    "moyen fessier":       "fessiers",
    "grand fessier":       "fessiers",
    # Mollets FR
    "gastrocnémien":       "calves",
    # Dos FR (sous-régions)
    "rhomboïdes":          "lats",
    "érecteurs du rachis": "lats",
    # Pectoraux FR
    "pectoral majeur":     "chest",
    # Core FR
    "droit abdominal":     "core",
    # Synonymes exacts de l'éditeur : préserver l'attribution des anciennes
    # valeurs lors de la normalisation du catalogue (audit 2026-11-07).
    "droit de l'abdomen":  "core",
    "brachial":           "biceps",
    "trapèze — chef supérieur": "trapezius",
    "trapèze — chef moyen":     "trapezius",
    "trapèze — chef inférieur": "trapezius",
    # Rotator cuff — alignement avec "coiffe des rotateurs" → Épaules.
    # (Ancien : "rear delt"/Arrière d'épaule — anatomiquement incorrect, la
    # coiffe des rotateurs = supra/infra-épineux + petit rond + sous-scap,
    # muscles rotateurs profonds, distincts du deltoïde postérieur.)
    "rotator_cuff":        "deltoids",
    # Hanches / Fléchisseurs de hanche : groupe doctrine, exclu du volume
    # (cohérent avec TrainingDoctrine._excludedFromVolume côté iOS). La
    # normalisation résout vers "hanches", qui est filtré en amont par
    # analytics_adapter._canonical_muscle_value.
    "fléchisseurs de hanche": "hanches",
    "hip flexors":            "hanches",
    "hip_flexors":            "hanches",
    # Orphelines fusions — 2026-11-09 : sous-régions pré-existantes au cockpit,
    # non touchées par migration catalogue 46. Volume + zone au niveau groupe.
    "biceps fémoral — longue portion": "hamstrings",
    "biceps fémoral — courte portion": "hamstrings",
    "triceps brachial":                 "triceps",
    "triceps — longue portion":         "triceps",
    "triceps — chef latéral":           "triceps",
    "triceps — chef médial":            "triceps",
    "pectoral majeur — chef costal":    "chest",
    "pectoral majeur — chef claviculaire": "chest",
    "pectoral majeur — chef sternal":   "chest",
    "deltoïdes":                        "deltoids",
    "grand rond":                       "lats",
    "splénius":                         "neck",
    "sterno-cléido-mastoïdien":         "neck",
    "fléchisseurs des doigts":          "forearms",
    # Thoracique = mobilité thoracique, pas du volume d'hypertrophie —
    # décision explicite Vince : exclu du volume, ne gonfle PAS Dos.
    "thoracique":                       "autre",
    # Adducteurs : DÉLIBÉRÉMENT PAS FUSIONNÉ. Muscle canonique sans
    # landmark, visible comme tuile avec son volume (pas vers Hanches
    # — sinon volume disparaîtrait).
}


# Nom d'affichage FR unique par clé canonique MUSCLE_LANDMARKS.
# Défini à UN SEUL endroit — le backend produit ces noms, l'iOS les affiche
# tels quels (zéro double traduction). Les muscles catalogue qui n'ont pas de
# clé landmark (legs, arms, Jambes, Thoracique) gardent leur nom brut.
_LANDMARK_DISPLAY_FR: dict[str, str] = {
    "chest":      "Pectoraux",
    "lats":       "Dos",
    "deltoids":   "Épaules",
    "rear delt":  "Arrière d'épaule",
    "trapezius":  "Trapèzes",
    "biceps":     "Biceps",
    "triceps":    "Triceps",
    "quadriceps": "Quadriceps",
    "hamstrings": "Ischio-jambiers",
    "fessiers":   "Fessiers",
    "calves":     "Mollets",
    "core":       "Abdominaux",
    "forearms":   "Avant-bras",
    "neck":       "Cou",
}


def canonical_muscle_display(muscle: str) -> str | None:
    """Pour un nom brut du catalogue, retourne le nom FR canonique à afficher
    (ex. "chest" → "Pectoraux", "Pectoral supérieur" → "Pectoraux"), ou None
    si le muscle ne résout vers aucune clé LANDMARKS (legs, arms, Jambes,
    Thoracique...). Point d'entrée unique côté backend — permet à l'adapter
    de fusionner tous les noms équivalents en UNE ligne de workload.
    """
    if not isinstance(muscle, str) or not muscle.strip():
        return None
    normalized = _normalize_muscle(muscle)
    return _LANDMARK_DISPLAY_FR.get(normalized)

_DISPLAY_FR_TO_LANDMARK: dict[str, str] = {fr.casefold(): key for key, fr in _LANDMARK_DISPLAY_FR.items()}

_MUSCLE_JUNK = {"other", "cardio", "conditioning", "full body", "cardiovascular system"}

def _normalize_muscle(name: str) -> str:
    return _MUSCLE_ALIASES.get(name.lower().strip(), name.lower().strip())


def landmarks_for_muscle(muscle: str) -> dict[str, int] | None:
    """Retourne {"mev": int, "mav": int, "mrv": int} pour la plage hebdo du
    muscle, ou None si aucune plage n'est connue (muscle hors doctrine
    Israetel : ex. petits muscles non landmarkés).

    Normalise via `_normalize_muscle` : "Chest" → "chest", "glutes" →
    "fessiers", etc. Point d'entrée unique côté backend pour que l'iOS
    reçoive une map figée sans refaire la normalisation.
    """
    if not isinstance(muscle, str) or not muscle.strip():
        return None
    normalized = _normalize_muscle(muscle)
    if normalized in MUSCLE_LANDMARKS:
        return MUSCLE_LANDMARKS[normalized]
    # Nom d'affichage canonique (« Épaules », « Mollets », « Arrière d'épaule »…) :
    # même table, via le nom FR produit par canonical_muscle_display.
    key = _DISPLAY_FR_TO_LANDMARK.get(muscle.strip().casefold())
    return MUSCLE_LANDMARKS.get(key) if key else None


# Weekly set landmarks per muscle (MEV/MAV/MRV — Israetel et al.)
# Keys match _normalize_muscle() output
MUSCLE_LANDMARKS: dict[str, dict] = {
    "chest":      {"mev": 8,  "mav": 16, "mrv": 22},
    "lats":       {"mev": 10, "mav": 18, "mrv": 25},
    "deltoids":   {"mev": 8,  "mav": 16, "mrv": 22},
    "rear delt":  {"mev": 6,  "mav": 14, "mrv": 20},
    "trapezius":  {"mev": 4,  "mav": 12, "mrv": 18},
    "biceps":     {"mev": 6,  "mav": 14, "mrv": 20},
    "triceps":    {"mev": 6,  "mav": 14, "mrv": 18},
    "quadriceps": {"mev": 8,  "mav": 16, "mrv": 22},
    "hamstrings": {"mev": 6,  "mav": 12, "mrv": 16},
    "fessiers":   {"mev": 4,  "mav": 12, "mrv": 16},
    "calves":     {"mev": 8,  "mav": 16, "mrv": 20},
    "core":       {"mev": 4,  "mav": 16, "mrv": 25},
    "forearms":   {"mev": 4,  "mav": 10, "mrv": 14},
    "neck":       {"mev": 4,  "mav": 10, "mrv": 14},
}


def _calc_weekly_sets_per_muscle(weights: dict, inventory: dict) -> dict[str, int]:
    """Count total sets per muscle touching (muscles[]) in the last 7 days.
    Dédup: chaque set compte 1× par muscle même si le nom apparaît sous deux alias.
    Exclut les exos tracking_type='mobility' (n'entrent pas dans le budget volume)."""
    from datetime import date, timedelta
    from progression import parse_reps
    cutoff = (date.fromisoformat(_today_mtl()) - timedelta(days=7)).isoformat()
    weekly: dict[str, int] = {}
    for ex_name, ex_data in weights.items():
        info = inventory.get(ex_name) or {}
        if (info.get("tracking_type") or "").lower() == "mobility":
            continue
        raw_muscles = info.get("muscles") or []
        muscles = {_normalize_muscle(m) for m in raw_muscles if _normalize_muscle(m) not in _MUSCLE_JUNK}
        if not muscles:
            continue
        for entry in ex_data.get("history", []):
            d = entry.get("date") or ""
            if d < cutoff:
                break  # history is newest-first
            if entry.get("sets"):
                n_sets = len(entry["sets"])
            else:
                try:
                    n_sets = len(parse_reps(entry.get("reps") or ""))
                except Exception:
                    n_sets = 1
            for muscle in muscles:
                weekly[muscle] = weekly.get(muscle, 0) + n_sets
    return weekly


def _calc_weekly_indirect_per_muscle(weights: dict, inventory: dict) -> dict[str, int]:
    """Sets où le muscle est SECONDAIRE : normalisé ∈ muscles[] et ≠ muscle_group primaire.
    Comptage DIRECT (pas de soustraction total−direct — cf. dossier landmarks 2026-09,
    la soustraction se casse quand muscles[] contient aussi le muscle primaire → doublons).
    Exclut les exos tracking_type='mobility'."""
    from datetime import date, timedelta
    from progression import parse_reps
    cutoff = (date.fromisoformat(_today_mtl()) - timedelta(days=7)).isoformat()
    weekly: dict[str, int] = {}
    for ex_name, ex_data in weights.items():
        info = inventory.get(ex_name) or {}
        if (info.get("tracking_type") or "").lower() == "mobility":
            continue
        primary_key = _MUSCLE_GROUP_FR_TO_EN.get((info.get("muscle_group") or "").strip().lower())
        raw_muscles = info.get("muscles") or []
        secondary = {_normalize_muscle(m) for m in raw_muscles if _normalize_muscle(m) not in _MUSCLE_JUNK}
        secondary.discard(primary_key)  # retire le primaire → ne reste que le secondaire
        if not secondary:
            continue
        for entry in ex_data.get("history", []):
            d = entry.get("date") or ""
            if d < cutoff:
                break
            if entry.get("sets"):
                n_sets = len(entry["sets"])
            else:
                try:
                    n_sets = len(parse_reps(entry.get("reps") or ""))
                except Exception:
                    n_sets = 1
            for muscle in secondary:
                weekly[muscle] = weekly.get(muscle, 0) + n_sets
    return weekly


# French muscle_group → normalized English key (same keys as MUSCLE_LANDMARKS)
_MUSCLE_GROUP_FR_TO_EN: dict[str, str] = {
    "pectoraux":         "chest",
    "dos":               "lats",
    "épaules":           "deltoids",
    "shoulders":         "deltoids",
    "épaules post.":     "rear delt",
    "biceps":            "biceps",
    "triceps":           "triceps",
    "quadriceps":        "quadriceps",
    "ischio-jambiers":   "hamstrings",
    "fessiers":          "fessiers",
    "mollets":           "calves",
    "abdominaux":        "core",
    "core":              "core",
    "avant-bras":        "forearms",
    "trapèzes":          "trapezius",
    "cou":               "neck",
}


def _calc_weekly_specific_breakdown(weights: dict, inventory: dict) -> dict[str, dict[str, int]]:
    """Return {muscle_key: {specific_name: sets}} for exercises with muscle_specific set, last 7 days.

    Used to show 'Épaules → Deltoïde postérieur: X sets' in the volume landmarks card.
    Only populated for exercises where muscle_specific is explicitly set (new taxonomy).
    Exclut les exos tracking_type='mobility' (n'entrent pas dans le budget volume).
    """
    from datetime import date, timedelta
    from progression import parse_reps
    cutoff = (date.fromisoformat(_today_mtl()) - timedelta(days=7)).isoformat()
    result: dict[str, dict[str, int]] = {}
    for ex_name, ex_data in weights.items():
        inv = inventory.get(ex_name) or {}
        if (inv.get("tracking_type") or "").lower() == "mobility":
            continue
        muscle_group_fr  = (inv.get("muscle_group")  or "").strip()
        muscle_specific  = (inv.get("muscle_specific") or "").strip()
        if not muscle_group_fr or not muscle_specific:
            continue
        muscle_key = _MUSCLE_GROUP_FR_TO_EN.get(muscle_group_fr.lower())
        if not muscle_key:
            continue
        for entry in ex_data.get("history", []):
            d = entry.get("date") or ""
            if d < cutoff:
                break
            if entry.get("sets"):
                n_sets = len(entry["sets"])
            else:
                try:
                    n_sets = len(parse_reps(entry.get("reps") or ""))
                except Exception:
                    n_sets = 1
            by_key = result.setdefault(muscle_key, {})
            by_key[muscle_specific] = by_key.get(muscle_specific, 0) + n_sets
    return result


def _calc_muscle_stats(sessions: dict, weights: dict, inventory: dict) -> dict:
    """Compute per-muscle volume from weights history × inventory muscles.

    sessions.exos is unreliable (often empty in relational layer), so we
    derive exercise dates directly from weights history entries.

    Muscle names are normalized via _MUSCLE_ALIASES to merge duplicates
    (e.g. 'quads' + 'quadriceps' → 'quadriceps').

    Returns {muscle: {volume, sessions, last_date}}.
    """
    from progression import parse_reps
    muscle_data: dict = {}
    # Track which muscles were hit per date to avoid double-counting sessions
    date_muscles_seen: dict = {}

    for ex_name, ex_data in weights.items():
        raw_muscles = (inventory.get(ex_name) or {}).get("muscles") or []
        muscles = [_normalize_muscle(m) for m in raw_muscles if _normalize_muscle(m) not in _MUSCLE_JUNK]
        if not muscles:
            continue
        history = ex_data.get("history") or []
        for entry in history:
            date      = entry.get("date", "")
            if not date:
                continue
            w         = float(entry.get("weight") or 0)
            reps_list = parse_reps(entry.get("reps") or "")
            vol       = round(w * sum(reps_list), 2) if w > 0 and reps_list else 0.0

            for muscle in muscles:
                if muscle not in muscle_data:
                    muscle_data[muscle] = {"volume": 0.0, "sessions": 0, "last_date": ""}
                muscle_data[muscle]["volume"] = round(muscle_data[muscle]["volume"] + vol, 2)
                # Count one session per (muscle, date) pair
                key = (muscle, date)
                if key not in date_muscles_seen:
                    date_muscles_seen[key] = True
                    muscle_data[muscle]["sessions"] += 1
                if date > muscle_data[muscle]["last_date"]:
                    muscle_data[muscle]["last_date"] = date
    return muscle_data

