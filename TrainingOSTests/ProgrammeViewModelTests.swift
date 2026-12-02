import XCTest
@testable import TrainingOS

@MainActor
final class ProgrammeViewModelTests: XCTestCase {

    func test_applyJSON_hydratesAllDicts() {
        let vm = ProgrammeViewModel()
        let json: [String: Any] = [
            "full_program": ["Push A": ["Bench": "3x8"]],
            "schedule": ["Lun": "Push A"],
            "inventory": ["Bench", "Squat"],
            "inventory_schemes": ["Bench": "3x8"],
            "inventory_muscle_groups": ["Bench": "Pectoraux"],
            "inventory_patterns": ["Bench": "Push"],
            "inventory_1rm": ["Bench": 100.0],
            "exercise_order": ["Push A": ["Bench"]],
            // session_order encore envoyé par le backend mais ignoré depuis D5
            // (orderedSeances dérive du schedule, pas de miroir apiSessionOrder).
            "session_order": ["Push A", "Legs"],
            "programs": [["id": "p1", "name": "Prog A"]],
            "current_program_id": "p1",
            "active_program_id": "p1",
            "all_sessions": ["Push A", "Legs"],
        ]

        vm.applyJSON(json)

        XCTAssertEqual(vm.fullProgram["Push A"]?["Bench"], "3x8")
        XCTAssertEqual(vm.schedule["Lun"], "Push A")
        XCTAssertEqual(vm.inventory, ["Bench", "Squat"])
        XCTAssertEqual(vm.inventorySchemes["Bench"], "3x8")
        XCTAssertEqual(vm.inventoryMuscleGroups["Bench"], "Pectoraux")
        XCTAssertEqual(vm.inventoryPatterns["Bench"], "Push")
        XCTAssertEqual(vm.inventoryOneRM["Bench"], 100.0)
        XCTAssertEqual(vm.exerciseOrder["Push A"], ["Bench"])
        XCTAssertEqual(vm.programs.first?.id, "p1")
        XCTAssertEqual(vm.selectedProgramId, "p1")
        XCTAssertEqual(vm.loadedProgramId, "p1")
        XCTAssertEqual(vm.activeProgramId, "p1")
        XCTAssertEqual(vm.allSessions, ["Push A", "Legs"])
    }

    func test_applyJSON_missingKeys_appliesDefaults() {
        let vm = ProgrammeViewModel()
        vm.applyJSON([:])

        XCTAssertTrue(vm.fullProgram.isEmpty)
        XCTAssertTrue(vm.schedule.isEmpty)
        XCTAssertTrue(vm.inventory.isEmpty)
        XCTAssertTrue(vm.programs.isEmpty)
        XCTAssertEqual(vm.selectedProgramId, "")
        XCTAssertEqual(vm.activeProgramId, "")
    }

    /// Contrat : le user peut avoir sélectionné un onglet programme avant que le
    /// serveur ne réponde. Comme le sélecteur UI, la fixture marque ce choix
    /// explicite. Les identités chargée et active suivent toujours le serveur.
    func test_applyJSON_preservesSelectedProgramWhenNotEmpty() {
        let vm = ProgrammeViewModel()
        vm.selectedProgramId = "user-pick"
        vm.userDidSelect = true

        vm.applyJSON([
            "current_program_id": "p1",
            "active_program_id": "active-program",
        ])

        XCTAssertEqual(vm.selectedProgramId, "user-pick")
        XCTAssertTrue(vm.userDidSelect)
        XCTAssertEqual(vm.loadedProgramId, "p1")
        XCTAssertEqual(vm.activeProgramId, "active-program")
    }

    func test_applyJSON_separatesLoadedSelectedAndActivePrograms() {
        let vm = ProgrammeViewModel()
        vm.selectedProgramId = "program-b"
        vm.userDidSelect = true

        vm.applyJSON([
            "programs": [
                ["id": "program-a", "name": "A"],
                ["id": "program-b", "name": "B"],
            ],
            "current_program_id": "program-b",
            "active_program_id": "program-a",
            "full_program": ["B Session": ["Curl": "3x10"]],
        ])

        XCTAssertEqual(vm.selectedProgramId, "program-b")
        XCTAssertEqual(vm.loadedProgramId, "program-b")
        XCTAssertEqual(vm.activeProgramId, "program-a")
        XCTAssertEqual(vm.orderedSeances, ["B Session"])
    }

    // MARK: - Doctrine dérivée : orderedSeances (D5, planning = source unique)

    /// Contrat D5 : les séances s'ordonnent selon l'apparition dans schedule
    /// (Lun → Dim). Deux occurrences de la même séance = ancrée au 1er jour.
    func test_orderedSeances_derivesFromSchedule() {
        let vm = ProgrammeViewModel()
        vm.fullProgram = ["Push A": [:], "Pull B": [:], "Legs": [:]]
        vm.schedule = ["Lun": "Push A", "Mar": "Legs", "Jeu": "Push A", "Sam": "Pull B"]
        // Push A ancré Lun (1re occurrence), Legs Mar, Pull B Sam.
        XCTAssertEqual(vm.orderedSeances, ["Push A", "Legs", "Pull B"])
    }

    /// Les séances non planifiées sont ajoutées après, triées alpha —
    /// ordre déterministe sans donner l'illusion d'un choix implicite.
    func test_orderedSeances_appendsUnscheduledAlpha() {
        let vm = ProgrammeViewModel()
        vm.fullProgram = ["Push A": [:], "Custom Yoga": [:], "Legs": [:]]
        vm.schedule = ["Lun": "Push A"]
        XCTAssertEqual(vm.orderedSeances, ["Push A", "Custom Yoga", "Legs"])
    }

    /// Robustesse : Repos et références à des séances absentes de fullProgram
    /// (schedule qui pointe une séance supprimée) sont ignorées, pas d'erreur.
    func test_orderedSeances_ignoresReposAndMissingSessions() {
        let vm = ProgrammeViewModel()
        vm.fullProgram = ["Push A": [:]]
        vm.schedule = ["Lun": "Repos", "Mar": "Push A", "Mer": "Legs"]  // Legs absent
        XCTAssertEqual(vm.orderedSeances, ["Push A"])
    }

    /// Fallback sans schedule : tri alpha pur, aucun choix canonique injecté.
    /// C'est le nouveau contrat vs Lot 2 (canonique + custom alpha) —
    /// sans planning il n'y a plus de source pour privilégier "Push A avant Legs".
    func test_orderedSeances_noScheduleFallsBackToAlpha() {
        let vm = ProgrammeViewModel()
        vm.fullProgram = ["Push A": [:], "Aardvark": [:], "Legs": [:]]
        XCTAssertEqual(vm.orderedSeances, ["Aardvark", "Legs", "Push A"])
    }

    func test_orderedSeances_nonActiveSelectionIgnoresActivePlanning() {
        let vm = ProgrammeViewModel()
        vm.selectedProgramId = "program-b"
        vm.activeProgramId = "program-a"
        vm.fullProgram = ["B Two": [:], "B One": [:]]
        vm.schedule = ["Lun": "Session A"]

        XCTAssertEqual(vm.orderedSeances, ["B One", "B Two"])
    }

    /// Réactivité : createSeance ajoute une clé à fullProgram — sans schedule,
    /// elle apparaît en fin (alpha) sans casser l'existant.
    func test_orderedSeances_reactsToFullProgramMutation() {
        let vm = ProgrammeViewModel()
        vm.fullProgram = ["Push A": [:], "Legs": [:]]
        vm.schedule = ["Lun": "Push A", "Mar": "Legs"]
        XCTAssertEqual(vm.orderedSeances, ["Push A", "Legs"])

        vm.fullProgram["Zzz Test"] = [:]
        XCTAssertEqual(vm.orderedSeances, ["Push A", "Legs", "Zzz Test"])
    }

    /// Ordre chronologique complet : AM avant PM à l'intérieur d'un jour,
    /// jours dans l'ordre Lun→Dim. Locked In 2027 shape (double séance).
    /// Sans ça, les PM tombaient dans "unscheduled" et sortaient alpha en fin.
    func test_orderedSeances_interleavesMorningEvening() {
        let vm = ProgrammeViewModel()
        vm.fullProgram = [
            "Lundi AM — Jambes": [:], "Lundi PM — Haut": [:],
            "Mardi AM — Épaules": [:], "Mardi PM — Puissance": [:],
        ]
        vm.schedule = ["Lun": "Lundi AM — Jambes", "Mar": "Mardi AM — Épaules"]
        vm.eveningSchedule = ["Lun": "Lundi PM — Haut", "Mar": "Mardi PM — Puissance"]
        XCTAssertEqual(vm.orderedSeances, [
            "Lundi AM — Jambes", "Lundi PM — Haut",
            "Mardi AM — Épaules", "Mardi PM — Puissance",
        ])
    }



