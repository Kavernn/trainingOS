import Foundation
import OSLog

private let workoutLogger = Logger(subsystem: "TrainingOS", category: "api+workout")

struct LogSessionResponse: Decodable {
    let success: Bool
}

/// Enveloppe du cache `hiit_data`. Exposée pour que le seed d'un
/// `Loadable<[HIITEntry]>` puisse decoder le payload stocké et
/// extraire `.hiitLog` côté appelant.
struct HIITDataResponse: Codable {
    let hiitLog: [HIITEntry]
    enum CodingKeys: String, CodingKey { case hiitLog = "hiit_log" }
}

/// Application response, NOT persistence acknowledgment. offlinePost does not expose
/// HTTP status here (including a theoretical final 3xx response with valid JSON).
enum SessionSaveOutcome {
    case serverResponse(LogSessionResponse)
    case queuedOffline

    static func fromOfflinePost(_ post: () async throws -> Data?) async throws -> SessionSaveOutcome {
        guard let data = try await post() else { return .queuedOffline }
        do {
            let response = try WorkoutResponseParser.session(data).legacyValue(message: "success=true required")
            return .serverResponse(response)
        } catch {
            throw APIError.decodingFailed(endpoint: "/api/log_session", error: error)
        }
    }
}

/// Local save status. Blocking failures throw instead of producing an accepted outcome.
enum ExerciseSaveOutcome {
    case confirmed(LogExerciseResponse)
    case queuedOffline

    /// Only offlinePost's nil (accepted by its queue) denotes queuedOffline.
    /// Keep transport/HTTP/local errors outside the decode catch so they propagate unchanged.
    static func fromOfflinePost(_ post: () async throws -> Data?) async throws -> ExerciseSaveOutcome {
        guard let data = try await post() else { return .queuedOffline }
        do {
            let response = try WorkoutResponseParser.exercise(data).legacyValue(
                message: "/api/log acknowledgment requires success=true")
            return .confirmed(response)
        } catch {
            workoutLogger.error("❌ logExercise response invalid: \(error, privacy: .public)")
            throw APIError.decodingFailed(endpoint: "/api/log", error: error)
        }
    }
}

// MARK: - Pure shared payload/response contracts

enum WorkoutPayloadBuilder {
    struct Summary: Equatable {
        let name: String
        let weight: Double
        let reps: String
        var occurrenceKey: String? = nil
    }

    static func summaries(_ resultsByIdentity: [String: ExerciseLogResult])
        -> (exos: [String], exerciseLogs: [[String: Any]]) {
        summaries(WorkoutCompletion.performed(resultsByIdentity).mapValues { Summary(name: $0.name, weight: $0.weight, reps: $0.reps, occurrenceKey: $0.occurrenceKey) })
    }

    static func summaries(_ resultsByIdentity: [String: Summary])
        -> (exos: [String], exerciseLogs: [[String: Any]]) {
        let results = resultsByIdentity.keys.sorted().compactMap { resultsByIdentity[$0] }
        return (results.map { "\($0.name) \($0.weight)lbs \($0.reps)" },
                results.map { value in
                    var log: [String: Any] = ["exercise": value.name, "weight": value.weight, "reps": value.reps]
                    if let key = value.occurrenceKey { log["occurrence_key"] = key }
                    return log
                })
    }

    static func exercise(exercise: String, weight: Double, reps: String, rpe: Double?,
                         sets: [[String: Any]], force: Bool, isSecond: Bool, isBonus: Bool,
                         equipmentType: String, painZone: String, notes: String,
                         date: String?, occurrenceKey: String? = nil,
                         barWeight: Double? = nil, cardComplete: Bool = false,
                         cardVariants: [String] = []) -> [String: Any] {
        var body: [String: Any] = ["exercise": exercise, "weight": weight, "reps": reps]
        if let occurrenceKey { body["occurrence_key"] = occurrenceKey }
        if let date { body["session_date"] = date }
        if let rpe { body["rpe"] = rpe }
        if !sets.isEmpty { body["sets"] = sets }
        if force { body["force"] = true }
        if isSecond { body["is_second"] = true }
        if isBonus { body["is_bonus"] = true }
        if !equipmentType.isEmpty { body["equipment_type"] = equipmentType }
        // Trap bar : poids de barre de l'instantané. Carte entière : le serveur retire les autres variantes.
        if let barWeight { body["bar_weight"] = barWeight }
        if cardComplete && !sets.isEmpty { body["card_complete"] = true; body["card_variants"] = cardVariants }
        if !painZone.isEmpty { body["pain_zone"] = painZone }
        if !notes.isEmpty { body["notes"] = notes }
        return body
    }

    static func session(exos: [String], rpe: Double?, comment: String,
                        durationMin: Double?, energyPre: Int?, secondSession: Bool,
                        bonusSession: Bool, sessionName: String?, exerciseLogs: [[String: Any]],
                        date: String?, tracksPerformance: Bool? = nil, partStartedAt: Date? = nil) -> [String: Any] {
        var body: [String: Any] = ["exos": exos, "comment": comment]
        // RPE de séance : clé absente si non choisi (jamais de 7 par défaut, 5b).
        if let rpe, tracksPerformance ?? (!exos.isEmpty || !exerciseLogs.isEmpty) { body["rpe"] = rpe }
        if let durationMin { body["duration_min"] = durationMin }
        // energy_pre : énergie avant séance retirée (2026-12-01) — jamais envoyée ; colonne conservée (historique).
        if secondSession { body["second_session"] = true }
        if bonusSession { body["bonus_session"] = true }
        if let sessionName, !sessionName.isEmpty { body["session_name"] = sessionName }
        if !exerciseLogs.isEmpty { body["exercise_logs"] = exerciseLogs }
        if let date { body["date"] = date }
        // Point 1 (reprise) : heure de début du chrono de CETTE partie, figée dans le payload (file comprise).
        // ISO 8601 UTC : clé de la partie côté serveur (duration_parts), ordre lexical = ordre chronologique.
        if let partStartedAt { body["part_started_at"] = ISO8601DateFormatter().string(from: partStartedAt) }
        return body
    }

