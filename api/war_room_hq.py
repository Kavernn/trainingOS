"""war_room_hq.py — QG de la War Room : calculs et textes (GET /api/war_room, Moment de victoire).

Calcul pur sur l'historique complet des journées (war_room_battles). L'app affiche, ne calcule rien.
Règle : une interruption ne retire jamais une victoire, un niveau ni un badge — niveaux et badges
reposent sur le cumul des victoires et sur des records (maxima), jamais sur une série en cours.
Une journée non renseignée n'est pas une défaite : elle ne compte simplement pas comme victoire.
"""
from __future__ import annotations

from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

_MTL = ZoneInfo("America/Montreal")

# Paliers (identiques à l'ancien calcul iOS WarRoomProgress.thresholds / levelTitle).
LEVELS = [(1, "En mouvement"), (7, "Fondations"), (15, "Bâtisseur"),
          (30, "Persévérance"), (60, "Solidité"), (100, "Cent victoires")]
LEVEL0_NAME = "Premier pas à venir"

QUEST_MIN, QUEST_MAX = 3, 6
WEEKS_SHOWN = 8
DAY_LETTERS = ["L", "M", "M", "J", "V", "S", "D"]
WEEKDAYS = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]
MONTHS = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août",
          "septembre", "octobre", "novembre", "décembre"]
MONTHS_ABBR = ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août",
               "sept.", "oct.", "nov.", "déc."]


# ── Français ──────────────────────────────────────────────────────────────────

def plural(n: int, singular: str, plural_form: str | None = None) -> str:
    return f"{n} {singular if abs(n) <= 1 else (plural_form or singular + 's')}"


def ordinal(n: int) -> str:
    return "1re" if n == 1 else f"{n}e"


def decimal_fr(x: float) -> str:
    return f"{x:.1f}".replace(".", ",")


def short_date(d: date) -> str:
    """« 7 déc. » ; « 1er déc. »."""
    day = "1er" if d.day == 1 else str(d.day)
    return f"{day} {MONTHS_ABBR[d.month - 1]}"


def day_text(d: date) -> str:
    """« lundi 14 déc. »."""
    return f"{WEEKDAYS[d.weekday()]} {short_date(d)}"


def victories_text(n: int) -> str:
    return plural(n, "victoire")


def round_half_up(x: float) -> int:
    return int(x + 0.5)


# ── Historique ────────────────────────────────────────────────────────────────

def monday(d: date) -> date:
    return d - timedelta(days=d.weekday())


def _created_local_date(created_at) -> date | None:
    if not created_at:
        return None
    try:
        dt = datetime.fromisoformat(str(created_at).replace("Z", "+00:00"))
    except ValueError:
        return None
    if dt.tzinfo is None:
        return dt.date()
    return dt.astimezone(_MTL).date()


class History:
    """Journées par date (≤ today). rows : {date, status, created_at?}."""

    def __init__(self, rows: list[dict], today: date, start: date | None = None):
        self.today = today
        self.status: dict[date, str] = {}
        self.created: dict[date, date | None] = {}
        for r in rows:
            try:
                d = date.fromisoformat(str(r.get("date"))[:10])
            except ValueError:
                continue
            if d > today:
                continue
            self.status[d] = r.get("status")
            self.created[d] = _created_local_date(r.get("created_at"))
        self.victory_dates = sorted(d for d, s in self.status.items() if s == "victory")
        firsts = [d for d in [start, min(self.status) if self.status else None] if d]
        self.start = min(firsts) if firsts else None

    @property
    def total(self) -> int:
        return len(self.victory_dates)

    def week_count(self, m: date, frozen_at: date | None = None) -> int:
        """Victoires de la semaine du lundi m. frozen_at : n'utilise que les journées créées avant
        ce jour (quête figée le lundi : une saisie rétroactive ultérieure ne la change pas)."""
        n = 0
        for i in range(7):
            d = m + timedelta(days=i)
            if self.status.get(d) != "victory":
                continue
            c = self.created.get(d)
            if frozen_at is not None and c is not None and c >= frozen_at:
                continue
            n += 1
        return n

    def quest(self, m: date) -> int:
        """Quête de la semaine du lundi m : moyenne des 4 semaines complètes précédentes + 1,
        arrondie, bornée [3, 6], figée le lundi m."""
        counts = [self.week_count(m - timedelta(weeks=k), frozen_at=m) for k in range(1, 5)]
        return max(QUEST_MIN, min(QUEST_MAX, round_half_up(sum(counts) / 4 + 1)))

    def weeks(self) -> list[date]:
        """Lundis de la première semaine suivie jusqu'à la semaine en cours."""
        if not self.start:
            return [monday(self.today)]
        out, m = [], monday(self.start)
        while m <= self.today:
            out.append(m)
            m += timedelta(weeks=1)
        return out

    def winning(self, m: date) -> bool:
        return self.week_count(m) >= self.quest(m)


