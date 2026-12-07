import Foundation
import SwiftUI

// MARK: - Insights
struct InsightEntry: Codable, Identifiable {
    var id: String { type + title }
    let type: String    // "fatigue" | "stagnation" | "pr_near" | "consistency" | "milestone"
    let level: String   // "warning" | "info" | "success"
    let icon: String
    let title: String
    let message: String
}

// MARK: - Deload
enum DeloadPrescriptionKey: String, CodingKey { case value = "deload_prescription" }

struct DeloadReport: Codable {
    let deloadActif: Bool
    let stagnants: [String]
    let fatigueRpe: Bool
    let recommande: Bool
    let poidsDeload: [String: Double]
    let fatigueScore: Int
    let streakDays: Int
    let rpeAvg7j: Double?
    /// Séries de décharge {exercice: {séance: séries}} (deload_prescription[ex].sets_by_session).
    let deloadSetsBySession: [String: [String: Int]]

    /// Séries réduites de LA séance du jour, uniquement pendant une décharge ACTIVE.
    func activeDeloadSets(session: String) -> [String: Int] {
        guard deloadActif else { return [:] }
        return deloadSetsBySession.compactMapValues { $0[session] }
    }

    enum CodingKeys: String, CodingKey {
        case deloadActif  = "deload_actif"
        case stagnants
        case fatigueRpe   = "fatigue_rpe"
        case recommande
        case poidsDeload  = "poids_deload"
        case fatigueScore = "fatigue_score"
        case streakDays   = "streak_days"
        case rpeAvg7j     = "rpe_avg_7j"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deloadActif  = try c.decodeIfPresent(Bool.self,           forKey: .deloadActif)  ?? false
        // API may return either [String] or [{exercise: String, ...}] depending on cache age
        if let strings = try? c.decodeIfPresent([String].self, forKey: .stagnants) {
            stagnants = strings ?? []
        } else {
            struct StagnantDict: Decodable { let exercise: String }
            stagnants = (try? c.decodeIfPresent([StagnantDict].self, forKey: .stagnants))?.map(\.exercise) ?? []
        }
        fatigueRpe   = try c.decodeIfPresent(Bool.self,           forKey: .fatigueRpe)   ?? false
        recommande   = try c.decodeIfPresent(Bool.self,           forKey: .recommande)   ?? false
        poidsDeload  = try c.decodeIfPresent([String: Double].self, forKey: .poidsDeload) ?? [:]
        struct SessionSets: Decodable { let sets_deload: Int }
        struct Prescription: Decodable { let sets_by_session: [String: SessionSets]? }
        let prescriptions = (try? decoder.container(keyedBy: DeloadPrescriptionKey.self)
            .decode([String: Prescription].self, forKey: .value)) ?? [:]
        deloadSetsBySession = prescriptions.compactMapValues { $0.sets_by_session?.mapValues(\.sets_deload) }
        fatigueScore = try c.decodeIfPresent(Int.self,            forKey: .fatigueScore) ?? 0
        streakDays   = try c.decodeIfPresent(Int.self,            forKey: .streakDays)   ?? 0
        rpeAvg7j     = try c.decodeIfPresent(Double.self,         forKey: .rpeAvg7j)
    }

    /// 0 = OK, 1 = attention (score ≥ 65), 2 = critique (score ≥ 75 sur 7–30j)
    var fatigueLevel: Int {
        if fatigueScore >= 75 { return 2 }
        if fatigueScore >= 65 { return 1 }
        return 0
    }
}

// MARK: - Health Dashboard
struct DailyHealthSummary: Codable, Identifiable {
    var id: String { date }
    let date: String

    let steps: Int?
    let sleepDuration: Double?
    let sleepQuality: Double?
    let restingHeartRate: Double?
    let hrv: Double?
    let soreness: Double?
    let recoveryScore: Double?
    let heartRateAvg: Double?

    let bodyWeight: Double?
    let bodyFatPct: Double?
    let waistCm: Double?

