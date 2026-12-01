import Foundation

// MARK: - Streak hebdo (source unique côté iOS)
// Les champs daily (current_streak/best_streak/today_logged/streak_at_risk)
// restent dans le payload serveur tant que /api/stats/streaks ne les a pas
// retirés (déploiement en deux temps). Ne pas réintroduire ici — le concept
// daily est déprécié, le streak hebdo est l'unique narrative dans l'app.
struct StreakResponse: Codable {
    let weeklyTarget:         Int
    let weeklyStreakCurrent:  Int
    let weeklyStreakBest:     Int
    let weekAtRisk:           Bool
    let currentWeek:          WeekSummary
    let weeks:                [WeekSummary]

    struct WeekSummary: Codable {
        let weekStart:   String
        let daysActive:  Int
        let success:     Bool?    // nil pour current_week (sans flag), bool pour weeks[].

        enum CodingKeys: String, CodingKey {
            case weekStart   = "week_start"
            case daysActive  = "days_active"
            case success
        }
    }

    enum CodingKeys: String, CodingKey {
        case weeklyTarget         = "weekly_target"
        case weeklyStreakCurrent  = "weekly_streak_current"
        case weeklyStreakBest     = "weekly_streak_best"
        case weekAtRisk           = "week_at_risk"
        case currentWeek          = "current_week"
        case weeks
    }
}

// MARK: - Stats Cockpit

/// Civil dates from /api/stats/cockpit remain strings intentionally. They are
/// calendar dates, not instants in time, so they must not use the global
/// ISO-8601 Date decoder.
struct StatsDateWindow: Codable, Equatable {
    let start: String
    let end: String

    enum CodingKeys: String, CodingKey {
        case start, end
    }
}

enum StatsProgressionStatus: Codable, Equatable {
    case improving
    case stable
    case declining
    case insufficientData
    case unknown(String)

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "improving": self = .improving
        case "stable": self = .stable
        case "declining": self = .declining
        case "insufficientData": self = .insufficientData
        default: self = .unknown(value)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .improving: try container.encode("improving")
        case .stable: try container.encode("stable")
        case .declining: try container.encode("declining")
        case .insufficientData: try container.encode("insufficientData")
        case .unknown(let value): try container.encode(value)
        }
    }
}

enum StatsInsufficiencyReason: Codable, Equatable {
    case nonComparableTrackingType
    case noValidExposure
    case insufficientBaselineExposures
    case insufficientRecentExposures
    case insufficientBothWindows
    case invalidBaseline
    case unknown(String)

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "nonComparableTrackingType": self = .nonComparableTrackingType
        case "noValidExposure": self = .noValidExposure
        case "insufficientBaselineExposures": self = .insufficientBaselineExposures
        case "insufficientRecentExposures": self = .insufficientRecentExposures
        case "insufficientBothWindows": self = .insufficientBothWindows
        case "invalidBaseline": self = .invalidBaseline
        default: self = .unknown(value)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .nonComparableTrackingType: try container.encode("nonComparableTrackingType")
        case .noValidExposure: try container.encode("noValidExposure")
        case .insufficientBaselineExposures: try container.encode("insufficientBaselineExposures")
        case .insufficientRecentExposures: try container.encode("insufficientRecentExposures")
        case .insufficientBothWindows: try container.encode("insufficientBothWindows")
        case .invalidBaseline: try container.encode("invalidBaseline")
        case .unknown(let value): try container.encode(value)
        }
    }
}

enum StatsAttentionKind: Codable, Equatable {
    case noRecentImprovement
    case unknown(String)

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = value == "noRecentImprovement" ? .noRecentImprovement : .unknown(value)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .noRecentImprovement: try container.encode("noRecentImprovement")
        case .unknown(let value): try container.encode(value)
        }
    }
}

enum StatsTonnageCoverage: Codable, Equatable {
    case complete
    case partial
    case unavailable
    case unknown(String)

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "complete": self = .complete
        case "partial": self = .partial
        case "unavailable": self = .unavailable
        default: self = .unknown(value)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .complete: try container.encode("complete")
        case .partial: try container.encode("partial")
        case .unavailable: try container.encode("unavailable")
        case .unknown(let value): try container.encode(value)
        }
    }
}

struct StatsProgressionStatusCounts: Codable, Equatable {
    let improving: Int
    let stable: Int
    let declining: Int
    let insufficientData: Int

    enum CodingKeys: String, CodingKey {
        case improving, stable, declining
        case insufficientData = "insufficient_data"
    }
}

