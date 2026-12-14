"""QG War Room (api/war_room_hq.py + GET /api/war_room + moment du POST de victoire)."""
import sys
import unittest
from datetime import date, timedelta
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "api"))
import war_room_hq as hq  # noqa: E402

TODAY = date(2026, 12, 14)  # lundi


def v(d: date, status="victory", created=None):
    return {"date": d.isoformat(), "status": status,
            "created_at": created or f"{d.isoformat()}T23:00:00+00:00"}


def week_rows(monday: date, n: int, status="victory"):
    return [v(monday + timedelta(days=i), status) for i in range(n)]


def streak(end: date, n: int):
    return [v(end - timedelta(days=i)) for i in range(n)]


class FrenchTests(unittest.TestCase):
    def test_dates_and_numbers(self):
        self.assertEqual(hq.day_text(TODAY), "lundi 14 déc.")
        self.assertEqual(hq.short_date(date(2026, 12, 1)), "1er déc.")
        self.assertEqual(hq.short_date(date(2026, 2, 7)), "7 févr.")
        self.assertEqual(hq.ordinal(1), "1re")
        self.assertEqual(hq.ordinal(91), "91e")
        self.assertEqual(hq.decimal_fr(2.75), "2,8")
        self.assertEqual(hq.victories_text(1), "1 victoire")
        self.assertEqual(hq.victories_text(0), "0 victoire")
        self.assertEqual(hq.victories_text(4), "4 victoires")


class LevelTests(unittest.TestCase):
    def test_level_zero(self):
        lv = hq.level_info(0)
        self.assertEqual((lv["number"], lv["name"], lv["remaining"]), (0, "Premier pas à venir", 1))
        self.assertEqual(lv["remaining_text"], "Encore 1 victoire → Niveau 1")
        self.assertEqual(lv["total_text"], "0 journée de victoire")

    def test_level_five_matches_mockup(self):
        lv = hq.level_info(90)
        self.assertEqual((lv["number"], lv["name"], lv["threshold"], lv["next_threshold"]), (5, "Solidité", 60, 100))
        self.assertEqual(lv["fraction"], 0.75)
        self.assertEqual(lv["remaining_text"], "Encore 10 victoires → Niveau 6")
        self.assertEqual(lv["total_text"], "90 journées de victoire")

    def test_max_level(self):
        lv = hq.level_info(140)
        self.assertEqual((lv["number"], lv["remaining"], lv["next_threshold"]), (6, None, None))

    def test_steps(self):
        steps = hq.level_steps(90)
        self.assertEqual([s["state"] for s in steps], ["earned"] * 4 + ["current", "upcoming"])
        self.assertEqual(steps[4]["title"], "Niveau 5 · Solidité")
        self.assertEqual(steps[5]["state_text"], "à 100 victoires")


