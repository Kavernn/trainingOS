import SwiftUI

// MARK: - LoadError

/// Erreur présentable à l'utilisateur, mappée depuis les erreurs techniques réelles
/// qu'APIService peut jeter sur une LECTURE. Les mutations (queuedOffline, écritures)
/// ne passent pas par Loadable — guard défensif ci-dessous au cas où.
struct LoadError: Error, Equatable {
    enum Kind: Equatable {
        case server(Int)
        case network
        case offline
        case decoding
        case unknown
    }
    let kind: Kind
    let message: String

    /// Retourne nil pour les erreurs à ignorer (annulations, mutations différées).
    static func from(_ error: Error) -> LoadError? {
        if error is CancellationError { return nil }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return nil
            case .notConnectedToInternet:
                return .init(kind: .offline, message: "Hors ligne")
            case .timedOut:
                return .init(kind: .network, message: "Délai dépassé — réessayez")
            default:
                return .init(kind: .network, message: "Erreur réseau")
            }
        }

        if let api = error as? APIError {
            switch api {
            case .queuedOffline:
                // ponytail: Loadable = lectures seulement. Un read ne jettera jamais
                // queuedOffline, mais switch exhaustif = garde-fou compilateur si un
                // futur refactor change ça. Message serait mensonger → nil.
                return nil
            case .serverError(let code, let msg):
                let message = msg.isEmpty ? "Erreur serveur (\(code))" : msg
                return .init(kind: .server(code), message: message)
            case .invalidURL(let path):
                return .init(kind: .unknown, message: "URL invalide — \(path)")
            case .decodingFailed(let endpoint, let underlying):
                #if DEBUG
                return .init(kind: .decoding, message: "Décodage \(endpoint) : \(underlying)")
                #else
                return .init(kind: .decoding, message: "Données incompatibles sur \(endpoint)")
                #endif
            }
        }

        return .init(kind: .unknown, message: "Erreur inattendue")
    }
}

// MARK: - Horloge d'affichage

/// Date et heure qui décident de l'AFFICHAGE : « Mis à jour à », « hors ligne », ouverture de l'écran Santé ;
/// Dashboard : salutation, sections et moment du jour, séance prévue, citations du jour.
/// Jamais pour une date de donnée, une clé enregistrée ou un rafraîchissement (restent sur l'heure réelle).
/// DEBUG : figeable par les tests (galerie de thèmes déterministe) ; Release : toujours `.now`.
enum DisplayClock {
    #if DEBUG
    nonisolated(unsafe) static var fixed: Date?
    static var now: Date { fixed ?? .now }
    /// Horloge figée (galerie) : les effets temporels (texte qui s'écrit, curseur) restent à leur état final.
    static var isFrozen: Bool { fixed != nil }
    #else
    static var now: Date { .now }
    static var isFrozen: Bool { false }
    #endif
}

// MARK: - Loadable

/// État de chargement cache-aware pour une lecture. L'appelant lit le cache et
/// passe la valeur dans `seed` ; `operation` DOIT lever en cas d'échec (contrairement
/// à `fetchWithCache` qui avale les erreurs du refresh en arrière-plan). Un échec
/// avec seed présente une bannière « données périmées » ; sans seed, une carte
/// d'erreur avec « Réessayer ».
///
/// Classe `@Observable` + `@MainActor` : struct + `mutating async` est rejeté par
/// Swift 6 sur une propriété actor-isolated (@State SwiftUI) — la suspension entre
/// read et write permettrait une mutation concurrente. La ref-type résout ça et
/// SwiftUI observe les propriétés via Observation.
@Observable
@MainActor
final class Loadable<Value> {
    var value: Value?
    var isLoading = false
    var error: LoadError?
    var lastUpdated: Date?

    init() {}

    /// Chargement initial = isLoading && aucune valeur à afficher (ni seed, ni fresh).
    var isInitialLoad: Bool { isLoading && value == nil }

    func load(
        seed: Value? = nil,
        savedAt: Date? = nil,
        _ operation: () async throws -> Value
    ) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        if value == nil, let seed {
            value = seed
            lastUpdated = savedAt
        }

        do {
            value = try await operation()
            error = nil
            lastUpdated = DisplayClock.now
        } catch {
            if let presentable = LoadError.from(error) {
                self.error = presentable
            }
        }
    }
}

