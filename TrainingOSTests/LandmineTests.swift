import XCTest
import SwiftUI
import UIKit
@testable import TrainingOS

@MainActor
final class LandmineTests: XCTestCase {
    /// Lot 1 équipement : formule unique saisie → total, et son inverse.
    func testEveryFormulaAndInverse() {
        let cases: [(String, Double, Double)] = [
            ("barbell", 35, 115), ("trap_bar", 35, 125), ("smith", 35, 70), ("plate_machine", 35, 70),
            ("dumbbell", 25, 50), ("cable_double", 25, 50), ("landmine", 35, 35), ("ez_bar", 35, 35),
            ("cable_single", 35, 35), ("machine", 35, 35), ("dumbbell_single", 35, 35),
            ("press", 35, 35), ("fixed_weight", 35, 35), ("bodyweight", 35, 35)]
        for (eq, input, total) in cases {
            XCTAssertEqual(ExerciseCalculator.totalWeight(for: input, equipmentType: eq, barWeight: 55), total, eq)
            if eq != "bodyweight" {
                XCTAssertEqual(ExerciseCalculator.inputHint(currentWeight: total, equipmentType: eq, barWeight: 55), input, eq)
            }
        }
        // Barre droite : 45 fixe, jamais le poids de barre du catalogue.
        XCTAssertEqual(ExerciseCalculator.totalWeight(for: 35, equipmentType: "barbell", barWeight: 20), 115)
        // Équipement inconnu : tel quel, aucun ×2 inventé.
        XCTAssertEqual(ExerciseCalculator.totalWeight(for: 35, equipmentType: "inconnu"), 35)
        XCTAssertEqual(ExerciseCalculator.inputHint(currentWeight: 10, equipmentType: "trap_bar", barWeight: 55), 0)
    }

    func testTrapBarDraftLogPayloadVolumeRecoveryAllSourcesAndUnits() throws {
        let units = UnitSettings.shared
        let previous = units.isKg
        defer { units.isKg = previous }
        for kg in [false, true] {
            units.isKg = kg
            for source in ["morning", "evening", "bonus"] {
                let date = "trapbar-\(UUID().uuidString)"
                let store = ExerciseDraftPersistence(date: date, sessionType: source, exerciseName: "Trap Deadlift")
                defer { store.clear() }
                let bar = units.toStorage(kg ? 20 : 35)
                let weight = try APIService.decoder.decode(WeightData.self, from: JSONSerialization.data(withJSONObject: ["bar_weight": bar]))
                let vm = ExerciseViewModel(name: "Trap Deadlift", scheme: "1x8", weightData: weight,
                    equipmentType: "trap_bar", isSecondSession: source == "evening", isBonusSession: source == "bonus", sessionDate: date)
                vm.initializeSets()
                vm.sets[0].weight = kg ? "30" : "45"; vm.sets[0].reps = "8"
                XCTAssertEqual(vm.saveDraft(), .accepted)
                let restored = ExerciseViewModel(name: "Trap Deadlift", scheme: "1x8", weightData: nil,
                    isSecondSession: source == "evening", isBonusSession: source == "bonus", sessionDate: date)
                restored.initializeSets()
                XCTAssertEqual(restored.equipmentType, "trap_bar")
                XCTAssertEqual(restored.barWeight, bar)
                XCTAssertEqual(restored.sets[0].weight, vm.sets[0].weight)
                let log = try XCTUnwrap(restored.buildLogCandidate(alreadyLoggedViaBinding: false))
                let total = units.toStorage(kg ? 80 : 125)
                XCTAssertEqual(log.weight, total, accuracy: 0.00001)
                XCTAssertEqual(restored.overloadCurrentVolumeLbs, total * 8, accuracy: 0.0001)
                XCTAssertEqual(log.sets[0]["weight"] as? Double, log.weight)
                XCTAssertEqual(log.sets[0]["weight_type"] as? String, "trap_bar")
                XCTAssertTrue(log.cardComplete)
                let body = WorkoutPayloadBuilder.exercise(exercise: log.name, weight: log.weight, reps: log.reps,
                    rpe: log.rpe, sets: log.sets, force: true, isSecond: log.isSecond, isBonus: log.isBonus,
                    equipmentType: log.equipmentType, painZone: "", notes: "", date: date,
                    barWeight: log.barWeight, cardComplete: log.cardComplete)
                XCTAssertEqual(body["weight"] as? Double, log.weight)
                XCTAssertEqual(body["equipment_type"] as? String, "trap_bar")
                XCTAssertEqual(body["bar_weight"] as? Double, bar)
                XCTAssertEqual(body["card_complete"] as? Bool, true)
                let owner = SeanceViewModel(draftSessionType: source)
                let data = try APIService.decoder.decode(SeanceData.self, from: Fixtures.seanceDataJSON(todayDate: date))
                owner.seanceData = data
                owner.logResults = [log.name: log]
                let restoredOwner = SeanceViewModel(draftSessionType: source)
                restoredOwner.seanceData = data
                restoredOwner.restoreLogResults(from: data, serverSessionType: source, serverCompleted: false)
                XCTAssertEqual(restoredOwner.logResults[log.name]?.barWeight, bar)
                XCTAssertEqual(restoredOwner.logResults[log.name]?.weight, log.weight)
                XCTAssertEqual(restoredOwner.logResults[log.name]?.cardComplete, true)
                XCTAssertEqual(restoredOwner.logResults[log.name]?.sets.first?["weight_type"] as? String, "trap_bar")
                SessionDraftStore.clear(date: date, sessionType: source)
                let recovery = try XCTUnwrap(ExerciseRecoveryHydration.make(log, equipment: "trap_bar", tracking: "reps", unilateral: false, displayWeight: units.display))
                XCTAssertEqual(Double(recovery.sets[0].weight)!, kg ? 30 : 45, accuracy: 0.00001)
                restored.sets[0].weight = "0"
                XCTAssertEqual(try XCTUnwrap(restored.buildLogCandidate(alreadyLoggedViaBinding: false)).weight, bar)
            }
        }
    }

