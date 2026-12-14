"""manual.py — Manuel de Vince (lot M2) : énoncés calculés chaque semaine, événements de vie détectés.

Calcul : PARESSEUX, au premier appel de GET /api/manual après lundi 00:00 (Montréal). Aucun cron
n'existe (vercel.json : builds/routes seulement) ; en créer un exigerait une route publique protégée
en plus de Vercel Schedules, pour un calcul de quelques secondes que seul l'écran Manuel consomme.

Méthode : celle des corrélations V3, réutilisée telle quelle (correlations.evaluate : Spearman,
p, BH sur la famille des énoncés du Manuel, stabilité par moitiés, groupes et écart pratique).
Séries : correlations.load_series (180 jours, nutrition estimée exclue à la source,
db_stats.get_nutrition_daily_full), plus readiness, War Room, poids, force (e1RM canonique
metric_semantics.best_e1rm_for_exposure).

Classes :
  waiting     n < n_required (31, CONFIRM_MIN_N) ;
  established critères « confirmée » V3 (q ≤ 0,10, stable, écart pratique, n ≥ 31) sans confondant ;
  to_confirm  piste au sens EXACT de V3 (classe « piste » de correlations.evaluate, même code), ou
              confirmée V3 avec confondant identifié ;
  no_effect   n ≥ 31 et ni confirmée ni piste V3 (tout écart non significatif qui n'est pas une piste).
Seuil n ≥ 31 = CONFIRM_MIN_N de V3 (correlations.py:363) : sous 31, V3 ne confirme jamais (au mieux
une piste dès 20) ; le Manuel n'affiche une classe qu'à partir de ce seuil.
Retrait : un épisode non reconfirmé (classe established / to_confirm) depuis 8 semaines est retiré
(retired_reason rempli) ; il reste en base, et le calcul suivant rouvre un épisode.
Exclusion uniforme : les jours de décharge et ceux d'un événement exclude_from_manual sortent de
TOUTES les séries (force, HRV, sommeil, nutrition…), un seul mécanisme (_excluded).
"""
from __future__ import annotations

import statistics
import threading
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from typing import Callable
from zoneinfo import ZoneInfo

import correlations as corr
import db
import db_core
from analytics_adapter import fetch_raw_analytics_rows
from correlations import CONFIRM_MIN_N, Q_MAX, Pair
from metric_semantics import DateWindow, best_e1rm_for_exposure
from utils import _today_mtl

MTL = ZoneInfo("America/Montreal")
WINDOW_DAYS = corr.WINDOW_DAYS_V2
N_REQUIRED = CONFIRM_MIN_N
RETIRE_AFTER_DAYS = 56                      # 8 semaines
CONFOUND_REST_GAP = 0.20                    # 20 points d'écart de jours de repos entre groupes
PAUSE_MIN_DAYS = 10
WEIGHT_CARRY_DAYS = 7                       # pesée valable 7 jours pour l'énoncé poids → force
UPPER = {"Pectoraux", "Épaules", "Triceps", "Biceps", "Avant-bras"}
LOWER = {"Quadriceps", "Ischio-jambiers", "Fessiers", "Mollets", "Dos"}
CONTEXT_EVENT_TYPES = {"program", "deload", "pause"}   # contexte, pas un « événement de vie »

CLASS_TITLES = {"established": "Établi", "to_confirm": "À confirmer",
                "no_effect": "Sans effet mesurable", "waiting": "En attente de données"}
CLASS_ORDER = ("established", "to_confirm", "no_effect", "waiting")


# ── Formatage français ────────────────────────────────────────────────────────

def _fr(v: float, decimals: int = 1) -> str:
    s = f"{v:,.{decimals}f}".replace(",", " ").replace(".", ",")
    return s[:-2] if decimals and s.endswith(",0") else s


def fmt(v: float, unit: str) -> str:
    if unit == "share":
        return f"{_fr(v * 100, 0)} %"
    if unit == "index":
        return f"{_fr(v * 100, 0)} % de ta médiane"
    if unit == "lbs":
        return f"{_fr(v, 0)} lbs"
    if unit in ("ms", "pts", "bpm", "kcal", "g"):
        return f"{_fr(v, 0)} {unit}"
    if unit == "h":
        return f"{_fr(v, 1)} h"
    return _fr(v, 1)


_DIFF_DECIMALS = {"share": 0, "index": 1, "h": 1}


def fmt_diff(v: float, unit: str) -> str:
    """Écart signé ; « nul » quand il s'arrondit à zéro à l'affichage."""
    dec = _DIFF_DECIMALS.get(unit, 0)
    mag = abs(v) * 100 if unit == "share" else abs(v)
    if round(mag, dec) == 0:
        return "nul"
    sign = "+" if v >= 0 else "−"
    if unit == "share":
        return f"{sign}{_fr(mag, 0)} points"
    if unit == "index":
        return f"{sign}{_fr(mag, 1)} %"
    return f"{sign}{fmt(mag, unit)}"