    /// Arrays retain caller order (sets have semantic order). Dictionary-derived
    /// exercise collections must be ordered by their stable key before calling.
    static func encode(_ body: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }
}

enum WorkoutApplicationResult<Response> {
    case success(Response)
    case failure
    case invalidResponse(Error)

    /// Preserve the legacy decodingFailed adapter, including its underlying error.
    func legacyValue(message: String) throws -> Response {
        switch self {
        case .success(let response): return response
        case .failure:
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: message))
        case .invalidResponse(let error): throw error
        }
    }
}

enum WorkoutResponseParser {
    static func exercise(_ data: Data) -> WorkoutApplicationResult<LogExerciseResponse> {
        do {
            let response = try APIService.decoder.decode(LogExerciseResponse.self, from: data)
            guard let success = response.success else {
                return .invalidResponse(DecodingError.dataCorrupted(.init(
                    codingPath: [], debugDescription: "/api/log acknowledgment requires success=true")))
            }
            return success ? .success(response) : .failure
        } catch { return .invalidResponse(error) }
    }

    static func session(_ data: Data) -> WorkoutApplicationResult<LogSessionResponse> {
        do {
            let response = try APIService.decoder.decode(LogSessionResponse.self, from: data)
            return response.success ? .success(response) : .failure
        } catch { return .invalidResponse(error) }
    }
}

// MARK: - Neutral immutable submissions (no owner, UI or recovery effects)

enum NeutralSubmissionValidationError: Error {
    case invalidDate, invalidIdentity, inconsistentSource, invalidOperationKey
}

private enum NeutralSubmissionValidation {
    static func validDate(_ date: String) -> Bool {
        guard date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return false }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let parsed = formatter.date(from: date) else { return false }
        return formatter.string(from: parsed) == date
    }

    static func check(date: String, identity: String, key: OfflineOperationKey) throws {
        guard validDate(date) else { throw NeutralSubmissionValidationError.invalidDate }
        guard !identity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NeutralSubmissionValidationError.invalidIdentity
        }
        guard !key.rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NeutralSubmissionValidationError.invalidOperationKey
        }
    }
}

/// Reuses DayComposerSource, a Foundation domain enum, not a View/owner type.
/// Bytes, identity and routing cannot be changed after the validated constructor.
struct NeutralExerciseSubmissionRequest {
    let itemIdentity: String
    let source: DayComposerSource
    let date: String
    let isSecond: Bool
    let isBonus: Bool
    let payloadData: Data
    let operationKey: OfflineOperationKey

    /// Validated routing, byte-preserving construction. The caller additionally
    /// binds these bytes to its captured business version before submission.
    init(itemIdentity: String, source: DayComposerSource, date: String,
         payloadData: Data, operationKey: OfflineOperationKey) throws {
        try NeutralSubmissionValidation.check(date: date, identity: itemIdentity, key: operationKey)
        guard let body = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              (body["occurrence_key"] as? String ?? body["exercise"] as? String) == itemIdentity,
              body["session_date"] as? String == date,
              (body["is_second"] as? Bool ?? false) == (source == .evening),
              (body["is_bonus"] as? Bool ?? false) == false,
              body["weight"] is NSNumber, body["reps"] is String else {
            throw NeutralSubmissionValidationError.inconsistentSource
        }
        self.itemIdentity = itemIdentity
        self.source = source
        self.date = date
        self.isSecond = source == .evening
        self.isBonus = false
        self.payloadData = payloadData
        self.operationKey = operationKey
    }

    init(itemIdentity: String, source: DayComposerSource, date: String,
         result: ExerciseLogResult, operationKey: OfflineOperationKey) throws {
        try NeutralSubmissionValidation.check(date: date, identity: itemIdentity, key: operationKey)
        guard !result.isBonus, result.isSecond == (source == .evening) else {
            throw NeutralSubmissionValidationError.inconsistentSource
        }
        self.itemIdentity = itemIdentity
        self.source = source
        self.date = date
        self.isSecond = result.isSecond
        self.isBonus = false
        self.operationKey = operationKey
        payloadData = try WorkoutPayloadBuilder.encode(WorkoutPayloadBuilder.exercise(
            exercise: result.name, weight: result.weight, reps: result.reps, rpe: result.rpe,
            sets: result.sets, force: true, isSecond: result.isSecond, isBonus: false,
            equipmentType: result.equipmentType, painZone: result.painZone, notes: result.notes, date: date,
            barWeight: result.barWeight, cardComplete: result.cardComplete, cardVariants: result.cardVariants))
    }
}

/// The application's declared success is NOT an exact-version, completion or recovery ACK.
enum NeutralSubmissionOutcome<Response> {
    case applicationConfirmed(Response)
    case queued(OfflineMutationReceipt)
    case transportDeliveredUnverified(OfflineMutationRecord)
    case discarded(OfflineMutationRecord)
    case uncertain(OfflineMutationRecord?)
    case applicationFailure
    case invalidResponse
    case failedBeforeSubmission(String)
    case correlationConflict
    case noExistingTransport
    case dependenciesBlocked(NeutralSourceDependencies)

    static func existing(_ status: OfflineMutationStatus) -> Self {
        switch status {
        case .notFound: return .noExistingTransport
        case .pending(let receipt): return .queued(receipt)
        case .delivered(let record): return .transportDeliveredUnverified(record)
        case .discarded(let record): return .discarded(record)
        case .uncertain(let record): return .uncertain(record)
        }
    }
}

enum NeutralSourceDependencies: Equatable {
    case satisfied, waiting, unverified, failed, uncertain

