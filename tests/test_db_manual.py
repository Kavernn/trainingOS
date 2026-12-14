"""db_manual (migration 128) : un seul épisode actif par clé (garanti par le serveur, faute d'index
partiel), retrait conservé en base, événements auto idempotents, exclusion d'office blessure/maladie.
Faux client en mémoire qui applique les contraintes UNIQUE / CHECK de la migration 128."""
import itertools
import os
import sys
from types import SimpleNamespace
from unittest.mock import patch

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db_core
import db_manual as dm

_ids = itertools.count(1)
UNIQUE = {"manual_statements": [("key", "first_seen")], "life_events": [("auto_key",)]}


class _Q:
    def __init__(self, store, table):
        self.store, self.table = store, table
        self.filters, self.op, self.payload, self.lim, self.order_by = [], "select", None, None, None

    def select(self, *_):
        return self

    def eq(self, k, v):
        self.filters.append(lambda r: r.get(k) == v)
        return self

    def is_(self, k, _null):
        self.filters.append(lambda r: r.get(k) is None)
        return self

    def lte(self, k, v):
        self.filters.append(lambda r: str(r.get(k)) <= v)
        return self

    def order(self, k, desc=False):
        self.order_by = (k, desc)
        return self

    def limit(self, n):
        self.lim = n
        return self

    def insert(self, payload):
        self.op, self.payload = "insert", payload
        return self

    def update(self, payload):
        self.op, self.payload = "update", payload
        return self

    def delete(self):
        self.op = "delete"
        return self

    def _match(self):
        return [r for r in self.store[self.table] if all(f(r) for f in self.filters)]

    def _check_unique(self, rows):
        for cols in UNIQUE[self.table]:
            keys = [tuple(r.get(c) for c in cols) for r in rows if all(r.get(c) is not None for c in cols)]
            if len(keys) != len(set(keys)):
                raise RuntimeError(f"duplicate key value violates unique constraint {cols}")

    def execute(self):
        rows = self.store[self.table]
        if self.op == "insert":
            new = {"id": f"id{next(_ids)}", "retired_at": None, "retired_reason": None,
                   "end_date": None, **self.payload}
            self._check_unique(rows + [new])
            if self.table == "life_events":
                assert (new["source"] == "auto") == (new.get("auto_key") is not None)
            rows.append(new)
            return SimpleNamespace(data=[dict(new)])
        hit = self._match()
        if self.op == "update":
            for r in hit:
                r.update(self.payload)
            return SimpleNamespace(data=[dict(r) for r in hit])
        if self.op == "delete":
            self.store[self.table] = [r for r in rows if r not in hit]
            return SimpleNamespace(data=[dict(r) for r in hit])
        if self.order_by:
            hit = sorted(hit, key=lambda r: str(r.get(self.order_by[0])), reverse=self.order_by[1])
        return SimpleNamespace(data=[dict(r) for r in hit[: self.lim or None]])


class _Client:
    def __init__(self):
        self.store = {"manual_statements": [], "life_events": []}

    def table(self, name):
        return _Q(self.store, name)


@pytest.fixture
def client():
    c = _Client()
    with patch.multiple(db_core, _client=c, MODE="ONLINE"):
        yield c


def _fields(cls="waiting", n=12):
    return {"title": "T", "body": "B", "domain": "récupération", "class": cls, "method": "spearman",
            "n": n, "n_required": 31}


def _active(client, key):
    return [r for r in client.store["manual_statements"] if r["key"] == key and r["retired_at"] is None]


# ── Un seul épisode actif par clé ─────────────────────────────────────────────

def test_second_save_updates_the_active_episode(client):
    dm.save_statement("hrv_j2", _fields(n=12), "2026-12-14")
    dm.save_statement("hrv_j2", _fields(cls="established", n=40), "2026-12-21")
    active = _active(client, "hrv_j2")
    assert len(active) == 1
    assert active[0]["n"] == 40 and active[0]["first_seen"] == "2026-12-14"


def test_two_active_episodes_found_raise_instead_of_choosing(client):
    for fs in ("2026-12-07", "2026-12-14"):      # intégrité rompue hors serveur
        client.store["manual_statements"].append({"id": fs, "key": "k", "first_seen": fs,
                                                  "retired_at": None, "retired_reason": None})
    with pytest.raises(RuntimeError, match="2 épisodes actifs"):
        dm.save_statement("k", _fields(), "2026-12-21")
    assert len(client.store["manual_statements"]) == 2   # rien écrit