_SINGULAR = {"jours": "jour", "séances": "séance", "jours d'événement": "jour d'événement"}


def count(n: int, label: str) -> str:
    """« 0 jour », « 1 séance », « 21 jours » : singulier sous 2."""
    return f"{n} {label if n >= 2 else _SINGULAR.get(label, label)}"


# ── Catalogue ─────────────────────────────────────────────────────────────────

@dataclass(frozen=True)
class Spec:
    key: str
    title: str
    domain: str
    pair: Pair
    cond_high: str            # « {t} » = seuil formaté avec x_unit
    cond_low: str
    y_label: str
    y_unit: str
    x_unit: str
    n_label: str = "jours"
    plural: bool = False      # accord du verbe (« tes charges … sont », « tes jambes … progressent »)
    subject: str | None = None  # énoncés de progression : « Ton haut du corps », jamais « effet »
    confounder: Callable[[dict, dict], str | None] | None = None


def _rest_after_confounder(spec_lag: int):
    """Après une grosse séance, le lendemain est-il plus souvent un jour de repos ? Si l'écart de
    jours de repos J+1 entre groupes atteint 20 points, l'effet peut venir du repos."""
    def check(row: dict, series: dict) -> str | None:
        g, train = row.get("groups"), series.get("train", {})
        if not g:
            return None
        cut = g["threshold"]
        rest = {"lo": [], "hi": []}
        for d, x, _y in row["points"]:
            nxt = (date.fromisoformat(d) + timedelta(days=1)).isoformat()
            if nxt in train:
                rest["hi" if x >= cut else "lo"].append(1.0 - train[nxt])
        if not rest["lo"] or not rest["hi"]:
            return None
        hi, lo = statistics.fmean(rest["hi"]), statistics.fmean(rest["lo"])
        if abs(hi - lo) < CONFOUND_REST_GAP:
            return None
        return (f"Le lendemain d'une grosse séance est plus souvent un jour de repos "
                f"({_fr(hi * 100, 0)} % contre {_fr(lo * 100, 0)} %) : l'effet peut venir du repos.")
    return check


def _readiness_confounder(row: dict, series: dict) -> str | None:
    return ("La nutrition entre pour 4 % dans le score de readiness (readiness.py) : "
            "le lien est en partie mécanique.")


def _program_change_confounder(row: dict, series: dict) -> str | None:
    changes = series.get("_program_starts", [])
    if not row["points"]:
        return None
    first, last = row["points"][0][0], row["points"][-1][0]
    inside = [d for d in changes if first < d <= last]
    if not inside:
        return None
    return (f"Le programme a changé pendant la période (le {inside[-1]}) : la hausse peut venir "
            f"du changement d'exercices.")


def _time_trend_confounder(row: dict, series: dict) -> str | None:
    return "Le poids et la force montent tous deux avec le temps : le lien peut venir de la durée."


