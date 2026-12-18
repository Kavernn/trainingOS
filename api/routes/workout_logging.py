from flask import Blueprint, jsonify, request
from datetime import datetime
import logging
import re
from utils import _now_mtl

logger = logging.getLogger("trainingos")
workout_bp = Blueprint("workout", __name__)



def _pr_confidence(baseline_count: int) -> str:
    if baseline_count < 3:  return "new"
    if baseline_count < 6:  return "low"
    if baseline_count < 12: return "medium"
    return "high"


def _rebuild_sets_json(old_sets: list | None, new_weight: float, new_reps_str: str,
                       tracking_type: str = "reps") -> list | None:
    """Reconstruit sets_json depuis (weight, reps CSV). new_weight appliqué à tous les sets;
    reps depuis parse_reps; rir/rpe préservés depuis old_sets à l'index correspondant.
    Pour tracking_type='carry': reps = distances en mètres (hack CSV) → dérive distance_m
    depuis reps_list[i] (source vérité à l'edit, pas préservation aveugle de old).
    Retourne None si reps_str vide/invalide (le caller décide du fallback)."""
    from progression import parse_reps
    try:
        reps_list = parse_reps(new_reps_str)
    except Exception:
        return None
    if not reps_list:
        return None
    old = old_sets or []
    rebuilt = []
    for i, r in enumerate(reps_list):
        entry = {"weight": float(new_weight), "reps": r}
        if tracking_type == "carry":
            try:
                entry["distance_m"] = int(r)
            except (TypeError, ValueError):
                pass
        if i < len(old) and isinstance(old[i], dict):
            for k in ("rir", "rpe", "intensity", "left", "right"):
                if old[i].get(k) is not None:
                    entry[k] = old[i][k]
        rebuilt.append(entry)
    return rebuilt


