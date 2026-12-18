"""Récap de séance (GET /api/session_recap) : tout est calculé, jugé et rédigé ici ; iOS affiche.

Une séance en deux temps (reprise « Finir la séance ») est UNE ligne workout_sessions : ses logs
portent déjà toutes les séries des deux parties, duration_min = somme des parties, rpe = la dernière.
Définitions uniques : e1RM = smart_progression._best_e1rm (progression.estimate_1rm), régression =
progression.e1rm_regression / regression_advice, volume = volume.calc_exercise_volume.
Règle A : un exercice n'est dit en baisse (badge rouge) que si e1rm_regression le dit.
"""
from __future__ import annotations

from datetime import date as _date

from catalogue_view import EQUIPMENT_LABELS
from progression import VARIANT_RULE_START, comeback_label, e1rm_regression, log_variant, regression_advice, rep_range, same_variant
from smart_progression import _best_e1rm
from volume import calc_exercise_volume

CURVE_PRIOR_SESSIONS = 5


def _num(v) -> float | None:
    try:
        return float(str(v).replace(",", ".")) if v is not None and v != "" else None
    except ValueError:
        return None


def parse_sets(log: dict, tracking: str = "reps") -> list[dict]:
    """Séries lisibles {weight, reps, rir} d'un log (sets_json, sinon reps CSV × charge)."""
    raw = log.get("sets_json") or log.get("sets") or []
    out = []
    if tracking == "carry":
        # Porté : distances = reps CSV (sets_json ne garde pas la distance).
        w = _num(log.get("weight")) or 0.0
        return [{"weight": w, "reps": 0, "rir": None, "distance": int(n)}
                for r in str(log.get("reps") or "").split(",") if (n := _num(r.strip())) and n > 0]
    if raw:
        for s in raw:
            reps = _num(s.get("reps")) if isinstance(s, dict) else None
            if not reps or reps <= 0:
                continue
            rir = _num(s.get("rir"))
            entry = {"weight": _num(s.get("weight")) or 0.0, "reps": int(reps),
                     "rir": int(rir) if rir is not None else None}
            # Chronométré unilatéral : secondes par côté, quand la série les porte (depuis 2026-08).
            left, right = (_num((s.get(k) or {}).get("time")) if isinstance(s.get(k), dict) else None
                           for k in ("left", "right"))
            if left is not None and right is not None:
                entry.update(left=int(left), right=int(right))
            out.append(entry)
        return out
    if tracking != "reps":
        return []
    for r in str(log.get("reps") or "").split(","):
        n = _num(r.strip())
        if n and n > 0:
            out.append({"weight": _num(log.get("weight")) or 0.0, "reps": int(n), "rir": None})
    return out


def _e1rm(sets: list[dict]) -> float | None:
    return _best_e1rm({"sets": [{"weight": s["weight"], "reps": str(s["reps"])} for s in sets]}) if sets else None


def _volume(sets: list[dict]) -> float:
    return calc_exercise_volume(0, "", sets_json=[{"weight": s["weight"], "reps": str(s["reps"])} for s in sets])


def _top(sets: list[dict]) -> dict:
    """Meilleure série : charge max, puis reps max."""
    return max(sets, key=lambda s: (s["weight"], s["reps"]))


def _lb(v: float) -> str:
    return f"{v:g}"


def _by_date(history: list[dict], before: str, tracking: str) -> list[tuple[str, list[dict]]]:
    """Séances passées d'un exercice (date < before), séries d'une même date réunies, plus récente d'abord."""
    grouped: dict[str, list[dict]] = {}
    for entry in history or []:
        d = entry.get("date")
        if d and d < before:
            grouped.setdefault(d, []).extend(parse_sets(entry, tracking))
    return [(d, grouped[d]) for d in sorted(grouped, reverse=True) if grouped[d]]


def exercise_title(today: list[dict], last: list[dict] | None, scheme: str | None) -> tuple[str, str | None]:
    """Règle A : charge d'abord. Une baisse de reps après une hausse de charge reste secondaire."""
    if not last:
        return "Nouveau", None
    t, l = _top(today), _top(last)
    rng = rep_range(scheme)
    if t["weight"] > l["weight"]:
        title = f"+{_lb(t['weight'] - l['weight'])} lb"
        if t["reps"] >= l["reps"]:
            return title, None
        change = f"{l['reps']} → {t['reps']} reps"
        if rng is None:
            return title, change
        if t["reps"] < rng["min"]:
            return title, (f"{change}, sous ta fourchette ({rng['min']}-{rng['max']}) : "
                           f"garde {_lb(t['weight'])} lb jusqu'à {rng['min']} reps")
        where = "bas de ta fourchette" if t["reps"] == rng["min"] else "dans ta fourchette"
        return title, f"{change}, {where} : normal après une hausse"
    if t["weight"] < l["weight"]:
        return f"−{_lb(l['weight'] - t['weight'])} lb", None
    diff = sum(s["reps"] for s in today) - sum(s["reps"] for s in last)
    if diff > 0:
        return f"+{diff} rep{'s' if diff > 1 else ''}", None
    if diff < 0:
        return f"−{-diff} rep{'s' if diff < -1 else ''}", None
    return "Identique", None