# ── Niveau ────────────────────────────────────────────────────────────────────

def level_info(total: int) -> dict:
    number = sum(1 for t, _ in LEVELS if total >= t)
    name = LEVELS[number - 1][1] if number else LEVEL0_NAME
    floor = LEVELS[number - 1][0] if number else 0
    nxt = LEVELS[number] if number < len(LEVELS) else None
    if nxt:
        remaining = nxt[0] - total
        fraction = (total - floor) / (nxt[0] - floor)
        remaining_text = f"Encore {victories_text(remaining)} → Niveau {number + 1}"
    else:
        remaining, fraction = None, 1.0
        remaining_text = "100 victoires et plus. Tout ce que tu construis continue de compter."
    return {
        "number": number, "name": name, "victories": total,
        "threshold": floor, "next_threshold": nxt[0] if nxt else None,
        "remaining": remaining, "fraction": round(fraction, 4),
        "total_text": plural(total, "journée de victoire", "journées de victoire"),
        "remaining_text": remaining_text,
    }


def level_steps(total: int) -> list[dict]:
    current = sum(1 for t, _ in LEVELS if total >= t)
    out = []
    for i, (t, name) in enumerate(LEVELS, start=1):
        if i < current:
            state, text = "earned", "obtenu"
        elif i == current:
            state, text = "current", "actuel"
        else:
            state, text = "upcoming", f"à {victories_text(t)}"
        out.append({"number": i, "name": name, "threshold": t, "state": state,
                    "title": f"Niveau {i} · {name}", "state_text": text})
    return out


# ── Records ───────────────────────────────────────────────────────────────────

def records(h: History) -> dict:
    weeks = h.weeks()
    best_week, best_week_m = 0, None
    for m in weeks:
        c = h.week_count(m)
        if c > best_week:
            best_week, best_week_m = c, m
    by_month: dict[tuple[int, int], int] = {}
    for d in h.victory_dates:
        by_month[(d.year, d.month)] = by_month.get((d.year, d.month), 0) + 1
    best_month, best_month_key = 0, None
    for k in sorted(by_month):
        if by_month[k] > best_month:
            best_month, best_month_key = by_month[k], k
    best_run = run = 0
    prev = None
    for d in h.victory_dates:
        run = run + 1 if prev and d - prev == timedelta(days=1) else 1
        best_run, prev = max(best_run, run), d
    best_ww = ww = 0
    for m in weeks:
        if h.winning(m):
            ww += 1
            best_ww = max(best_ww, ww)
        elif m != monday(h.today):  # semaine en cours non atteinte : pas encore perdue
            ww = 0
    return {
        "best_week": {"value": best_week, "label": "Meilleure semaine",
                      "detail": f"sem. du {short_date(best_week_m)}" if best_week_m else "à construire"},
        "best_month": {"value": best_month, "label": "Meilleur mois",
                       "detail": f"{MONTHS[best_month_key[1] - 1]} {best_month_key[0]}" if best_month_key else "à construire"},
        "longest_day_streak": {"value": best_run, "label": "Plus longue série de jours",
                               "detail": plural(best_run, "jour") + " d’affilée" if best_run else "à construire"},
        "winning_weeks_streak": {"value": best_ww, "label": "Semaines gagnantes d’affilée",
                                 "detail": "quête atteinte" if best_ww else "à construire"},
    }


def current_winning_weeks(h: History) -> int:
    """Semaines gagnantes consécutives jusqu'à maintenant (la semaine en cours compte si atteinte)."""
    weeks = h.weeks()
    this = monday(h.today)
    n = 1 if h.winning(this) else 0
    for m in reversed([w for w in weeks if w < this]):
        if not h.winning(m):
            break
        n += 1
    return n


# ── Badges ────────────────────────────────────────────────────────────────────

_COUNT_BADGES = [("first", "Premier pas", 1, "1"), ("week", "Une semaine construite", 7, "7"),
                 ("month", "Un mois de victoires", 30, "30"), ("centurion", "Centurion", 100, "100")]


