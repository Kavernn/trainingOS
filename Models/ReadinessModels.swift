import Foundation

struct ReadinessResponse: Codable {
    // nil = données insuffisantes (aucun signal HRV / FC repos / sommeil / ressenti) :
    // jamais de score ni de verdict inventés (build 1a, contrat du build 1b).
    let score: Int?
    let verdict: String?         // "go" | "moderate" | "rest" | nil
    let why: String?             // nil = phrase absente ; jamais de texte inventé côté iOS
    let todaySession: String?
    // Commit 4 — baseline HRV unifiée : source unique = backend.
    let hrvStatus: HRVStatus?

    enum CodingKeys: String, CodingKey {
        case score, verdict, why
        case todaySession        = "today_session"
        case hrvStatus           = "hrv_status"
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
    /// Phrase du bandeau critique (zone rouge), rédigée par le serveur selon le verdict.
    let message:    String?

    enum CodingKeys: String, CodingKey {
        case score, zone, message
        case todayRmssd = "today_rmssd"
        case baseline7d = "baseline_7d"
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

struct HealthIndicatorComponent: Decodable {
    let key: String
    let side: String?          // "weighs" | "holds" | nil (pas de donnée aujourd'hui)
    let text: String
}

struct HealthIndicatorComponents: Decodable {
    let items: [HealthIndicatorComponent]
    let emptyText: String

    enum CodingKeys: String, CodingKey {
        case items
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
    let drivers: HealthSection<HealthIndicatorDrivers>?        // absent pour readiness (composants à la place)
    let components: HealthSection<HealthIndicatorComponents>?   // readiness seulement (lot 6i)

    private enum CodingKeys: String, CodingKey { case key, name, days, today, chart, stats, advice, drivers, components }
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
        drivers = c.contains(.drivers) ? section(.drivers) : nil
        components = c.contains(.components) ? section(.components) : nil
    }
}

struct HealthTodayEnergy: Decodable {
    let state: String          // "ok" | "no_meals" | "error"
    let title: String
    let detail: String?
    let reason: String?
    let balance: Int?          // nil sans repas : aucun score, aucun bilan inventé
}

// MARK: - Onglet Journal (lot 7) — /api/health/journal?days=30&unit=kg|lbs
//
// Sections indépendantes {data} ou {error, reason}. Textes du serveur affichés tels quels ;
// l'app traduit seulement tone → couleur.

struct HealthJournal: Decodable {
    let schema: Int?
    let date: String
    let tiles: HealthSection<HealthJournalTiles>
    let days: HealthSection<HealthJournalDays>
    let body: HealthSection<HealthJournalBody>
    let note: String?

    private enum CodingKeys: String, CodingKey { case schema, date, tiles, days, body, note }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try? c.decodeIfPresent(Int.self, forKey: .schema)
        date = try c.decode(String.self, forKey: .date)
        func section<T: Decodable>(_ key: CodingKeys) -> HealthSection<T> {
            (try? c.decode(HealthSection<T>.self, forKey: key)) ?? .unavailable(error: "missing_section", reason: nil)
        }
        tiles = section(.tiles)
        days  = section(.days)
        body  = section(.body)
        note  = try? c.decodeIfPresent(String.self, forKey: .note)
    }
}

struct HealthJournalTiles: Decodable {
    let title: String
    let items: [HealthJournalTile]
}

struct HealthJournalTile: Decodable, Identifiable {
    let key: String
    let indicatorKey: String
    let name: String
    let valueText: String?
    let deltaText: String?
    let tone: String?
    let reasonText: String?
    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, name, tone
        case indicatorKey = "indicator_key"
        case valueText    = "value_text"
        case deltaText    = "delta_text"
        case reasonText   = "reason_text"
    }
}

struct HealthJournalDays: Decodable {
    let items: [HealthJournalDay]
}

struct HealthJournalDay: Decodable, Identifiable {
    let date: String
    let dateText: String
    let summaryText: String
    let badges: [HealthJournalBadge]
    let editable: Bool
    var id: String { date }

    enum CodingKeys: String, CodingKey {
        case date, badges, editable
        case dateText    = "date_text"
        case summaryText = "summary_text"
    }
}

struct HealthJournalBadge: Decodable, Identifiable {
    let key: String
    let text: String
    let tone: String?
    var id: String { key }
}

struct HealthJournalBody: Decodable {
    let title: String
    let items: [HealthJournalBodyItem]
}

struct HealthJournalBodyItem: Decodable, Identifiable {
    let key: String
    let name: String
    let valueText: String?
    let dateText: String?
    let deltaText: String?
    let reasonText: String?
    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, name
        case valueText  = "value_text"
        case dateText   = "date_text"
        case deltaText  = "delta_text"
        case reasonText = "reason_text"
    }
}
