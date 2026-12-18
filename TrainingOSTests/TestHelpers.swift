//
//  TestHelpers.swift
//  TrainingOSTests
//

import Foundation
@testable import TrainingOS

// MARK: - CacheService factory

func makeTempCacheService() -> CacheService {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("tests-cache-\(UUID().uuidString)", isDirectory: true)
    return CacheService(directory: tmp)
}

// MARK: - MockURLProtocol

final class MockURLProtocol: URLProtocol {
    static var responseData: Data = Data()
    static var responseStatusCode: Int = 200

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: MockURLProtocol.responseStatusCode,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: MockURLProtocol.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

func makeMockURLSession(statusCode: Int, data: Data = Data()) -> URLSession {
    MockURLProtocol.responseStatusCode = statusCode
    MockURLProtocol.responseData = data
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

// MARK: - Fixture JSON helpers

enum Fixtures {
    /// Build a minimal SeanceData JSON blob for tests.
    static func seanceDataJSON(
        today: String = "Push A",
        todayDate: String,
        alreadyLogged: Bool = false,
        exerciseName: String = "Bench Press",
        historyDate: String? = nil,
        historyWeight: Double = 80.0,
        historyReps: String = "5"
    ) -> Data {
        let historyJSON: String
        if let hDate = historyDate {
            historyJSON = """
            [{"date": "\(hDate)", "weight": \(historyWeight), "reps": "\(historyReps)"}]
            """
        } else {
            historyJSON = "[]"
        }
        let json = """
        {
            "today": "\(today)",
            "today_date": "\(todayDate)",
            "already_logged": \(alreadyLogged ? "true" : "false"),
            "schedule": {"Lun": "\(today)"},
            "full_program": {"\(today)": {"\(exerciseName)": "4x5-7"}},
            "weights": {
                "\(exerciseName)": {
                    "current_weight": \(historyWeight),
                    "last_reps": "\(historyReps)",
                    "last_logged": "\(historyDate ?? todayDate)",
                    "history": \(historyJSON),
                    "by_equipment": {"machine": {"current_weight": \(historyWeight), "last_reps": "\(historyReps)",
                                                 "history": \(historyJSON)}}
                }
            },
            "week": 1,
            "inventory_types": {},
            "exercise_order": {}
        }
        """
        return Data(json.utf8)
    }

    /// Entrée `weights` avec ses données par équipement, comme le serveur les envoie (lot 3.1).
    static func withEquipment(_ entry: [String: Any], _ equipment: String = "machine") -> [String: Any] {
        var out = entry; out["by_equipment"] = [equipment: entry.filter { $0.key != "by_equipment" }]
        return out
    }
}

// MARK: - Semaine effective (lot 1)

extension EffectiveWeek {
    /// Semaine effective réduite à une date (fixture) ; modified = false.
    static func single(date: String, morning: String?, evening: String?) -> EffectiveWeek {
        EffectiveWeek(start: date, end: date, days: [EffectiveDay(
            date: date, day: "Lun",
            morning: EffectiveSlot(session: morning, planned: morning, modified: false),
            evening: EffectiveSlot(session: evening, planned: evening, modified: false))])
    }
}