CATALOGUE: tuple[Spec, ...] = (
    Spec("hrv_j2_after_heavy", "HRV deux jours après une grosse séance", "récupération",
         Pair("hrv_j2_after_heavy", "volume", "hrv", 2, None, 3.0),
         "Après une séance à gros volume (≥ {t})", "après une séance plus légère",
         "ta HRV deux jours plus tard", "ms", "lbs", confounder=_rest_after_confounder(2)),
    Spec("hrv_j1_after_heavy", "HRV le lendemain d'une grosse séance", "récupération",
         Pair("hrv_j1_after_heavy", "volume", "hrv", 1, None, 3.0),
         "Après une séance à gros volume (≥ {t})", "après une séance plus légère",
         "ta HRV le lendemain", "ms", "lbs", confounder=_rest_after_confounder(1)),
    Spec("sleep_after_training", "Sommeil après un jour d'entraînement", "sommeil",
         Pair("sleep_after_training", "train", "sleep_hours", 1, 0.5, 0.33),
         "Après un jour d'entraînement", "après un jour de repos",
         "ta nuit suivante", "h", "bool"),
    Spec("protein_hrv_j1", "Protéines et HRV du lendemain", "nutrition",
         Pair("protein_hrv_j1", "proteines", "hrv", 1, None, 3.0),
         "Les jours à {t} de protéines ou plus", "les autres jours",
         "ta HRV le lendemain", "ms", "g"),
    Spec("calories_readiness_j1", "Calories et readiness du lendemain", "nutrition",
         Pair("calories_readiness_j1", "calories", "readiness", 1, None, 3.0),
         "Les jours à {t} ou plus", "les autres jours",
         "ta readiness le lendemain", "pts", "kcal", confounder=_readiness_confounder),
    Spec("sleep_war_room", "Sommeil et War Room", "santé mentale",
         Pair("sleep_war_room", "sleep_hours", "war_room_win", 0, None, 0.10),
         "Après une nuit de {t} ou plus", "après une nuit plus courte",
         "ta part de batailles gagnées", "share", "h"),
    Spec("progress_upper", "Progression du haut du corps", "entraînement",
         Pair("progress_upper", "day_index", "strength_upper", 0, None, 5.0, min_diff_pct=True),
         "Sur la seconde moitié de la période", "sur la première",
         "tes charges du haut du corps (e1RM)", "index", "day", n_label="séances",
         subject="Ton haut du corps", confounder=_program_change_confounder),
    Spec("progress_lower", "Progression du bas du corps et du dos", "entraînement",
         Pair("progress_lower", "day_index", "strength_lower", 0, None, 5.0, min_diff_pct=True),
         "Sur la seconde moitié de la période", "sur la première",
         "tes charges du bas du corps et du dos (e1RM)", "index", "day", n_label="séances", plural=True,
         subject="Tes jambes et ton dos", confounder=_program_change_confounder),
    Spec("weight_strength", "Poids de corps et force", "poids",
         Pair("weight_strength", "body_weight", "strength_all", 0, None, 5.0, min_diff_pct=True),
         "Quand tu pèses {t} ou plus", "quand tu pèses moins",
         "tes charges (e1RM)", "index", "lbs", n_label="séances", plural=True,
         confounder=_time_trend_confounder),
    Spec("life_events_hrv", "Événements de vie et HRV", "vie",
         Pair("life_events_hrv", "life_event", "hrv", 0, 0.5, 3.0),
         "Pendant un événement noté (voyage, stress…)", "le reste du temps",
         "ta HRV", "ms", "bool", n_label="jours d'événement"),
)
_BY_KEY = {s.key: s for s in CATALOGUE}


# ── Lectures strictes ─────────────────────────────────────────────────────────

def _client():
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase indisponible")
    return db_core._client


def _deload_periods() -> list[dict]:
    rows = _client().table("deload_periods").select("started_at, scheduled_end, completed_at").execute().data
    if rows is None:
        raise RuntimeError("deload_periods illisible")
    return rows


def _session_dates() -> list[str]:
    rows = _client().table("workout_sessions").select("date").execute().data
    if rows is None:
        raise RuntimeError("workout_sessions illisible")
    return sorted({str(r["date"])[:10] for r in rows if r.get("date")})


def _active_program() -> dict | None:
    pid = db.get_active_program_id(strict=True)
    if not pid:
        return None
    rows = (_client().table("programs").select("id, name, created_at, cycle_start_date")
            .eq("id", pid).limit(1).execute().data)
    if rows is None:
        raise RuntimeError("programs illisible")
    return rows[0] if rows else None


# ── Événements auto ───────────────────────────────────────────────────────────

def detect_pauses(session_dates: list[str], today: str) -> list[dict]:
    """Pauses ≥ 10 jours sans séance : [{start, end}], end None = pause en cours."""
    out = []
    days = [date.fromisoformat(d) for d in session_dates]
    for a, b in zip(days, days[1:]):
        if (b - a).days - 1 >= PAUSE_MIN_DAYS:
            out.append({"start": (a + timedelta(days=1)).isoformat(), "end": (b - timedelta(days=1)).isoformat()})
    t = date.fromisoformat(today)
    if days and (t - days[-1]).days >= PAUSE_MIN_DAYS:
        out.append({"start": (days[-1] + timedelta(days=1)).isoformat(), "end": None})
    return out


def detect_auto_events(today: str) -> list[dict]:
    """Upsert idempotent (auto_key) des décharges, du programme actif et des pauses."""
    written = []
    t = date.fromisoformat(today)
    for p in _deload_periods():
        start = str(p.get("started_at") or "")[:10]
        if not start:
            continue
        end = str(p["completed_at"])[:10] if p.get("completed_at") else None
        if end is None and p.get("scheduled_end") and date.fromisoformat(str(p["scheduled_end"])[:10]) < t:
            end = str(p["scheduled_end"])[:10]
        written.append(db.upsert_auto_event(f"deload:{start}", {
            "start_date": start, "end_date": end, "type": "deload", "note": "Décharge"}))
    prog = _active_program()
    if prog:
        start = str(prog.get("cycle_start_date") or prog.get("created_at") or today)[:10]
        for e in db.list_life_events():         # le programme précédent se termine la veille
            if (e.get("source") == "auto" and e.get("type") == "program" and e.get("end_date") is None
                    and e.get("auto_key") != f"program:{prog['id']}" and str(e["start_date"])[:10] < start):
                written.append(db.upsert_auto_event(e["auto_key"], {
                    "start_date": str(e["start_date"])[:10], "type": "program", "note": e.get("note"),
                    "end_date": (date.fromisoformat(start) - timedelta(days=1)).isoformat()}))
        written.append(db.upsert_auto_event(f"program:{prog['id']}", {
            "start_date": start, "end_date": None, "type": "program",
            "note": f"Programme actif : {prog.get('name')}"}))
    for p in detect_pauses(_session_dates(), today):
        written.append(db.upsert_auto_event(f"pause:{p['start']}", {
            "start_date": p["start"], "end_date": p["end"], "type": "pause",
            "note": "Pause de 10 jours ou plus sans séance"}))
    return written