    func testTrapBarWithoutBarWeightBlocksLog() {
        let vm = ExerciseViewModel(name: "Hex Bar Deadlift", scheme: "1x5", weightData: nil,
            equipmentType: "trap_bar", sessionDate: "trapbar-unknown-\(UUID().uuidString)")
        vm.initializeSets()
        vm.sets[0].weight = "45"; vm.sets[0].reps = "5"
        XCTAssertNotNil(vm.logBlockedReason())
        XCTAssertNil(vm.buildLogCandidate(alreadyLoggedViaBinding: false))
    }

    func testLandmineIsPlatesOnly() throws {
        let fixture = try DayComposerStabilizationFixture(equipment: ["A": "landmine"])
        defer { fixture.cleanup() }
        try fixture.mount(.morning)
        let vm = try XCTUnwrap(fixture.vms.first)
        XCTAssertEqual(vm.equipmentType, "landmine")
        vm.sets[0].weight = "70"; vm.sets[0].reps = "8"
        let previous = UnitSettings.shared.isKg
        UnitSettings.shared.isKg = false
        defer { UnitSettings.shared.isKg = previous }
        let log = try XCTUnwrap(vm.buildLogCandidate(alreadyLoggedViaBinding: false))
        XCTAssertEqual(log.weight, 70)
        XCTAssertNil(log.barWeight)
        XCTAssertEqual(vm.saveDraft(), .accepted)
        XCTAssertEqual(vm.overloadCurrentVolumeLbs, 560)
    }