    let distanceKm: Double?
    let activeMinutes: Double?
    let pace: String?
    let cardioType: String?
    let cardioCalories: Double?

    let trainingRpe: Double?
    let trainingDurationMin: Double?
    let trainingExercises: [String]?

    let calories: Double?
    let protein: Double?
    let carbs: Double?
    let fat: Double?
    let meals: Int?

    let dataSources: [String]?

    enum CodingKeys: String, CodingKey {
        case date, steps, soreness, pace, calories, protein, carbs, fat, meals, hrv
        case sleepDuration      = "sleep_duration"
        case sleepQuality       = "sleep_quality"
        case restingHeartRate   = "resting_heart_rate"
        case recoveryScore      = "recovery_score"
        case heartRateAvg       = "heart_rate_avg"
        case bodyWeight         = "body_weight"
        case bodyFatPct         = "body_fat_pct"
        case waistCm            = "waist_cm"
        case distanceKm         = "distance_km"
        case activeMinutes      = "active_minutes"
        case cardioType         = "cardio_type"
        case cardioCalories     = "cardio_calories"
        case trainingRpe        = "training_rpe"
        case trainingDurationMin = "training_duration_min"
        case trainingExercises  = "training_exercises"
        case dataSources        = "data_sources"
    }
}

// MARK: - ACWR
struct ACWRData: Codable {
    let ratio: Double
    let acuteLoad: Double
    let chronicLoad: Double
    // zone est non-optionnel : si le backend retourne zone:null, JSONDecoder throw
    // → acwr reste nil → la condition "if let a = acwr" ne s'exécute pas → safe.
    let zone: ACWRZone
    let trend: [ACWRWeek]
    let confidence: String  // "low" | "moderate" | "high"
    let daysOfData: Int

    enum CodingKeys: String, CodingKey {
        case ratio, zone, trend, confidence
        case acuteLoad   = "acute_load"
        case chronicLoad = "chronic_load"
        case daysOfData  = "days_of_data"
    }
}

struct ACWRZone: Codable {
    let code: String
    let label: String
    let color: String
    let recommendation: String
}

struct ACWRWeek: Codable, Identifiable {
    var id: String { week }
    let week: String
    let ratio: Double
    let acute: Double
    let chronic: Double
}

// MARK: - Peak Prediction
struct PeakDay: Codable, Identifiable {
    var id: String { date }
    let date: String
    let predictedLss: Double
    let level: String    // "go" | "go_caution" | "reduce" | "defer"
    let isPeak: Bool

    enum CodingKeys: String, CodingKey {
        case date, level
        case predictedLss = "predicted_lss"
        case isPeak       = "is_peak"
    }
}

struct PeakPredictionResponse: Codable {
    let days: [PeakDay]
    let slope: Double
    let baseline: Double
}

// MARK: - Morning Brief
struct MorningBriefData: Codable {
    let date: String
    // null quand le planning est illisible (sessionError porte la raison) : jamais de séance inventée.
    let sessionToday: String?
    let sessionIntensity: String?
    let sessionError: String?
    let lss: Double?
    let recommendation: String  // "go" | "go_caution" | "reduce" | "defer"
    let message: String
    let adjustments: [String]
    // Optionnels (lot 5d, préparation de 5b) : issus de l'Équilibre de vie, ils seront
    // remplacés par de nouveaux champs readiness puis retirés. Absents → rien d'affiché.
    let flags: MorningBriefFlags?
    let dataCoverage: Double?
    let components: MorningBriefComponents?
    // F4: ritual context for coaching
    let ritualRate7d: Double?
    // Lot 5b : brief basé sur la readiness — textes identiques à /api/health/today.
    let readinessScore: Int?
    let readinessVerdict: String?
    let readinessWeighs: [String]?
    let readinessHolds: [String]?
    // Lot 5f C5 : écran du matin rédigé par le serveur (day_kind). Absents (cache d'avant) → titre
    // masqué, bouton neutre.
    let title: String?
    let cta: String?
    let revealKind: String?          // "go" | "caution" | "rest" | "unknown" → icône et couleur