@workout_bp.route("/api/log", methods=["POST"])
def api_log():
    try:
        from weights import load_weights
        from progression import (estimate_1rm, progression_status, parse_reps,
                                  suggest_next_weight)
        from goals import check_goals_achieved
        from deload import get_cached_fatigue_score
        from volume import calc_set_volume, calc_exercise_volume
        from utils import _today_mtl
        import db as _db

        data     = request.get_json(silent=True) or {}
        occurrence_key = data.get("occurrence_key", "")
        if not isinstance(occurrence_key, str) or len(occurrence_key.encode("utf-8")) > 160:
            return jsonify({"error": "Invalid occurrence_key"}), 400
        exercise = data.get("exercise")
        weight   = float(data.get("weight", 0))
        reps_str = data.get("reps", "")
        rpe_raw  = data.get("rpe")
        rpe      = float(rpe_raw) if rpe_raw is not None else None

        force          = bool(data.get("force", False))
        is_second      = bool(data.get("is_second", False))
        is_bonus       = bool(data.get("is_bonus", False))
        session_date   = data.get("session_date") or data.get("date")
        session_type   = (data.get("session_type") or "").strip().lower()
        session_name   = data.get("session_name")
        equipment_type = data.get("equipment_type", "")
        pain_zone      = data.get("pain_zone", "")
        notes          = data.get("notes", "") or ""

        if not exercise or not reps_str:
            return jsonify({"error": "Données manquantes"}), 400

        weights   = load_weights([exercise], limit_per=10)

        existing_history = weights.get(exercise, {}).get("history", [])
        if not force and not is_second and not is_bonus and existing_history and existing_history[0]["date"] == _today_mtl():
            return jsonify({
                "error":      "already_logged",
                "new_weight": weights[exercise].get("current_weight", 0),
                "1rm":        existing_history[0].get("1rm", 0),
            }), 409

        _is_force_overwrite = (force and bool(existing_history)
                               and existing_history[0].get("date") == _today_mtl())
        if _is_force_overwrite:
            weights[exercise]["history"].pop(0)

        sets_data = data.get("sets", [])

        # Défense Crime 4 (post-Diff 6) : refuse un is_second=true avec sets vides
        # sur un exo déjà loggé matin AUJOURD'HUI avec sets_json rempli. Post-Diff 6
        # aucun chemin iOS légitime n'envoie ce combo (restore matin skip en soir/bonus,
        # fillFromLastSession restitue les sets bruts). La ceinture protège contre
        # régression future ou vieux build. Une row morning polluée (sets_json=[])
        # ne déclenche PAS le 409 : on ne défend que les vraies données.
        if is_second and not sets_data:
            _today_for_check = session_date or _today_mtl()
            morning_sets = _db.get_exercise_log_sets_json(_today_for_check, "morning", exercise)
            if morning_sets and len(morning_sets) > 0:
                logger.info(
                    "api/log refuse morning_log_exists: is_second=true sets vides, exo=%s a %d sets matin",
                    exercise, len(morning_sets),
                )
                return jsonify({"error": "morning_log_exists"}), 409

        if sets_data:
            first_weights = [float(s["weight"]) for s in sets_data
                             if s.get("weight") and float(s["weight"]) > 0]
            if first_weights:
                weight = round(first_weights[0], 1)

        _exo_row = _db.get_exercise_by_name(exercise) or {}
        _tracking_type = _exo_row.get("tracking_type") or "reps"
        _is_mobility = _tracking_type == "mobility"

        reps_list = parse_reps(reps_str)
        reps      = ",".join(map(str, reps_list))
        # Prescription réelle (C2) : scheme de la séance du programme actif, sinon default_scheme.
        _scheme = None
        if session_name:
            from deload import active_program_session_schemes
            _scheme = ((active_program_session_schemes() or {}).get(session_name) or {}).get(exercise)
        _scheme = _scheme or _exo_row.get("default_scheme")
        status    = progression_status(reps, _scheme)
        rpe_sent  = rpe
        if rpe is None and not _is_mobility:
            last_entry = weights.get(exercise, {}).get("history", [{}])[0] if weights.get(exercise, {}).get("history") else {}
            rpe = last_entry.get("rpe")
            if rpe is not None:
                rpe = float(rpe)
        avg_rir = None
        if sets_data:
            rir_vals = [float(s["rir"]) for s in sets_data if s.get("rir") is not None]
            if rir_vals:
                avg_rir = round(sum(rir_vals) / len(rir_vals), 1)

        fatigue_score = get_cached_fatigue_score()
        if _is_mobility:
            # Binary completion uses the established zero-load sentinel, not a
            # strength performance. Never inherit historical effort or progress load.
            rpe = None
            new_w, action = weight, "maintain"
        else:
            # Variante du log (lot 2) : une seule, sinon (carte à deux équipements ou sans
            # équipement) aucune régression n'est jugée.
            from progression import split_by_equipment as _split
            _wts = {wt for wt, _ in _split(sets_data, equipment_type)}
            new_w, action = suggest_next_weight(
                exercise, weight, reps, rpe, scheme=_scheme,
                history=existing_history, avg_rir=avg_rir,
                fatigue_score=fatigue_score,
                variant=next(iter(_wts)) if len(_wts) == 1 else None,
            )
        increase  = action == "increase"
        onerm     = 0.0 if _is_mobility else (estimate_1rm(weight, reps) or 0.0)

        # Compare vs all-time PR from table (state before this write)
        _pr_row = None
        try:
            _pr_row = next((p for p in _db.get_exercise_prs() if p["exercise_name"] == exercise), None)
        except Exception:
            pass
        _all_time_1rm   = float((_pr_row or {}).get("pr_e1rm_lbs") or 0)
        _baseline_count = int((_pr_row or {}).get("baseline_count") or 0)
        is_pr = bool(onerm > 0 and (_all_time_1rm <= 0 or onerm >= _all_time_1rm * 0.999))

        # Lookup tracking_type de l'exo — source unique DB (le payload iOS ne
        # l'envoie pas). Les exos time (planks, Copenhagen, Deadhang, 90/90,
        # Wall Sit...) ont "reps" qui contient des secondes, pas des reps.
        # Sans ce check, l'injection bodyweight L150 fait 181.5 × 30s = 5445
        # par set → volume core gonflé (bug diagnostiqué 2026-08-02, audit
        # 227K → attendu ~13K après fix + backfill).
        # Seule 'reps' calcule un volume tonnage (charge × reps). Les 6 autres modalités
        # (time/carry/plyo/cardio/interval/protocol) SKIPPENT le tonnage — set_volume=0.
        # Chaque modalité aura SA métrique au chantier 4 ; aucune métrique commune ici.
        # COUPLAGE : ce '!= reps' est sûr grâce au CHECK exercises_tracking_type_check (087a)
        # qui garantit tracking_type ∈ {7 valeurs}. Si le CHECK saute, un exo mal typé
        # cesserait silencieusement de compter son volume. Ne pas découpler.
        _skip_tonnage = (_tracking_type != "reps")

        if _skip_tonnage:
            # Skip du tonnage : set_volume forcé à 0 pour toute modalité non-reps.
            # Aucune métrique de substitution ici (chantier 4).
            if sets_data:
                for s in sets_data:
                    s["total_weight"] = float(s.get("weight", 0) or 0)
                    s["set_volume"] = 0.0
            exercise_volume = 0.0
        else:
            if equipment_type == "bodyweight" and weight == 0:
                bw_logs = _db.get_body_weight_logs(limit=1)
                volume_weight = float(bw_logs[0]["weight"]) if bw_logs and bw_logs[0].get("weight") else 0.0
            else:
                volume_weight = weight

            if sets_data:
                for s in sets_data:
                    sw = float(s.get("weight", 0) or 0)
                    sv_weight = volume_weight if (equipment_type == "bodyweight" and sw == 0) else sw
                    s["total_weight"] = sw
                    s["set_volume"] = calc_set_volume(sv_weight, s.get("reps", 0))
                exercise_volume = round(sum(s.get("set_volume", 0.0) for s in sets_data), 2)
            else:
                exercise_volume = calc_exercise_volume(volume_weight, reps)

        # Carry : somme des distances par-série → colonne top-level exercise_logs.distance_m
        # (agrégat stats chantier 4). Détail par-série reste dans sets_json.
        _total_distance_m = (
            sum(int(s.get("distance_m") or 0) for s in sets_data)
            if (_tracking_type == "carry" and sets_data) else None
        )
        # Protocol : log = fait par définition → colonne top-level True. Source vérité unique
        # (aucune redondance sets_json — jamais lu). Annuler = supprimer la ligne (chantier delete).
        _protocol_completed = True if _tracking_type == "protocol" else None

        action_notes = {"increase": f"+{new_w - weight:.1f}", "maintain": "stagné", "decrease": f"{new_w - weight:.1f}"}
        history_entry = {
            "date":            _today_mtl(),
            "weight":          round(weight, 1),
            "reps":            reps,
            "note":            action_notes.get(action, "stagné"),
            "1rm":             onerm,
            "exercise_volume": exercise_volume,
        }
        if rpe is not None:
            history_entry["rpe"] = rpe
        if sets_data:
            history_entry["sets"] = sets_data
        if pain_zone:
            history_entry["pain_zone"] = pain_zone

        if exercise not in weights:
            weights[exercise] = {"history": []}

        weights[exercise].setdefault("history", []).insert(0, history_entry)
        weights[exercise]["history"] = weights[exercise]["history"][:20]
        # Référence = équipement du catalogue seulement (lot 3.1) : un log fait sur un autre
        # équipement, ou sans équipement connu, ne la touche jamais.
        from progression import split_by_equipment, canonical_load_type
        _default_wt = canonical_load_type(_exo_row.get("weight_type"))
        _cards = dict(split_by_equipment(sets_data, equipment_type))
        _ref_w = None
        if not _is_mobility and _default_wt in _cards and not (equipment_type == "bodyweight" and weight == 0):
            if len(_cards) == 1:
                _ref_w = round(new_w, 1)
            else:                                     # carte mixte : charge de CET équipement, sans progression
                _ref_w = next((round(float(x["weight"]), 1) for x in _cards[_default_wt]
                               if float(x.get("weight") or 0) > 0), None)
        if _ref_w is not None:
            weights[exercise]["current_weight"] = _ref_w
        weights[exercise]["last_reps"] = reps
        weights[exercise]["last_logged"]    = _now_mtl().strftime("%Y-%m-%d %H:%M")

        today = session_date or _today_mtl()
        is_evening = is_second or session_type == "evening"
        is_bonus_session = is_bonus or session_type == "bonus"
        if is_bonus_session:
            stub = _db.get_or_create_workout_session_bonus(today)
        elif is_evening:
            stub = _db.get_or_create_workout_session_second(today)
        else:
            stub = _db.get_or_create_workout_session(today)

        sid = (stub or {}).get("id")
        if sid:
            # RPE non envoyé : un log déjà en base garde SON RPE (reprise « Finir la séance ») ; celui de
            # la séance précédente ne sert qu'à un nouveau log.
            _slot = "bonus" if is_bonus_session else ("evening" if is_evening else "morning")
            if rpe_sent is None and _db.get_exercise_log_sets_json(today, _slot, exercise) is not None:
                rpe = None
            # Une ligne par équipement (migration 129) : l'équipement de chaque série vient de
            # l'app (changement en cours de séance), jamais du catalogue.
            from db_sessions import VariantKeyPending, AmbiguousVariant
            groups = split_by_equipment(sets_data, equipment_type)
            # Envoi SANS équipement (Watch, ancienne file hors ligne, valeur inconnue) : ni la carte
            # ni une série n'en donne un. Un null explicite par série (ligne sans équipement relue
            # par l'app) EST un choix de variante, il ne passe pas ici.
            _no_equipment = (all(wt is None for wt, _ in groups)
                             and not any("weight_type" in x and x.get("weight_type") in (None, "")
                                         for x in sets_data))
            variants = []
            for wt, g_sets in groups:
                if len(groups) == 1:
                    g_weight, g_reps, g_dist = round(weight, 1), reps, _total_distance_m
                else:
                    g_w = [float(x["weight"]) for x in g_sets if x.get("weight") and float(x["weight"]) > 0]
                    g_weight = round(g_w[0], 1) if g_w else 0.0
                    g_reps = ",".join(str(x.get("reps", "")) for x in g_sets)
                    g_dist = (sum(int(x.get("distance_m") or 0) for x in g_sets)
                              if _tracking_type == "carry" else None)
                variants.append({"weight_type": wt, "bar_weight": data.get("bar_weight"),
                                 "weight": g_weight, "reps": g_reps,
                                 "sets_json": g_sets or None, "distance_m": g_dist})
            try:
                ok = _db.upsert_exercise_log_direct(
                    sid, exercise, round(weight, 1), reps,
                    occurrence_key=occurrence_key,
                    sets_json=sets_data or None,
                    rpe=rpe,
                    pain_zone=pain_zone or None,
                    notes=notes or None,
                    distance_m=_total_distance_m,
                    protocol_completed=_protocol_completed,
                    variants=variants,
                    # Carte entière envoyée (drapeau de l'app) : les autres variantes de la carte
                    # deviennent orphelines. Envoi vide ou partiel : rien n'est supprimé.
                    card_complete=(bool(data.get("card_complete")) and bool(sets_data)
                                   and not _no_equipment),
                    # Variantes que la carte a chargées : seules celles-là peuvent devenir orphelines.
                    card_variants=({canonical_load_type(v) for v in data["card_variants"]}
                                   if isinstance(data.get("card_variants"), list) else None),
                    keep_existing=_no_equipment,
                )
            except AmbiguousVariant:
                logger.warning("api/log %s : envoi sans équipement, plusieurs variantes — refusé", exercise)
                return jsonify({"error": "variant_ambiguous",
                                "message": "Cet exercice a plusieurs équipements dans cette séance : "
                                           "un envoi sans équipement ne peut pas choisir. Rien n'a été écrit."}), 409
            except VariantKeyPending:
                logger.error("api/log %s : 2e variante refusée, migration 129b non exécutée", exercise)
                return jsonify({"error": "variant_key_pending",
                                "message": "Deux équipements dans cet exercice : enregistrement refusé tant que "
                                           "la migration 129b n'est pas exécutée. Rien n'a été écrit, "
                                           "les séries restent sur l'appareil."}), 503
            if not ok:
                return jsonify({"error": "Échec de l'enregistrement en base"}), 500
            try:
                if _is_force_overwrite and not _is_mobility:
                    _db.recompute_exercise_pr(exercise)
                elif onerm > 0:
                    _db.upsert_exercise_pr(exercise, onerm, weight, reps, today)
            except Exception as _pr_exc:
                logger.warning("PR update skipped for %s: %s", exercise, _pr_exc)
            if session_name:
                if is_bonus_session:
                    _db.update_workout_session_by_type(today, "bonus", {"session_name": session_name})
                elif is_evening:
                    _db.update_workout_session_by_type(today, "evening", {"session_name": session_name})
                else:
                    _db.update_workout_session_by_type(today, "morning", {"session_name": session_name})
        if _ref_w is not None:
            _db.update_exercise_current_weight(exercise, _ref_w)
        achieved = check_goals_achieved(weights)

        return jsonify({
            "success":         True,
            "status":          status,
            "increase":        increase,
            "new_weight":      new_w,
            "1rm":             onerm,
            "is_pr":           is_pr,
            "baseline_count":  _baseline_count,
            "confidence":      _pr_confidence(_baseline_count),
            "achieved":        achieved,
        })
    except Exception as e:
        logger.error("api/log error: %s", e, exc_info=True)
        return jsonify({"error": "Erreur interne lors de l'enregistrement"}), 500


