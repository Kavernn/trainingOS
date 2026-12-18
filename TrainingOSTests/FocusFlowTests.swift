import XCTest
import SwiftUI
import UIKit
import Combine
@testable import TrainingOS

/// 4.4a/c bout en bout dans la vraie WorkoutSeanceView : « Série terminée » activé via l'accessibilité
/// (même chemin que VoiceOver), dernière série → Transition épinglée, sortie manuelle.
@MainActor
final class FocusFlowTests: XCTestCase {
    private var date = ""
    private var exercise = ""
    private var flagBefore: Any?
    private var window: UIWindow!
    private var host: UIViewController!

    override func setUp() async throws {
        date = "focus-flow-\(UUID().uuidString)"
        exercise = "Row-\(UUID().uuidString.prefix(6))"
        flagBefore = UserDefaults.standard.object(forKey: FocusModePreference.key)
        UserDefaults.standard.set(true, forKey: FocusModePreference.key)
    }
    override func tearDown() async throws {
        window?.isHidden = true; window?.rootViewController = nil; window = nil; host = nil
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains(date) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        if let flagBefore { UserDefaults.standard.set(flagBefore, forKey: FocusModePreference.key) }
        else { UserDefaults.standard.removeObject(forKey: FocusModePreference.key) }
    }

    private func settle(_ rounds: Int = 4) async throws {
        for _ in 0..<rounds { host.view.layoutIfNeeded(); try await Task.sleep(nanoseconds: 150_000_000) }
    }

    private func primaryAction() { NotificationCenter.default.post(name: FocusSwitch.debugFocusPrimaryAction, object: nil) }
    /// Carte affichée (instance non retirée) pour un exercice.
    private func active(_ name: String) -> ExerciseViewModel? {
        ExerciseViewModel.debugLive.first { $0.name == name && $0.sessionDate == date && !$0.isRetired }
    }

