import XCTest
@testable import TrainingOS

/// Rattrapage 7 jours (WatchSyncService.backfillRecentDaysIfNeeded) : un jour est relu dès qu'une
/// mesure de base manque, FC soir comprise.
final class WatchSyncBackfillTests: XCTestCase {
    private func entry(_ fields: [String: Any]) throws -> RecoveryEntry {
        var json: [String: Any] = ["date": "2026-12-10", "steps": 8000, "sleep_hours": 7.5,
                                   "resting_hr": 52, "hrv": 60, "hr_evening": 70]
        fields.forEach { json[$0.key] = $0.value }
        let data = try JSONSerialization.data(withJSONObject: json)
        return try APIService.decoder.decode(RecoveryEntry.self, from: data)
    }

    func testCompleteDayIsNotBackfilled() throws {
        XCTAssertFalse(WatchSyncService.needsBackfill(try entry([:])))
    }

    func testMissingEveningHRTriggersBackfill() throws {
        XCTAssertTrue(WatchSyncService.needsBackfill(try entry(["hr_evening": NSNull()])))
    }

    func testMissingDayAndCoreMetricsTriggerBackfill() throws {
        XCTAssertTrue(WatchSyncService.needsBackfill(nil))
        XCTAssertTrue(WatchSyncService.needsBackfill(try entry(["steps": NSNull()])))
        XCTAssertTrue(WatchSyncService.needsBackfill(try entry(["hrv": NSNull()])))
    }
}