def record(name: str, today: list[dict], past: list[tuple[str, list[dict]]]) -> dict | None:
    """Record de charge prioritaire sur le record de reps (reps à charge ≥). Sans historique : aucun."""
    flat = [(d, s) for d, sets in past for s in sets]
    if not today or not flat:
        return None
    best_today = _top(today)
    # Meilleur historique : charge, puis reps, puis le plus ancien.
    bd, bs = max(flat, key=lambda f: (f[1]["weight"], f[1]["reps"], [-ord(c) for c in f[0]]))
    if best_today["weight"] > bs["weight"]:
        gain = best_today["weight"] - bs["weight"]
        return {"kind": "weight", "exercise": name, "weight": best_today["weight"], "reps": best_today["reps"],
                "gain_lbs": gain,
                "previous_weight": bs["weight"], "previous_reps": bs["reps"], "previous_date": bd,
                "text": f"{name} : {_lb(best_today['weight'])} lb × {best_today['reps']} "
                        f"(+{_lb(gain)} lb sur ton meilleur)"}
    best, best_gain = None, 0
    for s in today:
        prior = [f for f in flat if f[1]["weight"] >= s["weight"]]
        if not prior:
            continue
        pd, ps = max(prior, key=lambda f: (f[1]["reps"], [-ord(c) for c in f[0]]))
        if s["reps"] - ps["reps"] > best_gain:
            best_gain = s["reps"] - ps["reps"]
            best = {"kind": "reps", "exercise": name, "weight": s["weight"], "reps": s["reps"], "gain_lbs": None,
                    "previous_weight": ps["weight"], "previous_reps": ps["reps"], "previous_date": pd,
                    "text": f"{name} : {s['reps']} reps à {_lb(s['weight'])} lb (+{best_gain} reps)"}
    return best


def exercise_line(name: str, tracking: str, is_bonus: bool, today: list[dict], raw_count: int,
                  history: list[dict], date: str, scheme: str | None, variant: str | None = None,
                  compare: list[dict] | None = None) -> dict:
    """`today` = toutes les séries du jour (affichage, volume). Comparaisons (e1RM, titre, tendance,
    régression, record, courbe) : seulement `compare`, les séries de la variante `variant`, contre
    l'historique de cette même variante (lot 2). Variante absente ou hors calcul → aucune comparaison."""
    history = same_variant(history, variant)
    compare = (today if compare is None else compare) if variant is not None else []
    past = _by_date(history, date, tracking)
    loaded = tracking == "reps" and bool(compare)
    line = {"name": name, "tracking": tracking, "is_bonus": is_bonus, "sets": today,
            "set_count": len(today) or raw_count,
            "last_sets": past[0][1] if past else None, "last_date": past[0][0] if past else None,
            "e1rm": None, "best_set": None, "previous_e1rm": None, "title": None, "subtitle": None,
            "trend": None, "regression": False, "record": None, "curve": []}
    if not loaded:
        return line
    e1 = _e1rm(compare)
    prior = [_e1rm(s) for _, s in past]
    line["e1rm"] = e1
    line["best_set"] = {k: _top(compare)[k] for k in ("weight", "reps")}
    line["previous_e1rm"] = prior[0] if prior else None
    title, subtitle = exercise_title(compare, past[0][1] if past else None, scheme)
    dated = [(d, v) for (d, _), v in zip(past, prior)]
    regressed = e1rm_regression(e1, dated, date) is not None
    comeback = comeback_label(date, [d for d, _ in past])
    if comeback:
        # Aucune séance dans les 60 jours : pas de jugement, jamais « régression ».
        title, subtitle = comeback, None
    if regressed:
        adv = regression_advice([(date, e1), *dated], _top(compare)["weight"])
        subtitle = adv["reason"] if adv else subtitle
    line.update(title=title, subtitle=subtitle, regression=regressed,
                trend="down" if regressed else ("up" if not comeback and (title == "Nouveau" or title.startswith("+"))
                                                else "stable"),
                record=record(name, compare, past),
                curve=[v for v in reversed(prior[:CURVE_PRIOR_SESSIONS]) if v] + ([e1] if e1 else []))
    return line