struct StatsProgressionComparison: Codable, Equatable {
    let exerciseName: String
    let trackingType: String?
    let status: StatsProgressionStatus
    let baselineWindow: StatsDateWindow
    let recentWindow: StatsDateWindow
    let baselineBestE1RM: Double?
    let recentBestE1RM: Double?
    let absoluteDelta: Double?
    let relativeDelta: Double?
    let baselineExposureCount: Int
    let recentExposureCount: Int
    let baselineUsedLegacyFallback: Bool
    let recentUsedLegacyFallback: Bool
    let insufficiencyReason: StatsInsufficiencyReason?

    enum CodingKeys: String, CodingKey {
        case exerciseName = "exercise_name"
        case trackingType = "tracking_type"
        case status
        case baselineWindow = "baseline_window"
        case recentWindow = "recent_window"
        case baselineBestE1RM = "baseline_best_e1rm"
        case recentBestE1RM = "recent_best_e1rm"
        case absoluteDelta = "absolute_delta"
        case relativeDelta = "relative_delta"
        case baselineExposureCount = "baseline_exposure_count"
        case recentExposureCount = "recent_exposure_count"
        case baselineUsedLegacyFallback = "baseline_used_legacy_fallback"
        case recentUsedLegacyFallback = "recent_used_legacy_fallback"
        case insufficiencyReason = "insufficiency_reason"
    }
}

struct StatsAttentionObservation: Codable, Equatable {
    let kind: StatsAttentionKind
    let exerciseName: String
    let observationWindow: StatsDateWindow
    let lastExposureDate: String
    let daysSinceLastExposure: Int
    let validExposureCount: Int
    let coveredDays: Int
    let latestBestE1RM: Double

    enum CodingKeys: String, CodingKey {
        case kind
        case exerciseName = "exercise_name"
        case observationWindow = "observation_window"
        case lastExposureDate = "last_exposure_date"
        case daysSinceLastExposure = "days_since_last_exposure"
        case validExposureCount = "valid_exposure_count"
        case coveredDays = "covered_days"
        case latestBestE1RM = "latest_best_e1rm"
    }
}

struct StatsMoverE1RMPoint: Codable, Equatable, Identifiable {
    let date: String
    let bestE1RM: Double
    var id: String { date }

    enum CodingKeys: String, CodingKey {
        case date
        case bestE1RM = "best_e1rm"
    }
}

struct StatsCockpitProgression: Codable, Equatable {
    let comparisonWindowDays: Int
    let baselineWindow: StatsDateWindow
    let recentWindow: StatsDateWindow
    let statusCounts: StatsProgressionStatusCounts
    let comparisons: [StatsProgressionComparison]
    let topMovers: [StatsProgressionComparison]
    /// Série e1RM 12 semaines par exercice top mover (backend commit e799aec).
    /// Clés = StatsProgressionComparison.exerciseName. Vide pour les exercices
    /// hors movers. Jamais réémis en cas de limit_per troncature : la série
    /// vient de strength_exposures bruts côté serveur, pas de weights.history.
    let topMoversSeries: [String: [StatsMoverE1RMPoint]]
    let attention: [StatsAttentionObservation]

    enum CodingKeys: String, CodingKey {
        case comparisonWindowDays = "comparison_window_days"
        case baselineWindow = "baseline_window"
        case recentWindow = "recent_window"
        case statusCounts = "status_counts"
        case comparisons, attention
        case topMovers = "top_movers"
        case topMoversSeries = "top_movers_series"
    }
}

struct StatsTonnageAggregate: Codable, Equatable {
    let value: Double?
    let applicableExposureCount: Int
    let calculableExposureCount: Int
    let coverage: StatsTonnageCoverage

    enum CodingKeys: String, CodingKey {
        case value, coverage
        case applicableExposureCount = "applicable_exposure_count"
        case calculableExposureCount = "calculable_exposure_count"
    }
}

struct StatsTrainingLoadSummary: Codable, Equatable {
    let period: StatsDateWindow
    let exposureCount: Int
    let sessionCount: Int
    let activeDayCount: Int
    let repsExposureCount: Int
    let validRepsSetCount: Int
    let tonnage: StatsTonnageAggregate

    enum CodingKeys: String, CodingKey {
        case period, tonnage
        case exposureCount = "exposure_count"
        case sessionCount = "session_count"
        case activeDayCount = "active_day_count"
        case repsExposureCount = "reps_exposure_count"
        case validRepsSetCount = "valid_reps_set_count"
    }
}

