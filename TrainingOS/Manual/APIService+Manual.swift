import Foundation

// Manuel de Vince (M3). Lectures : cache daté comme Santé (seed disque + rafraîchissement qui lève).
// Écritures (événement noté / supprimé) : requête directe qui lève, jamais de file hors ligne —
// une note rejouée en silence plus tard créerait un doublon.
extension APIService {
    static let manualCacheKey = "manual"
    static let manualDetailCachePrefix = "manual_detail_"
    static func manualDetailCacheKey(_ key: String) -> String { manualDetailCachePrefix + key }
    static let lifeEventsCacheKey = "life_events"

    func fetchManual(forceRefresh: Bool = false) async throws -> ManualPayload {
        let url = try buildURL(path: "/api/manual")
        let data = try await fetchWithCache(url: url, key: Self.manualCacheKey, forceRefresh: forceRefresh)
        return try Self.decodeManual(ManualPayload.self, from: data, endpoint: "/api/manual")
    }

    func fetchManualDetail(key: String, forceRefresh: Bool = false) async throws -> ManualDetail {
        let url = try buildURL(path: "/api/manual/\(key)")
        let data = try await fetchWithCache(url: url, key: Self.manualDetailCacheKey(key), forceRefresh: forceRefresh)
        return try Self.decodeManual(ManualDetail.self, from: data, endpoint: "/api/manual/\(key)")
    }

    func fetchLifeEvents(forceRefresh: Bool = false) async throws -> LifeEventsPayload {
        let url = try buildURL(path: "/api/life_events")
        let data = try await fetchWithCache(url: url, key: Self.lifeEventsCacheKey, forceRefresh: forceRefresh)
        return try Self.decodeManual(LifeEventsPayload.self, from: data, endpoint: "/api/life_events")
    }

    func createLifeEvent(_ draft: LifeEventDraft) async throws {
        _ = try await lifeEventRequest(method: "POST", path: "/api/life_events", body: draft.payload)
        CacheInvalidation.lifeEventMutated.invalidate()
    }

    func updateLifeEvent(id: String, _ draft: LifeEventDraft) async throws {
        _ = try await lifeEventRequest(method: "PATCH", path: "/api/life_events/\(id)", body: draft.patchPayload)
        CacheInvalidation.lifeEventMutated.invalidate()
    }

    func deleteLifeEvent(id: String) async throws {
        _ = try await lifeEventRequest(method: "DELETE", path: "/api/life_events/\(id)", body: nil)
        CacheInvalidation.lifeEventMutated.invalidate()
    }

    private static func decodeManual<T: Decodable>(_ type: T.Type, from data: Data, endpoint: String) throws -> T {
        do { return try decoder.decode(T.self, from: data) }
        catch { throw APIError.decodingFailed(endpoint: endpoint, error: error) }
    }

    private func lifeEventRequest(method: String, path: String, body: [String: Any]?) async throws -> Data {
        var req = URLRequest(url: try buildURL(path: path))
        req.httpMethod = method
        req.timeoutInterval = 15
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.authed.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            // Le serveur rédige le message (« Événement non enregistré, réessaie. », validation…).
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw APIError.serverError(code, (json?["message"] as? String) ?? "Événement non enregistré.")
        }
        return data
    }
}
