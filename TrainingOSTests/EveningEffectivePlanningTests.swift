import XCTest
import Combine
@testable import TrainingOS

@MainActor
final class EveningEffectivePlanningTests: XCTestCase {
    private let original = ["Cable Lateral Raise", "Dumbbell Lateral Raise", "Rear Delt Cable Fly",
                            "Barbell Upright Row", "Triceps Pushdown", "Single-Arm Triceps Extension",
                            "Neck Extension", "Neck Curl"]
    private let warmups = ["Wall Slides", "Thoracic Extension"]
    private let moved: Set<String> = ["Dumbbell Lateral Raise", "Neck Extension", "Neck Curl"]

    private func data(session: String, names: [String], logged: [String] = []) throws -> Data {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Fixtures.seanceDataJSON(today: session, todayDate: "2098-10-08")) as? [String: Any])
        json["full_program"] = [session: Dictionary(uniqueKeysWithValues: names.map { ($0, "3x10") })]
        json["exercise_order"] = [session: names]
        json["logged_today_names"] = logged
        return try JSONSerialization.data(withJSONObject: json)
    }

    private final class Owner: SeanceSoirViewModel {
        var fetch: ((String) async throws -> SeanceData)!
        override func fetchNamedSession(_ name: String) async throws -> SeanceData { try await fetch(name) }
    }

    /// Captures the first model mounted by WorkoutSeanceView, whose editable plan
    /// is seeded once on appearance. A later network value cannot repair that seed.
    func testPushBDoesNotMountMorningCacheBeforeEffectiveEveningArrives() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CacheService(directory: directory)
        cache.save(try data(session: "AM", names: warmups + Array(moved), logged: Array(moved)), for: "seance_data")
        let expected = original.filter { !moved.contains($0) }
        let fresh = try APIService.decoder.decode(SeanceData.self, from: data(session: "PM", names: expected))
        let vm = Owner(sessionName: "PM")
        vm.cacheService = cache
        var firstMounted: SeanceData?
        let subscription = vm.$seanceData.compactMap { $0 }.sink { if firstMounted == nil { firstMounted = $0 } }
        defer { subscription.cancel() }
        vm.fetch = { name in
            XCTAssertEqual(name, "PM")
            XCTAssertNil(vm.seanceData, "AM cache must never become the PM active model")
            await Task.yield()
            return fresh
        }
        await vm.load()
        let mounted = try XCTUnwrap(firstMounted)
        let visible = (mounted.exerciseOrder[mounted.today] ?? []).filter { !mounted.loggedTodayNames.contains($0) }
        XCTAssertEqual(visible, expected)
        XCTAssertEqual(vm.draftSessionType, "evening")
    }

    func testFailedNamedPMReadNeverFallsBackToMorning() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = Owner(sessionName: "PM")
        vm.cacheService = CacheService(directory: directory)
        vm.cacheService.save(try data(session: "AM", names: warmups), for: "seance_data")
        vm.fetch = { _ in throw URLError(.notConnectedToInternet) }
        await vm.load()
        XCTAssertNil(vm.seanceData)
        XCTAssertNotNil(vm.error)
    }

}