    /// Caller supplies the complete CURRENT exercise snapshot, not historical outcomes.
    /// f2b/f2c will own completeness, source/version matching and staleness checks.
    static func evaluate(_ outcomes: [NeutralSubmissionOutcome<LogExerciseResponse>]) -> Self {
        var state: Self = .satisfied
        for outcome in outcomes {
            switch outcome {
            case .applicationConfirmed: break
            case .uncertain: return .uncertain
            case .applicationFailure, .invalidResponse, .discarded, .failedBeforeSubmission,
                 .correlationConflict, .dependenciesBlocked:
                state = .failed
            case .transportDeliveredUnverified, .noExistingTransport:
                if state != .failed { state = .unverified }
            case .queued:
                if state == .satisfied { state = .waiting }
            }
        }
        return state
    }
}

struct NeutralSourceFinalizationRequest {
    let source: DayComposerSource
    let date: String
    let sessionName: String
    let payloadData: Data
    let operationKey: OfflineOperationKey
    let dependencies: NeutralSourceDependencies

    init(source: DayComposerSource, date: String, sessionName: String,
         payloadData: Data, operationKey: OfflineOperationKey,
         dependencies: NeutralSourceDependencies) throws {
        try NeutralSubmissionValidation.check(date: date, identity: sessionName, key: operationKey)
        guard let body = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              body["date"] as? String == date, body["session_name"] as? String == sessionName,
              (body["second_session"] as? Bool ?? false) == (source == .evening),
              (body["bonus_session"] as? Bool ?? false) == false,
              body["exos"] is [String], body["comment"] is String,
              // RPE jamais imposé (5c) : absent, ou numérique 1…10 (jamais le marqueur 0).
              body["rpe"] == nil || ((body["rpe"] as? NSNumber).map { (1...10).contains($0.doubleValue) } ?? false) else {
            throw NeutralSubmissionValidationError.inconsistentSource
        }
        self.source = source
        self.date = date
        self.sessionName = sessionName
        self.payloadData = payloadData
        self.operationKey = operationKey
        self.dependencies = dependencies
    }

    /// Explicit inputs only. No timing computation or owner reads during transport.
    /// Future f2c MUST block completed+dirty before calling: Morning's historical
    /// early return does not apply new comments; Evening post-completion editing
    /// is also not supported by this first neutral contract.
    init(source: DayComposerSource, date: String, sessionName: String,
         resultsByIdentity: [String: ExerciseLogResult], comment: String, rpe: Double,
         durationMin: Double? = nil, energyPre: Int? = nil,
         operationKey: OfflineOperationKey, dependencies: NeutralSourceDependencies) throws {
        try NeutralSubmissionValidation.check(date: date, identity: sessionName, key: operationKey)
        let results = resultsByIdentity.keys.sorted().compactMap { resultsByIdentity[$0] }
        guard results.allSatisfy({ !$0.isBonus && $0.isSecond == (source == .evening) }) else {
            throw NeutralSubmissionValidationError.inconsistentSource
        }
        self.source = source
        self.date = date
        self.sessionName = sessionName
        self.operationKey = operationKey
        self.dependencies = dependencies
        let summary = WorkoutPayloadBuilder.summaries(resultsByIdentity)
        payloadData = try WorkoutPayloadBuilder.encode(WorkoutPayloadBuilder.session(
            exos: summary.exos, rpe: rpe, comment: comment,
            durationMin: durationMin, energyPre: energyPre, secondSession: source == .evening,
            bonusSession: false, sessionName: sessionName,
            exerciseLogs: summary.exerciseLogs, date: date))
    }
}

enum SourceCompletionObservation: Equatable {
    case observed, unconfirmed, lookupFailure, unsupportedDate
}

extension APIService {
    /// Uses f1's byte-preserving transport directly; no re-encoding after snapshot.
    @MainActor
    func submitExerciseCorrelated(_ request: NeutralExerciseSubmissionRequest,
        manager: SyncManager? = nil,
        transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil
    ) async -> NeutralSubmissionOutcome<LogExerciseResponse> {
        await submitNeutral(endpoint: "/api/log", bytes: request.payloadData, key: request.operationKey,
            manager: manager ?? .shared, transport: transport, parse: WorkoutResponseParser.exercise)
    }

    @MainActor
    func submitSourceFinalCorrelated(_ request: NeutralSourceFinalizationRequest,
        manager: SyncManager? = nil,
        transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil
    ) async -> NeutralSubmissionOutcome<LogSessionResponse> {
        guard request.dependencies == .satisfied else { return .dependenciesBlocked(request.dependencies) }
        return await submitNeutral(endpoint: "/api/log_session", bytes: request.payloadData, key: request.operationKey,
            manager: manager ?? .shared, transport: transport, parse: WorkoutResponseParser.session)
    }

    @MainActor
    private func submitNeutral<Response>(endpoint: String, bytes: Data, key: OfflineOperationKey,
        manager: SyncManager, transport: ((URLRequest) async throws -> (Data, URLResponse))?,
        parse: (Data) -> WorkoutApplicationResult<Response>
    ) async -> NeutralSubmissionOutcome<Response> {
        do {
            switch try await manager.postCorrelated(endpoint: endpoint, method: "POST", payloadData: bytes,
                                                    operationKey: key, transport: transport) {
            case .queued(let receipt): return .queued(receipt)
            case .response(let data):
                switch parse(data) {
                case .success(let response): return .applicationConfirmed(response)
                case .failure: return .applicationFailure
                case .invalidResponse: return .invalidResponse
                }
            }
        } catch OfflineCorrelationError.payloadConflict {
            return .correlationConflict
        } catch OfflineCorrelationError.existing(let status) {
            return .existing(status)
        } catch {
            // f1 may have journaled a 4xx discard or an ambiguous attempt before
            // throwing. Never label such an attempt as failed-before-submission.
            let status = manager.status(for: key)
            if status != .notFound { return .existing(status) }
            return .failedBeforeSubmission(String(describing: error))
        }
    }