    enum CodingKeys: String, CodingKey {
        case date, lss, recommendation, message, adjustments, flags, components, title, cta
        case sessionToday     = "session_today"
        case sessionIntensity = "session_intensity"
        case sessionError     = "session_error"
        case dataCoverage     = "data_coverage"
        case ritualRate7d     = "ritual_rate_7d"
        case readinessScore   = "readiness_score"
        case readinessVerdict = "readiness_verdict"
        case readinessWeighs  = "readiness_weighs"
        case readinessHolds   = "readiness_holds"
        case revealKind       = "reveal_kind"
    }
}

struct MorningBriefFlags: Codable {
    let hrvDrop: Bool
    let sleepDeprivation: Bool
    let trainingOverload: Bool

    enum CodingKeys: String, CodingKey {
        case hrvDrop          = "hrv_drop"
        case sleepDeprivation = "sleep_deprivation"
        case trainingOverload = "training_overload"
    }
}

struct MorningBriefComponents: Codable {
    let sleepQuality: Double?
    let hrvTrend: Double?
    let rhrTrend: Double?
    let subjectiveStress: Double?
    let trainingFatigue: Double?

    enum CodingKeys: String, CodingKey {
        case sleepQuality     = "sleep_quality"
        case hrvTrend         = "hrv_trend"
        case rhrTrend         = "rhr_trend"
        case subjectiveStress = "subjective_stress"
        case trainingFatigue  = "training_fatigue"
    }
}

// MARK: - Corrélations personnelles (V2 — /api/insights/correlations)
struct CorrelationVariable: Codable {
    let key:   String
    let label: String
    let unit:  String
}

struct CorrelationGroup: Codable {
    let label: String
    let mean:  Double
    let n:     Int
}

struct CorrelationGroups: Codable {
    let threshold:       Double
    let thresholdSource: String   // "pair" | "median"
    let unit:            String
    let low:             CorrelationGroup
    let high:            CorrelationGroup
    let diff:            Double
    let diffPct:         Double?

    enum CodingKeys: String, CodingKey {
        case threshold, unit, low, high, diff
        case thresholdSource = "threshold_source"
        case diffPct         = "diff_pct"
    }
}

struct CorrelationInsight: Codable, Identifiable {
    let id:             String
    let domains:        [String]
    let indicators:     [String]   // clés des deux indicateurs (filtrer « ce qui fait bouger ta HRV »)
    let predictor:      CorrelationVariable
    let outcome:        CorrelationVariable
    let lag:            Int        // 0 = même jour, 1 = lendemain / nuit suivante
    let sentence:       String
    let groups:         CorrelationGroups
    let n:              Int
    let rho:            Double
    let p:              Double
    let q:              Double
    let stable:         Bool
    let classification: String    // "confirmed" | "piste"
    let magnitude:      String     // "faible" | "modérée" | "forte"

    var isConfirmed: Bool { classification == "confirmed" }

    enum CodingKeys: String, CodingKey {
        case id, domains, indicators, predictor, outcome, lag, sentence, groups, n, rho, p, q, stable, magnitude
        case classification = "class"
    }
}

struct CorrelationsData: Codable {
    let date:           String
    let computedAt:     String
    let windowDays:     Int
    let catalogueSize:  Int
    let evaluatedPairs: Int
    let correlations:   [CorrelationInsight]

    enum CodingKeys: String, CodingKey {
        case date, correlations
        case computedAt     = "computed_at"
        case windowDays     = "window_days"
        case catalogueSize  = "catalogue_size"
        case evaluatedPairs = "evaluated_pairs"
    }
}

// MARK: - Smart Day Recommendation
struct SmartDayRecommendation: Codable {
    let intensity:        String          // "normale" | "réduite" | "repos"
    let confidence:       Double          // 0–1
    let reason:           String
    let cta:              String
    let recoveryScore:    Double?
    let hrv:              Double?
    let restingHr:        Double?
    let acwr:             Double?
    let daysSinceSession: Int
    let suggestedSession: String?