@workout_bp.route("/api/session/edit", methods=["POST"])
def api_session_edit():
    """Edit an existing session : RPE, comment, et/ou individual exercise
    weight/reps.

    Fail-closed : toute pré-condition manquante bloque l'écriture AVANT la
    moindre mutation (404 séance absente, 422 exercice introuvable). Chaque
    écriture upsert vérifie son retour → 500 explicite si False.
    Succès = toutes les écritures atomiques ont acquitté `True`.
    """
    try:
        data = request.get_json(silent=True) or {}
        date = data.get("date")
        if not date:
            return jsonify({"error": "date manquante"}), 400

        import db as _db
        session_type   = data.get("session_type", "morning")
        exercise_edits = data.get("exercises", []) or []
        has_meta_patch = ("rpe" in data) or ("comment" in data)

        # 1. VALIDATION — la séance doit exister (sinon rien à patcher).
        if not _db.get_workout_session_by_type(date, session_type):
            return jsonify({
                "error":   "session_absente",
                "message": f"Aucune séance {session_type} le {date}",
            }), 404

        # 2. VALIDATION — chaque exercice doit se résoudre, pas de création
        #    implicite (strict lookup via get_exercise_id).
        resolved: list[dict] = []
        for edit in exercise_edits:
            ex_name = (edit.get("exercise") or "").strip()
            if not ex_name:
                return jsonify({
                    "error":   "exercise_missing_name",
                    "message": "Entrée exercice sans champ 'exercise'",
                }), 422
            if not _db.get_exercise_id(ex_name):
                return jsonify({
                    "error":   "exercise_unknown",
                    "message": f"Exercice '{ex_name}' introuvable",
                    "exercise": ex_name,
                }), 422
            if edit.get("weight") is None and edit.get("reps") is None:
                return jsonify({
                    "error":   "exercise_empty_edit",
                    "message": f"weight ou reps requis pour '{ex_name}'",
                    "exercise": ex_name,
                }), 422
            item = {"name": ex_name, "weight": edit.get("weight"), "reps": edit.get("reps")}
            # Plusieurs équipements dans la séance (migration 129) : `weight_type` choisit la ligne
            # éditée. La ligne garde toujours son propre équipement (même NULL).
            if "weight_type" in edit:
                from progression import canonical_load_type
                item["weight_type"] = canonical_load_type(edit["weight_type"])
            resolved.append(item)

        # 3. ÉCRITURE — meta session (rpe/comment).
        if has_meta_patch:
            supabase_patch = {}
            if "rpe" in data:
                supabase_patch["rpe"] = data["rpe"]
            if "comment" in data:
                supabase_patch["comment"] = data["comment"]
            if not _db.update_workout_session_by_type(date, session_type, supabase_patch):
                return jsonify({
                    "error":   "session_update_failed",
                    "message": f"Échec PATCH session {date}/{session_type}",
                }), 500

        # 4. ÉCRITURE — exercises (sets_json cohérent avec tracking_type).
        for item in resolved:
            ex_name = item["name"]
            entry_weight = float(item["weight"]) if item["weight"] is not None else None
            entry_reps   = str(item["reps"]) if item["reps"] is not None else None
            _exo_row = _db.get_exercise_by_name(ex_name) or {}
            _tt = _exo_row.get("tracking_type") or "reps"
            _sel = {"weight_type": item["weight_type"]} if "weight_type" in item else {}
            old_sets = _db.get_exercise_log_sets_json(date, session_type, ex_name, **_sel)
            rebuilt  = _rebuild_sets_json(old_sets, entry_weight, entry_reps, tracking_type=_tt)
            final_sets = rebuilt if rebuilt is not None else (old_sets if old_sets is not None else [])
            # Carry : re-somme depuis final_sets (distance_m dérivé du reps CSV
            # édité via _rebuild_sets_json). Cohérence sets_json ↔ colonne top-level.
            _edit_distance_m = (
                sum(int(s.get("distance_m") or 0) for s in final_sets)
                if (_tt == "carry" and final_sets) else None
            )
            # Protocol : log = fait par définition → True constant à l'edit aussi.
            _edit_protocol_completed = True if _tt == "protocol" else None
            from db_sessions import AmbiguousVariant
            try:
                _saved = _db.upsert_exercise_log_by_type(
                    date, session_type, ex_name,
                    entry_weight, entry_reps,
                    sets_json=final_sets,
                    distance_m=_edit_distance_m,
                    protocol_completed=_edit_protocol_completed,
                    **_sel,
                )
            except AmbiguousVariant:
                return jsonify({
                    "error":   "variant_ambiguous",
                    "message": f"'{ex_name}' a plusieurs équipements dans cette séance : indique weight_type",
                    "exercise": ex_name,
                }), 409
            if not _saved:
                return jsonify({
                    "error":   "exercise_log_upsert_failed",
                    "message": f"Échec upsert exercise_log pour '{ex_name}'",
                    "exercise": ex_name,
                }), 500
            try:
                _db.recompute_exercise_pr(ex_name)
            except Exception as _pr_exc:
                logger.warning("PR recompute skipped for %s: %s", ex_name, _pr_exc)

        return jsonify({"success": True})
    except Exception:
        raise