    /// Fresh read, no cache mutation or owner effects. Observation certifies only
    /// completion for source/date, NEVER exact payload/version or recovery ACK.
    func observeSourceCompletion(source: DayComposerSource, date: String,
        transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil
    ) async -> SourceCompletionObservation {
        guard NeutralSubmissionValidation.validDate(date) else { return .unsupportedDate }
        do {
            let url = try buildURL(path: source == .morning ? "/api/seance_data" : "/api/dashboard",
                queryItems: [URLQueryItem(name: "date", value: date)])
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let pair: (Data, URLResponse)
            if let transport { pair = try await transport(request) }
            else { pair = try await URLSession.authed.data(for: request) }
            guard let http = pair.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return .lookupFailure
            }
            struct Status: Decodable {
                let today_date: String
                let already_logged: Bool?
                let second_session_completed: Bool?
            }
            let status = try JSONDecoder().decode(Status.self, from: pair.0)
            guard status.today_date == date else { return source == .morning ? .unsupportedDate : .unconfirmed }
            guard let completed = source == .morning ? status.already_logged : status.second_session_completed else {
                return .lookupFailure
            }
            return completed ? .observed : .unconfirmed
        } catch { return .lookupFailure }
    }
}

// Étape 3 — signal posté par les writers d'overrides (move/clear). Les vues
// listen pour refetch leur payload (source unique backend). Ancien nom
// .seanceSplitStoreDidChange renommé au retrait de SeanceSplitStore (commit 3).
extension Notification.Name {
    static let activeProgrammePlanningDidChange = Notification.Name("activeProgrammePlanningDidChange")
    static let planOverridesDidChange = Notification.Name("planOverridesDidChange")
}

extension APIService {
    // MARK: - Seance Data
    func fetchSeanceData() async throws -> SeanceData {
        let url = try buildURL(path: "/api/seance_data")
        let data = try await fetchWithCache(url: url, key: "seance_data")
        return try APIService.decoder.decode(SeanceData.self, from: data)
    }

    /// Récap d'une séance enregistrée, calculé par le serveur. `sessionType` nil = toutes les séances
    /// du jour. Réseau d'abord ; en échec, dernière réponse mise en cache pour cette date (`cachedAt`
    /// = son heure, affichée « Mis à jour à … »). Cache vidé à toute reprise / tout log (CacheInvalidation).
    @MainActor
    func fetchSessionRecap(date: String, sessionType: String?) async throws -> SessionRecap {
        var items = [URLQueryItem(name: "date", value: date)]
        if let sessionType { items.append(URLQueryItem(name: "session_type", value: sessionType)) }
        let url = try buildURL(path: "/api/session_recap", queryItems: items)
        let key = Self.sessionRecapCacheKey(date: date, sessionType: sessionType)
        do {
            let data = try await fetchWithCacheDated(url: url, key: key, forceRefresh: true).data
            return try APIService.decoder.decode(SessionRecap.self, from: data)
        } catch {
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            let stored = CacheService.shared.loadIncludingStale(for: key)
            guard !cancelled, let data = stored.data, let savedAt = stored.savedAt,
                  var recap = try? APIService.decoder.decode(SessionRecap.self, from: data) else { throw error }
            recap.cachedAt = savedAt
            return recap
        }
    }

    static func sessionRecapCacheKey(date: String, sessionType: String?) -> String {
        "session_recap_\(date)_\(sessionType ?? "all")"
    }

    func fetchSeanceData(sessionName: String) async throws -> SeanceData {
        let url = try buildURL(path: "/api/seance_data",
                               queryItems: [URLQueryItem(name: "session_name", value: sessionName)])
        let (data, _) = try await URLSession.authed.data(from: url)
        return try APIService.decoder.decode(SeanceData.self, from: data)
    }

    func logExercise(exercise: String, weight: Double, reps: String,
                     rpe: Double? = nil, sets: [[String: Any]] = [],
                     force: Bool = false, isSecond: Bool = false, isBonus: Bool = false,
                     equipmentType: String = "", painZone: String = "", notes: String = "",
                     invalidate: Bool = true, barWeight: Double? = nil) async throws -> LogExerciseResponse {
        // Compatibility wrapper only. New finish orchestration must use logExerciseOutcome.
        switch try await logExerciseOutcome(
            exercise: exercise, weight: weight, reps: reps, rpe: rpe, sets: sets,
            force: force, isSecond: isSecond, isBonus: isBonus,
            equipmentType: equipmentType, painZone: painZone, notes: notes, invalidate: invalidate,
            barWeight: barWeight
        ) {
        case .confirmed(let response): return response
        case .queuedOffline:
            return LogExerciseResponse(success: nil, newWeight: nil, oneRM: nil, isPR: nil, baselineCount: nil, confidence: nil)
        }
    }

    func logExerciseOutcome(exercise: String, weight: Double, reps: String,
                            rpe: Double? = nil, sets: [[String: Any]] = [],
                            force: Bool = false, isSecond: Bool = false, isBonus: Bool = false,
                            equipmentType: String = "", painZone: String = "", notes: String = "",
                            date: String? = nil, invalidate: Bool = true,
                            barWeight: Double? = nil, cardComplete: Bool = false, cardVariants: [String] = [],
                            post: (([String: Any]) async throws -> Data?)? = nil) async throws -> ExerciseSaveOutcome {
        let body = WorkoutPayloadBuilder.exercise(exercise: exercise, weight: weight, reps: reps,
            rpe: rpe, sets: sets, force: force, isSecond: isSecond, isBonus: isBonus,
            equipmentType: equipmentType, painZone: painZone, notes: notes, date: date,
            barWeight: barWeight, cardComplete: cardComplete, cardVariants: cardVariants)
        let outcome = try await ExerciseSaveOutcome.fromOfflinePost {
            if let post { return try await post(body) }
            return try await self.offlinePost(endpoint: "/api/log", payload: body)
        }
        if case .confirmed = outcome, invalidate {
            CacheInvalidation.exerciseLogged(isSecond: isSecond, isBonus: isBonus).invalidate()
        } else if case .queuedOffline = outcome {
            CacheInvalidation.exerciseQueued.invalidate()
        }
        return outcome
    }