    enum CodingKeys: String, CodingKey {
        case intensity, confidence, reason, cta, hrv, acwr
        case recoveryScore    = "recovery_score"
        case restingHr        = "resting_hr"
        case daysSinceSession = "days_since_session"
        case suggestedSession = "suggested_session"
    }

    var intensityColor: String {
        switch intensity {
        case "normale": return "green"
        case "réduite": return "orange"
        default:        return "red"
        }
    }
}

// MARK: - Weekly Report
struct WeeklyReport: Codable {
    let weekStart:           String
    let weekEnd:             String
    let sessionCount:        Int
    let totalVolumeLbs:      Double
    let prCount:             Int
    let topExercise:         String?
    let avgRecoveryScore:    Double?
    let avgSleepHours:       Double?
    let avgSteps:            Int?
    let avgHrv:              Double?
    let nutritionCompliance: Int?
    let avgRpe:              Double?
    let weeklyScore:         Int?
    let prs:                 [String]
    let focusNextWeek:       [String]
    let pushPullRatio:       WeeklyReportPushPull?

    enum CodingKeys: String, CodingKey {
        case weekStart           = "week_start"
        case weekEnd             = "week_end"
        case sessionCount        = "session_count"
        case totalVolumeLbs      = "total_volume_lbs"
        case prCount             = "pr_count"
        case topExercise         = "top_exercise"
        case avgRecoveryScore    = "avg_recovery_score"
        case avgSleepHours       = "avg_sleep_hours"
        case avgSteps            = "avg_steps"
        case avgHrv              = "avg_hrv"
        case nutritionCompliance = "nutrition_compliance"
        case avgRpe              = "avg_rpe"
        case weeklyScore         = "weekly_score"
        case prs
        case focusNextWeek       = "focus_next_week"
        case pushPullRatio       = "push_pull_ratio"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        weekStart           = (try? c.decode(String.self, forKey: .weekStart)) ?? ""
        weekEnd             = (try? c.decode(String.self, forKey: .weekEnd)) ?? ""
        sessionCount        = (try? c.decode(Int.self, forKey: .sessionCount)) ?? 0
        totalVolumeLbs      = (try? c.decode(Double.self, forKey: .totalVolumeLbs)) ?? 0
        prCount             = (try? c.decode(Int.self, forKey: .prCount)) ?? 0
        topExercise         = try? c.decode(String.self, forKey: .topExercise)
        avgRecoveryScore    = try? c.decode(Double.self, forKey: .avgRecoveryScore)
        avgSleepHours       = try? c.decode(Double.self, forKey: .avgSleepHours)
        avgSteps            = try? c.decode(Int.self, forKey: .avgSteps)
        avgHrv              = try? c.decode(Double.self, forKey: .avgHrv)
        nutritionCompliance = try? c.decode(Int.self, forKey: .nutritionCompliance)
        avgRpe              = try? c.decode(Double.self, forKey: .avgRpe)
        weeklyScore         = try? c.decode(Int.self, forKey: .weeklyScore)
        prs                 = (try? c.decode([String].self, forKey: .prs)) ?? []
        focusNextWeek       = (try? c.decode([String].self, forKey: .focusNextWeek)) ?? []
        pushPullRatio       = try? c.decode(WeeklyReportPushPull.self, forKey: .pushPullRatio)
    }
}

struct RPEProgressionData: Codable {
    let lt7:  Double?
    let r7_8: Double?
    let r8_9: Double?
    let r9_10: Double?

    enum CodingKeys: String, CodingKey {
        case lt7   = "<7"
        case r7_8  = "7-8"
        case r8_9  = "8-9"
        case r9_10 = "9-10"
    }
}

struct RIREntry: Codable, Identifiable {
    var id: String { exercise }
    let exercise: String
    let avgRir: Double
    let nSets: Int

    enum CodingKeys: String, CodingKey {
        case exercise
        case avgRir = "avg_rir"
        case nSets  = "n_sets"
    }
}

