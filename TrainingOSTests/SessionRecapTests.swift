import XCTest
@testable import TrainingOS

/// Lot 2 — fonctions pures du récap de séance.
final class SessionRecapTests: XCTestCase {
    private let today = "2026-11-29"

    private func s(_ w: Double, _ r: Int, rir: Int? = nil) -> RecapSet { RecapSet(weight: w, reps: r, rir: rir) }
    private func h(_ date: String, _ sets: [RecapSet]) -> RecapHistoryEntry { RecapHistoryEntry(date: date, sets: sets) }

    private func exo(_ name: String, today sets: [RecapSet], history: [RecapHistoryEntry] = [],
                     tracking: String = "reps", bonus: Bool = false, muscle: String? = nil) -> RecapExerciseInput {
        RecapExerciseInput(name: name, tracking: tracking, isBonus: bonus, todaySets: sets,
                           history: history, primaryMuscle: muscle)
    }

    private func input(_ exercises: [RecapExerciseInput], program: [String]? = nil, duration: Double? = nil,
                       rpe: Double? = nil, meta: [String: RecapSessionMeta] = [:]) -> SessionRecapInput {
        SessionRecapInput(sessionName: "Push A", date: today, programExercises: program ?? exercises.map(\.name),
                          exercises: exercises, durationMin: duration, sessionRPE: rpe, pastSessionMeta: meta)
    }

    // MARK: Volume et delta

    func testVolumeIsSumOfLoadTimesRepsAndDeltaVsLastSameSession() {
        let bench = exo("Bench", today: [s(200, 8), s(200, 8)],                 // 3200
                        history: [h("2026-11-22", [s(200, 8), s(200, 6)]),      // 2800
                                  h("2026-11-15", [s(190, 8)])])
        let plank = exo("Plank", today: [s(0, 60)], tracking: "time")          // hors volume
        let recap = SessionRecapBuilder.build(input([bench, plank]))
        XCTAssertEqual(recap.volume, 3200)
        XCTAssertEqual(recap.volumeDeltaPct!, (3200.0 - 2800) / 2800 * 100, accuracy: 0.0001)
        XCTAssertEqual(recap.setCount, 3)
        XCTAssertEqual(recap.exerciseCount, 2)
        XCTAssertNil(SessionRecapBuilder.deltaPercent(today: 100, previous: nil))
        XCTAssertNil(SessionRecapBuilder.build(input([plank])).volume, "aucune série chargée → volume masqué")
    }

    func testPastDateWithoutSetsIsExcludedNotGuessed() {
        let bench = exo("Bench", today: [s(200, 8)], history: [h("2026-11-22", [])])
        XCTAssertTrue(SessionRecapBuilder.pastSessions(input([bench])).isEmpty)
        XCTAssertEqual(SessionRecapBuilder.build(input([bench])).verdict, .first)
    }

    // MARK: Verdict

    private func past(_ date: String, _ volume: Double) -> SessionRecapBuilder.PastSession {
        .init(date: date, volume: volume, setCount: 3, sets: [])
    }

    func testVerdictRules() {
        typealias B = SessionRecapBuilder
        XCTAssertEqual(B.verdict(today: 1000, past: [], recordCount: 0, date: today), .first)
        XCTAssertEqual(B.verdict(today: 1000, past: [past("2026-11-22", 900), past("2026-11-01", 950)],
                                 recordCount: 0, date: today), .best)
        // > dernière, ≥ 1 record, séance de volume ≥ il y a 28 jours → 4 semaines
        XCTAssertEqual(B.verdict(today: 1000, past: [past("2026-11-22", 900), past("2026-11-01", 1100)],
                                 recordCount: 1, date: today), .bestSince(weeks: 4))
        // > dernière sans record → dans la lignée
        XCTAssertEqual(B.verdict(today: 1000, past: [past("2026-11-22", 900), past("2026-11-01", 1100)],
                                 recordCount: 0, date: today), .inLine)
        // à 2 % près sous la dernière
        XCTAssertEqual(B.verdict(today: 985, past: [past("2026-11-22", 1000)], recordCount: 0, date: today), .inLine)
        XCTAssertEqual(B.verdict(today: 970, past: [past("2026-11-22", 1000)], recordCount: 3, date: today), .lighter)
        XCTAssertNil(B.verdict(today: nil, past: [past("2026-11-22", 1000)], recordCount: 0, date: today))
        XCTAssertEqual(RecapVerdict.bestSince(weeks: 4).title("Push A"), "Meilleure Push A depuis 4 semaines")
    }

    func testSubtitleIsFactual() {
        XCTAssertEqual(SessionRecapBuilder.subtitle(records: 0, deltaPct: -3.4, todayDuration: 52, lastDuration: 60),
                       "Aucun record · volume −3 % · 52 min vs 60 min")
        XCTAssertEqual(SessionRecapBuilder.subtitle(records: 2, deltaPct: nil, todayDuration: nil, lastDuration: 60),
                       "2 records")
    }

    // MARK: Records

    func testWeightRecordBeatsAllHistory() throws {
        let e = exo("Bench", today: [s(205, 5), s(195, 8)],
                    history: [h("2026-11-22", [s(195, 8)]), h("2026-10-01", [s(200, 3)])])
        let r = try XCTUnwrap(SessionRecapBuilder.record(for: e, today: today))
        XCTAssertEqual(r.kind, .weight)
        XCTAssertEqual(r.weight, 205); XCTAssertEqual(r.reps, 5)
        XCTAssertEqual(r.gainLbs, 5)
        XCTAssertEqual(r.previousWeight, 200); XCTAssertEqual(r.previousDate, "2026-10-01")
    }