    func logSession(exos: [String], rpe: Double?, comment: String,
                    durationMin: Double? = nil, energyPre: Int? = nil,
                    secondSession: Bool = false, bonusSession: Bool = false,
                    sessionName: String? = nil,
                    exerciseLogs: [[String: Any]] = [],
                    date: String? = nil, partStartedAt: Date? = nil) async throws {
        let body = WorkoutPayloadBuilder.session(exos: exos, rpe: rpe, comment: comment,
            durationMin: durationMin, energyPre: energyPre, secondSession: secondSession,
            bonusSession: bonusSession, sessionName: sessionName, exerciseLogs: exerciseLogs, date: date,
            partStartedAt: partStartedAt)
        if !secondSession && !bonusSession && date == nil {
            await MainActor.run { sessionLoggedToday = true }
        }
        if try await offlinePost(endpoint: "/api/log_session", payload: body) != nil {
            CacheInvalidation.sessionLogged(isSecond: secondSession, isBonus: bonusSession).invalidate()
        }
        if !secondSession && !bonusSession { NotificationService.cancelSessionReminders() }
    }

    /// Explicit Morning boundary. A response is not an ACK of local recovery.
    func logMorningSessionOutcome(exos: [String], rpe: Double?, comment: String,
                                  date: String, durationMin: Double? = nil, energyPre: Int? = nil,
                                  sessionName: String? = nil, exerciseLogs: [[String: Any]] = [],
                                  partStartedAt: Date? = nil,
                                  post: (([String: Any]) async throws -> Data?)? = nil) async throws -> SessionSaveOutcome {
        let body = WorkoutPayloadBuilder.session(exos: exos, rpe: rpe, comment: comment,
            durationMin: durationMin, energyPre: energyPre, secondSession: false,
            bonusSession: false, sessionName: sessionName, exerciseLogs: exerciseLogs, date: date,
            partStartedAt: partStartedAt)
        let outcome = try await SessionSaveOutcome.fromOfflinePost {
            if let post { return try await post(body) }
            return try await self.offlinePost(endpoint: "/api/log_session", payload: body)
        }
        if case .serverResponse = outcome {
            CacheInvalidation.sessionLogged(isSecond: false, isBonus: false).invalidate()
            NotificationService.cancelSessionReminders()
        }
        return outcome
    }

    /// Dedicated Bonus adopter; legacy logSession remains unchanged.
    func logBonusSessionOutcome(exos: [String], rpe: Double?, comment: String,
                                durationMin: Double?, energyPre: Int?,
                                exerciseLogs: [[String: Any]], partStartedAt: Date? = nil) async throws -> SessionSaveOutcome {
        let body = WorkoutPayloadBuilder.session(exos: exos, rpe: rpe, comment: comment,
            durationMin: durationMin, energyPre: energyPre, secondSession: false,
            bonusSession: true, sessionName: nil, exerciseLogs: exerciseLogs, date: nil,
            partStartedAt: partStartedAt)
        let outcome = try await SessionSaveOutcome.fromOfflinePost {
            try await self.offlinePost(endpoint: "/api/log_session", payload: body)
        }
        if case .serverResponse = outcome {
            CacheInvalidation.sessionLogged(isSecond: false, isBonus: true).invalidate()
        }
        return outcome
    }

    func fetchSeanceSoirData() async throws -> SeanceSoirData {
        let url = try buildURL(path: "/api/seance_soir_data")
        let data = try await fetchWithCache(url: url, key: "seance_soir_data")
        return try APIService.decoder.decode(SeanceSoirData.self, from: data)
    }

    /// Evening-only adopter. Legacy logSession intentionally retains its permissive contract.
    func logEveningSessionOutcome(exos: [String], rpe: Double?, comment: String,
                                 durationMin: Double?, energyPre: Int?, sessionName: String?,
                                 exerciseLogs: [[String: Any]], date: String? = nil, partStartedAt: Date? = nil,
                                 post: (([String: Any]) async throws -> Data?)? = nil) async throws -> SessionSaveOutcome {
        let body = WorkoutPayloadBuilder.session(exos: exos, rpe: rpe, comment: comment,
            durationMin: durationMin, energyPre: energyPre, secondSession: true,
            bonusSession: false, sessionName: sessionName, exerciseLogs: exerciseLogs, date: date,
            partStartedAt: partStartedAt)
        let outcome = try await SessionSaveOutcome.fromOfflinePost {
            if let post { return try await post(body) }
            return try await self.offlinePost(endpoint: "/api/log_session", payload: body)
        }
        if case .serverResponse = outcome {
            CacheInvalidation.sessionLogged(isSecond: true, isBonus: false).invalidate()
        }
        return outcome
    }