// MARK: - Readiness Score
struct ReadinessScore: Codable {
    let score: Double?
    let label: String
    let color: String
    let components: [String: Double]?
    let hrvBaseline: Double?
    let dataSources: [String]

    enum CodingKeys: String, CodingKey {
        case score, label, color, components
        case hrvBaseline  = "hrv_baseline"
        case dataSources  = "data_sources"
    }
}

// MARK: - Push/Pull Ratio
struct PushPullRatio: Codable {
    let pushVolume: Double
    let pullVolume: Double
    let legsVolume: Double
    let ratio: Double?
    let imbalance: String?   // "push_dominant" | "pull_dominant" | nil

    enum CodingKeys: String, CodingKey {
        case ratio, imbalance
        case pushVolume  = "push_volume"
        case pullVolume  = "pull_volume"
        case legsVolume  = "legs_volume"
    }
}

// MARK: - Pain Journal
struct PainJournalEntry: Codable, Identifiable {
    var id: String { (date ?? "") + (exercise ?? "") }
    let date:        String?
    let sessionName: String?
    let exercise:    String?
    let painZone:    String?
    let weight:      Double?
    let reps:        String?

    enum CodingKeys: String, CodingKey {
        case date, exercise, weight, reps
        case sessionName = "session_name"
        case painZone    = "pain_zone"
    }
}

struct PainExerciseSummary: Codable, Identifiable {
    var id: String { exercise }
    let exercise:  String
    let count:     Int
    let zones:     [String]
    let lastDate:  String?

    enum CodingKeys: String, CodingKey {
        case exercise, count, zones
        case lastDate = "last_date"
    }
}

struct PainJournalResponse: Codable {
    let entries:    [PainJournalEntry]
    let byExercise: [PainExerciseSummary]

    enum CodingKeys: String, CodingKey {
        case entries
        case byExercise = "by_exercise"
    }
}

// MARK: - Overtraining Risk
struct OvertrainingRisk: Codable {
    let riskScore:        Int
    let level:            String   // "low" | "moderate" | "high"
    let flags:            [String]
    let recommendation:   String
    // Optionnels — backend post-fix garantit leur présence, mais un payload cache
    // pré-fix ou en transit doit décoder normalement (couplage évité).
    let dataCoverage:     Int?     // 0-4 sources évaluables
    let insufficientData: Bool?    // true à coverage 0 seul

    /// True quand aucune source n'était évaluable — l'iOS doit afficher un état vide
    /// explicite au lieu du "low" fantôme. Défaut safe: false si champ absent.
    var isInsufficient: Bool { insufficientData ?? false }

    enum CodingKeys: String, CodingKey {
        case level, flags, recommendation
        case riskScore        = "risk_score"
        case dataCoverage     = "data_coverage"
        case insufficientData = "insufficient_data"
    }
}

// MARK: - 1RM Programming
struct OneRMExercise: Codable, Identifiable {
    var id: String { exercise }
    let exercise:      String
    let estimated1rm:  Double
    let currentWeight: Double?
    let pctOf1rm:      Double?
    let table:         [OneRMTableEntry]

    enum CodingKeys: String, CodingKey {
        case exercise, table
        case estimated1rm  = "estimated_1rm"
        case currentWeight = "current_weight"
        case pctOf1rm      = "pct_of_1rm"
    }
}

struct OneRMTableEntry: Codable, Identifiable {
    var id: Int { pct }
    let pct:    Int
    let weight: Double
}

struct OneRMResponse: Codable {
    let exercises: [OneRMExercise]
}

// MARK: - Macro Gap
struct MacroGap: Codable {
    let date:        String
    let targets:     MacroValues
    let actual:      MacroValues
    let gaps:        MacroValues
    let primaryGap:  String
    let foodSuggestions:    [[String: SafeString]]
    let templateSuggestions: [[String: SafeString]]

    enum CodingKeys: String, CodingKey {
        case date, targets, actual, gaps
        case primaryGap          = "primary_gap"
        case foodSuggestions     = "food_suggestions"
        case templateSuggestions = "template_suggestions"
    }
}