# ── Séries ────────────────────────────────────────────────────────────────────

def _excluded(e: dict) -> bool:
    """Jour exclu de tout calcul du Manuel : décharge, ou événement coché « exclure »."""
    return e.get("type") == "deload" or bool(e.get("exclude_from_manual"))


def _event_days(events: list[dict], today: str, pred) -> set[str]:
    out, t = set(), date.fromisoformat(today)
    for e in events:
        if not pred(e):
            continue
        d = date.fromisoformat(str(e["start_date"])[:10])
        end = date.fromisoformat(str(e["end_date"])[:10]) if e.get("end_date") else t
        while d <= min(end, t):
            out.add(d.isoformat())
            d += timedelta(days=1)
    return out


def strength_series(rows: list[dict]) -> dict[str, dict[str, float]]:
    """Indice de force du jour par région = moyenne, sur les expositions du jour, de
    e1RM / médiane de l'exercice sur la fenêtre. e1RM canonique. Les jours exclus (décharge
    comprise) sont retirés ensuite, comme pour toutes les séries."""
    per_ex: dict[str, list[tuple[str, float, str]]] = {}
    for r in rows:
        ex = r.get("exercises") or {}
        day = str((r.get("workout_sessions") or {}).get("date") or "")[:10]
        if not day or not ex.get("name"):
            continue
        sets = r.get("sets_json")
        e1 = best_e1rm_for_exposure(tracking_type=ex.get("tracking_type"),
                                    sets=sets if isinstance(sets, list) and sets else None,
                                    weight=r.get("weight"), reps=r.get("reps")).best_e1rm
        if e1:
            per_ex.setdefault(ex["name"], []).append((day, e1, ex.get("muscle_group") or ""))
    acc: dict[str, dict[str, list[float]]] = {"strength_upper": {}, "strength_lower": {}, "strength_all": {}}
    for points in per_ex.values():
        if len(points) < 3:
            continue
        med = statistics.median(p[1] for p in points)
        for day, e1, group in points:
            keys = ["strength_all"] + (["strength_upper"] if group in UPPER else
                                       ["strength_lower"] if group in LOWER else [])
            for k in keys:
                acc[k].setdefault(day, []).append(e1 / med)
    return {k: {d: statistics.fmean(v) for d, v in days.items()} for k, days in acc.items()}


def build_series(today: str, events: list[dict]) -> tuple[dict, dict]:
    """(séries filtrées, contexte). Lectures strictes ; jours exclus retirés de toutes les séries."""
    t = date.fromisoformat(today)
    start = t - timedelta(days=WINDOW_DAYS - 1)
    dates = [(start + timedelta(days=i)).isoformat() for i in range(WINDOW_DAYS)]
    cutoff = dates[0]
    s = corr.load_series(today)
    s["readiness"] = {str(r["date"])[:10]: float(r["score"])
                      for r in corr._strict_rows("readiness_daily", "date, score", cutoff) if r.get("score") is not None}
    s["war_room_win"] = {str(r["date"])[:10]: 1.0 if r.get("status") == "victory" else 0.0
                         for r in corr._strict_rows("war_room_battles", "date, status", cutoff)
                         if r.get("status") in ("victory", "lost")}
    s["train"] = {d: 1.0 if d in s.get("volume", {}) else 0.0 for d in dates}
    raw = fetch_raw_analytics_rows(_client(), period=DateWindow(start=start, end=t))
    s.update(strength_series(raw))
    weights = sorted((str(r["date"])[:10], float(r["weight"]))
                     for r in corr._strict_rows("body_weight_logs", "date, weight",
                                                (start - timedelta(days=WEIGHT_CARRY_DAYS)).isoformat())
                     if r.get("weight"))
    s["body_weight"] = {}
    for d in s["strength_all"]:
        prior = [w for wd, w in weights if wd <= d and (date.fromisoformat(d) - date.fromisoformat(wd)).days <= WEIGHT_CARRY_DAYS]
        if prior:
            s["body_weight"][d] = prior[-1]
    s["day_index"] = {d: float(i) for i, d in enumerate(dates)}
    life = _event_days(events, today, lambda e: e.get("type") not in CONTEXT_EVENT_TYPES
                       and not e.get("exclude_from_manual"))
    s["life_event"] = {d: 1.0 if d in life else 0.0 for d in dates}
    excluded = _event_days(events, today, _excluded)
    s = {k: {d: v for d, v in vals.items() if d not in excluded} for k, vals in s.items()}
    ctx = {"_program_starts": sorted(str(e["start_date"])[:10] for e in events
                                     if e.get("type") == "program"),
           "excluded_days": len(excluded), "train": s["train"]}
    return s, ctx


