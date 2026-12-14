"""pattern_engine : un jour de nutrition estimé (estimated_percent sans forced_real) n'entre jamais
dans les patterns. Le filtre est celui de db_stats.get_nutrition_daily_full (source unique),
exercé ici sur de vraies lignes nutrition_entries via un faux client."""
import os
import sys
from datetime import date, timedelta
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "api"))

import db
import db_core
import pattern_engine as pe

TODAY = date(2026, 12, 13)
D_REAL, D_EST, D_FORCED = (TODAY - timedelta(days=i) for i in (1, 2, 3))


class _Query:
    def __init__(self, rows):
        self.rows = rows

    def __getattr__(self, _name):          # select / gte / order / eq / limit → chaînables
        return lambda *a, **k: self

    def execute(self):
        return SimpleNamespace(data=self.rows)


class _Client:
    def __init__(self, tables):
        self.tables = tables

    def table(self, name):
        return _Query(self.tables.get(name, []))


NUTRITION = [
    {"date": D_REAL.isoformat(), "calories": 1800, "proteines": 120, "source": "manual", "forced_real": None},
    {"date": D_EST.isoformat(), "calories": 2400, "proteines": 175, "source": "estimated_percent",
     "pct_calories_declared": None, "forced_real": None},
    {"date": D_FORCED.isoformat(), "calories": 2600, "proteines": 160, "source": "estimated_percent",
     "pct_calories_declared": 1.0, "forced_real": True},
]


def _context():
    client = _Client({"nutrition_entries": NUTRITION})
    with patch.multiple(db_core, _client=client, MODE="ONLINE"), \
         patch.object(db, "_client", client, create=True), \
         patch.object(pe, "_today_mtl", return_value=TODAY.isoformat()), \
         patch("db_stats._today_mtl", return_value=TODAY.isoformat()), \
         patch.object(db, "get_recovery_logs", return_value=[]), \
         patch.object(db, "get_pss_records", return_value=[]), \
         patch.object(db, "get_mood_logs", return_value=[]):
        return pe._load_context(days=30)


def test_jour_estime_absent_du_contexte():
    ctx = _context()
    assert "calories" not in ctx[D_EST.isoformat()]
    assert "protein" not in ctx[D_EST.isoformat()]


def test_jours_reels_et_forced_real_presents():
    ctx = _context()
    assert ctx[D_REAL.isoformat()]["calories"] == 1800
    assert ctx[D_REAL.isoformat()]["protein"] == 120
    assert ctx[D_FORCED.isoformat()]["calories"] == 2600   # « ce sont des vrais » (lot 6b)


def _family_c(source):
    days = [TODAY - timedelta(days=i) for i in range(1, 21)]
    rows = [{"date": d.isoformat(), "calories": 1500 + 100 * i, "proteines": 100 + 5 * i,
             "source": source, "forced_real": None} for i, d in enumerate(days)]
    client = _Client({"nutrition_entries": rows})
    with patch.multiple(db_core, _client=client, MODE="ONLINE"), \
         patch.object(db, "_client", client, create=True), \
         patch.object(pe, "_today_mtl", return_value=TODAY.isoformat()), \
         patch("db_stats._today_mtl", return_value=TODAY.isoformat()), \
         patch.object(db, "get_recovery_logs", return_value=[]), \
         patch.object(db, "get_pss_records", return_value=[]), \
         patch.object(db, "get_mood_logs", return_value=[]):
        ctx = pe._load_context(days=30)
    # volume J+1 corrélé aux apports de la veille
    ex_by_date = {"développé couché": {(d + timedelta(days=1)).isoformat(): 1000.0 + 50 * i
                                        for i, d in enumerate(days)}}
    return pe._scan_family_C(ex_by_date, ctx)


def test_temoin_jours_reels_produisent_un_pattern():
    assert _family_c("manual"), "témoin : sans pattern sur jours réels, le test suivant ne prouve rien"


def test_jour_estime_jamais_dans_un_pattern_nutrition():
    assert _family_c("estimated_percent") == []