class QuestTests(unittest.TestCase):
    def quest(self, counts):
        rows = []
        for k, n in enumerate(counts, start=1):  # k=1 : semaine dernière
            rows += week_rows(TODAY - timedelta(weeks=k), n)
        return hq.History(rows, TODAY).quest(TODAY)

    def test_average_plus_one_rounded(self):
        self.assertEqual(self.quest([6, 4, 3, 3]), 5)   # 4,0 + 1
        self.assertEqual(self.quest([3, 2, 3, 2]), 4)   # 2,5 + 1 = 3,5 → 4 (arrondi au-dessus)
        self.assertEqual(self.quest([3, 2, 2, 2]), 3)   # 2,25 + 1 → 3

    def test_bounds(self):
        self.assertEqual(self.quest([0, 0, 0, 0]), 3)
        self.assertEqual(self.quest([7, 7, 7, 7]), 6)

    def test_frozen_on_monday(self):
        """Une journée de la semaine dernière saisie après lundi ne change pas la quête figée."""
        rows = []
        for k in range(1, 5):
            rows += week_rows(TODAY - timedelta(weeks=k), 4)  # moyenne 4 → quête 5
        h = hq.History(rows, TODAY + timedelta(days=3))
        self.assertEqual(h.quest(TODAY), 5)
        late = TODAY - timedelta(days=1)  # dimanche dernier, saisi mercredi
        rows += [v(late, created=f"{(TODAY + timedelta(days=2)).isoformat()}T15:00:00+00:00")]
        rows += [v(late - timedelta(days=1), created=f"{(TODAY + timedelta(days=2)).isoformat()}T15:00:00+00:00")]
        rows += [v(late - timedelta(days=2), created=f"{(TODAY + timedelta(days=2)).isoformat()}T15:00:00+00:00")]
        h2 = hq.History(rows, TODAY + timedelta(days=3))
        self.assertEqual(h2.week_count(TODAY - timedelta(weeks=1)), 7)  # la semaine compte bien ces victoires
        self.assertEqual(h2.quest(TODAY), 5)                              # mais la quête reste figée

    def test_created_at_local_montreal(self):
        """23 h 30 à Montréal un dimanche = lundi UTC : reste avant le lundi local."""
        sunday = TODAY - timedelta(days=1)
        rows = [v(sunday, created=f"{TODAY.isoformat()}T04:30:00+00:00")]
        rows += week_rows(TODAY - timedelta(weeks=2), 7) + week_rows(TODAY - timedelta(weeks=3), 7)
        rows += week_rows(TODAY - timedelta(weeks=4), 7)
        self.assertEqual(hq.History(rows, TODAY).quest(TODAY), 6)  # (1+7+7+7)/4 + 1 = 6,5 → 6 (max)


class WeekTests(unittest.TestCase):
    def test_week_block_mockup(self):
        rows = week_rows(TODAY - timedelta(weeks=1), 6)
        for k in range(2, 5):
            rows += week_rows(TODAY - timedelta(weeks=k), 4)
        rows.append(v(TODAY))
        w = hq.compute_hq(rows, TODAY)["week"]
        self.assertEqual(w["quest"], 6)                       # (6+4+4+4)/4 + 1 = 5,5 → 6
        self.assertEqual([d["letter"] for d in w["days"]], list("LMMJVSD"))
        self.assertEqual(w["days"][0]["state"], "victory")
        self.assertEqual(w["days"][1]["state"], "future")
        self.assertEqual(w["progress_text"], "1 / 6 · encore 5 jours")
        self.assertEqual(w["last_week_text"], "Sem. dernière : 6")
        self.assertEqual(w["quest_text"], "Quête : 6 victoires")

    def test_today_states(self):
        h = hq.compute_hq([v(TODAY + timedelta(days=2) - timedelta(days=2), "lost")], TODAY + timedelta(days=2))
        states = [d["state"] for d in h["week"]["days"]]
        self.assertEqual(states[:4], ["lost", "empty", "today", "future"])
        self.assertTrue(h["week"]["days"][2]["is_today"])

    def test_reached_and_singular(self):
        rows = [v(TODAY + timedelta(days=i)) for i in range(2)]
        w = hq.compute_hq(rows, TODAY + timedelta(days=2))["week"]
        self.assertEqual(w["progress_text"], "2 / 3 · encore 1 jour")
        rows.append(v(TODAY + timedelta(days=2)))
        w = hq.compute_hq(rows, TODAY + timedelta(days=2))["week"]
        self.assertEqual(w["progress_text"], "3 / 3 · quête atteinte")
        self.assertTrue(w["reached"])