struct StatsWeeklyTrainingLoad: Codable, Equatable {
    let weekStart: String
    let weekEnd: String
    let coveredWindow: StatsDateWindow
    let isPartial: Bool
    let exposureCount: Int
    let sessionCount: Int
    let activeDayCount: Int
    let repsExposureCount: Int
    let validRepsSetCount: Int
    let tonnage: StatsTonnageAggregate

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case weekEnd = "week_end"
        case coveredWindow = "covered_window"
        case isPartial = "is_partial"
        case exposureCount = "exposure_count"
        case sessionCount = "session_count"
        case activeDayCount = "active_day_count"
        case repsExposureCount = "reps_exposure_count"
        case validRepsSetCount = "valid_reps_set_count"
        case tonnage
    }
}

struct StatsDailyTrainingLoad: Codable, Equatable {
    let date: String
    let tonnage: StatsTonnageAggregate
    let isDeload: Bool

    enum CodingKeys: String, CodingKey {
        case date, tonnage
        case isDeload = "is_deload"
    }
}

struct StatsCockpitTrainingLoad: Codable, Equatable {
    let period: StatsDateWindow
    let summary: StatsTrainingLoadSummary
    let weekly: [StatsWeeklyTrainingLoad]
    let daily: [StatsDailyTrainingLoad]
}

struct StatsMuscleMappingCoverage: Codable, Equatable {
    let totalExposureCount: Int
    let mappedExposureCount: Int
    let unmappedExposureCount: Int
    let repsExposureCount: Int
    let mappedRepsExposureCount: Int

    enum CodingKeys: String, CodingKey {
        case totalExposureCount = "total_exposure_count"
        case mappedExposureCount = "mapped_exposure_count"
        case unmappedExposureCount = "unmapped_exposure_count"
        case repsExposureCount = "reps_exposure_count"
        case mappedRepsExposureCount = "mapped_reps_exposure_count"
    }
}

struct StatsMuscleWorkload: Codable, Equatable {
    let muscle: String
    let directSetCount: Int
    let indirectSetCount: Int
    let directExposureCount: Int
    let indirectExposureCount: Int
    let sessionCount: Int
    let activeDayCount: Int
    let lastExposureDate: String
    /// Volume effectif en séries/semaine, comparable aux plages MEV/MAV/MRV.
    /// Calculé backend sur les jours HORS décharge : `(direct_non_deload +
    /// 0.5 × indirect_non_deload) / (jours_non_deload / 7)`. nil si la
    /// fenêtre est 100 % décharge (iOS affiche badge "Décharge" neutre).
    let weeklyEffectiveSets: Double?

    enum CodingKeys: String, CodingKey {
        case muscle
        case directSetCount = "direct_set_count"
        case indirectSetCount = "indirect_set_count"
        case directExposureCount = "direct_exposure_count"
        case indirectExposureCount = "indirect_exposure_count"
        case sessionCount = "session_count"
        case activeDayCount = "active_day_count"
        case lastExposureDate = "last_exposure_date"
        case weeklyEffectiveSets = "weekly_effective_sets"
    }
}

/// Plages hebdomadaires MEV/MAV/MRV pour un muscle (séries/semaine).
/// Source : backend `landmarks_for_muscle` (dict MUSCLE_LANDMARKS normalisé).
struct StatsMuscleTargets: Codable, Equatable {
    let mevWeek: Int
    let mavWeek: Int
    let mrvWeek: Int

    enum CodingKeys: String, CodingKey {
        case mevWeek = "mev_week"
        case mavWeek = "mav_week"
        case mrvWeek = "mrv_week"
    }
}