@workout_bp.route("/api/session/delete", methods=["POST"])
def api_session_delete():
    """Delete a single session (by date + session_type) + its exercise logs.

    Résolution unique par (date, session_type) via session_id — jamais de
    repli sur morning. Toute valeur session_type hors {morning, evening, bonus}
    est rejetée explicitement avec 400 (pas de silent default).

    N'exécute AUCUN recalcul vestigial de weights.history après delete : le
    bloc load_weights + bulk_upsert_exercise_logs qui existait précédemment
    lit exercise_logs POST-delete (les logs supprimés sont déjà absents) et
    réécrit la plus récente entrée restante — c'est un no-op coûteux (3
    queries), supprimé pour clarté et perf.
    """
    try:
        data = request.get_json(silent=True) or {}
        date = data.get("date")
        if not date:
            return jsonify({"error": "date manquante"}), 400

        session_type = data.get("session_type", "morning")
        if session_type not in {"morning", "evening", "bonus"}:
            return jsonify({"error": f"session_type invalide: {session_type}"}), 400

        import db as _db
        session = _db.get_workout_session_by_type(date, session_type)
        if not session:
            return jsonify({"error": f"aucune séance {session_type} pour {date}"}), 404

        _db.delete_exercise_logs_for_session(session["id"])
        _db.delete_workout_session_by_type(date, session_type)

        return jsonify({"success": True})
    except Exception:
        raise