class EightWeeksTests(unittest.TestCase):
    def test_trend_up_with_decimal_comma(self):
        counts = [3, 2, 3, 3, 4, 5, 3, 4]  # de la plus ancienne (−8) à la plus récente (−1)
        rows = []
        for i, n in enumerate(counts):
            rows += week_rows(TODAY - timedelta(weeks=8 - i), n)
        out = hq.compute_hq(rows, TODAY)["weeks"]
        self.assertEqual(len(out["weeks"]), 8)
        self.assertTrue(out["weeks"][-1]["current"])
        self.assertEqual([w["victories"] for w in out["weeks"][:-1]], counts[1:])
        self.assertEqual(out["trend_text"], "Ta moyenne monte : 4,0 sur les 4 dernières, contre 2,8 avant.")

    def test_trend_down_and_flat(self):
        rows = []
        for i, n in enumerate([5, 5, 5, 5, 3, 3, 3, 3]):
            rows += week_rows(TODAY - timedelta(weeks=8 - i), n)
        self.assertTrue(hq.compute_hq(rows, TODAY)["weeks"]["trend_text"].startswith("Ta moyenne recule : 3,0"))
        rows = []
        for i in range(8):
            rows += week_rows(TODAY - timedelta(weeks=8 - i), 4)
        self.assertEqual(hq.compute_hq(rows, TODAY)["weeks"]["trend_text"],
                         "Ta moyenne tient : 4,0 sur les 4 dernières, comme avant.")

    def test_not_enough_history_is_explicit(self):
        out = hq.compute_hq(week_rows(TODAY - timedelta(weeks=2), 3), TODAY)["weeks"]
        self.assertEqual(out["trend_text"], "Tendance disponible après 8 semaines complètes de suivi.")

    def test_reached_uses_each_week_quest(self):
        rows = week_rows(TODAY - timedelta(weeks=1), 3)   # quête 3 (aucun historique avant) → atteinte
        weeks = hq.compute_hq(rows, TODAY)["weeks"]["weeks"]
        self.assertTrue(weeks[-2]["reached"])
        self.assertFalse(weeks[-3]["reached"])


class MonthTests(unittest.TestCase):
    def test_same_day_comparison(self):
        rows = [v(date(2026, 11, d)) for d in range(1, 19)]          # 18 en novembre, dont 14 avant le 15
        rows += [v(date(2026, 12, d)) for d in (1, 2, 3, 5, 8, 9, 14)]  # 7 en décembre
        m = hq.compute_hq(rows, TODAY)["month"]
        self.assertEqual((m["title"], m["victories"], m["previous_total"]), ("DÉCEMBRE", 7, 18))
        self.assertEqual((m["delta"], m["delta_text"]), (7 - 14, "-7"))
        self.assertEqual((m["previous_label"], m["delta_label"]), ("en novembre", "vs nov. au même jour"))

    def test_january_and_short_previous_month(self):
        m = hq.compute_hq([v(date(2026, 12, 31)), v(date(2027, 1, 2))], date(2027, 1, 2))["month"]
        self.assertEqual((m["previous_total"], m["delta_text"], m["previous_label"]), (1, "+1", "en décembre"))
        m = hq.compute_hq([v(date(2027, 2, 28)), v(date(2027, 3, 31))], date(2027, 3, 31))["month"]
        self.assertEqual(m["delta"], 0)  # 31 mars comparé au 28 février (dernier jour)


class RecordsBadgesTests(unittest.TestCase):
    def test_records(self):
        rows = streak(date(2026, 11, 20), 9) + [v(date(2026, 11, 22), "lost")] + streak(TODAY, 3)
        r = hq.compute_hq(rows, TODAY)["records"]
        self.assertEqual(r["longest_day_streak"]["value"], 9)
        self.assertEqual(r["best_month"]["detail"], "novembre 2026")
        self.assertEqual(r["best_week"]["detail"], "sem. du 16 nov.")

    def test_interruption_never_removes_level_badge_or_record(self):
        rows = streak(TODAY - timedelta(days=1), 35)
        before = hq.compute_hq(rows, TODAY - timedelta(days=1))
        after = hq.compute_hq(rows + [v(TODAY, "lost")], TODAY + timedelta(days=3))
        self.assertEqual(after["level"]["number"], before["level"]["number"])
        self.assertEqual([b["id"] for b in after["badges"] if b["earned"]],
                         [b["id"] for b in before["badges"] if b["earned"]])
        for k in ("best_week", "best_month", "longest_day_streak", "winning_weeks_streak"):
            self.assertGreaterEqual(after["records"][k]["value"], before["records"][k]["value"], k)

    def test_badges_and_next_trophy(self):
        rows = []
        for k in (1, 2):
            rows += week_rows(TODAY - timedelta(weeks=k), 5)
        out = hq.compute_hq(rows, TODAY)
        b = {x["id"]: x for x in out["badges"]}
        self.assertTrue(b["first"]["earned"] and b["week"]["earned"])
        self.assertEqual(b["centurion"]["progress_text"], "10/100")
        self.assertEqual(b["weeks3"]["progress_text"], "2/3")
        self.assertFalse(b["return"]["earned"])
        self.assertEqual(out["badges_text"], "2 obtenus")
        nt = out["next_trophy"]
        self.assertEqual(nt["id"], "weeks3")
        self.assertEqual(nt["progress_text"], f"2 / 3 · atteins {out['week']['quest']} cette semaine")

    def test_comeback_badge(self):
        out = hq.compute_hq([v(TODAY - timedelta(days=2), "lost"), v(TODAY)], TODAY)
        self.assertTrue(next(b for b in out["badges"] if b["id"] == "return")["earned"])
        self.assertEqual(out["badges_text"], "2 obtenus")