# ── Classement et textes ─────────────────────────────────────────────────────

def classify(row: dict | None, n: int, confounder: str | None) -> tuple[str, str | None]:
    """(classe, raison de to_confirm) — voir l'en-tête du module."""
    if row is None or n < N_REQUIRED:
        return "waiting", None
    if row["class"] == "confirmed":
        return ("to_confirm", "confounder") if confounder else ("established", None)
    if row["class"] == "piste":
        return "to_confirm", "piste"
    return "no_effect", None


def _n_for(spec: Spec, row: dict | None, series: dict) -> int:
    if spec.key == "life_events_hrv":                     # n = jours d'événement appariés
        return sum(1 for d, x, _ in corr.paired(series, spec.pair) if x >= 0.5)
    if row is not None:
        return row["n"]
    return len(corr.paired(series, spec.pair))


def _threshold_text(spec: Spec, thr: float) -> str:
    if spec.x_unit in ("bool", "day"):
        return ""
    return fmt(thr, spec.x_unit)


def missed_criteria(row: dict, n_label: str, subject: str) -> str:
    """Critères « confirmée » de V3 réellement manqués par une piste (correlations.evaluate).
    Chaque critère commence par un nom (« la progression », « l'écart »), jamais par un pronom."""
    out = []
    if row.get("q") is not None and row["q"] > Q_MAX:
        out.append(f"{subject} ne passe pas la correction pour tests multiples (q {_fr(row['q'], 2)}, "
                   f"au-dessus de {_fr(Q_MAX, 2)})")
    if not row.get("stable"):
        r1, r2 = row.get("rho_first_half"), row.get("rho_second_half")
        halves = (f" (ρ {_fr(r1, 2)} puis {_fr(r2, 2)})" if r1 is not None and r2 is not None else "")
        out.append(f"{subject} n'est pas stable sur les deux moitiés de la période{halves}")
    if row["n"] < N_REQUIRED:
        out.append(f"{count(row['n'], n_label)} sur {N_REQUIRED} nécessaires")
    return "Pas encore établi : " + " et ".join(out) + "." if out else ""


def _progress_texts(spec: Spec, cls: str, reason: str | None, row: dict, n: int,
                    confounder: str | None) -> str:
    """Énoncés de progression : progression ou stagnation, jamais « effet »."""
    g = row["groups"]
    pct = fmt_diff(g["diff_pct"], "index")
    first = date.fromisoformat(row["points"][0][0])
    last = date.fromisoformat(row["points"][-1][0])
    months = max(1, round((last - first).days / 30.44))
    hi, lo = fmt(g["high_mean"], "index"), fmt(g["low_mean"], "index")
    pl = spec.plural
    measured = f"Mesuré sur {count(n, spec.n_label)}"
    if cls == "no_effect":
        verb = "ne progressent pas" if pl else "ne progresse pas"
        amount = "écart nul" if pct == "nul" else pct
        return f"{spec.subject} {verb} depuis {months} mois ({amount}). {measured}."
    down = g["diff_pct"] < 0
    verb = ("régressent" if down else "progressent") if pl else ("régresse" if down else "progresse")
    detail = f"{pct} sur {months} mois ({hi} sur la seconde moitié, contre {lo} sur la première)"
    stats = f"{measured} (ρ {_fr(row['rho'], 2)}, q {_fr(row['q'], 2)})."
    if cls == "established":
        return f"{spec.subject} {verb} : {detail}. {stats}"
    seem = ("semblent " if pl else "semble ") + ("régresser" if down else "progresser")
    why = confounder if reason == "confounder" else missed_criteria(row, spec.n_label, "la progression")
    return f"{spec.subject} {seem} : {detail}. {why} À confirmer. {stats}"


