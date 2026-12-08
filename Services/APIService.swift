import Foundation
import Combine
import OSLog

// MARK: - Authenticated URLSession
extension URLSession {
    /// Injects Authorization header on every request. Use instead of URLSession.shared.
    static let authed: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = ["Authorization": "Bearer \(APIConfig.apiKey)"]
        config.timeoutIntervalForRequest = 15
        // Défaut Apple iOS = 4 connexions/host — trop bas pour le dashboard Santé
        // qui charge 12 endpoints en parallèle. Bumped à 12 pour libérer le
        // parallélisme réel côté client (gain mesuré : 2.17s → 1.69s).
        config.httpMaximumConnectionsPerHost = 12
        #if DEBUG
        if AppEnvironment.isRunningUnitTests {
            config.protocolClasses = [UnitTestURLProtocol.self] + (config.protocolClasses ?? [])
        }
        #endif
        return URLSession(configuration: config)
    }()
}

#if DEBUG
/// Point d'injection réseau des tests unitaires — DEBUG + XCTest uniquement, absent du build Release.
/// Branché sur `URLSession.authed` (session déjà créée au lancement de l'hôte : un
/// `URLProtocol.registerClass` côté test ne l'atteint pas). Sans `handler`, `canInit` répond
/// false : la requête suit le chemin actuel (hôte tests.invalid → échec), comportement inchangé.
final class UnitTestURLProtocol: URLProtocol {
    /// Défini par un test, remis à nil en fin de test. Lu depuis le thread de chargement d'URLSession.
    nonisolated(unsafe) static var handler: ((URLRequest) -> (status: Int, body: Data))?