struct MacroValues: Codable {
    let calories: Double
    let protein:  Double
    let carbs:    Double
    let fat:      Double
}

// MARK: - HRV Analysis (professional-grade)
struct HRVDataPoint: Codable, Identifiable {
    let date: String
    let hrv:  Double
    var id: String { date }
}

struct HRVAnalysis: Codable {
    let todayRmssd:         Double?
    let hrv7dAvg:           Double?
    let hrv30dAvg:          Double?
    let hrvCv:              Double?
    let hrvScore:           Double?
    let hrvZone:            String?
    let hrvTrend:           String?
    let consecutiveLowDays: Int
    let streakAlert:        Bool
    let contextualMessage:  String?
    let history7d:          [HRVDataPoint]
    let baselineAvailable:  Bool
    let dataPoints7d:       Int
    let dataPoints30d:      Int
    let sd30d:              Double?

    enum CodingKeys: String, CodingKey {
        case todayRmssd         = "today_rmssd"
        case hrv7dAvg           = "hrv_7d_avg"
        case hrv30dAvg          = "hrv_30d_avg"
        case hrvCv              = "hrv_cv"
        case hrvScore           = "hrv_score"
        case hrvZone            = "hrv_zone"
        case hrvTrend           = "hrv_trend"
        case consecutiveLowDays = "consecutive_low_days"
        case streakAlert        = "streak_alert"
        case contextualMessage  = "contextual_message"
        case history7d          = "history_7d"
        case baselineAvailable  = "baseline_available"
        case dataPoints7d       = "data_points_7d"
        case dataPoints30d      = "data_points_30d"
        case sd30d              = "sd_30d"
    }

    var zoneColor: Color {
        switch hrvZone {
        case "green":  return .statusGreen
        case "orange": return .statusOrange
        case "red":    return .statusRed
        default:       return .gray
        }
    }

    var trendArrow: String {
        switch hrvTrend {
        case "up":   return "↑"
        case "down": return "↓"
        default:     return "→"
        }
    }

    var trendColor: Color {
        switch hrvTrend {
        case "up":   return .statusGreen
        case "down": return .statusRed
        default:     return .gray
        }
    }

    var flagRest: Bool {
        guard let today = todayRmssd, let avg = hrv30dAvg, let sd = sd30d else { return false }
        return today < avg - sd
    }
    var deviationFrom30d: Double? {
        guard let today = todayRmssd, let avg = hrv30dAvg else { return nil }
        return round((today - avg) * 10) / 10
    }
}

// MARK: - Season Comparison
struct SeasonCompStats: Codable {
    let title:          String?
    let volumeAvgWeek:  Double?
    let sessionsCount:  Int?
    let pssAvg:         Int?
    let weightDelta:    Double?
    let weightStartLbs: Double?
    let weightEndLbs:   Double?
    let bodyFatStart:   Double?
    let bodyFatEnd:     Double?
    let phoenixAvg:     Double?

    enum CodingKeys: String, CodingKey {
        case title
        case volumeAvgWeek  = "volume_avg_week"
        case sessionsCount  = "sessions_count"
        case pssAvg         = "pss_avg"
        case weightDelta    = "weight_delta"
        case weightStartLbs = "weight_start_lbs"
        case weightEndLbs   = "weight_end_lbs"
        case bodyFatStart   = "body_fat_start"
        case bodyFatEnd     = "body_fat_end"
        case phoenixAvg     = "phoenix_avg"
    }
}

struct SeasonComparisonData: Codable {
    let current:  SeasonCompStats?
    let previous: SeasonCompStats?
}

// MARK: - War Room Summary (stats subset for StatsView)
struct WarRoomSummaryStats: Codable {
    let totalVictories: Int
    let totalBattles:   Int
    let warStartDate:   String?

    enum CodingKeys: String, CodingKey {
        case totalVictories = "total_victories"
        case totalBattles   = "total_battles"
        case warStartDate   = "war_start_date"
    }
}

