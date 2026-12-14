import Foundation

// MARK: - Config

struct WarRoomConfig: Codable {
    var warStartDate: String?
    var substanceLabel: String
    var integrationPhoenix: Bool
    var integrationReadiness: Bool
    var integrationAiCoach: Bool

    enum CodingKeys: String, CodingKey {
        case warStartDate        = "war_start_date"
        case substanceLabel      = "substance_label"
        case integrationPhoenix  = "integration_phoenix"
        case integrationReadiness = "integration_readiness"
        case integrationAiCoach  = "integration_ai_coach"
    }
}

// MARK: - Battle

enum BattleStatus: String, Codable, CaseIterable {
    case victory, lost, active
}

struct WarRoomBattle: Codable, Identifiable {
    let id: String
    let date: String
    var status: BattleStatus
    var notes: String?
    let createdAt: String?
    var updatedAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, date, status, notes
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

// MARK: - Trigger

enum TriggerContext: String, Codable, CaseIterable {
    case stress, social, boredom, pain, celebration, exhaustion, custom

    var label: String {
        switch self {
        case .stress:       return "Stress"
        case .social:       return "Social"
        case .boredom:      return "Ennui"
        case .pain:         return "Douleur"
        case .celebration:  return "Célébration"
        case .exhaustion:   return "Fatigue"
        case .custom:       return "Autre"
        }
    }
}

struct WarRoomTrigger: Codable, Identifiable {
    let id: String
    let date: String
    let loggedAt: String?
    let context: TriggerContext
    let contextNote: String?
    let intensity: Int
    let yielded: Bool
    let heldWith: [String]?

    enum CodingKeys: String, CodingKey {
        case id, date, context, intensity, yielded
        case loggedAt    = "logged_at"
        case contextNote = "context_note"
        case heldWith    = "held_with"
    }
}

// MARK: - Arsenal

enum ArsenalCategory: String, Codable, CaseIterable {
    case call, physical, breath, mental, environment, other

    var label: String {
        switch self {
        case .call:        return "Appel"
        case .physical:    return "Physique"
        case .breath:      return "Respiration"
        case .mental:      return "Mental"
        case .environment: return "Environnement"
        case .other:       return "Autre"
        }
    }

    var icon: String {
        switch self {
        case .call:        return "phone.fill"
        case .physical:    return "figure.run"
        case .breath:      return "wind"
        case .mental:      return "brain.head.profile"
        case .environment: return "house.fill"
        case .other:       return "bolt.fill"
        }
    }
}

struct WarRoomArsenalItem: Codable, Identifiable {
    let id: String
    let label: String
    let category: ArsenalCategory
    var useCount: Int
    let sortOrder: Int
    /// « Physique · déployée 2 fois » (rédigé par le serveur).
    let subtitle: String?

    enum CodingKeys: String, CodingKey {
        case id, label, category, subtitle
        case useCount  = "use_count"
        case sortOrder = "sort_order"
    }
}

// MARK: - Summary

struct WarRoomSummary: Codable {
    let victoryStreak: Int
    let bestStreak: Int
    let totalVictories: Int
    let totalBattles: Int
    let todayStatus: BattleStatus?
    let warStartDate: String?
    let warDays: Int
    let winRate30d: Int?
    let winRate90d: Int?
    let winRateWeek: Int?

    enum CodingKeys: String, CodingKey {
        case victoryStreak  = "victory_streak"
        case bestStreak     = "best_streak"
        case totalVictories = "total_victories"
        case totalBattles   = "total_battles"
        case todayStatus    = "today_status"
        case warStartDate   = "war_start_date"
        case warDays        = "war_days"
        case winRate30d     = "win_rate_30d"
        case winRate90d     = "win_rate_90d"
        case winRateWeek    = "win_rate_week"
    }
}

// MARK: - Patterns

struct WarRoomInsight: Codable, Identifiable {
    let type: String
    let title: String
    let body: String
    let detail: String?
    var id: String { type }
}

struct WarRoomPatterns: Codable {
    let insights: [WarRoomInsight]
    let totalTriggers: Int
    let enoughData: Bool

    enum CodingKeys: String, CodingKey {
        case insights
        case totalTriggers = "total_triggers"
        case enoughData    = "enough_data"
    }
}

// MARK: - Today Status

struct WarRoomTodayStatus: Codable {
    let active: Bool
    let hasResult: Bool
    let hasTemptation: Bool
    let resultLoggedAt: String?
    let temptationLoggedAt: String?

    enum CodingKeys: String, CodingKey {
        case active
        case hasResult          = "has_result"
        case hasTemptation      = "has_temptation"
        case resultLoggedAt     = "result_logged_at"
        case temptationLoggedAt = "temptation_logged_at"
    }