    override class func canInit(with request: URLRequest) -> Bool { handler != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif

// MARK: - API Errors
extension APIError {
    /// Message affiché à l'utilisateur pour une mutation refusée : le message du serveur
    /// tel quel (ex. 409 « séance déjà entamée »), sinon un libellé réseau.
    static func userMessage(for error: Error) -> String {
        if let api = error as? APIError, case .serverError(_, let msg) = api, !msg.isEmpty {
            return msg
        }
        if let url = error as? URLError, url.code == .notConnectedToInternet {
            return "Hors ligne — réessaie quand tu es en ligne"
        }
        return "Erreur réseau — réessaie"
    }
}

enum APIError: LocalizedError {
    case serverError(Int, String)
    case queuedOffline  // mutation enqueued — not a failure, just deferred
    case invalidURL(path: String)
    case decodingFailed(endpoint: String, error: Error)
    var errorDescription: String? {
        switch self {
        case .serverError(_, let msg): return msg
        case .queuedOffline: return "Enregistré hors-ligne — sera synchronisé à la reconnexion."
        case .invalidURL(let path): return "URL invalide — \(path)"
        case .decodingFailed(let endpoint, _): return "Données incompatibles sur \(endpoint) — mise à jour requise"
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  WORKOUT      APIService+Workout.swift
//  PROFILE      APIService+Profile.swift
//  NUTRITION    APIService+Nutrition.swift
//  CARDIO       APIService+Cardio.swift
//  WELLNESS     APIService+Wellness.swift
//  MENTAL       APIService+Mental.swift
//  SLEEP        APIService+Sleep.swift
// ─────────────────────────────────────────────────────────────────────────────

/// Planning effectif résolu par le serveur (planner.effective_days) : par date et
/// créneau, séance effective (changement daté sinon planning hebdo), séance du
/// planning hebdo, et « modifié ». Semaine courante + suivante (lun → dim+7).
struct EffectiveSlot: Codable, Equatable {
    let session: String?
    let planned: String?
    let modified: Bool
    /// Lot 5 : une séance a été enregistrée sur ce créneau ce jour-là (false pour un jour
    /// futur ; nil = inconnu, lecture serveur illisible ou payload ancien).
    var done: Bool? = nil
    /// Séance du programme réellement faite (même règle que le volume) ; nil sinon.
    var actual: String? = nil
}

struct EffectiveDay: Codable, Equatable {
    let date: String
    let day: String
    let morning: EffectiveSlot
    let evening: EffectiveSlot
}

struct EffectiveWeek: Codable, Equatable {
    let start: String
    let end: String
    let days: [EffectiveDay]

    func day(on date: Date) -> EffectiveDay? {
        let iso = DateFormatter.isoDate.string(from: date)
        return days.first { $0.date == iso }
    }
}

/// Planning du programme actif pour l'affichage. « Quelle séance tel jour » =
/// semaine effective du serveur ; hors de sa fenêtre (où aucun changement daté
/// n'est accepté), le planning hebdomadaire est exact.
struct DashboardPlan: Codable {
    struct Programme: Codable {
        let active_program_id: String
        let current_program_id: String
        let schedule: [String: String]
        let full_program: [String: [String: SafeString]]
        /// nil pour un programme consulté non actif (pas de « séance du jour »).
        var effective_week: EffectiveWeek? = nil

        var isActive: Bool {
            !active_program_id.isEmpty && active_program_id == current_program_id
        }

        func matches(_ other: Programme) -> Bool {
            active_program_id == other.active_program_id && other.isActive &&
            schedule == other.schedule && effective_week == other.effective_week &&
            full_program.mapValues { $0.mapValues(\.value) } ==
                other.full_program.mapValues { $0.mapValues(\.value) }
        }
    }

    let programme: Programme
    let eveningSchedule: [String: String]

    func morning(on date: Date) -> String {
        if let day = programme.effective_week?.day(on: date) { return validSession(day.morning.session) ?? "Repos" }
        return validSession(programme.schedule[TrainingDoctrine.dayName(on: date)]) ?? "Repos"
    }

    func evening(on date: Date) -> String? {
        if let day = programme.effective_week?.day(on: date) { return validSession(day.evening.session) }
        return validSession(eveningSchedule[TrainingDoctrine.dayName(on: date)])
    }

    /// Le créneau diffère du planning hebdomadaire ce jour-là (changement daté).
    func isModified(on date: Date, evening: Bool = false) -> Bool {
        guard let day = programme.effective_week?.day(on: date) else { return false }
        return evening ? day.evening.modified : day.morning.modified
    }

    private func validSession(_ name: String?) -> String? {
        guard let name, !name.isEmpty, name != "Repos", programme.full_program[name] != nil else { return nil }
        return name
    }
}

/// Strict wire projection for the lightweight route. Legacy Programme remains
/// unchanged for other consumers and for explicitly detected older backends.
/// Incohérence de données du contexte (jamais une panne réseau).
enum DashboardContextError: LocalizedError, Equatable {
    /// Le planning cite des séances absentes du programme actif (ex. programme créé et
    /// activé sans son planning, 23 nov 2026).
    case planningMismatch
    /// Version ou date du contexte inattendues.
    case incompatible
    /// Aucun programme actif (409 no_active_program) ou programme actif introuvable (404).
    case noActiveProgram

    var errorDescription: String? {
        switch self {
        case .planningMismatch: return "Ton planning ne correspond pas au programme actif."
        case .incompatible:     return "Données incompatibles — mise à jour requise."
        case .noActiveProgram:  return "Aucun programme actif."
        }
    }

    /// Réponse non-2xx de /api/dashboard_context qui signale un état de programme (et non une panne).
    static func fromContextResponse(status: Int, body: Data) -> DashboardContextError? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let code = json["error"] as? String else { return nil }
        switch (status, code) {
        case (409, "no_active_program"), (404, "active_program_not_found"): return .noActiveProgram
        default: return nil
        }
    }
}

struct DashboardContextRead: Decodable {
    let schema_version: Int
    let date: String
    let active_program_id: String
    let current_program_id: String
    let schedule: [String: String]
    let evening_schedule: [String: String]
    let full_program: [String: [String: String]]
    let session_order: [String]
    let exercise_order: [String: [String]]
    let effective_week: EffectiveWeek

    var programme: DashboardPlan.Programme {
        .init(active_program_id: active_program_id, current_program_id: current_program_id,
              schedule: schedule, full_program: full_program.mapValues { $0.mapValues(SafeString.init) },
              effective_week: effective_week)
    }
    func validate(date expectedDate: String) throws {
        let days = Set(["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"])
        // Avant : un seul URLError(.cannotParseResponse) pour tout → « Connexion impossible
        // -1017 » sur une simple incohérence de planning.
        guard schema_version == 1, date == expectedDate else { throw DashboardContextError.incompatible }
        guard programme.isActive,
              Set(session_order) == Set(full_program.keys), session_order.count == full_program.count,
              Set(exercise_order.keys) == Set(full_program.keys),
              full_program.allSatisfy({ name, exercises in
                  !name.isEmpty && exercises.keys.allSatisfy { !$0.isEmpty } &&
                  Set(exercise_order[name] ?? []) == Set(exercises.keys) &&
                  exercise_order[name]?.count == exercises.count
              }),
              [schedule, evening_schedule].allSatisfy({ slots in
                  Set(slots.keys).isSubset(of: days) && slots.values.allSatisfy {
                      $0 == "Repos" || full_program[$0] != nil
                  }
              }) else { throw DashboardContextError.planningMismatch }
    }
    func matches(_ other: Self) -> Bool {
        programme.matches(other.programme) && date == other.date &&
        evening_schedule == other.evening_schedule && session_order == other.session_order &&
        exercise_order == other.exercise_order
    }
}

private enum DashboardContextReadError: Error { case routeUnavailable }
private struct DashboardContextSnapshot {
    let programme: DashboardPlan.Programme
    let light: DashboardContextRead?
    func matches(_ other: Self) -> Bool {
        guard programme.matches(other.programme) else { return false }
        switch (light, other.light) {
        case (nil, nil): return true // The unchanged legacy validation contract.
        case let (a?, b?): return a.matches(b)
        default: return false
        }
    }
}

enum DashboardLoadMode {
    case initial
    case refresh
}

/// Loading state separated from data so views that only read dashboard
/// don't re-render when isLoading/isSlow/error toggle during fetchDashboard.
@MainActor
final class APILoadingState: ObservableObject {
    static let shared = APILoadingState()
    private init() {}
    @Published var isLoading = false
    @Published var isRefreshing = false
    @Published var isSlow = false
    @Published var error: String?
    /// L'erreur pleine page est un état de programme / planning (pas une panne réseau).
    @Published var contextIssue: DashboardContextError?

    /// Message lisible en français ; jamais le texte système brut (« The operation
    /// couldn't be completed… »).
    static func message(for error: Error) -> String {
        if let context = error as? DashboardContextError { return context.errorDescription ?? "" }
        if error is DecodingError { return "Données incompatibles — mise à jour requise." }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet?, .dataNotAllowed?: return "Pas de connexion internet."
        case .timedOut?:                                 return "Le serveur met trop de temps à répondre — réessaie."
        case .networkConnectionLost?:                    return "Connexion interrompue — réessaie."
        case .cannotFindHost?, .cannotConnectToHost?, .dnsLookupFailed?: return "Serveur injoignable — réessaie."
        case .badServerResponse?, .cannotParseResponse?: return "Réponse du serveur illisible — réessaie."
        default:                                         return "Une erreur est survenue — réessaie."
        }
    }
}

class APIService: ObservableObject {
    static let shared = APIService()

    let baseURL = APIConfig.base

    @Published var dashboard: DashboardData?
    @Published private(set) var dashboardPlan: DashboardPlan?
    @MainActor private var dashboardGeneration = 0
    @MainActor var dashboardContextVersion: Int { dashboardGeneration }
    @MainActor private var dashboardRequestRunning = false
    @MainActor private var dashboardPlanValidation: (generation: Int, date: String)?

    @MainActor func dashboardPlanIsCurrent(on date: Date) -> Bool {
        dashboardPlanValidation?.generation == dashboardGeneration
            && dashboardPlanValidation?.date == DateFormatter.isoDate.string(from: date)
            && dashboardPlan?.programme.isActive == true
    }
    @MainActor private var dashboardScope: (program: String, date: String)?
    private let dashboardDefaults: UserDefaults
    private static let dashboardPlanKey = "dashboard_active_weekly_plan_v1"
    /// Optimistic flag — set immediately when logSession is called (online OR offline queued).
    /// Prevents "Commencer la séance" from reappearing while the fresh dashboard is loading.
    @Published var sessionLoggedToday = false

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let logger = Logger(subsystem: "TrainingOS", category: "api")
    private var consecutiveDashboardFailures = 0
    private let cache: CacheService
    private let cacheTransport: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let cacheNow: @MainActor () -> Date
    private struct CacheRefreshContext: Equatable {
        let url: URL
        let date: String
        let program: String?
        let generation: Int
        let revision: UInt64
    }
    private struct CacheRefresh {
        let token: UUID
        let context: CacheRefreshContext
        let task: Task<Void, Never>
    }
    @MainActor private var cacheRefreshes: [String: CacheRefresh] = [:]
    init(dashboardDefaults: UserDefaults = .standard, cache: CacheService = .shared,
         cacheTransport: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
             try await URLSession.authed.data(for: $0)
         }, cacheNow: @escaping @MainActor () -> Date = { Date() }) {
        self.dashboardDefaults = dashboardDefaults
        self.cache = cache
        self.cacheTransport = cacheTransport
        self.cacheNow = cacheNow
        if let data = dashboardDefaults.data(forKey: Self.dashboardPlanKey),
           let plan = try? JSONDecoder().decode(DashboardPlan.self, from: data), plan.programme.isActive {
            dashboardPlan = plan
        }
    }

    private let baseHost: String = URL(string: APIConfig.base)?.host ?? ""
    private let baseScheme: String = URL(string: APIConfig.base)?.scheme ?? "https"

    // MARK: - Cache helper
    // Stratégie : cache-first (TTL respecté) + stale-while-revalidate sur expiration.
    // Le refresh background ne se déclenche QUE si le cache est périmé — pas à chaque hit.
    // Fraîcheur garantie par : TTL par clé (CacheService.ttls) + invalidation explicite post-mutation.
    @MainActor private func cacheRefreshContext(url: URL, key: String) -> CacheRefreshContext {
        .init(url: url, date: DateFormatter.isoDate.string(from: cacheNow()),
              program: dashboardPlan?.programme.active_program_id,
              generation: dashboardGeneration, revision: cache.revision(for: key))
    }

    // Exposes the owned task internally so focused tests can await cleanup without sleeps.
    @MainActor func cacheRefreshTask(for key: String) -> Task<Void, Never>? {
        cacheRefreshes[key]?.task
    }

    @MainActor func fetchWithCache(url: URL, key: String, forceRefresh: Bool = false) async throws -> Data {
        try await fetchWithCacheDated(url: url, key: key, forceRefresh: forceRefresh).data
    }

    /// Comme fetchWithCache, avec la date des données quand elles ne sont pas du jour.
    /// Cache (mémoire ou disque, frais ou périmé) enregistré un autre jour, heure de Montréal :
    /// réseau d'abord ; si l'appel échoue, ce cache est renvoyé avec `otherDay` = sa date
    /// d'enregistrement, jamais présenté comme celui d'aujourd'hui. `otherDay` nil = du jour.
    @MainActor func fetchWithCacheDated(url: URL, key: String,
                                        forceRefresh: Bool = false) async throws -> (data: Data, otherDay: Date?) {
        let context = cacheRefreshContext(url: url, key: key)
        if let flight = cacheRefreshes[key], flight.context != context {
            flight.task.cancel()
            cacheRefreshes.removeValue(forKey: key)
        }
        // forceRefresh : bypass TOTAL du cache côté client. Appel réseau direct
        // qui LÈVE en cas d'échec (contrat `load(seed:savedAt:)` : la closure
        // réseau doit lever ; stale est servi via `seed` par l'appelant). En
        // cas de succès, on hydrate le cache pour les autres consommateurs.
        if forceRefresh {
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await cacheTransport(req)
            guard (200...299).contains((response as? HTTPURLResponse)?.statusCode ?? 0) else {
                throw URLError(.badServerResponse)
            }
            if cacheRefreshContext(url: url, key: key) == context {
                cache.save(data, for: key, ifRevision: context.revision)
            }
            return (data, nil)
        }
        if let savedAt = cache.savedAt(for: key), !Calendar.mtl.isDate(savedAt, inSameDayAs: cacheNow()) {
            let old = cache.load(for: key) ?? cache.loadIncludingStale(for: key).data
            do {
                return (try await fetchWithCacheDated(url: url, key: key, forceRefresh: true).data, nil)
            } catch {
                let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
                guard !cancelled, let old else { throw error }
                return (old, savedAt)
            }
        }
        if let cached = cache.load(for: key) {
            return (cached, nil)
        }
        // Expired: serve stale data immediately + background refresh — never block
        let (stale, _, _) = cache.loadIncludingStale(for: key)
        if let stale {
            if cacheRefreshes[key] == nil {
                let token = UUID()
                let task = Task(priority: .utility) { [weak self] in
                    guard let self else { return }
                    defer {
                        if self.cacheRefreshes[key]?.token == token {
                            self.cacheRefreshes.removeValue(forKey: key)
                        }
                    }
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 15
                    req.cachePolicy = .reloadIgnoringLocalCacheData
                    if let (fresh, resp) = try? await self.cacheTransport(req),
                       !Task.isCancelled,
                       self.cacheRefreshes[key]?.token == token,
                       self.cacheRefreshContext(url: url, key: key) == context,
                       (200...299).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) {
                        self.cache.save(fresh, for: key, ifRevision: context.revision)
                    }
                }
                cacheRefreshes[key] = CacheRefresh(token: token, context: context, task: task)
            }
            return (stale, nil)
        }
        // No cache at all: foreground fetch (first launch or after explicit clear)
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await cacheTransport(req)
        guard (200...299).contains((response as? HTTPURLResponse)?.statusCode ?? 0) else {
            throw URLError(.badServerResponse)
        }
        if cacheRefreshContext(url: url, key: key) == context {
            cache.save(data, for: key, ifRevision: context.revision)
        }
        return (data, nil)
    }

    /// Lecture synchrone du cache (frais OU stale, peu importe) + decode, pour
    /// alimenter le `seed` d'un `Loadable`. `savedAt` permet au bandeau top
    /// d'afficher « données d'il y a X ». Renvoie `(nil, nil)` si le cache
    /// est absent ou si le decode échoue (ex. ancien format après migration).
    @MainActor func cachedSeed<T: Decodable>(for key: String, as type: T.Type) -> (T?, Date?) {
        let (data, _, savedAt) = cache.loadIncludingStale(for: key)
        guard let data, let value = try? Self.decoder.decode(T.self, from: data) else {
            return (nil, nil)
        }
        return (value, savedAt)
    }

    // Variante décodée avec self-healing sur cache empoisonné :
    // un 200 avec body indécodable (ex : ancien fantôme backend {"error": ...})
    // est mis en cache par fetchWithCache. Ici on tente le decode ; s'il throw,
    // on clear (mémoire + disque) et on refetch le réseau une fois. Adoption
    // opt-in — les callers qui veulent le filet migrent, les autres restent.
    @MainActor func fetchWithCacheDecoded<T: Decodable>(url: URL, key: String, as type: T.Type) async throws -> T {
        let data = try await fetchWithCache(url: url, key: key)
        do {
            return try APIService.decoder.decode(T.self, from: data)
        } catch {
            cache.clear(for: key)
            let fresh = try await fetchWithCache(url: url, key: key)
            return try APIService.decoder.decode(T.self, from: fresh)
        }
    }

    // MARK: - URL Builder
    func buildURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        var components = URLComponents()
        components.scheme = baseScheme
        components.host = baseHost
        components.path = path
        if !queryItems.isEmpty { components.queryItems = queryItems }
        guard let url = components.url else { throw APIError.invalidURL(path: path) }
        return url
    }