    /// Cas Hammer Curl du 15 décembre : haltères puis câble dans le même exercice.
    func testDumbbellThenCableInSameExercise() throws {
        let previous = UnitSettings.shared.isKg
        UnitSettings.shared.isKg = false
        defer { UnitSettings.shared.isKg = previous }
        let date = "variants-\(UUID().uuidString)"
        let store = ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "Hammer Curl")
        defer { store.clear() }
        let vm = ExerciseViewModel(name: "Hammer Curl", scheme: "2x10", weightData: nil,
            equipmentType: "dumbbell", sessionDate: date)
        vm.initializeSets()
        vm.sets[0].weight = "25"; vm.sets[0].reps = "10"; vm.sets[0].done = true
        vm.switchEquipment(to: "cable_single")
        XCTAssertEqual(vm.equipmentType, "cable_single")
        XCTAssertEqual(vm.sets[0].equipment, "dumbbell")       // série faite : équipement figé
        XCTAssertNil(vm.sets[1].equipment)                      // série suivante : équipement de la carte
        vm.sets[1].weight = "100"; vm.sets[1].reps = "10"
        let log = try XCTUnwrap(vm.buildLogCandidate(alreadyLoggedViaBinding: false))
        XCTAssertEqual(log.sets.map { $0["weight"] as? Double }, [50, 100])   // chaque total avec SON équipement
        XCTAssertEqual(log.sets.map { $0["weight_type"] as? String }, ["dumbbell", "cable_single"])
        XCTAssertEqual(log.equipmentType, "cable_single")
        XCTAssertTrue(log.cardComplete)
        XCTAssertEqual(vm.overloadCurrentVolumeLbs, 1500)
        // Revenir à un équipement ne réécrit pas les séries figées.
        vm.switchEquipment(to: "dumbbell")
        XCTAssertEqual(vm.sets[0].equipment, "dumbbell")
        vm.switchEquipment(to: "cable_single")
        // Brouillon : l'équipement de la journée et celui de chaque série survivent au redémarrage.
        XCTAssertEqual(vm.saveDraft(), .accepted)
        let restored = ExerciseViewModel(name: "Hammer Curl", scheme: "2x10", weightData: nil,
            equipmentType: "dumbbell", sessionDate: date)
        restored.initializeSets()
        XCTAssertEqual(restored.equipmentType, "cable_single")
        XCTAssertEqual(restored.sets.map(\.equipment), ["dumbbell", nil])
        let relog = try XCTUnwrap(restored.buildLogCandidate(alreadyLoggedViaBinding: false))
        XCTAssertEqual(relog.sets.map { $0["weight"] as? Double }, [50, 100])
    }

    func testUnknownEquipmentSentAsIsWithoutDoubling() throws {
        let vm = ExerciseViewModel(name: "Mystère", scheme: "1x10", weightData: nil,
            equipmentType: "inconnu", sessionDate: "unknown-eq-\(UUID().uuidString)")
        vm.initializeSets()
        vm.sets[0].weight = "40"; vm.sets[0].reps = "10"
        let previous = UnitSettings.shared.isKg
        UnitSettings.shared.isKg = false
        defer { UnitSettings.shared.isKg = previous }
        let log = try XCTUnwrap(vm.buildLogCandidate(alreadyLoggedViaBinding: false))
        XCTAssertEqual(log.weight, 40)
        // Le serveur ramène une valeur inconnue à NULL (avec avertissement) : l'app ne l'invente pas.
        XCTAssertEqual(log.sets[0]["weight_type"] as? String, "inconnu")
    }

    /// Payload : « carte complète » seulement avec des séries ; poids de barre seulement s'il est connu.
    func testPayloadCardCompleteAndBarWeight() {
        func body(_ sets: [[String: Any]], complete: Bool, bar: Double?) -> [String: Any] {
            WorkoutPayloadBuilder.exercise(exercise: "X", weight: 10, reps: "5", rpe: nil, sets: sets, force: true,
                isSecond: false, isBonus: false, equipmentType: "machine", painZone: "", notes: "", date: nil,
                barWeight: bar, cardComplete: complete)
        }
        XCTAssertNil(body([], complete: true, bar: nil)["card_complete"])
        XCTAssertNil(body([["weight": 10.0, "reps": "5"]], complete: false, bar: nil)["card_complete"])
        XCTAssertEqual(body([["weight": 10.0, "reps": "5"]], complete: true, bar: nil)["card_complete"] as? Bool, true)
        XCTAssertNil(body([], complete: false, bar: nil)["bar_weight"])
        XCTAssertEqual(body([], complete: false, bar: 55)["bar_weight"] as? Double, 55)
    }

    /// Édition / reprise : l'équipement lu est celui de la LIGNE, jamais du catalogue.
    func testHistoryEntryDecodesWeightTypeAndHydrationKeepsSetVariant() throws {
        let json = #"{"date":"2026-12-15","weight":50,"reps":"10,10","weight_type":"dumbbell","sets":[{"weight":50,"reps":"10"}]}"#
        let entry = try APIService.decoder.decode(WeightHistoryEntry.self, from: Data(json.utf8))
        XCTAssertEqual(entry.weightType, "dumbbell")
        let legacy = try APIService.decoder.decode(WeightHistoryEntry.self, from: Data(#"{"date":"2026-12-01","weight":50,"reps":"10"}"#.utf8))
        XCTAssertNil(legacy.weightType)
        // Série d'un ancien log sans équipement, reprise dans une carte « dumbbell » : total tel quel,
        // et la série reste dans sa variante ("" → NULL côté serveur), sans ×2 inventé.
        let log = ExerciseLogResult(name: "Hammer Curl", weight: 50, reps: "10",
                                    sets: [["weight": 50.0, "reps": "10", "weight_type": ""]], equipmentType: "dumbbell")
        let hydration = try XCTUnwrap(ExerciseRecoveryHydration.make(log, equipment: "dumbbell", tracking: "reps",
                                                                     unilateral: false, displayWeight: { $0 }))
        XCTAssertEqual(hydration.sets[0].weight, "50.0")
        XCTAssertEqual(hydration.sets[0].equipment, "")
    }

    func testRealCardVisuals() async throws {
        let previous = AppTheme.shared.selectedTheme
        let kg = UnitSettings.shared.isKg
        defer { AppTheme.shared.applyTheme(previous); UnitSettings.shared.isKg = kg }
        UnitSettings.shared.isKg = false
        for theme in [AppThemeOption.expedition, .arcade] {
            AppTheme.shared.applyTheme(theme)
            for state in ["expanded", "logged", "skipped"] {
                for large in [false, true] {
                    let content = ExerciseCard.landminePresentationFixture(state: state)
                        .frame(width: 390).fixedSize(horizontal: false, vertical: true)
                        .padding(12).background(Color.appBg).ignoresSafeArea()
                        .environment(\.colorScheme, theme == .expedition ? .light : .dark)
                        .environment(\.dynamicTypeSize, large ? .xxxLarge : .large)
                    let host = UIHostingController(rootView: content)
                    let size = host.sizeThatFits(in: CGSize(width: 414, height: 1600))
                    let window = UIWindow(frame: CGRect(origin: .zero, size: size))
                    window.rootViewController = host; window.makeKeyAndVisible()
                    defer { window.isHidden = true; window.rootViewController = nil }
                    host.view.layoutIfNeeded()
                    try await Task.sleep(nanoseconds: 100_000_000)
                    let image = UIGraphicsImageRenderer(size: size).image { _ in
                        host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                    }
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("landmine-\(theme.rawValue)-\(state)-\(large).png")
                    try XCTUnwrap(image.pngData()).write(to: url)
                    print("LANDMINE_SNAPSHOT \(url.path)")
                }
            }
        }
    }
}

// MARK: - Point A (lot 2) : carte à deux variantes — Hammer Curl haltères + câble le même jour
extension LandmineTests {
    private static let dumbbellSet: [String: Any] = ["weight": 50.0, "reps": "10", "weight_type": "dumbbell"]
    private static let cableSet: [String: Any] = ["weight": 100.0, "reps": "12", "weight_type": "cable_single"]

    private func hammerCurlData(_ date: String) throws -> SeanceData {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixtures.seanceDataJSON(
            todayDate: date, alreadyLogged: true, exerciseName: "Hammer Curl", historyDate: date,
            historyWeight: 50, historyReps: "10,10")) as? [String: Any])
        var weights = try XCTUnwrap(json["weights"] as? [String: Any])
        var hc = try XCTUnwrap(weights["Hammer Curl"] as? [String: Any])
        hc["history"] = [
            ["date": date, "weight": 50, "reps": "10,10", "weight_type": "dumbbell",
             "sets": [["weight": 50, "reps": "10"], ["weight": 50, "reps": "10"]]],
            ["date": date, "weight": 100, "reps": "12,12", "weight_type": "cable_single",
             "sets": [["weight": 100, "reps": "12"], ["weight": 100, "reps": "12"]]]]
        weights["Hammer Curl"] = hc
        json["weights"] = weights
        return try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// Lot 3.3 : haltères 50 + câble 100 = deux groupes, jamais 75 ; la série haltères garde son équipement
    /// après le passage au câble.
    func testMixedCardRecapIsGroupedByEquipment() throws {
        let previous = UnitSettings.shared.isKg
        UnitSettings.shared.isKg = false
        defer { UnitSettings.shared.isKg = previous }
        let card = ExerciseViewModel(name: "Hammer Curl", scheme: "2x10", weightData: nil,
                                     equipmentType: "dumbbell", sessionDate: "mixed-\(UUID().uuidString)")
        card.initializeSets()
        card.beginEdit()
        XCTAssertFalse(card.hasMixedEquipment)
        card.sets[0].weight = "25"; card.sets[0].reps = "10"; card.sets[0].done = true
        card.switchEquipment(to: "cable_single")
        card.sets[1].weight = "100"; card.sets[1].reps = "12"
        XCTAssertTrue(card.hasMixedEquipment)
        XCTAssertEqual(card.sets.map { EquipmentLabel.text(card.equipment(of: $0)) }, ["Haltères", "Câble"])
        let log = try XCTUnwrap(card.buildLogCandidate(alreadyLoggedViaBinding: false))
        XCTAssertTrue(log.isMixedEquipment)
        XCTAssertEqual(log.equipmentGroups.map(\.text), ["Haltères · 50 × 10", "Câble · 100 × 12"])
        XCTAssertFalse(BonusRecoveryPresentation.summary(log).joined().contains("75"))
        XCTAssertEqual(log.volume, 1700)   // 50 × 10 + 100 × 12, jamais 75 × 22 = 1 650
    }

    /// Reprise serveur : toutes les lignes du jour sont relues (haltères ET câble), la carte les réaffiche,
    /// et un renvoi n'est jamais « complet ».
    func testPointAServerReprise() throws {
        let date = "pointA-server-\(UUID().uuidString)"
        defer { SessionDraftStore.clear(date: date, sessionType: "morning") }
        let data = try hammerCurlData(date)
        let vm = SeanceViewModel(draftSessionType: "morning")
        vm.seanceData = data
        vm.restoreLogResults(from: data, serverSessionType: "morning", serverCompleted: true)
        let restored = try XCTUnwrap(vm.logResults["Hammer Curl"])
        XCTAssertEqual(restored.sets.map { $0["weight_type"] as? String },
                       ["dumbbell", "dumbbell", "cable_single", "cable_single"])
        XCTAssertEqual(restored.reps, "10,10,12,12")
        let hydration = try XCTUnwrap(vm.restoredHydration(name: "Hammer Curl", equipment: "dumbbell",
            tracking: "reps", unilateral: false, displayWeight: { $0 }))
        XCTAssertEqual(hydration.sets.map(\.reps), ["10", "10", "12", "12"])
        var added = ExerciseLogResult(name: "Hammer Curl", weight: 50, reps: "10", sets: [Self.dumbbellSet])
        added.cardComplete = true
        let merged = try XCTUnwrap(vm.mergingRestoredSets(added, name: "Hammer Curl"))
        XCTAssertFalse(merged.cardComplete)
    }

    /// Reprise locale (séance 2) : la carte rouvre avec TOUTES ses séries (haltères et câble) ; même une
    /// carte restée vide ne peut plus écraser les séries enregistrées : elles restent en tête du renvoi.
    func testPointALocalReprise() throws {
        let previous = UnitSettings.shared.isKg
        UnitSettings.shared.isKg = false
        defer { UnitSettings.shared.isKg = previous }
        let date = "pointA-local-\(UUID().uuidString)"
        defer {
            SessionDraftStore.clear(date: date, sessionType: "evening")
            ExerciseDraftPersistence(date: date, sessionType: "evening", exerciseName: "Hammer Curl").clear()
        }
        let data = try hammerCurlData(date)
        var full = ExerciseLogResult(name: "Hammer Curl", weight: 100, reps: "10,10,12,12",
            sets: [Self.dumbbellSet, Self.dumbbellSet, Self.cableSet, Self.cableSet],
            isSecond: true, equipmentType: "cable_single")
        full.cardComplete = true
        let owner = SeanceViewModel(draftSessionType: "evening")
        owner.seanceData = data
        owner.logResults = ["Hammer Curl": full]
        let reopened = SeanceViewModel(draftSessionType: "evening")
        reopened.seanceData = data
        reopened.restoreLogResults(from: data, serverSessionType: "evening", serverCompleted: false)
        XCTAssertEqual(reopened.logResults["Hammer Curl"]?.sets.count, 4)
        // Carte restée vide malgré tout (ancien chemin) : une série saisie → les 4 séries restent en tête.
        let card = ExerciseViewModel(name: "Hammer Curl", scheme: "2x10", weightData: nil,
                                     equipmentType: "dumbbell", isSecondSession: true, sessionDate: date)
        card.initializeSets()
        card.beginEdit()
        card.sets[0].weight = "25"; card.sets[0].reps = "10"
        let sent = try XCTUnwrap(card.buildLogCandidate(alreadyLoggedViaBinding: true))
        XCTAssertEqual(sent.cardVariants, ["dumbbell"])                    // le câble n'est jamais déclaré
        let merged = try XCTUnwrap(reopened.mergingRestoredSets(sent, name: "Hammer Curl"))
        XCTAssertEqual(merged.sets.map { $0["weight_type"] as? String },
                       ["dumbbell", "dumbbell", "cable_single", "cable_single", "dumbbell"])
        XCTAssertFalse(merged.cardComplete)
        let hydration = try XCTUnwrap(reopened.restoredHydration(name: "Hammer Curl", equipment: "dumbbell",
            tracking: "reps", unilateral: false, displayWeight: { $0 }))
        XCTAssertEqual(hydration.sets.map(\.reps), ["10", "10", "12", "12"])
        XCTAssertEqual(hydration.sets.map(\.equipment), [nil, nil, "cable_single", "cable_single"])
        XCTAssertFalse(reopened.restoredLogUnreadable(name: "Hammer Curl", equipment: "dumbbell", tracking: "reps",
                                                      unilateral: false, displayWeight: { $0 }))
    }

    /// Log repris illisible (au temps, gauche/droite) : la carte ne peut pas le réafficher → envoi bloqué.
    func testUnreadableRestoredLogBlocksSend() throws {
        let date = "unreadable-\(UUID().uuidString)"
        defer {
            SessionDraftStore.clear(date: date, sessionType: "evening")
            ExerciseDraftPersistence(date: date, sessionType: "evening", exerciseName: "Hammer Curl").clear()
        }
        let data = try hammerCurlData(date)
        let owner = SeanceViewModel(draftSessionType: "evening")
        owner.seanceData = data
        owner.logResults = ["Hammer Curl": ExerciseLogResult(name: "Hammer Curl", weight: 0, reps: "60",
            sets: [["weight": 0, "reps": "60", "left": ["time": 30], "right": ["time": 30]]], isSecond: true,
            equipmentType: "bodyweight", trackingType: "time")]
        let reopened = SeanceViewModel(draftSessionType: "evening")
        reopened.seanceData = data
        reopened.restoreLogResults(from: data, serverSessionType: "evening", serverCompleted: false)
        XCTAssertTrue(reopened.restoredLogUnreadable(name: "Hammer Curl", equipment: "bodyweight", tracking: "time",
                                                     unilateral: true, displayWeight: { $0 }))
        // Jamais bloqué pour un exercice non repris.
        XCTAssertFalse(reopened.restoredLogUnreadable(name: "Autre", equipment: "machine", tracking: "reps",
                                                      unilateral: false, displayWeight: { $0 }))
        let card = ExerciseViewModel(name: "Hammer Curl", scheme: "2x10", weightData: nil,
                                     equipmentType: "machine", isSecondSession: true, sessionDate: date)
        card.initializeSets()
        card.restoredLogUnreadable = true
        card.beginEdit()
        card.sets[0].weight = "50"; card.sets[0].reps = "10"
        XCTAssertNil(card.buildLogCandidate(alreadyLoggedViaBinding: true))
        XCTAssertEqual(card.logError, "Séries déjà enregistrées non réaffichables ici : modifie-les depuis l'historique")
    }

    /// Single-Arm Lat Pulldown (unilatéral en reps) : 1 série enregistrée, app rouverte, 2 séries ajoutées →
    /// les 3 séries partent. Reprise serveur ET reprise locale.
    func testUnilateralRepsRepriseKeepsAllSets() throws {
        let previous = UnitSettings.shared.isKg
        UnitSettings.shared.isKg = false
        defer { UnitSettings.shared.isKg = previous }
        let name = "Single-Arm Lat Pulldown"
        for source in ["morning", "evening"] {
            let date = "sal-\(source)-\(UUID().uuidString)"
            defer {
                SessionDraftStore.clear(date: date, sessionType: source)
                ExerciseDraftPersistence(date: date, sessionType: source, exerciseName: name).clear()
            }
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixtures.seanceDataJSON(
                todayDate: date, alreadyLogged: true, exerciseName: name)) as? [String: Any])
            json["inventory_unilateral"] = [name: true]
            json["inventory_types"] = [name: "cable_single"]
            if source == "morning" {          // reprise serveur : la série est en base
                var weights = try XCTUnwrap(json["weights"] as? [String: Any])
                var ex = try XCTUnwrap(weights[name] as? [String: Any])
                ex["history"] = [["date": date, "weight": 60, "reps": "10", "weight_type": "cable_single",
                                  "sets": [["weight": 60, "reps": "10"]]]]
                weights[name] = ex
                json["weights"] = weights
            }
            let data = try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
            if source == "evening" {          // reprise locale : la série est dans le brouillon de séance
                let owner = SeanceViewModel(draftSessionType: source)
                owner.seanceData = data
                owner.logResults = [name: ExerciseLogResult(name: name, weight: 60, reps: "10",
                    sets: [["weight": 60.0, "reps": "10", "weight_type": "cable_single"]], isSecond: true,
                    equipmentType: "cable_single")]
            }
            let reopened = SeanceViewModel(draftSessionType: source)
            reopened.seanceData = data
            reopened.restoreLogResults(from: data, serverSessionType: source, serverCompleted: false)
            XCTAssertFalse(reopened.restoredLogUnreadable(name: name, equipment: "cable_single", tracking: "reps",
                                                          unilateral: true, displayWeight: { $0 }), source)
            let hydration = try XCTUnwrap(reopened.restoredHydration(name: name, equipment: "cable_single",
                tracking: "reps", unilateral: true, displayWeight: { $0 }), source)
            let card = ExerciseViewModel(name: name, scheme: "3x10", weightData: nil, equipmentType: "cable_single",
                                         isUnilateral: true, isSecondSession: source == "evening", sessionDate: date)
            card.initializeRecovery(hydration)
            XCTAssertEqual(card.sets.map(\.reps), ["10"], source)
            card.beginEdit()
            card.sets.append(SetInput(weight: "60", reps: "9"))
            card.sets.append(SetInput(weight: "60", reps: "8"))
            let sent = try XCTUnwrap(card.buildLogCandidate(alreadyLoggedViaBinding: true), source)
            let merged = try XCTUnwrap(reopened.mergingRestoredSets(sent, name: name), source)
            XCTAssertEqual(merged.reps, "10,9,8", source)
            XCTAssertEqual(merged.sets.count, 3, source)
        }
    }

    /// Deadhang (au temps, deux côtés ensemble) : réaffiché après reprise, modifiable.
    func testTimeBilateralRepriseIsHydrated() throws {
        let log = ExerciseLogResult(name: "Deadhang", weight: 0, reps: "45,40",
            sets: [["weight": 0, "reps": "45"], ["weight": 0, "reps": "40", "weight_type": ""]],
            equipmentType: "bodyweight", trackingType: "time")
        let h = try XCTUnwrap(ExerciseRecoveryHydration.make(log, equipment: "bodyweight", tracking: "time",
                                                             unilateral: false, displayWeight: { $0 }))
        XCTAssertEqual(h.sets.map(\.duration), [45, 40])
        XCTAssertNil(ExerciseRecoveryHydration.make(log, equipment: "bodyweight", tracking: "time",
                                                    unilateral: true, displayWeight: { $0 }))   // Copenhagen Plank
    }

    /// Réhydratation : chaque équipement relu avec SA formule (saisie 35 → total → saisie 35).
    func testHydrationEveryEquipment() throws {
        let types = ["barbell", "trap_bar", "smith", "plate_machine", "dumbbell", "cable_double", "landmine", "ez_bar",
                     "cable_single", "machine", "dumbbell_single", "press", "fixed_weight", "bodyweight"]
        for eq in types {
            let total = eq == "bodyweight" ? 35 : ExerciseCalculator.totalWeight(for: 35, equipmentType: eq, barWeight: 55)
            var log = ExerciseLogResult(name: "X", weight: total, reps: "8",
                                        sets: [["weight": total, "reps": "8", "weight_type": eq]], equipmentType: eq)
            if eq == "trap_bar" { log.barWeight = 55 }
            let h = try XCTUnwrap(ExerciseRecoveryHydration.make(log, equipment: eq, tracking: "reps", unilateral: false,
                                                                 displayWeight: { $0 }), eq)
            XCTAssertEqual(Double(h.sets[0].weight), 35, eq)
            XCTAssertEqual(h.sets[0].reps, "8", eq)
        }
        // Équipement inconnu : jamais réhydraté (pas de formule devinée).
        let unknown = ExerciseLogResult(name: "X", weight: 35, reps: "8", sets: [["weight": 35.0, "reps": "8"]],
                                        equipmentType: "inconnu")
        XCTAssertNil(ExerciseRecoveryHydration.make(unknown, equipment: "inconnu", tracking: "reps", unilateral: false,
                                                    displayWeight: { $0 }))
    }

    /// Même carte, même vie : une série passée des haltères au câble → les deux variantes sont déclarées,
    /// l'ancienne ligne haltères peut être retirée (décision lot 1, inchangée).
    func testPointACardSwitchDeclaresBothVariants() throws {
        let previous = UnitSettings.shared.isKg
        UnitSettings.shared.isKg = false
        defer { UnitSettings.shared.isKg = previous }
        let date = "pointA-switch-\(UUID().uuidString)"
        defer { ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "Hammer Curl").clear() }
        let card = ExerciseViewModel(name: "Hammer Curl", scheme: "1x10", weightData: nil,
                                     equipmentType: "dumbbell", sessionDate: date)
        card.initializeSets()
        card.sets[0].weight = "25"; card.sets[0].reps = "10"
        let first = try XCTUnwrap(card.logExercise(alreadyLoggedViaBinding: false))
        XCTAssertEqual(first.cardVariants, ["dumbbell"])
        card.beginEdit()
        card.sets[0].equipment = "cable_single"; card.sets[0].weight = "100"
        let relog = try XCTUnwrap(card.buildLogCandidate(alreadyLoggedViaBinding: true))
        XCTAssertEqual(relog.sets.map { $0["weight_type"] as? String }, ["cable_single"])
        XCTAssertEqual(relog.cardVariants, ["cable_single", "dumbbell"])
        // Payload : variantes déclarées seulement avec « carte complète ».
        func body(_ complete: Bool) -> [String: Any] {
            WorkoutPayloadBuilder.exercise(exercise: "X", weight: 10, reps: "5", rpe: nil, sets: [["weight": 10.0, "reps": "5"]],
                force: true, isSecond: false, isBonus: false, equipmentType: "machine", painZone: "", notes: "",
                date: nil, cardComplete: complete, cardVariants: ["machine"])
        }
        XCTAssertEqual(body(true)["card_variants"] as? [String], ["machine"])
        XCTAssertNil(body(false)["card_variants"])
    }
}