    /// POST programs.cycle_start_date. Structure = throw, jamais offlinePost
    /// (pas de replay silencieux d'une date fantôme au réseau).
    func saveCycleStartDate(_ date: String, programId: String? = nil) async throws {
        let url = try buildURL(path: "/api/cycle_start_date")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = ["date": date]
        if let programId { payload["program_id"] = programId }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.authed.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                ?? "Impossible d'enregistrer le mésocycle."
            throw APIError.serverError(code, message)
        }
        CacheService.shared.clear(for: "programme_data")
        CacheService.shared.clear(for: "dashboard")
    }

    func deleteSession(date: String, sessionType: String = "morning") async throws {
        // offlinePost : 4xx/5xx → throw APIError.serverError (non enqueued).
        // Erreur réseau → payload enqueued, return nil. On throw queuedOffline
        // pour que la vue distingue "serveur a confirmé" / "mis en file" /
        // "erreur réseau transiente non enregistrée" (parité editSession).
        if try await offlinePost(endpoint: "/api/session/delete",
                                 payload: ["date": date, "session_type": sessionType]) == nil {
            throw APIError.queuedOffline
        }
        CacheInvalidation.sessionMutated.invalidate()
    }

    func updateSession(date: String, rpe: Double?, comment: String, sessionType: String = "morning") async throws {
        var body: [String: Any] = ["date": date, "comment": comment, "session_type": sessionType]
        if let rpe { body["rpe"] = rpe }
        if try await offlinePost(endpoint: "/api/update_session", payload: body) != nil {
            CacheInvalidation.sessionMutated.invalidate()
        }
    }

    func editSession(date: String, rpe: Double?, comment: String, sessionType: String = "morning",
                     exercises: [[String: Any]]? = nil) async throws {
        var body: [String: Any] = ["date": date, "comment": comment, "session_type": sessionType]
        if let rpe { body["rpe"] = rpe }
        if let exercises { body["exercises"] = exercises }
        // offlinePost : 4xx/5xx → throw APIError.serverError (non enqueued).
        // Erreur réseau → payload enqueued, return nil. On throw queuedOffline
        // pour que la vue distingue "serveur a confirmé" / "mis en file" /
        // "erreur réseau transiente non enregistrée".
        if try await offlinePost(endpoint: "/api/session/edit", payload: body) == nil {
            throw APIError.queuedOffline
        }
        CacheInvalidation.sessionMutated.invalidate()
    }

    // MARK: - HIIT
    static let hiitDataCacheKey = "hiit_data"

    func fetchHIITData(forceRefresh: Bool = false) async throws -> [HIITEntry] {
        let url = try buildURL(path: "/api/hiit_data")
        let data = try await fetchWithCache(url: url, key: Self.hiitDataCacheKey, forceRefresh: forceRefresh)
        return try APIService.decoder.decode(HIITDataResponse.self, from: data).hiitLog
    }

    func logHIIT(sessionType: String, rounds: Int, workTime: Int, restTime: Int,
                 rpe: Double, notes: String, secondSession: Bool = false) async throws {
        let body: [String: Any] = [
            "session_type": sessionType, "rounds": rounds,
            "work_time": workTime, "rest_time": restTime,
            "rpe": rpe, "notes": notes, "second_session": secondSession
        ]
        _ = try await offlinePost(endpoint: "/api/log_hiit", payload: body)
        CacheInvalidation.hiitLogged.invalidate()
    }

    // MARK: - Inventaire mutations

    /// Création / modification du catalogue = STRUCTURE : POST direct + throw, jamais de file
    /// hors ligne (un rejeu de création renverrait 409 après coup). 404/409/422 → serverError.
    func saveExercise(_ body: [String: Any]) async throws {
        _ = try await postProgrammeDirect(endpoint: "/api/save_exercise", payload: body)
        CacheInvalidation.inventaireMutated.invalidate()
    }

    /// Variante d'un exercice du catalogue (C0b) : le serveur recopie la classification de la
    /// source (id). POST direct + throw (création = STRUCTURE) : 404 / 409 / 422 remontent tels
    /// quels via APIError.serverError. Retourne le nom enregistré par le serveur.
    func createExerciseVariant(sourceId: String, name: String, equipment: String) async throws -> String {
        let path = "/api/exercises/" + (sourceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sourceId) + "/variant"
        let data = try await postProgrammeDirect(endpoint: path, payload: ["name": name, "equipment": equipment])
        guard let saved = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["name"] as? String else {
            throw APIError.decodingFailed(endpoint: path, error: URLError(.cannotParseResponse))
        }
        CacheInvalidation.inventaireMutated.invalidate()
        CacheInvalidation.exerciseSaved.invalidate()
        return saved
    }

    func deleteExerciseItem(name: String) async throws {
        if try await offlinePost(endpoint: "/api/delete_exercise", payload: ["name": name]) == nil {
            throw APIError.queuedOffline
        }
        CacheInvalidation.inventaireMutated.invalidate()
    }

    func classifyExercise(_ body: [String: Any]) async throws {
        if try await offlinePost(endpoint: "/api/exercises/classify", payload: body) == nil {
            throw APIError.queuedOffline
        }
        CacheInvalidation.inventaireMutated.invalidate()
    }

    // MARK: - Programme mutations

    /// POST direct sur le module PROGRAMME (structure : programme, schedules, création).
    /// offlinePost interdit ici : un replay silencieux dupliquerait ou fantômerait la
    /// mutation (précédent budget, précédent create_seance qui a nécessité
    /// l'idempotence backend 954fcd3). Erreur → throw APIError → le call site remonte
    /// au badge lastSaveError existant. Doctrine CLAUDE.md :
    /// mutations de STRUCTURE = POST direct + throw ; logs de TERRAIN (exercice,
    /// séance, recovery) = offlinePost toléré (gym hors-ligne).
    private func postProgrammeDirect(endpoint: String, payload: [String: Any]) async throws -> Data {
        guard let url = URL(string: APIConfig.base + endpoint) else {
            throw APIError.invalidURL(path: endpoint)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, resp) = try await URLSession.authed.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                      ?? "erreur réseau"
            throw APIError.serverError(code, msg)
        }
        return data
    }

    /// Planning DU programme visé (migration 110) : jamais le programme actif par défaut.
    static func scheduleEndpoint(_ path: String, programId: String) -> String {
        path + "?program_id=" + (programId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? programId)
    }

    func saveEveningSchedule(_ schedule: [String: String], programId: String) async throws {
        _ = try await postProgrammeDirect(endpoint: Self.scheduleEndpoint("/api/evening_schedule", programId: programId),
                                          payload: schedule as [String: Any])
        CacheInvalidation.programmeMutated.invalidate()
        await publishActivePlanningChange()
    }

    // MARK: - Bonus session creation (étape 2b)
    // POST direct + throw (doctrine STRUCTURE) — la création d'une séance est
    // une mutation structurelle, pas un log de terrain. Idempotent côté backend
    // via UNIQUE(date, session_type='bonus') + get_workout_session_bonus check.
    struct CreateBonusSessionResponse: Codable {
        let created: Bool
        let session: WorkoutSessionRow
        struct WorkoutSessionRow: Codable {
            let id: String
            let date: String
            let sessionType: String
            let sessionName: String?
            enum CodingKeys: String, CodingKey {
                case id, date
                case sessionType = "session_type"
                case sessionName = "session_name"
            }
        }
    }

    func createBonusSession(date: String? = nil) async throws -> CreateBonusSessionResponse {
        var payload: [String: Any] = [:]
        if let date = date { payload["date"] = date }
        let data = try await postProgrammeDirect(endpoint: "/api/create_bonus_session", payload: payload)
        return try JSONDecoder().decode(CreateBonusSessionResponse.self, from: data)
    }

    // MARK: - Plan overrides (étape 3b — déplacement d'exos planifiés)
    // POST direct + throw (doctrine STRUCTURE). Le 409 exercise_already_logged
    // remonte via APIError.serverError — le call site affiche l'alert. UNIQUE
    // (date, exercise_id) côté backend → re-move idempotent.

    func movePlannedExercise(date: String, exerciseId: String, to: SessionKind) async throws {
        let payload: [String: Any] = [
            "date": date,
            "exercise_id": exerciseId,
            "to_session_type": to.rawValue,
        ]
        _ = try await postProgrammeDirect(endpoint: "/api/move_planned_exercise", payload: payload)
        CacheInvalidation.sessionMutated.invalidate()
    }

    func clearPlanOverrides(date: String? = nil) async throws -> Int {
        var payload: [String: Any] = [:]
        if let date = date { payload["date"] = date }
        let data = try await postProgrammeDirect(endpoint: "/api/clear_plan_overrides", payload: payload)
        CacheInvalidation.sessionMutated.invalidate()
        struct ClearResponse: Codable { let deleted: Int }
        return (try? JSONDecoder().decode(ClearResponse.self, from: data).deleted) ?? 0
    }

    func saveMorningSchedule(_ schedule: [String: String], programId: String) async throws {
        _ = try await postProgrammeDirect(endpoint: Self.scheduleEndpoint("/api/morning_schedule", programId: programId),
                                          payload: ["schedule": schedule])
        CacheInvalidation.programmeMutated.invalidate()
        await publishActivePlanningChange()
    }

    func postProgrammeMutation(_ body: [String: Any]) async throws {
        _ = try await postProgrammeDirect(endpoint: "/api/programme", payload: body)
        CacheInvalidation.programmeMutated.invalidate()
    }

    /// Change la séance active côté serveur. Doctrine CLAUDE.md : schedule
    /// matin/soir = STRUCTURE = POST direct + throw. Le caller invalide le
    /// cache seance_data UNIQUEMENT après succès.
    /// Changement du planning effectif (POST /api/planning_change, structure = direct + throw).
    /// Réponse serveur = semaine effective relue ; l'app relit ensuite ses écrans (jamais optimiste).
    /// Mésocycle (lot 4) : POST direct + throw (structure, jamais offlinePost). Invalide
    /// les écrans qui affichent la phase (séance, dashboard).
    func postMesocycle(path: String, body: [String: Any]) async throws {
        _ = try await postProgrammeDirect(endpoint: path, payload: body)
        CacheInvalidation.programmeMutated.invalidate()
    }

    /// Corps de « Choisir la séance » : UN changement daté, sur ce créneau seulement (nil = repos).
    /// Le serveur refuse (409, message affiché tel quel) une date passée ou un créneau déjà entamé.
    static func sessionChange(date: String, evening: Bool, session: String?) -> [String: Any] {
        ["action": "set", "scope": "week", "date": date,
         "slot": evening ? "evening" : "morning", "session": session ?? NSNull()]
    }

    /// Réponse = semaine effective relue, ou aperçu (shift_week dry_run, rien d'écrit).
    @discardableResult
    func postPlanningChange(_ body: [String: Any]) async throws -> Data {
        let data = try await postProgrammeDirect(endpoint: "/api/planning_change", payload: body)
        guard body["dry_run"] as? Bool != true else { return data }
        CacheInvalidation.programmeMutated.invalidate()
        await publishActivePlanningChange()
        return data
    }

    func createProgram(name: String) async throws -> String {
        let data = try await postProgrammeDirect(endpoint: "/api/programs",
                                                  payload: ["action": "create", "name": name])
        CacheInvalidation.programmeMutated.invalidate()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid  = json["id"] as? String else {
            throw APIError.decodingFailed(endpoint: "/api/programs",
                                          error: NSError(domain: "programs", code: 0))
        }
        return pid
    }

    func setActiveProgram(id: String) async throws {
        _ = try await postProgrammeDirect(endpoint: "/api/programs",
                                           payload: ["action": "set_active", "program_id": id])
        CacheInvalidation.programmeMutated.invalidate()
        await invalidateDashboardContext()
        await publishActivePlanningChange()
    }

    func renameProgram(id: String, name: String) async throws {
        _ = try await postProgrammeDirect(endpoint: "/api/programs",
                                           payload: ["action": "rename", "program_id": id, "name": name])
        CacheInvalidation.programmeMutated.invalidate()
    }

    /// Copie complète (séances, lignes, planning hebdo) sous « X (copie) ». Renvoie l'id créé.
    func duplicateProgram(id: String) async throws -> String {
        let data = try await postProgrammeDirect(endpoint: "/api/programs",
                                                  payload: ["action": "duplicate", "program_id": id])
        CacheInvalidation.programmeMutated.invalidate()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid  = json["id"] as? String else {
            throw APIError.decodingFailed(endpoint: "/api/programs",
                                          error: NSError(domain: "programs", code: 0))
        }
        return pid
    }

    func deleteProgram(id: String) async throws {
        _ = try await postProgrammeDirect(endpoint: "/api/programs",
                                           payload: ["action": "delete", "program_id": id])
        CacheInvalidation.programmeMutated.invalidate()
        await invalidateDashboardContext()
        await publishActivePlanningChange()
    }

    func deleteHIIT(date: String, sessionType: String) async throws {
        // Parité editSession/deleteSession : queuedOffline distinct de succès réel.
        if try await offlinePost(endpoint: "/api/delete_hiit",
                                 payload: ["date": date, "session_type": sessionType]) == nil {
            throw APIError.queuedOffline
        }
        CacheInvalidation.hiitLogged.invalidate()
    }

    func hiitEdit(body: [String: Any]) async throws -> Data {
        guard let data = try await offlinePost(endpoint: "/api/hiit/edit", payload: body) else {
            throw APIError.queuedOffline
        }
        CacheInvalidation.hiitLogged.invalidate()
        return data
    }

    // Existing programme preview caller keeps its throwing read-only contract.
    func fetchProgressionSuggestions(date: String, sessionType: String, sessionName: String = "") async throws -> [ProgressionSuggestion] {
        switch await fetchProgressionSuggestions(context: .init(date: date, sessionType: sessionType, sessionName: sessionName)) {
        case .actionable(let rows), .maintainOnly(let rows): return rows
        case .none: return []
        case .failed: throw URLError(.badServerResponse)
        }
    }

    func fetchProgressionSuggestions(context: ProgressionContext,
        transport: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.authed.data(for: $0) }
    ) async -> ProgressionFetchOutcome {
        do {
            let url = try buildURL(path: "/api/progression_suggestions", queryItems: [
                .init(name: "date", value: context.date), .init(name: "session_type", value: context.sessionType),
                .init(name: "session_name", value: context.sessionName)])
            // A post-finish recommendation needs a fresh reference snapshot for CAS.
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = 15
            let (bytes, response) = try await transport(request)
            try Task.checkCancellation()
            return .decode(bytes, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is CancellationError { return .failed(.cancelled) }
        catch let error as URLError where error.code == .cancelled { return .failed(.cancelled) }
        catch { return .failed(.network) }
    }

    func applyProgression(_ request: ProgressionApplyRequest, manager: SyncManager? = nil,
        transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil
    ) async -> ProgressionApplyOutcome {
        do {
            let outcome = try await offlinePostCorrelated(endpoint: "/api/apply_progression", payload: request.payload,
                operationKey: .init(rawValue: request.operationIdentity), manager: manager, transport: transport)
            switch outcome {
            case .queued: return .queued
            case .response(let bytes):
                let result = ProgressionApplyOutcome.response(bytes)
                if case .confirmed = result { await MainActor.run { CacheInvalidation.progressionApplied.invalidate() } }
                return result
            }
        } catch APIError.serverError(let code, _) where code == 409 { return .conflict }
        catch { return .failed("Application non confirmée. Recharge les suggestions avant de réessayer.") }
    }

    func fetchWeeklyReport() async throws -> WeeklyReport {
        let url = try buildURL(path: "/api/weekly_report")
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        let (data, _) = try await URLSession.authed.data(for: req)
        return try APIService.decoder.decode(WeeklyReport.self, from: data)
    }

    func fetchDeloadData() async throws -> DeloadReport {
        let url = try buildURL(path: "/api/deload")
        let data = try await fetchWithCache(url: url, key: "deload")
        return try APIService.decoder.decode(DeloadReport.self, from: data)
    }

    func fetchACWR() async throws -> ACWRData {
        let url = try buildURL(path: "/api/acwr")
        let data = try await fetchWithCache(url: url, key: "acwr")
        return try APIService.decoder.decode(ACWRData.self, from: data)
    }

    func applyDeload(poidsDeload: [String: Double]) async throws {
        let url = try buildURL(path: "/api/apply_deload")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["poids_deload": poidsDeload])
        req.timeoutInterval = 15
        let (_, resp) = try await URLSession.authed.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw APIError.serverError(http.statusCode, "Impossible d'appliquer le déload pour le moment.")
        }
        CacheInvalidation.deloadApplied.invalidate()
    }

    // MARK: - Stats Data
    func fetchStatsData() async throws {
        let url = try buildURL(path: "/api/stats_data")
        var req = URLRequest(url: url); req.timeoutInterval = 15
        let (data, _) = try await URLSession.authed.data(for: req)
        CacheService.shared.save(data, for: "stats_data")
    }

    /// Fetches the typed Stats cockpit contract without using the legacy cache.
    /// Window and period policy belong to the caller, not APIService.
    func fetchStatsCockpit(
        asOf: String,
        progressionDays: Int,
        weeklyDays: Int,
        muscleDays: Int
    ) async throws -> StatsCockpitResponse {
        let url = try buildURL(
            path: "/api/stats/cockpit",
            queryItems: [
                URLQueryItem(name: "as_of", value: asOf),
                URLQueryItem(name: "progression_days", value: String(progressionDays)),
                URLQueryItem(name: "weekly_days", value: String(weeklyDays)),
                URLQueryItem(name: "muscle_days", value: String(muscleDays)),
            ]
        )
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.authed.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw APIError.serverError(code, "GET /api/stats/cockpit")
        }
        do {
            return try APIService.decoder.decode(StatsCockpitResponse.self, from: data)
        } catch {
            throw APIError.decodingFailed(endpoint: "/api/stats/cockpit", error: error)
        }
    }

}