def badges(h: History, recs: dict) -> list[dict]:
    out = []
    for bid, title, target, symbol in _COUNT_BADGES:
        earned = h.total >= target
        out.append({"id": bid, "title": title, "symbol": symbol, "earned": earned,
                    "earned_date": h.victory_dates[target - 1].isoformat() if earned else None,
                    "current": min(h.total, target), "target": target,
                    "requirement": plural(target, "journée de victoire", "journées de victoire"),
                    "progress_text": "obtenu" if earned else f"{min(h.total, target)}/{target}"})
    comeback = None
    seen_lost = False
    for d in sorted(h.status):
        if h.status[d] == "lost":
            seen_lost = True
        elif h.status[d] == "victory" and seen_lost:
            comeback = d
            break
    out.append({"id": "return", "title": "Le retour", "symbol": None, "earned": comeback is not None,
                "earned_date": comeback.isoformat() if comeback else None, "current": None, "target": None,
                "requirement": "Une victoire après une journée sans victoire",
                "progress_text": "obtenu" if comeback else "à venir"})
    best_ww = recs["winning_weeks_streak"]["value"]
    cur_ww = current_winning_weeks(h)
    earned = best_ww >= 3
    out.append({"id": "weeks3", "title": "3 semaines gagnantes", "symbol": "3×", "earned": earned,
                "earned_date": None, "current": min(cur_ww, 3), "target": 3,
                "requirement": "Quête atteinte 3 semaines d’affilée",
                "progress_text": "obtenu" if earned else f"{min(cur_ww, 3)}/3"})
    return out


def next_trophy(h: History, bdg: list[dict], week_quest: int, week_count: int) -> dict | None:
    candidates = [b for b in bdg if not b["earned"] and b["target"]]
    if not candidates:
        return None
    b = max(candidates, key=lambda b: (b["current"] / b["target"], -b["target"]))
    if b["id"] == "weeks3":
        title = "Série de 3 semaines gagnantes"
        hint = (f"{b['current']} / 3 · quête de la semaine atteinte" if week_count >= week_quest
                else f"{b['current']} / 3 · atteins {week_quest} cette semaine")
    else:
        title = f"{b['title']} · {b['requirement']}"
        hint = f"{b['current']} / {b['target']} · encore {victories_text(b['target'] - b['current'])}"
    return {"id": b["id"], "title": title, "progress_text": hint,
            "current": b["current"], "target": b["target"]}


# ── Semaine, 8 semaines, mois ─────────────────────────────────────────────────

def week_block(h: History) -> dict:
    m = monday(h.today)
    q = h.quest(m)
    days = []
    for i in range(7):
        d = m + timedelta(days=i)
        s = h.status.get(d)
        state = ("victory" if s == "victory" else "lost" if s == "lost"
                 else "future" if d > h.today else "today" if d == h.today else "empty")
        days.append({"date": d.isoformat(), "letter": DAY_LETTERS[i], "state": state,
                     "is_today": d == h.today})
    count = h.week_count(m)
    remaining = max(0, q - count)
    last = h.week_count(m - timedelta(weeks=1))
    return {
        "monday": m.isoformat(), "quest": q, "victories": count, "reached": count >= q,
        "quest_text": f"Quête : {victories_text(q)}",
        "progress_text": (f"{count} / {q} · quête atteinte" if remaining == 0
                          else f"{count} / {q} · encore {plural(remaining, 'jour')}"),
        "last_week_text": f"Sem. dernière : {last}",
        "days": days,
    }


def eight_weeks(h: History) -> dict:
    this = monday(h.today)
    weeks = []
    for k in range(WEEKS_SHOWN - 1, -1, -1):
        m = this - timedelta(weeks=k)
        c, q = h.week_count(m), h.quest(m)
        weeks.append({"monday": m.isoformat(), "victories": c, "quest": q,
                      "reached": c >= q, "current": m == this, "label": short_date(m)})
    complete = [this - timedelta(weeks=k) for k in range(1, 9)]  # 8 dernières semaines complètes
    if h.start is None or monday(h.start) > complete[-1]:
        trend = "Tendance disponible après 8 semaines complètes de suivi."
    else:
        recent = sum(h.week_count(m) for m in complete[:4]) / 4
        before = sum(h.week_count(m) for m in complete[4:]) / 4
        if recent > before:
            trend = f"Ta moyenne monte : {decimal_fr(recent)} sur les 4 dernières, contre {decimal_fr(before)} avant."
        elif recent < before:
            trend = (f"Ta moyenne recule : {decimal_fr(recent)} sur les 4 dernières, contre "
                     f"{decimal_fr(before)} avant. Chaque journée compte.")
        else:
            trend = f"Ta moyenne tient : {decimal_fr(recent)} sur les 4 dernières, comme avant."
    return {"weeks": weeks, "legend": "En couleur : les semaines qui ont atteint la quête.",
            "trend_text": trend}