    // MARK: - Lot 0 point 1 : échec serveur ⇒ retour à l'état d'avant + message

    private func vmWithWriter(fail: Bool, calls: Counter = Counter()) -> ProgrammeViewModel {
        let writer = ProgrammeWriter(
            programme: { body in calls.programme += 1; calls.bodies.append(body); if fail { throw APIError.serverError(500, "boom") } },
            morning: { _, _ in calls.morning += 1; if fail { throw APIError.serverError(500, "boom") } },
            evening: { _, _ in calls.evening += 1; if fail { throw APIError.serverError(500, "boom") } }
        )
        // Lecture du volume après édition : échec immédiat, jamais de réseau réel.
        let vm = ProgrammeViewModel(transport: { _ in throw URLError(.cannotFindHost) }, writer: writer)
        vm.applyJSON(["current_program_id": "p1", "active_program_id": "p1"])
        return vm
    }

    final class Counter { var programme = 0; var morning = 0; var evening = 0; var bodies: [[String: Any]] = [] }

    func test_createSeance_failure_showsNothingAndExplains() async {
        let vm = vmWithWriter(fail: true)
        let ok = await vm.createSeance(name: "Push A")
        XCTAssertFalse(ok)
        XCTAssertNil(vm.fullProgram["Push A"])
        XCTAssertNotNil(vm.mutationError)
    }

    func test_createSeance_success_addsSeance() async {
        let vm = vmWithWriter(fail: false)
        let ok = await vm.createSeance(name: "Push A")
        XCTAssertTrue(ok)
        XCTAssertEqual(vm.fullProgram["Push A"], [:])
        XCTAssertNil(vm.mutationError)
    }

    func test_deleteSeance_failure_keepsSeanceAndSchedule() async {
        let vm = vmWithWriter(fail: true)
        vm.fullProgram = ["Push A": ["Bench": "4x8"]]
        vm.schedule = ["Lun": "Push A"]
        await vm.deleteSeance(name: "Push A")
        XCTAssertEqual(vm.fullProgram["Push A"], ["Bench": "4x8"])
        XCTAssertEqual(vm.schedule["Lun"], "Push A")
        XCTAssertNotNil(vm.mutationError)
    }

    func test_deleteExercise_failure_restoresAtOriginalPosition() async {
        let vm = vmWithWriter(fail: true)
        // État après le retrait optimiste de la vue (Row retiré de la position 1).
        vm.fullProgram = ["Push A": ["Bench": "4x8", "Fly": "3x12"]]
        vm.exerciseOrder = ["Push A": ["Bench", "Fly"]]
        await vm.deleteExercise(seance: "Push A", exercise: "Row", scheme: "3x10", orderIndex: 1)
        XCTAssertEqual(vm.fullProgram["Push A"]?["Row"], "3x10")
        XCTAssertEqual(vm.exerciseOrder["Push A"], ["Bench", "Row", "Fly"])
        XCTAssertNotNil(vm.mutationError)
    }

    func test_deleteExercise_success_staysRemoved() async {
        let vm = vmWithWriter(fail: false)
        vm.fullProgram = ["Push A": ["Bench": "4x8"]]
        vm.exerciseOrder = ["Push A": ["Bench"]]
        await vm.deleteExercise(seance: "Push A", exercise: "Row", scheme: "3x10", orderIndex: 1)
        XCTAssertNil(vm.fullProgram["Push A"]?["Row"])
        XCTAssertNil(vm.mutationError)
    }

    func test_reorder_failure_restoresPreviousOrder() async {
        let vm = vmWithWriter(fail: true)
        vm.fullProgram = ["Push A": ["Bench": "4x8", "Fly": "3x12"]]
        vm.exerciseOrder = ["Push A": ["Fly", "Bench"]]  // déjà appliqué par la carte
        await vm.reorderExercises(seance: "Push A", order: ["Fly", "Bench"], previous: ["Bench", "Fly"])
        XCTAssertEqual(vm.exerciseOrder["Push A"], ["Bench", "Fly"])
        XCTAssertNotNil(vm.mutationError)
    }

