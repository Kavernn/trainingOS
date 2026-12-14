"""db_manual.py — Manuel de Vince : énoncés (manual_statements) et événements de vie (life_events).

Migration 128. Lectures et écritures STRICTES : base indisponible, réponse illisible ou écriture
non confirmée → RuntimeError (jamais un « aucun énoncé » ou « aucun événement » inventé).

manual_statements : une ligne = un épisode d'un énoncé (clé stable `key`). Un épisode retiré reste
en base. « Un seul épisode actif (retired_at NULL) par clé » est garanti ICI, faute d'index partiel
(règles de migration) : save_statement met à jour l'épisode actif ou en ouvre un seul ; deux
épisodes actifs trouvés = intégrité rompue → exception, jamais de choix silencieux.
UNIQUE (key, first_seen) attrape deux ouvertures concurrentes le même jour.
# ponytail: pas de verrou — un seul calcul hebdomadaire écrit ; UNIQUE(key, first_seen) borne la course au même jour.

life_events : source user (noté) ou auto (détecté, idempotent par auto_key UNIQUE).
"""
from __future__ import annotations

from datetime import datetime, timezone

import db_core

STATEMENT_CLASSES = ("established", "to_confirm", "no_effect", "waiting")
EVENT_TYPES = ("injury", "illness", "travel", "stress", "program", "deload", "pause", "other")
EXCLUDED_BY_DEFAULT = ("injury", "illness")      # case « exclure du Manuel » cochée d'office

_STATEMENT_FIELDS = ("title", "body", "domain", "class", "method", "n", "n_required", "effect",
                     "rho", "p", "q", "evidence_json", "history_json", "last_confirmed",
                     "computed_at")
_EVENT_FIELDS = ("start_date", "end_date", "type", "note", "exclude_from_manual")


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _client():
    if db_core._client is None or db_core.MODE == "OFFLINE":
        raise RuntimeError("Supabase indisponible")
    return db_core._client


def _rows(resp, what: str) -> list[dict]:
    if resp is None or resp.data is None:
        raise RuntimeError(f"{what} illisible")
    return resp.data


def _one(resp, what: str) -> dict:
    rows = _rows(resp, what)
    if len(rows) != 1:
        raise RuntimeError(f"{what} : {len(rows)} ligne(s) écrite(s) au lieu d'une")
    return rows[0]


# ── Énoncés ───────────────────────────────────────────────────────────────────

def list_statements(*, include_retired: bool = False) -> list[dict]:
    """Épisodes, du plus récent au plus ancien. Par défaut : seulement les actifs."""
    q = _client().table("manual_statements").select("*")
    if not include_retired:
        q = q.is_("retired_at", "null")
    return _rows(q.order("first_seen", desc=True).execute(), "manual_statements")


def get_statement_episodes(key: str) -> list[dict]:
    """Tous les épisodes d'une clé (actif et retirés), du plus récent au plus ancien."""
    return _rows(_client().table("manual_statements").select("*").eq("key", key)
                 .order("first_seen", desc=True).execute(), "manual_statements")


def get_active_statement(key: str) -> dict | None:
    rows = _rows(_client().table("manual_statements").select("*").eq("key", key)
                 .is_("retired_at", "null").execute(), "manual_statements")
    if len(rows) > 1:
        raise RuntimeError(f"manual_statements : {len(rows)} épisodes actifs pour « {key} »")
    return rows[0] if rows else None


def save_statement(key: str, fields: dict, today: str) -> dict:
    """Met à jour l'épisode actif de `key`, ou en ouvre un (first_seen = today). Retourne la ligne."""
    unknown = set(fields) - set(_STATEMENT_FIELDS)
    if unknown:
        raise ValueError(f"champs inconnus : {sorted(unknown)}")
    if fields.get("class") not in STATEMENT_CLASSES:
        raise ValueError(f"classe invalide : {fields.get('class')!r}")
    active = get_active_statement(key)
    t = _client().table("manual_statements")
    if active:
        return _one(t.update(fields).eq("id", active["id"]).execute(), "manual_statements")
    return _one(t.insert({**fields, "key": key, "first_seen": today}).execute(), "manual_statements")