def write_texts(spec: Spec, cls: str, reason: str | None, row: dict | None, n: int,
                confounder: str | None) -> str:
    if cls == "waiting":
        return f"En attente de données : {count(n, spec.n_label)} sur {N_REQUIRED} nécessaires."
    if spec.subject:
        return _progress_texts(spec, cls, reason, row, n, confounder)
    g = row["groups"]
    hi, lo = fmt(g["high_mean"], spec.y_unit), fmt(g["low_mean"], spec.y_unit)
    cond = spec.cond_high.format(t=_threshold_text(spec, g["threshold"]))
    measured = f"Mesuré sur {count(n, spec.n_label)}"
    if cls == "no_effect":
        diff = g["diff_pct"] if spec.pair.min_diff_pct else g["diff"]
        return (f"Pas d'effet mesurable. {cond}, {spec.y_label} : {hi} en moyenne, contre {lo} "
                f"{spec.cond_low} (écart {fmt_diff(diff, 'index' if spec.pair.min_diff_pct else spec.y_unit)}). "
                f"{measured}.")
    verb = "sont" if spec.plural else "est"
    constat = f"{cond}, {spec.y_label} {verb} en moyenne de {hi}, contre {lo} {spec.cond_low}."
    stats = f"{measured} (ρ {_fr(row['rho'], 2)}, q {_fr(row['q'], 2)})."
    if cls == "established":
        return f"{constat} {stats}"
    why = confounder if reason == "confounder" else missed_criteria(row, spec.n_label, "l'écart")
    return f"{constat} {why} À confirmer. {stats}"


def _monday(today: str) -> str:
    t = date.fromisoformat(today)
    return (t - timedelta(days=t.weekday())).isoformat()


def _evidence(spec: Spec, row: dict) -> dict:
    pts = row["points"]
    return {"x_unit": spec.x_unit, "y_unit": spec.y_unit, "y_label": spec.y_label,
            "cond_high": spec.cond_high, "cond_low": spec.cond_low,
            "groups": row.get("groups"),
            "points": [[d, round(x, 3), round(y, 3)] for d, x, y in pts[-200:]]}


# ── Calcul hebdomadaire ───────────────────────────────────────────────────────

_LOCK = threading.Lock()
# ponytail: verrou par instance — deux instances Vercel le même lundi : UNIQUE(key, first_seen) refuse le doublon.


def compute(today: str | None = None) -> dict:
    today = today or _today_mtl()
    with _LOCK:
        detect_auto_events(today)
        events = db.list_life_events(
            (date.fromisoformat(today) - timedelta(days=WINDOW_DAYS)).isoformat(), today)
        series, ctx = build_series(today, events)
        rows = {r["pair"].id: r for r in corr.evaluate(series, tuple(s.pair for s in CATALOGUE))}
        now = datetime.now(timezone.utc).isoformat()
        week = _monday(today)
        for spec in CATALOGUE:
            row = rows.get(spec.key)
            n = _n_for(spec, row, series)
            confounder = spec.confounder(row, {**series, **ctx}) if (row and spec.confounder) else None
            cls, reason = classify(row, n, confounder)
            active = db.get_active_statement(spec.key)
            history = [h for h in (active or {}).get("history_json") or [] if h.get("week") != week]
            stat = row if cls != "waiting" else None      # en attente : seulement n / n_required
            history.append({"week": week, "n": n, "rho": stat["rho"] if stat else None,
                            "q": stat.get("q") if stat else None, "class": cls})
            last_confirmed = today if cls in ("established", "to_confirm") else (active or {}).get("last_confirmed")
            g = (stat or {}).get("groups")
            effect = (g["diff_pct"] if spec.pair.min_diff_pct else g["diff"]) if g else None
            db.save_statement(spec.key, {
                "title": spec.title, "body": write_texts(spec, cls, reason, row, n, confounder),
                "domain": spec.domain, "class": cls, "method": method_text(spec),
                "n": n, "n_required": N_REQUIRED, "effect": effect,
                "rho": stat["rho"] if stat else None, "p": stat["p"] if stat else None,
                "q": stat.get("q") if stat else None,
                "evidence_json": _evidence(spec, stat) if stat else {}, "history_json": history,
                "last_confirmed": last_confirmed, "computed_at": now}, today)
            if last_confirmed and (date.fromisoformat(today) - date.fromisoformat(str(last_confirmed)[:10])).days > RETIRE_AFTER_DAYS:
                db.retire_statement(spec.key, today,
                                    f"Non reconfirmé depuis le {str(last_confirmed)[:10]} (8 semaines).")
        return {"week": week, "computed_at": now, "excluded_days": ctx["excluded_days"]}


