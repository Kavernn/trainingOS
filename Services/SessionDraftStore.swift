import Foundation
import OSLog

private let draftLogger = Logger(subsystem: "TrainingOS", category: "session_draft")

struct PersistedSet: Codable {
    let weight: Double
    let reps: String?
    let rir: Int?
    let rpe: Double?
    var distanceM: Int? = nil
    var intensity: Double? = nil
    var leftTime: Int? = nil
    var rightTime: Int? = nil
    /// weight_type de la série (lot 1 équipement) ; nil = équipement de la carte.
    var weightType: String? = nil

    // Validated log payloads, not raw UI rows. Protocol's weight-only set means "done".
    static func preserving(_ payload: [String: Any], trackingType: String) -> PersistedSet? {
        guard let weight = (payload["weight"] as? NSNumber)?.doubleValue else { return nil }
        let reps = payload.repsString()
        let distance = payload["distance_m"] as? Int
        let meaningful: Bool
        switch trackingType {
        case "carry": meaningful = (distance ?? 0) > 0
        case "protocol", "mobility": meaningful = payload.count == 1 && weight == 0
        default: meaningful = reps != nil && reps != ""
        }
        guard meaningful else { return nil }
        return PersistedSet(weight: weight, reps: reps, rir: payload["rir"] as? Int,
                            rpe: payload["rpe"] as? Double,
                            distanceM: distance, intensity: payload["intensity"] as? Double,
                            leftTime: (payload["left"] as? [String: Any])?["time"] as? Int,
                            rightTime: (payload["right"] as? [String: Any])?["time"] as? Int,
                            weightType: payload["weight_type"] as? String)
    }

    var payload: [String: Any] {
        var result: [String: Any] = ["weight": weight]
        if let reps { result["reps"] = reps }
        if let rir { result["rir"] = rir }
        if let rpe { result["rpe"] = rpe }
        if let distanceM { result["distance_m"] = distanceM }
        if let intensity { result["intensity"] = intensity }
        if let leftTime { result["left"] = ["time": leftTime] }
        if let rightTime { result["right"] = ["time": rightTime] }
        if let weightType { result["weight_type"] = weightType }
        return result
    }
}

struct PersistedExerciseLogResult: Codable {
    let name: String
    let weight: Double
    let reps: String
    let rpe: Double?
    let isSecond: Bool
    let isBonus: Bool
    let equipmentType: String
    let painZone: String
    var sets: [PersistedSet]
    var trackingType: String? = nil
    var notes: String? = nil
    var barWeight: Double? = nil
    var scheme: String? = nil
    var isUnilateral: Bool? = nil
    var occurrenceKey: String? = nil
    var cardComplete: Bool? = nil
}

enum SessionDraftStore {
    struct RecoveryProtection: Codable {
        let generation: Int
        let hasUnacknowledgedLocalChanges: Bool
    }

    static func protectsRecovery(sessionType: String) -> Bool {
        sessionType == "morning" || sessionType == "bonus" || sessionType == "evening"
    }

    private static func protectionKey(date: String, sessionType: String) -> String {
        "session_draft_protection_\(sessionType)_\(date)"
    }

    static func bonusProtection(date: String) -> RecoveryProtection? {
        recoveryProtection(date: date, sessionType: "bonus")
    }

    static func recoveryProtection(date: String, sessionType: String) -> RecoveryProtection? {
        guard let data = UserDefaults.standard.data(forKey: protectionKey(date: date, sessionType: sessionType)) else { return nil }
        return try? JSONDecoder().decode(RecoveryProtection.self, from: data)
    }