// MARK: - Relative Intensity (%1RM)
struct IntensityData: Codable {
    let avgPct1rm: Double?
    let zone:      String?
    let setsCount: Int

    enum CodingKeys: String, CodingKey {
        case avgPct1rm = "avg_pct_1rm"
        case zone
        case setsCount = "sets_count"
    }
}

// MARK: - Deload Status
struct DeloadStatus: Codable {
    let active:        Bool
    let startedAt:     String?
    let endsAt:        String?
    let reason:        String?
    let daysRemaining: Int?
    let durationDays:  Int?
    let lastCompleted: String?

    enum CodingKeys: String, CodingKey {
        case active, reason
        case startedAt     = "started_at"
        case endsAt        = "ends_at"
        case daysRemaining = "days_remaining"
        case durationDays  = "duration_days"
        case lastCompleted = "last_completed"
    }
}

// MARK: - WeeklyReport extension
struct WeeklyReportPushPull: Codable {
    let pushVolume: Double
    let pullVolume: Double
    let legsVolume: Double
    let ratio:      Double?
    let imbalance:  String?

    enum CodingKeys: String, CodingKey {
        case ratio, imbalance
        case pushVolume = "push_volume"
        case pullVolume = "pull_volume"
        case legsVolume = "legs_volume"
    }
}

// MARK: - Force vs Accessory timeline (hero graphe Stats)
// Source : /api/stats/force-vs-accessory (get_force_vs_accessory_timeline).
// Point par (semaine ISO, catégorie). Semaine sans catégorie → point absent.
struct ForceAccessoryPoint: Codable, Identifiable, Equatable {
    let isoWeek:         String
    let sessionCategory: String   // "force" | "accessory"
    let avgTonnage:      Double
    let nSessions:       Int

    var id: String { "\(isoWeek)_\(sessionCategory)" }

    enum CodingKeys: String, CodingKey {
        case isoWeek         = "iso_week"
        case sessionCategory = "session_category"
        case avgTonnage      = "avg_tonnage"
        case nSessions       = "n_sessions"
    }
}

struct ForceAccessoryTimeline: Codable {
    let timeline: [ForceAccessoryPoint]
}

// MARK: - PR Tracker (source unique serveur — filtre baseline_count ≥ 2, récence 30j)
// Backend pr_tracker_engine.py + /api/pr-tracker. Consommé par le hero Stats
// à la place du calcul iOS naïf (StatsView.swift:559-566) qui attrapait des
// 1RM aberrants (Epley/Brzycki s'emballe sur >10 reps sur exos isolation).
struct RecentPR: Codable, Identifiable, Equatable {
    let name:     String
    let est1RM:   Double
    let date:     String
    let prevBest: Double

    var id: String { "\(date)_\(name)" }
    var delta: Double { est1RM - prevBest }

    enum CodingKeys: String, CodingKey {
        case name, date
        case est1RM   = "est_1rm"
        case prevBest = "prev_best"
    }
}

struct PRTrackerData: Codable {
    let hasData:          Bool
    let recentPRs:        [RecentPR]
    let totalPRs:         Int
    let exercisesTracked: Int
    let message:          String?
    /// Dernier PR tout exercice confondu (max pr_date dans exercise_prs).
    /// Alimente l'état vide "Dernier PR : <exo>, il y a N jours" quand
    /// recent_prs est vide. nil si aucun exercise_prs en base.
    let lastPR:           LastPROverall?

    enum CodingKeys: String, CodingKey {
        case hasData          = "has_data"
        case recentPRs        = "recent_prs"
        case totalPRs         = "total_prs"
        case exercisesTracked = "exercises_tracked"
        case message
        case lastPR           = "last_pr"
    }
}

struct LastPROverall: Codable, Equatable {
    let name:   String
    let date:   String
    let est1RM: Double

    enum CodingKeys: String, CodingKey {
        case name, date
        case est1RM = "est_1rm"
    }
}