    static let inactive = WarRoomTodayStatus(
        active: false, hasResult: false, hasTemptation: false,
        resultLoggedAt: nil, temptationLoggedAt: nil
    )
}

// MARK: - War Map

struct WarMapDay: Codable {
    let date: String
    let status: BattleStatus?
}

struct WarMapMonth: Codable, Identifiable {
    let month: String
    let days: [WarMapDay]
    var id: String { month }
}

// MARK: - QG (GET /api/war_room) — tout est calculé et rédigé par le serveur (api/war_room_hq.py)

struct WarRoomHQ: Decodable {
    struct Level: Decodable {
        let number: Int
        let name: String
        let victories: Int
        let fraction: Double
        let totalText: String
        let remainingText: String
        enum CodingKeys: String, CodingKey {
            case number, name, victories, fraction
            case totalText = "total_text", remainingText = "remaining_text"
        }
    }
    struct Step: Decodable, Identifiable {
        let number: Int
        let state: String          // earned | current | upcoming
        let title: String
        let stateText: String
        var id: Int { number }
        enum CodingKeys: String, CodingKey { case number, state, title; case stateText = "state_text" }
    }
    struct Today: Decodable {
        let date: String
        let dateText: String
        let status: String?        // victory | lost | active | nil
        let question: String
        let statusText: String?
        enum CodingKeys: String, CodingKey {
            case date, status, question
            case dateText = "date_text", statusText = "status_text"
        }
    }
    struct Day: Decodable, Identifiable {
        let date: String
        let letter: String
        let state: String          // victory | lost | empty | today | future
        let isToday: Bool
        var id: String { date }
        enum CodingKeys: String, CodingKey { case date, letter, state; case isToday = "is_today" }
    }
    struct Week: Decodable {
        let quest: Int
        let victories: Int
        let reached: Bool
        let questText: String
        let progressText: String
        let lastWeekText: String
        let days: [Day]
        enum CodingKeys: String, CodingKey {
            case quest, victories, reached, days
            case questText = "quest_text", progressText = "progress_text", lastWeekText = "last_week_text"
        }
    }
    struct WeekBar: Decodable, Identifiable {
        let monday: String
        let victories: Int
        let reached: Bool
        let current: Bool
        let label: String
        var id: String { monday }
    }
    struct Weeks: Decodable {
        let weeks: [WeekBar]
        let legend: String
        let trendText: String
        enum CodingKeys: String, CodingKey { case weeks, legend; case trendText = "trend_text" }
    }
    struct Month: Decodable {
        let title: String
        let victories: Int
        let victoriesLabel: String
        let previousTotal: Int
        let previousLabel: String
        let deltaText: String
        let deltaLabel: String
        enum CodingKeys: String, CodingKey {
            case title, victories
            case victoriesLabel = "victories_label", previousTotal = "previous_total"
            case previousLabel = "previous_label", deltaText = "delta_text", deltaLabel = "delta_label"
        }
    }
    struct Record: Decodable {
        let value: Int
        let label: String
        let detail: String
    }
    struct Records: Decodable {
        let bestWeek: Record
        let bestMonth: Record
        let longestDayStreak: Record
        let winningWeeksStreak: Record
        var all: [Record] { [bestWeek, bestMonth, longestDayStreak, winningWeeksStreak] }
        enum CodingKeys: String, CodingKey {
            case bestWeek = "best_week", bestMonth = "best_month"
            case longestDayStreak = "longest_day_streak", winningWeeksStreak = "winning_weeks_streak"
        }
    }
    struct BadgeItem: Decodable, Identifiable {
        let id: String
        let title: String
        let symbol: String?
        let earned: Bool
        let progressText: String
        enum CodingKeys: String, CodingKey { case id, title, symbol, earned; case progressText = "progress_text" }
    }
    struct Trophy: Decodable {
        let title: String
        let progressText: String
        enum CodingKeys: String, CodingKey { case title; case progressText = "progress_text" }
    }

    let level: Level
    let levels: [Step]
    let today: Today
    let week: Week
    let weeks: Weeks
    let month: Month
    let records: Records
    let badges: [BadgeItem]
    let badgesText: String
    let nextTrophy: Trophy?
    let footer: String
    enum CodingKeys: String, CodingKey {
        case level, levels, today, week, weeks, month, records, badges, footer
        case badgesText = "badges_text", nextTrophy = "next_trophy"
    }
}

/// Moment de victoire : renvoyé par POST /api/war_room/battle (victoire du jour).
struct WarRoomMoment: Decodable, Identifiable {
    struct Progress: Decodable {
        let title: String
        let valueText: String
        let fraction: Double
        enum CodingKeys: String, CodingKey { case title, fraction; case valueText = "value_text" }
    }
    struct Record: Decodable {
        let title: String
        let text: String
    }
    let title: String
    let rank: Int
    let rankText: String
    let quest: Progress
    let level: Progress
    let levelUpText: String?
    let record: Record?
    let button: String
    var id: Int { rank }
    enum CodingKeys: String, CodingKey {
        case title, rank, quest, level, record, button
        case rankText = "rank_text", levelUpText = "level_up_text"
    }
}