@workout_bp.route("/api/update_session", methods=["POST"])
def api_update_session():
    """Patch session metadata and optionally add/update/delete exercise logs."""
    try:
        data = request.get_json() or {}
        date = data.get("date")
        if not date:
            return jsonify({"error": "date required"}), 400
        session_type = data.get("session_type", "morning")
        patch = {}
        if "rpe" in data:     patch["rpe"] = data["rpe"]
        if "comment" in data: patch["comment"] = data["comment"]
        import db as _db
        exercises = data.get("exercises") or []
        ex_errors = []

        if exercises:
            patches = []
            for ex_patch in exercises:
                ex_name = (ex_patch.get("exercise") or "").strip()
                if not ex_name:
                    ex_errors.append("exercise missing")
                    continue
                action = (ex_patch.get("action") or "update").lower()
                if action != "delete" and ("weight" not in ex_patch or "reps" not in ex_patch):
                    ex_errors.append(f"{ex_name}: weight/reps required for {action}")
                    continue
                patches.append({
                    "exercise_name": ex_name,
                    "action": action,
                    "weight": ex_patch.get("weight"),
                    "reps": ex_patch.get("reps"),
                    "sets_json": ex_patch.get("sets"),
                    "distance_m": ex_patch.get("distance_m"),   # None hors carry (gate côté bulk_apply)
                    "protocol_completed": ex_patch.get("protocol_completed"),  # gate protocol côté bulk_apply
                    **({"weight_type": ex_patch["weight_type"]} if "weight_type" in ex_patch else {}),
                })

            if patches:
                _, batch_errors = _db.bulk_apply_session_exercise_patches(date, session_type, patches)
                ex_errors.extend(batch_errors)

        if session_type == "bonus":
            ok = _db.update_workout_session_bonus(date, patch)
        else:
            ok = _db.update_workout_session(date, patch)
        if ex_errors:
            return jsonify({"success": False, "metadata_updated": ok, "exercise_errors": ex_errors}), 400
        return jsonify({"success": ok})
    except Exception:
        raise


