import XCTest
import SwiftUI
import UIKit
#if canImport(TrainingOS)
@testable import TrainingOS
#endif

final class DayComposerTests: XCTestCase {
    /// Run in the iOS test host. This mounts the real shell/card, not a replacement
    /// EVM: a pending AM edit must survive collapse/source-switch before debounce.
    @MainActor
    func testMountedShellKeepsPendingCardDraftAcrossSourceNavigation() async throws {
        let date = try DayComposerStabilizationFixture.unusedDate()
        defer { cleanupExecution(date) }
        let input = try executionInput(executionBundle(date, morning: ["A"], evening: ["E"]))
        let c = try coordinator(input)
        let ids = input.snapshot.initialIDs
        let identity = c.executionIdentity(for: ids[0])
        let barrier = try c.makeStabilizationBarrier()
        let host = UIHostingController(rootView: DayComposerActiveView(coordinator: c, stabilizationBarrier: barrier,
            finishCoordinator: try c.makeFinishCoordinator(), onDismiss: {}))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        func fields(_ view: UIView) -> [UITextField] {
            (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(fields)
        }
        let field = try XCTUnwrap(fields(host.view).first {
            $0.isEnabled && ($0.keyboardType == .decimalPad || $0.keyboardType == .numberPad)
        }, "The mounted active ExerciseCard must expose a numeric editor")
        field.text = "7"
        field.sendActions(for: .editingChanged)
        c.consult(ids[1]) // Deliberately before the 500ms draft debounce.
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 800_000_000)
        let draft = try XCTUnwrap(ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "A").load())
        XCTAssertTrue(draft.contains { $0.weight == "7" || $0.reps == "7" })
        XCTAssertEqual(ExerciseDraftPersistence(date: date, sessionType: "evening", exerciseName: "E").presence(), .absent)
        c.consult(ids[0])
        host.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(c.executionIdentity(for: ids[0]), identity)
        XCTAssertTrue(fields(host.view).contains { $0.text == "7" })
        XCTAssertEqual(c.presentation(for: ids[0])?.label, "Brouillon local")
    }

    @MainActor
    func testShellPresentationIdentityNavigationAndReadOnlyQueries() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["Shared"], evening: ["Shared"],
                ids: ["Shared": UUID().uuidString]))
            let c = try coordinator(input)
            let ids = input.snapshot.initialIDs
            let before = try Data(contentsOf: DayComposerProvenanceStore.shared.recordURL(date: date))
            let am = try XCTUnwrap(c.presentation(for: ids[0]))
            let pm = try XCTUnwrap(c.presentation(for: ids[1]))
            XCTAssertNotEqual(am.identity, pm.identity)
            XCTAssertEqual(am.rendering, .mutable)
            XCTAssertEqual(pm.rendering, .mutable)
            XCTAssertEqual(am.authorization?.source, .morning)
            XCTAssertEqual(pm.authorization?.source, .evening)
            XCTAssertNil(c.adjacentItem(offset: -1))
            c.consultAdjacent(offset: 1)
            XCTAssertEqual(c.selectedSource, .evening)
            XCTAssertNil(c.adjacentItem(offset: 1))
            c.consult(ids[0])
            XCTAssertEqual(c.presentation(for: ids[0])?.identity, am.identity)
            XCTAssertEqual(c.nextActionableName(after: ids[0]), "Shared · Soir")
            XCTAssertEqual(try Data(contentsOf: DayComposerProvenanceStore.shared.recordURL(date: date)), before)
            c.reportPersistenceRefusal(.failed)
            XCTAssertFalse(c.isLocked)
            XCTAssertEqual(c.localPersistenceIssue, .failed)
            c.reportPersistenceRefusal(.rejectedContext)
            XCTAssertTrue(c.isLocked)
            c.consult(ids[1])
            XCTAssertEqual(c.selectedSource, .evening)
            XCTAssertEqual(c.presentation(for: ids[1])?.rendering, .locked)
            XCTAssertNil(c.presentation(for: ids[1])?.authorization)
        }
    }

    /// 4.3 : écriture tardive d'une carte retirée (libération différée) — ni verrou, ni bandeau.
    @MainActor
    func testRetiredCardLateWritesNeitherLockNorFlagCoordinator() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            let card = ExerciseViewModel(name: "A", scheme: "2x5", weightData: nil, sessionDate: date,
                draftAuthorization: try c.authorization(for: .morning),
                validateLocalPersistence: { c.validateLocalPersistence() })
            card.initializeSets()
            card.sets[0].weight = "80"; card.sets[0].reps = "5"
            XCTAssertEqual(card.markSet(0, done: true), .accepted)
            card.retire()
            let store = ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "A")
            let before = store.loadCard()
            card.sessionNote = "note tardive"                           // didSet → saveDraft
            card.sets[1].reps = "9"
            XCTAssertEqual(card.saveDraft(), .skippedRetired)
            XCTAssertEqual(card.markSet(1, done: true), .skippedRetired)
            XCTAssertFalse(card.sets[1].done)                           // non persisté → non validé
            XCTAssertEqual(card.clearDraft(), .skippedRetired)
            if case .rejectedContext = card.flushPendingLocalPersistence() { XCTFail("flush retiré ≠ contexte rejeté") }
            c.reportPersistenceRefusal(.skippedRetired)
            XCTAssertNil(card.localPersistenceIssue)                    // aucun bandeau
            XCTAssertFalse(c.isLocked)                                  // aucun verrou
            XCTAssertNil(c.localPersistenceIssue)
            XCTAssertEqual(store.loadCard()?.sets.map(\.reps), before?.sets.map(\.reps))
            XCTAssertNotEqual(store.loadCard()?.sessionNote, "note tardive")
        }
    }

    /// Source unique du repos de B (Séance normale + Day Composer).
    func testSupersetSecondMemberRestUsesPairRestOrDefault() {
        XCTAssertEqual(SupersetRest.secondMemberRest(90), 90)
        XCTAssertEqual(SupersetRest.secondMemberRest(0), 0, "0 configuré reste 0, pas de repli")
        XCTAssertEqual(SupersetRest.secondMemberRest(nil), 120)
        XCTAssertEqual(SupersetRest.defaultSeconds, 120)
    }

    @MainActor
    func testSupersetBWithoutConfiguredRestFallsBackTo120() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B"],
                supersets: ["AM": ["SS": .init(a: "A", b: "B", rest: nil)]]))
            let c = try coordinator(input)
            let b = try XCTUnwrap(c.presentation(for: .init(source: .morning, name: "B", exerciseID: nil)))
            XCTAssertEqual(b.restSeconds, 120)
        }
    }

    @MainActor
    func testShellSupersetRestAndObservedUnsupportedMatrix() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B", "M", "U"],
                tracking: ["M": "mobility", "U": "future"],
                supersets: ["AM": ["SS": .init(a: "A", b: "B", rest: 90)]]), observedPM: ["E"])
            let c = try coordinator(input)
            func id(_ name: String, _ source: DayComposerSource = .morning) -> DayComposerItemID {
                .init(source: source, name: name, exerciseID: nil)
            }
            let a = try XCTUnwrap(c.presentation(for: id("A")))
            let b = try XCTUnwrap(c.presentation(for: id("B")))
            XCTAssertNil(a.restSeconds)
            XCTAssertFalse(a.allowsManualRest)
            XCTAssertEqual(b.restSeconds, 90, "B porte unit.rest de la paire, pas 120 codé en dur")
            XCTAssertTrue(b.allowsManualRest)
            XCTAssertEqual(c.presentation(for: id("M"))?.rendering, .mutable)
            XCTAssertEqual(c.presentation(for: id("U"))?.rendering, .unsupported)
            XCTAssertNil(c.presentation(for: id("U"))?.authorization)
            XCTAssertEqual(c.presentation(for: id("E", .evening))?.rendering, .observed)
            XCTAssertNil(c.presentation(for: id("E", .evening))?.authorization)
            XCTAssertEqual(c.nextActionableName(after: id("B")), "M · Matin")
            XCTAssertEqual(c.nextActionableName(after: id("M")), "F · Soir")
        }
    }

    @MainActor
    func testShellLocalSafeUnsafeHydrationAndRebuild() throws {
        try withExecution(date: DayComposerStabilizationFixture.unusedDate()) { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            let ids = input.snapshot.initialIDs
            var safe = executionLog("A")
            safe.sets = [["weight": 80.0, "reps": "5", "rir": 2, "rpe": 8.0]]
            XCTAssertEqual(c.submit(candidate: safe, for: ids[0]), .accepted)
            XCTAssertEqual(c.presentation(for: ids[0])?.rendering, .mutable)
            XCTAssertNotNil(c.presentation(for: ids[0])?.hydration)
            XCTAssertEqual(c.submit(candidate: executionLog("B"), for: ids[1]), .accepted)
            XCTAssertEqual(c.presentation(for: ids[1])?.rendering, .localReadOnly)
            XCTAssertNil(c.presentation(for: ids[1])?.authorization)
            XCTAssertEqual(c.setComment("AM saved", for: .morning), .accepted)
            let rebuilt = try coordinator(input)
            XCTAssertEqual(rebuilt.currentMemberID, ids[2])
            XCTAssertEqual(rebuilt.comment(for: .morning), "AM saved")
            XCTAssertEqual(rebuilt.presentation(for: ids[0])?.identity, c.presentation(for: ids[0])?.identity)
            var dismissals = 0
            let barrier = try rebuilt.makeStabilizationBarrier()
            let shell = DayComposerActiveView(coordinator: rebuilt, stabilizationBarrier: barrier,
                finishCoordinator: try rebuilt.makeFinishCoordinator()) { dismissals += 1 }
            shell.onDismiss()
            XCTAssertEqual(dismissals, 1)
            XCTAssertEqual(SessionDraftStore.load(date: date).count, 2)
        }
    }

    func testShellCommentBuffersCaptureSourceAndRetainRejectedText() {
        var buffers = DayComposerCommentBuffers(morning: .init(text: "AM"), evening: .init(text: "PM"))
        let capturedSource = DayComposerSource.morning
        buffers.edit("Pending AM", source: capturedSource) { text, source in
            XCTAssertEqual(source, .morning)
            XCTAssertEqual(text, "Pending AM")
            return .failed
        }
        XCTAssertEqual(buffers.morning.text, "Pending AM")
        XCTAssertEqual(buffers.morning.outcome, .failed)
        XCTAssertEqual(buffers.evening.text, "PM")
        buffers.edit("", source: .evening) { _, source in
            XCTAssertEqual(source, .evening)
            return .accepted
        }
        XCTAssertEqual(buffers.evening.text, "")
        XCTAssertEqual(buffers.evening.outcome, .accepted)
        XCTAssertEqual(buffers.morning.text, "Pending AM")
    }

    // Coordinator integration uses the same isolated-date pattern as provenance
    // tests: actual shared hooks, no fake store inconsistent with owner binding.
    @MainActor
    private func withExecution(date requestedDate: String? = nil, _ body: (String) throws -> Void) throws {
        let date = try requestedDate ?? DayComposerStabilizationFixture.unusedDate()
        defer { cleanupExecution(date) }
        try body(date)
    }

    private func cleanupExecution(_ date: String) {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains(date) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        try? DayComposerProvenanceStore.shared.clear(date: date)
    }

    @MainActor
    private func executionBundle(_ date: String, morning: [String] = ["A", "B"],
                                 evening: [String] = ["E", "F"], tracking: [String: String] = [:],
                                 ids: [String: String] = [:],
                                 supersets: [String: [String: SupersetEntry]] = [:]) throws -> DayComposerLoadedBundle {
        let program = ["AM": Dictionary(uniqueKeysWithValues: morning.map { ($0, SafeString("3x10")) }),
                       "PM": Dictionary(uniqueKeysWithValues: evening.map { ($0, SafeString("3x10")) })]
        let order = ["AM": morning, "PM": evening]
        func dto(_ name: String) -> SeanceData {
            SeanceData(today: name, todayDate: date, alreadyLogged: false,
                schedule: [TrainingDoctrine.dayNames[0]: name], fullProgram: program, weights: [:], week: 1,
                inventoryTypes: [:], inventoryTracking: tracking, exerciseOrder: order,
                exerciseSupersets: supersets, exerciseIds: ids)
        }
        let context = DayComposerLoader.Context(active_program_id: "A", current_program_id: "A",
            full_program: program, schedule: dto("AM").schedule, exercise_order: order,
            effective_week: .single(date: date, morning: "AM", evening: "PM"))
        return try DayComposerLoader.validate(program: "A", date: date, currentDate: date, weekdayIndex: 0,
            before: context, after: context, morning: dto("AM"), evening: dto("PM"),
            completion: .init(today_date: date, second_session_completed: false))
    }

    private func executionProjection(_ date: String, morning: [String] = [], evening: [String] = []) throws
        -> DayComposerServerProjection {
        let sessions: [[String: Any]] = [("morning", morning), ("evening", evening)].map { source, names in
            ["date": date, "session_type": source, "exos": names.map { ["exercise": $0] }]
        }
        return try DayComposerServerProjection(date: date,
            historyData: JSONSerialization.data(withJSONObject: ["session_list": sessions]))
    }

    private func executionInput(_ bundle: DayComposerLoadedBundle, ids: [DayComposerItemID]? = nil,
                                observedAM: [String] = [], observedPM: [String] = []) throws
        -> DayComposerValidatedExecutionInput {
        try DayComposerValidatedExecutionInput(bundle: bundle, orderedItemIDs: ids ?? bundle.snapshot.initialIDs,
            serverProjection: executionProjection(bundle.snapshot.date, morning: observedAM, evening: observedPM))
    }

    @MainActor
    private func coordinator(_ input: DayComposerValidatedExecutionInput) throws -> DayComposerExecutionCoordinator {
        try .make(validatedInput: input, currentDate: { input.context.date })
    }

    private func executionLog(_ name: String, evening: Bool = false, weight: Double = 80) -> ExerciseLogResult {
        ExerciseLogResult(name: name, weight: weight, reps: "5", isSecond: evening, equipmentType: "machine")
    }

    @MainActor
    func testExplicitAcceptanceReadbackUndoAndAdvanceOnce() async throws {
        let date = try DayComposerStabilizationFixture.unusedDate()
        defer { cleanupExecution(date) }
        let input = try executionInput(executionBundle(date))
        let c = try coordinator(input)
        let id = input.snapshot.initialIDs[0]
        let token = try c.authorization(for: .morning)
        let card = ExerciseViewModel(name: "A", scheme: "1x5", weightData: nil,
            sessionDate: date, draftAuthorization: token)
        card.initializeSets()
        card.sets[0].weight = "80"
        card.sets[0].reps = "5"
        card.sessionNote = "Keep note"
        XCTAssertEqual(card.saveDraft(), .accepted)
        var successes = 0
        let outcome = card.submitLog(alreadyLoggedViaBinding: false) { c.submit(candidate: $0, for: id) }
        if outcome == .accepted {
            successes += 1 // The exact gate used by ExerciseCard for rest/haptics/onLogged.
            c.advanceAfterAcceptedLog(itemID: id)
        }
        XCTAssertEqual(outcome, .accepted)
        XCTAssertEqual(successes, 1)
        XCTAssertTrue(card.isLogged)
        XCTAssertEqual(SessionDraftStore.load(date: date).first?.notes, "Keep note")
        XCTAssertEqual(ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "A").presence(), .absent)
        for _ in 0..<5 { await Task.yield() }
        c.advanceAfterAcceptedLog(itemID: id)
        XCTAssertEqual(c.currentMemberID, input.snapshot.initialIDs[1])
        XCTAssertEqual(card.removeAcceptedLog { c.submit(candidate: $0, for: id) }, .accepted)
        XCTAssertTrue(SessionDraftStore.load(date: date).isEmpty)
        XCTAssertFalse(card.isLogged)
        XCTAssertEqual(c.treatedCount, 0)
        card.isSkipped = true
        XCTAssertEqual(c.treatedCount, 0)
    }

    @MainActor
    func testRejectedCandidateAndUndoPreserveRecovery() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            let id = input.snapshot.initialIDs[0]
            XCTAssertEqual(c.submit(candidate: executionLog("A"), for: id), .accepted)
            SessionDraftStore.saveComment("Classic edit", date: date, sessionType: "morning")
            XCTAssertEqual(c.submit(candidate: nil, for: id), .rejectedContext)
            XCTAssertEqual(c.submit(candidate: executionLog("A", weight: 100), for: id), .rejectedContext)
            XCTAssertTrue(c.isLocked)
            XCTAssertEqual(SessionDraftStore.load(date: date).first?.weight, 80)
            XCTAssertEqual(c.morningVM.logResults["A"]?.weight, 80)
            XCTAssertEqual(c.currentMemberID, id)
        }
    }

    @MainActor
    func testGenericEncodingFailureIsRetryableAndDoesNotClaimAccepted() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            let id = input.snapshot.initialIDs[0]
            XCTAssertEqual(c.submit(candidate: executionLog("A", weight: .nan), for: id), .failed)
            XCTAssertEqual(c.localPersistenceIssue, .failed)
            XCTAssertFalse(c.isLocked)
            XCTAssertTrue(c.morningVM.logResults.isEmpty)
            XCTAssertTrue(SessionDraftStore.load(date: date).isEmpty)
            XCTAssertEqual(c.currentMemberID, id)
            XCTAssertEqual(c.submit(candidate: executionLog("A"), for: id), .accepted)
            XCTAssertNil(c.localPersistenceIssue)
        }
    }

    @MainActor
    func testCommentAcceptanceEmptyIsolationAndRefusal() throws {
        try withExecution { date in
            let c = try coordinator(executionInput(executionBundle(date)))
            XCTAssertEqual(c.setComment("abc", for: .morning), .accepted)
            XCTAssertEqual(c.setComment("PM", for: .evening), .accepted)
            XCTAssertEqual(c.setComment("", for: .morning), .accepted)
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "morning"), "")
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "evening"), "PM")
            SessionDraftStore.saveComment("External", date: date, sessionType: "evening")
            XCTAssertEqual(c.setComment("No", for: .morning), .rejectedContext)
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "morning"), "")
            XCTAssertTrue(c.isLocked)
        }
    }

    @MainActor
    func testAcceptedLogCleanupRefusalKeepsLogAndDoesNotAdvance() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            let id = input.snapshot.initialIDs[0]
            let card = ExerciseViewModel(name: "A", scheme: "1x5", weightData: nil,
                sessionDate: date, draftAuthorization: try c.authorization(for: .morning))
            card.initializeSets()
            card.sets[0].weight = "80"
            card.sets[0].reps = "5"
            card.sessionNote = "Preserve"
            let outcome = card.submitLog(alreadyLoggedViaBinding: false) { candidate in
                let result = c.submit(candidate: candidate, for: id)
                XCTAssertEqual(result, .accepted)
                SessionDraftStore.saveComment("External", date: date, sessionType: "morning")
                return result
            }
            XCTAssertEqual(outcome, .rejectedContext)
            c.reportPersistenceRefusal(outcome)
            XCTAssertTrue(card.cleanupPending)
            XCTAssertFalse(card.isLogged)
            XCTAssertEqual(card.sessionNote, "Preserve")
            XCTAssertEqual(SessionDraftStore.load(date: date).first?.notes, "Preserve")
            XCTAssertEqual(ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "A").presence(), .presentDecodable)
            c.advanceAfterAcceptedLog(itemID: id)
            XCTAssertEqual(c.currentMemberID, id)
        }
    }

    @MainActor
    func testLiveGateRejectsPendingDraftAfterLocalLockWithoutStoreInvalidation() async throws {
        let date = try DayComposerStabilizationFixture.unusedDate()
        defer { cleanupExecution(date) }
        let input = try executionInput(executionBundle(date))
        let c = try coordinator(input)
        let token = try c.authorization(for: .morning)
        let card = ExerciseViewModel(name: "A", scheme: "1x5", weightData: nil,
            sessionDate: date, draftAuthorization: token,
            validateLocalPersistence: { c.validateLocalPersistence() })
        card.initializeSets()
        card.sets[0].reps = "9"
        c.reportPersistenceRefusal(.rejectedContext)
        // Local lock is deliberately NOT a recovery/provenance rewrite.
        guard case .validated = DayComposerProvenanceStore.shared.admission(context: token.context, source: .morning)
        else { return XCTFail("Unexpected provenance mutation") }
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(card.localPersistenceIssue, .rejectedContext)
        XCTAssertEqual(card.sets[0].reps, "9")
        XCTAssertEqual(ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "A").presence(), .absent)
    }

    @MainActor
    func testGenericCleanupFailureRetainsAcceptedLogAndAllowsExplicitRetry() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            let id = input.snapshot.initialIDs[0]
            var refuseCleanup = false
            let card = ExerciseViewModel(name: "A", scheme: "1x5", weightData: nil,
                sessionDate: date, draftAuthorization: try c.authorization(for: .morning),
                validateLocalPersistence: { refuseCleanup ? .failed : c.validateLocalPersistence() })
            card.initializeSets()
            card.sets[0].weight = "80"
            card.sets[0].reps = "5"
            card.sessionNote = "Keep"
            XCTAssertEqual(card.submitLog(alreadyLoggedViaBinding: false) { value in
                let result = c.submit(candidate: value, for: id)
                refuseCleanup = true
                return result
            }, .failed)
            c.reportPersistenceRefusal(.failed)
            XCTAssertFalse(c.isLocked)
            XCTAssertTrue(card.cleanupPending)
            XCTAssertFalse(card.isLogged)
            XCTAssertEqual(card.localPersistenceIssue, .failed)
            XCTAssertEqual(SessionDraftStore.load(date: date).first?.notes, "Keep")
            c.advanceAfterAcceptedLog(itemID: id)
            XCTAssertEqual(c.currentMemberID, id)
            refuseCleanup = false
            XCTAssertEqual(card.submitLog(alreadyLoggedViaBinding: true) { c.submit(candidate: $0, for: id) }, .accepted)
            XCTAssertNil(card.localPersistenceIssue)
            XCTAssertFalse(card.cleanupPending)
            c.advanceAfterAcceptedLog(itemID: id)
            XCTAssertEqual(c.currentMemberID, input.snapshot.initialIDs[1])
        }
    }

    @MainActor
    func testCoordinatorFreshAndValidatedRestoreWithoutRecreatingProvenance() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let store = DayComposerProvenanceStore.shared
            var c: DayComposerExecutionCoordinator? = try coordinator(input)
            let id = try XCTUnwrap(store.load(date: date)?.executionID)
            XCTAssertTrue(c!.morningVM.isDayComposerLocal)
            XCTAssertTrue(c!.eveningVM.isDayComposerLocal)
            XCTAssertTrue(c!.morningVM.logResults.isEmpty)
            XCTAssertTrue(c!.eveningVM.logResults.isEmpty)
            XCTAssertEqual(c!.executableCount, 4)
            XCTAssertEqual(c!.treatedCount, 0)
            XCTAssertEqual(c!.currentMemberID, input.snapshot.initialIDs[0])
            try c!.setResult(executionLog("A"), for: input.snapshot.initialIDs[0])
            XCTAssertEqual(c!.setComment("AM", for: .morning), .accepted)
            let record = try Data(contentsOf: store.recordURL(date: date))
            c = nil
            let rebuilt = try coordinator(input)
            XCTAssertEqual(try store.load(date: date)?.executionID, id)
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: date)), record)
            XCTAssertEqual(rebuilt.morningVM.logResults["A"]?.weight, 80)
            XCTAssertEqual(rebuilt.comment(for: .morning), "AM")
            XCTAssertTrue(rebuilt.eveningVM.logResults.isEmpty)
            XCTAssertEqual(rebuilt.currentMemberID, input.snapshot.initialIDs[1])
        }
    }

    @MainActor
    func testCoordinatorDeniedLegacyAndInvalidatedDoNotCleanRecovery() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            SessionDraftStore.saveComment("Legacy", date: date, sessionType: "morning")
            XCTAssertThrowsError(try coordinator(input))
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "morning"), "Legacy")
            XCTAssertNil(try DayComposerProvenanceStore.shared.load(date: date))
        }
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            XCTAssertEqual(c.setComment("Keep", for: .evening), .accepted)
            try DayComposerProvenanceStore.shared.invalidate(date: date, source: .morning)
            let record = try Data(contentsOf: DayComposerProvenanceStore.shared.recordURL(date: date))
            XCTAssertThrowsError(try coordinator(input))
            XCTAssertEqual(try Data(contentsOf: DayComposerProvenanceStore.shared.recordURL(date: date)), record)
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "evening"), "Keep")
        }
    }

    @MainActor
    func testCoordinatorPrepareFailuresPrecedeFreshCreateAndPreserveValidatedRecord() throws {
        for failing in [DayComposerSource.morning, .evening] {
            for validated in [false, true] {
                try withExecution { date in
                    let input = try executionInput(executionBundle(date))
                    let store = DayComposerProvenanceStore.shared
                    if validated { try store.create(context: input.context) }
                    let before = validated ? try Data(contentsOf: store.recordURL(date: date)) : nil
                    var calls: [DayComposerSource] = []
                    XCTAssertThrowsError(try DayComposerExecutionCoordinator.make(validatedInput: input,
                        currentDate: { date }, makeOwner: { source in
                            calls.append(source)
                            // Wrong source causes the actual prepare API to fail, without writes.
                            return SeanceViewModel(draftSessionType: source == failing ? "bonus" : source.rawValue)
                        }))
                    XCTAssertEqual(calls, failing == .morning ? [.morning] : [.morning, .evening])
                    if let before { XCTAssertEqual(try Data(contentsOf: store.recordURL(date: date)), before) }
                    else { XCTAssertNil(try store.load(date: date)) }
                    XCTAssertFalse(try store.inventory(date: date, source: .morning).hasState)
                    XCTAssertFalse(try store.inventory(date: date, source: .evening).hasState)
                }
            }
        }
    }

    @MainActor
    func testCoordinatorCreatesOnlyAfterBothOwnersAndBindFailureKeepsRecord() throws {
        for validated in [false, true] {
            try withExecution { date in
                let input = try executionInput(executionBundle(date))
                let store = DayComposerProvenanceStore.shared
                if validated { try store.create(context: input.context) }
                var owners: [SeanceViewModel] = []
                var atBind: Data?
                XCTAssertThrowsError(try DayComposerExecutionCoordinator.make(validatedInput: input,
                    currentDate: { date }, makeOwner: { source in
                        if !validated { XCTAssertNil(try store.load(date: date)) }
                        let owner = SeanceViewModel(draftSessionType: source.rawValue)
                        owners.append(owner)
                        return owner
                    }, bind: { owner, token in
                        XCTAssertEqual(owners.count, 2)
                        XCTAssertTrue(owners.allSatisfy(\.isDayComposerLocal))
                        if token.source == .evening { throw DayComposerError.unavailable }
                        atBind = try Data(contentsOf: store.recordURL(date: date))
                        try owner.bindProvenanceAuthorization(token)
                    }))
                XCTAssertEqual(try Data(contentsOf: store.recordURL(date: date)), try XCTUnwrap(atBind))
                XCTAssertFalse(try store.inventory(date: date, source: .morning).hasState)
                XCTAssertFalse(try store.inventory(date: date, source: .evening).hasState)
                XCTAssertNoThrow(try coordinator(input)) // Stable empty provenance can be reused.
            }
        }
    }

    @MainActor
    func testCoordinatorHomonymsAndSameUUIDRouteIndependently() throws {
        for sameUUID in [false, true] {
            try withExecution { date in
                let bundle = try executionBundle(date, morning: ["Bench Press"], evening: ["Bench Press"],
                    ids: sameUUID ? ["Bench Press": UUID().uuidString] : [:])
                let input = try executionInput(bundle)
                let c = try coordinator(input)
                let am = input.snapshot.initialIDs[0], pm = input.snapshot.initialIDs[1]
                XCTAssertNotEqual(am, pm)
                XCTAssertTrue(try c.owner(for: am) === c.morningVM)
                XCTAssertTrue(try c.owner(for: pm) === c.eveningVM)
                try c.setResult(executionLog("Bench Press", weight: 40), for: am)
                c.advanceAfterAcceptedLog(itemID: am)
                try c.setResult(executionLog("Bench Press", evening: true, weight: 60), for: pm)
                c.advanceAfterAcceptedLog(itemID: pm)
                XCTAssertEqual(try c.result(for: am)?.weight, 40)
                XCTAssertEqual(try c.result(for: pm)?.weight, 60)
                XCTAssertEqual(c.treatedCount, 2)
                XCTAssertNil(c.currentMemberID)
                XCTAssertThrowsError(try c.setResult(executionLog("Bench Press", evening: true), for: am))
                XCTAssertThrowsError(try c.setResult(executionLog("Other"), for: am))
                var bonus = executionLog("Bench Press")
                bonus.isBonus = true
                XCTAssertThrowsError(try c.setResult(bonus, for: am))
                XCTAssertThrowsError(try c.owner(for: .init(source: .morning, name: "Foreign", exerciseID: nil)))
                XCTAssertEqual(c.morningVM.logResults["Bench Press"]?.weight, 40)
                XCTAssertTrue(c.isLocked)
            }
        }
    }

    @MainActor
    func testCoordinatorStatusesConflictsCorruptPresenceAndProgressAreReadOnly() throws {
        try withExecution { date in
            let bundle = try executionBundle(date, morning: ["Local", "Server", "Draft", "Corrupt", "Unknown", "Mobility", "Unsupported"],
                evening: ["E"], tracking: ["Mobility": "mobility", "Unsupported": "future"])
            let input = try executionInput(bundle, observedAM: ["Local", "Server"])
            let store = DayComposerProvenanceStore.shared
            try store.create(context: input.context)
            let token = try store.authorize(context: input.context, source: .morning)
            for name in ["Local", "Server", "Draft"] {
                XCTAssertTrue(ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: name,
                    authorization: token).save([], sessionNote: "Keep"))
            }
            XCTAssertTrue(store.mutate(date: date, sessionType: "morning", authorization: token) {
                UserDefaults.standard.set("broken", forKey: "exo_draft_\(date)_morning_Corrupt")
            })
            let c = try coordinator(input)
            func id(_ name: String) -> DayComposerItemID { .init(source: .morning, name: name, exerciseID: nil) }
            // Establish local + observed through the authorized existing persistence,
            // not by editing a server-only item through the coordinator.
            SessionDraftStore.save(date: date, values: [PersistedExerciseLogResult(name: "Local", weight: 80,
                reps: "5", rpe: nil, isSecond: false, isBonus: false, equipmentType: "machine", painZone: "", sets: [])],
                authorization: token)
            let restored = try coordinator(input)
            let before = try Data(contentsOf: store.recordURL(date: date))
            XCTAssertEqual(restored.status(for: id("Local"))?.status, .localLogged)
            XCTAssertEqual(restored.status(for: id("Local"))?.serverObserved, true)
            XCTAssertEqual(restored.status(for: id("Server"))?.status, .serverObserved)
            XCTAssertEqual(restored.status(for: id("Server"))?.draftServerConflict, true)
            XCTAssertEqual(restored.status(for: id("Draft"))?.status, .draftOnly)
            XCTAssertEqual(restored.status(for: id("Corrupt"))?.draftCorrupt, true)
            XCTAssertEqual(restored.status(for: id("Corrupt"))?.status, .draftOnly)
            XCTAssertEqual(restored.status(for: id("Corrupt"))?.isActionable, false)
            XCTAssertEqual(restored.status(for: id("Unknown"))?.status, .unknown)
            XCTAssertEqual(restored.status(for: id("Mobility"))?.status, .unknown)
            XCTAssertEqual(restored.status(for: id("Unsupported"))?.status, .unsupported)
            XCTAssertEqual(restored.presentation(for: id("Local"))?.rendering, .localReadOnly)
            XCTAssertEqual(restored.presentation(for: id("Server"))?.rendering, .conflict)
            XCTAssertEqual(restored.presentation(for: id("Draft"))?.rendering, .mutable)
            XCTAssertEqual(restored.presentation(for: id("Corrupt"))?.rendering, .corruptDraft)
            XCTAssertNil(restored.presentation(for: id("Corrupt"))?.authorization)
            XCTAssertEqual(restored.presentation(for: id("Unknown"))?.rendering, .mutable)
            XCTAssertEqual(restored.presentation(for: id("Mobility"))?.rendering, .mutable)
            XCTAssertEqual(restored.presentation(for: id("Unsupported"))?.rendering, .unsupported)
            XCTAssertNil(restored.presentation(for: id("Unsupported"))?.authorization)
            XCTAssertEqual(restored.executableCount, 6)
            XCTAssertEqual(restored.treatedCount, 2)
            XCTAssertEqual(restored.currentMemberID, id("Draft"))
            XCTAssertNil(try restored.result(for: id("Server")))
            XCTAssertThrowsError(try restored.setResult(executionLog("Server"), for: id("Server")))
            XCTAssertThrowsError(try restored.setResult(executionLog("Mobility"), for: id("Mobility")))
            XCTAssertThrowsError(try restored.setResult(executionLog("Unsupported"), for: id("Unsupported")))
            XCTAssertThrowsError(try restored.setResult(executionLog("Corrupt"), for: id("Corrupt")))
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: date)), before)
            XCTAssertTrue(c.revalidateExecutionContext())
        }
    }

    @MainActor
    func testCoordinatorDraftPresenceDoesNotCreateOrRepairBytes() throws {
        try withExecution { date in
            let draft = ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: "A")
            XCTAssertEqual(draft.presence(), .absent)
            XCTAssertNil(try DayComposerProvenanceStore.shared.load(date: date))
            XCTAssertTrue(draft.save([], sessionNote: ""))
            XCTAssertEqual(draft.presence(), .presentDecodable)
            let key = "exo_draft_\(date)_morning_A"
            UserDefaults.standard.set(Data([0xff]), forKey: key)
            XCTAssertEqual(draft.presence(), .presentUnreadable)
            XCTAssertEqual(UserDefaults.standard.data(forKey: key), Data([0xff]))
        }
    }

    @MainActor
    func testCoordinatorSoloNavigationAndRebuildUseOrderNotPersistedPosition() throws {
        try withExecution { date in
            let bundle = try executionBundle(date)
            let original = bundle.snapshot.initialIDs
            let ids = [original[0], original[2], original[1], original[3]]
            let input = try executionInput(bundle, ids: ids)
            var c: DayComposerExecutionCoordinator? = try coordinator(input)
            let orderStore = DayComposerStore()
            XCTAssertFalse(orderStore.hasSavedOrder(date: date, program: "A"))
            for id in ids.prefix(3) {
                XCTAssertEqual(c!.currentMemberID, id)
                try c!.setResult(executionLog(c!.item(for: id)!.name, evening: id.source == .evening), for: id)
                c!.advanceAfterAcceptedLog(itemID: id)
            }
            XCTAssertEqual(c!.currentMemberID, ids[3])
            c!.previous()
            XCTAssertEqual(c!.currentMemberID, ids[2])
            try c!.select(ids[0])
            XCTAssertEqual(c!.currentMemberID, ids[0])
            c!.next()
            XCTAssertEqual(c!.currentMemberID, ids[3])
            c = nil
            let rebuilt = try coordinator(input)
            XCTAssertEqual(rebuilt.currentMemberID, ids[3])
            XCTAssertEqual(rebuilt.treatedCount, 3)
            XCTAssertFalse(orderStore.hasSavedOrder(date: date, program: "A"))
        }
    }

    @MainActor
    func testCoordinatorSupersetNavigationAndIndividualProgress() throws {
        try withExecution { date in
            let bundle = try executionBundle(date, supersets: ["AM": ["SS": .init(a: "A", b: "B", rest: 90)]])
            let input = try executionInput(bundle)
            let c = try coordinator(input)
            let ids = input.snapshot.initialIDs
            XCTAssertEqual(c.currentMemberID, ids[0])
            try c.setResult(executionLog("A"), for: ids[0])
            c.advanceAfterAcceptedLog(itemID: ids[0])
            XCTAssertEqual(c.currentMemberID, ids[1])
            XCTAssertEqual(c.currentUnitID, ids[0])
            XCTAssertEqual(try coordinator(input).currentMemberID, ids[1])
            try c.setResult(executionLog("B"), for: ids[1])
            c.advanceAfterAcceptedLog(itemID: ids[1])
            XCTAssertEqual(c.currentMemberID, ids[2])
            XCTAssertEqual(c.treatedCount, 2)
            XCTAssertEqual(c.executableCount, 4)
            XCTAssertEqual(try coordinator(input).currentMemberID, ids[2])
        }
    }

    @MainActor
    func testCoordinatorRejectsInvalidOrdersSupersetsAndUnsupportedSource() throws {
        try withExecution { date in
            let bundle = try executionBundle(date, supersets: ["AM": ["SS": .init(a: "A", b: "B", rest: 90)]])
            let ids = bundle.snapshot.initialIDs
            for invalid in [Array(ids.dropLast()), [ids[0], ids[0], ids[2], ids[3]],
                            [ids[1], ids[0], ids[2], ids[3]], [ids[0], ids[2], ids[1], ids[3]]] {
                XCTAssertThrowsError(try executionInput(bundle, ids: invalid))
            }
            for pair in [SupersetEntry(a: "A", b: "Missing", rest: nil),
                         .init(a: "A", b: "E", rest: nil), .init(a: "A", b: "A", rest: nil)] {
                XCTAssertThrowsError(try executionBundle(date, supersets: ["AM": ["SS": pair]]))
            }
            let badMember = try executionBundle(date, tracking: ["B": "future"],
                supersets: ["AM": ["SS": .init(a: "A", b: "B", rest: nil)]])
            XCTAssertThrowsError(try coordinator(executionInput(badMember)))
            for unsupported in ["cardio", "interval", "future"] {
                let badSource = try executionBundle(date, tracking: ["E": unsupported, "F": unsupported])
                XCTAssertThrowsError(try coordinator(executionInput(badSource)))
            }
            XCTAssertNil(try DayComposerProvenanceStore.shared.load(date: date))
        }
        for type in ["reps", "time", "carry", "plyo", "protocol", "mobility"] {
            XCTAssertTrue(DayComposerExecutionCoordinator.isSupported(type))
        }
    }

    @MainActor
    func testCoordinatorLiveInvalidationLocksBothSourcesWithoutCleanup() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            XCTAssertEqual(c.setComment("PM survives", for: .evening), .accepted)
            SessionDraftStore.saveComment("Classic edit", date: date, sessionType: "morning")
            XCTAssertFalse(c.revalidateExecutionContext())
            XCTAssertTrue(c.isLocked)
            for id in input.snapshot.initialIDs {
                XCTAssertThrowsError(try c.setResult(executionLog(c.item(for: id)!.name,
                    evening: id.source == .evening), for: id))
            }
            XCTAssertEqual(c.setComment("Blocked", for: .evening), .rejectedContext)
            XCTAssertThrowsError(try c.authorization(for: .evening))
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "morning"), "Classic edit")
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "evening"), "PM survives")
        }
    }

    @MainActor
    func testCoordinatorCommentsRemainSourceScopedAndEmptyPersists() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            XCTAssertEqual(c.setComment("Morning", for: .morning), .accepted)
            try c.select(input.snapshot.initialIDs.last!)
            XCTAssertEqual(c.setComment("Still Morning", for: .morning), .accepted)
            XCTAssertEqual(c.setComment("Evening", for: .evening), .accepted)
            XCTAssertEqual(c.setComment("", for: .morning), .accepted)
            XCTAssertEqual(c.comment(for: .morning), "")
            XCTAssertEqual(c.comment(for: .evening), "Evening")
            XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "morning"), "")
            let rebuilt = try coordinator(input)
            XCTAssertEqual(rebuilt.comment(for: .morning), "")
            XCTAssertEqual(rebuilt.comment(for: .evening), "Evening")
        }
    }

    @MainActor
    func testCoordinatorContextAndDateMismatchFailClosed() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            XCTAssertThrowsError(try DayComposerExecutionCoordinator.make(validatedInput: input, currentDate: { "other" }))
            XCTAssertNil(try DayComposerProvenanceStore.shared.load(date: date))
            let c = try coordinator(input)
            let other = try DayComposerExecutionContext(snapshot: snapshot(date: date, program: "Other"))
            XCTAssertFalse(c.revalidateExecutionContext(currentContext: other))
            XCTAssertTrue(c.isLocked)
            XCTAssertFalse(c.revalidateExecutionContext(currentContext: input.context))
        }
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            var now = date
            let c = try DayComposerExecutionCoordinator.make(validatedInput: input, currentDate: { now })
            now = "next-day"
            XCTAssertFalse(c.revalidateExecutionContext())
        }
    }

    @MainActor
    func testCoordinatorInspectionNavigationHaveNoRecoveryOrChronoSideEffects() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date), observedAM: ["A", "B"], observedPM: ["E", "F"])
            let c = try coordinator(input)
            let store = DayComposerProvenanceStore.shared
            let record = try Data(contentsOf: store.recordURL(date: date))
            XCTAssertNil(c.currentMemberID)
            XCTAssertEqual(c.treatedCount, 4)
            for id in input.snapshot.initialIDs {
                try c.select(id)
                _ = c.status(for: id)
                c.previous()
                c.next()
                XCTAssertNil(try c.result(for: id))
            }
            for owner in [c.morningVM, c.eveningVM] {
                XCTAssertFalse(owner.sessionStarted)
                XCTAssertFalse(owner.chrono.hasTimingContext)
                XCTAssertFalse(owner.showSuccess)
                XCTAssertFalse(owner.canRetryFinish)
                XCTAssertTrue(owner.logResults.isEmpty)
            }
            XCTAssertFalse(try store.inventory(date: date, source: .morning).hasState)
            XCTAssertFalse(try store.inventory(date: date, source: .evening).hasState)
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: date)), record)
            XCTAssertNil(UserDefaults.standard.object(forKey: "session_draft_day_\(date)"))
        }
    }

    @MainActor
    func testExecutionLoaderBuilderPreservesPreparationFingerprintAndRejectsMismatch() throws {
        let date = "2026-09-26"
        let bundle = try executionBundle(date)
        let expected = try snapshot(date: date, morning: ["A", "B"], evening: ["E", "F"])
        XCTAssertEqual(try bundle.snapshot.fingerprint, try expected.fingerprint)
        XCTAssertEqual(bundle.snapshot.isRelevant(hasSavedOrder: false), expected.isRelevant(hasSavedOrder: false))
        let input = try executionInput(bundle)
        XCTAssertEqual(input.morningData.today, "AM")
        XCTAssertEqual(input.eveningData.today, "PM")
        XCTAssertEqual(input.context.sourceFingerprint, try bundle.snapshot.fingerprint)
        XCTAssertThrowsError(try DayComposerValidatedExecutionInput(bundle: bundle,
            orderedItemIDs: bundle.snapshot.initialIDs, serverProjection: executionProjection("other")))
        let before = DayComposerLoader.Context(active_program_id: "A", current_program_id: "A",
            full_program: bundle.morningData.fullProgram, schedule: bundle.morningData.schedule,
            exercise_order: bundle.morningData.exerciseOrder)
        let after = DayComposerLoader.Context(active_program_id: "B", current_program_id: "B",
            full_program: before.full_program, schedule: before.schedule, exercise_order: before.exercise_order)
        XCTAssertThrowsError(try DayComposerLoader.validate(program: "A", date: date, currentDate: date,
            weekdayIndex: 0, before: before, after: after, morning: bundle.morningData, evening: bundle.eveningData,
            completion: .init(today_date: date, second_session_completed: false)))
    }

    @MainActor
    func testExecutionLoaderProjectionFailureAndIncompatibleOrderRefuseInput() async throws {
        let date = "execution-loader-\(UUID().uuidString)"
        let bundle = try executionBundle(date)
        let suite = "execution-order-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DayComposerStore(defaults: defaults)
        var projectionCalls = 0
        do {
            _ = try await DayComposerLoader.executionInput(bundle: bundle, orderStore: store,
                projection: { _ in projectionCalls += 1; throw DayComposerError.unavailable }, currentDate: { date })
            XCTFail("Projection failure must refuse execution")
        } catch { XCTAssertEqual(projectionCalls, 1) }
        try store.save(bundle.snapshot.initialUnits, for: bundle.snapshot)
        let valid = try await DayComposerLoader.executionInput(bundle: bundle, orderStore: store,
            projection: { try self.executionProjection($0) }, currentDate: { date })
        XCTAssertEqual(valid.orderedUnits, explicitAssignments(bundle.snapshot.initialUnits))
        XCTAssertEqual(valid.serverProjection.presence(of: "A", source: .morning), .unknown)
        let changed = try executionBundle(date, morning: ["Changed"])
        do {
            _ = try await DayComposerLoader.executionInput(bundle: changed, orderStore: store,
                projection: { _ in projectionCalls += 1; throw DayComposerError.unavailable }, currentDate: { date })
            XCTFail("Incompatible order must refuse before projection")
        } catch { XCTAssertEqual(projectionCalls, 1) }
    }

    @MainActor
    func testCoordinatorOwnerPublishersRefreshAfterPersistenceWithoutCopies() async throws {
        let date = try DayComposerStabilizationFixture.unusedDate()
        defer { cleanupExecution(date) }
        let input = try executionInput(executionBundle(date))
        let c = try coordinator(input)
        let first = input.snapshot.initialIDs[0]
        c.morningVM.logResults["A"] = executionLog("A")
        c.eveningVM.sessionComment = "Direct owner edit"
        // Drain the deferred MainActor observation, not a wall-clock sleep.
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(c.status(for: first)?.status, .localLogged)
        XCTAssertEqual(c.treatedCount, 1)
        XCTAssertEqual(c.currentMemberID, first) // Publication refreshes; never advances.
        XCTAssertEqual(c.comment(for: .evening), "Direct owner edit")
        XCTAssertEqual(SessionDraftStore.loadComment(date: date, sessionType: "evening"), "Direct owner edit")
        XCTAssertTrue(c.revalidateExecutionContext())
    }

    @MainActor
    func testCoordinatorPendingMutationLocksAndCannotRecertify() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            let store = DayComposerProvenanceStore.shared
            let receipt = try store.begin(c.authorization(for: .evening))
            XCTAssertFalse(c.revalidateExecutionContext())
            XCTAssertEqual(c.setComment("No", for: .morning), .rejectedContext)
            XCTAssertThrowsError(try coordinator(input))
            try store.finish(receipt)
            XCTAssertFalse(c.revalidateExecutionContext()) // A locked instance never silently unlocks.
            XCTAssertNoThrow(try coordinator(input))
        }
    }

    @MainActor
    func testCoordinatorValidatedPrepareFailurePreservesRecoveryBytes() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date))
            let c = try coordinator(input)
            try c.setResult(executionLog("A"), for: input.snapshot.initialIDs[0])
            XCTAssertEqual(c.setComment("Preserve", for: .evening), .accepted)
            let before = UserDefaults.standard.dictionaryRepresentation().filter { $0.key.contains(date) }
            let store = DayComposerProvenanceStore.shared
            let record = try Data(contentsOf: store.recordURL(date: date))
            XCTAssertThrowsError(try DayComposerExecutionCoordinator.make(validatedInput: input,
                currentDate: { date }, makeOwner: { source in
                    SeanceViewModel(draftSessionType: source == .evening ? "bonus" : "morning")
                }))
            XCTAssertEqual(NSDictionary(dictionary: before), NSDictionary(dictionary:
                UserDefaults.standard.dictionaryRepresentation().filter { $0.key.contains(date) }))
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: date)), record)
        }
    }

    // Isolated dates keep the real legacy primitives and shared provenance hooks
    // under test, without touching user recovery or depending on test order.
    private func withProvenance(_ body: (DayComposerProvenanceStore, DayComposerExecutionContext) throws -> Void) throws {
        let date = "provenance-\(UUID().uuidString)"
        let context = try DayComposerExecutionContext(snapshot: snapshot(date: date))
        let store = DayComposerProvenanceStore.shared
        defer {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains(date) {
                UserDefaults.standard.removeObject(forKey: key)
            }
            try? store.clear(date: date)
        }
        try body(store, context)
    }

    private func assertValidated(_ store: DayComposerProvenanceStore, _ context: DayComposerExecutionContext,
                                 _ source: DayComposerSource, file: StaticString = #filePath, line: UInt = #line) {
        guard case .validated = store.admission(context: context, source: source) else {
            return XCTFail("Expected validated \(source)", file: file, line: line)
        }
    }

    func testProvenanceFreshAndEmptyProvenanceAreReadOnly() throws {
        try withProvenance { store, context in
            XCTAssertEqual(store.admission(context: context, source: .morning), .fresh)
            XCTAssertEqual(store.admission(context: context, source: .evening), .fresh)
            XCTAssertNil(try store.load(date: context.date))
            let id = try store.create(context: context)
            let before = try Data(contentsOf: store.recordURL(date: context.date))
            XCTAssertEqual(store.admission(context: context, source: .morning), .validated(executionID: id, revision: 0))
            assertValidated(store, context, .evening)
            XCTAssertFalse(try store.inventory(date: context.date, source: .morning).hasState)
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: context.date)), before)
            XCTAssertThrowsError(try store.create(context: context))
        }
    }

    func testProvenanceLegacyInventoryIncludesEmptyCorruptCardsAndTiming() throws {
        try withProvenance { store, context in
            let d = context.date
            for key in ["session_draft_morning_\(d)", "session_comment_morning_\(d)",
                        "session_draft_protection_morning_\(d)", "exo_draft_\(d)_morning_Outside plan",
                        "session_started_at_morning_\(d)", "session_chrono_paused_morning_\(d)",
                        "session_chrono_is_paused_morning_\(d)", "session_chrono_paused_at_morning_\(d)"] {
                UserDefaults.standard.set("", forKey: key)
                XCTAssertEqual(store.admission(context: context, source: .morning), .denied(.legacyWithoutProvenance))
                XCTAssertThrowsError(try store.create(context: context))
                XCTAssertNotNil(UserDefaults.standard.object(forKey: key))
                UserDefaults.standard.removeObject(forKey: key)
            }
            XCTAssertEqual(store.admission(context: context, source: .morning), .fresh)
        }
    }

    func testProvenanceEachContextMismatchPreservesBytes() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            let before = try Data(contentsOf: store.recordURL(date: context.date))
            let original = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(context)) as? [String: Any])
            for key in ["activeProgramID", "sourceFingerprint", "morningSession", "eveningSession"] {
                var json = original
                json[key] = "different"
                let other = try JSONDecoder().decode(DayComposerExecutionContext.self, from: JSONSerialization.data(withJSONObject: json))
                XCTAssertEqual(store.admission(context: other, source: .morning), .denied(.contextMismatch))
                XCTAssertEqual(store.admission(context: other, source: .evening), .denied(.contextMismatch))
            }
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: context.date)), before)
            let token = try store.authorize(context: context, source: .morning)
            var wrote = false
            XCTAssertFalse(store.mutate(date: context.date + "other", sessionType: "morning", authorization: token) { wrote = true })
            XCTAssertFalse(wrote)
        }
    }

    func testProvenanceAuthorizedLogsCommentsDraftsAndRevisionNoACK() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            let token = try store.authorize(context: context, source: .morning)
            let evening = try store.load(date: context.date)?.evening
            let log = PersistedExerciseLogResult(name: "Bench Press", weight: 80, reps: "5", rpe: nil,
                isSecond: false, isBonus: false, equipmentType: "machine", painZone: "", sets: [], notes: "Private note")
            SessionDraftStore.save(date: context.date, values: [log], authorization: token)
            SessionDraftStore.saveComment("Private comment", date: context.date, sessionType: "morning", authorization: token)
            SessionDraftStore.saveComment("", date: context.date, sessionType: "morning", authorization: token)
            let card = ExerciseDraftPersistence(date: context.date, sessionType: "morning", exerciseName: "Bench Press", authorization: token)
            XCTAssertTrue(card.save([], sessionNote: "Private draft"))
            card.clear()
            assertValidated(store, context, .morning)
            XCTAssertEqual(try store.load(date: context.date)?.morning.revision, 5)
            XCTAssertEqual(try store.load(date: context.date)?.evening, evening)
            XCTAssertEqual(SessionDraftStore.recoveryProtection(date: context.date, sessionType: "morning")?.generation, 3)
            XCTAssertEqual(SessionDraftStore.recoveryProtection(date: context.date, sessionType: "morning")?.hasUnacknowledgedLocalChanges, true)
            let bytes = try Data(contentsOf: store.recordURL(date: context.date))
            let text = String(decoding: bytes, as: UTF8.self)
            for forbidden in ["Private note", "Private comment", "Private draft", "hasUnacknowledgedLocalChanges", "generation", "HealthKit"] {
                XCTAssertFalse(text.contains(forbidden))
            }
            let recreated = DayComposerProvenanceStore()
            assertValidated(recreated, context, .morning)
            XCTAssertEqual(SessionDraftStore.loadComment(date: context.date, sessionType: "morning"), "")
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: context.date)), bytes)
        }
    }

    func testProvenanceClassicMutationsInvalidateOnlyTheirSource() throws {
        for source in [DayComposerSource.morning, .evening] {
            for operation in 0..<9 {
                try withProvenance { store, context in
                    try store.create(context: context)
                    let other: DayComposerSource = source == .morning ? .evening : .morning
                    let before = try store.load(date: context.date)?[other]
                    switch operation {
                    case 0: SessionDraftStore.save(date: context.date, sessionType: source.rawValue, values: [])
                    case 1: SessionDraftStore.saveComment("", date: context.date, sessionType: source.rawValue)
                    case 2: XCTAssertTrue(ExerciseDraftPersistence(date: context.date, sessionType: source.rawValue, exerciseName: "Bench Press").save([], sessionNote: "Note"))
                    case 3: ExerciseDraftPersistence(date: context.date, sessionType: source.rawValue, exerciseName: "Bench Press").clear()
                    case 4: SessionDraftStore.saveStartedAt(date: context.date, sessionType: source.rawValue, startedAt: Date())
                    case 5: SessionDraftStore.saveChronoPausedDuration(date: context.date, sessionType: source.rawValue, duration: 2)
                    case 6: SessionDraftStore.saveChronoIsPaused(date: context.date, sessionType: source.rawValue, isPaused: true)
                    case 7: SessionDraftStore.saveChronoPausedAt(date: context.date, sessionType: source.rawValue, pausedAt: Date())
                    default: SessionDraftStore.clear(date: context.date, sessionType: source.rawValue)
                    }
                    XCTAssertEqual(store.admission(context: context, source: source), .denied(.invalidated))
                    XCTAssertEqual(try store.load(date: context.date)?[other], before)
                    assertValidated(store, context, other)
                }
            }
        }
    }

    func testProvenanceInterruptedBeginAndRecoveryWriteFailClosed() throws {
        for writeRecovery in [false, true] {
            try withProvenance { store, context in
                try store.create(context: context)
                let token = try store.authorize(context: context, source: .morning)
                _ = try store.begin(token)
                if writeRecovery { UserDefaults.standard.set("Partial write", forKey: "session_comment_morning_\(context.date)") }
                let reopened = DayComposerProvenanceStore()
                XCTAssertEqual(reopened.admission(context: context, source: .morning), .denied(.interruptedWrite))
                assertValidated(reopened, context, .evening)
                XCTAssertThrowsError(try reopened.authorize(context: context, source: .morning))
            }
        }
    }

    func testProvenanceWriteFailuresAndPersistenceReorderingFailClosed() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            let token = try store.authorize(context: context, source: .morning)
            let failing = DayComposerProvenanceStore(writeRecord: { _, _ in throw CocoaError(.fileWriteNoPermission) })
            var wrote = false
            XCTAssertFalse(failing.mutate(date: context.date, sessionType: "morning", authorization: token) { wrote = true })
            XCTAssertFalse(wrote) // Failure before begin: recovery untouched.
            assertValidated(store, context, .morning)
            let mutation = try store.begin(token)
            UserDefaults.standard.set("New", forKey: "session_comment_morning_\(context.date)")
            XCTAssertThrowsError(try failing.finish(mutation))
            XCTAssertEqual(store.admission(context: context, source: .morning), .denied(.interruptedWrite))
            try store.finish(mutation)
            // Simulate UserDefaults not retaining the last write, despite stable metadata.
            UserDefaults.standard.removeObject(forKey: "session_comment_morning_\(context.date)")
            XCTAssertEqual(store.admission(context: context, source: .morning), .denied(.integrityMismatch))
        }
    }

    func testProvenanceFullClearRecreateAndOrderResetNeverRecertify() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            for source in [DayComposerSource.morning, .evening] {
                let token = try store.authorize(context: context, source: source)
                SessionDraftStore.saveComment("same", date: context.date, sessionType: source.rawValue, authorization: token)
            }
            let evening = try store.load(date: context.date)?.evening
            SessionDraftStore.clear(date: context.date, sessionType: "morning")
            XCTAssertNil(SessionDraftStore.loadComment(date: context.date, sessionType: "morning"))
            SessionDraftStore.saveComment("same", date: context.date, sessionType: "morning")
            XCTAssertEqual(store.admission(context: context, source: .morning), .denied(.invalidated))
            XCTAssertEqual(try store.load(date: context.date)?.evening, evening)
            let before = try Data(contentsOf: store.recordURL(date: context.date))
            try withStore { order in try order.reset(snapshot(date: context.date)) }
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: context.date)), before)
            XCTAssertThrowsError(try store.clear(date: context.date))
            XCTAssertEqual(SessionDraftStore.loadComment(date: context.date, sessionType: "evening"), "same")
        }
    }

    func testProvenanceCorruptUnknownVersionAndWrongStoredDateNeverBecomeFresh() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            let bytes = try Data(contentsOf: store.recordURL(date: context.date))
            let original = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            var future = original
            future["schemaVersion"] = 99
            var wrongDate = original
            var nested = try XCTUnwrap(wrongDate["context"] as? [String: Any])
            nested["date"] = "wrong-date"
            wrongDate["context"] = nested
            for (data, reason) in [(Data("broken".utf8), DayComposerSourceAdmission.Denial.corrupt),
                                   (try JSONSerialization.data(withJSONObject: future), .unsupportedVersion),
                                   (try JSONSerialization.data(withJSONObject: wrongDate), .corrupt)] {
                try data.write(to: store.recordURL(date: context.date), options: .atomic)
                XCTAssertEqual(store.admission(context: context, source: .morning), .denied(reason))
                SessionDraftStore.saveComment("classic still works", date: context.date, sessionType: "morning")
                XCTAssertEqual(try Data(contentsOf: store.recordURL(date: context.date)), data)
                XCTAssertThrowsError(try store.create(context: context))
            }
        }
    }

    func testProvenanceClassicWithoutRecordAndRapidAuthorizedWrites() throws {
        try withProvenance { store, context in
            SessionDraftStore.saveComment("", date: context.date, sessionType: "morning")
            let card = ExerciseDraftPersistence(date: context.date, sessionType: "evening", exerciseName: "Bench Press")
            XCTAssertTrue(card.save([], sessionNote: "Draft"))
            XCTAssertEqual(card.loadCard()?.sessionNote, "Draft")
            XCTAssertNil(try store.load(date: context.date))
            card.clear()
            SessionDraftStore.clear(date: context.date, sessionType: "morning")
            try store.create(context: context)
            let token = try store.authorize(context: context, source: .morning)
            for n in 0..<30 {
                SessionDraftStore.saveComment("\(n)", date: context.date, sessionType: "morning", authorization: token)
            }
            XCTAssertEqual(try store.load(date: context.date)?.morning.revision, 30)
            XCTAssertNil(try store.load(date: context.date)?.morning.pendingMutation)
            assertValidated(store, context, .morning)
            assertValidated(store, context, .evening)
        }
    }

    func testProvenanceIdenticalRestorationIsReadOnlyAndHomonymousCardsStaySeparate() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            let sets = [DraftSet(weight: "80", reps: "5", rir: 2, duration: 0)]
            for source in [DayComposerSource.morning, .evening] {
                let token = try store.authorize(context: context, source: source)
                let card = ExerciseDraftPersistence(date: context.date, sessionType: source.rawValue, exerciseName: "Bench Press", authorization: token)
                XCTAssertTrue(card.save(sets, sessionNote: "Same note"))
                SessionDraftStore.saveComment("same", date: context.date, sessionType: source.rawValue, authorization: token)
            }
            let before = try Data(contentsOf: store.recordURL(date: context.date))
            let morning = ExerciseDraftPersistence(date: context.date, sessionType: "morning", exerciseName: "Bench Press")
            XCTAssertEqual(morning.loadCard()?.sets.first?.weight, "80")
            XCTAssertTrue(morning.save(sets, sessionNote: "Same note"))
            SessionDraftStore.saveComment("same", date: context.date, sessionType: "morning")
            XCTAssertEqual(try Data(contentsOf: store.recordURL(date: context.date)), before)
            XCTAssertTrue(morning.save(sets, sessionNote: "Edited note"))
            XCTAssertEqual(store.admission(context: context, source: .morning), .denied(.invalidated))
            assertValidated(store, context, .evening)
            XCTAssertEqual(ExerciseDraftPersistence(date: context.date, sessionType: "evening", exerciseName: "Bench Press").loadCard()?.sessionNote, "Same note")
        }
    }

    func testProvenanceWrongSourceStaleExecutionAndNestedMutationAreRejected() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            let token = try store.authorize(context: context, source: .morning)
            var wrote = false
            XCTAssertFalse(store.mutate(date: context.date, sessionType: "evening", authorization: token) { wrote = true })
            XCTAssertFalse(wrote)
            let pending = try store.begin(token)
            XCTAssertThrowsError(try store.begin(token))
            try store.finish(pending)
            XCTAssertThrowsError(try store.finish(pending)) // Receipt cannot be reused.
            try store.clear(date: context.date) // Explicit, no recovery exists.
            try store.create(context: context)
            XCTAssertFalse(store.mutate(date: context.date, sessionType: "morning", authorization: token) { wrote = true })
            XCTAssertFalse(wrote)
            assertValidated(store, context, .morning)
        }
    }

    func testProvenanceInvalidationStorageFailureDoesNotWriteRecovery() throws {
        try withProvenance { store, context in
            try store.create(context: context)
            let failing = DayComposerProvenanceStore(writeRecord: { _, _ in throw CocoaError(.fileWriteNoPermission) })
            var wrote = false
            XCTAssertFalse(failing.mutate(date: context.date, sessionType: "morning") { wrote = true })
            XCTAssertFalse(wrote)
            assertValidated(store, context, .morning)
            try store.invalidateAll(date: context.date)
            XCTAssertEqual(store.admission(context: context, source: .morning), .denied(.invalidated))
            XCTAssertEqual(store.admission(context: context, source: .evening), .denied(.invalidated))
            try store.clear(date: context.date)
            XCTAssertEqual(store.admission(context: context, source: .morning), .fresh)
        }
    }

    func testExecutionProvenanceCompatibilityIsPureAndPreservesOrder() throws {
        let original = try snapshot()
        let context = try DayComposerExecutionContext(snapshot: original)
        try withStore { store in
            try store.save(original.initialUnits, for: original)
            let before = store.defaults.dictionaryRepresentation()
            XCTAssertEqual(context.compatibility(with: context), .compatible)
            XCTAssertEqual(context.compatibility(with: try .init(snapshot: snapshot(program: "B"))), .differentProgram)
            XCTAssertEqual(context.compatibility(with: try .init(snapshot: snapshot(date: "2026-09-27"))), .differentDate)
            XCTAssertEqual(context.compatibility(with: try .init(snapshot: snapshot(morning: ["Changed"]))), .differentSources)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(context)) as? [String: Any])
            json["version"] = 99
            let future = try JSONDecoder().decode(DayComposerExecutionContext.self,
                from: JSONSerialization.data(withJSONObject: json))
            XCTAssertEqual(future.compatibility(with: context), .unsupportedVersion)
            XCTAssertEqual(NSDictionary(dictionary: before), NSDictionary(dictionary: store.defaults.dictionaryRepresentation()))
        }
    }

    func testSourceProjectionKeepsHomonymsAndIdenticalSetsSeparate() throws {
        let data = Data(#"{"session_list":[{"date":"2026-09-26","session_type":"morning","exos":[{"exercise":"A"},{"exercise":"Bench Press","sets":[{"weight":80,"reps":5}]}]},{"date":"2026-09-26","session_type":"evening","exos":[{"exercise":"B"},{"exercise":"Bench Press","sets":[{"weight":80,"reps":5}]}]},{"date":"2026-09-26","session_type":"bonus","exos":[{"exercise":"C"}]},{"date":"2026-09-25","session_type":"morning","exos":[{"exercise":"D"}]}],"has_more":true}"#.utf8)
        let projection = try DayComposerServerProjection(date: "2026-09-26", historyData: data)
        XCTAssertEqual(projection.positivelyObserved.count, 4)
        XCTAssertEqual(projection.positivelyObserved.filter { $0.exactName == "Bench Press" }.count, 2)
        XCTAssertEqual(projection.presence(of: "Bench Press", source: .morning), .observed)
        XCTAssertEqual(projection.presence(of: "Bench Press", source: .evening), .observed)
        XCTAssertEqual(projection.presence(of: "A", source: .morning), .observed)
        XCTAssertEqual(projection.presence(of: "A", source: .evening), .unknown)
        XCTAssertEqual(projection.presence(of: "B", source: .morning), .unknown)
        XCTAssertEqual(projection.presence(of: "B", source: .evening), .observed)
        XCTAssertEqual(projection.presence(of: "C", source: .morning), .unknown)
        XCTAssertEqual(projection.presence(of: "D", source: .morning), .unknown)
    }

    private func snapshot(date: String = "2026-09-26", program: String = "A",
                          morning: [String] = ["A", "B"], evening: [String] = ["C", "D"],
                          completed: Bool = false) throws -> DayComposerSnapshot {
        try DayComposerSnapshot(date: date, activeProgramID: program,
            morning: DayComposerPlan(source: .morning, session: "AM",
                schemes: Dictionary(uniqueKeysWithValues: morning.map { ($0, "3x10") }), order: morning),
            evening: DayComposerPlan(source: .evening, session: "PM",
                schemes: Dictionary(uniqueKeysWithValues: evening.map { ($0, "3x10") }), order: evening),
            morningCompleted: completed, eveningCompleted: false)
    }

    private func withStore(_ body: (DayComposerStore) throws -> Void) rethrows {
        let suite = "DayComposerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(DayComposerStore(defaults: defaults))
    }

    private func names(_ units: [DayComposerUnit]) -> [String] { units.flatMap { $0.items.map(\.name) } }

    func testInitialMerge() throws {
        let s = try snapshot()
        XCTAssertEqual(names(s.initialUnits), ["A", "B", "C", "D"])
        XCTAssertEqual(s.initialIDs.map(\.source), [.morning, .morning, .evening, .evening])
    }

    func testDuplicateNameIsSourceScopedEvenWithSameUUID() throws {
        let uuid = UUID().uuidString
        let a = DayComposerItemID(source: .morning, name: "Bench Press", exerciseID: uuid)
        let b = DayComposerItemID(source: .evening, name: "Bench Press", exerciseID: uuid)
        XCTAssertNotEqual(a, b)
        let s = try snapshot(morning: ["Bench Press"], evening: ["Bench Press"])
        XCTAssertEqual(s.initialIDs.count, 2)
        XCTAssertEqual(Set(s.initialIDs).count, 2)
    }

    func testIdentityFallbackIsTaggedAndExact() {
        XCTAssertNotEqual(DayComposerItemID(source: .morning, name: "A", exerciseID: nil),
                          DayComposerItemID(source: .morning, name: "a", exerciseID: nil))
        let uuid = UUID().uuidString
        XCTAssertEqual(DayComposerItemID(source: .morning, name: "A", exerciseID: uuid.lowercased()),
                       DayComposerItemID(source: .morning, name: "Renamed", exerciseID: uuid))
    }

    func testLocalReorderDoesNotMutateSource() throws {
        let s = try snapshot()
        let moved = DayComposerSnapshot.moving(s.initialUnits, from: IndexSet(integer: 2), to: 1)
        XCTAssertEqual(names(moved), ["A", "C", "B", "D"])
        XCTAssertEqual(names(s.morning.units), ["A", "B"])
        XCTAssertEqual(names(s.evening.units), ["C", "D"])
        try withStore { store in
            try store.save(moved, for: s)
            guard case .restored(let restored) = try store.load(s) else { return XCTFail("Not restored") }
            XCTAssertEqual(restored, explicitAssignments(moved))
        }
    }

    private func explicitAssignments(_ units: [DayComposerUnit]) -> [DayComposerUnit] {
        units.map { unit in
            .init(items: unit.items.map { item in
                var value = item; value.assignedSourceOverride = item.assignedSource; return value
            }, group: unit.group, rest: unit.rest)
        }
    }

    func testRestoreWithRecreatedStore() throws {
        let s = try snapshot()
        try withStore { store in
            let moved = DayComposerSnapshot.moving(s.initialUnits, from: IndexSet(integer: 2), to: 1)
            try store.save(moved, for: s)
            let recreated = DayComposerStore(defaults: store.defaults)
            guard case .restored(let restored) = try recreated.load(s) else { return XCTFail("Not restored") }
            XCTAssertEqual(restored, explicitAssignments(moved))
        }
    }

    func testDateIsolation() throws {
        try withStore { store in
            try store.save(snapshot().initialUnits, for: snapshot())
            guard case .initial = try store.load(snapshot(date: "2026-09-27")) else { return XCTFail("Cross-date order") }
        }
    }

    func testActiveProgramIsolationAndReturn() throws {
        try withStore { store in
            let s = try snapshot()
            let moved = DayComposerSnapshot.moving(s.initialUnits, from: IndexSet(integer: 2), to: 1)
            try store.save(moved, for: s)
            guard case .initial = try store.load(snapshot(program: "B")) else { return XCTFail("Cross-program order") }
            guard case .restored(let restored) = try store.load(s) else { return XCTFail("Lost A") }
            XCTAssertEqual(restored, explicitAssignments(moved))
        }
    }

    func testFingerprintMismatchPreservesSavedBytes() throws {
        try withStore { store in
            let s = try snapshot()
            try store.save(s.initialUnits.reversed(), for: s)
            let before = store.defaults.dictionaryRepresentation()
            let changed = try snapshot(morning: ["A", "B", "X"])
            guard case .incompatible = try store.load(changed) else { return XCTFail("Stale order accepted") }
            XCTAssertEqual(names(changed.initialUnits), ["A", "B", "X", "C", "D"])
            XCTAssertTrue(NSDictionary(dictionary: before).isEqual(to: store.defaults.dictionaryRepresentation()))
        }
    }

    func testResetOnlyTouchesComposer() throws {
        try withStore { store in
            store.defaults.set("keep", forKey: "session_recovery")
            let s = try snapshot()
            try store.save(s.initialUnits.reversed(), for: s)
            try store.reset(s)
            guard case .restored(let restored) = try store.load(s) else { return XCTFail("Missing reset") }
            XCTAssertEqual(restored, explicitAssignments(s.initialUnits))
            XCTAssertEqual(store.defaults.string(forKey: "session_recovery"), "keep")
        }
    }

    func testSupersetAtomicReorderAndValidation() throws {
        let morning = try DayComposerPlan(source: .morning, session: "AM",
            schemes: ["A": "3x10", "B": "3x10", "X": "3x10"], order: ["A", "X", "B"],
            pairs: [.init(group: "SS1", a: "A", b: "B", rest: 60)])
        let s = try DayComposerSnapshot(date: "2026-09-26", activeProgramID: "A", morning: morning,
            evening: snapshot().evening, morningCompleted: false, eveningCompleted: false)
        XCTAssertEqual(names(s.initialUnits), ["A", "B", "X", "C", "D"])
        let moved = DayComposerSnapshot.moving(s.initialUnits, from: IndexSet(integer: 0), to: 2)
        XCTAssertEqual(names(moved), ["X", "A", "B", "C", "D"])
        XCTAssertNotNil(s.units(for: moved.flatMap { $0.items.map(\.id) }))
        var split = s.initialIDs
        split.swapAt(1, 2)
        XCTAssertNil(s.units(for: split))
    }

    func testBrokenSupersetFailsClosed() {
        XCTAssertThrowsError(try DayComposerPlan(source: .morning, session: "AM",
            schemes: ["A": "3x10"], order: ["A"],
            pairs: [.init(group: "SS1", a: "A", b: "B", rest: nil)]))
    }

    func testAccessibleMoveMatchesDragAndBounds() throws {
        let initial = try snapshot().initialUnits
        let up = DayComposerSnapshot.moving(initial, from: IndexSet(integer: 2), to: 1)
        let down = DayComposerSnapshot.moving(initial, from: IndexSet(integer: 1), to: 3)
        XCTAssertEqual(up, down)
        XCTAssertEqual(DayComposerSnapshot.moving(initial, from: IndexSet(integer: 0), to: -1), initial)
        XCTAssertEqual(DayComposerSnapshot.moving(initial, from: IndexSet(integer: 3), to: 5), initial)
    }

    func testIrrelevantEntry() throws {
        XCTAssertFalse(try snapshot(evening: []).isRelevant(hasSavedOrder: false))
        XCTAssertFalse(try snapshot(morning: []).isRelevant(hasSavedOrder: true))
        XCTAssertTrue(try snapshot(completed: true).isRelevant(hasSavedOrder: false))
        XCTAssertTrue(try snapshot(completed: true).isRelevant(hasSavedOrder: true))
        XCTAssertTrue(try snapshot().isRelevant(hasSavedOrder: false))
        XCTAssertFalse(try snapshot(program: "").isRelevant(hasSavedOrder: false))
    }

    func testInheritedPMRequiresAssignedContent() {
        let schemes = ["A": "3x10", "B": "3x10"]
        XCTAssertTrue(DayComposerPlan.eveningSchemes(schemes, explicitlyPlanned: false, pushedToEvening: []).isEmpty)
        XCTAssertEqual(DayComposerPlan.eveningSchemes(schemes, explicitlyPlanned: false, pushedToEvening: ["B"]), ["B": "3x10"])
        XCTAssertEqual(DayComposerPlan.eveningSchemes(schemes, explicitlyPlanned: true, pushedToEvening: []), schemes)
    }

    func testReadAndEligibilityNeverPersist() throws {
        try withStore { store in
            let s = try snapshot()
            let before = store.defaults.dictionaryRepresentation()
            _ = s.isRelevant(hasSavedOrder: store.hasSavedOrder(date: s.date, program: s.activeProgramID))
            guard case .initial = try store.load(s) else { return XCTFail("Unexpected saved state") }
            XCTAssertTrue(NSDictionary(dictionary: before).isEqual(to: store.defaults.dictionaryRepresentation()))
        }
    }

    func testFingerprintDeterministicAndConfigurationSensitive() throws {
        let a = try DayComposerPlan(source: .morning, session: "AM", schemes: ["B": "3x10", "A": "3x10"], order: ["A", "B"])
        let b = try DayComposerPlan(source: .morning, session: "AM", schemes: ["A": "3x10", "B": "3x10"], order: ["A", "B"])
        let base = try snapshot()
        func fingerprint(_ plan: DayComposerPlan) throws -> String {
            try DayComposerSnapshot(date: base.date, activeProgramID: base.activeProgramID, morning: plan,
                evening: base.evening, morningCompleted: false, eveningCompleted: false).fingerprint
        }
        XCTAssertEqual(try fingerprint(a), try fingerprint(b))
        let changed = try DayComposerPlan(source: .morning, session: "AM", schemes: ["A": "4x10", "B": "3x10"], order: ["A", "B"])
        XCTAssertNotEqual(try fingerprint(a), try fingerprint(changed))
        XCTAssertEqual(try base.fingerprint, try snapshot(completed: true).fingerprint)
    }

    func testInvalidOrderRejectedWithoutOverwriting() throws {
        try withStore { store in
            let s = try snapshot()
            XCTAssertNil(s.units(for: Array(s.initialIDs.dropFirst())))
            XCTAssertNil(s.units(for: [s.initialIDs[0], s.initialIDs[0], s.initialIDs[2], s.initialIDs[3]]))
            XCTAssertThrowsError(try store.save([s.initialUnits[0]], for: s))
            XCTAssertFalse(store.hasSavedOrder(date: s.date, program: s.activeProgramID))
        }
    }

    func testClearIsScoped() throws {
        try withStore { store in
            let a = try snapshot(), b = try snapshot(program: "B")
            try store.reset(a)
            try store.reset(b)
            store.clear(date: a.date, program: a.activeProgramID)
            XCTAssertFalse(store.hasSavedOrder(date: a.date, program: a.activeProgramID))
            XCTAssertTrue(store.hasSavedOrder(date: b.date, program: b.activeProgramID))
        }
    }

    func testUnknownVersionAndCorruptPayloadStayIncompatible() throws {
        try withStore { store in
            let s = try snapshot()
            try store.reset(s)
            let key = try XCTUnwrap(store.defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("day_composer_order.") })
            let future = DayComposerState(version: 99, date: s.date, activeProgramID: s.activeProgramID,
                                          sourceFingerprint: try s.fingerprint, orderedItemIDs: s.initialIDs)
            store.defaults.set(try JSONEncoder().encode(future), forKey: key)
            guard case .incompatible = try store.load(s) else { return XCTFail("Unknown version accepted") }
            store.defaults.set(Data("broken".utf8), forKey: key)
            guard case .incompatible = try store.load(s) else { return XCTFail("Corruption accepted") }
            XCTAssertEqual(store.defaults.data(forKey: key), Data("broken".utf8))
        }
    }

    // MARK: - Mise de côté (lot V1, commit 1a)

    @MainActor private final class PendingCard: DayComposerCardParticipant {
        let instance = UUID()
        let gate = ExerciseEditorMutationGate()
        var hasUnpersistedEdits = true
        func prepareForSource() throws -> DayComposerPreparedCard {
            .init(verify: { true }, flush: { .init(verify: { true }) })
        }
    }

    private func setAsideSnapshot() throws -> DayComposerSnapshot {
        try DayComposerSnapshot(date: "2026-11-16", activeProgramID: "P",
            morning: .init(source: .morning, session: "AM", schemes: ["A": "3x8", "B": "3x8", "C": "3x5"],
                           order: ["A", "B", "C"], pairs: [.init(group: "SS", a: "A", b: "B", rest: 90)]),
            evening: .init(source: .evening, session: "PM", schemes: ["E": "3x8"], order: ["E"]),
            morningCompleted: false, eveningCompleted: false)
    }

    func testRequiredItemsFiltersWholeSetAsideUnitAndLeavesFingerprintUntouched() throws {
        let s = try setAsideSnapshot()
        let before = try s.fingerprint
        let superset = s.morning.units[0].id
        XCTAssertEqual(s.requiredItems(.morning, setAside: []).map(\.name), ["A", "B", "C"])
        XCTAssertEqual(s.requiredItems(.morning, setAside: [superset]).map(\.name), ["C"], "Le superset part en entier")
        XCTAssertEqual(s.requiredItems(.evening, setAside: [superset]).map(\.name), ["E"])
        XCTAssertEqual(try s.fingerprint, before, "Le plan (donc l'identité de finalisation) reste figé")
    }

    /// Règle commune préparation + exécution : refus seulement si journée vide ET rien de logué.
    func testLastUnitRuleRefusesOnlyWhenNothingLogged() throws {
        let s = try setAsideSnapshot()
        let superset = s.morning.units[0].id, c = s.morning.units[1].id, e = s.evening.units[0].id
        XCTAssertFalse(s.setAsideEmptiesUnloggedDay(e, setAside: [superset], anyLogged: false), "C reste")
        XCTAssertTrue(s.setAsideEmptiesUnloggedDay(e, setAside: [superset, c], anyLogged: false))
        XCTAssertFalse(s.setAsideEmptiesUnloggedDay(e, setAside: [superset, c], anyLogged: true),
                       "Permis dès qu'une unité de la journée est loguée")
        XCTAssertTrue(s.isWhollySetAside([superset, c, e]), "Commencer désactivé")
        XCTAssertFalse(s.isWhollySetAside([superset, c]))
    }

    func testSetAsideMessagesAreExplicit() {
        typealias P = DayComposerSetAsidePresentation
        XCTAssertEqual(P.message(for: .pendingEdits), "Enregistrement en cours… réessaie dans un instant.")
        XCTAssertEqual(P.message(for: .lastUnitOfDay), "Garde au moins un exercice pour la journée.")
        XCTAssertEqual(P.toggleTitle(isSetAside: false), "Mettre de côté aujourd’hui")
        XCTAssertEqual(P.toggleTitle(isSetAside: true), "Annuler la mise de côté")
    }

    // MARK: Durée estimée

    private func durationSnapshot(morning: [String: String], evening: [String: String] = ["E": "2x8"],
                                  tracking: [String: String] = [:], unilateral: [String: Bool] = [:]) throws -> DayComposerSnapshot {
        DayComposerSnapshot(date: "2026-11-16", activeProgramID: "P",
            morning: try .init(source: .morning, session: "AM", schemes: morning, order: morning.keys.sorted(),
                               tracking: tracking, unilateral: unilateral),
            evening: try .init(source: .evening, session: "PM", schemes: evening, order: evening.keys.sorted()),
            morningCompleted: false, eveningCompleted: false)
    }

    func testDurationSoloExerciseUsesInventoryRestOrDefault() throws {
        var s = try durationSnapshot(morning: ["A": "3x10"])
        let a = s.morning.units[0], e = s.evening.units[0]
        s.restSeconds[a.id] = 90
        XCTAssertEqual(DayComposerDuration.seconds(a, in: s), 3 * (40 + 90), "repos après chaque série, transition comprise")
        XCTAssertEqual(DayComposerDuration.seconds(e, in: s), 2 * (40 + SupersetRest.defaultSeconds), "Repos absent → 120 s")
        XCTAssertEqual(SupersetRest.defaultSeconds, 120)
    }

    func testDurationUnilateralDoublesEffortNotRest() throws {
        var s = try durationSnapshot(morning: ["A": "3x10"], unilateral: ["A": true])
        let a = s.morning.units[0]
        s.restSeconds[a.id] = 90
        XCTAssertEqual(DayComposerDuration.seconds(a, in: s), 3 * (80 + 90))
    }

    func testDurationSetsFollowExecutionRule() throws {
        var s = try durationSnapshot(morning: ["A": "3x10", "M": "3x30s"], tracking: ["M": "mobility"])
        let a = s.morning.units[0], m = s.morning.units[1]
        s.restSeconds[a.id] = 60; s.restSeconds[m.id] = 60
        XCTAssertEqual(DayComposerDuration.seconds(m, in: s), 40 + 60, "Mobilité = 1 série, comme l'exécution")
        s.prescriptions[a.id] = ExercisePrescription(sets: 5, repMin: 6, repMax: 8, note: nil)
        XCTAssertEqual(DayComposerDuration.seconds(a, in: s), 5 * (40 + 60), "Prescription du jour prioritaire")
        XCTAssertEqual(ExerciseCalculator.effectiveSetsCount(scheme: "3x30s", prescription: nil, tracking: "mobility"), 1)
        XCTAssertEqual(ExerciseCalculator.effectiveSetsCount(scheme: "4x8", prescription: nil, tracking: "reps"), 4)
    }

    func testDurationSupersetAndSetAsideTotal() throws {
        let s = try setAsideSnapshot()   // SS A/B 3x8 repos 90 ; C 3x5 ; soir E 3x8 (repos absents)
        let superset = s.morning.units[0]
        XCTAssertEqual(DayComposerDuration.seconds(superset, in: s), 3 * (40 + 40 + 90))
        let all = DayComposerDuration.totalSeconds(s.initialUnits, setAside: [], in: s)
        XCTAssertEqual(all, 510 + 480 + 480 - 120, "sans le repos après la dernière série de la séance")
        let aside = DayComposerDuration.totalSeconds(s.initialUnits, setAside: [superset.id], in: s)
        XCTAssertEqual(aside, 480 + 480 - 120, "Une unité mise de côté sort du total")
        XCTAssertEqual(DayComposerDuration.totalLabel(all), "≈ 25 min")
        XCTAssertEqual(DayComposerDuration.totalLabel(aside), "≈ 15 min")
    }

    func testWhollySetAsideDayHasNoTotalLabel() throws {
        let s = try setAsideSnapshot()
        let all = Set(s.initialUnits.map(\.id))
        XCTAssertNil(DayComposerDuration.totalLabel(s.initialUnits, setAside: all, in: s), "Jamais « ≈ 0 min »")
        XCTAssertEqual(DayComposerDuration.totalLabel(s.initialUnits, setAside: [s.morning.units[0].id], in: s), "≈ 15 min")
    }

    // MARK: Durée réelle

    func testNetDurationMinutesIsTheChronoRule() {
        XCTAssertEqual(ExerciseCalculator.netDurationMinutes(seconds: 0), 1, "Minimum 1 min")
        XCTAssertEqual(ExerciseCalculator.netDurationMinutes(seconds: 60), 1)
        XCTAssertEqual(ExerciseCalculator.netDurationMinutes(seconds: 61), 2, "Arrondi au supérieur")
        let chrono = WorkoutChronoViewModel()
        chrono.elapsedSeconds = 61
        XCTAssertEqual(chrono.netDurationMinutes, 2, "Le chronomètre utilise la même règle")
    }

    func testActualDurationSplitsProportionallyAndSumsToTotal() {
        typealias D = DayComposerActualDuration
        // Première séance finalisée : l'autre a déjà 2× plus d'estimé fait.
        let first = D.minutes(elapsedSeconds: 3600, doneSeconds: 600, other: .open(doneSeconds: 1200))
        XCTAssertEqual(first.minutes, 20); XCTAssertNil(first.warning)
        // Seconde : total − part déjà envoyée.
        let second = D.minutes(elapsedSeconds: 3600, doneSeconds: 1200, other: .finalized(minutes: 20, doneSeconds: 600))
        XCTAssertEqual(second.minutes, 40)
        XCTAssertEqual((first.minutes ?? 0) + (second.minutes ?? 0), 60, "Somme des deux = durée totale")
    }

    func testActualDurationEdgeCases() {
        typealias D = DayComposerActualDuration
        XCTAssertEqual(D.minutes(elapsedSeconds: 3600, doneSeconds: 600, other: .open(doneSeconds: 0)).minutes, 60,
                       "Autre séance mise de côté ou vide : toute la durée")
        XCTAssertEqual(D.minutes(elapsedSeconds: 3600, doneSeconds: 0, other: .open(doneSeconds: 0)).minutes, 60,
                       "Aucun estimé : toute la durée")
        XCTAssertEqual(D.minutes(elapsedSeconds: 3600, doneSeconds: 2400, other: .finalized(minutes: nil, doneSeconds: 1200)).minutes, 40,
                       "Première séance à nil : la seconde reçoit sa part proportionnelle")
        XCTAssertEqual(D.minutes(elapsedSeconds: 300 * 60, doneSeconds: 1, other: .open(doneSeconds: 0)).minutes, 300)
        let tooLong = D.minutes(elapsedSeconds: 300 * 60 + 1, doneSeconds: 1, other: .open(doneSeconds: 0))
        XCTAssertNil(tooLong.minutes); XCTAssertNotNil(tooLong.warning, "> 300 min → nil + avertissement")
        let negative = D.minutes(elapsedSeconds: 3600, doneSeconds: 600, other: .finalized(minutes: 70, doneSeconds: 600))
        XCTAssertNil(negative.minutes); XCTAssertNotNil(negative.warning, "≤ 0 → nil + avertissement")
        XCTAssertNil(D.minutes(elapsedSeconds: 0, doneSeconds: 600, other: .open(doneSeconds: 0)).minutes)
        XCTAssertNil(D.minutes(elapsedSeconds: .nan, doneSeconds: 600, other: .open(doneSeconds: 0)).minutes)
        XCTAssertEqual(D.minutes(elapsedSeconds: 3600, doneSeconds: 600, other: .open(doneSeconds: 1200)).minutes, 20)
    }

    func testDurationRounding() {
        XCTAssertEqual(DayComposerDuration.unitLabel(20), "≈ 1 min", "Minimum 1 min")
        XCTAssertEqual(DayComposerDuration.unitLabel(89), "≈ 1 min")
        XCTAssertEqual(DayComposerDuration.unitLabel(90), "≈ 2 min")
        XCTAssertEqual(DayComposerDuration.totalLabel(2700), "≈ 45 min")
        XCTAssertEqual(DayComposerDuration.totalLabel(3449), "≈ 55 min")
        XCTAssertEqual(DayComposerDuration.totalLabel(3450), "≈ 1 h 00")
        XCTAssertEqual(DayComposerDuration.totalLabel(3900), "≈ 1 h 05")
    }

    func testDurationInputsLeaveFingerprintAndSurviveReassignment() throws {
        let plain = try setAsideSnapshot()
        var s = plain
        let c = s.morning.units[1].id
        s.restSeconds[c] = 75
        s.prescriptions[c] = ExercisePrescription(sets: 4, repMin: 5, repMax: 5, note: nil)
        XCTAssertEqual(try s.fingerprint, try plain.fingerprint, "Maps hors empreinte")
        let moved = try DayComposerSnapshot.transferring(s.initialUnits, id: c, locked: false)
        let assigned = try s.assigning(moved)
        XCTAssertEqual(assigned.restSeconds, s.restSeconds)
        XCTAssertEqual(assigned.prescriptions[c]?.sets, 4)
        // Durées par unité inchangées (le total peut différer du seul repos final : l'ordre change).
        XCTAssertEqual(moved.map { DayComposerDuration.seconds($0, in: assigned) }.reduce(0, +),
                       s.initialUnits.map { DayComposerDuration.seconds($0, in: s) }.reduce(0, +),
                       "Déplacement Matin/Soir : durées inchangées")
    }

    /// Build 3 : les bonus (is_optional) sortent de la durée estimée, affichés « +~X min avec bonus ».
    @MainActor
    func testBonusExcludedFromEstimatedDurationAndLabelled() throws {
        let date = "2026-11-16"
        let program = ["AM": ["A": SafeString("3x10"), "B": SafeString("2x12")], "PM": [String: SafeString]()]
        let order = ["AM": ["A", "B"], "PM": [String]()]
        func dto(_ name: String) -> SeanceData {
            SeanceData(today: name, todayDate: date, alreadyLogged: false,
                schedule: [TrainingDoctrine.dayNames[0]: name], fullProgram: program, weights: [:], week: 1,
                inventoryTypes: [:], inventoryRest: ["A": 60, "B": 60], exerciseOrder: order,
                exerciseMeta: ["B": ProgramExerciseMeta(isOptional: true)])
        }
        let context = DayComposerLoader.Context(active_program_id: "A", current_program_id: "A",
            full_program: program, schedule: dto("AM").schedule, exercise_order: order,
            effective_week: .single(date: date, morning: "AM", evening: "PM"))
        let s = try DayComposerLoader.validate(program: "A", date: date, currentDate: date, weekdayIndex: 0,
            before: context, after: context, morning: dto("AM"), evening: dto("PM"),
            completion: .init(today_date: date, second_session_completed: false)).snapshot
        let units = s.morning.units
        let bonusUnit = try XCTUnwrap(units.first { $0.items.map(\.name) == ["B"] })
        XCTAssertTrue(DayComposerDuration.isBonus(bonusUnit, in: s))
        let total = DayComposerDuration.totalSeconds(units, setAside: [], in: s)
        let bonus = DayComposerDuration.bonusSeconds(units, setAside: [], in: s)
        XCTAssertEqual(total, 3 * (40 + 60) - 60, "A seul : sans repos après la dernière série")
        XCTAssertEqual(bonus, 60 + 2 * (40 + 60) - 60, "transition A → bonus + bonus sans repos final")
        XCTAssertEqual(DayComposerDuration.bonusLabel(bonus), "+~3 min avec bonus")
        XCTAssertNil(DayComposerDuration.bonusLabel(0))
    }

    /// Lot 1 correctif 4 : « soir explicitement planifié » = semaine EFFECTIVE de la date,
    /// jamais le planning brut porté par seance_soir_data.
    @MainActor
    func testEveningExplicitPlanningReadsEffectiveWeekNotRawSchedule() throws {
        let date = "2026-11-16"
        let program = ["AM": ["A": SafeString("3x10")], "PM": ["E": SafeString("3x10"), "F": SafeString("3x10")]]
        let order = ["AM": ["A"], "PM": ["E", "F"]]
        func dto(_ name: String, rawSchedule: [String: String]) -> SeanceData {
            SeanceData(today: name, todayDate: date, alreadyLogged: false,
                schedule: rawSchedule, fullProgram: program, weights: [:], week: 1,
                inventoryTypes: [:], exerciseOrder: order)
        }
        func eveningNames(effectiveEvening: String?, rawSchedule: [String: String]) throws -> [String] {
            let context = DayComposerLoader.Context(active_program_id: "A", current_program_id: "A",
                full_program: program, schedule: ["Lun": "AM"], exercise_order: order,
                effective_week: .single(date: date, morning: "AM", evening: effectiveEvening))
            return try DayComposerLoader.validate(program: "A", date: date, currentDate: date, weekdayIndex: 0,
                before: context, after: context,
                morning: dto("AM", rawSchedule: rawSchedule), evening: dto("PM", rawSchedule: rawSchedule),
                completion: .init(today_date: date, second_session_completed: false))
                .snapshot.evening.units.flatMap(\.items).map(\.name).sorted()
        }
        // Planning brut dit « soir planifié », mais le soir effectif est vide → seuls les exos poussés (aucun).
        XCTAssertEqual(try eveningNames(effectiveEvening: nil, rawSchedule: ["Lun": "PM"]), [])
        // Planning brut muet, soir effectif « PM » (changement daté) → toute la séance du soir.
        XCTAssertEqual(try eveningNames(effectiveEvening: "PM", rawSchedule: [:]), ["E", "F"])
    }

    @MainActor
    func testValidateWithoutEffectiveWeekFailsLoudly() {
        let date = "2026-11-16"
        let program = ["AM": ["A": SafeString("3x10")], "PM": ["E": SafeString("3x10")]]
        let order = ["AM": ["A"], "PM": ["E"]]
        let dto = { (name: String) in SeanceData(today: name, todayDate: date, alreadyLogged: false,
            schedule: ["Lun": name], fullProgram: program, weights: [:], week: 1,
            inventoryTypes: [:], exerciseOrder: order) }
        let context = DayComposerLoader.Context(active_program_id: "A", current_program_id: "A",
            full_program: program, schedule: ["Lun": "AM"], exercise_order: order)
        XCTAssertThrowsError(try DayComposerLoader.validate(program: "A", date: date, currentDate: date, weekdayIndex: 0,
            before: context, after: context, morning: dto("AM"), evening: dto("PM"),
            completion: .init(today_date: date, second_session_completed: false)))
    }

    @MainActor
    func testValidateFillsDurationInputsPerOccurrenceFromOriginSession() throws {
        let date = "2026-11-16"
        let program = ["AM": ["A": SafeString("3x10")], "PM": ["A": SafeString("3x10")]]
        let order = ["AM": ["A"], "PM": ["A"]]
        func dto(_ name: String, rest: Int, sets: Int) -> SeanceData {
            SeanceData(today: name, todayDate: date, alreadyLogged: false,
                schedule: [TrainingDoctrine.dayNames[0]: name], fullProgram: program, weights: [:], week: 1,
                inventoryTypes: [:], inventoryRest: ["A": rest], exerciseOrder: order,
                prescriptions: ["A": ExercisePrescription(sets: sets, repMin: 8, repMax: 10, note: nil)])
        }
        let context = DayComposerLoader.Context(active_program_id: "A", current_program_id: "A",
            full_program: program, schedule: dto("AM", rest: 0, sets: 1).schedule, exercise_order: order,
            effective_week: .single(date: date, morning: "AM", evening: "PM"))
        let s = try DayComposerLoader.validate(program: "A", date: date, currentDate: date, weekdayIndex: 0,
            before: context, after: context, morning: dto("AM", rest: 60, sets: 3), evening: dto("PM", rest: 150, sets: 2),
            completion: .init(today_date: date, second_session_completed: false)).snapshot
        let am = s.morning.units[0].items[0].id, pm = s.evening.units[0].items[0].id
        XCTAssertNotEqual(am, pm)
        XCTAssertEqual(s.restSeconds[am], 60)
        XCTAssertEqual(s.restSeconds[pm], 150, "Chaque occurrence garde le repos de sa séance d'origine")
        XCTAssertEqual(s.prescriptions[am]?.sets, 3)
        XCTAssertEqual(s.prescriptions[pm]?.sets, 2)
    }

    func testStoreV3SetAsideRoundTripSurvivesReorderAndRejectsOtherPlan() throws {
        let suite = "dc-setaside-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DayComposerStore(defaults: defaults)
        let s = try setAsideSnapshot()
        let fp = try s.fingerprint
        let c = s.morning.units[1].id
        XCTAssertEqual(try store.loadSetAside(date: s.date, program: s.activeProgramID, fingerprint: fp), [])
        // Sans état préalable : création v3, l'ordre reste chargeable.
        try store.saveSetAside([c], date: s.date, program: s.activeProgramID, fingerprint: fp, orderedIDs: s.initialIDs)
        XCTAssertEqual(try store.loadSetAside(date: s.date, program: s.activeProgramID, fingerprint: fp), [c])
        guard case .restored(let units) = try store.load(s) else { return XCTFail("v3 sans affectations refusé") }
        XCTAssertEqual(units, s.initialUnits)
        // Réordonner (préparation) ne perd pas la mise de côté.
        let moved = DayComposerSnapshot.moving(s.initialUnits, from: IndexSet(integer: 2), to: 0)
        try store.save(moved, for: s)
        XCTAssertEqual(try store.loadSetAside(date: s.date, program: s.activeProgramID, fingerprint: fp), [c])
        // Autre plan : échec fort, jamais « aucune mise de côté ».
        XCTAssertThrowsError(try store.loadSetAside(date: s.date, program: s.activeProgramID, fingerprint: "other"))
    }

    func testSaveOnOtherPlanStateThrowsWithoutOverwriting() throws {
        try withStore { store in
            let s = try setAsideSnapshot()
            try store.saveSetAside([s.morning.units[1].id], date: s.date, program: s.activeProgramID,
                                   fingerprint: "other-plan", orderedIDs: s.initialIDs)
            let before = store.defaults.dictionaryRepresentation() as NSDictionary
            XCTAssertThrowsError(try store.save(s.initialUnits, for: s)) {
                guard case DayComposerError.contextChanged = $0 else { return XCTFail("Attendu contextChanged, reçu \($0)") }
            }
            XCTAssertEqual(store.defaults.dictionaryRepresentation() as NSDictionary, before,
                           "Les mises de côté ne sont jamais effacées en silence")
        }
    }

    func testResetClearsSetAsideOnCompatibleState() throws {
        try withStore { store in
            let s = try setAsideSnapshot(), fp = try s.fingerprint
            try store.save(DayComposerSnapshot.moving(s.initialUnits, from: IndexSet(integer: 2), to: 0), for: s)
            try store.saveSetAside([s.morning.units[1].id], date: s.date, program: s.activeProgramID,
                                   fingerprint: fp, orderedIDs: s.initialIDs)
            try store.reset(s)
            XCTAssertEqual(try store.loadSetAside(date: s.date, program: s.activeProgramID, fingerprint: fp), [])
            guard case .restored(let units) = try store.load(s) else { return XCTFail("Reset manquant") }
            XCTAssertEqual(units.flatMap { $0.items.map(\.id) }, s.initialIDs)
        }
    }

    func testResetReplacesIncompatibleState() throws {
        try withStore { store in
            let s = try setAsideSnapshot()
            try store.saveSetAside([s.morning.units[1].id], date: s.date, program: s.activeProgramID,
                                   fingerprint: "other-plan", orderedIDs: s.initialIDs)
            guard case .incompatible = try store.load(s) else { return XCTFail("État d'un autre plan accepté") }
            try store.reset(s)
            guard case .restored = try store.load(s) else { return XCTFail("État incompatible non remplacé") }
            XCTAssertEqual(try store.loadSetAside(date: s.date, program: s.activeProgramID, fingerprint: try s.fingerprint), [])
        }
    }

    func testStartedAtWrittenAtLaunchKeptBySavesClearedByReset() throws {
        try withStore { store in
            let s = try setAsideSnapshot(), fp = try s.fingerprint
            func startedAt() throws -> Date? { try store.loadStartedAt(date: s.date, program: s.activeProgramID, fingerprint: fp) }
            XCTAssertThrowsError(try store.markStarted(Date(), for: s), "Exige l'état écrit par save")
            try store.save(s.initialUnits, for: s)
            XCTAssertNil(try startedAt())
            let first = Date(timeIntervalSinceReferenceDate: 800_000_000.7)
            try store.markStarted(first, for: s)
            XCTAssertEqual(try startedAt(), Date(timeIntervalSinceReferenceDate: 800_000_000))
            // Relancement avant verrouillage : réécrit.
            try store.markStarted(first.addingTimeInterval(120), for: s)
            let launched = try XCTUnwrap(try startedAt())
            XCTAssertEqual(launched, Date(timeIntervalSinceReferenceDate: 800_000_120))
            try store.save(DayComposerSnapshot.moving(s.initialUnits, from: IndexSet(integer: 2), to: 0), for: s)
            XCTAssertEqual(try startedAt(), launched, "save conserve startedAt")
            try store.saveSetAside([s.morning.units[1].id], date: s.date, program: s.activeProgramID,
                                   fingerprint: fp, orderedIDs: s.initialIDs)
            XCTAssertEqual(try startedAt(), launched, "saveSetAside conserve startedAt")
            try store.reset(s)
            XCTAssertNil(try startedAt(), "reset efface startedAt")
        }
    }

    func testRecordLaunchFailureNeverBlocksAndLeavesStartedAtAbsent() throws {
        try withStore { store in
            let s = try setAsideSnapshot()
            // Aucun état écrit : markStarted échoue ; le lancement, lui, ne lève pas.
            XCTAssertFalse(store.recordLaunch(Date(), for: s))
            XCTAssertNil(try store.loadStartedAt(date: s.date, program: s.activeProgramID, fingerprint: try s.fingerprint))
            try store.save(s.initialUnits, for: s)
            XCTAssertTrue(store.recordLaunch(Date(), for: s))
            XCTAssertNotNil(try store.loadStartedAt(date: s.date, program: s.activeProgramID, fingerprint: try s.fingerprint))
        }
    }

    func testStartedAtOnOtherPlanStateFailsLoud() throws {
        try withStore { store in
            let s = try setAsideSnapshot()
            try store.saveSetAside([], date: s.date, program: s.activeProgramID,
                                   fingerprint: "other-plan", orderedIDs: s.initialIDs)
            XCTAssertThrowsError(try store.loadStartedAt(date: s.date, program: s.activeProgramID, fingerprint: try s.fingerprint))
            XCTAssertThrowsError(try store.markStarted(Date(), for: s))
        }
    }

    func testSetAsideAloneDoesNotKeepCompletedDayRelevant() throws {
        try withStore { store in
            let s = try setAsideSnapshot()
            let done = DayComposerSnapshot(date: s.date, activeProgramID: s.activeProgramID, morning: s.morning,
                evening: s.evening, morningCompleted: true, eveningCompleted: true)
            try store.saveSetAside([s.morning.units[1].id], date: s.date, program: s.activeProgramID,
                                   fingerprint: try done.fingerprint, orderedIDs: s.initialIDs)
            XCTAssertFalse(store.hasSavedOrder(date: s.date, program: s.activeProgramID))
            XCTAssertFalse(done.isRelevant(hasSavedOrder: store.hasSavedOrder(date: s.date, program: s.activeProgramID)))
            // Écrit ensuite par save (lancement) : ordre sauvegardé, mise de côté conservée.
            try store.save(done.initialUnits, for: done)
            XCTAssertTrue(done.isRelevant(hasSavedOrder: store.hasSavedOrder(date: s.date, program: s.activeProgramID)))
            XCTAssertEqual(try store.loadSetAside(date: s.date, program: s.activeProgramID, fingerprint: try done.fingerprint),
                           [s.morning.units[1].id])
        }
    }

    /// État de mises de côté d'un autre plan : « la journée a changé », jamais « Réessaie ».
    @MainActor
    func testSetAsideOnOtherPlanStateReportsDayChanged() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B"], evening: ["E"]))
            let c = try coordinator(input)
            let store = DayComposerStore()
            store.clear(date: date, program: input.context.activeProgramID)
            try store.saveSetAside([], date: date, program: input.context.activeProgramID,
                                   fingerprint: "other-plan", orderedIDs: input.snapshot.initialIDs)
            XCTAssertThrowsError(try c.setAsideUnit(input.snapshot.morning.units[0].id, discardingDrafts: false)) {
                XCTAssertEqual($0 as? DayComposerExecutionCoordinator.SetAsideRefusal, .locked)
            }
            XCTAssertEqual(DayComposerSetAsidePresentation.message(for: .locked),
                           "La journée a changé. Tes données sont conservées.")
        }
    }

    @MainActor
    func testSetAsideRefusesLoggedUnitAndPendingEdits() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B"], evening: ["E"]))
            let c = try coordinator(input)
            let barrier = try c.makeStabilizationBarrier()
            let a = input.snapshot.morning.units[0].id, b = input.snapshot.morning.units[1].id
            XCTAssertEqual(c.submit(candidate: executionLog("A"), for: a), .accepted)
            XCTAssertEqual(c.setAsideCheck(a), .refused(.logged))
            let card = PendingCard()
            XCTAssertTrue(barrier.register(card, identity: try XCTUnwrap(c.executionIdentity(for: b))))
            XCTAssertEqual(c.setAsideCheck(b), .refused(.pendingEdits))
            XCTAssertThrowsError(try c.setAsideUnit(b, discardingDrafts: true)) {
                XCTAssertEqual($0 as? DayComposerExecutionCoordinator.SetAsideRefusal, .pendingEdits)
            }
            card.hasUnpersistedEdits = false
            XCTAssertEqual(c.setAsideCheck(b), .allowed)
            XCTAssertFalse(c.isSetAside(b))
        }
    }

    @MainActor
    func testSetAsideWithDraftNeedsConfirmationAndClearsOnlyThatExerciseDraft() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B"], evening: ["E"]))
            let c = try coordinator(input)
            let a = input.snapshot.morning.units[0].id
            let token = try c.authorization(for: .morning)
            for name in ["A", "B"] {
                let card = ExerciseViewModel(name: name, scheme: "1x5", weightData: nil, sessionDate: date, draftAuthorization: token)
                card.initializeSets()
                card.sets[0].weight = "80"
                XCTAssertEqual(card.saveDraft(), .accepted)
            }
            func presence(_ name: String) -> ExerciseDraftPersistence.Presence {
                ExerciseDraftPersistence(date: date, sessionType: "morning", exerciseName: name).presence()
            }
            XCTAssertEqual(c.setAsideCheck(a), .requiresDraftDiscard)
            XCTAssertThrowsError(try c.setAsideUnit(a, discardingDrafts: false)) {
                XCTAssertEqual($0 as? DayComposerExecutionCoordinator.SetAsideRefusal, .draftRequiresConfirmation)
            }
            XCTAssertEqual(presence("A"), .presentDecodable, "Refus = rien d'effacé")
            try c.setAsideUnit(a, discardingDrafts: true)
            XCTAssertTrue(c.isSetAside(a))
            XCTAssertEqual(presence("A"), .absent, "Invariant : aucun brouillon pour l'unité mise de côté")
            XCTAssertEqual(presence("B"), .presentDecodable, "Les brouillons des autres exercices sont intacts")
            XCTAssertFalse(c.isLocked)
        }
    }

    @MainActor
    func testSetAsideMidExecutionOffersFinishAndLeavesBarrierExpectations() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B"], evening: ["E"]))
            let c = try coordinator(input)
            let a = input.snapshot.morning.units[0].id, b = input.snapshot.morning.units[1].id
            XCTAssertEqual(c.submit(candidate: executionLog("B"), for: b), .accepted)
            XCTAssertFalse(c.canOfferFinish(.morning), "A n'est pas encore fait")
            let identityA = try XCTUnwrap(c.executionIdentity(for: a))
            XCTAssertTrue(c.expectedMutableParticipantIDs(for: .morning).contains(identityA))
            try c.setAsideUnit(a, discardingDrafts: false)
            XCTAssertEqual(c.presentation(for: a)?.rendering, .setAside)
            XCTAssertNil(c.presentation(for: a)?.authorization)
            XCTAssertFalse(c.expectedMutableParticipantIDs(for: .morning).contains(identityA),
                           "La barrière n'attend plus de carte pour l'unité mise de côté")
            XCTAssertEqual(c.requiredItems(.morning).map(\.name), ["B"])
            XCTAssertTrue(c.canOfferFinish(.morning), "La fin est proposée dès que le reste est logué")
            XCTAssertEqual(c.executableCount, 2, "B + E")
        }
    }

    @MainActor
    func testLastUnitOfDayRefusedWithoutAnyLogAndCancelRestores() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A"], evening: ["E"]))
            let c = try coordinator(input)
            let a = input.snapshot.morning.units[0].id, e = input.snapshot.evening.units[0].id
            try c.setAsideUnit(a, discardingDrafts: false)
            XCTAssertEqual(c.setAsideCheck(e), .refused(.lastUnitOfDay), "Garde au moins un exercice pour la journée")
            try c.cancelSetAside(a)
            XCTAssertFalse(c.isSetAside(a))
            XCTAssertEqual(try DayComposerStore().loadSetAside(date: date, program: input.context.activeProgramID,
                                                                fingerprint: input.planningFingerprint), [])
            XCTAssertEqual(c.presentation(for: a)?.rendering, .mutable)
        }
    }

    @MainActor
    func testWholeSourceSetAsideWithLoggedDayIsSetAsideStateNotDayCompleted() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B"], evening: ["E"]))
            let c = try coordinator(input)
            let finish = try c.makeFinishCoordinator()
            let a = input.snapshot.morning.units[0].id, b = input.snapshot.morning.units[1].id
            let e = input.snapshot.evening.units[0].id
            XCTAssertEqual(c.submit(candidate: executionLog("B"), for: b), .accepted)
            try c.setAsideUnit(a, discardingDrafts: false)
            try c.setAsideUnit(e, discardingDrafts: false) // permis : B est logué
            XCTAssertEqual(finish.productState(.evening), .setAside)
            XCTAssertEqual(finish.productState(.morning), .ready, "Le matin reste à terminer (RPE + Terminer)")
            XCTAssertFalse(finish.dayCompleted, "Pas de journée terminée automatique")
            XCTAssertFalse(c.canOfferFinish(.evening))
        }
    }

    @MainActor
    func testIncoherentSetAsideWithDraftAtReopenFailsIncompatible() throws {
        try withExecution { date in
            let input = try executionInput(executionBundle(date, morning: ["A", "B"], evening: ["E"]))
            let c = try coordinator(input)
            let a = input.snapshot.morning.units[0].id
            let card = ExerciseViewModel(name: "A", scheme: "1x5", weightData: nil, sessionDate: date,
                                         draftAuthorization: try c.authorization(for: .morning))
            card.initializeSets()
            card.sets[0].weight = "80"
            XCTAssertEqual(card.saveDraft(), .accepted)
            // Contourne la garde : seule une corruption peut produire cet état.
            try DayComposerStore().saveSetAside([a], date: date, program: input.context.activeProgramID,
                fingerprint: input.planningFingerprint, orderedIDs: input.snapshot.initialIDs)
            XCTAssertThrowsError(try coordinator(input)) {
                guard case .some(.incompatible) = $0 as? DayComposerExecutionCoordinator.Failure else {
                    return XCTFail("Attendu Failure.incompatible, reçu \($0)")
                }
            }
        }
    }
}
