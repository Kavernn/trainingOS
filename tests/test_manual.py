"""Manuel M2 : classement de chaque classe, retrait à 8 semaines, exclusion des jours d'événement,
détection des 3 événements auto (idempotente), textes rédigés par le serveur, routes."""
import os
import sys
from contextlib import contextmanager
from datetime import date, timedelta
from unittest.mock import patch

import pytest
from flask import Flask

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))
sys.path.insert(0, os.path.dirname(__file__))

import correlations as corr
import db_core
import manual as m
from routes.manual import manual_bp
from test_db_manual import _Client

TODAY = "2026-12-14"          # lundi
T = date.fromisoformat(TODAY)
DATES = [(T - timedelta(days=i)).isoformat() for i in range(179, -1, -1)]


def _row(cls=None, n=40, rho=0.4, p=0.01, q=0.05, practical=True, diff=6.0, diff_pct=12.0):
    return {"class": cls, "n": n, "rho": rho, "p": p, "q": q, "practical": practical, "stable": True,
            "points": [(DATES[i], float(i), float(i)) for i in range(n)],
            "groups": {"threshold": 20000.0, "low_mean": 42.0, "low_n": n // 2, "high_mean": 48.0,
                       "high_n": n - n // 2, "diff": diff, "diff_pct": diff_pct}}


# ── Classement ────────────────────────────────────────────────────────────────

def test_classify_waiting_below_n_required_even_if_strong():
    assert m.classify(_row("confirmed", n=30), 30, None) == ("waiting", None)
    assert m.classify(None, 0, None) == ("waiting", None)


def test_classify_established_and_confounded():
    assert m.classify(_row("confirmed"), 40, None) == ("established", None)
    assert m.classify(_row("confirmed"), 40, "repos") == ("to_confirm", "confounder")


def test_classify_piste_is_exactly_v3_piste():
    assert m.classify(_row("piste"), 40, None) == ("to_confirm", "piste")


def test_s10_not_significant_is_never_to_confirm():
    # S10 du diagnostic : victoire War Room → sommeil J+1, n 143, ρ +0,156, p 0,063, écart +0,41 h.
    row = _row(None, n=143, rho=0.156, p=0.0628, q=0.1413, practical=True, diff=0.41)
    assert m.classify(row, 143, None) == ("no_effect", None)
    assert m.classify(row, 25, None) == ("waiting", None)


def test_to_confirm_only_from_v3_classes_end_to_end():
    """Classe issue du code V3 (correlations.evaluate) : n 143, ρ +0,139, p 0,099 (profil de S10),
    écart pratique atteint mais pas une piste → no_effect, jamais to_confirm."""
    import random
    rnd = random.Random(1)
    pts = []
    for i in range(143):
        x = 100 * rnd.random()
        pts.append((DATES[i], x, 0.001 * x + rnd.random()))
    series = {"a": {d: x for d, x, _ in pts}, "b": {d: y for d, _, y in pts}}
    [row] = corr.evaluate(series, (corr.Pair("t", "a", "b", 0, None, 0.0),))
    assert row["n"] == 143 and 0.05 < row["p"] < 0.10 and row["practical"] and row["class"] is None
    assert m.classify(row, row["n"], None) == ("no_effect", None)


# ── Textes rédigés par le serveur ─────────────────────────────────────────────

def test_texts_for_each_class():
    spec = m._BY_KEY["hrv_j2_after_heavy"]
    est = m.write_texts(spec, "established", None, _row("confirmed"), 40, None)
    assert est.startswith("Après une séance à gros volume (≥ 20 000 lbs), ta HRV deux jours plus tard "
                          "est en moyenne de 48 ms, contre 42 ms après une séance plus légère.")
    assert "Mesuré sur 40 jours (ρ 0,40, q 0,05)." in est
    conf = m.write_texts(spec, "to_confirm", "confounder", _row("confirmed"), 40, "Le lendemain…")
    assert "Le lendemain… À confirmer." in conf
    no = m.write_texts(spec, "no_effect", None, _row(None, diff=1.0), 40, None)
    assert no.startswith("Pas d'effet mesurable.") and "(écart +1 ms)" in no
    assert m.write_texts(spec, "waiting", None, None, 12, None) == \
        "En attente de données : 12 jours sur 31 nécessaires."


def test_progress_texts_use_percent_of_median():
    spec = m._BY_KEY["progress_upper"]
    row = _row("confirmed")
    row["groups"].update(high_mean=1.12, low_mean=0.89)
    txt = m.write_texts(spec, "established", None, row, 40, None)
    assert txt.startswith("Sur la seconde moitié de la période, tes charges du haut du corps (e1RM) sont "
                          "en moyenne de 112 % de ta médiane, contre 89 % de ta médiane sur la première.")


# ── Calcul complet (données synthétiques) ─────────────────────────────────────

def _base_series():
    vol = {d: 10000.0 + 1000 * (i % 20) for i, d in enumerate(DATES)}
    hrv = {}
    for i, d in enumerate(DATES):
        prev2 = (date.fromisoformat(d) - timedelta(days=2)).isoformat()
        if prev2 in vol:
            hrv[d] = 30.0 + vol[prev2] / 1000.0 + (i % 3) * 0.1
    return {"volume": vol, "hrv": hrv, "sleep_hours": {}, "calories": {}, "proteines": {}}


@contextmanager
def _env(client, series=None, deloads=(), sessions=(), program=None, strict_rows=None):
    strict_rows = strict_rows or {}
    with patch.multiple(db_core, _client=client, MODE="ONLINE"), \
         patch.object(corr, "load_series", lambda today=None: {k: dict(v) for k, v in (series or {}).items()}), \
         patch.object(corr, "_strict_rows", lambda t, c, cut: list(strict_rows.get(t, []))), \
         patch.object(m, "fetch_raw_analytics_rows", lambda client, period: []), \
         patch.object(m, "_deload_periods", lambda: list(deloads)), \
         patch.object(m, "_session_dates", lambda: list(sessions)), \
         patch.object(m, "_active_program", lambda: program):
        yield


@pytest.fixture
def client():
    return _Client()


def _active(client, key):
    return [r for r in client.store["manual_statements"] if r["key"] == key and r["retired_at"] is None]


def test_compute_classifies_strong_relation_established_and_writes_every_statement(client):
    with _env(client, _base_series()):
        m.compute(TODAY)
    keys = {r["key"] for r in client.store["manual_statements"]}
    assert keys == {s.key for s in m.CATALOGUE}
    [hrv2] = _active(client, "hrv_j2_after_heavy")
    assert hrv2["class"] == "established", hrv2["body"]
    assert hrv2["n"] >= 31 and hrv2["last_confirmed"] == TODAY
    assert hrv2["history_json"][-1]["week"] == TODAY
    [waiting] = _active(client, "life_events_hrv")
    assert waiting["class"] == "waiting" and waiting["n"] == 0


def test_second_compute_same_week_keeps_one_active_episode_and_one_history_entry(client):
    with _env(client, _base_series()):
        m.compute(TODAY)
        m.compute(TODAY)
    for spec in m.CATALOGUE:
        [row] = _active(client, spec.key)
        assert len(row["history_json"]) == 1


def test_retired_after_8_weeks_without_reconfirmation(client):
    old = (T - timedelta(days=57)).isoformat()
    client.store["manual_statements"].append({
        "id": "x", "key": "hrv_j2_after_heavy", "first_seen": "2026-09-01", "class": "established",
        "last_confirmed": old, "history_json": [], "retired_at": None, "retired_reason": None})
    with _env(client, {}):                       # plus aucune donnée : waiting, non reconfirmé
        m.compute(TODAY)
    [row] = [r for r in client.store["manual_statements"] if r["id"] == "x"]
    assert row["retired_at"] == TODAY
    assert row["retired_reason"] == f"Non reconfirmé depuis le {old} (8 semaines)."
    assert not _active(client, "hrv_j2_after_heavy")


def test_not_retired_at_exactly_8_weeks(client):
    client.store["manual_statements"].append({
        "id": "x", "key": "hrv_j2_after_heavy", "first_seen": "2026-09-01", "class": "established",
        "last_confirmed": (T - timedelta(days=56)).isoformat(), "history_json": [],
        "retired_at": None, "retired_reason": None})
    with _env(client, {}):
        m.compute(TODAY)
    assert _active(client, "hrv_j2_after_heavy")


def test_excluded_event_days_leave_every_series(client):
    client.store["life_events"].append({"id": "e", "start_date": DATES[100], "end_date": DATES[109],
                                        "type": "injury", "source": "user", "auto_key": None,
                                        "exclude_from_manual": True})
    client.store["life_events"].append({"id": "f", "start_date": DATES[150], "end_date": DATES[152],
                                        "type": "travel", "source": "user", "auto_key": None,
                                        "exclude_from_manual": False})
    events = client.store["life_events"]
    with _env(client, _base_series()):
        series, ctx = m.build_series(TODAY, events)
    hidden = set(DATES[100:110])
    for name, values in series.items():
        assert not hidden & set(values), name
    assert ctx["excluded_days"] == 10
    assert series["life_event"][DATES[151]] == 1.0          # voyage non exclu = jour d'événement
    assert series["hrv"].get(DATES[151]) is not None


def test_excluded_days_change_the_statement_sample(client):
    with _env(client, _base_series()):
        m.compute(TODAY)
    n_before = _active(client, "hrv_j2_after_heavy")[0]["n"]
    client2 = _Client()
    client2.store["life_events"].append({"id": "e", "start_date": DATES[40], "end_date": DATES[69],
                                         "type": "illness", "source": "user", "auto_key": None,
                                         "exclude_from_manual": True})
    with _env(client2, _base_series()):
        m.compute(TODAY)
    [row] = _active(client2, "hrv_j2_after_heavy")
    assert row["n"] < n_before
    assert not {p[0] for p in row["evidence_json"]["points"]} & set(DATES[40:70])


# ── Événements auto ───────────────────────────────────────────────────────────

def test_detect_three_auto_events_and_no_duplicate_on_second_pass(client):
    sessions = ["2026-10-01", "2026-10-02", "2026-10-20", "2026-11-25"]   # 2 pauses + en cours
    deloads = [{"started_at": "2026-07-28", "scheduled_end": "2026-08-03", "completed_at": None}]
    program = {"id": "p1", "name": "Hiver 2027", "created_at": "2026-11-24", "cycle_start_date": "2026-12-01"}
    with _env(client, deloads=deloads, sessions=sessions, program=program):
        m.detect_auto_events(TODAY)
        first = [dict(r) for r in client.store["life_events"]]
        m.detect_auto_events(TODAY)
    keys = sorted(r["auto_key"] for r in client.store["life_events"])
    assert keys == ["deload:2026-07-28", "pause:2026-10-03", "pause:2026-10-21", "pause:2026-11-26",
                    "program:p1"]
    assert len(client.store["life_events"]) == len(first)
    by = {r["auto_key"]: r for r in client.store["life_events"]}
    assert by["deload:2026-07-28"]["end_date"] == "2026-08-03"          # terminée (date prévue passée)
    assert by["pause:2026-10-03"]["end_date"] == "2026-10-19"
    assert by["pause:2026-11-26"]["end_date"] is None                   # 19 jours sans séance, en cours
    assert by["program:p1"]["start_date"] == "2026-12-01"
    assert {r["source"] for r in client.store["life_events"]} == {"auto"}


def test_pause_under_10_days_is_not_an_event():
    assert m.detect_pauses(["2026-12-01", "2026-12-11"], "2026-12-12") == []     # 9 jours vides
    assert m.detect_pauses(["2026-12-01", "2026-12-12"], "2026-12-13") == [
        {"start": "2026-12-02", "end": "2026-12-11"}]


def test_program_change_closes_previous_program_event(client):
    old = {"id": "p0", "name": "Automne", "created_at": "2026-08-09", "cycle_start_date": "2026-08-10"}
    new = {"id": "p1", "name": "Hiver 2027", "created_at": "2026-11-24", "cycle_start_date": "2026-12-01"}
    with _env(client, program=old):
        m.detect_auto_events("2026-11-01")
    with _env(client, program=new):
        m.detect_auto_events(TODAY)
    by = {r["auto_key"]: r for r in client.store["life_events"]}
    assert by["program:p0"]["end_date"] == "2026-11-30"
    assert by["program:p1"]["end_date"] is None


# ── Paresseux hebdomadaire et routes ─────────────────────────────────────────

def test_ensure_current_computes_once_per_week(client):
    calls = []
    with _env(client, {}), patch.object(m, "compute", lambda today=None: calls.append(today)):
        m.ensure_current(TODAY)
    assert calls == [TODAY]
    client.store["manual_statements"].append({"id": "a", "key": "k", "first_seen": TODAY,
                                              "computed_at": "2026-12-14T15:00:00+00:00",
                                              "retired_at": None, "retired_reason": None})
    calls.clear()
    with _env(client, {}), patch.object(m, "compute", lambda today=None: calls.append(today)):
        m.ensure_current("2026-12-20")
        m.ensure_current("2026-12-21")
    assert calls == ["2026-12-21"]


@pytest.fixture
def app_client(client):
    app = Flask(__name__)
    app.register_blueprint(manual_bp)
    with _env(client, _base_series()), patch.object(m, "_today_mtl", lambda: TODAY):
        yield app.test_client(), client


def test_route_manual_sections_and_detail(app_client):
    http, _ = app_client
    data = http.get("/api/manual").get_json()
    assert [s["class"] for s in data["sections"]] == ["established", "to_confirm", "no_effect", "waiting"]
    assert sum(data["counts"].values()) == len(m.CATALOGUE)
    assert data["sections"][0]["title"] == "Établi" and data["updated_at"]
    detail = http.get("/api/manual/hrv_j2_after_heavy").get_json()
    assert detail["evidence"]["points"] and detail["history"] and detail["episodes"]
    assert detail["method"].startswith("Corrélation de Spearman")
    assert http.get("/api/manual/inconnu").status_code == 404


def test_routes_life_events_crud(app_client):
    http, client = app_client
    r = http.post("/api/life_events", json={"start_date": "2026-12-01", "type": "injury", "note": "Épaule"})
    assert r.status_code == 201
    ev = r.get_json()["event"]
    assert ev["exclude_from_manual"] is True and ev["source"] == "user"
    assert http.post("/api/life_events", json={"start_date": "2026-12-01", "type": "x"}).status_code == 422
    assert http.patch(f"/api/life_events/{ev['id']}", json={"end_date": "2026-12-05"}).get_json()["event"]["end_date"] == "2026-12-05"
    assert len(http.get("/api/life_events").get_json()["events"]) == 1
    assert http.delete(f"/api/life_events/{ev['id']}").get_json() == {"ok": True}
    assert http.delete(f"/api/life_events/{ev['id']}").status_code == 404


def test_route_manual_503_when_database_unreadable(client):
    app = Flask(__name__)
    app.register_blueprint(manual_bp)
    with patch.multiple(db_core, _client=None, MODE="ONLINE"):
        r = app.test_client().get("/api/manual")
    assert r.status_code == 503 and r.get_json()["error"] == "manual_unavailable"
