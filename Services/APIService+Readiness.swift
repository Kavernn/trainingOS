import Foundation
import UserNotifications

struct ReadinessHistoryPoint: Decodable, Identifiable {
    let date: String
    let score: Int
    var id: String { date }
}

struct ReadinessHistoryResponse: Decodable {
    let history: [ReadinessHistoryPoint]
}

extension APIService {
    /// Synchronise le flag deload_active en UserDefaults depuis le serveur.
    /// Annule immédiatement les notifs culpabilisantes si le deload vient de s'activer.
    ///
    /// Lève maintenant au lieu d'avaler les erreurs : ce side-effect (UserDefaults
    /// + cancel notifs) doit remonter côté caller qui choisit (log-only
    /// documenté, ou retry). Avant : 4 try? cascadés + return false silencieux.
    @discardableResult
    func syncDeloadFlag() async throws -> Bool {
        let url = try buildURL(path: "/api/deload/status")
        let (data, response) = try await URLSession.authed.data(from: url)
        guard (200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0) else {
            throw URLError(.badServerResponse)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        let active = json["active"] as? Bool ?? false
        let wasActive = UserDefaults.standard.bool(forKey: "deload_active")
        UserDefaults.standard.set(active, forKey: "deload_active")
        if active && !wasActive {
            NotificationService.cancelDeloadNotifications()
        }
        return active
    }

    func fetchDeloadStatus() async throws -> DeloadStatus {
        guard let url = try? buildURL(path: "/api/deload/status") else { throw APIError.invalidURL(path: "/api/deload/status") }
        let data = try await URLSession.authed.data(from: url).0
        return try APIService.decoder.decode(DeloadStatus.self, from: data)
    }

    func activateDeload(reason: String = "Repos volontaire", durationDays: Int = 7) async throws {
        guard let url = URL(string: "\(baseURL)/api/deload/activate") else { throw APIError.invalidURL(path: "/api/deload/activate") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["reason": reason, "duration_days": durationDays])
        let (data, resp) = try await URLSession.authed.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            // Même logique serveur que « je prends ma décharge » (lot 4) : on affiche SON message.
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw APIError.serverError(http.statusCode, msg ?? "Activation deload échouée : HTTP \(http.statusCode)")
        }
        UserDefaults.standard.set(true, forKey: "deload_active")
        NotificationService.cancelDeloadNotifications()

        // Cycle de vie deload : annule toute notif orpheline d'un deload précédent
        // puis programme confirmation + fin pour CETTE activation (gère aussi la modif de durée).
        NotificationService.cancelDeloadEndReminder()
        NotificationService.notifyDeloadActivated(durationDays: durationDays)
        NotificationService.scheduleDeloadEndReminder(durationDays: durationDays)
    }

    func deactivateDeload() async throws {
        guard let url = URL(string: "\(baseURL)/api/deload/deactivate") else { throw APIError.invalidURL(path: "/api/deload/deactivate") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (_, resp) = try await URLSession.authed.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw APIError.serverError(http.statusCode, "Désactivation deload échouée : HTTP \(http.statusCode)")
        }
        UserDefaults.standard.set(false, forKey: "deload_active")

        // Cleanup notif de fin — anti-fantôme si user désactive avant la date prévue.
        NotificationService.cancelDeloadEndReminder()
    }

    static let readinessCacheKey = "readiness"

    static func readinessHistoryCacheKey(days: Int = 14) -> String {
        "readiness_history_\(days)d"
    }

    func fetchReadiness(forceRefresh: Bool = false) async throws -> ReadinessResponse {
        let url  = try buildURL(path: "/api/readiness")
        let data = try await fetchWithCache(url: url, key: Self.readinessCacheKey, forceRefresh: forceRefresh)
        return try APIService.decoder.decode(ReadinessResponse.self, from: data)
    }

    // Lot 5e : écran Santé « Aujourd'hui » en un appel. Le cache disque sert de seed
    // (dernier résultat connu affiché immédiatement) ; l'écran relit toujours le réseau.
    static let healthTodayCacheKey = "health_today"

    func fetchHealthToday(forceRefresh: Bool = false) async throws -> HealthToday {
        let url  = try buildURL(path: "/api/health/today")
        let data = try await fetchWithCache(url: url, key: Self.healthTodayCacheKey, forceRefresh: forceRefresh)
        return try APIService.decoder.decode(HealthToday.self, from: data)
    }

    static func healthIndicatorCacheKey(_ key: String, days: Int) -> String { "health_indicator_\(key)_\(days)" }

    /// Écran Indicateur (lot 6g). Lève sur erreur (404 indicateur inconnu, 503 lecture impossible).
    func fetchHealthIndicator(key: String, days: Int, forceRefresh: Bool = false) async throws -> HealthIndicator {
        let url  = try buildURL(path: "/api/health/indicator/\(key)",
                                queryItems: [URLQueryItem(name: "days", value: String(days))])
        let data = try await fetchWithCache(url: url, key: Self.healthIndicatorCacheKey(key, days: days),
                                            forceRefresh: forceRefresh)
        return try APIService.decoder.decode(HealthIndicator.self, from: data)
    }

    static func healthJournalCacheKey(unit: String) -> String { "health_journal_\(unit)" }

    /// Onglet Journal (lot 7). Lève sur erreur ; poids rédigé par le serveur dans `unit` (kg | lbs).
    func fetchHealthJournal(unit: String, forceRefresh: Bool = false) async throws -> HealthJournal {
        let url  = try buildURL(path: "/api/health/journal",
                                queryItems: [URLQueryItem(name: "days", value: "30"),
                                             URLQueryItem(name: "unit", value: unit)])
        let data = try await fetchWithCache(url: url, key: Self.healthJournalCacheKey(unit: unit),
                                            forceRefresh: forceRefresh)
        return try APIService.decoder.decode(HealthJournal.self, from: data)
    }

    /// Carte Bonsoir (lot 5f C5) : otherDay = date du résultat quand il vient d'un autre jour (réseau KO).
    func fetchHealthTodayDated(forceRefresh: Bool = false) async throws -> (today: HealthToday, otherDay: Date?) {
        let url = try buildURL(path: "/api/health/today")
        let (data, otherDay) = try await fetchWithCacheDated(url: url, key: Self.healthTodayCacheKey,
                                                             forceRefresh: forceRefresh)
        return (try APIService.decoder.decode(HealthToday.self, from: data), otherDay)
    }

    func fetchReadinessHistory(days: Int = 14, forceRefresh: Bool = false) async throws -> [ReadinessHistoryPoint] {
        let url  = try buildURL(path: "/api/readiness/history",
                                queryItems: [URLQueryItem(name: "days", value: String(days))])
        let data = try await fetchWithCache(url: url, key: Self.readinessHistoryCacheKey(days: days), forceRefresh: forceRefresh)
        return try APIService.decoder.decode(ReadinessHistoryResponse.self, from: data).history
    }

    func fetchStreaks(date: String? = nil) async throws -> StreakResponse {
        let items: [URLQueryItem] = date.map { [URLQueryItem(name: "date", value: $0)] } ?? []
        let url  = try buildURL(path: "/api/stats/streaks", queryItems: items)
        let data = try await fetchWithCache(url: url, key: "streak_data")
        return try APIService.decoder.decode(StreakResponse.self, from: data)
    }
}
