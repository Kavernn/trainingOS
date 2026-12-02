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


def session_durations(sessions: list[dict], last: int = 3) -> dict:
    """Durée réelle moyenne par séance : {nom canonique: {"avg_min": int, "n": int}}.

    Séances terminées seulement ; les morceaux d'une même date (ancien AM / PM) sont
    additionnés. Une date dont un morceau terminé n'a pas de durée est écartée (mesure
    incomplète, jamais une moyenne inventée). Moyenne des `last` dates les plus récentes.
    Séance sans historique mesuré → absente du résultat.
    """
    days: dict[tuple[str, str], int | None] = {}
    for s in sessions:
        name = canonical_session_name(s.get("session_name"))
        if not s.get("completed") or not name or not s.get("date"):
            continue
        key = (name, s["date"])
        minutes = s.get("duration_min")
        valid = isinstance(minutes, int) and not isinstance(minutes, bool) and minutes > 0
        if not valid or (key in days and days[key] is None):
            days[key] = None
        else:
            days[key] = days.get(key, 0) + minutes
    by_name: dict[str, list[tuple[str, int]]] = {}
    for (name, date), total in days.items():
        if total is not None:
            by_name.setdefault(name, []).append((date, total))
    out = {}
    for name, items in by_name.items():
        recent = [m for _, m in sorted(items, reverse=True)[:last]]
        out[name] = {"avg_min": round(sum(recent) / len(recent)), "n": len(recent)}
    return out