def method_text(spec: Spec) -> str:
    p = spec.pair
    lag = {0: "même jour", 1: "décalage d'un jour", 2: "décalage de deux jours"}[p.lag]
    cut = "groupes coupés à la médiane" if p.threshold is None else "deux groupes"
    return (f"Corrélation de Spearman ({lag}), {cut}, correction de Benjamini-Hochberg sur les "
            f"{len(CATALOGUE)} énoncés du Manuel, stabilité vérifiée sur les deux moitiés de la "
            f"période ; {WINDOW_DAYS} derniers jours, jours d'événement exclus retirés.")


def _mtl_day(ts) -> str:
    """Horodatage → jour à Montréal (AAAA-MM-JJ)."""
    return datetime.fromisoformat(str(ts).replace("Z", "+00:00")).astimezone(MTL).date().isoformat()


def ensure_current(today: str | None = None) -> None:
    """Calcule si aucun énoncé actif n'a été calculé depuis lundi 00:00 (Montréal)."""
    today = today or _today_mtl()
    monday = _monday(today)
    stamps = [_mtl_day(s["computed_at"]) for s in db.list_statements() if s.get("computed_at")]
    if not stamps or max(stamps) < monday:
        compute(today)


# ── Textes d'affichage (l'app affiche tel quel, ne formule rien) ───────────────

_MONTHS = ("janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.",
           "nov.", "déc.")
_MONTHS_FULL = ("JANVIER", "FÉVRIER", "MARS", "AVRIL", "MAI", "JUIN", "JUILLET", "AOÛT",
                "SEPTEMBRE", "OCTOBRE", "NOVEMBRE", "DÉCEMBRE")
EVENT_TYPE_LABELS = {"injury": "Blessure", "illness": "Maladie", "travel": "Voyage",
                     "stress": "Stress", "program": "Programme", "deload": "Décharge",
                     "pause": "Pause", "other": "Autre"}


def fr_date(d) -> str:
    """« 13 déc. » ; l'année seulement si elle diffère de l'année courante."""
    d = date.fromisoformat(str(d)[:10])
    y = "" if d.year == date.fromisoformat(_today_mtl()).year else f" {d.year}"
    return f"{d.day} {_MONTHS[d.month - 1]}{y}"


def _spec_label(key: str) -> str:
    spec = _BY_KEY.get(key)
    return spec.n_label if spec else "jours"


def statement_meta(s: dict) -> str:
    """Ligne sous un énoncé : « 94 séances · confirmé le 13 déc. »."""
    n = count(int(s.get("n") or 0), _spec_label(s["key"]))
    if s["class"] == "established":
        return f"{n} · confirmé le {fr_date(s['last_confirmed'])}" if s.get("last_confirmed") else n
    if s["class"] == "to_confirm":
        return f"{n} · à confirmer"
    if s["class"] == "no_effect":
        return f"Aucun effet détectable · {n}"
    return f"{s.get('n') or 0} / {s.get('n_required') or N_REQUIRED}"


def event_display(e: dict) -> dict:
    """Textes d'une carte de la ligne du temps."""
    start = str(e["start_date"])[:10]
    end = str(e["end_date"])[:10] if e.get("end_date") else None
    if end is None:
        dates = f"depuis le {fr_date(start)}"
    elif end == start:
        dates = fr_date(start)
    else:
        dates = f"{fr_date(start)} → {fr_date(end)}"
    excluded = None
    if _excluded(e):
        if end:
            n = (date.fromisoformat(end) - date.fromisoformat(start)).days + 1
            excluded = f"{'Ce jour est exclu' if n == 1 else f'Ces {n} jours sont exclus'} des énoncés du Manuel."
        else:
            excluded = "Ces jours sont exclus des énoncés du Manuel."
    d = date.fromisoformat(start)
    label = EVENT_TYPE_LABELS.get(e.get("type"), "Autre")
    return {"title": e.get("note") or label,
            "dates": f"{dates} · {label}",
            "source": "Détecté" if e.get("source") == "auto" else "Noté par toi",
            "excluded": excluded,
            "month": f"{_MONTHS_FULL[d.month - 1]} {d.year}"}


def life_events_payload(start: str | None = None, end: str | None = None) -> dict:
    return {"events": [{**e, "display": event_display(e)} for e in db.list_life_events(start, end)]}


def _comparison(spec: Spec | None, evidence: dict) -> dict | None:
    """Les deux barres du détail, rédigées : libellé, valeur formatée, longueur relative."""
    g = evidence.get("groups")
    if not spec or not g:
        return None
    hi, lo = g["high_mean"], g["low_mean"]
    top = max(abs(hi), abs(lo)) or 1
    cap = lambda t: t[:1].upper() + t[1:]
    return {"title": cap(spec.y_label),
            "rows": [{"label": cap(spec.cond_high.format(t=_threshold_text(spec, g["threshold"]))),
                      "value": fmt(hi, spec.y_unit), "fraction": round(abs(hi) / top, 3)},
                     {"label": cap(spec.cond_low), "value": fmt(lo, spec.y_unit),
                      "fraction": round(abs(lo) / top, 3)}]}