def retire_statement(key: str, today: str, reason: str) -> dict:
    """Retire l'épisode actif de `key` (il reste en base). Aucun épisode actif → exception."""
    if not reason:
        raise ValueError("retired_reason obligatoire")
    active = get_active_statement(key)
    if not active:
        raise RuntimeError(f"aucun épisode actif pour « {key} »")
    return _one(_client().table("manual_statements")
                .update({"retired_at": today, "retired_reason": reason})
                .eq("id", active["id"]).is_("retired_at", "null").execute(), "manual_statements")


# ── Événements de vie ─────────────────────────────────────────────────────────

def list_life_events(start: str | None = None, end: str | None = None) -> list[dict]:
    """Événements qui chevauchent [start, end] (bornes optionnelles), du plus récent au plus ancien.
    Chevauchement : start_date ≤ end ET (end_date NULL ou end_date ≥ start)."""
    q = _client().table("life_events").select("*")
    if end:
        q = q.lte("start_date", end)
    rows = _rows(q.order("start_date", desc=True).execute(), "life_events")
    if start:
        rows = [r for r in rows if r.get("end_date") is None or str(r["end_date"])[:10] >= start]
    return rows


def get_life_event(event_id: str) -> dict | None:
    rows = _rows(_client().table("life_events").select("*").eq("id", event_id).limit(1).execute(),
                 "life_events")
    return rows[0] if rows else None


def _check_event(row: dict) -> None:
    if row.get("type") not in EVENT_TYPES:
        raise ValueError(f"type invalide : {row.get('type')!r}")
    if not row.get("start_date"):
        raise ValueError("start_date obligatoire")
    if row.get("end_date") and str(row["end_date"]) < str(row["start_date"]):
        raise ValueError("end_date avant start_date")


def create_life_event(row: dict) -> dict:
    """Événement noté par Vince (source user). Exclusion cochée d'office pour blessure/maladie."""
    row = {k: v for k, v in row.items() if k in _EVENT_FIELDS}
    _check_event(row)
    row.setdefault("exclude_from_manual", row["type"] in EXCLUDED_BY_DEFAULT)
    return _one(_client().table("life_events").insert({**row, "source": "user"}).execute(),
                "life_events")


def update_life_event(event_id: str, patch: dict) -> dict:
    current = get_life_event(event_id)
    if current is None:
        raise LookupError(event_id)
    patch = {k: v for k, v in patch.items() if k in _EVENT_FIELDS}
    _check_event({**current, **patch})
    return _one(_client().table("life_events").update({**patch, "updated_at": _now()})
                .eq("id", event_id).execute(), "life_events")


def delete_life_event(event_id: str) -> None:
    rows = _rows(_client().table("life_events").delete().eq("id", event_id).execute(), "life_events")
    if not rows:
        raise LookupError(event_id)


def upsert_auto_event(auto_key: str, row: dict) -> dict:
    """Événement détecté (source auto), idempotent par auto_key : au second passage, seule la
    date de fin est rafraîchie (une pause en cours qui se termine) ; la note et la case
    d'exclusion, que Vince a pu modifier, ne sont jamais réécrites."""
    if not auto_key:
        raise ValueError("auto_key obligatoire")
    row = {k: v for k, v in row.items() if k in _EVENT_FIELDS}
    _check_event(row)
    rows = _rows(_client().table("life_events").select("*").eq("auto_key", auto_key).limit(1)
                 .execute(), "life_events")
    if rows:
        existing = rows[0]
        if existing.get("end_date") == row.get("end_date"):
            return existing
        return _one(_client().table("life_events")
                    .update({"end_date": row.get("end_date"), "updated_at": _now()})
                    .eq("id", existing["id"]).execute(), "life_events")
    row.setdefault("exclude_from_manual", row["type"] in EXCLUDED_BY_DEFAULT)
    return _one(_client().table("life_events")
                .insert({**row, "source": "auto", "auto_key": auto_key}).execute(), "life_events")