@workout_bp.route("/api/log_session", methods=["POST"])
def api_log_session():
    try:
        from sessions import log_session, log_bonus_session, merge_session_parts
        from weights import load_weights
        from volume import _calc_session_volume_legacy
        from utils import _today_mtl
        import db as _db

        data           = request.get_json(silent=True) or {}
        today          = data.get("date") or _today_mtl()
        rpe            = data.get("rpe")
        comment        = data.get("comment", "")
        exos           = data.get("exos", [])
        exercise_logs  = data.get("exercise_logs", [])
        blocks         = data.get("blocks")
        second_session = data.get("second_session", False)
        bonus_session  = data.get("bonus_session", False)
        duration_min   = data.get("duration_min")
        energy_pre     = None   # énergie avant séance retirée (2026-12-01) : jamais écrite, colonne gardée (historique)
        session_name   = data.get("session_name")
        part_started_at = data.get("part_started_at")   # heure de début du chrono de la partie (reprise)

        # Garde-fou anti-chrono-oublié : rejet explicite > 300 min. Fail-loud, pas
        # de cap silencieux. offlinePost ne queue pas les 4xx (APIError propagée),
        # donc iOS doit afficher et laisser corriger la durée.
        if isinstance(duration_min, (int, float)) and duration_min > 300:
            return jsonify({
                "error":   "duration_min_implausible",
                "message": f"Durée séance implausible ({int(duration_min)} min). Vérifie et renvoie.",
            }), 400

        def _parse_exo_summary(raw: str):
            text = (raw or "").strip()
            if not text:
                return None
            m = re.match(r"^(?P<name>.+?)\s+(?P<weight>-?\d+(?:\.\d+)?)lbs\s+(?P<reps>.+)$", text)
            if not m:
                return None
            try:
                return (m.group("name").strip(), float(m.group("weight")), m.group("reps").strip())
            except Exception:
                return None

        # Règle unique matin / soir / bonus : durée = somme des parties (merge_session_parts).
        if bonus_session:
            existing = _db.get_workout_session_bonus(today)
        elif second_session:
            # A missing Evening row is valid, but creating a stub alone does
            # not acknowledge completion. Create first, then require the PATCH.
            evening_session = _db.get_or_create_workout_session_second(today)
            if not (evening_session or {}).get("id"):
                return jsonify({"error": "Impossible de créer la séance du soir"}), 500
            existing = evening_session
        else:
            existing = _db.get_workout_session(today)
        merged = merge_session_parts(existing, part_started_at, duration_min, rpe, comment)
        if merged is None:
            return jsonify({"success": True})       # première écriture conservée (log dans merge_session_parts)
        rpe, comment, duration_min = merged.get("rpe"), merged.get("comment"), merged.get("duration_min")
        if (existing or {}).get("completed"):
            energy_pre = session_name = None        # valeurs d'avant séance : première partie seulement

        weights   = load_weights()
        vol_stats = _calc_session_volume_legacy(exos, weights, today)

        session_patch = {
            "rpe":            rpe,
            "comment":        comment,
            "duration_min":   duration_min,
            "duration_parts": merged.get("duration_parts"),
            "energy_pre":     energy_pre,
            "session_name":   session_name,
        }
        session_patch = {k: v for k, v in session_patch.items() if v is not None}   # None = champ non écrit
        if bonus_session:
            # Même exigence que matin/soir : pas de success sans séance bonus écrite ET marquée terminée.
            # Renvoi identique (même part_started_at) : affectation, même résultat.
            try:
                log_bonus_session(today, rpe, comment, exos, duration_min, energy_pre,
                                  blocks=blocks, **vol_stats)
            except Exception as e:
                logger.error("log_session bonus %s : écriture refusée : %s", today, e)
                return jsonify({"error": "Impossible d'enregistrer la séance bonus"}), 500
            if not _db.complete_workout_session_bonus(today, patch=session_patch):
                return jsonify({"error": "Impossible de marquer la séance bonus comme terminée"}), 500
        elif second_session:
            # Volet H : log_second_session supprimé (vestige KV — écrivait
            # extra_sessions (colonne morte) et déclenchait save_sessions →
            # ~120 PATCH par fin de séance 2). Le vrai patch de la row evening
            # se fait ci-dessous via complete_workout_session_by_id, aucune
            # perte fonctionnelle.
            # Une seule clé : la ligne trouvée/créée (plus haut) est mise à jour par son id
            # (avant : recherche par is_second, mise à jour par session_type).
            updated = _db.complete_workout_session_by_id(evening_session["id"], session_patch)
            if not updated:
                return jsonify({"error": "Impossible de marquer la séance du soir comme terminée"}), 500
        else:
            log_session(today, rpe, comment, exos, duration_min, energy_pre,
                        blocks=blocks, **vol_stats, session_name=session_name)
            completed_ok = _db.complete_workout_session(today, patch=session_patch)
            if not completed_ok:
                _db.get_or_create_workout_session(today)
                completed_ok = _db.complete_workout_session(today, patch=session_patch)
            if not completed_ok:
                return jsonify({"error": "Impossible de marquer la séance comme terminée"}), 500

        sid = None
        if bonus_session:
            sid = (_db.get_or_create_workout_session_bonus(today) or {}).get("id")
        elif second_session:
            sid = evening_session["id"]
        else:
            sid = (_db.get_or_create_workout_session(today) or {}).get("id")

        # exercise_logs déjà écrits par le loop iOS via /api/log (par-exo).
        # Pas de ré-upsert bulk ici : le payload sans sets_json/rpe/notes réécrirait
        # les colonnes avec DEFAULT (sets_json→[]) et le weight avec la moyenne iOS.

        return jsonify({"success": True})
    except Exception:
        raise


@workout_bp.route("/api/create_bonus_session", methods=["POST"])
def api_create_bonus_session():
    """Créer (ou retourner l'existante) une séance bonus pour une date.

    Idempotent : rappel N fois safe. UNIQUE(date, session_type='bonus') est la
    garantie DB. session_name = "Bonus" (constante lisible, évite NULL qui
    casse des joins/affichages downstream).

    Body   : {"date": "YYYY-MM-DD"}  # optionnel, défaut = today MTL
    Retour : {"session": {...}, "created": bool}

    Limitation connue v1 (fallback smart_progression) : la 1re bonus jamais
    créée n'aura pas de suggestions à la 1re log — get_previous_session_by_*
    est scopé par session_type et il n'y a pas de bonus précédente à matcher.
    À partir de la 2e bonus, suggestions OK.
    """
    import db as _db
    from utils import _today_mtl

    data = request.get_json(silent=True) or {}
    date = data.get("date") or _today_mtl()

    existing = _db.get_workout_session_bonus(date)
    if existing:
        return jsonify({"session": existing, "created": False})

    session = _db.create_workout_session(
        date, session_type="bonus", session_name="Bonus"
    )
    return jsonify({"session": session, "created": True})
