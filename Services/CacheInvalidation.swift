import Foundation

// Single source of truth for cache invalidation rules.
// When a POST mutates data, call the matching case — never clear cache keys manually.
enum CacheInvalidation {

    // MARK: - Workout
    case exerciseLogged(isSecond: Bool, isBonus: Bool)
    case exerciseQueued           // log mis en file hors ligne : le récap mis en cache n'est plus à jour
    case sessionLogged(isSecond: Bool, isBonus: Bool)
    case sessionMutated           // delete / update / edit
    case hiitLogged
    case programmeMutated        // create / rename / delete / setActive / structure / schedule
    case inventaireMutated       // save / delete / classify exercise dans le catalogue
    case progressionApplied
    case deloadApplied

    // MARK: - Wellness
    case recoveryLogged
    case pssSubmitted

    // MARK: - Mental
    case moodLogged
    case journalLogged
    case breathworkLogged
    case meditationLogged
    case selfCareLogged
    case selfCareHabitsUpdated

    // MARK: - Profile
    case bodyWeightMutated
    case exerciseSaved
    case wearableSynced

    // MARK: - Ritual
    case ritualActioned           // morning / evening (today + streak)
    case ritualUpdated            // kill-demon / evening-full (today + streak + stats)
    case ritualItemActioned       // checklist item (today only)

    // MARK: - Sleep
    case sleepMutated

    // MARK: - Seasons
    case seasonMutated            // start / end (active + list)
    case seasonUpdated            // patch (list only)

    // MARK: - War Room
    case warRoomConfigUpdated
    case warRoomBattleLogged
    case warRoomTriggerLogged
    case warRoomArsenalMutated

    // MARK: - Other domains
    case oathUpdated
    case patternsPinMutated
    case plateauDismissed
    case nutritionLogged       // add / delete / edit (entries + dashboard + score)
    case cardioLogged
    case energyLogged
    case dashboardInvalidated
    case profileUpdated
    case lifeEventMutated      // Manuel : événement noté / supprimé (liste, ligne du temps, détails)        // name / age / height / goal / level / sex

    // MARK: - Keys