class MomentTests(unittest.TestCase):
    def test_moment(self):
        rows = streak(TODAY - timedelta(days=1), 89) + [v(TODAY)]
        m = hq.compute_moment(rows, TODAY)
        self.assertEqual((m["rank"], m["rank_text"]), (90, "90e journée de victoire"))
        self.assertEqual(m["quest"]["value_text"], f"1 / {m['quest']['target']}")
        self.assertEqual((m["level"]["title"], m["level"]["value_text"]), ("Niveau 6", "encore 10"))
        self.assertEqual(m["record"], {"title": "RECORD BATTU", "text": "Plus longue série : 90 jours d’affilée"})
        self.assertIsNone(m["level_up_text"])

    def test_first_victory_and_level_up(self):
        m = hq.compute_moment([v(TODAY)], TODAY)
        self.assertEqual(m["rank_text"], "1re journée de victoire")
        self.assertEqual(m["level_up_text"], "Niveau 1 atteint · En mouvement")
        self.assertIsNone(m["record"])  # 0 → 1 n'est pas un record battu

    def test_no_moment_without_victory_today(self):
        self.assertIsNone(hq.compute_moment([v(TODAY, "lost")], TODAY))


# ── Routes ────────────────────────────────────────────────────────────────────

class _Query:
    def __init__(self, c, table): self.c, self.table, self.cursor = c, table, None
    def select(self, *a, **k): return self
    def eq(self, *a): return self
    def limit(self, *a): return self
    def order(self, *a, **k): return self
    def lte(self, *a): return self
    def lt(self, col, d): self.cursor = d; return self
    def execute(self):
        if self.c.failed: raise RuntimeError("offline")
        if self.table == "war_room_config":
            return SimpleNamespace(data=[{"war_start_date": "2026-12-01"}])
        rows = sorted([r for r in self.c.rows if not self.cursor or r["date"] < self.cursor],
                      key=lambda r: r["date"], reverse=True)
        return SimpleNamespace(data=rows[:2], count=len(rows))


