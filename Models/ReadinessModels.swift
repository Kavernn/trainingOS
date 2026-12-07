import Foundation

struct ReadinessResponse: Codable {
    // nil = données insuffisantes (aucun signal HRV / FC repos / sommeil / ressenti) :
    // jamais de score ni de verdict inventés (build 1a, contrat du build 1b).
    let score: Int?
    let verdict: String?         // "go" | "moderate" | "rest" | nil
    let why: String
    let adjustment: String?
    let modules: ReadinessModules
    let muscleRecovery: [String: MuscleGroupRecovery]
    let todaySession: String?
    // Commit 4 — baseline HRV unifiée : source unique = backend.
    let hrvStatus: HRVStatus?
    // Commit 5 — transparence du calcul verdict.
    let verdictMethod: String?      // "relative" (baseline personnelle) | "absolute_cold_start"
    let downgradeReason: String?    // raison du garde-fou (plancher / veto HRV / veto RHR)

    enum CodingKeys: String, CodingKey {
        case score, verdict, why, adjustment, modules
        case muscleRecovery      = "muscle_recovery"
        case todaySession        = "today_session"
        case hrvStatus           = "hrv_status"
        case verdictMethod       = "verdict_method"
        case downgradeReason     = "downgrade_reason"
    }
}

/// Statut HRV calculé par hrv_engine.compute_hrv_analysis (backend, baseline
/// 7j, sensitivity user_profile). Consommé par DashboardSignalEngine pour
/// le bandeau critique — plus de seuil local. Futurs consommateurs à migrer
/// (commit 5 backlog) : RecoveryPerformanceBanner, RecoveryView.
struct HRVStatus: Codable {
    let score:      Double?      // today/baseline_7d × 100 (0-150+)
    let zone:       String?      // "green" | "orange" | "red"
    let todayRmssd: Double?
    let baseline7d: Double?

    enum CodingKeys: String, CodingKey {
        case score, zone
        case todayRmssd = "today_rmssd"
        case baseline7d = "baseline_7d"
    }
}

struct ReadinessModules: Codable {
    let hrv:           ReadinessModule
    let rhr:           ReadinessModule
    let acwr:          ReadinessModule
    let sleepQuality:  ReadinessModule
    let sleepDuration: ReadinessModule
    let subjective:    ReadinessModule
    let muscleRec:     ReadinessModule
    let nutrition:     ReadinessModule
    let pattern:       ReadinessModule

    enum CodingKeys: String, CodingKey {
        case hrv, rhr, acwr, subjective, nutrition, pattern
        case sleepQuality  = "sleep_quality"
        case sleepDuration = "sleep_duration"
        case muscleRec     = "muscle_rec"
    }
}

struct ReadinessModule: Codable {
    let score:  Int?   // nil = données insuffisantes → afficher "—"
    let label:  String
    let detail: String
}

struct MuscleGroupRecovery: Codable {
    let pct:            Int
    let hoursRemaining: Int
    let hoursSince:     Int
    let status:         String  // "ready" | "almost" | "partial"
    let label:          String

    enum CodingKeys: String, CodingKey {
        case pct, status, label
        case hoursRemaining = "hours_remaining"
        case hoursSince     = "hours_since"
    }
}

extension ReadinessResponse {
    var verdictColor: String {
        switch verdict {
        case "go":       return "green"
        case "moderate": return "yellow"
        case "rest":     return "red"
        default:         return "gray"
        }
    }

    var verdictEmoji: String {
        switch verdict {
        case "go":       return "🟢"
        case "moderate": return "🟡"
        case "rest":     return "🔴"
        default:         return ""    // le libellé « — » suffit
        }
    }

    var verdictLabel: String {
        switch verdict {
        case "go":       return "Prêt"
        case "moderate": return "Modéré"
        case "rest":     return "Repos"
        default:         return "—"   // absent ou inconnu : jamais un faux conseil de repos
        }
    }
}

// MARK: - GET /api/health/today (lot 5d — modèles seulement)
//
// Chaque section est décodée indépendamment : {data} ou {error, reason}. Une section absente
// ou illisible devient .unavailable sans empêcher le décodage des autres. Les textes du
// serveur sont stockés tels quels : l'app ne reformate aucune valeur.

enum HealthSection<T: Decodable>: Decodable {
    case data(T)
    case unavailable(error: String, reason: String?)