def test_retired_episode_stays_and_reappearance_opens_a_new_one(client):
    dm.save_statement("k", _fields(), "2026-10-05")
    dm.retire_statement("k", "2026-11-30", "non reconfirmé depuis 8 semaines")
    dm.save_statement("k", _fields(), "2026-12-14")
    episodes = dm.get_statement_episodes("k")
    assert [e["first_seen"] for e in episodes] == ["2026-12-14", "2026-10-05"]
    assert episodes[1]["retired_reason"] == "non reconfirmé depuis 8 semaines"
    assert len(_active(client, "k")) == 1


def test_same_day_double_opening_is_caught_by_unique(client):
    dm.save_statement("k", _fields(), "2026-12-14")
    dm.retire_statement("k", "2026-12-14", "test")
    with pytest.raises(RuntimeError, match="unique"):
        dm.save_statement("k", _fields(), "2026-12-14")


def test_save_refuses_unknown_class_and_field(client):
    with pytest.raises(ValueError):
        dm.save_statement("k", _fields(cls="solide"), "2026-12-14")
    with pytest.raises(ValueError):
        dm.save_statement("k", {**_fields(), "key": "autre"}, "2026-12-14")
    assert client.store["manual_statements"] == []


def test_retire_without_active_episode_raises(client):
    with pytest.raises(RuntimeError):
        dm.retire_statement("absent", "2026-12-14", "raison")


def test_strict_read_when_database_unavailable():
    with patch.multiple(db_core, _client=None, MODE="ONLINE"):
        with pytest.raises(RuntimeError):
            dm.list_statements()


# ── Événements de vie ─────────────────────────────────────────────────────────

def test_auto_event_second_detection_pass_creates_no_duplicate(client):
    row = {"start_date": "2026-07-28", "end_date": None, "type": "deload", "note": "Décharge"}
    dm.upsert_auto_event("deload:2026-07-28", row)
    dm.upsert_auto_event("deload:2026-07-28", row)
    assert len(client.store["life_events"]) == 1


def test_auto_event_refresh_only_end_date_keeps_user_edits(client):
    e = dm.upsert_auto_event("pause:2026-08-01", {"start_date": "2026-08-01", "end_date": None,
                                                   "type": "pause", "note": "Pause"})
    dm.update_life_event(e["id"], {"note": "Vacances", "exclude_from_manual": True})
    dm.upsert_auto_event("pause:2026-08-01", {"start_date": "2026-08-01", "end_date": "2026-08-14",
                                               "type": "pause", "note": "Pause"})
    [row] = client.store["life_events"]
    assert (row["end_date"], row["note"], row["exclude_from_manual"]) == ("2026-08-14", "Vacances", True)


def test_user_event_exclusion_checked_by_default_for_injury_and_illness(client):
    injury = dm.create_life_event({"start_date": "2026-12-01", "type": "injury", "note": "Épaule"})
    travel = dm.create_life_event({"start_date": "2026-12-01", "type": "travel"})
    forced = dm.create_life_event({"start_date": "2026-12-01", "type": "illness",
                                   "exclude_from_manual": False})
    assert (injury["exclude_from_manual"], travel["exclude_from_manual"],
            forced["exclude_from_manual"]) == (True, False, False)
    assert {r["source"] for r in client.store["life_events"]} == {"user"}


def test_user_event_validation(client):
    with pytest.raises(ValueError):
        dm.create_life_event({"start_date": "2026-12-01", "type": "vacances"})
    with pytest.raises(ValueError):
        dm.create_life_event({"start_date": "2026-12-05", "end_date": "2026-12-01", "type": "travel"})
    with pytest.raises(LookupError):
        dm.delete_life_event("absent")


def test_list_events_overlapping_period(client):
    dm.create_life_event({"start_date": "2026-06-01", "end_date": "2026-06-10", "type": "travel"})
    dm.create_life_event({"start_date": "2026-11-20", "type": "injury"})          # en cours
    dm.create_life_event({"start_date": "2027-01-01", "type": "stress"})
    got = dm.list_life_events("2026-12-01", "2026-12-31")
    assert [r["type"] for r in got] == ["injury"]