class RouteTests(unittest.TestCase):
    def setUp(self):
        from flask import Flask
        from routes.war_room import war_room_bp
        self.failed = False
        self.rows = [v(TODAY - timedelta(days=i)) for i in range(5)]
        self.core = SimpleNamespace(MODE="ONLINE", _client=self)
        self.addCleanup(patch.stopall)
        patch.dict(sys.modules, {"db_core": self.core}).start()
        patch("routes.war_room._today_mtl", return_value=TODAY.isoformat()).start()
        app = Flask(__name__); app.register_blueprint(war_room_bp)
        self.client = app.test_client()

    def table(self, name): return _Query(self, name)

    def test_get_hq_paginates_and_computes(self):
        data = self.client.get("/api/war_room").get_json()
        self.assertEqual(data["level"]["victories"], 5)
        self.assertEqual(data["today"]["status"], "victory")
        self.assertEqual(data["today"]["date_text"], "lundi 14 déc.")

    def test_get_hq_unavailable_is_503(self):
        self.failed = True
        self.assertEqual(self.client.get("/api/war_room").status_code, 503)
        self.failed = False
        self.core.MODE = "OFFLINE"
        self.assertEqual(self.client.get("/api/war_room").status_code, 503)

    def test_victory_post_returns_moment(self):
        db = MagicMock()
        db.get_war_room_today_status.return_value = {"has_result": False}
        db.upsert_war_room_battle.return_value = True
        db.get_war_room_config.return_value = {"war_start_date": "2026-12-01"}
        engine = MagicMock(); engine.compute_summary.return_value = {"total_victories": 5}
        with patch.dict(sys.modules, {"db": db, "war_room_engine": engine}):
            data = self.client.post("/api/war_room/battle", json={"status": "victory"}).get_json()
            self.assertEqual(data["moment"]["rank_text"], "5e journée de victoire")
            data = self.client.post("/api/war_room/battle", json={"status": "lost"}).get_json()
            self.assertNotIn("moment", data)

    def test_moment_failure_keeps_victory(self):
        db = MagicMock()
        db.get_war_room_today_status.return_value = {"has_result": False}
        db.upsert_war_room_battle.return_value = True
        db.get_war_room_config.return_value = {"war_start_date": "2026-12-01"}
        engine = MagicMock(); engine.compute_summary.return_value = {}
        self.failed = True
        with patch.dict(sys.modules, {"db": db, "war_room_engine": engine}):
            resp = self.client.post("/api/war_room/battle", json={"status": "victory"})
            self.assertEqual(resp.status_code, 200)
            self.assertIsNone(resp.get_json()["moment"])


class CoupDeMainRouteTests(unittest.TestCase):
    def setUp(self):
        from flask import Flask
        from routes.war_room import war_room_bp
        self.addCleanup(patch.stopall)
        patch("routes.war_room._today_mtl", return_value=TODAY.isoformat()).start()
        app = Flask(__name__); app.register_blueprint(war_room_bp)
        self.client = app.test_client()
        self.db = MagicMock()
        self.db.get_war_room_today_status.return_value = {"has_temptation": True}
        self.db.insert_war_room_trigger.return_value = {"id": "new"}
        patch.dict(sys.modules, {"db": self.db}).start()

    def post(self, **kw):
        return self.client.post("/api/war_room/trigger", json=kw)

    def test_weapon_trigger_allowed_after_daily_one(self):
        self.db.get_war_room_triggers.return_value = []
        r = self.post(context="boredom", yielded=False, held_with=["Pouvoir aller au gym"])
        self.assertEqual(r.get_json(), {"ok": True, "id": "new"})
        payload = self.db.insert_war_room_trigger.call_args[0][0]
        self.assertEqual((payload["context"], payload["yielded"], payload["held_with"]),
                         ("boredom", False, ["Pouvoir aller au gym"]))
        # Sans arme : la limite d'une tentation par jour reste en place.
        self.assertEqual(self.post(context="stress").status_code, 409)

    def test_replay_within_30_min_is_not_duplicated(self):
        from datetime import datetime, timezone, timedelta
        recent = (datetime.now(timezone.utc) - timedelta(minutes=5)).isoformat()
        old = (datetime.now(timezone.utc) - timedelta(minutes=45)).isoformat()
        self.db.get_war_room_triggers.return_value = [
            {"id": "t1", "date": TODAY.isoformat(), "logged_at": recent, "held_with": ["Gym"]}]
        self.assertEqual(self.post(held_with=["Gym"], yielded=True).get_json()["id"], "t1")
        self.db.insert_war_room_trigger.assert_not_called()
        self.db.get_war_room_triggers.return_value = [
            {"id": "t1", "date": TODAY.isoformat(), "logged_at": old, "held_with": ["Gym"]}]
        self.assertEqual(self.post(held_with=["Gym"]).get_json()["id"], "new")

    def test_arsenal_subtitle(self):
        self.db.get_war_room_arsenal.return_value = [
            {"id": "a", "label": "Gym", "category": "physical", "use_count": 0},
            {"id": "b", "label": "X", "category": "environment", "use_count": 2}]
        items = self.client.get("/api/war_room/arsenal").get_json()
        self.assertEqual([i["subtitle"] for i in items],
                         ["Environnement · déployée 2 fois", "Physique · déployée 0 fois"])


if __name__ == "__main__":
    unittest.main()
