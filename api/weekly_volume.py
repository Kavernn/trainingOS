"""Volume hebdomadaire par muscle — SOURCE UNIQUE lue par Programme et Stats (lot 3).

Même moteur que la carte Charge des Stats :
- attribution exercice → muscles : analytics_adapter._muscle_assignment
  (principal = muscle_specific sinon muscle_group ; secondaires = secondary_muscles ;
  noms ramenés au nom d'affichage canonique ; Hanches / Autre exclus) ;
- pondération : 1 série pour le muscle principal, INDIRECT_SET_COEFFICIENT (0,5) pour
  chaque secondaire ;
- seuils : utils.MUSCLE_LANDMARKS (MEV / MAV / MRV), seule table de seuils.

Semaine = lundi → dimanche de la semaine en cours.
- prévu, jours PASSÉS : la séance réellement faite ce jour-là sur ce créneau
  (workout_sessions, date + créneau, rattachée au programme par canonical_session_name) ;
  rien de fait = 0 ; séance bonus ou hors programme = hors prévu (comptée dans « fait »).
- prévu, aujourd'hui et après : planning effectif (lot 1).
- prévu × schémas du programme ; un schéma illisible
  est listé (`unreadable`), jamais compté par défaut ; un exercice sans muscle est listé
  (`unmapped`).
- fait : séries des logs de la semaine (mêmes lignes que les Stats).
- statut (sur le prévu) : below (< MEV), within (MEV ≤ prévu ≤ MAV), above (> MAV) ;
  None si le muscle n'a pas de seuils ou n'est pas suivi (UNTRACKED_MUSCLES, tracked=False).
"""
from __future__ import annotations

from datetime import date, timedelta
from typing import Any

from muscle_workload_analytics import INDIRECT_SET_COEFFICIENT, summarize_muscle_workload
from metric_semantics import DateWindow

_STATUS_BELOW, _STATUS_WITHIN, _STATUS_ABOVE = "below", "within", "above"

# Muscles NON SUIVIS (noms d'affichage canoniques) : comptés et affichés (grisés), mais
# jamais d'alerte : tracked=False, status=None, hors badge « sous MEV ». Liste UNIQUE,
# lue aussi par la carte Charge des Stats (cockpit : pas de seuils → « Pas de repère »).
UNTRACKED_MUSCLES = frozenset({"Cou"})


def _status(planned: float, landmarks: dict | None) -> str | None:
    if landmarks is None:
        return None
    if planned < landmarks["mev"]:
        return _STATUS_BELOW
    if planned > landmarks["mav"]:
        return _STATUS_ABOVE
    return _STATUS_WITHIN


def _round(value: float) -> float:
    return round(value, 1)


def compute_weekly_volume(*, week_start: str, week_end: str, effective_days: list[dict],
                          program: dict[str, dict[str, str]], catalog: dict[str, dict],
                          done_rows: list[dict[str, Any]]) -> dict:
    """Calcul pur (testable) : aucune lecture base ici.

    program : {séance: {exercice: schéma}} (exercices de force) ; catalog : {exercice:
    {muscle_group, muscle_specific, secondary_muscles, …}} ; done_rows : lignes brutes
    d'exercise_logs de la semaine (format fetch_raw_analytics_rows).
    """
    from analytics_adapter import _muscle_assignment, adapt_analytics_rows
    from utils import parse_scheme_strict, landmarks_for_muscle, _LANDMARK_DISPLAY_FR

    period = DateWindow(date.fromisoformat(week_start), date.fromisoformat(week_end))

    planned: dict[str, float] = {}
    unreadable: list[dict] = []
    unmapped: set[str] = set()
    for day in effective_days:
        if not (week_start <= day["date"] <= week_end):
            continue
        for slot in ("morning", "evening"):
            session = day[slot]["session"]
            for exercise, scheme in (program.get(session) or {}).items() if session else ():
                parsed = parse_scheme_strict(str(scheme))
                if parsed is None:
                    unreadable.append({"date": day["date"], "slot": slot, "session": session,
                                       "exercise": exercise, "scheme": str(scheme)})
                    continue
                sets = parsed[0]
                assignment = _muscle_assignment({"name": exercise, **(catalog.get(exercise) or {})})
                if assignment is None:
                    unmapped.add(exercise)
                    continue
                for muscle in assignment.direct_muscles:
                    planned[muscle] = planned.get(muscle, 0.0) + sets
                for muscle in assignment.indirect_muscles:
                    planned[muscle] = planned.get(muscle, 0.0) + INDIRECT_SET_COEFFICIENT * sets

    adapted = adapt_analytics_rows(done_rows, period=period)
    summary = summarize_muscle_workload(adapted.training_load_exposures, adapted.assignments, period=period)
    done = {w.muscle: w.direct_set_count + INDIRECT_SET_COEFFICIENT * w.indirect_set_count
            for w in summary.muscles}

    order = list(dict.fromkeys(_LANDMARK_DISPLAY_FR.values()))
    names = order + sorted((set(planned) | set(done)) - set(order))
    muscles = []
    for name in names:
        landmarks = landmarks_for_muscle(name)
        tracked = name not in UNTRACKED_MUSCLES
        planned_sets = _round(planned.get(name, 0.0))
        muscles.append({
            "muscle": name,
            "planned": planned_sets,
            "done": _round(done.get(name, 0.0)),
            "mev": landmarks["mev"] if landmarks else None,
            "mav": landmarks["mav"] if landmarks else None,
            "mrv": landmarks["mrv"] if landmarks else None,
            "tracked": tracked,
            "status": _status(planned_sets, landmarks) if tracked else None,
        })
    return {"week_start": week_start, "week_end": week_end, "muscles": muscles,
            "unreadable": unreadable, "unmapped": sorted(unmapped)}