    private enum Keys: String, CodingKey { case data, error, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let value = try? c.decode(T.self, forKey: .data) {
            self = .data(value)
            return
        }
        // Erreur explicite du serveur, ou `data` présent mais illisible.
        self = .unavailable(error: (try? c.decode(String.self, forKey: .error)) ?? "invalid_section",
                            reason: try? c.decode(String.self, forKey: .reason))
    }

    var value: T? {
        if case .data(let v) = self { return v }
        return nil
    }
}

struct HealthToday: Decodable {
    /// Version de contenu attendue (health_today.SCHEMA côté serveur).
    static let expectedSchema = 4   // 4 : « (estimé) » sur calories / protéines d'hier (lot 6b)

    let schema: Int?           // absent = réponse d'avant le champ
    let date: String
    let recovery: HealthSection<HealthTodayRecovery>
    let advice:   HealthSection<HealthTodayAdvice>
    let normals:  HealthSection<HealthTodayNormals>
    let energy:   HealthSection<HealthTodayEnergy>

    private enum CodingKeys: String, CodingKey { case schema, date, recovery, advice, normals, energy }

    /// Cache disque utilisable comme seed seulement s'il est du format attendu ;
    /// sinon rien (l'écran montre le chargement et l'appel part).
    static func usableSeed(_ cached: (HealthToday?, Date?)) -> (HealthToday?, Date?) {
        cached.0?.schema == expectedSchema ? cached : (nil, nil)
    }

    /// Lot 5f C3 : seul un résultat du jour (date serveur, heure de Montréal) s'affiche avant le
    /// réseau. Un résultat d'un autre jour n'est gardé que comme repli si l'appel échoue, marqué.
    static func splitSeed(_ cached: (HealthToday?, Date?),
                          today: String = DateFormatter.isoDate.string(from: .now))
        -> (seed: (HealthToday?, Date?), fallback: (HealthToday?, Date?)) {
        let usable = usableSeed(cached)
        guard let value = usable.0 else { return ((nil, nil), (nil, nil)) }
        return value.date == today ? (usable, (nil, nil)) : ((nil, nil), usable)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try? c.decodeIfPresent(Int.self, forKey: .schema)
        date = try c.decode(String.self, forKey: .date)
        func section<T: Decodable>(_ key: CodingKeys) -> HealthSection<T> {
            (try? c.decode(HealthSection<T>.self, forKey: key)) ?? .unavailable(error: "missing_section", reason: nil)
        }
        recovery = section(.recovery)
        advice   = section(.advice)
        normals  = section(.normals)
        energy   = section(.energy)
    }
}

struct HealthTodayRecovery: Decodable {
    let score: Int?
    let verdict: String?    // "go" | "moderate" | "rest" | nil — clé serveur (couleur de l'anneau)
    let verdictLabel: String?
    let normalText: String?
    let yesterday: Double?
    let yesterdayText: String?
    let weighs: [String]
    let holds: [String]
    let reason: String?     // sans score : raison explicite (ex. no_core_signal)
    let text: String?       // sans score : phrase du serveur

    /// Au moins une ligne à afficher (sinon la carte est masquée).
    var hasContent: Bool {
        score != nil || verdictLabel != nil || text != nil || !weighs.isEmpty || !holds.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case score, verdict, yesterday, weighs, holds, reason, text
        case verdictLabel  = "verdict_label"
        case normalText    = "normal_text"
        case yesterdayText = "yesterday_text"
    }
}

struct HealthTodayAdvice: Decodable {
    let advice: [HealthAdviceItem]
    let missingData: [HealthMissingItem]    // rédigé par le serveur (schema 3)
    let trainingToday: Bool
    let correlationsAvailable: Bool
    let adviceEmptyText: String?    // texte serveur affiché tel quel quand advice est vide

    /// Au moins une ligne à afficher : un conseil, ou le texte « zéro conseil » du serveur.
    var hasContent: Bool { !advice.isEmpty || adviceEmptyText != nil }

    enum CodingKeys: String, CodingKey {
        case advice
        case adviceEmptyText       = "advice_empty_text"
        case missingData           = "missing_data"
        case trainingToday         = "training_today"
        case correlationsAvailable = "correlations_available"
    }
}

/// Donnée manquante rédigée par le serveur : texte affiché tel quel ; action = destination
/// de l'app (« meals », « checkin ») ou nil (pas de bouton).
struct HealthMissingItem: Decodable, Equatable {
    let code: String
    let text: String
    let action: String?
}

struct HealthAdviceItem: Decodable {
    let ruleId: String
    let priority: Int
    let indicator: String?
    let title: String
    let why: String
    let sources: [String]
    let correlationIds: [String]?

