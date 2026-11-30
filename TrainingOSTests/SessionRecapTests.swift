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
        .init(date: date, volumes: ["Bench": volume], setCounts: ["Bench": 3], sets: [])
    }
    private func v(_ volume: Double) -> [String: Double] { ["Bench": volume] }

    func testVerdictRules() {
        typealias B = SessionRecapBuilder
        XCTAssertEqual(B.verdict(today: v(1000), past: [], recordCount: 0, date: today), .first)
        XCTAssertEqual(B.verdict(today: v(1000), past: [past("2026-11-22", 900), past("2026-11-01", 950)],
                                 recordCount: 0, date: today), .best)
        // > dernière, ≥ 1 record, séance de volume ≥ il y a 28 jours → 4 semaines
        XCTAssertEqual(B.verdict(today: v(1000), past: [past("2026-11-22", 900), past("2026-11-01", 1100)],
                                 recordCount: 1, date: today), .bestSince(weeks: 4))
        // > dernière sans record → dans la lignée
        XCTAssertEqual(B.verdict(today: v(1000), past: [past("2026-11-22", 900), past("2026-11-01", 1100)],
                                 recordCount: 0, date: today), .inLine)
        // à 2 % près sous la dernière
        XCTAssertEqual(B.verdict(today: v(985), past: [past("2026-11-22", 1000)], recordCount: 0, date: today), .inLine)
        XCTAssertEqual(B.verdict(today: v(970), past: [past("2026-11-22", 1000)], recordCount: 3, date: today), .lighter)
        XCTAssertNil(B.verdict(today: [:], past: [past("2026-11-22", 1000)], recordCount: 0, date: today))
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
    }

    func testLastTimeIsFirstPriorEntryLikeFocus() {
        let history = [h(today, [s(1, 1)]), h("2026-11-22", [s(195, 7)]), h("2026-11-15", [s(190, 8)])]
        XCTAssertEqual(SessionRecapBuilder.lastTime(history, today: today)?.date, "2026-11-22")
    }

    func testSparklineSixSessionsChronologicalTodayLast() {
        let history = (1...7).map { h(String(format: "2026-11-%02d", $0), [s(100, $0)]) }
        let line = SessionRecapBuilder.sparkline(today: [s(100, 10), s(110, 5)], history: history, date: today)
        // 1RM estimé (Epley) de la meilleure série : 5 séances précédentes (reps 3…7) puis aujourd'hui (100 × 10).
        let prior: [Double] = [3.0, 4.0, 5.0, 6.0, 7.0].map { (reps: Double) -> Double in 100 * (1 + reps / 30) }
        let todayBest: Double = 100 * (1 + 10.0 / 30)
        let expected: [Double] = prior + [todayBest]
        XCTAssertEqual(line.count, 6)
        for (a, b) in zip(line, expected) { XCTAssertEqual(a, b, accuracy: 0.0001) }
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

    // MARK: Retour terrain Pull B du 29 nov.

    /// 1. Séries : une seule définition (chronométrées incluses), case ET comparatif, séance précédente aussi.
    func testFieldSetCountIncludesTimedSetsEverywhere() throws {
        let rope = exo("Rope Hammer Curl", today: [s(150, 7), s(150, 8)],
                       history: [h("2026-11-22", [s(140, 12), s(140, 12), s(140, 12)])])
        let hang = exo("Deadhang", today: [s(0, 30), s(0, 30)],
                       history: [h("2026-11-22", [s(0, 60)])], tracking: "time")
        let recap = SessionRecapBuilder.build(input([rope, hang]))
        XCTAssertEqual(recap.setCount, 4)
        let sets = try XCTUnwrap(recap.comparison?.rows.first { $0.kind == .sets })
        XCTAssertEqual(sets.today, 4, "même chiffre que la case Séries")
        XCTAssertEqual(sets.previous, 4, "séance précédente : 3 + 1 chronométrée")
    }

    /// 2. Rope Hammer Curl : 140 × 12·12·12 → 150 × 7·8 ⇒ « +10 lbs » en neutre, courbe en baisse.
    func testFieldRopeHammerHeavierButLowerE1RMIsNeutral() throws {
        let last = [s(140, 12), s(140, 12), s(140, 12)]
        let today = [s(150, 7), s(150, 8)]
        let badge = SessionRecapBuilder.badge(today: today, last: last)
        XCTAssertEqual(badge, .heavier(10))
        XCTAssertEqual(SessionRecapBuilder.badgeTrend(badge, today: today, last: last), .stable)
        let line = SessionRecapBuilder.line(for: exo("Rope Hammer Curl", today: today,
                                                      history: [h("2026-11-22", last)]), today: self.today)
        XCTAssertEqual(line.badgeTrend, .stable)
        XCTAssertEqual(line.sparkline.count, 2)
        XCTAssertLessThan(try XCTUnwrap(line.sparkline.last), try XCTUnwrap(line.sparkline.first), "courbe en baisse")
        XCTAssertEqual(SessionRecapBuilder.badgeTrend(.moreReps(2), today: [s(140, 14)], last: [s(140, 12)]), .up)
        XCTAssertEqual(SessionRecapBuilder.badgeTrend(.fewerReps(3), today: [s(140, 9)], last: [s(140, 12)]), .down)
    }

    /// 3. Delta et verdict sur les exercices communs ; Cable Row « Nouveau » hors comparaison.
    func testFieldVolumeDeltaOnCommonExercisesOnly() throws {
        let rope = exo("Rope Hammer Curl", today: [s(150, 8)], history: [h("2026-11-22", [s(140, 10)])])  // 1200 vs 1400
        let row = exo("Cable Row", today: [s(100, 10)])                                                     // nouveau
        let recap = SessionRecapBuilder.build(input([rope, row]))
        XCTAssertEqual(recap.volume, 2200, "volume affiché complet")
        XCTAssertEqual(try XCTUnwrap(recap.volumeDeltaPct), (1200.0 - 1400) / 1400 * 100, accuracy: 0.0001)
        XCTAssertTrue(recap.volumeDeltaOnCommonExercises)
        XCTAssertTrue(recap.verdictSubtitle.contains("à exercices égaux"), recap.verdictSubtitle)
        XCTAssertEqual(recap.verdict, .lighter, "1200 < 1400 × 0,98 sur le périmètre commun")
        XCTAssertEqual(recap.exercises.first { $0.name == "Cable Row" }?.badge, .new)
        XCTAssertEqual(recap.comparison?.rows.first { $0.kind == .volume }?.today, 1200)
        XCTAssertNil(SessionRecapBuilder.commonVolumes(["Cable Row": 1000],
                     .init(date: "2026-11-22", volumes: ["Rope Hammer Curl": 1400], setCounts: ["Rope Hammer Curl": 1], sets: [])),
                     "aucun exercice commun → pas de delta")
    }

    /// 4. Deadhang chronométré : « 30 s · 30 s », dernière fois « 60 s », ni badge ni courbe.
    func testFieldDeadhangTimedFormatWithoutBadge() {
        let line = SessionRecapBuilder.line(for: exo("Deadhang", today: [s(0, 30), s(0, 30)],
                                                      history: [h("2026-11-22", [s(0, 60)])], tracking: "time"),
                                            today: today)
        let f: (Double) -> String = { String(Int($0)) }
        XCTAssertEqual(SessionRecapBuilder.setsText(line.todaySets, tracking: "time", weight: f), "30 s · 30 s")
        XCTAssertEqual(SessionRecapBuilder.setsText(line.lastTimeSets ?? [], tracking: "time", weight: f), "60 s")
        XCTAssertNil(line.badge); XCTAssertNil(line.badgeTrend)
        XCTAssertTrue(line.sparkline.isEmpty)
        XCTAssertEqual(SessionRecapBuilder.setsText([s(0, 12), s(0, 10)], weight: f), "12 · 10", "jamais « 0 × »")
    }

    /// 5. Bayesian, charges variables : regroupement des charges consécutives.
    func testFieldBayesianVariableLoadsFormat() {
        let f: (Double) -> String = { String(Int($0)) }
        XCTAssertEqual(SessionRecapBuilder.setsText([s(110, 10), s(120, 12), s(120, 12)], weight: f),
                       "110 × 10 · 120 × 12 · 12")
    }

    /// 6. Nom : préfixe du jour retiré (verdict, en-tête, comparatif lisent recap.sessionName).
    func testFieldSessionNameWithoutWeekday() throws {
        XCTAssertEqual(SessionNameFormat.display("Vendredi Pull B"), "Pull B")
        XCTAssertEqual(SessionNameFormat.display("Pull B"), "Pull B")
        XCTAssertEqual(SessionNameFormat.display("Lundi"), "Lundi")
        // Lot 2 : mêmes cas que le serveur (utils.canonical_session_name), fixture partagée.
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/session_name_canonical.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
        let cases = try XCTUnwrap(json["cases"] as? [[String]])
        XCTAssertFalse(cases.isEmpty)
        for pair in cases { XCTAssertEqual(SessionNameFormat.display(pair[0]), pair[1], pair[0]) }
        let recap = SessionRecapBuilder.build(SessionRecapInput(sessionName: "Vendredi Pull B", date: today,
            programExercises: ["Row"], exercises: [exo("Row", today: [s(100, 10)])],
            durationMin: nil, sessionRPE: nil, pastSessionMeta: [:]))
        XCTAssertEqual(recap.sessionName, "Pull B")
        XCTAssertEqual(recap.verdictTitle, "Première Pull B enregistrée")
    }

    // MARK: Aucun exercice fait ne disparaît ; Séries du comparatif sur les exercices communs

    private let f: (Double) -> String = { String(Int($0)) }

    func testUnilateralTimedExerciseAppearsWithNativeFormat() {
        let log = ExerciseLogResult(name: "Copenhagen", weight: 0, reps: "",
            sets: [["left": ["time": 30], "right": ["time": 30]], ["left": ["time": 25], "right": ["time": 30]]],
            trackingType: "time")
        let e = SessionRecapBuilder.exerciseInput(name: "Copenhagen", log: log, tracking: "time", history: [], muscle: nil)
        let recap = SessionRecapBuilder.build(input([e]))
        let line = recap.exercises.first { $0.name == "Copenhagen" }
        XCTAssertNotNil(line)
        XCTAssertEqual(SessionRecapBuilder.setsText(line?.todaySets ?? [], tracking: "time", weight: f),
                       "G 30 s · D 30 s · G 25 s · D 30 s")
        XCTAssertNil(line?.badge); XCTAssertEqual(line?.sparkline, [])
        XCTAssertEqual(recap.setCount, 2)
    }

    func testCarryAppearsWithDistanceAndCountsInSets() {
        let log = ExerciseLogResult(name: "Farmer Carry", weight: 100, reps: "",
            sets: [["weight": 100.0, "distance_m": 40], ["weight": 100.0, "distance_m": 40]], trackingType: "carry")
        let e = SessionRecapBuilder.exerciseInput(name: "Farmer Carry", log: log, tracking: "carry", history: [], muscle: nil)
        let recap = SessionRecapBuilder.build(input([e]))
        let line = recap.exercises.first { $0.name == "Farmer Carry" }
        XCTAssertEqual(SessionRecapBuilder.setsText(line?.todaySets ?? [], tracking: "carry", weight: f), "40 m · 40 m")
        XCTAssertNil(line?.badge)
        XCTAssertEqual(recap.setCount, 2)
        XCTAssertNil(recap.volume, "un porté n'entre pas dans le volume charge × reps")
    }

    func testUnreadableLogStillAppearsAsDone() {
        // Format inattendu : l'exercice reste visible (« Fait ») ; un log warning est émis (non vérifiable ici).
        let log = ExerciseLogResult(name: "Mystère", weight: 0, reps: "", sets: [["foo": 1]], trackingType: "reps")
        let e = SessionRecapBuilder.exerciseInput(name: "Mystère", log: log, tracking: "reps", history: [], muscle: nil)
        XCTAssertTrue(e.todaySets.isEmpty)
        let recap = SessionRecapBuilder.build(input([e]))
        let line = recap.exercises.first { $0.name == "Mystère" }
        XCTAssertNotNil(line, "jamais d'omission silencieuse")
        XCTAssertEqual(SessionRecapBuilder.setsText(line?.todaySets ?? [], tracking: "reps", weight: f), "Fait")
        XCTAssertNil(line?.badge)
        XCTAssertEqual(recap.exerciseCount, 1)
        XCTAssertEqual(recap.setCount, 1, "entrées brutes du log")
    }

    func testComparisonSetsOnCommonExercises() throws {
        let rope = exo("Rope Hammer Curl", today: [s(150, 7), s(150, 8)],
                       history: [h("2026-11-22", [s(140, 12), s(140, 12), s(140, 12)])])
        let row = exo("Cable Row", today: [s(100, 10)])   // Nouveau : hors périmètre commun
        let recap = SessionRecapBuilder.build(input([rope, row]))
        XCTAssertEqual(recap.setCount, 3, "case du haut : total complet du jour")
        let c = try XCTUnwrap(recap.comparison)
        let sets = try XCTUnwrap(c.rows.first { $0.kind == .sets })
        XCTAssertEqual(sets.today, 2); XCTAssertEqual(sets.previous, 3)
        XCTAssertTrue(c.setsOnCommonExercises)
    }

    // MARK: Lot 4 — récap depuis les données ENREGISTRÉES seules (sans instantané)

    /// Payload enregistré : forme réelle de /api/seance_data (sets_json, reps CSV, session_type).
    private func savedData(_ weightsJSON: String, order: [String], program: [String],
                           schedule: [String: String] = [:],
                           fullProgram extra: [String: [String: SafeString]] = [:]) throws -> SeanceData {
        let weights = try JSONDecoder().decode([String: WeightData].self, from: Data(weightsJSON.utf8))
        var full = extra
        full["Pull B"] = Dictionary(uniqueKeysWithValues: program.map { ($0, SafeString("3x10")) })
        return SeanceData(today: "Pull B", todayDate: today, alreadyLogged: true, schedule: schedule,
                          fullProgram: full, weights: weights, week: 1,
                          inventoryTypes: [:],
                          inventoryTracking: ["Cable Row": "reps", "Deadhang": "time", "Farmer's Carry": "carry",
                                              "Curl": "reps"],
                          exerciseOrder: ["Pull B": order])
    }

    private func session(_ json: String) throws -> SessionEntry {
        try JSONDecoder().decode(SessionEntry.self, from: Data(json.utf8))
    }

    private let savedWeights = """
    {
      "Cable Row": {"history": [
        {"date": "2026-11-29", "weight": 150, "reps": "10,8", "session_type": "morning",
         "sets": [{"weight": 150, "reps": "10", "rir": 2}, {"weight": 150, "reps": "8", "rir": 1}]},
        {"date": "2026-11-22", "weight": 140, "reps": "10,10",
         "sets": [{"weight": 140, "reps": "10"}, {"weight": 140, "reps": "10"}]}]},
      "Deadhang": {"history": [
        {"date": "2026-11-29", "weight": 0, "reps": "60", "session_type": "morning",
         "sets": [{"reps": "60", "weight": 0, "set_volume": 0.0, "total_weight": 0.0}]}]},
      "Farmer's Carry": {"history": [
        {"date": "2026-11-29", "weight": 225, "reps": "20,40", "session_type": "morning",
         "sets": [{"weight": 225, "distance_m": 20}, {"weight": 225, "distance_m": 40}]}]},
      "Curl": {"history": [
        {"date": "2026-11-29", "weight": 30, "reps": "12", "session_type": "bonus",
         "sets": [{"weight": 30, "reps": "12", "rir": 0}]}]}
    }
    """

    func testRecapBuildsFromSavedDataAloneWithoutSnapshot() throws {
        let data = try savedData(savedWeights, order: ["Deadhang", "Cable Row", "Farmer's Carry"],
                                 program: ["Cable Row", "Deadhang", "Farmer's Carry"])
        let today = try session(#"{"exos": ["Cable Row", "Deadhang", "Farmer's Carry", "Curl"], "duration_min": 52, "rpe": 7.5, "session_count": 1}"#)
        let recap = try XCTUnwrap(SessionRecapBuilder.build(saved: data, session: today, muscles: [:], sessions: [:]))
        XCTAssertEqual(recap.exercises.map(\.name), ["Deadhang", "Cable Row", "Farmer's Carry", "Curl"],
                       "ordre du programme, puis hors programme")
        let text = { (n: String) in
            SessionRecapBuilder.setsText(recap.exercises.first { $0.name == n }!.todaySets,
                                         tracking: recap.exercises.first { $0.name == n }!.tracking, weight: self.f)
        }
        XCTAssertEqual(text("Cable Row"), "150 × 10 · 8")
        XCTAssertEqual(text("Deadhang"), "60 s")
        XCTAssertEqual(text("Farmer's Carry"), "20 m · 40 m", "porté : distances du reps CSV")
        XCTAssertEqual(recap.durationMin, 52, "durée de la séance serveur")
        XCTAssertEqual(recap.effort, .rir(1), "RIR enregistré (2, 1, 0) prioritaire sur le RPE")
        XCTAssertEqual(recap.volume, 150 * 18 + 30 * 12)
        XCTAssertEqual(recap.setCount, 2 + 1 + 2 + 1)
        XCTAssertEqual(recap.bonusCount, 1)
        XCTAssertEqual(recap.records.first?.exercise, "Cable Row", "record recalculé depuis l'historique")
        XCTAssertNotNil(recap.comparison, "dernière Pull B du 22 nov. comparée")
    }

    func testSavedRecapHidesWhatIsNotStored() throws {
        let data = try savedData(savedWeights, order: ["Deadhang"], program: ["Deadhang"])
        // Multi-créneaux : le RPE scalaire n'est que celui du créneau principal → masqué. Durée inconnue → masquée.
        let today = try session(#"{"exos": ["Deadhang"], "rpe": 8, "session_count": 2, "slots": [{"type": "morning", "label": "AM"}, {"type": "evening", "label": "PM"}]}"#)
        let recap = try XCTUnwrap(SessionRecapBuilder.build(saved: data, session: today, muscles: [:], sessions: [:]))
        XCTAssertNil(recap.durationMin)
        XCTAssertNotEqual(recap.effort, .rpe(8))
        let empty = try savedData("{}", order: [], program: [])
        XCTAssertNil(SessionRecapBuilder.build(saved: empty, session: nil, muscles: [:], sessions: [:]))
    }

    func testFinishRemainingRecapCoversBothParts() throws {
        // 1re partie enregistrée (Cable Row, Deadhang, Carry) ; reprise « Finir la séance » : seul Face Pull dans l'instantané.
        let data = try savedData(savedWeights, order: ["Cable Row", "Deadhang", "Farmer's Carry", "Face Pull"],
                                 program: ["Cable Row", "Deadhang", "Farmer's Carry", "Face Pull"])
        let facePull = ExerciseLogResult(name: "Face Pull", weight: 50, reps: "15,15",
                                         sets: [["weight": 50.0, "reps": "15"], ["weight": 50.0, "reps": "15"]],
                                         trackingType: "reps")
        let snapshot = SessionRecapSnapshot(sessionName: "Pull B",
            coachingContext: .init(date: today, sessionType: "morning", sessionName: "Pull B"),
            durationMin: 12, logResults: ["Face Pull": facePull], exercises: ["Face Pull"], rpe: nil,
            comment: "", energyPre: nil, previousVolume: nil)
        let recap = SessionRecapBuilder.build(snapshot: snapshot, data: data, tracking: data.inventoryTracking,
                                              muscles: [:], sessions: [:], sessionType: "morning")
        XCTAssertEqual(Set(recap.exercises.map(\.name)), ["Cable Row", "Deadhang", "Farmer's Carry", "Face Pull"],
                       "les deux parties ; le Curl du créneau bonus n'entre pas")
        XCTAssertEqual(recap.setCount, 2 + 1 + 2 + 2)
    }

    // MARK: Demain (planning effectif)

    func testTomorrowFollowsMovedSession() throws {
        let program: [String: [String: SafeString]] = [
            "Legs": ["Squat": SafeString("5x5"), "RDL": SafeString("3x8")],
            "Push A": ["Bench": SafeString("5x5")]]
        func plan(_ schedule: [String: String], _ week: EffectiveWeek? = nil) -> DashboardPlan {
            DashboardPlan(programme: .init(active_program_id: "p", current_program_id: "p", schedule: schedule,
                                           full_program: program, effective_week: week), eveningSchedule: [:])
        }
        // 29 nov. 2026 = dimanche → demain lundi 30. Legs déplacée du mardi au lundi dans le planning.
        let moved = TomorrowPlan.resolve(todayDate: today, plan: plan(["Lun": "Legs", "Mar": "Push A"]))
        XCTAssertEqual(moved, TomorrowPlan(kind: .session(name: "Legs", exerciseCount: 2), weekday: "LUN", day: 30))
        // Calculé depuis la date du payload, pas l'heure de l'appareil.
        XCTAssertEqual(TomorrowPlan.resolve(todayDate: "2026-11-30", plan: plan(["Mar": "Push A"]))?.kind,
                       .session(name: "Push A", exerciseCount: 1))
        // Séance hors programme actif → repos (même règle que sessions_for_date).
        XCTAssertEqual(TomorrowPlan.resolve(todayDate: today, plan: plan(["Lun": "Ancienne"]))?.kind, .rest)
        XCTAssertNil(TomorrowPlan.resolve(todayDate: today, plan: nil), "planning inconnu → carte masquée")
        // Lot 1 : un changement daté de demain gagne sur le planning hebdomadaire.
        let week = EffectiveWeek(start: "2026-11-23", end: "2026-12-06", days: [
            EffectiveDay(date: "2026-11-30", day: "Lun",
                         morning: EffectiveSlot(session: "Push A", planned: "Legs", modified: true),
                         evening: EffectiveSlot(session: nil, planned: nil, modified: false))])
        XCTAssertEqual(TomorrowPlan.resolve(todayDate: today, plan: plan(["Lun": "Legs"], week))?.kind,
                       .session(name: "Push A", exerciseCount: 1))
    }

    // MARK: Silhouette (muscle principal → zone, séries faites)

    func testZoneSetsFollowPrimaryMuscleAndSetCount() {
        var lat = exo("Lat Pulldown", today: [s(160, 10), s(160, 9)], muscle: "Grand dorsal")
        lat.zone = .generalBack
        var row = exo("Cable Row", today: [s(150, 10), s(150, 8), s(150, 8)], muscle: "Haut du dos")
        row.zone = .generalBack
        var curl = exo("Curl", today: [s(30, 12)], muscle: "Biceps")
        curl.zone = .biceps
        let grip = exo("Wrist Curl", today: [s(20, 15)], muscle: "Fléchisseurs du poignet")   // sans zone
        let recap = SessionRecapBuilder.build(input([lat, row, curl, grip]))
        XCTAssertEqual(recap.zoneSets, [.generalBack: 5, .biceps: 1])
        XCTAssertTrue(recap.muscles.contains { $0.muscle == "Fléchisseurs du poignet" }, "barre conservée sans zone")
    }

    // MARK: Page 2 — règle de couleur du badge (neutre seulement si texte et 1RM s'opposent)

    func testBadgeColorFieldCases() {
        typealias B = SessionRecapBuilder
        // Single-Arm Lat Pulldown 280 × 12·12·8 → 12·12·12 : 1RM égal, texte en hausse ⇒ hausse.
        let latLast = [s(280, 12), s(280, 12), s(280, 8)], latToday = [s(280, 12), s(280, 12), s(280, 12)]
        XCTAssertEqual(B.badge(today: latToday, last: latLast), .moreReps(4))
        XCTAssertEqual(B.badgeTrend(.moreReps(4), today: latToday, last: latLast), .up)
        // Rope Hammer 140 × 12·12·12 → 150 × 7·8 : charge ↑, 1RM ↓ ⇒ neutre.
        let ropeLast = [s(140, 12), s(140, 12), s(140, 12)], ropeToday = [s(150, 7), s(150, 8)]
        XCTAssertEqual(B.badgeTrend(B.badge(today: ropeToday, last: ropeLast), today: ropeToday, last: ropeLast), .stable)
        // Reverse curls (réel, 21 → 29 nov.) 80 × 15·15·9 → 80 × 12·10·10 : « −7 reps », 1RM ↓ ⇒ baisse.
        let revLast = [s(80, 15), s(80, 15), s(80, 9)], revToday = [s(80, 12), s(80, 10), s(80, 10)]
        XCTAssertEqual(B.badge(today: revToday, last: revLast), .fewerReps(7))
        XCTAssertEqual(B.badgeTrend(.fewerReps(7), today: revToday, last: revLast), .down)
        // 1RM égal, texte en baisse ⇒ baisse (symétrique du Lat Pulldown).
        XCTAssertEqual(B.badgeTrend(.fewerReps(4), today: latLast, last: latToday), .down)
        XCTAssertEqual(B.badgeTrend(.same, today: latToday, last: latToday), .stable)
        XCTAssertEqual(B.badgeTrend(.new, today: latToday, last: nil), .up)
    }

    // MARK: Page 2 — format : groupes insécables, coupure seulement entre charges

    func testSetsGroupsBreakOnlyBetweenLoads() {
        typealias B = SessionRecapBuilder
        XCTAssertEqual(B.setsGroups([s(110, 10), s(120, 12), s(120, 12)], weight: f), ["110 × 10", "120 × 12 · 12"])
        XCTAssertEqual(B.setsGroups([s(195, 8), s(195, 8), s(195, 6)], weight: f), ["195 × 8 · 8 · 6"], "charge unique : un groupe")
        XCTAssertEqual(B.setsGroups([s(0, 12), s(0, 10)], weight: f), ["12 · 10"])
        XCTAssertEqual(B.setsGroups([RecapSet(weight: 0, reps: 30, rir: nil), RecapSet(weight: 0, reps: 30, rir: nil)],
                                    tracking: "time", weight: f), ["30 s · 30 s"])
        XCTAssertEqual(B.setsGroups([], weight: f), ["Fait"])
        let groups = B.setsGroups([s(100, 10), s(110, 8), s(110, 8), s(120, 6)], weight: f)
        XCTAssertFalse(groups.contains { $0.hasPrefix("·") || $0.hasPrefix(" ") }, "aucune ligne ne commence par « · »")
        XCTAssertEqual(groups.joined(separator: " · "),
                       B.setsText([s(100, 10), s(110, 8), s(110, 8), s(120, 6)], weight: f), "même texte sur une ligne")
    }

    // MARK: Page 2 — tout muscle des barres a une zone, sinon il est listé (et loggé)

    func testEveryBarMuscleHasZoneOrIsReportedWithoutZone() {
        var lat = exo("Lat Pulldown", today: [s(160, 10)], muscle: "Grand dorsal")
        lat.zone = MuscleMapper.zone(for: "Grand dorsal")
        let rev = exo("Reverse curls", today: [s(80, 12)], muscle: "Brachioradialis")
        let grip = exo("Gripper", today: [s(0, 20)], muscle: "Fléchisseurs des doigts")
        let recap = SessionRecapBuilder.build(input([lat, rev, grip]))
        XCTAssertEqual(recap.musclesWithoutZone, ["Brachioradialis", "Fléchisseurs des doigts"],
                       "avant-bras : l'image n'a pas de zone avant-bras")
        let withZone = Set([lat].compactMap(\.primaryMuscle))
        XCTAssertEqual(Set(recap.muscles.map(\.muscle)), withZone.union(recap.musclesWithoutZone))
        XCTAssertNil(MuscleMapper.zone(for: "Brachioradialis"))
        XCTAssertNil(MuscleMapper.zone(for: "Fléchisseurs des doigts"))
    }

    // MARK: Mémo — un seul calcul tant que les données sources ne changent pas

    func testSavedRecapComputedOncePerSourceChange() throws {
        let memo = SessionRecapMemo()
        let data = try savedData(savedWeights, order: ["Cable Row"], program: ["Cable Row"])
        let today = try session(#"{"exos": ["Cable Row"], "duration_min": 52, "session_count": 1}"#)
        // Ce que fait la vue à chaque rendu : clé des sources, puis lecture du mémo.
        func render(_ d: SeanceData, _ s: SessionEntry?) -> SessionRecap? {
            let key = SessionRecapBuilder.savedSourceKey(data: d, session: s, muscles: [:], sessions: [:])
            return memo.recap(key: key) { SessionRecapBuilder.build(saved: d, session: s, muscles: [:], sessions: [:]) }
        }
        let first = render(data, today)
        let second = render(data, today)
        XCTAssertEqual(memo.buildCount, 1, "deux rendus sans changement ⇒ un seul calcul (un seul avertissement)")
        XCTAssertEqual(first, second)

        // Données du jour modifiées (série ajoutée) ⇒ recalcul.
        let edited = try savedData(savedWeights.replacingOccurrences(of: #""reps": "10,8""#, with: #""reps": "10,8,6""#)
            .replacingOccurrences(of: #"{"weight": 150, "reps": "8", "rir": 1}]"#,
                                  with: #"{"weight": 150, "reps": "8", "rir": 1}, {"weight": 150, "reps": "6", "rir": 0}]"#),
            order: ["Cable Row"], program: ["Cable Row"])
        let third = render(edited, today)
        XCTAssertEqual(memo.buildCount, 2)
        XCTAssertNotEqual(third?.setCount, first?.setCount)

        // Séance serveur modifiée (durée) ⇒ recalcul ; puis stable.
        let longer = try session(#"{"exos": ["Cable Row"], "duration_min": 60, "session_count": 1}"#)
        _ = render(edited, longer); _ = render(edited, longer)
        XCTAssertEqual(memo.buildCount, 3)
    }

    func testBonusCount() {
        let recap = SessionRecapBuilder.build(input([exo("Bench", today: [s(200, 8)]),
                                                     exo("Curl", today: [s(30, 10)], bonus: true)],
                                                    program: ["Bench"]))
        XCTAssertEqual(recap.bonusCount, 1)
    }
}