_DONE_SLOTS = {"morning": "morning", "evening": "evening"}   # bonus : hors prévu


def done_by_slot(done_sessions: list[dict], program_names) -> dict[tuple[str, str], str | None]:
    """{(date, créneau): séance du programme faite (None si hors programme)} — une clé
    présente = une séance a été enregistrée sur ce créneau ce jour-là. Bonus exclus."""
    from session_names import canonical_session_name
    by_canonical = {canonical_session_name(n): n for n in program_names}
    done: dict[tuple[str, str], str | None] = {}
    for row in done_sessions:
        slot = _DONE_SLOTS.get(row.get("session_type"))
        if slot is None:
            continue
        done[(str(row["date"])[:10], slot)] = by_canonical.get(
            canonical_session_name(row.get("session_name") or ""))
    return done


def days_with_done_sessions(effective_days: list[dict], done_sessions: list[dict],
                            program_names, today: str) -> list[dict]:
    """Jours passés (< today) : la séance du créneau = celle réellement faite ce jour-là
    (None si rien, ou si elle n'appartient pas au programme). Aujourd'hui et après :
    planning effectif inchangé. Calcul pur."""
    done = done_by_slot(done_sessions, program_names)
    days = []
    for day in effective_days:
        if day["date"] >= today:
            days.append(day)
            continue
        days.append({**day, **{slot: {**day[slot], "session": done.get((day["date"], slot))}
                               for slot in ("morning", "evening")}})
    return days


def _done_sessions(client: Any, start: str, before: str) -> list[dict]:
    """Séances enregistrées de `start` à la veille de `before`. Erreur de lecture ⇒
    exception (jamais « rien fait »)."""
    resp = (client.table("workout_sessions").select("date,session_name,session_type")
            .gte("date", start).lt("date", before).execute())
    if resp.data is None:
        raise RuntimeError("Séances de la semaine illisibles")
    return resp.data


def load_weekly_volume(client: Any, today: str | None = None) -> dict:
    """Lit le planning effectif, le programme actif, le catalogue et les logs de la semaine."""
    from analytics_adapter import fetch_raw_analytics_rows
    from blocks import get_strength_exercises
    from inventory import load_inventory
    from planner import effective_days, get_today_date, load_program, planning_window

    today = today or get_today_date()
    start, _ = planning_window(today)
    end = (date.fromisoformat(start) + timedelta(days=6)).isoformat()
    structured = load_program()
    if not structured:
        raise LookupError("Aucun programme actif")
    program = {name: get_strength_exercises(sdef) for name, sdef in structured.items()}
    catalog = load_inventory()
    if catalog is None:
        raise RuntimeError("Catalogue d'exercices indisponible")
    rows = fetch_raw_analytics_rows(client, period=DateWindow(date.fromisoformat(start), date.fromisoformat(end)))
    days = days_with_done_sessions(effective_days(start, end, structured),
                                   _done_sessions(client, start, today), structured.keys(), today)
    return compute_weekly_volume(week_start=start, week_end=end,
                                 effective_days=days,
                                 program=program, catalog=catalog, done_rows=rows)


def mark_done(days: list[dict], program_names, today: str) -> list[dict]:
    """Semaine effective enrichie, créneau par créneau : `done` (une séance a été enregistrée
    sur ce créneau ce jour-là ; False pour un jour futur) et `actual` (séance du programme
    faite, même règle que le volume). Lecture illisible ⇒ done None (jamais « rien fait »)."""
    from datetime import date as _date, timedelta as _td
    import db as _db
    if not days:
        return days
    tomorrow = (_date.fromisoformat(today) + _td(days=1)).isoformat()
    try:
        done = done_by_slot(_done_sessions(_db._client, days[0]["date"], tomorrow), program_names)
        readable = True
    except Exception:
        done, readable = {}, False
    out = []
    for day in days:
        entry = dict(day)
        for slot in ("morning", "evening"):
            key = (day["date"], slot)
            if day["date"] > today:
                flag = False
            else:
                flag = (key in done) if readable else None
            entry[slot] = {**day[slot], "done": flag, "actual": done.get(key)}
        out.append(entry)
    return out