    // MARK: - Offline-safe POST helper
    // Every mutation goes through this. If the network call fails (offline),
    // the payload is saved as a PendingMutation and replayed by SyncManager
    // when connectivity returns.
    // Returns non-nil Data on a successful server response.
    // Returns nil when the mutation was queued offline (not an error).
    // Throws APIError.serverError on 4xx/5xx, or URLError on bad config.
    func offlinePost(endpoint: String, method: String = "POST", payload: [String: Any],
                     transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil,
                     enqueue: ((String, String, [String: Any]) -> Void)? = nil) async throws -> Data? {
        guard let url = URL(string: APIConfig.base + endpoint) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod      = method
        req.timeoutInterval = 15
        req.setValue("Bearer \(APIConfig.apiKey)", forHTTPHeaderField: "Authorization")
        if method != "DELETE" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        }
        do {
            let (data, response): (Data, URLResponse)
            if let transport { (data, response) = try await transport(req) }
            else { (data, response) = try await URLSession.authed.data(for: req) }
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                let parsed = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                let msg = parsed["message"] as? String ?? parsed["error"] as? String
                throw APIError.serverError(http.statusCode, msg ?? "HTTP \(http.statusCode)")
            }
            return data
        } catch let err as APIError {
            throw err
        } catch {
            await MainActor.run {
                if let enqueue { enqueue(endpoint, method, payload) }
                else { SyncManager.shared.enqueue(endpoint: endpoint, method: method, payload: payload) }
            }
            return nil  // nil = queued offline, distinct from any server response
        }
    }

    /// Additive correlated path. Construct JSON once; queue/replay keep these bytes.
    /// delivered transport is NOT a business response ACK or recovery ACK.
    func offlinePostCorrelated(endpoint: String, method: String = "POST", payload: [String: Any],
                               operationKey: OfflineOperationKey,
                               manager: SyncManager? = nil,
                               transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil) async throws -> CorrelatedOfflinePostOutcome {
        let bytes = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let sync = await MainActor.run { manager ?? SyncManager.shared }
        return try await sync.postCorrelated(endpoint: endpoint, method: method, payloadData: bytes,
                                             operationKey: operationKey, transport: transport)
    }

    // MARK: - Dashboard
    @MainActor func publishActivePlanningChange() {
        // Drop in-flight Dashboard responses, but retain the visible plan until
        // its replacement is validated. This event concerns active planning only.
        dashboardGeneration += 1
        dashboardRequestRunning = false
        NotificationCenter.default.post(name: .activeProgrammePlanningDidChange, object: nil)
        Task { await self.fetchDashboard(mode: .refresh) }
    }

    /// Root Séance tab only. Other execution owners keep their existing loaders.
    /// La séance est celle du planning effectif (hebdo + changements datés), résolue
    /// par le serveur : jamais de relecture avec un sélecteur `session_name`.
    @MainActor func fetchCurrentPlannedSeance(
        date: Date,
        transport: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.authed.data(for: $0) }
    ) async throws -> (program: String, data: SeanceData) {
        let day = DateFormatter.isoDate.string(from: date)
        func read<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
            var request = URLRequest(url: try buildURL(path: path, queryItems: query), cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = 15
            let (bytes, response) = try await transport(request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
            return try JSONDecoder().decode(T.self, from: bytes)
        }
        let before: DashboardPlan.Programme = try await read("/api/programme_data")
        guard before.isActive else { throw URLError(.cancelled) }
        let query = [URLQueryItem(name: "date", value: day), URLQueryItem(name: "program_id", value: before.active_program_id)]
        let result: SeanceData = try await read("/api/seance_data", query: query)
        let after: DashboardPlan.Programme = try await read("/api/programme_data")
        guard before.matches(after), result.todayDate == day else { throw URLError(.cancelled) }
        return (before.active_program_id, result)
    }

    /// Activation/deletion invalidates context, not a routine refresh. Old requests
    /// cannot republish their results after this boundary.
    @MainActor func invalidateDashboardContext() {
        dashboardGeneration += 1
        dashboardRequestRunning = false
        dashboardScope = nil
        dashboard = nil
        dashboardPlan = nil
        sessionLoggedToday = false
        dashboardDefaults.removeObject(forKey: Self.dashboardPlanKey)
        APILoadingState.shared.isLoading = false
        APILoadingState.shared.isRefreshing = false
        APILoadingState.shared.isSlow = false
        APILoadingState.shared.error = nil
        APILoadingState.shared.contextIssue = nil
    }

    @discardableResult
    @MainActor func fetchDashboard(
        mode: DashboardLoadMode = .initial,
        now: () -> Date = { Date() },
        transport: @escaping (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.authed.data(for: $0) }
    ) async -> Bool {
        guard !dashboardRequestRunning else { return false }
        dashboardRequestRunning = true
        dashboardGeneration += 1
        let generation = dashboardGeneration
        let date = DateFormatter.isoDate.string(from: now())
        // Retain only certified metrics for this day. Refresh never tears down a
        // coherent ScrollView; initial load alone uses the empty/loading branch.
        if dashboardScope?.date != date { dashboard = nil; dashboardScope = nil }
        // A refresh has its own activity state. Only an initial load (or a
        // refresh without any usable content) can request the loading surface.
        APILoadingState.shared.isRefreshing = mode == .refresh
        APILoadingState.shared.isLoading = mode == .initial || (dashboard == nil && dashboardPlan == nil)
        APILoadingState.shared.isSlow = false
        APILoadingState.shared.error = nil
        APILoadingState.shared.contextIssue = nil
        defer {
            if generation == dashboardGeneration {
                dashboardRequestRunning = false
                APILoadingState.shared.isLoading = false
                APILoadingState.shared.isRefreshing = false
                APILoadingState.shared.isSlow = false
            }
        }
        func current() -> Bool {
            generation == dashboardGeneration && date == DateFormatter.isoDate.string(from: now()) && !Task.isCancelled
        }
        func read<T: Decodable>(_ path: String, dated: Bool = false) async throws -> T {
            let url = try buildURL(path: path, queryItems: dated ? [URLQueryItem(name: "date", value: date)] : [])
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = 15
            let (data, response) = try await transport(request)
            try Task.checkCancellation()
            // Only Flask's known route-missing response establishes absence.
            // Domain 404s, auth errors, malformed JSON and outages never downgrade.
            if path == "/api/dashboard_context",
               (response as? HTTPURLResponse)?.statusCode == 404,
               let body = try? JSONSerialization.jsonObject(with: data) as? [String: String],
               body == ["error": "The requested URL was not found on the server. If you entered the URL manually please check your spelling and try again."] {
                throw DashboardContextReadError.routeUnavailable
            }
            if path == "/api/dashboard_context", let http = response as? HTTPURLResponse,
               let issue = DashboardContextError.fromContextResponse(status: http.statusCode, body: data) {
                throw issue
            }
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
        var useLegacyContext = false
        func context(allowFallback: Bool = false) async throws -> DashboardContextSnapshot {
            if useLegacyContext {
                let value: DashboardPlan.Programme = try await read("/api/programme_data")
                return .init(programme: value, light: nil)
            }
            do {
                let value: DashboardContextRead = try await read("/api/dashboard_context", dated: true)
                try value.validate(date: date)
                return .init(programme: value.programme, light: value)
            } catch DashboardContextReadError.routeUnavailable where allowFallback {
                // Pin this load to legacy; C/E still issue fresh, heavy validations.
                useLegacyContext = true
                return try await context()
            }
        }
        do {
            let beforeContext = try await context(allowFallback: true)
            let before = beforeContext.programme
            guard current(), before.isActive else { return false }
            if dashboardScope?.program != before.active_program_id {
                dashboard = nil; dashboardScope = nil
            }
            if dashboardPlan?.programme.active_program_id != before.active_program_id {
                dashboardPlan = nil
                dashboardDefaults.removeObject(forKey: Self.dashboardPlanKey)
            }
            enum InitialRead {
                case plan(Result<(DashboardPlan, DashboardContextSnapshot), Error>)
                case metrics(Result<DashboardData, Error>)
            }
            // Metrics need the explicit date and the active-program snapshot, not
            // the evening plan. Keep both validation fences around the reads.
            let metrics: Result<DashboardData, Error>? = await withTaskGroup(of: InitialRead.self) { group in
                group.addTask { @MainActor in
                    do {
                        let evening: [String: String] = try await read("/api/evening_schedule")
                        let after = try await context()
                        return .plan(.success((DashboardPlan(programme: after.programme, eveningSchedule: evening), after)))
                    } catch { return .plan(.failure(error)) }
                }
                group.addTask { @MainActor in
                    do { return .metrics(.success(try await read("/api/dashboard", dated: true))) }
                    catch { return .metrics(.failure(error)) }
                }
                var result: Result<DashboardData, Error>?
                for await value in group {
                    // A newer request may be running inside a transport callback.
                    // Superseding this generation must not cancel that new owner.
                    guard current() else { continue }
                    switch value {
                    case .plan(.success(let (plan, afterContext))):
                        guard beforeContext.matches(afterContext),
                              afterContext.light == nil || afterContext.light?.evening_schedule == plan.eveningSchedule else {
                            invalidateDashboardContext(); group.cancelAll(); return nil
                        }
                        dashboardPlanValidation = (generation, date)
                        dashboardPlan = plan
                        if let data = try? JSONEncoder().encode(plan) {
                            dashboardDefaults.set(data, forKey: Self.dashboardPlanKey)
                        }
                    case .plan(.failure(let error)):
                        group.cancelAll(); return .failure(error)
                    case .metrics(let response): result = response
                    }
                }
                return result
            }
            guard current(), let metrics else { return false }
            let decoded = try metrics.get()
            let finalContext = try await context()
            guard current() else { return false }
            guard beforeContext.matches(finalContext) else { invalidateDashboardContext(); return false }
            guard decoded.todayDate == date else { throw URLError(.badServerResponse) }
            dashboardScope = (before.active_program_id, date)
            dashboard = decoded
            sessionLoggedToday = decoded.alreadyLoggedToday
            consecutiveDashboardFailures = 0
            NotificationScheduler.shared.scheduleMorningNotification(for: decoded)
            return true
        } catch {
            guard current(), !(error is CancellationError),
                  (error as? URLError)?.code != .cancelled else { return false }
            // Full-page failure is only appropriate without prior coherent data.
            if dashboard == nil {
                APILoadingState.shared.error = APILoadingState.message(for: error)
                let issue = error as? DashboardContextError
                APILoadingState.shared.contextIssue = issue == .incompatible ? nil : issue
            }
            return false
        }
    }

    // MARK: - Coach Memory (server-side sync)

    func fetchCoachMemory() async throws -> [[String: Any]] {
        let url = try buildURL(path: "/api/coach/memory")
        let (data, resp) = try await URLSession.authed.data(for: URLRequest(url: url))
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.serverError(http.statusCode, "fetchCoachMemory HTTP \(http.statusCode)")
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["entries"] as? [[String: Any]] ?? []
    }

    func saveCoachMemory(_ entries: [[String: Any]]) async throws {
        let url = try buildURL(path: "/api/coach/memory")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["entries": entries])
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.authed.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw APIError.serverError(http.statusCode, msg ?? "saveCoachMemory HTTP \(http.statusCode)")
        }
    }
}