    private static func markRecoveryMutation(date: String, sessionType: String) {
        guard protectsRecovery(sessionType: sessionType) else { return }
        let value = RecoveryProtection(generation: (recoveryProtection(date: date, sessionType: sessionType)?.generation ?? 0) + 1,
                                    hasUnacknowledgedLocalChanges: true)
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: protectionKey(date: date, sessionType: sessionType))
        }
    }

    /// Completion is not an acknowledgment. Raw keys also protect legacy/corrupt data.
    static func isAutomaticCleanupAllowed(date: String, sessionType: String) -> Bool {
        guard protectsRecovery(sessionType: sessionType) else { return true }
        return UserDefaults.standard.object(forKey: protectionKey(date: date, sessionType: sessionType)) == nil
            && UserDefaults.standard.object(forKey: key(date: date, sessionType: sessionType)) == nil
            && UserDefaults.standard.object(forKey: commentKey(date: date, sessionType: sessionType)) == nil
    }

    private static func canonicalLogs(_ values: [PersistedExerciseLogResult]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(values.sorted { ($0.occurrenceKey ?? $0.name) < ($1.occurrenceKey ?? $1.name) })
    }
    private static func key(date: String, sessionType: String) -> String {
        "session_draft_\(sessionType)_\(date)"
    }
    private static func startedAtKey(date: String, sessionType: String) -> String {
        "session_started_at_\(sessionType)_\(date)"
    }

    static func save(date: String, sessionType: String = "morning", values: [PersistedExerciseLogResult],
                     authorization: DayComposerProvenanceStore.Authorization? = nil) {
        do {
            let data = try APIService.encoder.encode(values)
            let previous = UserDefaults.standard.data(forKey: key(date: date, sessionType: sessionType))
                .flatMap { try? APIService.decoder.decode([PersistedExerciseLogResult].self, from: $0) }
            let previousContent = try previous.map { try canonicalLogs($0) }
            let currentContent = try canonicalLogs(values)
            // Re-saving an identical recovery is not a new attribution event.
            if previousContent == currentContent { return }
            // Encode before beginning the attribution transaction; generation and
            // payload writes are covered by the SAME synchronous boundary.
            mutate(date: date, sessionType: sessionType, authorization: authorization) {
                if protectsRecovery(sessionType: sessionType), previousContent != currentContent {
                    markRecoveryMutation(date: date, sessionType: sessionType)
                }
                UserDefaults.standard.set(data, forKey: key(date: date, sessionType: sessionType))
            }
        } catch {
            draftLogger.error("SessionDraftStore save failed [\(sessionType)/\(date)]: \(error)")
        }
    }

    static func load(date: String, sessionType: String = "morning") -> [PersistedExerciseLogResult] {
        guard let data = UserDefaults.standard.data(forKey: key(date: date, sessionType: sessionType)),
              let decoded = try? APIService.decoder.decode([PersistedExerciseLogResult].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func commentKey(date: String, sessionType: String) -> String {
        "session_comment_\(sessionType)_\(date)"
    }

    static func saveComment(_ comment: String, date: String, sessionType: String,
                            authorization: DayComposerProvenanceStore.Authorization? = nil) {
        if loadComment(date: date, sessionType: sessionType) == comment { return }
        mutate(date: date, sessionType: sessionType, authorization: authorization) {
            if loadComment(date: date, sessionType: sessionType) != comment {
                markRecoveryMutation(date: date, sessionType: sessionType)
            }
            UserDefaults.standard.set(comment, forKey: commentKey(date: date, sessionType: sessionType))
        }
    }

    static func loadComment(date: String, sessionType: String) -> String? {
        UserDefaults.standard.string(forKey: commentKey(date: date, sessionType: sessionType))
    }

    static func clear(date: String, sessionType: String = "morning") {
        mutate(date: date, sessionType: sessionType) {
            clearLogsStorage(date: date, sessionType: sessionType)
            UserDefaults.standard.removeObject(forKey: commentKey(date: date, sessionType: sessionType))
            if protectsRecovery(sessionType: sessionType) {
                UserDefaults.standard.removeObject(forKey: protectionKey(date: date, sessionType: sessionType))
            }
        }
    }

    /// Intermediate empty logs must not discard a still-legitimate session comment.
    static func clearLogs(date: String, sessionType: String) {
        mutate(date: date, sessionType: sessionType) {
            clearLogsStorage(date: date, sessionType: sessionType)
        }
    }

    /// Logs vidés en cours de séance (undo, remplacement du seul exercice loggé) : seule la clé des logs
    /// part — heure de début et chrono restent (une séance démarrée le reste). Même marquage que clearLogs.
    static func clearLogsKeepingTiming(date: String, sessionType: String) {
        mutate(date: date, sessionType: sessionType) {
            if UserDefaults.standard.object(forKey: key(date: date, sessionType: sessionType)) != nil {
                markRecoveryMutation(date: date, sessionType: sessionType)
            }
            UserDefaults.standard.removeObject(forKey: key(date: date, sessionType: sessionType))
        }
    }

    private static func clearLogsStorage(date: String, sessionType: String) {
        if UserDefaults.standard.object(forKey: key(date: date, sessionType: sessionType)) != nil {
            markRecoveryMutation(date: date, sessionType: sessionType)
        }
        UserDefaults.standard.removeObject(forKey: key(date: date, sessionType: sessionType))
        UserDefaults.standard.removeObject(forKey: startedAtKey(date: date, sessionType: sessionType))
        UserDefaults.standard.removeObject(forKey: chronoPausedDurationKey(date: date, sessionType: sessionType))
        UserDefaults.standard.removeObject(forKey: chronoIsPausedKey(date: date, sessionType: sessionType))
        UserDefaults.standard.removeObject(forKey: chronoPausedAtKey(date: date, sessionType: sessionType))
    }

    /// Fin d'une partie remise au serveur : heure de début et état de pause effacés, rien d'autre.
    static func clearTiming(date: String, sessionType: String) {
        mutate(date: date, sessionType: sessionType) {
            UserDefaults.standard.removeObject(forKey: startedAtKey(date: date, sessionType: sessionType))
            UserDefaults.standard.removeObject(forKey: chronoPausedDurationKey(date: date, sessionType: sessionType))
            UserDefaults.standard.removeObject(forKey: chronoIsPausedKey(date: date, sessionType: sessionType))
            UserDefaults.standard.removeObject(forKey: chronoPausedAtKey(date: date, sessionType: sessionType))
        }
    }

    static func hasDraft(date: String, sessionType: String = "morning") -> Bool {
        !load(date: date, sessionType: sessionType).isEmpty
    }

    static func hasAnyDraft(date: String) -> Bool {
        ["morning", "evening", "bonus"].contains(where: { !load(date: date, sessionType: $0).isEmpty })
    }

    static func saveStartedAt(date: String, sessionType: String = "morning", startedAt: Date,
                              authorization: DayComposerProvenanceStore.Authorization? = nil) {
        mutate(date: date, sessionType: sessionType, authorization: authorization) {
            UserDefaults.standard.set(startedAt.timeIntervalSince1970, forKey: startedAtKey(date: date, sessionType: sessionType))
        }
    }

    static func loadStartedAt(date: String, sessionType: String = "morning") -> Date? {
        let ts = UserDefaults.standard.double(forKey: startedAtKey(date: date, sessionType: sessionType))
        guard ts > 0 else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    // MARK: - Chrono persistence (pause/resume state)

    private static func chronoPausedDurationKey(date: String, sessionType: String) -> String {
        "session_chrono_paused_\(sessionType)_\(date)"
    }
    private static func chronoIsPausedKey(date: String, sessionType: String) -> String {
        "session_chrono_is_paused_\(sessionType)_\(date)"
    }
    private static func chronoPausedAtKey(date: String, sessionType: String) -> String {
        "session_chrono_paused_at_\(sessionType)_\(date)"
    }

    static func saveChronoPausedDuration(date: String, sessionType: String, duration: TimeInterval,
                                        authorization: DayComposerProvenanceStore.Authorization? = nil) {
        mutate(date: date, sessionType: sessionType, authorization: authorization) {
            UserDefaults.standard.set(duration, forKey: chronoPausedDurationKey(date: date, sessionType: sessionType))
        }
    }
    static func loadChronoPausedDuration(date: String, sessionType: String) -> TimeInterval {
        UserDefaults.standard.double(forKey: chronoPausedDurationKey(date: date, sessionType: sessionType))
    }
    static func saveChronoIsPaused(date: String, sessionType: String, isPaused: Bool,
                                  authorization: DayComposerProvenanceStore.Authorization? = nil) {
        mutate(date: date, sessionType: sessionType, authorization: authorization) {
            UserDefaults.standard.set(isPaused, forKey: chronoIsPausedKey(date: date, sessionType: sessionType))
        }
    }
    static func loadChronoIsPaused(date: String, sessionType: String) -> Bool {
        UserDefaults.standard.bool(forKey: chronoIsPausedKey(date: date, sessionType: sessionType))
    }
    static func saveChronoPausedAt(date: String, sessionType: String, pausedAt: Date?,
                                  authorization: DayComposerProvenanceStore.Authorization? = nil) {
        mutate(date: date, sessionType: sessionType, authorization: authorization) {
            if let pa = pausedAt {
                UserDefaults.standard.set(pa.timeIntervalSince1970, forKey: chronoPausedAtKey(date: date, sessionType: sessionType))
            } else {
                UserDefaults.standard.removeObject(forKey: chronoPausedAtKey(date: date, sessionType: sessionType))
            }
        }
    }
    static func loadChronoPausedAt(date: String, sessionType: String) -> Date? {
        let ts = UserDefaults.standard.double(forKey: chronoPausedAtKey(date: date, sessionType: sessionType))
        guard ts > 0 else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    private static func mutate(date: String, sessionType: String,
                               authorization: DayComposerProvenanceStore.Authorization? = nil,
                               _ write: () -> Void) {
        if !DayComposerProvenanceStore.shared.mutate(date: date, sessionType: sessionType,
                                                    authorization: authorization, write) {
            draftLogger.error("Recovery attribution write failed [\(sessionType)/\(date)]")
        }
    }
}