def _stats_line(s: dict) -> str | None:
    if s["class"] == "waiting" or s.get("rho") is None:
        return None
    parts = [count(int(s["n"]), _spec_label(s["key"])), f"ρ {'+' if s['rho'] >= 0 else '−'}{_fr(abs(s['rho']), 2)}"]
    if s.get("p") is not None:
        parts.append(f"p {_fr(s['p'], 3)}")
    if s.get("q") is not None:
        parts.append(f"q {_fr(s['q'], 3)}")
    return " · ".join(parts)


def _history_lines(episodes: list[dict]) -> list[dict]:
    """Du plus récent au plus ancien : retraits, apparitions, changements de classe hebdomadaires."""
    lines = []
    for ep in reversed(episodes):                     # du plus ancien au plus récent
        lines.append({"date": fr_date(ep["first_seen"]), "text": "Apparu dans le Manuel"})
        prev = None
        for h in ep.get("history_json") or []:
            if prev is not None and h.get("class") != prev:
                lines.append({"date": fr_date(h["week"]),
                              "text": f"Passé en « {CLASS_TITLES[h['class']]} »"})
            prev = h.get("class")
        if ep.get("retired_at"):
            lines.append({"date": fr_date(ep["retired_at"]), "text": ep.get("retired_reason") or "Retiré"})
    return list(reversed(lines))


# ── Lecture (routes) ──────────────────────────────────────────────────────────

_STATS = ("effect", "rho", "p", "q")


def _public(s: dict) -> dict:
    out = {k: s.get(k) for k in ("key", "title", "body", "domain", "class", "n", "n_required",
                                 "effect", "first_seen", "last_confirmed", "retired_at",
                                 "retired_reason")}
    out["meta"] = statement_meta(s)
    if s.get("class") == "waiting":                   # en attente : n / n_required seulement
        out.pop("effect")
        out["progress"] = round(min(1.0, (s.get("n") or 0) / (s.get("n_required") or N_REQUIRED)), 3)
    return out


def manual_payload(today: str | None = None, refresh: bool = False) -> dict:
    """refresh=True : recalcul immédiat (comme /api/insights/correlations?refresh=1)."""
    if refresh:
        compute(today)
    else:
        ensure_current(today)
    active = db.list_statements()
    retired = [s for s in db.list_statements(include_retired=True) if s.get("retired_at")]
    sections = []
    for cls in CLASS_ORDER:
        items = sorted((s for s in active if s["class"] == cls), key=lambda s: s["title"])
        sections.append({"class": cls, "title": CLASS_TITLES[cls], "count": len(items),
                         "items": [_public(s) for s in items]})
    stamps = [str(s["computed_at"]) for s in active if s.get("computed_at")]
    updated = max(stamps) if stamps else None
    return {"updated_at": updated,
            "subtitle": "Ce que tes données disent de toi. Revérifié chaque semaine"
                        + (f" — mis à jour le {fr_date(_mtl_day(updated))}".rstrip(".") + "." if updated else "."),
            "counts": {cls: sum(1 for s in active if s["class"] == cls) for cls in CLASS_ORDER},
            "retired_count": len(retired), "sections": sections}


def statement_detail(key: str, today: str | None = None) -> dict | None:
    episodes = db.get_statement_episodes(key)
    if not episodes:
        return None
    current = episodes[0]
    pts = (current.get("evidence_json") or {}).get("points") or []
    today = today or _today_mtl()
    start = pts[0][0] if pts else str(current["first_seen"])[:10]
    waiting = current["class"] == "waiting"
    stats = {} if waiting else {k: current.get(k) for k in ("rho", "p", "q")}
    history = [{k: v for k, v in h.items() if not (waiting and k in _STATS)}
               for h in current.get("history_json") or []]
    return {**_public(current), **stats, "class_title": CLASS_TITLES[current["class"]],
            "method": current.get("method"), "computed_at": current.get("computed_at"),
            "evidence": {} if waiting else (current.get("evidence_json") or {}),
            "history": history,
            "episodes": [_public(e) for e in episodes],
            "comparison": None if waiting else _comparison(_BY_KEY.get(key), current.get("evidence_json") or {}),
            "stats_line": _stats_line(current),
            "history_lines": _history_lines(episodes),
            "retire_note": f"Retiré automatiquement s'il n'est pas reconfirmé pendant {RETIRE_AFTER_DAYS // 7} semaines.",
            "events": [{**e, "display": event_display(e)} for e in db.list_life_events(start, today)],
            "events_empty": "Aucun événement noté sur la période. Une maladie ou un voyage pourrait fausser ce résultat."}
