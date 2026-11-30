"""Nom de séance canonique (lot 2 Programme) — module sans dépendance.

RÈGLE UNIQUE (identique côté app : SessionNameFormat.display ; cas partagés dans
tests/fixtures/session_name_canonical.json). Retire un jour de semaine en tête,
avec l'ancien format « Lundi AM — Push A » : « Lundi Push A » → « Push A ».
Sert à comparer des noms (historique ↔ programme) sans dépendre du jour.
Les données stockées (workout_sessions.session_name) ne sont jamais modifiées.
"""
import re as _re

_WEEKDAY_NAMES = frozenset({"lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"})
_SLOT_SEPARATOR = _re.compile(r'^(?:(?:AM|PM)\s*[—–-]|[—–-])\s*', _re.IGNORECASE)


def canonical_session_name(name: str | None) -> str:
    """« Lundi Push A » / « Lundi AM — Push A » → « Push A ». Un nom réduit au jour (« Lundi »,
    « Lundi AM ») reste tel quel."""
    trimmed = (name or "").strip()
    parts = _re.split(r'\s+', trimmed, maxsplit=1)
    if len(parts) == 2 and parts[0].lower() in _WEEKDAY_NAMES and parts[1].upper() not in ("AM", "PM"):
        rest = _SLOT_SEPARATOR.sub("", parts[1], count=1).strip()
        if rest:
            return rest
    return trimmed