    private func mount(owner: SeanceViewModel, data: SeanceData) async throws {
        let root = TabView {
            NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) }
                .tabItem { Label("Séance", systemImage: "dumbbell.fill") }
        }
        host = UIHostingController(rootView: root)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host; window.makeKeyAndVisible()
        try await settle(6)
    }

    func testCompleteSetsThenTransitionPinnedUntilManualContinue() async throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixtures.seanceDataJSON(
            today: "Pull B", todayDate: date, exerciseName: exercise,
            historyDate: "2026-11-15", historyWeight: 85, historyReps: "10,9")) as? [String: Any])
        json["full_program"] = ["Pull B": [exercise: "2x8-10", "Shrug": "3x10"]]
        let data = try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
        let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
        owner.seanceData = data
        owner.startSession()
        owner.currentPlanningLoader = { _, _ in ("stale", data) }
        try await mount(owner: owner, data: data)

        let store = ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: exercise)
        XCTAssertNotNil(active(exercise))
        primaryAction()                                              // « Série terminée » S1
        try await settle()
        let afterS1 = try XCTUnwrap(store.loadCard())
        XCTAssertEqual(afterS1.sets[0].done, true)
        XCTAssertEqual(afterS1.sets[0].reps, "10")                  // valeur affichée (proposée) enregistrée
        XCTAssertFalse(afterS1.sets[0].weight.isEmpty)
        XCTAssertEqual(active(exercise)?.currentSetIndex, 1)

        try await Task.sleep(nanoseconds: 900_000_000)              // anti-rebond 0,8 s
        primaryAction()                                              // S2 = dernière → doLog
        try await settle(6)
        XCTAssertNotNil(owner.logResults[exercise])
        XCTAssertEqual(owner.logResults[exercise]?.reps.split(separator: ",").count, 2)
        // Transition épinglée : la carte loggée reste affichée, Shrug pas encore monté.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await settle()
        XCTAssertNotNil(active(exercise), "Transition : la carte loggée reste affichée")
        XCTAssertNil(active("Shrug"), "pas de passage automatique")
        primaryAction()                                              // « Suivant : Shrug »
        try await settle(6)
        XCTAssertNotNil(active("Shrug"), "sortie manuelle vers Shrug")
        XCTAssertNil(active(exercise))
    }

    // MARK: - 4.5 : état Repos (exercice seul)

    /// Exercice seul `2x8-10`, historique 85 × 10,9, repos 90 s ; repos auto selon `autoRest`.
    private func mountSingleWithRest(autoRest: Bool) async throws -> SeanceViewModel {
        let restPrefBefore = UserDefaults.standard.object(forKey: AutoRestPreference.key) as? Bool
        UserDefaults.standard.set(autoRest, forKey: AutoRestPreference.key)
        addTeardownBlock {
            await MainActor.run {
                RestTimerManager.shared.dismiss()
                if let restPrefBefore { UserDefaults.standard.set(restPrefBefore, forKey: AutoRestPreference.key) }
                else { UserDefaults.standard.removeObject(forKey: AutoRestPreference.key) }
            }
        }
        restTimer.dismiss()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixtures.seanceDataJSON(
            today: "Pull B", todayDate: date, exerciseName: exercise,
            historyDate: "2026-11-15", historyWeight: 85, historyReps: "10,9")) as? [String: Any])
        json["full_program"] = ["Pull B": [exercise: "2x8-10", "Shrug": "3x10"]]
        json["inventory_rest"] = [exercise: 90]
        let data = try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
        let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
        owner.seanceData = data
        owner.startSession()
        owner.currentPlanningLoader = { _, _ in ("stale", data) }
        try await mount(owner: owner, data: data)
        return owner
    }
    private func rest(_ object: Any) async throws {
        NotificationCenter.default.post(name: FocusSwitch.debugFocusRest, object: object)
        try await Task.sleep(nanoseconds: 700_000_000)               // écriture différée du brouillon (0,5 s)
        try await settle()
    }

    /// S1 → Repos (pas d'action principale) ; RIR et reps de S1 corrigés dans le brouillon ;
    /// minuteur fermé → Effort S2 ; S2 = dernière → Transition sans repos.
    func testRestStateCorrectsDoneSetThenTimerCloseReturnsToEffort() async throws {
        let owner = try await mountSingleWithRest(autoRest: true)
        try await step()                                              // S1 → repos
        XCTAssertTrue(restTimer.isVisible)
        XCTAssertEqual(restTimer.exerciseName, exercise)
        try await step()                                              // Repos : aucune « Série terminée »
        XCTAssertEqual(active(exercise)?.currentSetIndex, 1, "Repos : l'action principale n'avance pas")
        XCTAssertNil(owner.logResults[exercise])

        try await rest(2)                                             // tuile RIR 2
        XCTAssertEqual(card(exercise).loadCard()?.sets[0].rir, 2)
        try await rest(2)                                             // re-tap → désélection
        XCTAssertNil(card(exercise).loadCard()?.sets[0].rir, "re-tap = désélection")
        XCTAssertNil(card(exercise).loadCard()?.sets[1].rir, "aucun RIR proposé")
        try await rest("reps+")                                       // reps de S1 : 10 → 11
        XCTAssertEqual(card(exercise).loadCard()?.sets[0].reps, "11")
        XCTAssertEqual(card(exercise).loadCard()?.sets[0].done, true, "S1 reste faite")

        restTimer.dismiss()                                           // GO / Passer / fermeture auto
        try await settle()
        try await step()                                              // Effort S2 = dernière → log
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await settle()
        XCTAssertEqual(owner.logResults[exercise]?.reps, "11,9", "correction de S1 enregistrée au log")
        XCTAssertFalse(restTimer.isVisible, "dernière série : pas de repos (Build G)")
        XCTAssertNotNil(active(exercise), "Transition épinglée")
    }

    /// Undo depuis le Repos : repos arrêté, retour en Effort S1 (S1 non faite).
    func testRestStateUndoStopsTimerAndReturnsToSetOne() async throws {
        _ = try await mountSingleWithRest(autoRest: true)
        try await step()
        XCTAssertTrue(restTimer.isVisible)
        try await rest("undo")
        XCTAssertFalse(restTimer.isVisible, "le repos lancé par S1 s'arrête")
        XCTAssertEqual(active(exercise)?.currentSetIndex, 0)
        XCTAssertNil(try XCTUnwrap(card(exercise).loadCard()).sets[0].done)
        try await step()                                              // Effort S1 de nouveau actif
        XCTAssertEqual(active(exercise)?.currentSetIndex, 1)
    }

    /// Repos auto désactivé : pas de minuteur, donc pas de Repos — l'Effort S2 suit directement.
    func testNoRestStateWhenAutoRestDisabled() async throws {
        let owner = try await mountSingleWithRest(autoRest: false)
        try await step()
        XCTAssertFalse(restTimer.isVisible)
        try await step()                                              // S2 directement
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await settle()
        XCTAssertNotNil(owner.logResults[exercise])
    }

    // MARK: - 4.6 : Transition — RIR de la dernière série, Modifier, + Ajouter une série

    private func transition(_ object: Any) async throws {
        NotificationCenter.default.post(name: FocusSwitch.debugFocusTransition, object: object)
        try await settle()
    }
    /// Exercice seul 2x8-10 sans repos, mené jusqu'à la Transition.
    private func logToTransition() async throws -> SeanceViewModel {
        let owner = try await mountSingleWithRest(autoRest: false)
        try await step(); try await step()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await settle()
        XCTAssertNotNil(owner.logResults[exercise])
        return owner
    }
    private func lastRIR(_ owner: SeanceViewModel) -> Int? { owner.logResults[exercise]?.sets.last?["rir"] as? Int }

    /// Log Focus (valeurs affichées remplies juste avant le log) : aucun brouillon ne reste.
    func testFocusLogLeavesNoDraft() async throws {
        _ = try await logToTransition()
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(card(exercise).presence(), .absent)
    }

    /// (b) Retrait EXTERNE (le parent vide logResults) → resetAfterClear comme avant : brouillon effacé.
    func testExternalLogRemovalStillClearsDraft() async throws {
        let owner = try await logToTransition()
        let store = card(exercise)
        XCTAssertTrue(store.save([DraftSet(weight: "85", reps: "10", rir: nil, duration: 0)]))
        owner.logResults[exercise] = nil
        try await settle(6)
        XCTAssertEqual(store.presence(), .absent, "retrait externe : nettoyage exécuté")
        XCTAssertEqual(active(exercise)?.isLogged, false)
    }

    /// (c) Undo simple en Liste → inchangé : log retiré, brouillon effacé, exercice non loggé.
    func testListLogUndoUnchanged() async throws {
        let owner = try await logToTransition()
        NotificationCenter.default.post(name: FocusSwitch.debugShowList, object: nil)
        try await settle(6)
        NotificationCenter.default.post(name: FocusSwitch.debugLogUndo, object: exercise)
        try await settle(6)
        XCTAssertNil(owner.logResults[exercise])
        XCTAssertEqual(card(exercise).presence(), .absent)
        XCTAssertEqual(active(exercise)?.isLogged, false)
    }

    /// RIR changé puis sortie par « Liste » → une seule mise à jour du log, avec ce RIR.
    func testTransitionRIRChangedSendsOneUpdateOnListExit() async throws {
        let owner = try await logToTransition()
        XCTAssertNil(lastRIR(owner))
        var updates = 0
        let watch = owner.$logResults.dropFirst().sink { _ in updates += 1 }
        defer { watch.cancel() }
        try await transition(2)
        XCTAssertEqual(updates, 0, "rien n'est envoyé avant la sortie")
        NotificationCenter.default.post(name: FocusSwitch.debugShowList, object: nil)
        try await settle(6)
        XCTAssertEqual(updates, 1, "une seule mise à jour à la sortie")
        XCTAssertEqual(lastRIR(owner), 2)
        XCTAssertEqual(owner.logResults[exercise]?.reps.split(separator: ",").count, 2)
    }

    /// 6b : la Transition lit le LOG, pas le brouillon. Série vide en trop dans evm.sets (non enregistrée) :
    /// le RIR choisi va sur la dernière série enregistrée (S2), le log garde 2 séries.
    func testTransitionRIRTargetsLastLoggedSetNotDraftTail() async throws {
        let owner = try await logToTransition()
        let card = try XCTUnwrap(active(exercise))
        card.sets.append(SetInput())                                  // brouillon ≠ log : 3 séries dont 1 vide
        try await settle()
        try await transition(2)
        NotificationCenter.default.post(name: FocusSwitch.debugShowList, object: nil)
        try await settle(6)
        XCTAssertEqual(lastRIR(owner), 2, "RIR sur la dernière série enregistrée, pas sur la série vide du brouillon")
        XCTAssertEqual(owner.logResults[exercise]?.sets.count, 2)
    }

    /// RIR inchangé (choisi puis désélectionné) → aucune mise à jour à la sortie.
    func testTransitionRIRUnchangedSendsNothing() async throws {
        let owner = try await logToTransition()
        var updates = 0
        let watch = owner.$logResults.dropFirst().sink { _ in updates += 1 }
        defer { watch.cancel() }
        try await transition(2)
        try await transition(2)                                       // re-tap = désélection → inchangé
        NotificationCenter.default.post(name: FocusSwitch.debugShowList, object: nil)
        try await settle(6)
        XCTAssertEqual(updates, 0)
    }

    /// « + Ajouter une série » → Effort S3 → log mis à jour à 3 séries ; « Modifier » → Effort S3 → Transition.
    func testTransitionAddSetThenModifyRelogs() async throws {
        let owner = try await logToTransition()
        try await transition("add")
        XCTAssertEqual(active(exercise)?.sets.count, 3)
        XCTAssertEqual(active(exercise)?.currentSetIndex, 2)
        try await step()                                              // « Série terminée » S3 → mise à jour
        try await Task.sleep(nanoseconds: 600_000_000)
        try await settle()
        XCTAssertEqual(owner.logResults[exercise]?.reps.split(separator: ",").count, 3)
        XCTAssertEqual(active(exercise)?.isEditing, false)
        try await transition("edit")                                  // Modifier : Effort de la dernière série
        XCTAssertEqual(active(exercise)?.isEditing, true)
        try await step()
        try await Task.sleep(nanoseconds: 600_000_000)
        try await settle()
        XCTAssertEqual(active(exercise)?.isEditing, false, "mise à jour acceptée → Transition")
        XCTAssertEqual(owner.logResults[exercise]?.reps.split(separator: ",").count, 3)
        XCTAssertNil(active("Shrug"), "toujours épinglé sur l'exercice")
    }

    /// Compteur « S n/N » (6a) : en Transition, la carte épinglée reste la source du compteur même si
    /// l'exercice courant est déjà passé au suivant (onLogged → lastOpenedExercise = Shrug).
    func testTransitionSetCounterFollowsPinnedCard() async throws {
        // Valeur AFFICHÉE : debugSetProgress est écrit dans la même closure que activeSetProgress (seul écrivain),
        // rendu « S\(min(i + 1, n))/\(n) » (WorkoutActiveView, focusChrome).
        func shown() -> String? {
            FocusSwitch.debugSetProgress.map { "\($0.name) S\(min($0.index + 1, $0.count))/\($0.count)" }
        }
        FocusSwitch.debugSetProgress = nil                            // rien d'un test précédent
        _ = try await logToTransition()
        XCTAssertEqual(shown(), "\(exercise) S2/2", "Transition après S2")
        try await transition("add")
        XCTAssertEqual(shown(), "\(exercise) S3/3", "ajout : 3e série")
        try await step()                                              // S3 faite → mise à jour → Transition
        try await Task.sleep(nanoseconds: 600_000_000)
        try await settle()
        XCTAssertEqual(shown(), "\(exercise) S3/3", "Transition après S3")
        try await transition("edit")                                  // Modifier : Effort de la dernière série (S3)
        XCTAssertEqual(shown(), "\(exercise) S3/3", "édition de la dernière série")
        try await step()                                              // mise à jour → Transition
        try await Task.sleep(nanoseconds: 600_000_000)
        try await settle()
        XCTAssertEqual(shown(), "\(exercise) S3/3", "Transition après modification")
        primaryAction()                                               // « Suivant : Shrug »
        try await settle(6)
        XCTAssertEqual(shown(), "Shrug S1/3", "exercice suivant présenté")
    }

    /// « Modifier », une valeur changée, « Annuler la modification » → Transition, log inchangé, aucun envoi.
    func testTransitionCancelEditRestoresLogWithoutUpdate() async throws {
        let owner = try await logToTransition()
        let loggedReps = owner.logResults[exercise]?.reps
        var updates = 0
        let watch = owner.$logResults.dropFirst().sink { _ in updates += 1 }
        defer { watch.cancel() }
        let bytesBefore = self.card(exercise).rawData()
        try await transition("edit")
        let card = try XCTUnwrap(active(exercise))
        XCTAssertTrue(card.isEditing)
        let before = card.sets[1].reps
        card.sets[1].reps = "3"                                       // valeur changée en modification
        try await Task.sleep(nanoseconds: 800_000_000)                // écriture différée de la modification
        XCTAssertNotEqual(self.card(exercise).rawData(), bytesBefore, "la modification a bien écrit le brouillon")
        try await transition("cancelEdit")
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(self.card(exercise).rawData(), bytesBefore, "octets de la clé identiques à avant « Modifier »")
        XCTAssertFalse(card.isEditing, "retour à la Transition")
        XCTAssertEqual(card.sets[1].reps, before, "valeurs du log restaurées")
        XCTAssertEqual(card.sets.count, 2)
        NotificationCenter.default.post(name: FocusSwitch.debugShowList, object: nil)   // sortie : rien à envoyer
        try await settle(6)
        XCTAssertEqual(updates, 0, "aucun envoi")
        XCTAssertEqual(owner.logResults[exercise]?.reps, loggedReps)
    }

    // MARK: - 4.4d : superset A ↔ B

    private var restTimer: RestTimerManager { RestTimerManager.shared }

    /// Paire Bench (A) / Dips (B), repos 90 s ; les deux avec un historique (valeurs proposées).
    private func mountPair(schemeA: String, schemeB: String, rest: Int? = 90) async throws -> SeanceViewModel {
        let restPrefBefore = UserDefaults.standard.object(forKey: AutoRestPreference.key) as? Bool
        UserDefaults.standard.set(true, forKey: AutoRestPreference.key)
        addTeardownBlock {
            await MainActor.run {
                RestTimerManager.shared.dismiss()
                if let restPrefBefore { UserDefaults.standard.set(restPrefBefore, forKey: AutoRestPreference.key) }
                else { UserDefaults.standard.removeObject(forKey: AutoRestPreference.key) }
            }
        }
        restTimer.dismiss()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixtures.seanceDataJSON(
            today: "Push", todayDate: date, exerciseName: "Bench",
            historyDate: "2026-11-15", historyWeight: 135, historyReps: "8,8,8")) as? [String: Any])
        json["full_program"] = ["Push": ["Bench": schemeA, "Dips": schemeB, "Fly": "3x12"]]
        json["exercise_order"] = ["Push": ["Bench", "Dips", "Fly"]]
        var entry: [String: Any] = ["A": "Bench", "B": "Dips"]
        if let rest { entry["rest"] = rest }
        json["exercise_supersets"] = ["Push": ["Bench": entry]]
        var weights = try XCTUnwrap(json["weights"] as? [String: Any])
        weights["Dips"] = Fixtures.withEquipment(["current_weight": 25, "last_reps": "10,10,10,10", "last_logged": "2026-11-15",
                           "history": [["date": "2026-11-15", "weight": 25, "reps": "10,10,10,10"]]])
        json["weights"] = weights
        let data = try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
        let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
        owner.seanceData = data
        owner.startSession()
        owner.currentPlanningLoader = { _, _ in ("stale", data) }
        try await mount(owner: owner, data: data)
        return owner
    }

    /// Action principale puis attente (anti-rebond 0,8 s + bascule par la porte).
    private func step() async throws {
        primaryAction()
        try await Task.sleep(nanoseconds: 900_000_000)
        try await settle()
    }
    private func pairUndo() async throws {
        NotificationCenter.default.post(name: FocusSwitch.debugFocusPairUndo, object: nil)
        try await settle(6)
    }
    private func liveNames() -> [String] {
        ExerciseViewModel.debugLive.filter { $0.sessionDate == date && !$0.isRetired }.map(\.name).sorted()
    }
    private func card(_ name: String) -> ExerciseDraftPersistence {
        ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: name)
    }

    /// Compteur affiché (même rendu que focusChrome) et dernier Repos affiché (6c).
    private func shown() -> String? {
        FocusSwitch.debugSetProgress.map { "\($0.name) S\(min($0.index + 1, $0.count))/\($0.count)" }
    }

    /// Paire 3/4 de bout en bout (6c) : A → B sans repos ; B S(n) → Repos sur B (durée du programme, sans mention),
    /// repos fermé → A ; A fini → B seul ; fin réelle de la paire → Transition sans repos ; compteur de la carte présentée.
    func testSupersetThreeFourAlternatesThenTransitionAtPairEnd() async throws {
        let owner = try await mountPair(schemeA: "3x8-10", schemeB: "4x8-10")
        XCTAssertNotNil(active("Bench"))
        for round in 1...3 {
            try await step()                                          // A S\(round)
            let b = active("Bench")
            XCTAssertNotNil(active("Dips"), "A S\(round) → B — DIAG live=\(liveNames()) started=\(owner.sessionStarted) benchIdx=\(b?.currentSetIndex ?? -1) benchDone=\(b?.sets.map(\.done) ?? []) err=\(b?.logError ?? "-") logs=\(owner.logResults.keys.sorted()) allLive=\(ExerciseViewModel.debugLive.filter { !$0.isRetired }.count)")
            XCTAssertNil(active("Bench"))
            if round < 3 {
                XCTAssertEqual(card("Bench").loadCard()?.sets[round - 1].done, true)
            } else {
                XCTAssertNotNil(owner.logResults["Bench"], "A S3 = dernière → A loggé")
            }
            XCTAssertEqual(active("Dips")?.currentSetIndex, round - 1)
            XCTAssertFalse(restTimer.isVisible, "A → B : pas de repos entre A et B")
            XCTAssertEqual(shown(), "Dips S\(round)/4")

            FocusSwitch.debugRestShown = nil
            try await step()                                          // B S\(round) → Repos sur B
            XCTAssertTrue(restTimer.isVisible, "repos de fin de tour après B S\(round)")
            XCTAssertEqual(restTimer.totalSeconds, 90, "durée prescrite de la paire")
            XCTAssertNotNil(active("Dips"), "Repos affiché sur B")
            XCTAssertNil(active("Bench"))
            XCTAssertEqual(FocusSwitch.debugRestShown?.name, "Dips")
            XCTAssertEqual(FocusSwitch.debugRestShown?.isDefault, false, "durée du programme : pas de mention")
            XCTAssertEqual(shown(), "Dips S\(round + 1)/4", "compteur de la carte présentée (B)")
            try await step()                                          // Repos : pas d'action principale
            XCTAssertEqual(active("Dips")?.currentSetIndex, round)

            restTimer.dismiss()                                       // GO / Passer / fermeture auto
            try await settle(6)
            if round < 3 {
                XCTAssertNotNil(active("Bench"), "repos fermé → A")
                XCTAssertEqual(active("Bench")?.currentSetIndex, round)
                XCTAssertEqual(shown(), "Bench S\(round + 1)/3")
            }
        }
        // A est fini : le repos de B S3 fermé, on reste sur B, puis B S4 = fin réelle de la paire.
        XCTAssertNotNil(active("Dips"), "A fini → on reste sur B")
        XCTAssertEqual(active("Dips")?.currentSetIndex, 3)
        XCTAssertEqual(shown(), "Dips S4/4")
        let runBeforeEnd = restTimer.runID
        try await step()                                              // B S4 → doLog
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await settle()
        XCTAssertNotNil(owner.logResults["Dips"])
        XCTAssertEqual(owner.logResults["Dips"]?.reps.split(separator: ",").count, 4)
        XCTAssertEqual(owner.logResults["Bench"]?.reps.split(separator: ",").count, 3)
        XCTAssertEqual(restTimer.runID, runBeforeEnd, "fin réelle de la paire : pas de nouveau repos (Build G)")
        XCTAssertFalse(restTimer.isVisible)
        XCTAssertNotNil(active("Dips"), "Transition épinglée sur le dernier membre")
    }

    /// 6c : paire sans repos prescrit → 120 s avec la mention « repos par défaut » ; dernier tour → Transition sans repos.
    func testSupersetDefaultRestWithNoteThenLastRoundTransitionWithoutRest() async throws {
        let owner = try await mountPair(schemeA: "2x8-10", schemeB: "2x8-10", rest: nil)
        try await step()                                              // A S1 → B
        XCTAssertNotNil(active("Dips"))
        XCTAssertFalse(restTimer.isVisible, "A → B sans repos")
        FocusSwitch.debugRestShown = nil
        try await step()                                              // B S1 → Repos sur B
        XCTAssertTrue(restTimer.isVisible)
        XCTAssertEqual(restTimer.totalSeconds, SupersetRest.defaultSeconds)
        XCTAssertEqual(FocusSwitch.debugRestShown?.name, "Dips")
        XCTAssertEqual(FocusSwitch.debugRestShown?.isDefault, true, "mention « repos par défaut »")
        restTimer.dismiss()
        try await settle(6)
        XCTAssertNotNil(active("Bench"), "repos fermé → A")

        try await step()                                              // A S2 = dernière → log → B
        XCTAssertNotNil(owner.logResults["Bench"])
        XCTAssertNotNil(active("Dips"))
        XCTAssertFalse(restTimer.isVisible, "A n'a pas de repos")
        try await step()                                              // B S2 = dernier tour → log
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await settle()
        XCTAssertNotNil(owner.logResults["Dips"])
        XCTAssertFalse(restTimer.isVisible, "dernier tour : pas de repos")
        XCTAssertNotNil(active("Dips"), "Transition directe sur le dernier membre")
        XCTAssertEqual(shown(), "Dips S2/2")
    }

    /// Undo croisé (série) : A S1 → sur B, undo → retour sur A, S1 à refaire ; B S1 → Repos sur B, undo local → on reste
    /// sur B, repos arrêté ; B S1 → Repos fermé → A, undo croisé → B, S1 à refaire.
    func testSupersetCrossUndoOfSet() async throws {
        _ = try await mountPair(schemeA: "3x8-10", schemeB: "3x8-10")
        try await step()                                              // A S1 → B
        XCTAssertNotNil(active("Dips"))
        try await pairUndo()
        XCTAssertNotNil(active("Bench"), "undo croisé → retour sur A")
        XCTAssertEqual(active("Bench")?.currentSetIndex, 0)
        XCTAssertNil(try XCTUnwrap(card("Bench").loadCard()).sets[0].done, "S1 non faite (done encodé seulement si true)")

        try await step()                                              // A S1 → B
        try await step()                                              // B S1 → Repos sur B
        XCTAssertNotNil(active("Dips"))
        XCTAssertTrue(restTimer.isVisible)
        try await rest("undo")                                        // undo local depuis le Repos
        XCTAssertFalse(restTimer.isVisible, "le repos lancé par la série annulée s'arrête")
        try await settle(6)
        XCTAssertNotNil(active("Dips"), "undo pendant le Repos : on reste sur B")
        XCTAssertNil(active("Bench"))
        XCTAssertEqual(active("Dips")?.currentSetIndex, 0)

        try await step()                                              // B S1 → Repos sur B
        restTimer.dismiss()                                           // repos fermé → A
        try await settle(6)
        XCTAssertNotNil(active("Bench"))
        try await pairUndo()
        XCTAssertNotNil(active("Dips"), "undo croisé → retour sur B")
        XCTAssertEqual(active("Dips")?.currentSetIndex, 0)
        XCTAssertNil(try XCTUnwrap(card("Dips").loadCard()).sets[0].done, "S1 non faite (done encodé seulement si true)")
    }

    /// Undo croisé (log) + exception de repos : B finit avant A → log de B + repos de la paire ;
    /// undo depuis A → B dé-loggé (seul log de la séance : Focus reste affiché), séries restaurées, repos arrêté.
    func testSupersetCrossUndoOfLogAndPairRestException() async throws {
        let owner = try await mountPair(schemeA: "2x8-10", schemeB: "1x8-10")
        try await step()                                              // A S1 → B
        try await step()                                              // B S1 = dernière → log + repos
        XCTAssertNotNil(owner.logResults["Dips"])
        XCTAssertTrue(restTimer.isVisible, "exception : log de B avant la fin de la paire → repos entre deux tours")
        XCTAssertNotNil(active("Bench"), "pas de Transition : A a encore une série")
        XCTAssertEqual(active("Bench")?.currentSetIndex, 1)

        try await pairUndo()
        XCTAssertNil(owner.logResults["Dips"], "undo croisé du log")
        XCTAssertFalse(restTimer.isVisible, "repos du log arrêté")
        XCTAssertEqual(liveNames(), ["Dips"], "Focus : une seule carte, B")
        let dips = try XCTUnwrap(active("Dips"), "retour sur B")
        XCTAssertEqual(dips.currentSetIndex, 0)
        XCTAssertEqual(dips.sets.first?.reps, "10", "séries du log restaurées")
        XCTAssertEqual(card("Dips").loadCard()?.sets.first?.reps, "10")
        try await Task.sleep(nanoseconds: 800_000_000)                // (a) « app tuée » : la clé relue reste
        XCTAssertEqual(card("Dips").loadCard()?.sets.first?.reps, "10", "brouillon de B persistant après l'undo croisé")

        try await step()                                              // B S1 → log + repos → A
        XCTAssertNotNil(owner.logResults["Dips"])
        XCTAssertNotNil(active("Bench"))
        let run = restTimer.runID
        try await step()                                              // A S2 = fin réelle
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await settle()
        XCTAssertNotNil(owner.logResults["Bench"])
        XCTAssertEqual(restTimer.runID, run, "A n'a pas de repos")
        XCTAssertNotNil(active("Bench"), "Transition à la fin de la paire")
    }
}
