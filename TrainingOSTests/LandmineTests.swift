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