    enum CodingKeys: String, CodingKey {
        case priority, indicator, title, why, sources
        case ruleId         = "rule_id"
        case correlationIds = "correlation_ids"
    }
}

struct HealthTodayNormals: Decodable {
    let items: [HealthNormalItem]

    var hasContent: Bool { !items.isEmpty }
}

struct HealthNormalItem: Decodable {
    let key: String
    let name: String
    let unit: String
    let status: String?        // "below" | "within" | "above" | nil
    let tone: String?          // "favorable" | "unfavorable" | "neutral" — décidé par le serveur
    let statusText: String?
    let valueText: String?
    let normalText: String?
    let bandText: String?      // « normale 28–67 ms » | « cible 180 g » — affiché tel quel
    // Nombres pour dessiner la bande uniquement (jamais affichés tels quels).
    let value: Double?
    let low: Double?
    let high: Double?
    let scaleMin: Double?
    let scaleMax: Double?

    enum CodingKeys: String, CodingKey {
        case key, name, unit, status, tone, value, low, high
        case statusText = "status_text"
        case valueText  = "value_text"
        case normalText = "normal_text"
        case bandText   = "band_text"
        case scaleMin   = "scale_min"
        case scaleMax   = "scale_max"
    }
}

// MARK: - Écran Indicateur (lot 6g) — /api/health/indicator/<key>?days=7|30|90

/// Navigation depuis une ligne de « Comparé à ta normale ».
struct HealthIndicatorRoute: Hashable {
    let key: String
    let name: String
}

struct HealthIndicatorPoint: Decodable, Identifiable {
    let date: String
    let value: Double?
    let low: Double?       // normale de CE jour (nil = pas encore de normale)
    let high: Double?
    let mean: Double?
    let status: String?
    var id: String { date }
}

struct HealthIndicatorChart: Decodable {
    let series: [HealthIndicatorPoint]
    let scaleMin: Double?
    let scaleMax: Double?

    enum CodingKeys: String, CodingKey {
        case series
        case scaleMin = "scale_min"
        case scaleMax = "scale_max"
    }
}

struct HealthIndicatorStat: Decodable {
    let label: String
    let valueText: String

    enum CodingKeys: String, CodingKey {
        case label
        case valueText = "value_text"
    }
}

struct HealthIndicatorAdvice: Decodable {
    let items: [HealthAdviceItem]
    let emptyText: String

    enum CodingKeys: String, CodingKey {
        case items
        case emptyText = "empty_text"
    }
}

struct HealthIndicatorDrivers: Decodable {
    let title: String
    let items: [CorrelationInsight]
    let emptyText: String

    enum CodingKeys: String, CodingKey {
        case title, items
        case emptyText = "empty_text"
    }
}

struct HealthIndicator: Decodable {
    let key: String
    let name: String
    let days: Int
    let today: HealthNormalItem      // la ligne exacte de /api/health/today
    let deltaText: String?           // today.delta_text : « 14 ms sous ta normale » (nil dans la normale)
    let chart: HealthIndicatorChart
    let stats: [HealthIndicatorStat]
    let advice: HealthSection<HealthIndicatorAdvice>
    let drivers: HealthSection<HealthIndicatorDrivers>

    private enum CodingKeys: String, CodingKey { case key, name, days, today, chart, stats, advice, drivers }
    private enum TodayKeys: String, CodingKey { case deltaText = "delta_text" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decode(String.self, forKey: .name)
        days = try c.decode(Int.self, forKey: .days)
        today = try c.decode(HealthNormalItem.self, forKey: .today)
        deltaText = try c.nestedContainer(keyedBy: TodayKeys.self, forKey: .today)
            .decodeIfPresent(String.self, forKey: .deltaText)
        chart = try c.decode(HealthIndicatorChart.self, forKey: .chart)
        stats = try c.decode([HealthIndicatorStat].self, forKey: .stats)
        func section<T: Decodable>(_ key: CodingKeys) -> HealthSection<T> {
            (try? c.decode(HealthSection<T>.self, forKey: key)) ?? .unavailable(error: "missing_section", reason: nil)
        }
        advice = section(.advice)
        drivers = section(.drivers)
    }
}

struct HealthTodayEnergy: Decodable {
    let state: String          // "ok" | "no_meals" | "error"
    let title: String
    let detail: String?
    let reason: String?
    let balance: Int?          // nil sans repas : aucun score, aucun bilan inventé
}