    func test_reorder_incompleteOrder_restoresAndExplainsWithoutPosting() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        vm.fullProgram = ["Push A": ["Bench": "4x8", "Fly": "3x12", "Dips": "3x10"]]
        vm.exerciseOrder = ["Push A": ["Fly", "Bench"]]
        await vm.reorderExercises(seance: "Push A", order: ["Fly", "Bench"], previous: ["Bench", "Fly"])
        XCTAssertEqual(vm.exerciseOrder["Push A"], ["Bench", "Fly"])
        XCTAssertEqual(calls.programme, 0)
        XCTAssertNotNil(vm.mutationError)
    }

    // MARK: - Incident 2026-12-01 : un créneau modifie TOUTES les semaines → confirmation d'abord

    func test_slotAssignment_writesNothingBeforeConfirmation() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        vm.schedule = ["Mar": "Pull A"]
        vm.requestAssignment(day: "Mar", evening: false, seance: "Push A")
        XCTAssertEqual(vm.pendingAssignment?.message,
                       "Chaque mardi matin : « Push A ». Ce changement modifie ton planning de toutes les semaines.")
        XCTAssertEqual(ProgrammeViewModel.PendingAssignment.title, "S'applique à toutes les semaines")
        XCTAssertEqual(calls.morning, 0, "aucune écriture avant confirmation")
        vm.cancelAssignment()
        XCTAssertNil(vm.pendingAssignment)
        XCTAssertEqual(vm.schedule["Mar"], "Pull A")
        XCTAssertEqual(calls.morning, 0)
    }

    func test_slotAssignment_confirmedWritesOnce_evenIfAlertDismissedFirst() async throws {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        vm.requestAssignment(day: "Jeu", evening: true, seance: nil)
        XCTAssertEqual(vm.pendingAssignment?.message,
                       "Chaque jeudi soir : repos. Ce changement modifie ton planning de toutes les semaines.")
        let pending = try XCTUnwrap(vm.pendingAssignment)
        vm.cancelAssignment()   // l'alerte se ferme avant que la tâche d'écriture ne s'exécute
        await vm.confirmAssignment(pending)
        XCTAssertEqual(calls.evening, 1)
        XCTAssertEqual(calls.morning, 0)
    }

    func test_assignMorning_failure_restoresSlot() async {
        let vm = vmWithWriter(fail: true)
        vm.schedule = ["Lun": "Push A"]
        await vm.assignMorning(day: "Lun", seance: "Pull A")
        XCTAssertEqual(vm.schedule["Lun"], "Push A")
        XCTAssertNotNil(vm.mutationError)
    }

    func test_assignEvening_clearFailure_restoresSlot() async {
        let vm = vmWithWriter(fail: true)
        vm.eveningSchedule = ["Mar": "Core"]
        await vm.assignEvening(day: "Mar", seance: nil)
        XCTAssertEqual(vm.eveningSchedule["Mar"], "Core")
        XCTAssertNotNil(vm.mutationError)
    }

    func test_assignEvening_success_persistsNewValue() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        await vm.assignEvening(day: "Mar", seance: "Core")
        XCTAssertEqual(vm.eveningSchedule["Mar"], "Core")
        XCTAssertEqual(calls.evening, 1)
        XCTAssertNil(vm.mutationError)
    }

    // MARK: - Lot 0 point 2 : renommage = une seule requête rename + new_scheme

    func test_editExercise_rename_sendsSingleAtomicRequest() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        vm.fullProgram = ["Push A": ["Bench": "4x8"], "Push B": ["Bench": "3x10"]]
        vm.exerciseOrder = ["Push A": ["Bench"], "Push B": ["Bench"]]
        await vm.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench Press", scheme: "5x5")
        XCTAssertEqual(calls.programme, 1)
        XCTAssertEqual(calls.bodies.first?["action"] as? String, "rename")
        XCTAssertEqual(calls.bodies.first?["new_scheme"] as? String, "5x5")
        XCTAssertEqual(vm.fullProgram["Push A"], ["Bench Press": "5x5"])
        XCTAssertEqual(vm.fullProgram["Push B"], ["Bench Press": "3x10"])
        XCTAssertEqual(vm.exerciseOrder["Push B"], ["Bench Press"])
    }

    func test_editExercise_renameFailure_keepsOldName() async {
        let vm = vmWithWriter(fail: true)
        vm.fullProgram = ["Push A": ["Bench": "4x8"]]
        await vm.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench Press", scheme: "5x5")
        XCTAssertEqual(vm.fullProgram["Push A"], ["Bench": "4x8"])
        XCTAssertNotNil(vm.mutationError)
    }


    // MARK: - Lot 0 point 4 : supprimer une séance vide aussi le soir

    func test_deleteSeance_clearsMorningAndEveningSlots() async {
        let vm = vmWithWriter(fail: false)
        vm.fullProgram = ["Core": ["Plank": "3x30s"], "Push A": ["Bench": "4x8"]]
        vm.schedule = ["Lun": "Push A", "Mar": "Core"]
        vm.eveningSchedule = ["Mer": "Core", "Jeu": "Push A"]
        await vm.deleteSeance(name: "Core")
        XCTAssertNil(vm.fullProgram["Core"])
        XCTAssertNil(vm.schedule["Mar"])
        XCTAssertNil(vm.eveningSchedule["Mer"])
        XCTAssertEqual(vm.schedule["Lun"], "Push A")
        XCTAssertEqual(vm.eveningSchedule["Jeu"], "Push A")
    }

    // MARK: - Lot 1 : tous les écrans voient la même séance pour une date modifiée

    /// Lundi 30 nov. 2026 : planning hebdo « A », changement daté → « B » (matin).
    /// Soir planifié « Core » pour que l'aperçu double séance existe.
    private func effectiveProgrammeJSON() -> [String: Any] {
        func slot(_ session: String?, _ planned: String?) -> [String: Any] {
            ["session": session.map { $0 as Any } ?? NSNull(),
             "planned": planned.map { $0 as Any } ?? NSNull(),
             "modified": session != planned]
        }
        return [
            "active_program_id": "p1", "current_program_id": "p1",
            "schedule": ["Lun": "A", "Mar": "A"],
            "full_program": ["A": ["Squat": "3x5"], "B": ["Bench": "3x5"], "Core": ["Plank": "3x30s"]],
            "exercise_order": ["A": ["Squat"], "B": ["Bench"], "Core": ["Plank"]],
            "effective_week": ["start": "2026-11-30", "end": "2026-12-13", "days": [
                ["date": "2026-11-30", "day": "Lun", "morning": slot("B", "A"), "evening": slot("Core", "Core")],
                ["date": "2026-12-01", "day": "Mar", "morning": slot("A", "A"), "evening": slot(nil, nil)],
            ]],
        ]
    }

    func test_modifiedDate_sameSessionOnEveryScreen() async throws {
        let json = effectiveProgrammeJSON()
        let bytes = try JSONSerialization.data(withJSONObject: json)
        let monday = try XCTUnwrap(DateFormatter.isoDate.date(from: "2026-11-30"))

        // Programme (Aujourd'hui + Semaine)
        let vm = ProgrammeViewModel()
        vm.applyJSON(json)
        XCTAssertEqual(vm.plannedMorning(on: monday), "B")
        XCTAssertEqual(vm.weekSlot(day: "Lun", evening: false), "B")
        XCTAssertEqual(vm.plannedEvening(on: monday), "Core")

        // Dashboard
        let programme = try JSONDecoder().decode(DashboardPlan.Programme.self, from: bytes)
        let plan = DashboardPlan(programme: programme, eveningSchedule: [:])
        XCTAssertEqual(plan.morning(on: monday), "B")
        XCTAssertTrue(plan.isModified(on: monday))
        XCTAssertEqual(plan.evening(on: monday), "Core")

        // Double séance (DayComposer)
        let preview = try XCTUnwrap(DayComposerLoader.preparationPreview(programme: bytes, evening: [:], date: monday))
        XCTAssertEqual(preview.morning.session, "B")

        // « Demain » vu depuis dimanche (Séance terminée + bandeau dashboard)
        XCTAssertEqual(TomorrowPlan.resolve(todayDate: "2026-11-29", plan: plan)?.kind,
                       .session(name: "B", exerciseCount: 1))

        // Séance : le chargeur prend la séance effective du serveur, sans sélecteur.
        let api = APIService()
        let result = try await api.fetchCurrentPlannedSeance(date: monday) { request in
            let body: Data
            if request.url!.path == "/api/programme_data" {
                body = bytes
            } else {
                XCTAssertFalse(request.url!.absoluteString.contains("session_name="))
                body = try JSONEncoder().encode(SeanceData(
                    today: "B", todayDate: "2026-11-30", alreadyLogged: false,
                    schedule: ["Lun": "A"], fullProgram: ["B": ["Bench": SafeString("3x5")]],
                    weights: [:], week: 1, inventoryTypes: [:], exerciseOrder: ["B": ["Bench"]]))
            }
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        XCTAssertEqual(result.data.today, plan.morning(on: monday))
    }

    func test_unmodifiedDate_effectiveEqualsWeeklyPlan() throws {
        let json = effectiveProgrammeJSON()
        let tuesday = try XCTUnwrap(DateFormatter.isoDate.date(from: "2026-12-01"))
        let vm = ProgrammeViewModel()
        vm.applyJSON(json)
        XCTAssertEqual(vm.plannedMorning(on: tuesday), "A")
        XCTAssertNil(vm.plannedEvening(on: tuesday))
        let programme = try JSONDecoder().decode(DashboardPlan.Programme.self,
                                                 from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(DashboardPlan(programme: programme, eveningSchedule: [:]).isModified(on: tuesday))
    }

    func test_nonActiveProgramme_hasNoEffectiveWeek() {
        var json = effectiveProgrammeJSON()
        json["current_program_id"] = "p2"
        json["effective_week"] = NSNull()
        let vm = ProgrammeViewModel()
        vm.applyJSON(json)
        XCTAssertNil(vm.effectiveWeek)
    }

    // MARK: - Lot 1 correctif 3 : créneau d'aujourd'hui déjà entamé

    func test_sessionPicker_writesDatedChangeOnScreenSlot() {
        let morning = APIService.todaySessionChange(date: "2026-11-30", evening: false, session: "Libre 2")
        XCTAssertEqual(morning["action"] as? String, "set")
        XCTAssertEqual(morning["scope"] as? String, "week")
        XCTAssertEqual(morning["date"] as? String, "2026-11-30")
        XCTAssertEqual(morning["slot"] as? String, "morning")
        XCTAssertEqual(morning["session"] as? String, "Libre 2")
        XCTAssertEqual(APIService.todaySessionChange(date: "2026-11-30", evening: true, session: "Core")["slot"] as? String,
                       "evening")
    }

    func test_sessionPicker_showsServerRefusalMessage() {
        let refusal = "La séance du matin d'aujourd'hui a déjà des séries enregistrées : elle ne peut plus être changée."
        XCTAssertEqual(APIError.userMessage(for: APIError.serverError(409, refusal)), refusal)
        XCTAssertEqual(APIError.userMessage(for: URLError(.timedOut)), "Erreur réseau — réessaie")
    }

    // MARK: - Lot 2 : renommer une séance

    func test_renameSeance_sendsRenameAndWarnsOtherScreens() async {
        let calls = Counter()
        var warned = 0
        let writer = ProgrammeWriter(
            programme: { body in calls.programme += 1; calls.bodies.append(body) },
            morning: { _, _ in }, evening: { _, _ in },
            planningChanged: { warned += 1 })
        let vm = ProgrammeViewModel(writer: writer)
        vm.applyJSON(["current_program_id": "p1", "active_program_id": "p1"])
        vm.fullProgram = ["Lundi Push A": ["Bench": "4x8"]]

        let ok = await vm.renameSeance(old: "Lundi Push A", new: "  Push A ")

        XCTAssertTrue(ok)
        XCTAssertEqual(calls.programme, 1)
        XCTAssertEqual(calls.bodies.first?["action"] as? String, "rename_seance")
        XCTAssertEqual(calls.bodies.first?["jour"] as? String, "Lundi Push A")
        XCTAssertEqual(calls.bodies.first?["new_name"] as? String, "Push A")
        XCTAssertEqual(warned, 1)
        XCTAssertNil(vm.mutationError)
    }

    func test_renameSeance_refusedByServer_changesNothingAndExplains() async {
        let writer = ProgrammeWriter(
            programme: { _ in throw APIError.serverError(409, "« Jeudi Push B » existe déjà dans ce programme : choisis un autre nom.") },
            morning: { _, _ in }, evening: { _, _ in })
        let vm = ProgrammeViewModel(writer: writer)
        vm.applyJSON(["current_program_id": "p1", "active_program_id": "p1"])
        vm.fullProgram = ["Lundi Push A": ["Bench": "4x8"]]

        let ok = await vm.renameSeance(old: "Lundi Push A", new: "Push B")

        XCTAssertFalse(ok)
        XCTAssertEqual(vm.fullProgram["Lundi Push A"], ["Bench": "4x8"])
        XCTAssertTrue(vm.mutationError?.contains("existe déjà") == true)
    }

    func test_renameSeance_emptyOrSameName_sendsNothing() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        let empty = await vm.renameSeance(old: "Core", new: "   ")
        let same = await vm.renameSeance(old: "Core", new: "Core")
        XCTAssertFalse(empty)
        XCTAssertFalse(same)
        XCTAssertEqual(calls.programme, 0)
    }

    // MARK: - Lot 3 : volume hebdomadaire = source unique serveur (/api/weekly_volume)

    nonisolated static let weeklyVolumeJSON = """
    {"week_start": "2026-11-30", "week_end": "2026-12-06",
     "muscles": [
       {"muscle": "Pectoraux", "planned": 4, "done": 3, "mev": 8, "mav": 16, "mrv": 22, "tracked": true, "status": "below"},
       {"muscle": "Dos", "planned": 12, "done": 6, "mev": 10, "mav": 18, "mrv": 25, "tracked": true, "status": "within"},
       {"muscle": "Triceps", "planned": 2.5, "done": 1.5, "mev": 6, "mav": 14, "mrv": 18, "tracked": true, "status": "below"},
       {"muscle": "Quadriceps", "planned": 20, "done": 0, "mev": 8, "mav": 16, "mrv": 22, "tracked": true, "status": "above"},
       {"muscle": "Mollets", "planned": 0, "done": 0, "mev": 8, "mav": 16, "mrv": 20, "tracked": true, "status": "below"},
       {"muscle": "Cou", "planned": 0, "done": 0, "mev": 4, "mav": 10, "mrv": 14, "tracked": false, "status": null},
       {"muscle": "Hors repère", "planned": 3, "done": 0, "mev": null, "mav": null, "mrv": null, "tracked": true, "status": null}],
     "unreadable": [{"date": "2026-12-01", "slot": "morning", "session": "Push A",
                     "exercise": "Dips", "scheme": "1xmax"}],
     "unmapped": []}
    """

    private func volumeTransport(status: Int = 200) -> (URLRequest) async throws -> (Data, URLResponse) {
        { request in
            XCTAssertEqual(request.url?.path, "/api/weekly_volume")
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            let body = status == 200 ? Data(Self.weeklyVolumeJSON.utf8) : Data(#"{"error": "volume_unavailable"}"#.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func test_weeklyVolume_badgeUsesServerStatus_zeroMuscleIncluded() async {
        let vm = ProgrammeViewModel(transport: volumeTransport())
        await vm.loadWeeklyVolume()
        XCTAssertNil(vm.weeklyVolumeError)
        // 3 muscles « below » côté serveur, dont Mollets à 0 série : le badge les compte tous.
        XCTAssertEqual(vm.volumeAlerts.count, 3)
        XCTAssertTrue(vm.volumeAlerts.contains("Mollets — 0/8 séries min."))
        XCTAssertTrue(vm.volumeAlerts.contains("Triceps — 2,5/6 séries min."))
        XCTAssertEqual(vm.weeklyVolume?.aboveMAV.map(\.muscle), ["Quadriceps"])
        XCTAssertEqual(vm.weeklyVolume?.unreadable.first?.exercise, "Dips")
    }

    func test_weeklyVolume_failureIsExplicit_neverLocal() async {
        let vm = ProgrammeViewModel(transport: volumeTransport(status: 503))
        await vm.loadWeeklyVolume()
        XCTAssertNil(vm.weeklyVolume)
        XCTAssertTrue(vm.weeklyVolumeError?.contains("volume_unavailable") == true)
        XCTAssertTrue(vm.volumeAlerts.isEmpty)
    }

    func test_programmeAndStats_showSameFigureForSameMuscle() async throws {
        let vm = ProgrammeViewModel(transport: volumeTransport())
        await vm.loadWeeklyVolume()
        // Stats lit la même source par la même fonction.
        let stats = try await WeeklyVolume.load(transport: volumeTransport())
        XCTAssertEqual(vm.weeklyVolume, stats)
        let programme = try XCTUnwrap(vm.weeklyVolume?.volume(for: "Triceps"))
        let statsRow = try XCTUnwrap(stats.volume(for: "Triceps"))
        XCTAssertEqual(StatsMuscleWorkloadRow.thisWeekLabel(statsRow), "Cette semaine : 1,5 faites · 2,5 prévues")
        XCTAssertEqual(programme.planned, statsRow.planned)
        XCTAssertEqual(programme.done, statsRow.done)
    }

    func test_weeklyVolumeFormat_halfSets() {
        XCTAssertEqual(WeeklyVolume.format(4), "4")
        XCTAssertEqual(WeeklyVolume.format(2.5), "2,5")
        XCTAssertEqual(WeeklyVolume.format(0), "0")
    }

    // MARK: - Lot 3 correctif : le volume suit les éditions de Structure

    final class VolumeServer {
        var reads = 0
        var fail = false
        func transport(_ request: URLRequest) async throws -> (Data, URLResponse) {
            // Seules les lectures du volume comptent (la relecture du programme après
            // chaque édition passe aussi par ce transport).
            if request.url?.path == "/api/weekly_volume" { reads += 1 }
            let status = fail ? 503 : 200
            let body = fail ? Data(#"{"error": "volume_unavailable"}"#.utf8) : Data(ProgrammeViewModelTests.weeklyVolumeJSON.utf8)
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func vmWithVolume(_ server: VolumeServer, writeFails: Bool = false) -> ProgrammeViewModel {
        let writer = ProgrammeWriter(
            programme: { _ in if writeFails { throw APIError.serverError(500, "boom") } },
            morning: { _, _ in if writeFails { throw APIError.serverError(500, "boom") } },
            evening: { _, _ in })
        let vm = ProgrammeViewModel(transport: server.transport, writer: writer)
        vm.applyJSON(["current_program_id": "p1", "active_program_id": "p1"])
        vm.fullProgram = ["Push A": ["Bench": "4x8"]]
        vm.exerciseOrder = ["Push A": ["Bench"]]
        return vm
    }

    func test_successfulStructureEdits_reloadWeeklyVolume() async {
        let server = VolumeServer()
        let vm = vmWithVolume(server)
        await vm.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench", scheme: "5x5")
        XCTAssertEqual(server.reads, 1)
        XCTAssertNotNil(vm.weeklyVolume)
        await vm.addExercises(seance: "Push A", exercises: [("Fly", "3x12")])
        await vm.reorderExercises(seance: "Push A", order: ["Fly", "Bench"], previous: ["Bench", "Fly"])
        await vm.deleteExercise(seance: "Push A", exercise: "Fly", scheme: "3x12", orderIndex: 0)
        await vm.createSeance(name: "Core")
        await vm.deleteSeance(name: "Core")
        await vm.assignMorning(day: "Lun", seance: "Push A")
        XCTAssertEqual(server.reads, 7, "une relecture par édition réussie")
    }

    func test_failedEdit_doesNotReloadVolume() async {
        let server = VolumeServer()
        let vm = vmWithVolume(server, writeFails: true)
        await vm.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench", scheme: "5x5")
        await vm.assignMorning(day: "Lun", seance: "Push A")
        XCTAssertEqual(server.reads, 0)
    }

    func test_reloadFailureAfterEdit_showsUnavailableNotOldFigure() async {
        let server = VolumeServer()
        let vm = vmWithVolume(server)
        await vm.loadWeeklyVolume()
        XCTAssertNotNil(vm.weeklyVolume)
        server.fail = true
        await vm.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench", scheme: "5x5")
        XCTAssertNil(vm.weeklyVolume, "jamais l'ancien chiffre après un rechargement raté")
        XCTAssertNotNil(vm.weeklyVolumeError)
        XCTAssertTrue(vm.volumeAlerts.isEmpty)
    }

    func test_nonActiveProgramme_editDoesNotReadVolume() async {
        let server = VolumeServer()
        let vm = vmWithVolume(server)
        vm.applyJSON(["current_program_id": "p2", "active_program_id": "p1"])
        vm.fullProgram = ["Push A": ["Bench": "4x8"]]
        await vm.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench", scheme: "5x5")
        XCTAssertEqual(server.reads, 0)
    }

    // MARK: - Bug prod 2026-12-01 : l'écran relit le serveur après chaque modification de Structure

    final class StructureServer {
        var program: [String: [String: String]]
        var programmeReads = 0
        var failProgramme = false
        init(_ program: [String: [String: String]]) { self.program = program }
        func transport(_ request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            var status = 200
            var body = Data("{}".utf8)
            switch url.path {
            case "/api/programme_data":
                programmeReads += 1
                if failProgramme { status = 503; break }
                body = try JSONSerialization.data(withJSONObject: [
                    "active_program_id": "p1", "current_program_id": "p1",
                    "full_program": program, "schedule": [String: String](),
                    "exercise_order": program.mapValues { $0.keys.sorted() }])
            case "/api/evening_schedule": break
            default: status = 503
            }
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func vmOnStructureServer(_ server: StructureServer,
                                     write: @escaping ([String: Any]) throws -> Void) -> ProgrammeViewModel {
        let writer = ProgrammeWriter(programme: { try write($0) }, morning: { _, _ in }, evening: { _, _ in })
        let cache = CacheService(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let vm = ProgrammeViewModel(transport: server.transport, cache: cache, writer: writer)
        vm.applyJSON(["current_program_id": "p1", "active_program_id": "p1"])
        return vm
    }

    /// Séquence prod : l'écran montre « Cable Lateral Raise » que le serveur n'a plus.
    /// Retrait → 404 → message « affichage périmé — rechargé » et l'écran = serveur (plus de fantôme).
    func test_removeStaleExercise_404_reloadsServerTruth_noGhost() async {
        let server = StructureServer(["Push A": ["Bench Press": "3x5-8", "Dumbbell Lateral Raise": "3x8-12"]])
        let vm = vmOnStructureServer(server) { _ in
            throw APIError.serverError(404, "Exercice introuvable dans la séance")
        }
        vm.fullProgram = ["Push A": ["Bench Press": "3x5-8", "Dumbbell Lateral Raise": "3x8-12"]]
        vm.exerciseOrder = ["Push A": ["Bench Press", "Dumbbell Lateral Raise"]]  // retrait optimiste déjà fait
        await vm.deleteExercise(seance: "Push A", exercise: "Cable Lateral Raise", scheme: "3x12-15", orderIndex: 1)
        XCTAssertEqual(server.programmeReads, 1, "relecture serveur après l'échec")
        XCTAssertEqual(vm.fullProgram["Push A"], server.program["Push A"])
        XCTAssertNil(vm.fullProgram["Push A"]?["Cable Lateral Raise"], "jamais de fantôme réinséré")
        XCTAssertEqual(vm.mutationError, "« Cable Lateral Raise » n'a pas pu être retiré : affichage périmé — rechargé.")
    }

    /// Succès : l'écran prend l'état serveur, pas un rattrapage local.
    func test_successfulAdd_reloadsServerTruth() async {
        let server = StructureServer(["Push A": ["Bench Press": "3x5-8"]])
        let vm = vmOnStructureServer(server) { body in
            // Le serveur contient déjà un exercice ajouté ailleurs (écran Séance).
            server.program["Push A"]?[body["exercise"] as! String] = body["scheme"] as? String
            server.program["Push A"]?["Weighted Crunch"] = "2x10-15"
        }
        vm.fullProgram = ["Push A": ["Bench Press": "3x5-8"]]
        vm.exerciseOrder = ["Push A": ["Bench Press"]]
        await vm.addExercises(seance: "Push A", exercises: [("Dumbbell Lateral Raise", "3x8-12")])
        XCTAssertEqual(server.programmeReads, 1)
        XCTAssertEqual(vm.fullProgram["Push A"], server.program["Push A"])
        XCTAssertNil(vm.mutationError)
    }

    /// Rechargement raté : signalé, jamais avalé ; l'écran garde le dernier état connu.
    func test_failedProgrammeReload_isSignalled_notSwallowed() async {
        let server = StructureServer(["Push A": ["Bench": "3x5"]])
        let vm = vmOnStructureServer(server) { _ in }
        await vm.loadData()
        XCTAssertNil(vm.loadError)
        XCTAssertEqual(vm.fullProgram["Push A"], ["Bench": "3x5"])
        server.failProgramme = true
        await vm.refreshActiveProgramme()
        XCTAssertNotNil(vm.loadError)
        XCTAssertEqual(vm.fullProgram["Push A"], ["Bench": "3x5"], "dernier état connu conservé")
        server.failProgramme = false
        await vm.refreshActiveProgramme()
        XCTAssertNil(vm.loadError, "effacé au chargement réussi suivant")
    }

    /// Chip toolbar : « Erreur réseau » seulement pour une coupure ; un refus serveur = « Non enregistré ».
    func test_saveErrorLabel_networkOnlyForRealConnectionLoss() async {
        let refused = vmWithWriter(fail: true)   // APIError.serverError(500)
        await refused.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench", scheme: "5x5")
        XCTAssertTrue(refused.lastSaveError)
        XCTAssertEqual(refused.saveErrorLabel, "Non enregistré")

        let writer = ProgrammeWriter(programme: { _ in throw URLError(.notConnectedToInternet) },
                                     morning: { _, _ in }, evening: { _, _ in })
        let offline = ProgrammeViewModel(transport: { _ in throw URLError(.cannotFindHost) }, writer: writer)
        offline.applyJSON(["current_program_id": "p1", "active_program_id": "p1"])
        await offline.editExercise(seance: "Push A", oldName: "Bench", newName: "Bench", scheme: "5x5")
        XCTAssertEqual(offline.saveErrorLabel, "Erreur réseau")
        await offline.addExercises(seance: "Push A", exercises: [("Fly", "3x12")])
        XCTAssertEqual(offline.saveErrorLabel, "Erreur réseau")
        offline.lastSaveError = false
        XCTAssertFalse(offline.lastSaveErrorIsNetwork, "remis à zéro avec le témoin")
    }

    // MARK: - Bug prod 2026-12-01 : « Annuler » impossible une fois l'envoi parti

    func test_undoBeforeSend_restoresInPlace_withoutRequest() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        vm.fullProgram = ["Push A": ["Bench": "4x8", "Fly": "3x12", "Dips": "3x10"]]
        vm.exerciseOrder = ["Push A": ["Bench", "Fly", "Dips"]]
        vm.deleteWithUndo(seance: "Push A", exercise: "Fly")
        XCTAssertEqual(vm.exerciseOrder["Push A"], ["Bench", "Dips"])
        XCTAssertEqual(vm.pendingDelete?.name, "Fly")
        vm.undoPendingDelete()
        XCTAssertNil(vm.pendingDelete)
        XCTAssertEqual(vm.exerciseOrder["Push A"], ["Bench", "Fly", "Dips"])
        XCTAssertEqual(vm.fullProgram["Push A"]?["Fly"], "3x12")
        XCTAssertNil(vm.commitPendingDelete(), "plus rien en attente")
        XCTAssertEqual(calls.programme, 0, "aucune requête")
    }

    func test_onceSent_bannerGone_andUndoHasNoEffect() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        vm.fullProgram = ["Push A": ["Bench": "4x8", "Fly": "3x12"]]
        vm.exerciseOrder = ["Push A": ["Bench", "Fly"]]
        vm.deleteWithUndo(seance: "Push A", exercise: "Fly")
        let send = vm.commitPendingDelete()
        XCTAssertNotNil(send)
        XCTAssertNil(vm.pendingDelete, "bannière retirée AVANT l'envoi")
        vm.undoPendingDelete()  // trop tard : sans effet
        XCTAssertNil(vm.fullProgram["Push A"]?["Fly"])
        await send?.value
        XCTAssertEqual(calls.bodies.map { $0["action"] as? String }, ["remove"])
        XCTAssertNil(vm.fullProgram["Push A"]?["Fly"])
    }

    func test_newDelete_sendsPreviousPendingOne() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        vm.fullProgram = ["Push A": ["Bench": "4x8", "Fly": "3x12"]]
        vm.exerciseOrder = ["Push A": ["Bench", "Fly"]]
        vm.deleteWithUndo(seance: "Push A", exercise: "Fly")
        vm.deleteWithUndo(seance: "Push A", exercise: "Bench")
        XCTAssertEqual(vm.pendingDelete?.name, "Bench")
        vm.undoPendingDelete()
        XCTAssertEqual(vm.fullProgram["Push A"]?["Bench"], "4x8", "seul le dernier est annulable")
        XCTAssertNil(vm.fullProgram["Push A"]?["Fly"])
    }

    // MARK: - Lot 5 : écran Semaine (lecture = semaine effective, écritures = planning_change)

    /// Semaine du lundi 30 nov. 2026 ; aujourd'hui = mercredi 2 déc.
    private static func lot5Week() -> [String: Any] {
        func slot(_ s: String?, _ p: String?, done: Bool? = false, actual: String? = nil) -> [String: Any] {
            func json(_ v: Any?) -> Any { v ?? NSNull() }
            return ["session": json(s), "planned": json(p), "modified": s != p,
                    "done": json(done), "actual": json(actual)]
        }
        let days: [[String: Any]] = [
            ["date": "2026-11-30", "day": "Lun", "morning": slot("Push A", "Push A", done: true, actual: "Libre 2"),
             "evening": slot(nil, nil)],
            ["date": "2026-12-01", "day": "Mar", "morning": slot("Push A", "Pull A", done: false), "evening": slot(nil, nil)],
            ["date": "2026-12-02", "day": "Mer", "morning": slot("Legs A", "Legs A", done: true), "evening": slot("Core", "Core")],
            ["date": "2026-12-03", "day": "Jeu", "morning": slot("Push B", "Push B"), "evening": slot(nil, nil)],
            ["date": "2026-12-04", "day": "Ven", "morning": slot(nil, nil), "evening": slot(nil, nil)],
            ["date": "2026-12-05", "day": "Sam", "morning": slot("Legs B", "Legs B"), "evening": slot(nil, nil)],
            ["date": "2026-12-06", "day": "Dim", "morning": slot(nil, nil), "evening": slot(nil, nil)],
        ]
        return ["current_program_id": "p1", "active_program_id": "p1",
                "full_program": ["Push A": ["Bench": "3x5", "Fly": "2x12"], "Libre 2": ["Arnold": "3x10"],
                                 "Legs A": ["Squat": "3x5"], "Core": ["Plank": "3x30"],
                                 "Push B": ["Dips": "3x8"], "Legs B": ["RDL": "3x8"], "Pull A": ["Row": "3x8"]],
                "effective_week": ["start": "2026-11-30", "end": "2026-12-13", "days": days]]
    }

    private func lot5VM(planning: @escaping ([String: Any]) throws -> Data = { _ in Data() }) -> ProgrammeViewModel {
        let writer = ProgrammeWriter(programme: { _ in }, morning: { _, _ in }, evening: { _, _ in },
                                     planning: { try planning($0) })
        let today = DateFormatter.isoDate.date(from: "2026-12-02")!
        let vm = ProgrammeViewModel(transport: { _ in throw URLError(.cannotFindHost) }, now: { today }, writer: writer)
        vm.applyJSON(Self.lot5Week())
        return vm
    }

    func test_weekRows_followEffectiveWeek_eveningOnlyWhenPlanned() {
        let rows = lot5VM().weekRows
        XCTAssertEqual(rows.map(\.id), ["2026-11-30-am", "2026-12-01-am", "2026-12-02-am", "2026-12-02-pm",
                                        "2026-12-03-am", "2026-12-04-am", "2026-12-05-am", "2026-12-06-am"])
        let monday = rows[0]
        XCTAssertEqual(monday.session, "Libre 2", "jour passé fait : séance réellement faite")
        XCTAssertTrue(monday.isDone)
        XCTAssertFalse(monday.canMove)
        let tuesday = rows[1]
        XCTAssertFalse(tuesday.isDone, "jour passé non fait : pas de coche")
        XCTAssertTrue(tuesday.isModifiedThisWeek, "changement daté → « Cette semaine »")
        let today = rows[2]
        XCTAssertTrue(today.isToday)
        XCTAssertFalse(today.canMove, "aujourd'hui déjà entamé : pas de déplacement")
        XCTAssertEqual(rows[3].session, "Core")
        XCTAssertTrue(rows[4].canMove)
        XCTAssertEqual(rows[4].exerciseCount, 1)
        XCTAssertNil(rows[5].session, "repos")
        XCTAssertFalse(rows[5].canMove)
    }

    func test_modifiedWeek_bannerSummary() {
        let vm = lot5VM()
        XCTAssertEqual(vm.modifiedDaysThisWeek.map(\.date), ["2026-12-01"])
        XCTAssertEqual(ProgrammeViewModel.modifiedSummary(vm.modifiedDaysThisWeek),
                       "Mardi modifié par rapport à ton programme.")
    }

    func test_move_previewAndBody_defaultThisWeek() throws {
        var posted: [[String: Any]] = []
        let vm = lot5VM { posted.append($0); return Data() }
        let thursday = try XCTUnwrap(vm.weekRows.first { $0.id == "2026-12-03-am" })
        XCTAssertEqual(vm.movePreview(from: thursday, to: "2026-12-05"),
                       "Push B passe au samedi et Legs B au jeudi.")
        XCTAssertEqual(vm.movePreview(from: thursday, to: "2026-12-04"),
                       "Push B passe au vendredi ; le jeudi devient un jour de repos.")
        let swap = vm.moveBody(from: thursday, to: "2026-12-05", allWeeks: false)
        XCTAssertEqual(swap["action"] as? String, "swap")
        XCTAssertEqual(swap["scope"] as? String, "week")
        let move = vm.moveBody(from: thursday, to: "2026-12-04", allWeeks: true)
        XCTAssertEqual(move["action"] as? String, "move")
        XCTAssertEqual(move["scope"] as? String, "always")
        XCTAssertEqual(MoveScope.default, .thisWeek, "portée par défaut : cette semaine seulement")
        _ = posted
    }

    func test_moveTargets_blockedDaysExplainWhy() throws {
        let vm = lot5VM()
        let thursday = try XCTUnwrap(vm.weekRows.first { $0.id == "2026-12-03-am" })
        let reasons = vm.currentWeekDays.map { vm.moveTargetBlock(for: thursday, day: $0) }
        XCTAssertEqual(reasons, ["passé", "passé", "séries enregistrées", "séance actuelle", nil, nil, nil])
        let core = try XCTUnwrap(vm.weekRows.first { $0.id == "2026-12-02-pm" })
        XCTAssertNil(vm.moveTargetBlock(for: core, day: vm.currentWeekDays[4]), "soir : créneau du soir regardé")
    }

    func test_sheetsShowActualSessionForPastDoneDays() {
        let vm = lot5VM()
        let shown = vm.currentWeekDays.map { vm.displayedSession(day: $0, evening: false) }
        XCTAssertEqual(shown.first ?? nil, "Libre 2", "lundi passé fait : séance réellement faite, pas Push A")
        XCTAssertEqual(shown[1], "Push A", "mardi passé non fait : séance effective")
        XCTAssertEqual(shown[2], "Legs A", "aujourd'hui : séance effective même si entamée")
        XCTAssertEqual(vm.weekRows.first?.session, shown.first ?? nil, "même règle que l'écran Semaine")
    }

    func test_move_withDefaultScope_postsOneWeekChange() async throws {
        var posted: [[String: Any]] = []
        let vm = lot5VM { posted.append($0); return Data() }
        let thursday = try XCTUnwrap(vm.weekRows.first { $0.id == "2026-12-03-am" })
        let ok = await vm.move(from: thursday, to: "2026-12-04", allWeeks: MoveScope.default == .allWeeks)
        XCTAssertTrue(ok)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted.first?["action"] as? String, "move")
        XCTAssertEqual(posted.first?["scope"] as? String, "week")
        XCTAssertEqual((posted.first?["to"] as? [String: Any])?["date"] as? String, "2026-12-04")
    }

    func test_shiftPreviewLines_listOnlyChangedSlots() throws {
        let vm = lot5VM()
        let json = #"{"start":"2026-12-02","overflow":false,"candidates":[],"days":[{"date":"2026-12-02","day":"Mer","morning":null,"evening":"Core"},{"date":"2026-12-03","day":"Jeu","morning":"Legs A","evening":null},{"date":"2026-12-04","day":"Ven","morning":"Push B","evening":null},{"date":"2026-12-05","day":"Sam","morning":null,"evening":null},{"date":"2026-12-06","day":"Dim","morning":"Legs B","evening":null}]}"#
        let preview = try JSONDecoder().decode(ShiftWeekPreview.self, from: Data(json.utf8))
        XCTAssertEqual(vm.shiftPreviewLines(preview), [
            "Mercredi : Legs A → repos",
            "Jeudi : Push B → Legs A",
            "Vendredi : repos → Push B",
            "Samedi : Legs B → repos",
            "Dimanche : repos → Legs B",
        ])
    }

    func test_restoreWeek_postsThenReloads_failureExplicit() async {
        var posted: [String] = []
        let vm = lot5VM { posted.append($0["action"] as? String ?? ""); throw APIError.serverError(409, "refus") }
        let ok = await vm.restoreWeek()
        XCTAssertFalse(ok)
        XCTAssertEqual(posted, ["restore_week"])
        XCTAssertEqual(vm.mutationError, "Semaine non rétablie — refus")
    }

    func test_shiftWeek_previewOverflow_thenSkip() async throws {
        let overflow = #"{"start":"2026-12-02","overflow":true,"candidates":[{"date":"2026-12-03","day":"Jeu","morning":"Push B","evening":null},{"date":"2026-12-06","day":"Dim","morning":"Core","evening":null}],"days":null}"#
        let skipped = #"{"start":"2026-12-02","overflow":true,"candidates":[],"days":[{"date":"2026-12-02","day":"Mer","morning":null,"evening":null},{"date":"2026-12-03","day":"Jeu","morning":"Legs A","evening":null}]}"#
        var bodies: [[String: Any]] = []
        let vm = lot5VM { body in
            bodies.append(body)
            return Data((body["skip"] == nil ? overflow : skipped).utf8)
        }
        let firstPreview = await vm.shiftWeekPreview()
        let first = try XCTUnwrap(firstPreview)
        XCTAssertTrue(first.overflow)
        XCTAssertNil(first.days, "séance à sauter à choisir")
        XCTAssertEqual(first.candidates.map(\.date), ["2026-12-03", "2026-12-06"])
        let secondPreview = await vm.shiftWeekPreview(skip: "2026-12-03")
        let second = try XCTUnwrap(secondPreview)
        XCTAssertEqual(second.days?.first?.morning, nil)
        XCTAssertEqual(bodies.last?["dry_run"] as? Bool, true)
        await vm.shiftWeek(skip: "2026-12-03")
        XCTAssertEqual(bodies.last?["action"] as? String, "shift_week")
        XCTAssertEqual(bodies.last?["skip"] as? String, "2026-12-03")
        XCTAssertNil(bodies.last?["dry_run"], "confirmation = vraie écriture")
    }

    // MARK: - Lot 3 : muscle non suivi (tracked=false)

    func test_untrackedMuscle_neverInBadge_hiddenWithoutVolume_greyedWithVolume() async throws {
        let vm = ProgrammeViewModel(transport: volumeTransport())
        await vm.loadWeeklyVolume()
        let volume = try XCTUnwrap(vm.weeklyVolume)
        XCTAssertFalse(vm.volumeAlerts.contains { $0.hasPrefix("Cou") }, "jamais dans le badge ni les alertes")
        XCTAssertFalse(volume.displayedMuscles.contains { $0.muscle == "Cou" }, "masqué si prévu = fait = 0")
        // Même muscle non suivi mais travaillé cette semaine : ligne affichée (grisée, sans statut).
        let worked = WeeklyMuscleVolume(muscle: "Cou", planned: 2, done: 0, mev: 4, mav: 10, mrv: 14,
                                        tracked: false, status: nil)
        let withNeck = WeeklyVolume(weekStart: volume.weekStart, weekEnd: volume.weekEnd,
                                    muscles: volume.muscles.filter { $0.muscle != "Cou" } + [worked],
                                    unreadable: [], unmapped: [])
        XCTAssertTrue(withNeck.displayedMuscles.contains(worked))
        XCTAssertFalse(withNeck.belowMEV.contains(worked))
    }

    // MARK: - Lot 4 : mésocycle = état serveur (horloge unique), actions sans optimisme

    nonisolated static func mesocycleJSON(cycle: Bool = true, planned: Bool = false) -> String {
        let cycleJSON = cycle ? """
        {"start": "2026-10-05", "week": 9, "phase": "peak", "phase_label": "S9-S10", "rpe_target": "9",
         "note": "Test max", "is_deload_today": false}
        """ : "null"
        let plannedJSON = planned ? #"{"start": "2026-12-07", "end": "2026-12-13"}"# : "null"
        return """
        {"today": "2026-12-02", "cycle": \(cycleJSON),
         "deload": {"active": null, "planned": \(plannedJSON)},
         "suggestion": {"suggested": true, "signals": [
           {"key": "weeks", "label": "Semaines depuis le début du mésocycle", "value": 8.3, "threshold": "≥ 6",
            "active": true, "detail": null},
           {"key": "stagnation", "label": "Exercices en stagnation", "value": 2, "threshold": "≥ 2",
            "active": true, "detail": ["Bench", "Row"]},
           {"key": "acwr", "label": "Charge aiguë / chronique (ACWR)", "value": 1.0,
            "threshold": "zone danger, données fiables", "active": false, "detail": null}]}}
        """
    }

    final class MesocycleServer {
        var reads = 0
        var body: String
        init(body: String) { self.body = body }
        func transport(_ request: URLRequest) async throws -> (Data, URLResponse) {
            XCTAssertEqual(request.url?.path, "/api/mesocycle")
            reads += 1
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    func test_mesocycle_isReadFromServer_noLocalClock() async throws {
        let server = MesocycleServer(body: Self.mesocycleJSON())
        let vm = ProgrammeViewModel(transport: server.transport)
        await vm.loadMesocycle()
        let state = try XCTUnwrap(vm.mesocycle)
        XCTAssertEqual(state.cycle?.week, 9)
        XCTAssertEqual(state.cycle?.phase, "peak")
        XCTAssertTrue(state.suggestion.suggested)
        let stagnation = try XCTUnwrap(state.suggestion.signals.first { $0.key == "stagnation" })
        XCTAssertEqual(ProgrammeView.signalText(stagnation), "Exercices en stagnation : 2 (seuil ≥ 2) — Bench, Row")
    }

    func test_signalText_countPlusThreeNamesMax() {
        let many = MesocycleState.Signal(key: "stagnation", label: "Exercices en stagnation", value: 5,
                                         threshold: "≥ 2", active: true,
                                         detail: ["Bench Press", "Barbell Curl", "Reverse curls", "Leg Press", "Dips"])
        XCTAssertEqual(ProgrammeView.signalText(many),
                       "Exercices en stagnation : 5 (seuil ≥ 2) — Bench Press, Barbell Curl, Reverse curls, …")
        let three = MesocycleState.Signal(key: "stagnation", label: "Exercices en stagnation", value: 3,
                                          threshold: "≥ 2", active: true, detail: ["A", "B", "C"])
        XCTAssertEqual(ProgrammeView.signalText(three), "Exercices en stagnation : 3 (seuil ≥ 2) — A, B, C")
    }

    func test_mesocycle_withoutDate_hasNoCycle() async {
        let vm = ProgrammeViewModel(transport: MesocycleServer(body: Self.mesocycleJSON(cycle: false)).transport)
        await vm.loadMesocycle()
        XCTAssertNotNil(vm.mesocycle)
        XCTAssertNil(vm.mesocycle?.cycle)
    }

    func test_planDeload_postsThenReloadsServerState() async {
        let server = MesocycleServer(body: Self.mesocycleJSON())
        var posted: [String] = []
        let writer = ProgrammeWriter(programme: { _ in }, morning: { _, _ in }, evening: { _, _ in },
                                     mesocycle: { path, _ in posted.append(path); server.body = Self.mesocycleJSON(planned: true) })
        let vm = ProgrammeViewModel(transport: server.transport, writer: writer)
        await vm.loadMesocycle()
        await vm.planDeload()
        XCTAssertEqual(posted, ["/api/mesocycle/deload"])
        XCTAssertEqual(server.reads, 2, "relecture serveur après succès")
        XCTAssertEqual(vm.mesocycle?.deload.planned, MesocycleState.Window(start: "2026-12-07", end: "2026-12-13"))
        await vm.cancelDeload()
        await vm.startMesocycle()
        XCTAssertEqual(posted, ["/api/mesocycle/deload", "/api/mesocycle/deload/cancel", "/api/mesocycle/start"])
    }

    func test_mesocycleActionFailure_isExplicit_andChangesNothing() async {
        let server = MesocycleServer(body: Self.mesocycleJSON())
        let writer = ProgrammeWriter(programme: { _ in }, morning: { _, _ in }, evening: { _, _ in },
                                     mesocycle: { _, _ in throw APIError.serverError(409, "Une décharge est déjà planifiée.") })
        let vm = ProgrammeViewModel(transport: server.transport, writer: writer)
        await vm.loadMesocycle()
        let before = vm.mesocycle
        await vm.planDeload()
        XCTAssertEqual(vm.mesocycle, before, "aucun affichage optimiste")
        XCTAssertEqual(server.reads, 1, "aucune relecture après un refus")
        XCTAssertTrue(vm.mutationError?.contains("déjà planifiée") == true)
    }

    func test_mesocycleShortDate() {
        XCTAssertEqual(MesocycleState.shortDate("2026-12-07").hasPrefix("7"), true)
    }

    // MARK: - Lot 6 : édition de séance par identifiant

    private static func lot6JSON() -> [String: Any] {
        func row(_ id: String, _ ex: String, _ scheme: String, rest: Any = NSNull(), rir: (Any, Any) = (NSNull(), NSNull()),
                 optional: Bool = false, group: Any = NSNull(), pos: Any = NSNull()) -> [String: Any] {
            ["id": id, "exercise": ex, "scheme": scheme, "rest_seconds": rest, "target_rir_min": rir.0,
             "target_rir_max": rir.1, "is_optional": optional, "superset_group": group, "superset_position": pos]
        }
        return ["current_program_id": "p1", "active_program_id": "p1",
                "full_program": ["Push A": ["Bench": "3x5-8"]],  // planning actif : séance connue sinon « Repos »
                "schedule": ["Lun": "Push A"], "inventory": ["Bench", "Fly", "Raise", "Arnold", "Dips", "Curl"],
                "inventory_muscle_groups": ["Bench": "Pectoraux", "Raise": "Épaules"],
                "session_rows": ["Push A": ["session_id": "s1", "rows": [
                    row("r1", "Bench", "3x5-8", rest: 180, rir: (1, 2)),
                    row("r2", "Fly", "2x10-15", group: "SS1", pos: 1),
                    row("r3", "Raise", "3x12-20", group: "SS1", pos: 2),
                    row("r4", "Arnold", "3x8-12", rest: 120, optional: true),
                    row("r5", "Dips", "1xmax"),
                ]]]]
    }

    private func lot6VM(calls: Counter, fail: Bool = false) -> ProgrammeViewModel {
        let vm = vmWithWriter(fail: fail, calls: calls)   // relecture en échec : les ids restent chargés
        vm.applyJSON(Self.lot6JSON())
        return vm
    }

    func test_sessionRows_decoded_sectionsAndSuperset() throws {
        let vm = ProgrammeViewModel()
        vm.applyJSON(Self.lot6JSON())
        let rows = try XCTUnwrap(vm.sessionRows["Push A"])
        XCTAssertEqual(rows.sessionId, "s1")
        XCTAssertEqual(rows.rows.map(\.id), ["r1", "r2", "r3", "r4", "r5"])
        XCTAssertEqual(rows.rows[0].summary, "3 × 5-8 · repos 3:00 · RIR 1-2")
        XCTAssertEqual(rows.rows[4].summary, "1 × max")
        let (essentials, bonus) = vm.sections("Push A")
        XCTAssertEqual(essentials.map { $0.rows.map(\.id) }, [["r1"], ["r2", "r3"], ["r5"]])
        XCTAssertEqual(bonus.map(\.id), ["r4"])
        XCTAssertEqual(vm.usualDays("Push A"), ["Lun"])
        XCTAssertEqual(vm.muscleSummary("Push A"), "Pectoraux · Épaules")
        XCTAssertTrue(vm.sessionSummary("Push A").hasPrefix("4 exercices + 1 bonus · ≈ "))
        vm.applyJSON(["current_program_id": "p1", "active_program_id": "p1"])
        XCTAssertNil(vm.sessionRows["Push A"], "clé absente = aucun id périmé gardé")
    }

    func test_steppers_canonicalScheme_withinServerBounds() {
        XCTAssertEqual(SchemeParts("3x8-12"), SchemeParts(sets: 3, repMin: 8, repMax: 12))
        XCTAssertEqual(SchemeParts("4 x 10")?.canonical, "4x10")
        XCTAssertNil(SchemeParts("3x30s"))
        let p = SchemeParts(sets: 12, repMin: 8, repMax: 8)
        XCTAssertEqual(p.adjusted(sets: 1).sets, 12)
        XCTAssertEqual(p.adjusted(repMin: 1).canonical, "12x9", "min > max ⇒ max suit")
        XCTAssertEqual(p.adjusted(repMax: -1).canonical, "12x7", "max < min ⇒ min suit")
        XCTAssertEqual(SchemeParts(sets: 1, repMin: 1, repMax: 1).adjusted(sets: -1, repMin: -1).canonical, "1x1")
        var draft = RowDraft(ProgramRow(id: "r", exercise: "X", scheme: "3x8"))
        draft.stepRest(-1)
        XCTAssertEqual(draft.restSeconds, 105, "sans repos fixé : part du défaut 2:00")
        draft.stepRIR(-1)
        XCTAssertNil(draft.rirMin)
        draft.stepRIR(1)
        XCTAssertEqual([draft.rirMin, draft.rirMax], [0, 1])
        draft.rirMin = 4; draft.rirMax = 5
        draft.stepRIR(1)
        XCTAssertEqual([draft.rirMin, draft.rirMax], [4, 5], "borne 5")
    }

    func test_updateRow_sendsIdsAndStepperValues_thenReloads() async throws {
        let calls = Counter()
        let vm = lot6VM(calls: calls)
        let row = try XCTUnwrap(vm.sessionRows["Push A"]?.rows.first)
        var draft = RowDraft(row)
        XCTAssertNil(ProgrammeViewModel.updateBody(sessionId: "s1", row: row, draft: draft), "rien à écrire")
        draft.scheme = draft.scheme?.adjusted(sets: 1, repMax: 2)
        draft.restSeconds = nil
        let ok = await vm.updateRow("Push A", row, draft: draft)
        XCTAssertTrue(ok)
        let body = try XCTUnwrap(calls.bodies.last)
        XCTAssertEqual(body["action"] as? String, "session_row_update")
        XCTAssertEqual(body["session_id"] as? String, "s1")
        XCTAssertEqual(body["row_id"] as? String, "r1")
        XCTAssertEqual(body["sets"] as? Int, 4)
        XCTAssertEqual(body["rep_min"] as? Int, 5)
        XCTAssertEqual(body["rep_max"] as? Int, 10)
        XCTAssertTrue(body["rest_seconds"] is NSNull)
        XCTAssertNil(body["target_rir_min"], "RIR inchangé : non envoyé")
        XCTAssertNil(body["exercise"], "jamais de nom pour identifier")
        XCTAssertNotNil(vm.loadError, "relecture tentée après l'écriture")
    }

    func test_rowActions_identifyByIdOnly() async throws {
        let calls = Counter()
        let vm = lot6VM(calls: calls)
        let rows = try XCTUnwrap(vm.sessionRows["Push A"]?.rows)
        await vm.setBonus("Push A", rows[0], true)
        await vm.removeRow("Push A", rows[4])
        await vm.replaceRow("Push A", rows[0], with: "Incline Bench")
        await vm.linkSuperset("Push A", rows[0])
        await vm.unlinkSuperset("Push A", rows[2])
        await vm.duplicateSession("Push A")
        await vm.renameSession("Push A", to: " Push C ")
        await vm.deleteSession("Push A")
        await vm.addRows("Push A", [("Curl", "3x10")])
        XCTAssertEqual(calls.bodies.map { $0["action"] as? String },
                       ["session_row_update", "session_row_remove", "session_row_replace", "session_superset_link",
                        "session_superset_unlink", "session_duplicate", "session_rename", "session_delete", "session_row_add"])
        XCTAssertTrue(calls.bodies.allSatisfy { $0["session_id"] as? String == "s1" })
        XCTAssertNil(calls.bodies.first { $0["jour"] != nil }, "jamais le nom de séance")
        XCTAssertEqual(calls.bodies.compactMap { $0["row_id"] as? String }, ["r1", "r5", "r1", "r1", "r3"])
        XCTAssertEqual(calls.bodies[0]["is_optional"] as? Bool, true)
        XCTAssertEqual(calls.bodies[2]["exercise"] as? String, "Incline Bench")
        XCTAssertEqual(calls.bodies[6]["new_name"] as? String, "Push C")
        XCTAssertEqual(calls.bodies[8]["exercise"] as? String, "Curl")
    }

    func test_reorderAndMove_sendAllRowIds_withinSection() async throws {
        let calls = Counter()
        let vm = lot6VM(calls: calls)
        let (essentials, _) = vm.sections("Push A")
        await vm.move("Push A", unit: essentials[1], by: -1)   // le superset monte d'un cran
        XCTAssertEqual(calls.bodies.last?["row_ids"] as? [String], ["r2", "r3", "r1", "r5", "r4"])
        let moved = await vm.move("Push A", unit: essentials[0], by: -1)
        XCTAssertFalse(moved, "déjà en tête : rien n'est envoyé")
        XCTAssertEqual(calls.programme, 1)
    }

    func test_superset_linkOnlyWithNextInSameSection() throws {
        let vm = ProgrammeViewModel()
        vm.applyJSON(Self.lot6JSON())
        let rows = try XCTUnwrap(vm.sessionRows["Push A"]?.rows)
        XCTAssertFalse(vm.canLinkNext(rows[0], in: "Push A"), "suivant déjà en superset")
        XCTAssertFalse(vm.canLinkNext(rows[3], in: "Push A"), "bonus suivi d'un essentiel")
        XCTAssertFalse(vm.canLinkNext(rows[4], in: "Push A"), "dernier")
    }

    func test_missingSessionId_sendsNothing_andExplains() async {
        let calls = Counter()
        let vm = vmWithWriter(fail: false, calls: calls)
        await vm.removeRow("Push A", ProgramRow(id: "r1", exercise: "Bench", scheme: "3x5"))
        XCTAssertEqual(calls.programme, 0)
        XCTAssertTrue(vm.mutationError?.contains("sans identifiant") == true)
    }

    func test_serverRefusal_404_explainsStaleScreen() async throws {
        let writer = ProgrammeWriter(programme: { _ in throw APIError.serverError(404, "Exercice introuvable dans la séance") },
                                     morning: { _, _ in }, evening: { _, _ in })
        let vm = ProgrammeViewModel(transport: { _ in throw URLError(.cannotFindHost) }, writer: writer)
        vm.applyJSON(Self.lot6JSON())
        let row = try XCTUnwrap(vm.sessionRows["Push A"]?.rows.first)
        let ok = await vm.removeRow("Push A", row)
        XCTAssertFalse(ok)
        XCTAssertEqual(vm.mutationError, "« Bench » n'a pas pu être retiré : affichage périmé — rechargé.")
    }

    func test_recentExercises_lastLoggedFirst_notInSession() {
        let vm = ProgrammeViewModel()
        vm.applyJSON(Self.lot6JSON())
        vm.exerciseWeights = ["Curl": (20, "10", "2026-11-29"), "Bench": (100, "5", "2026-11-30"),
                              "Ghost": (10, "8", "2026-11-30"), "Dips": (0, "8", "2026-11-28")]
        XCTAssertEqual(vm.recentExercises(for: "Push A"), ["Curl"], "Bench et Dips déjà dans la séance, Ghost hors catalogue")
    }
}