def _month_count(h: History, year: int, month: int, last_day: int | None = None) -> int:
    return sum(1 for d in h.victory_dates
               if d.year == year and d.month == month and (last_day is None or d.day <= last_day))


def month_block(h: History) -> dict:
    t = h.today
    py, pm = (t.year - 1, 12) if t.month == 1 else (t.year, t.month - 1)
    prev_len = (date(t.year, t.month, 1) - timedelta(days=1)).day
    current = _month_count(h, t.year, t.month)
    prev_total = _month_count(h, py, pm)
    prev_same = _month_count(h, py, pm, min(t.day, prev_len))
    delta = current - prev_same
    return {
        "title": MONTHS[t.month - 1].upper(), "victories": current,
        "victories_label": "victoire" if current <= 1 else "victoires",
        "previous_total": prev_total, "previous_label": f"en {MONTHS[pm - 1]}",
        "delta": delta, "delta_text": f"{delta:+d}" if delta else "0",
        "delta_label": f"vs {MONTHS_ABBR[pm - 1]} au même jour",
    }


# ── Assemblage ────────────────────────────────────────────────────────────────

def compute_hq(rows: list[dict], today: date, start: date | None = None) -> dict:
    h = History(rows, today, start)
    s = h.status.get(today)
    week = week_block(h)
    recs = records(h)
    bdg = badges(h, recs)
    return {
        "level": level_info(h.total),
        "levels": level_steps(h.total),
        "today": {"date": today.isoformat(), "date_text": day_text(today), "status": s,
                  "question": "Cette journée est une victoire ?",
                  "status_text": ("Victoire enregistrée" if s == "victory"
                                  else "Journée renseignée sans victoire" if s == "lost"
                                  else None)},
        "week": week,
        "weeks": eight_weeks(h),
        "month": month_block(h),
        "records": recs,
        "badges": bdg,
        "badges_text": plural(sum(1 for b in bdg if b["earned"]), "obtenu"),
        "next_trophy": next_trophy(h, bdg, week["quest"], week["victories"]),
        "footer": "Une interruption ne retire jamais une victoire, un niveau ni un badge.",
    }


def compute_moment(rows: list[dict], today: date, start: date | None = None) -> dict | None:
    """Moment de victoire : après l'enregistrement d'une victoire aujourd'hui. None sinon."""
    after = History(rows, today, start)
    if after.status.get(today) != "victory":
        return None
    before = History([r for r in rows if str(r.get("date"))[:10] != today.isoformat()], today, start)
    lvl, lvl_before = level_info(after.total), level_info(before.total)
    m = monday(today)
    q, c = after.quest(m), after.week_count(m)
    if lvl["next_threshold"]:
        level = {"title": f"Niveau {lvl['number'] + 1}",
                 "value_text": f"encore {lvl['remaining']}", "fraction": lvl["fraction"]}
    else:
        level = {"title": f"Niveau {lvl['number']} · {lvl['name']}",
                 "value_text": "max", "fraction": 1.0}
    rec_after, rec_before = records(after), records(before)
    record = None
    for key, fmt in [("longest_day_streak", lambda v: f"Plus longue série : {plural(v, 'jour')} d’affilée"),
                     ("best_week", lambda v: f"Meilleure semaine : {victories_text(v)}"),
                     ("best_month", lambda v: f"Meilleur mois : {victories_text(v)}"),
                     ("winning_weeks_streak", lambda v: f"{plural(v, 'semaine gagnante', 'semaines gagnantes')} d’affilée")]:
        old, new = rec_before[key]["value"], rec_after[key]["value"]
        if old > 0 and new > old:  # un premier record (0 → 1) n'est pas « battu »
            record = {"title": "RECORD BATTU", "text": fmt(new)}
            break
    return {
        "title": "Victoire",
        "rank": after.total,
        "rank_text": f"{ordinal(after.total)} journée de victoire",
        "quest": {"title": "Quête de la semaine", "done": c, "target": q,
                  "value_text": f"{c} / {q}", "fraction": round(min(1.0, c / q), 4)},
        "level": level,
        "level_up_text": (f"Niveau {lvl['number']} atteint · {lvl['name']}"
                          if lvl["number"] > lvl_before["number"] else None),
        "record": record,
        "button": "Continuer",
    }