struct StatsCockpitMuscles: Codable, Equatable {
    let period: StatsDateWindow
    let coverage: StatsMuscleMappingCoverage
    let workloads: [StatsMuscleWorkload]
    /// Fenêtre précédente de même longueur, émise systématiquement par le
    /// backend (route /api/stats/cockpit l'auto-dérive). Reste typée Optional
    /// car la clé peut valoir null, mais la clé est REQUISE côté decode.
    let previousPeriod: StatsDateWindow?
    let previousWorkloads: [StatsMuscleWorkload]
    /// Nombre de jours de la fenêtre détectés comme décharge et exclus du
    /// calcul de weekly_effective_sets. 0 signifie "aucun jour exclu".
    let currentDeloadDaysExcluded: Int
    let previousDeloadDaysExcluded: Int
    /// Pour chaque muscle apparaissant dans workloads ∪ previousWorkloads :
    /// ses plages hebdo, ou nil si hors doctrine Israetel. La valeur nil
    /// est préservée explicitement (via custom decoder) — iOS affiche
    /// "Pas de repère", pas un silence.
    let targetsByMuscle: [String: StatsMuscleTargets?]
    /// Décomposition "dont …" additive : pour un groupe canonique affiché,
    /// la liste ordonnée des sous-régions contribuantes (Pectoral sup/moy/
    /// inf, Grand dorsal, Deltoïde postérieur, …). Clé absente ou tableau
    /// vide = pas de détail à afficher. Champ ajouté 2026-11-09 ; décodage
    /// tolérant (`[:]` si manquant) pour que les anciennes réponses passent.
    let breakdownByMuscle: [String: [StatsMuscleWorkload]]

    enum CodingKeys: String, CodingKey {
        case period, coverage, workloads
        case previousPeriod               = "previous_period"
        case previousWorkloads            = "previous_workloads"
        case currentDeloadDaysExcluded    = "current_deload_days_excluded"
        case previousDeloadDaysExcluded   = "previous_deload_days_excluded"
        case targetsByMuscle              = "targets_by_muscle"
        case breakdownByMuscle            = "breakdown_by_muscle"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        period = try container.decode(StatsDateWindow.self, forKey: .period)
        coverage = try container.decode(StatsMuscleMappingCoverage.self, forKey: .coverage)
        workloads = try container.decode([StatsMuscleWorkload].self, forKey: .workloads)
        // Clé requise, valeur peut être null → decode(T?.self) sur l'optional.
        previousPeriod = try container.decode(StatsDateWindow?.self, forKey: .previousPeriod)
        previousWorkloads = try container.decode([StatsMuscleWorkload].self, forKey: .previousWorkloads)
        currentDeloadDaysExcluded  = try container.decode(Int.self, forKey: .currentDeloadDaysExcluded)
        previousDeloadDaysExcluded = try container.decode(Int.self, forKey: .previousDeloadDaysExcluded)

        // Preserve nil values dans le dict : JSONDecoder par défaut peut
        // les perdre pour [String: T?]. Passage manuel sur un conteneur
        // dynamique pour garantir "Chest":{...} vs "Diaphragm":null distincts.
        let dynContainer = try container.nestedContainer(
            keyedBy: StatsMuscleTargetsDynamicKey.self, forKey: .targetsByMuscle
        )
        var map: [String: StatsMuscleTargets?] = [:]
        for key in dynContainer.allKeys {
            if try dynContainer.decodeNil(forKey: key) {
                map[key.stringValue] = Optional<StatsMuscleTargets>.none
            } else {
                map[key.stringValue] = try dynContainer.decode(StatsMuscleTargets.self, forKey: key)
            }
        }
        targetsByMuscle = map
        breakdownByMuscle = (try? container.decode([String: [StatsMuscleWorkload]].self, forKey: .breakdownByMuscle)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        // L'app n'envoie jamais cette struct au serveur — encode minimal
        // pour satisfaire Codable (preview, cache).
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(period, forKey: .period)
        try container.encode(coverage, forKey: .coverage)
        try container.encode(workloads, forKey: .workloads)
        try container.encode(previousPeriod, forKey: .previousPeriod)
        try container.encode(previousWorkloads, forKey: .previousWorkloads)
        try container.encode(currentDeloadDaysExcluded, forKey: .currentDeloadDaysExcluded)
        try container.encode(previousDeloadDaysExcluded, forKey: .previousDeloadDaysExcluded)
        var dyn = container.nestedContainer(
            keyedBy: StatsMuscleTargetsDynamicKey.self, forKey: .targetsByMuscle
        )
        for (muscle, targets) in targetsByMuscle {
            let dynKey = StatsMuscleTargetsDynamicKey(stringValue: muscle)!
            if let targets {
                try dyn.encode(targets, forKey: dynKey)
            } else {
                try dyn.encodeNil(forKey: dynKey)
            }
        }
        try container.encode(breakdownByMuscle, forKey: .breakdownByMuscle)
    }
}

private struct StatsMuscleTargetsDynamicKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

struct StatsAnalyticsAdapterDiagnostics: Codable, Equatable {
    let queriedExposureCount: Int
    let analyticsExposureCount: Int
    let invalidRowCount: Int
    let missingTrackingTypeCount: Int
    let missingMuscleMappingCount: Int
    let legacyStrengthFallbackCount: Int
    let knownDeloadExposureCount: Int

