"""Catalogue (C3) — mise en forme serveur : tous les libellés que l'app affiche viennent d'ici.

Module pur (aucun accès base) : les routes lui passent les lignes déjà lues.
"""
from __future__ import annotations

from datetime import date

from exercise_taxonomy import GROUPS, PATTERNS
from progression import tag_variant

EQUIPMENT_LABELS = {
    "barbell": "Barre", "ez_bar": "Barre EZ", "landmine": "Landmine", "dumbbell": "Haltères", "cable_single": "Câble",
    "cable_double": "Câble ×2", "machine": "Machine", "press": "Presse", "fixed_weight": "Poids fixe",
    "bodyweight": "Poids du corps", "endurance": "Sans charge", "trap_bar": "Trap bar", "smith": "Smith",
    "plate_machine": "Machine à plaques", "dumbbell_single": "Un haltère",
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


def prescription_text(name: str, row: dict, active: dict | None) -> str | None:
    """Prescription utilisée par le badge effectif, avec sa séance (« 3×6-10 · Legs A ») ;
    hors programme actif : default_scheme."""
    from exercise_taxonomy import prescribed
    scheme, session = prescribed(name, row.get("default_scheme"), active)
    text = prescription(scheme)
    return f"{text} · {session}" if text and session else text


def subtitle(row: dict, name: str = "", active: dict | None = None) -> str:
    """Sans la séance : la liste l'affiche déjà en puce (retour build C5)."""
    from exercise_taxonomy import prescribed
    parts = [EQUIPMENT_LABELS.get(row.get("weight_type")), PATTERNS.get(row.get("movement_pattern")),
             prescription(prescribed(name, row.get("default_scheme"), active)[0])]
    return " · ".join(p for p in parts if p)


def catalogue_item(name: str, row: dict, aliases: list[str], active_sessions: list[str],
                   active: dict | None = None) -> dict:
    return {
        "id": row.get("id"), "name": name, "aliases": aliases,
        "muscle_group": row.get("muscle_group"), "equipment": row.get("weight_type"),
        "movement": row.get("movement_pattern"), "subtitle": subtitle(row, name, active),
        "profile": profile(row), "active_sessions": active_sessions,
    }


def aliases_by_name(exercises: dict, replaced: list[dict]) -> dict[str, list[str]]:
    """{nom: [anciens noms (archivés remplacés par lui), alias saisi]} — liste et sélecteur."""
    by_id = {row.get("id"): name for name, row in exercises.items()}
    aliases: dict[str, list[str]] = {name: [] for name in exercises}
    for r in replaced:
        target = by_id.get(r.get("replaced_by"))
        if target:
            aliases[target].append(r["name"])
    for name, row in exercises.items():
        if row.get("alternate_name"):
            aliases[name].append(row["alternate_name"])
    return aliases


def build_catalogue(exercises: dict, replaced: list[dict], active_program: dict | None,
                    active_sessions: dict) -> dict:
    """exercises {nom: ligne active} ; replaced [{name, replaced_by}] ; active_sessions {séance: {exercice: scheme}}."""
    aliases = aliases_by_name(exercises, replaced)
    sessions_of: dict[str, list[str]] = {}
    for session, exos in active_sessions.items():
        for ex in exos:
            sessions_of.setdefault(ex, []).append(session)
    items = [catalogue_item(n, r, sorted(aliases[n]), sorted(sessions_of.get(n, [])), active_sessions)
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


# ── Fiche (C3b) ─────────────────────────────────────────────────────────────

_TIMED_TRACKING = frozenset(("time", "mobility", "protocol", "cardio", "interval"))
_UNLOADED_EQUIPMENT = frozenset(("bodyweight", "endurance"))
_PERF = {
    "e1rm": ("e1RM estimé", "lb"), "best_load": ("Meilleure charge", "lb"),
    "best_duration": ("Meilleure durée", "s"), "best_reps": ("Meilleures reps", "reps"),
}


def performance_kind(row: dict) -> str:
    """e1rm (reps + charge) | best_load (explosif chargé, carry, durée chargée) |
    best_duration (durée sans charge) | best_reps (poids du corps en reps)."""
    from utils import scheme_has_unit
    loaded = row.get("weight_type") not in _UNLOADED_EQUIPMENT
    tracking = row.get("tracking_type")
    timed = tracking in _TIMED_TRACKING or scheme_has_unit(row.get("default_scheme"))
    if timed:
        return "best_load" if loaded else "best_duration"
    if tracking in ("plyo", "carry"):
        return "best_load" if loaded else "best_reps"
    return "e1rm" if loaded else "best_reps"


def _num(v) -> float | None:
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def log_sets(log: dict) -> list[tuple[float | None, float | None]]:
    """[(charge, reps|secondes)] par série. sets_json d'abord ; sinon colonnes weight/reps
    (weight peut y être une moyenne : seule source restante pour ces anciens logs)."""
    import json
    raw = log.get("sets_json")
    sets = json.loads(raw) if isinstance(raw, str) and raw.strip() else (raw or [])
    if isinstance(sets, list) and sets:
        return [(_num(s.get("weight")), _num(s.get("reps"))) for s in sets if isinstance(s, dict)]
    w = _num(log.get("weight"))
    return [(w, _num(r)) for r in str(log.get("reps") or "").split(",") if r.strip()]


def log_value(kind: str, log: dict) -> float | None:
    """Valeur de la séance pour la mesure ; None si la séance ne la renseigne pas."""
    sets = log_sets(log)
    if kind == "e1rm":
        from progression import estimate_1rm
        vals = [estimate_1rm(w, str(int(r))) for w, r in sets if w and w > 0 and r and r > 0]
        vals = [v for v in vals if v]
    elif kind == "best_load":
        vals = [w for w, _ in sets if w and w > 0]
    else:  # best_duration / best_reps : la colonne reps porte les secondes en durée
        vals = [r for _, r in sets if r and r > 0]
    return max(vals) if vals else None


def _fmt(v: float) -> str:
    """Nombre en français : virgule décimale (« 82,5 »), comme Santé (« 46,4 ms »)."""
    return f"{v:g}".replace(".", ",")


_MONTHS = ("janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc.")


def short_date(iso: str) -> str:
    """« 21 nov. »"""
    d = date.fromisoformat(str(iso)[:10])
    return f"{d.day} {_MONTHS[d.month - 1]}"


def rest_text(seconds: int) -> str:
    """0 → Aucun ; 45 → 45 s ; 120 → 2 min ; 90 → 1 min 30."""
    if not seconds:
        return "Aucun"
    m, s = divmod(int(seconds), 60)
    if not m:
        return f"{s} s"
    return f"{m} min" + (f" {s:02d}" if s else "")


def perf_text(kind: str, value: float, unit: str) -> str:
    """« 389 lb » (e1RM arrondi à la livre), « 82,5 lb », « 60 s », « 12 reps »."""
    return f"{_fmt(round(value) if kind == 'e1rm' else value)} {unit}"


def log_summary(kind: str, log: dict) -> str:
    sets = [(w, r) for w, r in log_sets(log) if r]
    if kind == "best_duration":
        return ", ".join(f"{_fmt(r)} s" for _, r in sets)
    if kind == "best_reps":
        return ", ".join(_fmt(r) for _, r in sets) + " reps"
    weights = {w for w, _ in sets}
    if len(weights) == 1 and next(iter(weights)):
        return f"{_fmt(next(iter(weights)))} lb × " + ", ".join(_fmt(r) for _, r in sets)
    return ", ".join(f"{_fmt(w or 0)} lb × {_fmt(r)}" for w, r in sets)


def _attributes(name: str, row: dict, active: dict | None) -> list[dict]:
    muscles = row.get("muscle_specific") or row.get("muscle_group") or ""
    secondary = row.get("secondary_muscles") or []
    if secondary:
        muscles += " · secondaires : " + ", ".join(secondary)
    presc = prescription_text(name, row, active)
    if presc and row.get("rest_seconds"):
        presc += f" · repos {rest_text(row['rest_seconds'])}"
    prof = profile(row)
    attrs = [("Muscles", muscles), ("Mouvement", PATTERNS.get(row.get("movement_pattern"))),
             ("Équipement", EQUIPMENT_LABELS.get(row.get("weight_type"))), ("Prescription", presc),
             ("Profil", prof and prof["label"])]
    return [{"label": k, "value": v} for k, v in attrs if v]


def alternative_names(name: str, row: dict, catalogue: dict) -> list[str]:
    """Même mouvement + même muscle précis (repli : groupe si pas de muscle précis)."""
    key = row.get("muscle_specific") or row.get("muscle_group")
    return [n for n, r in sorted(catalogue.items(), key=lambda kv: kv[0].casefold())
            if n != name and key and r.get("movement_pattern") == row.get("movement_pattern")
            and (r.get("muscle_specific") or r.get("muscle_group")) == key]


def _tagged(row: dict, logs: list[dict]) -> list[dict]:
    """Logs annotés variant / counts / in_curve, sans modifier ceux reçus."""
    return [tag_variant(dict(log), log.get("weight_type"), row.get("weight_type")) for log in logs]


def build_detail(name: str, row: dict, replaced: list[dict], logs: list[dict],
                 programs: list[dict], catalogue: dict, last_n: int = 5, active: dict | None = None) -> dict:
    """replaced [{id, name}] fusionnés dans cette fiche ; logs [{exercise_id, date, weight, reps,
    sets_json, weight_type}] plus récent d'abord ; programs [{name, active, sessions}] ; catalogue
    {nom: ligne}. Actuel, meilleur et courbe : variante par défaut seule ; dernières séances : toutes."""
    kind = performance_kind(row)
    from_names = {r["id"]: r["name"] for r in replaced}
    logs = _tagged(row, logs)
    points = [(log, log_value(kind, log)) for log in logs if log["in_curve"]]
    valued = [(log, v) for log, v in points if v is not None]
    label, unit = _PERF[kind]
    performance = ({"kind": kind, "label": label, "unit": unit,
                    "current": valued[0][1], "best": max(v for _, v in valued),
                    "current_text": perf_text(kind, valued[0][1], unit),
                    "best_text": perf_text(kind, max(v for _, v in valued), unit)}
                   if valued else {"kind": None, "label": None, "unit": None, "current": None, "best": None,
                       "current_text": None, "best_text": None})
    alternatives = [{"id": catalogue[n].get("id"), "name": n, "subtitle": subtitle(catalogue[n], n, active)}
                    for n in alternative_names(name, row, catalogue)]
    merged_names = sorted(from_names.values())
    return {
        "id": row.get("id"), "name": name, "attributes": _attributes(name, row, active), "programs": programs,
        "merged": {"text": "Inclut l'historique de " + ", ".join(merged_names)} if merged_names else None,
        "performance": performance,
        "progression": [{"date": log["date"], "value": v} for log, v in reversed(valued)],
        "last_sessions": [{"date": log["date"], "date_text": short_date(log["date"]), "summary": log_summary(kind, log),
                           "from_name": from_names.get(log.get("exercise_id")), "variant": log["variant"],
                           "counts": log["counts"]} for log in logs[:last_n]],
        "alternatives": alternatives,
        "form_values": {k: row.get(k) for k in FORM_FIELDS},
    }


def build_history_detail(row: dict, replaced: list[dict], logs: list[dict]) -> list[dict]:
    """?include=sets (C6c, outil MCP get_exercise_deep) : chaque séance avec ses séries, son RPE
    et sa performance selon les MÊMES règles que la fiche (performance_kind / log_value)."""
    kind = performance_kind(row)
    unit = _PERF[kind][1]
    from_names = {r["id"]: r["name"] for r in replaced}
    out = []
    for log in _tagged(row, logs):
        v = log_value(kind, log)
        out.append({"date": log["date"], "from_name": from_names.get(log.get("exercise_id")),
                    "sets": [{"weight": w, "reps": r} for w, r in log_sets(log)],
                    "rpe": log.get("rpe"), "summary": log_summary(kind, log),
                    "variant": log["variant"], "counts": log["counts"], "in_curve": log["in_curve"],
                    "value": v, "value_text": perf_text(kind, v, unit) if v is not None else None})
    return out


# Valeurs brutes pré-remplies par le formulaire en modification (C6a) : exactement les
# champs qu'il envoie à /api/save_exercise.
FORM_FIELDS = ("id", "alternate_name", "movement_pattern", "muscle_specific", "secondary_muscles",
               "weight_type", "tracking_type", "default_scheme", "rest_seconds", "increment",
               "bar_weight", "is_unilateral", "tips")


# ── Sélecteur unique (C3c) ──────────────────────────────────────────────────

SUGGESTED_MAX = 8
RECENT_DAYS = 14
RECENT_MAX = 8


def usage_by_name(catalogue: dict, replaced: list[dict], logs: list[dict]) -> dict:
    """{nom actif: {"count", "last"}} — les logs d'un exercice remplacé comptent pour son remplaçant."""
    name_of = {r.get("id"): n for n, r in catalogue.items()}
    for r in replaced:
        if r.get("replaced_by") in name_of:
            name_of[r["id"]] = name_of[r["replaced_by"]]
    usage: dict = {}
    for log in logs:
        n = name_of.get(log.get("exercise_id"))
        if n and log.get("date"):
            u = usage.setdefault(n, {"count": 0, "last": ""})
            u["count"] += 1
            u["last"] = max(u["last"], log["date"])
    return usage


def build_picker(context: str, catalogue: dict, usage: dict, today, *, session_name: str | None = None,
                 session_exercises: list[str] = (), logged_today: list[str] = (),
                 replace_name: str | None = None, active: dict | None = None,
                 aliases: dict | None = None) -> dict:
    """Sections : alternatives (remplacement, en tête), suggested (muscles précis de la séance cible,
    absente sans muscles cibles), recent (14 j, 8 max), all. Présents = lignes de la séance (programme)
    ou exercices loggés aujourd'hui (bonus / active) : marqués, jamais masqués."""
    from collections import Counter
    from datetime import date, timedelta
    present = set(session_exercises) if context == "programme" else set(logged_today)

    def item(n: str, reason: str | None = None) -> dict:
        r = catalogue[n]
        # scheme = prescription posée à l'ajout (défaut catalogue, comme l'ancien sélecteur).
        return {"id": r.get("id"), "name": n, "subtitle": subtitle(r, n, active), "reason": reason,
                "present": n in present, "scheme": r.get("default_scheme"),
                "aliases": sorted((aliases or {}).get(n, []))}

    targets = Counter(catalogue[n].get("muscle_specific") for n in session_exercises if n in catalogue)
    muscles = [m for m, _ in targets.most_common() if m]
    if replace_name:
        title = f"Remplacer {replace_name}"
    elif context == "bonus":
        title = "Ajouter à la séance bonus"
    elif context == "active":
        title = f"Ajouter à la séance en cours — {session_name}"
    else:
        title = f"Ajouter à {session_name}"
    sections = []
    if replace_name and replace_name in catalogue:
        alts = alternative_names(replace_name, catalogue[replace_name], catalogue)
        sections.append({"key": "alternatives", "title": "Alternatives",
                         "items": [item(n, "Même mouvement, même muscle") for n in alts]})
    if muscles:
        in_session = present | set(session_exercises)
        cands = [n for n, r in catalogue.items()
                 if r.get("muscle_specific") in muscles and n not in in_session and n != replace_name]
        cands.sort(key=lambda n: (-usage.get(n, {}).get("count", 0), n.casefold()))
        sections.append({"key": "suggested", "title": "Suggestions", "items": [
            item(n, f"{catalogue[n]['muscle_specific']} · " + (f"fait {usage[n]['count']} fois" if n in usage else "jamais fait"))
            for n in cands[:SUGGESTED_MAX]]})
    since = (today - timedelta(days=RECENT_DAYS)).isoformat()
    recent = sorted((n for n, u in usage.items() if u["last"] >= since and n in catalogue),
                    key=lambda n: usage[n]["last"], reverse=True)[:RECENT_MAX]

    def last_label(n: str) -> str:
        return f"Dernière fois : {short_date(usage[n]['last'])}"

    sections.append({"key": "recent", "title": "Récents", "items": [item(n, last_label(n)) for n in recent]})
    sections.append({"key": "all", "title": "Tout le catalogue",
                     "items": [item(n) for n in sorted(catalogue, key=str.casefold)]})
    return {"target": {"title": title, "muscles": muscles}, "sections": sections}


# ── Encadré « Déduit automatiquement » du formulaire (C5) ───────────────────────

CATEGORY_LABELS = {"push": "Poussée", "pull": "Tirage", "legs": "Jambes", "core": "Core",
                   "cardio": "Cardio", "mobility": "Mobilité"}
SECONDARY_MAX = 3


def build_deduction(choices: dict) -> dict:
    """Textes déduits des choix du formulaire, sans écriture. errors = choix à corriger."""
    from exercise_taxonomy import deduce_group, deduce_category, deduce_load_profile
    from muscle_workload_analytics import INDIRECT_SET_COEFFICIENT
    errors, items = [], []
    primary = choices.get("muscle_specific")
    secondary = [m for m in (choices.get("secondary_muscles") or []) if m and m != primary]
    group = cat = None
    if not primary:
        errors.append("Choisis le muscle principal")
    else:
        try:
            group = deduce_group(primary)
            cat = deduce_category(choices.get("movement_pattern"), choices.get("tracking_type"), primary)
        except ValueError as e:
            errors.append(str(e))
    if len(secondary) > SECONDARY_MAX:
        errors.append(f"{SECONDARY_MAX} muscles secondaires au maximum")
    if group:
        items.append({"label": "Groupe", "value": group})
    if cat:
        items.append({"label": "Catégorie", "value": CATEGORY_LABELS[cat]})
    row = {k: choices.get(k) for k in ("tracking_type", "weight_type", "movement_pattern", "default_scheme")}
    try:
        prof = profile({**row, "load_profile": deduce_load_profile(row)})
        if prof:
            items.append({"label": "Profil", "value": prof["label"]})
    except ValueError as e:
        errors.append(str(e))
    if primary:
        split = [f"{primary} : 1"] + [f"{m} : {_fmt(INDIRECT_SET_COEFFICIENT)}" for m in secondary]
        items.append({"label": "Volume par série", "value": " · ".join(split)})
    return {"items": items, "errors": errors}


# ── Choix du formulaire (C5e) : listes et libellés, aucune liste codée dans l'app ─────

TRACKING_LABELS = {"reps": "Reps / charge", "time": "Temps", "carry": "Transport", "plyo": "Pliométrie",
                   "mobility": "Mobilité", "cardio": "Cardio", "interval": "Intervalles", "protocol": "Protocole"}
_FAMILIES = ("Polyarticulaire", "Isolation", "Gainage et autres")


def form_options() -> dict:
    from exercise_taxonomy import REGIONS, deduce_group
    regions = {}
    for r in sorted(REGIONS):
        regions.setdefault(deduce_group(r), []).append(r)
    return {
        "movements": [{"family": f, "options": [{"key": k, "label": v} for k, v in PATTERNS.items()
                                                 if movement_family(k) == f]} for f in _FAMILIES],
        "muscles": [{"group": g, "muscles": list(ms) + regions.get(g, [])}
                    for g, ms in GROUPS.items() if ms or regions.get(g)],
        "equipment": [{"key": k, "label": v} for k, v in EQUIPMENT_LABELS.items()],
        "tracking": [{"key": k, "label": v} for k, v in TRACKING_LABELS.items()],
        "bar_weight_equipment": ["barbell", "trap_bar"],   # = routes.workout_exercises.BAR_WEIGHT_EQUIPMENT
        "secondary_max": SECONDARY_MAX,
        "rest": [{"seconds": s, "label": rest_text(s)} for s in (0, 30, 45, 60, 90, 120, 150, 180, 240)],
    }