    // Brief contract: toute mutation qui modifie un signal lu par api/morning_brief.py
    // (LSS = HRV/sleep/RHR + PSS + RPE + nutrition, engagement_streak, profil, session du jour)
    // DOIT inclure "morning_brief" dans ses keys, sinon le verdict du brief reste stale.
    // Cases couvertes au 2026-11-15 : exerciseLogged, sessionLogged, sessionMutated,
    // deloadApplied, recoveryLogged, wearableSynced, pssSubmitted,
    // moodLogged, breathworkLogged, meditationLogged, ritualActioned, ritualUpdated,
    // nutritionLogged, profileUpdated.
    // (hiitLogged: log isolé hors sessions → ne nourrit pas le brief, ne pas ajouter.)
    var keys: [String] {
        switch self {
        case .exerciseLogged(let isSecond, let isBonus):
            var k = ["dashboard", "stats_data", "streak_data", "morning_brief", "one_rm_programming", "pain_journal"]
            if !isBonus { k.append(isSecond ? "seance_soir_data" : "seance_data") }
            return k
        case .sessionLogged(let isSecond, let isBonus):
            var k = ["dashboard", "historique_data", "stats_data", "streak_data", "morning_brief", "one_rm_programming"]
            if !isBonus { k.append(isSecond ? "seance_soir_data" : "seance_data") }
            return k
        case .sessionMutated:
            // Étape 3b — seance_data + seance_soir_data portent maintenant pushed_to_evening
            // (source unique post-SeanceSplitStore), doivent invalider après move/clear override.
            return ["historique_data", "dashboard", "seance_data", "seance_soir_data", "morning_brief"]
        case .exerciseQueued:
            return []
        case .hiitLogged:
            return ["dashboard", "hiit_data"]
        case .programmeMutated:
            return ["programme_data", "seance_data", "seance_soir_data",
                    "stats_data", "dashboard", "morning_brief"]
        case .inventaireMutated:
            return ["inventaire_data", "programme_data", "seance_data", "seance_soir_data"]
        case .progressionApplied:
            return ["seance_data", "seance_soir_data", "programme_data"]
        case .deloadApplied:
            return ["seance_data", "dashboard", "morning_brief"]
        case .recoveryLogged:
            return ["recovery_data", "hrv_analysis", "readiness", "health_today", "morning_brief"]
        case .pssSubmitted:
            return ["pss_history", "pss_check_due_full", "morning_brief"]
        case .moodLogged:
            return ["mood_history", "mood_check_due", "dashboard", "morning_brief"]
        case .journalLogged:
            return ["journal_entries"]
        case .breathworkLogged:
            return ["breathwork_history_30", "mental_health_summary_7",
                    "mental_health_summary_30", "morning_brief"]
        case .meditationLogged:
            // Lecteurs serveur de meditation_sessions exposés à iOS (preuve 0d) :
            // GET /api/spirit/meditation, morning_brief (get_spirit_metadata),
            // /api/patterns/daily (pattern_engine), /api/insights/correlations.
            return ["meditation_history", "morning_brief",
                    "patterns_daily", "insights_correlations"]
        case .selfCareLogged:
            return ["self_care_today", "self_care_streaks",
                    "mental_health_summary_7", "mental_health_summary_30"]
        case .selfCareHabitsUpdated:
            return ["self_care_habits", "self_care_today", "self_care_streaks"]
        case .bodyWeightMutated:
            return ["profil_data"]
        case .exerciseSaved:
            return ["seance_data", "seance_soir_data"]
        case .wearableSynced:
            return ["recovery_data", "cardio_data", "hrv_analysis",
                    "sleep_history", "sleep_today", "sleep_stats", "readiness", "health_today", "morning_brief"]
        case .ritualActioned:
            return ["ritual_today", "ritual_streak", "morning_brief"]
        case .ritualUpdated:
            return ["ritual_today", "ritual_streak", "ritual_stats", "morning_brief"]
        case .ritualItemActioned:
            return ["ritual_today"]
        case .sleepMutated:
            return ["sleep_history", "sleep_today", "sleep_stats"]
        case .seasonMutated:
            return ["season_active", "seasons_list"]
        case .seasonUpdated:
            return ["seasons_list"]
        case .warRoomConfigUpdated:
            return ["war_room_config"]
        case .warRoomBattleLogged:
            return ["war_room_summary", "war_room_battles", "war_room_today_status", "war_room_hq"]
        case .warRoomTriggerLogged:
            return ["war_room_triggers", "war_room_today_status", "war_room_patterns"]
        case .warRoomArsenalMutated:
            return ["war_room_arsenal"]
        case .oathUpdated:
            return ["oath_current", "oath_versions"]
        case .patternsPinMutated:
            return ["patterns_daily"]
        case .plateauDismissed:
            return ["plateau_alerts"]
        case .nutritionLogged:
            return ["nutrition_data", "dashboard", "readiness", "health_today", "morning_brief"]
        case .cardioLogged:
            return ["cardio_data", "cardio_metrics", "streak_data"]
        case .energyLogged:
            return ["energy_daily_today", "energy_history_7"]
        case .dashboardInvalidated:
            return ["dashboard"]
        case .profileUpdated:
            return ["profil_data", "dashboard", "readiness", "health_today", "morning_brief"]
        case .lifeEventMutated:
            return [APIService.manualCacheKey, APIService.lifeEventsCacheKey]
        }
    }

    var prefixesToClear: [String] {
        switch self {
        // session_recap_<date>_<slot> : toute reprise / tout log de séance rend le récap mis en cache périmé.
        case .exerciseLogged, .exerciseQueued, .sessionMutated: return ["session_recap"]
        case .pssSubmitted:   return ["life_stress_trend"]
        case .nutritionLogged: return ["life_stress_trend", "health_weekly"]
        case .wearableSynced: return ["energy_daily", "energy_history", "health_weekly"]
        case .recoveryLogged: return ["health_weekly"]
        case .cardioLogged:   return ["health_weekly"]
        case .bodyWeightMutated: return ["health_weekly"]
        // progression_suggestions_<date>_<sessionType>_<sessionName> — un nouveau
        // log change les suggestions ; une mutation de programme change la liste
        // de séances. exerciseLogged NON : les suggestions ciblent la prochaine
        // séance, pas la courante — pas de refresh en cours de log.
        case .sessionLogged:     return ["progression_suggestions", "health_weekly", "session_recap"]
        case .programmeMutated, .progressionApplied: return ["progression_suggestions"]
        case .lifeEventMutated: return [APIService.manualDetailCachePrefix]
        default: return []
        }
    }

    func invalidate() {
        keys.forEach { CacheService.shared.clear(for: $0) }
        prefixesToClear.forEach { CacheService.shared.clear(prefix: $0) }
    }

    /// Deduplicates keys across N cases before clearing — use when calling invalidate() in a loop.
    static func invalidateBatch(_ cases: [CacheInvalidation]) {
        var uniqueKeys = Set<String>()
        var uniquePrefixes = Set<String>()
        for c in cases {
            c.keys.forEach { uniqueKeys.insert($0) }
            c.prefixesToClear.forEach { uniquePrefixes.insert($0) }
        }
        uniqueKeys.forEach { CacheService.shared.clear(for: $0) }
        uniquePrefixes.forEach { CacheService.shared.clear(prefix: $0) }
    }
}