    func testRepsRecordAtEqualOrHigherLoad() throws {
        let e = exo("Bench", today: [s(195, 10)],
                    history: [h("2026-11-22", [s(195, 8)]), h("2026-10-01", [s(200, 6)])])
        let r = try XCTUnwrap(SessionRecapBuilder.record(for: e, today: today))
        XCTAssertEqual(r.kind, .reps)
        XCTAssertEqual(r.reps, 10); XCTAssertEqual(r.previousReps, 8)
        XCTAssertEqual(r.previousDate, "2026-11-22")
        XCTAssertNil(r.gainLbs)
    }

    func testNoRecordWhenNotBetterOrNoHistory() {
        XCTAssertNil(SessionRecapBuilder.record(for: exo("Bench", today: [s(195, 8)],
                     history: [h("2026-11-22", [s(195, 8)])]), today: today))
        XCTAssertNil(SessionRecapBuilder.record(for: exo("Bench", today: [s(195, 8)]), today: today))
        XCTAssertNil(SessionRecapBuilder.record(for: exo("Bench", today: [s(195, 8)],
                     history: [h(today, [s(100, 1)])]), today: today), "l'entrée du jour n'est pas l'historique")
    }

    // MARK: Badges

    func testBadges() {
        typealias B = SessionRecapBuilder
        XCTAssertEqual(B.badge(today: [s(200, 8)], last: [s(195, 8)]), .heavier(5))
        XCTAssertEqual(B.badge(today: [s(190, 8)], last: [s(195, 8)]), .lighter(5))
        XCTAssertEqual(B.badge(today: [s(195, 8), s(195, 8)], last: [s(195, 8), s(195, 6)]), .moreReps(2))
        XCTAssertEqual(B.badge(today: [s(195, 5)], last: [s(195, 8)]), .fewerReps(3))
        XCTAssertEqual(B.badge(today: [s(195, 8)], last: [s(195, 8)]), .same)
        XCTAssertEqual(B.badge(today: [s(195, 8)], last: nil), .new)
        XCTAssertEqual(RecapBadge.fewerReps(3).trend, .down)
        XCTAssertEqual(RecapBadge.same.trend, .stable)
    }

    func testLastTimeIsFirstPriorEntryLikeFocus() {
        let history = [h(today, [s(1, 1)]), h("2026-11-22", [s(195, 7)]), h("2026-11-15", [s(190, 8)])]
        XCTAssertEqual(SessionRecapBuilder.lastTime(history, today: today)?.date, "2026-11-22")
    }

    func testSparklineSixSessionsChronologicalTodayLast() {
        let history = (1...7).map { h(String(format: "2026-11-%02d", $0), [s(100, $0)]) }
        let line = SessionRecapBuilder.sparkline(today: [s(100, 10), s(110, 5)], history: history, date: today)
        XCTAssertEqual(line, [300, 400, 500, 600, 700, 1000])
    }

    func testSetsText() {
        let f: (Double) -> String = { String(Int($0)) }
        XCTAssertEqual(SessionRecapBuilder.setsText([s(195, 8), s(195, 8), s(195, 6)], weight: f), "195 × 8 · 8 · 6")
        XCTAssertEqual(SessionRecapBuilder.setsText([s(195, 8), s(185, 6)], weight: f), "195 × 8 · 185 × 6")
    }

    // MARK: Muscles, effort, comparatif

    func testMusclesCountTodaySetsByPrimaryMuscle() {
        let recap = SessionRecapBuilder.build(input([
            exo("Bench", today: [s(200, 8), s(200, 8)], muscle: "Pectoraux"),
            exo("Fly", today: [s(30, 12)], muscle: "Pectoraux"),
            exo("Dips", today: [s(0, 10)], muscle: "Triceps"),
            exo("Mystère", today: [s(10, 10)], muscle: nil)
        ]))
        XCTAssertEqual(recap.muscles, [RecapMuscleLine(muscle: "Pectoraux", sets: 3),
                                       RecapMuscleLine(muscle: "Triceps", sets: 1)])
        XCTAssertTrue(SessionRecapBuilder.muscles([exo("X", today: [s(1, 1)])]).isEmpty, "sans mapping → section masquée")
    }

    func testEffortRIROnlyWhenEverySetHasIt() {
        XCTAssertEqual(SessionRecapBuilder.effort(sets: [s(1, 1, rir: 2), s(1, 1, rir: 3)], sessionRPE: 8), .rir(2.5))
        XCTAssertEqual(SessionRecapBuilder.effort(sets: [s(1, 1, rir: 2), s(1, 1)], sessionRPE: 8), .rpe(8))
        XCTAssertNil(SessionRecapBuilder.effort(sets: [s(1, 1)], sessionRPE: nil))
    }

    func testComparisonShowsOnlyRowsAvailableOnBothSides() throws {
        let bench = exo("Bench", today: [s(200, 8, rir: 2)], history: [h("2026-11-22", [s(195, 8)])])
        let recap = SessionRecapBuilder.build(input([bench], duration: 50, rpe: 8,
            meta: ["2026-11-22": RecapSessionMeta(durationMin: nil, rpe: 7)]))
        let c = try XCTUnwrap(recap.comparison)
        XCTAssertEqual(c.previousDate, "2026-11-22")
        // durée absente côté dernière séance ; effort RIR (jour) vs RPE (dernière) → ligne masquée
        XCTAssertEqual(c.rows.map(\.kind), [.volume, .sets])
    }

    func testBonusCount() {
        let recap = SessionRecapBuilder.build(input([exo("Bench", today: [s(200, 8)]),
                                                     exo("Curl", today: [s(30, 10)], bonus: true)],
                                                    program: ["Bench"]))
        XCTAssertEqual(recap.bonusCount, 1)
    }
}