def _effort(sets: list[dict], rpe) -> dict | None:
    rirs = [s["rir"] for s in sets if s["rir"] is not None]
    if sets and len(rirs) == len(sets):
        return {"kind": "rir", "value": round(sum(rirs) / len(rirs), 1)}
    return {"kind": "rpe", "value": float(rpe)} if rpe is not None else None


def _past_session(logs: list[dict], tracking: dict, date: str) -> dict:
    """Volumes et séries par (exercice, variante) : jamais d'équipements mélangés (lot 3.3). Log hors
    calcul (équipement inconnu) → absent de la comparaison."""
    volumes, counts, loaded = {}, {}, []
    for log in logs:
        variant, ok = log_variant(date, log.get("weight_type"), log.get("catalogue_weight_type"))
        name = log.get("exercise")
        kind = tracking.get(name, "reps")
        sets = parse_sets(log, kind)
        n = len(sets) or len(log.get("sets") or [])
        if ok and n:
            counts[name, variant] = counts.get((name, variant), 0) + n
        if kind == "reps" and sets:
            if ok:
                volumes[name, variant] = volumes.get((name, variant), 0) + _volume(sets)
            loaded.extend(sets)
    return {"volumes": volumes, "set_counts": counts, "sets": loaded}


def _common(today: dict, past: dict) -> tuple[float, float, bool] | None:
    common = set(today) & set(past)
    if not common:
        return None
    partial = len(common) != len(today) or len(common) != len(past)
    return sum(today[n] for n in common), sum(past[n] for n in common), partial


def _days(a: str, b: str) -> int | None:
    try:
        return (_date.fromisoformat(b) - _date.fromisoformat(a)).days
    except ValueError:
        return None


VERDICT_TITLES = {
    "best": "Ta meilleure {name}", "best_since": "Meilleure {name} depuis {weeks} semaine{s}",
    "in_line": "Dans la lignée de ta dernière {name}", "lighter": "Séance plus légère que la dernière",
    "first": "Première {name} enregistrée",
}


