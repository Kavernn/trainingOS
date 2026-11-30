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

    // MARK: - Doctrine dérivée : weeklyVolumeByMuscle

    /// Verrouille le fix Lot 1 (58dab26/97ce9cb) : la valeur DB "glutes" (anglais
    /// dans une colonne française) doit mapper au groupe doctrinal "Fessiers".
    /// Test avec les valeurs DB réelles (Épaules, Dos, glutes, Ischio-jambiers…).
    func test_weeklyVolumeByMuscle_mapsDBGroupsToDoctrinal() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A", "Mar": "Pull A", "Mer": "Legs"]
        vm.fullProgram = [
            "Push A": ["Bench": "3x8", "OHP": "3x8"],
            "Pull A": ["Row": "3x8", "Curl": "3x10"],
            "Legs":   ["Squat": "3x8", "HipThrust": "3x8"],
        ]
        vm.inventoryMuscleGroups = [
            "Bench":     "Pectoraux",
            "OHP":       "Épaules",
            "Row":       "Dos",
            "Curl":      "Biceps",
            "Squat":     "Quadriceps",
            "HipThrust": "glutes",  // anomalie DB (anglais) — mappée doctrinalement
        ]

        let vol = vm.weeklyVolumeByMuscle

        XCTAssertEqual(vol["Pectoraux"], 3)
        XCTAssertEqual(vol["Épaules"], 3)
        XCTAssertEqual(vol["Dos"], 3)
        XCTAssertEqual(vol["Biceps"], 3)
        XCTAssertEqual(vol["Quadriceps"], 3)
        XCTAssertEqual(vol["Fessiers"], 3, "DB 'glutes' doit mapper à Fessiers (fix Lot 1)")
    }

    /// Fréquence hebdo multiplie les sets : Push A programmé 2 jours → volume ×2.
    func test_weeklyVolumeByMuscle_countsFrequencyPerWeek() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A", "Jeu": "Push A"]  // 2× / semaine
        vm.fullProgram = ["Push A": ["Bench": "4x8"]]
        vm.inventoryMuscleGroups = ["Bench": "Pectoraux"]

        let vol = vm.weeklyVolumeByMuscle

        XCTAssertEqual(vol["Pectoraux"], 8, "4 sets × 2 séances = 8 sets/sem")
    }

    /// Muscle DB inconnu (jamais rencontré, ex: "Cou" non mappé) = skip silencieux.
    /// Robustesse contre l'ajout futur de valeurs DB non encore doctrinales.
    func test_weeklyVolumeByMuscle_skipsUnmappedMuscles() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A"]
        vm.fullProgram = ["Push A": ["Bench": "3x8", "Shrug": "3x10"]]
        vm.inventoryMuscleGroups = [
            "Bench": "Pectoraux",
            "Shrug": "MuscleInexistant",  // pas dans doctrinalMuscleGroup
        ]

        let vol = vm.weeklyVolumeByMuscle

        XCTAssertEqual(vol["Pectoraux"], 3)
        XCTAssertNil(vol["MuscleInexistant"])
        XCTAssertEqual(vol.count, 1, "Seul le muscle mappé apparaît, l'autre est silencieusement ignoré")
    }

    // MARK: - Doctrine dérivée : volumeAlerts

    /// Pectoraux 8 sets < MEV 10 → doit être flaggé. Format alerte préservé.
    func test_volumeAlerts_flagsUnderMEV() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A", "Jeu": "Push A"]  // 2×
        vm.fullProgram = ["Push A": ["Bench": "4x8"]]     // 4 sets × 2 = 8
        vm.inventoryMuscleGroups = ["Bench": "Pectoraux"]

        XCTAssertTrue(vm.volumeAlerts.contains("Pectoraux — 8/10 sets min."))
    }

    /// Lot 0 point 7 : un muscle à 0 série est sous MEV, comme sa barre orange.
    func test_volumeAlerts_countsZeroSetMuscles() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A"]
        vm.fullProgram = ["Push A": ["Bench": "3x8"]]  // uniquement Pectoraux
        vm.inventoryMuscleGroups = ["Bench": "Pectoraux"]

        let alerts = vm.volumeAlerts

        XCTAssertEqual(alerts.count, TrainingDoctrine.canonicalMuscleOrder.count)
        XCTAssertTrue(alerts.contains("Pectoraux — 3/10 sets min."))
        XCTAssertTrue(alerts.contains("Dos — 0/10 sets min."))
    }

    func test_volumeAlerts_muscleAtMEVIsNotFlagged() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A"]
        vm.fullProgram = ["Push A": ["Bench": "10x8"]]
        vm.inventoryMuscleGroups = ["Bench": "Pectoraux"]

        XCTAssertFalse(vm.volumeAlerts.contains { $0.hasPrefix("Pectoraux") })
    }

    // MARK: - Lot 0 point 1 : échec serveur ⇒ retour à l'état d'avant + message

    private func vmWithWriter(fail: Bool, calls: Counter = Counter()) -> ProgrammeViewModel {
        let writer = ProgrammeWriter(
            programme: { body in calls.programme += 1; calls.bodies.append(body); if fail { throw APIError.serverError(500, "boom") } },
            morning: { _, _ in calls.morning += 1; if fail { throw APIError.serverError(500, "boom") } },
            evening: { _, _ in calls.evening += 1; if fail { throw APIError.serverError(500, "boom") } }
        )
        let vm = ProgrammeViewModel(writer: writer)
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

    // MARK: - Lot 0 point 3 : schéma illisible jamais compté 3 séries

    func test_weeklyVolume_unreadableScheme_notCountedAndListed() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A"]
        vm.fullProgram = ["Push A": ["Bench": "4x8", "Dips": "1xmax"], "Hors planning": ["Fly": "AMRAP"]]
        vm.inventoryMuscleGroups = ["Bench": "Pectoraux", "Dips": "Pectoraux", "Fly": "Pectoraux"]

        XCTAssertEqual(vm.weeklyVolumeByMuscle["Pectoraux"], 4)
        XCTAssertEqual(vm.unreadableSchemes, ["Push A · Dips"])
    }

    func test_weeklyVolume_unicodeTimesIsRead() {
        let vm = ProgrammeViewModel()
        vm.schedule = ["Lun": "Push A"]
        vm.fullProgram = ["Push A": ["Bench": "5 × 5"]]
        vm.inventoryMuscleGroups = ["Bench": "Pectoraux"]

        XCTAssertEqual(vm.weeklyVolumeByMuscle["Pectoraux"], 5)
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
}