    enum CodingKeys: String, CodingKey {
        case queriedExposureCount = "queried_exposure_count"
        case analyticsExposureCount = "analytics_exposure_count"
        case invalidRowCount = "invalid_row_count"
        case missingTrackingTypeCount = "missing_tracking_type_count"
        case missingMuscleMappingCount = "missing_muscle_mapping_count"
        case legacyStrengthFallbackCount = "legacy_strength_fallback_count"
        case knownDeloadExposureCount = "known_deload_exposure_count"
    }
}

struct StatsCockpitDataQuality: Codable, Equatable {
    let requestedRawPeriod: StatsDateWindow
    let adapter: StatsAnalyticsAdapterDiagnostics

    enum CodingKeys: String, CodingKey {
        case requestedRawPeriod = "requested_raw_period"
        case adapter
    }
}

struct StatsCockpitResponse: Codable, Equatable {
    let asOf: String
    let progression: StatsCockpitProgression
    let trainingLoad: StatsCockpitTrainingLoad
    let muscles: StatsCockpitMuscles
    let dataQuality: StatsCockpitDataQuality

    enum CodingKeys: String, CodingKey {
        case asOf = "as_of"
        case progression
        case trainingLoad = "training_load"
        case muscles
        case dataQuality = "data_quality"
    }
}

// MARK: - Volume hebdomadaire par muscle (lot 3) — source unique serveur

/// GET /api/weekly_volume (api/weekly_volume.py) : semaine lundi → dimanche du planning
/// effectif, séries PRÉVUES et FAITES (principal 1, secondaire 0,5), seuils serveur
/// (MUSCLE_LANDMARKS) et statut sur le prévu. Lu tel quel par Programme ET Stats :
/// aucun seuil ni calcul de volume côté app.
struct WeeklyMuscleVolume: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case below, within, above }

    let muscle: String
    let planned: Double
    let done: Double
    let mev: Int?
    let mav: Int?
    let mrv: Int?
    /// false = muscle non suivi (serveur, weekly_volume.UNTRACKED_MUSCLES) : pas de statut,
    /// hors badge et alertes ; ligne grisée, masquée si prévu = fait = 0.
    let tracked: Bool
    let status: Status?

    var id: String { muscle }
    var hasVolume: Bool { planned > 0 || done > 0 }
}

struct WeeklyUnreadableScheme: Codable, Equatable {
    let date: String
    let slot: String
    let session: String
    let exercise: String
    let scheme: String
}

struct WeeklyVolume: Codable, Equatable {
    let weekStart: String
    let weekEnd: String
    let muscles: [WeeklyMuscleVolume]
    let unreadable: [WeeklyUnreadableScheme]
    let unmapped: [String]

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start", weekEnd = "week_end", muscles, unreadable, unmapped
    }

    /// Muscles sous MEV (statut serveur) — même liste pour le badge et les barres.
    var belowMEV: [WeeklyMuscleVolume] { muscles.filter { $0.status == .below } }

    /// Lignes affichées : muscles suivis avec seuils, plus tout muscle travaillé cette
    /// semaine ; un muscle non suivi sans volume (prévu = fait = 0) est masqué.
    var displayedMuscles: [WeeklyMuscleVolume] {
        muscles.filter { $0.tracked ? ($0.mev != nil || $0.hasVolume) : $0.hasVolume }
    }
    var aboveMAV: [WeeklyMuscleVolume] { muscles.filter { $0.status == .above } }

    func volume(for muscle: String) -> WeeklyMuscleVolume? { muscles.first { $0.muscle == muscle } }

    /// « 4 » ou « 2,5 » (séries pondérées : demi-séries possibles).
    static func format(_ sets: Double) -> String {
        sets.rounded() == sets ? String(Int(sets)) : String(format: "%.1f", sets).replacingOccurrences(of: ".", with: ",")
    }

    /// Lecture unique : Programme passe son transport, Stats le transport authentifié.
    @MainActor
    static func load(transport: (URLRequest) async throws -> (Data, URLResponse)) async throws -> WeeklyVolume {
        var request = URLRequest(url: try APIService.shared.buildURL(path: "/api/weekly_volume"),
                                 cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 15
        let (data, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw APIError.serverError(code, message ?? "GET /api/weekly_volume")
        }
        return try JSONDecoder().decode(WeeklyVolume.self, from: data)
    }
}