def verdict(today: dict, past: list[dict], records: int, date: str) -> dict | None:
    """Sur le TOTAL de la séance (toutes parties), exercices communs (même équipement) à chaque séance."""
    if not past:
        return {"kind": "first", "weeks": None}
    pairs = [(p, c) for p in past if (c := _common(today, p["volumes"]))]
    if not pairs:
        return None      # des séances existent mais rien de comparable : aucun jugement
    last = pairs[0][1]
    if all(c[0] > c[1] for _, c in pairs):
        return {"kind": "best", "weeks": None}
    if last[0] > last[1] and records >= 1:
        older = next((p for p, c in pairs if c[1] >= c[0]), None)
        days = _days(older["date"], date) if older else None
        if days and days // 7 >= 1:
            return {"kind": "best_since", "weeks": days // 7}
    return {"kind": "in_line" if last[0] >= last[1] * 0.98 else "lighter", "weeks": None}


def subtitle(records: int, delta_pct: float | None, partial: bool, duration, last_duration) -> str:
    parts = ["Aucun record" if records == 0 else f"{records} record{'s' if records > 1 else ''}"]
    if delta_pct is not None:
        r = round(delta_pct)
        txt = "volume identique" if r == 0 else f"volume {'+' if r > 0 else '−'}{abs(r)} %"
        parts.append(txt + (" à exercices égaux" if partial else ""))
    if duration is not None and last_duration is not None:
        parts.append(f"{int(duration)} min vs {int(last_duration)} min")
    return " · ".join(parts)


def build(*, date: str, session_name: str, display_name: str, sessions: list[dict],
          logs: list[dict], tracking: dict, schemes: dict, histories: dict,
          past_sessions: list[dict], past_logs: dict) -> dict:
    """Pur (aucune I/O). `sessions` = lignes workout_sessions retenues ; `logs` = [{exercise_name,
    weight, reps, sets_json, is_bonus}] ; `past_sessions` = séances passées du même nom, plus récente
    d'abord ; `past_logs` = {session_id: [{exercise, weight, reps, sets}]}."""
    order, merged, today_counts = [], {}, {}      # today_counts : (exercice, variante) → séries
    for log in logs:
        name = log["exercise_name"]
        if name not in merged:
            order.append(name)
            merged[name] = {"sets": [], "raw": 0, "bonus": False, "variants": {}, "default": None, "groups": {}}
        kind = tracking.get(name, "reps")
        # Lot 2 : une ligne par exercice (l'app l'identifie par son nom), séries réunies pour
        # l'affichage et le volume ; comparaisons sur une seule variante (voir plus bas).
        v, counts = log_variant(date, log.get("weight_type"), log.get("catalogue_weight_type"))
        merged[name]["default"] = log.get("catalogue_weight_type")
        if counts:
            merged[name]["variants"].setdefault(v, []).extend(parse_sets(log, kind))
        merged[name]["sets"] += parse_sets(log, kind)
        merged[name]["raw"] += len(log.get("sets_json") or [])
        # Affichage : séries regroupées par équipement du log. Ancien log sans équipement → None (rien affirmé).
        wt = log.get("weight_type")
        label = EQUIPMENT_LABELS.get(wt, wt) if wt else (
            "Équipement inconnu" if date >= VARIANT_RULE_START else None)
        merged[name]["groups"].setdefault(label, []).extend(parse_sets(log, kind))
        if counts:
            n = len(parse_sets(log, kind)) or len(log.get("sets_json") or [])
            today_counts[name, v] = today_counts.get((name, v), 0) + n
        merged[name]["bonus"] |= bool(log.get("is_bonus"))
    def _variant(m: dict) -> str | None:
        """Variante comparée : celle du catalogue si elle a des séries qui comptent, sinon la première."""
        if m["default"] in m["variants"]:
            return m["default"]
        return next(iter(m["variants"]), None)

    lines = []
    for n in order:
        m = merged[n]
        v = _variant(m)
        lines.append(exercise_line(n, tracking.get(n, "reps"), m["bonus"], m["sets"], m["raw"],
                                   histories.get(n) or [], date, schemes.get(n), v, m["variants"].get(v)))
        lines[-1]["equipment_groups"] = [{"equipment": e, "sets": s} for e, s in m["groups"].items()]
        lines[-1]["compared_equipment"] = EQUIPMENT_LABELS.get(v, v)

    # Volume total affiché : toutes les séries. Volume comparé : par équipement, séries qui comptent.
    total_volumes = [_volume(l["sets"]) for l in lines if l["tracking"] == "reps" and l["sets"]]
    today_volumes = {(n, v): _volume(sets) for n in order if tracking.get(n, "reps") == "reps"
                     for v, sets in merged[n]["variants"].items() if sets}
    loaded_sets = [s for l in lines if l["tracking"] == "reps" for s in l["sets"]]
    durations = [float(s["duration_min"]) for s in sessions if s.get("duration_min")]
    duration = sum(durations) if durations else None
    rpe = sessions[0].get("rpe") if len(sessions) == 1 else None
    records = [l["record"] for l in lines if l["record"]]
    effort = _effort(loaded_sets, rpe)

    past = []
    for s in past_sessions:
        p = _past_session(past_logs.get(s["id"]) or [], tracking, str(s["date"]))
        if p["sets"]:
            past.append({**p, "date": s["date"], "duration_min": s.get("duration_min"), "rpe": s.get("rpe")})
    last = past[0] if past else None
    pair = _common(today_volumes, last["volumes"]) if last else None
    delta = (pair[0] - pair[1]) / pair[1] * 100 if pair and pair[1] > 0 else None

    comparison = None
    if last:
        rows = []
        if pair:
            rows.append({"kind": "volume", "previous": pair[1], "today": pair[0]})
        today_counts = {k: n for k, n in today_counts.items() if n}
        common = set(today_counts) & set(last["set_counts"])
        if common:
            rows.append({"kind": "sets", "previous": sum(last["set_counts"][n] for n in common),
                         "today": sum(today_counts[n] for n in common)})
        if duration is not None and last["duration_min"] is not None:
            rows.append({"kind": "duration", "previous": float(last["duration_min"]), "today": duration})
        prev_effort = _effort(last["sets"], last["rpe"])
        if effort and prev_effort and effort["kind"] == prev_effort["kind"]:
            rows.append({"kind": "effort", "previous": prev_effort["value"], "today": effort["value"],
                         "effort_kind": effort["kind"]})
        comparison = {"previous_date": last["date"], "rows": rows,
                      "volume_on_common_exercises": bool(pair and pair[2]),
                      "sets_on_common_exercises": bool(common) and (len(common) != len(today_counts)
                                                                    or len(common) != len(last["set_counts"]))}

    v = verdict(today_volumes, past, len(records), date) if total_volumes else None
    if v:
        w = v["weeks"] or 0
        v["title"] = VERDICT_TITLES[v["kind"]].format(name=display_name, weeks=w, s="s" if w > 1 else "")
        v["subtitle"] = subtitle(len(records), delta, bool(pair and pair[2]), duration,
                                 last["duration_min"] if last else None)
    return {
        "date": date, "session_name": display_name,
        "volume": sum(total_volumes) if total_volumes else None,
        "volume_delta_pct": delta, "volume_delta_on_common_exercises": bool(pair and pair[2]),
        "duration_min": duration, "rpe": rpe,
        "set_count": sum(l["set_count"] for l in lines),
        "exercise_count": len(lines), "bonus_count": sum(1 for l in lines if l["is_bonus"]),
        "effort": effort, "records": records, "exercises": lines,
        "comparison": comparison, "verdict": v,
    }
