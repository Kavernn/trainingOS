import SwiftUI
import Combine
import OSLog

private let programmeLogger = Logger(subsystem: "TrainingOS", category: "programme")

/// ViewModel de ProgrammeView — source de vérité pour les données serveur du
/// programme (inventaire, planning, multi-progs), l'état runtime de chargement
/// et de mutation, et la doctrine dérivée testable (orderedSeances, volume MEV).
///
/// Séparation vue/VM :
///  - VM : données serveur (@Published), handlers de mutation async, computed
///    doctrine dérivée. @MainActor : les mutations passent toutes par le main.
///  - Vue : UI-LOCAL strict (sheets, alerts, drag transitoire, clipboard
///    @AppStorage, undo delete, périodisation @AppStorage), délègue toute
///    mutation serveur au VM via vm.<handler>.
///
/// Contrats non-négociables :
///  - Mutations de structure (setActiveProgram, rename, delete) = POST direct
///    via APIService+Workout postProgrammeDirect + throw (cf. df2b648).
///  - applyJSON atomique : une seule séquence de mutations groupées.
///  - orderedSeances dérive du planning (schedule Lun→Dim première apparition,
///    non-planifiées alpha ensuite). Source unique — plus de drag persisté
///    serveur ni de miroir apiSessionOrder (supprimés D5).
/// Écritures serveur du Programme (POST direct + throw). Injectable pour les
/// tests de retour arrière ; `live` = APIService.
struct ProgrammeWriter {
    var programme: ([String: Any]) async throws -> Void
    var morning: ([String: String], String) async throws -> Void
    var evening: ([String: String], String) async throws -> Void
    /// Prévient les autres écrans (dashboard, Séance) qu'un nom du planning actif a changé.
    var planningChanged: @MainActor () -> Void = {}
    /// POST mésocycle (démarrer, prendre / annuler une décharge) — lot 4.
    var mesocycle: (String, [String: Any]) async throws -> Void = { _, _ in }
    /// POST /api/planning_change (déplacer, rétablir, décaler) — lot 5. Réponse brute.
    var planning: ([String: Any]) async throws -> Data = { _ in Data() }

    @MainActor static var live: ProgrammeWriter {
        ProgrammeWriter(
            programme: { try await APIService.shared.postProgrammeMutation($0) },
            morning: { try await APIService.shared.saveMorningSchedule($0, programId: $1) },
            evening: { try await APIService.shared.saveEveningSchedule($0, programId: $1) },
            planningChanged: { APIService.shared.publishActivePlanningChange() },
            mesocycle: { try await APIService.shared.postMesocycle(path: $0, body: $1) },
            planning: { try await APIService.shared.postPlanningChange($0) }
        )
    }
}

@MainActor
final class ProgrammeViewModel: ObservableObject {
    private let transport: (URLRequest) async throws -> (Data, URLResponse)
    private let cache: CacheService
    private let now: () -> Date
    private let writer: ProgrammeWriter

    init(transport: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
        try await URLSession.authed.data(for: $0)
    }, cache: CacheService = .shared, now: @escaping () -> Date = { Date() },
       writer: ProgrammeWriter? = nil) {
        self.transport = transport
        self.cache = cache
        self.now = now
        self.writer = writer ?? .live
    }

    private func read(_ url: URL) async throws -> (Data, URLResponse) {
        let result = try await transport(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        try Task.checkCancellation()
        guard let response = result.1 as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return result
    }

    /// The same path is used by Programme's pull-to-refresh and context updates.
    func refreshActiveProgramme(invalidate: Bool = false) async {
        await loadData(programId: nil, mode: .refresh, invalidate: invalidate)
    }

    /// Planning effectif (hebdo + changements datés) du programme actif, tel que
    /// résolu par le serveur. nil pour un programme consulté non actif.
    @Published private(set) var effectiveWeek: EffectiveWeek?

    /// Séance du matin effective — même résolution que Séance et le dashboard.
    func plannedMorning(on date: Date) -> String? {
        guard !activeProgramId.isEmpty, loadedProgramId == activeProgramId else { return nil }
        let name = effectiveWeek?.day(on: date).map { $0.morning.session }
            ?? schedule[TrainingDoctrine.dayName(on: date)]
        guard let name, !name.isEmpty, name != "Repos", fullProgram[name] != nil else { return nil }
        return name
    }

    /// Onglet Semaine : séance du créneau pour un jour de la semaine COURANTE (lun → dim),
    /// planning effectif ; planning hebdo si la semaine effective n'est pas chargée
    /// (programme consulté non actif). nil = repos / aucune séance.
    func weekSlot(day: String, evening: Bool) -> String? {
        let name: String?
        if let effective = effectiveWeek?.days.prefix(7).first(where: { $0.day == day }) {
            name = evening ? effective.evening.session : effective.morning.session
        } else {
            name = evening ? eveningSchedule[day] : schedule[day]
        }
        guard let name, !name.isEmpty, name != "Repos" else { return nil }
        return name
    }

    static func effectiveWeek(from json: [String: Any]) -> EffectiveWeek? {
        guard let raw = json["effective_week"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode(EffectiveWeek.self, from: data)
    }

    /// Soir effectif du payload brut (avant applyJSON) : semaine effective, sinon planning du soir.
    /// Séance du soir effective (nil = aucune). Même règle que plannedMorning.
    func plannedEvening(on date: Date) -> String? {
        guard !activeProgramId.isEmpty, loadedProgramId == activeProgramId else { return nil }
        let name = effectiveWeek?.day(on: date).map { $0.evening.session }
            ?? eveningSchedule[TrainingDoctrine.dayName(on: date)]
        guard let name, !name.isEmpty, name != "Repos", fullProgram[name] != nil else { return nil }
        return name
    }

    // MARK: - Inventaire (SERVEUR — hydraté par applyJSON)

    @Published var fullProgram: [String: [String: String]] = [:]
    @Published var exerciseOrder: [String: [String]] = [:]
    @Published var schedule: [String: String] = [:]
    @Published var eveningSchedule: [String: String] = [:]
    /// Date début mésocycle (YYYY-MM-DD) — source serveur (programs.cycle_start_date).
    /// Hydratée par applyJSON depuis /api/programme_data. Écrite via
    /// saveCycleStartDate() qui POST /api/cycle_start_date.
    @Published var cycleStartDate: String? = nil
    @Published var inventory: [String] = []
    @Published var inventorySchemes: [String: String] = [:]
    @Published var inventoryMuscleGroups: [String: String] = [:]
    /// exercises.id par nom (programme_data.inventory_ids) : remplacement dans le sélecteur unique.
    @Published var inventoryIds: [String: String] = [:]
    @Published var inventoryPatterns: [String: String] = [:]
    @Published var inventoryOneRM: [String: Double] = [:]
    /// Lot 7 : estimation partagée avec la Séance (effort ×2 unilatéral, mobilité = 1 série).
    @Published private(set) var inventoryUnilateral: [String: Bool] = [:]
    @Published private(set) var inventoryTracking: [String: String] = [:]
    @Published var exerciseSupersets: [String: [String: SupersetEntry]] = [:]
    /// Lot 6 : séance → id + lignes identifiées (édition par id, jamais par nom).
    @Published private(set) var sessionRows: [String: SessionRows] = [:]
    /// Lot 7 : durée réelle moyenne par séance (3 dernières dates). Absente = pas d'historique mesuré.
    @Published private(set) var sessionDurations: [String: (avgMin: Int, n: Int)] = [:]

    // MARK: - Multi-programmes (SERVEUR)

    @Published var programs: [ProgramInfo] = []
    /// Programme dont le contenu est actuellement hydraté dans fullProgram.
    /// Distinct de l'actif backend et de la sélection Structure.
    @Published private(set) var loadedProgramId: String = ""
    @Published var selectedProgramId: String = ""
    @Published var activeProgramId: String = ""
    @Published var allSessions: [String] = []
    /// Vrai quand l'utilisateur a exprimé une préférence explicite sur la
    /// sélection (tap picker ou createProgram). Bloque le rattrapage
    /// applyJSON tant qu'il est vrai. Reset à false par
    /// ProgrammeView.onAppear (chaque apparition de la vue) — la sélection
    /// de consultation ne survit pas à une réouverture de l'onglet.
    var userDidSelect: Bool = false

    // MARK: - Runtime chargement

    @Published var isLoading = true
    @Published private(set) var planningRevision = 0
    @Published var programSuggestions: [String: [String: ProgressionSuggestion]] = [:]
    /// Erreur chargement hints progression — premier échec remonté comme bannière écran.
    @Published var suggestionsError: String?
    @Published var exerciseWeights: [String: (weight: Double?, reps: String?, date: String?)] = [:]

    // MARK: - Runtime mutations

    /// Compteur de mutations en vol — chip "Sauvegarde…" en toolbar.
    @Published var mutationCount: Int = 0
    /// Flag "dernière mutation en erreur" — chip en toolbar (saveErrorLabel).
    @Published var lastSaveError: Bool = false {
        didSet { if !lastSaveError { lastSaveErrorIsNetwork = false } }
    }
    /// true seulement pour une vraie coupure réseau (URLError). Un refus serveur
    /// (404, 409, 500…) n'est PAS une erreur réseau.
    @Published private(set) var lastSaveErrorIsNetwork = false
    /// Libellé du chip toolbar.
    var saveErrorLabel: String { lastSaveErrorIsNetwork ? "Erreur réseau" : "Non enregistré" }
    /// Message explicite du dernier échec d'écriture (l'écran est déjà revenu
    /// à l'état d'avant). nil = rien à signaler. Effacé par la bannière.
    @Published var mutationError: String?
    /// Dernier chargement du programme raté (jamais avalé) : l'écran garde l'état
    /// précédent mais le DIT. nil après un chargement réussi.
    @Published var loadError: String?
    /// Flag "activation de programme en cours" — disable le bouton.
    @Published var isSettingActive: Bool = false
    /// Toast success 1.5s — muté par showSaveSuccess.
    @Published var saveSuccessMsg: String?
    /// Invalide les réponses tardives lors d'un switch rapide d'onglet/programme.
    private var loadGeneration = 0
    private var pendingLoad: (id: UUID, key: String, task: Task<Void, Never>)?
    enum LoadMode { case initial, refresh }

    // MARK: - Doctrine dérivée

    /// Ordre d'affichage des séances : dérivé du planning, source unique.
    ///  - Base : ordre chronologique Lun→Dim, AM avant PM à l'intérieur d'un
    ///    jour (schedule puis eveningSchedule). Première occurrence d'une
    ///    séance donnée l'ancre à ce slot.
    ///  - Ensuite : les séances de fullProgram non planifiées, triées alpha.
    ///
    /// D5 : remplace le régime dual apiSessionOrder+drag persisté serveur. Le
    /// planning devient la vérité — plus de double source à réconcilier. Un
    /// utilisateur qui veut réordonner ses séances déplace le planning.
    var orderedSeances: [String] {
        // Le planning est global et appartient uniquement au programme actif.
        // Un programme consulté non actif expose donc toutes ses séances comme
        // non planifiées, sans emprunter l'ordre du planning actif.
        guard selectedProgramId == activeProgramId else {
            return fullProgram.keys.sorted()
        }
        var scheduled: [String] = []
        var seen = Set<String>()
        for day in TrainingDoctrine.dayNames {
            for dict in [schedule, eveningSchedule] {
                guard let s = dict[day], s != "Repos", fullProgram[s] != nil else { continue }
                if seen.insert(s).inserted { scheduled.append(s) }
            }
        }
        let unscheduled = fullProgram.keys.filter { !seen.contains($0) }.sorted()
        return scheduled + unscheduled
    }

    // MARK: - Volume hebdomadaire (source unique serveur, lot 3)

    /// GET /api/weekly_volume — prévu + fait + seuils + statut, calculés par le serveur
    /// (même moteur que les Stats). nil tant que non chargé ou programme consulté non actif.
    @Published private(set) var weeklyVolume: WeeklyVolume?
    /// Échec explicite de la lecture du volume (jamais de volume inventé localement).
    @Published private(set) var weeklyVolumeError: String?

    /// Libellés « sous MEV » : statut serveur, même liste que les barres orange.
    var volumeAlerts: [String] {
        (weeklyVolume?.belowMEV ?? []).map { v in
            "\(v.muscle) — \(WeeklyVolume.format(v.planned))/\(v.mev ?? 0) séries min."
        }.sorted()
    }

    // MARK: - Mésocycle (lot 4) — horloge unique serveur, aucune horloge locale

    @Published private(set) var mesocycle: MesocycleState?
    @Published private(set) var mesocycleError: String?

    func loadMesocycle() async {
        do {
            var request = URLRequest(url: try APIService.shared.buildURL(path: "/api/mesocycle"),
                                     cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = 15
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                throw APIError.serverError(code, message ?? "GET /api/mesocycle")
            }
            mesocycle = try JSONDecoder().decode(MesocycleState.self, from: data)
            mesocycleError = nil
        } catch {
            mesocycle = nil
            mesocycleError = "Mésocycle indisponible — \(APIError.userMessage(for: error))"
        }
    }

    func startMesocycle() async {
        await mesocycleAction("/api/mesocycle/start", failure: "Mésocycle non démarré")
    }

    func planDeload() async {
        await mesocycleAction("/api/mesocycle/deload", failure: "Décharge non planifiée")
    }

    func cancelDeload() async {
        await mesocycleAction("/api/mesocycle/deload/cancel", failure: "Décharge non annulée")
    }

    /// Aucun affichage optimiste : succès → relecture serveur ; échec → message, état inchangé.
    private func mesocycleAction(_ path: String, failure: String) async {
        mutationCount += 1
        lastSaveError = false
        defer { mutationCount = max(0, mutationCount - 1) }
        do {
            try await writer.mesocycle(path, [:])
        } catch {
            fail(failure, error)
            return
        }
        await loadMesocycle()
    }

    /// Après toute édition RÉUSSIE de la structure du programme actif : relit le volume
    /// serveur. Échec de la relecture ⇒ weeklyVolume = nil (« Indisponible »), jamais
    /// l'ancien chiffre. Programme consulté non actif : pas de volume de semaine.
    func refreshVolumeAfterEdit() async {
        guard !loadedProgramId.isEmpty, loadedProgramId == activeProgramId else { return }
        await loadWeeklyVolume()
    }

    func loadWeeklyVolume() async {
        do {
            weeklyVolume = try await WeeklyVolume.load(transport: transport)
            weeklyVolumeError = nil
        } catch {
            weeklyVolume = nil
            weeklyVolumeError = "Volume de la semaine indisponible — \(APIError.userMessage(for: error))"
        }
    }

    // MARK: - Chargement

    /// Hydratation atomique du payload /api/programme_data. Contrat : une seule
    /// séquence de mutations groupées. Clés absentes = valeurs par défaut, jamais
    /// crash. Testé par ProgrammeViewModelTests.
    func applyJSON(_ json: [String: Any]) {
        let incomingSchedule = (json["schedule"] as? [String: String]) ?? [:]
        if let raw = json["full_program"] as? [String: [String: Any]] {
            fullProgram = raw.mapValues { $0.compactMapValues { $0 as? String } }
        }
        inventory             = (json["inventory"] as? [String]) ?? []
        inventorySchemes      = (json["inventory_schemes"]  as? [String: String]) ?? [:]
        inventoryMuscleGroups = (json["inventory_muscle_groups"] as? [String: String]) ?? [:]
        inventoryIds          = (json["inventory_ids"] as? [String: String]) ?? [:]
        inventoryPatterns     = (json["inventory_patterns"] as? [String: String]) ?? [:]
        if let raw = json["inventory_1rm"] as? [String: Any] {
            inventoryOneRM = raw.compactMapValues { $0 as? Double }
        }
        if let order = json["exercise_order"] as? [String: [String]] {
            exerciseOrder = order
        }
        // json["session_order"] : lu par le backend mais plus consommé côté iOS
        // depuis D5 (l'ordre dérive du planning, cf. orderedSeances). Colonne SQL
        // conservée pour l'historique ; endpoint reorder_sessions orphelin.
        if let ss = json["exercise_supersets"] as? [String: [String: [String: Any]]] {
            var parsed: [String: [String: SupersetEntry]] = [:]
            for (seance, pairs) in ss {
                var seanceMap: [String: SupersetEntry] = [:]
                for (exName, entry) in pairs {
                    if let a = entry["A"] as? String, let b = entry["B"] as? String {
                        let r = entry["rest"] as? Int
                        seanceMap[exName] = SupersetEntry(a: a, b: b, rest: r)
                    }
                }
                parsed[seance] = seanceMap
            }
            exerciseSupersets = parsed
        }
        // Absent = aucune séance éditable par id (jamais d'ids périmés d'un autre programme).
        sessionRows = ((json["session_rows"] as? [String: [String: Any]]) ?? [:])
            .compactMapValues(SessionRows.init(json:))
        inventoryUnilateral = json["inventory_unilateral"] as? [String: Bool] ?? [:]
        inventoryTracking = json["inventory_tracking"] as? [String: String] ?? [:]
        sessionDurations = ((json["session_durations"] as? [String: [String: Any]]) ?? [:])
            .compactMapValues { d in
                guard let avg = d["avg_min"] as? Int, let n = d["n"] as? Int, avg > 0, n > 0 else { return nil }
                return (avg, n)
            }
        if let rawPrograms = json["programs"] as? [[String: Any]] {
            programs = rawPrograms.compactMap { d in
                guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
                return ProgramInfo(id: id, name: name)
            }
        }
        if json["current_program_id"] != nil {
            let loadedId = json["current_program_id"] as? String ?? ""
            loadedProgramId = loadedId
            if !userDidSelect { selectedProgramId = loadedId }
        }
        if json["active_program_id"] != nil {
            activeProgramId = json["active_program_id"] as? String ?? ""
        }
        if json["programs"] != nil, programs.isEmpty {
            selectedProgramId = ""
            userDidSelect = false
        } else if !programs.isEmpty,
           !programs.contains(where: { $0.id == selectedProgramId }),
           programs.contains(where: { $0.id == activeProgramId }) {
            selectedProgramId = activeProgramId
            userDidSelect = false
        }
        // Le planning global peut encore référencer les sessions de l'ancien
        // actif juste après un changement. Dans le contexte actif chargé, ces
        // références étrangères ne doivent jamais apparaître comme exécutables.
        schedule = loadedProgramId == activeProgramId
            ? incomingSchedule.mapValues { session in
                session == "Repos" || fullProgram[session] != nil ? session : "Repos"
            }
            : incomingSchedule
        if let sessions = json["all_sessions"] as? [String] {
            allSessions = sessions
        }
        // Cycle mésocycle serveur — nil-safe : null explicite ou clé absente = pas
        // de cycle démarré. iOS reader (mesocycleCard) affichera "Non démarré".
        cycleStartDate = json["cycle_start_date"] as? String
        // Semaine effective (programme actif seulement ; null sinon).
        effectiveWeek = Self.effectiveWeek(from: json)
        // Plus de refreshSessionOrder() : orderedSeances est computed. La vue s'y
        // resynchronise via .onChange (sync explicite VM ↔ vue, commit 1).
    }

    /// Local single-flight. Context/mutation notifications explicitly supersede
    /// a pending read; routine appearance/refresh callers share it.
    func loadData(programId: String? = nil, mode: LoadMode = .initial, invalidate: Bool = false) async {
        let date = DateFormatter.isoDate.string(from: now())
        let key = "\(programId.map { "selected:\($0)" } ?? "active"):\(date)"
        if !invalidate, let pendingLoad, pendingLoad.key == key {
            await pendingLoad.task.value
            return
        }
        pendingLoad?.task.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        let id = UUID()
        let task = Task { await self.performLoad(programId: programId, mode: mode, generation: generation) }
        pendingLoad = (id, key, task)
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if pendingLoad?.id == id { pendingLoad = nil }
    }

    private func performLoad(programId: String?, mode: LoadMode, generation: Int) async {
        let capturedDate = now()
        let date = DateFormatter.isoDate.string(from: now())
        func current() -> Bool {
            generation == loadGeneration && !Task.isCancelled && date == DateFormatter.isoDate.string(from: now())
        }
        // No placeholder or cache replay over an already coherent presentation.
        isLoading = loadedProgramId.isEmpty || (mode == .initial && programId != nil && programId != loadedProgramId)
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let url = try APIService.shared.buildURL(path: "/api/programme_data",
                queryItems: programId.map { [URLQueryItem(name: "program_id", value: $0)] } ?? [])
            // Planning du soir DU programme consulté (sinon celui de l'actif s'affichait).
            let eveningURL = try APIService.shared.buildURL(path: "/api/evening_schedule",
                queryItems: programId.map { [URLQueryItem(name: "program_id", value: $0)] } ?? [])
            // Independent reads, explicit task lifetimes (no async-let beta issue).
            let programmeRead = Task { try await self.read(url).0 }
            let eveningRead = Task { try await self.read(eveningURL).0 }
            let (data, eveningData) = try await withTaskCancellationHandler {
                defer { programmeRead.cancel(); eveningRead.cancel() }
                return try await (programmeRead.value, eveningRead.value)
            } onCancel: { programmeRead.cancel(); eveningRead.cancel() }
            guard current(), let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let currentId = json["current_program_id"] as? String,
                  let activeId = json["active_program_id"] as? String,
                  currentId == (programId ?? activeId) else { return }
            let evening = try JSONDecoder().decode([String: String].self, from: eveningData)
            let preview = try DayComposerLoader.preparationPreview(programme: data, evening: evening, date: capturedDate)
            var query = [URLQueryItem(name: "date", value: date), URLQueryItem(name: "program_id", value: activeId)]
            if let preview { query.append(URLQueryItem(name: "session_name", value: preview.morning.session)) }
            let weightsURL = try APIService.shared.buildURL(path: "/api/seance_data", queryItems: query)
            let morning = Task { try await self.read(weightsURL).0 }
            // Publish the whole planning replacement on MainActor, without an
            // intervening await.
            if loadedProgramId != currentId { programSuggestions = [:] }
            applyJSON(json)
            loadError = nil
            eveningSchedule = currentId == activeId ? evening.filter { fullProgram[$0.value] != nil } : evening
            planningRevision += 1
            isLoading = false
            if currentId == activeId { cache.save(data, for: "programme_data") }
            // No cancellation of this read by a disappearing refresh waiter.
            let morningData = try? await morning.value
            if let wData = morningData, current(),
               let wJson = try JSONSerialization.jsonObject(with: wData) as? [String: Any],
               let weights = wJson["weights"] as? [String: [String: Any]] {
                exerciseWeights = weights.compactMapValues { d in
                    (d["current_weight"] as? Double, d["last_reps"] as? String, d["last_logged"] as? String)
                }
            }
            // Volume de la semaine : programme ACTIF seulement (planning effectif).
            if current(), currentId == activeId { await loadWeeklyVolume(); await loadMesocycle() }
            else if current() { weeklyVolume = nil; weeklyVolumeError = nil; mesocycle = nil; mesocycleError = nil }
            if current() { await migrateLegacyCycleStartDateIfNeeded() }
        } catch {
            // Lecture remplacée par une plus récente / annulée : rien à signaler.
            guard current(), !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            // L'écran garde le dernier état connu, mais l'échec est visible.
            loadError = "Programme non rechargé — l'affichage peut être périmé. Tire vers le bas pour réessayer."
        }
    }

    func loadSuggestions() async {
        // Les suggestions backend suivent le programme actif. Ne jamais les
        // présenter dans l'éditeur d'un programme seulement consulté.
        guard loadedProgramId == activeProgramId else { return }
        // Guard anti-rafale : .task + onChange peuvent firer quasi-simultanément
        // à l'ouverture. Le remplissage progressif ci-dessous fait office de
        // sémaphore — dès la 1ère séance écrite, un loadSuggestions concurrent
        // trouve programSuggestions non vide et retourne. Reset : loadData(programId:)
        // sur switch de programme + invalidation cache (sessionLogged/programmeMutated).
        guard programSuggestions.isEmpty else { return }
        suggestionsError = nil
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        let dateStr = fmt.string(from: Date())
        let amNames = Set(schedule.values)
        let pmNames = Set(eveningSchedule.values)
        for seance in orderedSeances {
            // Slot réel de la séance : morning si planifiée AM (ou fallback
            // non-planifiée), evening si uniquement PM. AM gagne en cas
            // d'ambiguïté AM+PM, cohérent avec priorité 1 par nom du backend
            // (get_previous_session_by_name ignore session_type). "morning" en
            // dur cassait la précharge des séances PM neuves : mauvais slot en
            // workout_schedule.py (exos du matin chargés) + fallback historique
            // filtré sur le mauvais type.
            let sessionType: String = amNames.contains(seance) ? "morning"
                                    : pmNames.contains(seance) ? "evening"
                                    : "morning"
            do {
                let list = try await APIService.shared.fetchProgressionSuggestions(
                    date: dateStr, sessionType: sessionType, sessionName: seance
                )
                programSuggestions[seance] = Dictionary(uniqueKeysWithValues: list.map { ($0.exerciseName, $0) })
            } catch {
                if suggestionsError == nil {
                    suggestionsError = LoadError.from(error)?.message ?? "Hints progression indisponibles — réessaie."
                }
                programmeLogger.error("fetchProgressionSuggestions: \(error, privacy: .public)")
            }
        }
    }

    // MARK: - Mutations — wrapper
    //
    // Deux chemins d'écriture coexistent volontairement — contrats distincts,
    // pas un doublon accidentel :
    //
    //  - postProgramme : renvoie true si persisté ; sur échec pose
    //    mutationError (message explicite) et l'appelant n'applique pas — ou
    //    annule — sa mutation locale. Jamais d'affichage optimiste sans retour
    //    arrière.
    //  - postProgrammeThrowing (raw) : propage l'erreur (addExercises, qui
    //    agrège les échecs d'un lot).

    private func postProgrammeThrowing(_ body: [String: Any]) async throws {
        var enrichedBody = body
        if !selectedProgramId.isEmpty, enrichedBody["program_id"] == nil {
            enrichedBody["program_id"] = selectedProgramId
        }
        try await writer.programme(enrichedBody)
    }

    /// true = persisté. false = échec : `mutationError` porte le message, l'appelant
    /// n'applique pas (ou annule) sa mutation locale.
    @discardableResult
    private func postProgramme(_ body: [String: Any], failure: String) async -> Bool {
        mutationCount += 1
        lastSaveError = false
        defer { mutationCount = max(0, mutationCount - 1) }
        do {
            try await postProgrammeThrowing(body)
            return true
        } catch {
            fail(failure, error)
            return false
        }
    }

    private func fail(_ message: String, _ error: Error) {
        lastSaveError = true
        lastSaveErrorIsNetwork = error is URLError
        // 404 = l'écran montrait un état que le serveur n'a plus ; la relecture suit.
        if case APIError.serverError(404, _) = error {
            mutationError = "\(message) : affichage périmé — rechargé."
        } else {
            mutationError = "\(message) — \(error.localizedDescription)"
        }
    }

    /// Après TOUTE modification de Structure, réussie ou non : relecture du programme
    /// depuis le serveur (source unique — l'écran ne garde jamais un état local périmé),
    /// puis volume de la semaine si l'écriture a réussi.
    private func reloadStructure(succeeded: Bool) async {
        await loadData(programId: loadedProgramId.isEmpty ? nil : loadedProgramId, mode: .refresh, invalidate: true)
        if succeeded { await refreshVolumeAfterEdit() }
    }

    // MARK: - Lot 5 : écriture du planning effectif (relecture après succès ou échec)

    func planningWrite(_ body: [String: Any], failure: String) async -> Bool {
        mutationCount += 1
        lastSaveError = false
        defer { mutationCount = max(0, mutationCount - 1) }
        var ok = true
        do {
            _ = try await writer.planning(body)
        } catch {
            fail(failure, error)
            ok = false
        }
        await reloadStructure(succeeded: ok)
        return ok
    }

    // MARK: - Mutations planning

    /// Assignation de créneau en attente de confirmation : elle modifie le planning HEBDO
    /// (toutes les semaines). Rien n'est écrit avant `confirmAssignment` (incident
    /// 2026-12-01 : un « décalage de semaine » avait remplacé Pull A pour toujours).
    struct PendingAssignment: Equatable {
        let day: String
        let evening: Bool
        let seance: String?
        static let title = "S'applique à toutes les semaines"
        var message: String {
            let names = ["Lun": "lundi", "Mar": "mardi", "Mer": "mercredi", "Jeu": "jeudi",
                         "Ven": "vendredi", "Sam": "samedi", "Dim": "dimanche"]
            let what = seance.map { "« \(SessionNameFormat.display($0)) »" } ?? "repos"
            return "Chaque \(names[day] ?? day) \(evening ? "soir" : "matin") : \(what). Ce changement modifie ton planning de toutes les semaines."
        }
    }
    @Published private(set) var pendingAssignment: PendingAssignment?

    func requestAssignment(day: String, evening: Bool, seance: String?) {
        pendingAssignment = PendingAssignment(day: day, evening: evening, seance: seance)
    }

    func cancelAssignment() { pendingAssignment = nil }

    /// `pending` est passé explicitement : l'alerte remet sa présentation à faux (donc
    /// cancelAssignment) avant que la tâche d'écriture ne s'exécute.
    func confirmAssignment(_ pending: PendingAssignment) async {
        pendingAssignment = nil
        if pending.evening {
            await assignEvening(day: pending.day, seance: pending.seance)
        } else {
            await assignMorning(day: pending.day, seance: pending.seance)
        }
    }

    /// Assigne (ou vide si nil) le créneau du matin de `day`. Échec → le créneau
    /// revient à sa valeur d'avant + message.
    func assignMorning(day: String, seance: String?) async {
        let previous = schedule[day]
        schedule[day] = seance ?? "Repos"
        do {
            // Programme CONSULTÉ (Structure peut éditer un programme non actif).
            guard !loadedProgramId.isEmpty else { throw APIError.serverError(-1, "aucun programme chargé") }
            try await writer.morning(schedule, loadedProgramId)
            await refreshVolumeAfterEdit()
        } catch {
            schedule[day] = previous
            fail("Créneau du matin (\(day)) non enregistré", error)
        }
    }

    /// Assigne (ou vide si nil) le créneau du soir de `day`. Même contrat.
    func assignEvening(day: String, seance: String?) async {
        let previous = eveningSchedule[day]
        eveningSchedule[day] = seance
        do {
            guard !loadedProgramId.isEmpty else { throw APIError.serverError(-1, "aucun programme chargé") }
            try await writer.evening(eveningSchedule, loadedProgramId)
            await refreshVolumeAfterEdit()
        } catch {
            eveningSchedule[day] = previous
            fail("Créneau du soir (\(day)) non enregistré", error)
        }
    }

    /// Écrit programs.cycle_start_date serveur puis met à jour l'état local.
    /// Optimiste + rollback sur throw — cohérent avec les autres save*.
    func saveCycleStartDate(_ date: String) async {
        let previous = cycleStartDate
        cycleStartDate = date
        do {
            let programId = loadedProgramId.isEmpty ? nil : loadedProgramId
            try await APIService.shared.saveCycleStartDate(date, programId: programId)
        } catch {
            cycleStartDate = previous
            lastSaveError = true
        }
    }

    /// Migration one-shot du @AppStorage local "periodisation_start" vers le
    /// serveur (programs.cycle_start_date). Le local gagne sur le serveur SI il
    /// existe et diverge — préserve la date que Vince avait fixée sur son
    /// iPhone avant le passage à la source serveur. Après POST succès, la clé
    /// legacy est supprimée. En cas d'échec réseau, retente au prochain load.
    /// À retirer une fois la migration confirmée (~mi-2027).
    private func migrateLegacyCycleStartDateIfNeeded() async {
        let defaults = UserDefaults.standard
        guard let localCache = defaults.string(forKey: "periodisation_start"),
              !localCache.isEmpty,
              localCache != cycleStartDate else { return }
        let priorErr = lastSaveError
        await saveCycleStartDate(localCache)
        if !lastSaveError {
            defaults.removeObject(forKey: "periodisation_start")
        }
        lastSaveError = priorErr  // ne pas polluer le chip toolbar avec la migration
    }

    // MARK: - Mutations séance

    /// true = séance créée côté serveur ET ajoutée à l'écran. Rien d'affiché sinon.
    @discardableResult
    func createSeance(name: String) async -> Bool {
        var body: [String: Any] = ["action": "create_seance", "jour": name]
        if !selectedProgramId.isEmpty { body["program_id"] = selectedProgramId }
        guard await postProgramme(body, failure: "Séance « \(name) » non créée") else {
            await reloadStructure(succeeded: false); return false
        }
        fullProgram[name] = [:]
        exerciseOrder[name] = []
        await reloadStructure(succeeded: true)
        return true
    }

    // saveSessionOrder supprimé D5 — l'ordre des séances dérive du planning
    // (cf. orderedSeances). Le backend reorder_sessions reste orphelin (dead
    // code documenté) pour une passe hygiène future.

    // MARK: - Mutations programme

    func createProgram(name: String) async {
        do {
            let pid = try await APIService.shared.createProgram(name: name)
            let p = ProgramInfo(id: pid, name: name)
            programs.append(p)
            selectedProgramId = pid
            userDidSelect = true
            fullProgram = [:]
            exerciseOrder = [:]
        } catch {
            lastSaveError = true
        }
    }

    func setActiveProgramme() async {
        guard !selectedProgramId.isEmpty else { return }
        isSettingActive = true
        defer { isSettingActive = false }
        do {
            try await APIService.shared.setActiveProgram(id: selectedProgramId)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                activeProgramId = selectedProgramId
            }
            // Réhydrate immédiatement le contenu actif et filtre les anciennes
            // références du planning global qui appartenaient à l'actif précédent.
            await loadData(programId: selectedProgramId)
            await loadSuggestions()
        } catch {
            lastSaveError = true
        }
    }

    func renameProgram(id: String, name: String) async {
        do {
            try await APIService.shared.renameProgram(id: id, name: name)
            if let idx = programs.firstIndex(where: { $0.id == id }) {
                programs[idx] = ProgramInfo(id: id, name: name)
            }
        } catch {
            lastSaveError = true
        }
    }

    /// Copie affichée tout de suite (non active) ; relecture serveur.
    func duplicateProgram(id: String) async {
        do {
            let newId = try await APIService.shared.duplicateProgram(id: id)
            userDidSelect = true
            selectedProgramId = newId
            await loadData(programId: newId, mode: .refresh, invalidate: true)
            showSaveSuccess("Programme dupliqué")
        } catch {
            fail("Programme non dupliqué", error)
        }
    }

    func deleteProgram(id: String) async {
        do {
            try await APIService.shared.deleteProgram(id: id)
            programs.removeAll { $0.id == id }
            if selectedProgramId == id { selectedProgramId = programs.first?.id ?? "" }
            await loadData(programId: selectedProgramId.isEmpty ? nil : selectedProgramId)
        } catch {
            fail("Programme non supprimé", error)
        }
    }

    // MARK: - Toast success

    func showSaveSuccess(_ msg: String) {
        withAnimation { saveSuccessMsg = msg }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation { self.saveSuccessMsg = nil }
        }
    }
}


// MARK: - Lot 5 : écran Semaine (lecture = semaine effective serveur ; écritures =
// /api/planning_change ; jamais d'affichage optimiste : relecture après chaque écriture).

struct WeekRow: Equatable, Identifiable {
    let date: String
    let day: String          // « Lun »…
    let evening: Bool
    /// Séance affichée : jour passé fait = séance réellement faite ; sinon séance effective.
    let session: String?
    let exerciseCount: Int?
    let isToday: Bool
    let isPast: Bool
    /// Jour passé où une séance a été enregistrée sur ce créneau → coche « Faite ».
    let isDone: Bool
    /// Créneau modifié par un changement daté → étiquette « Cette semaine ».
    let isModifiedThisWeek: Bool
    /// Jour futur ou aujourd'hui sans séries enregistrées, avec une séance.
    let canMove: Bool
    /// Aujourd'hui (sans séries) ou jour futur, repos compris : séance au choix.
    let canChoose: Bool
    var id: String { "\(date)-\(evening ? "pm" : "am")" }
    var slot: String { evening ? "evening" : "morning" }
}

/// « Choisir la séance » d'un créneau daté — règles communes aux écrans Semaine et Séance.
struct SessionChoice: Identifiable, Equatable {
    static let rest = "Repos"
    let date: String
    let evening: Bool
    /// Séance actuelle du créneau ; nil = repos.
    let current: String?
    /// Séances du programme actif.
    let sessions: [String]
    /// nil = semaine non chargée (le doublon n'est alors pas vérifiable : dit tel quel).
    let week: EffectiveWeek?
    let today: String
    var allowsRest = true

    var id: String { "\(date)-\(evening)" }
    var options: [String] { sessions.filter { $0 != Self.rest } + (allowsRest ? [Self.rest] : []) }

    var dayLabel: String {
        let key = DateFormatter.isoDate.date(from: date).map { TrainingDoctrine.dayName(on: $0) } ?? ""
        return (ProgrammeViewModel.dayNamesFR[key] ?? date) + (evening ? " soir" : "")
    }

    /// Effet du choix, en clair : la séance remplacée n'est jamais replacée.
    func preview(_ option: String) -> String {
        let day = dayLabel
        let old = current.map { SessionNameFormat.display($0) }
        if option == Self.rest {
            return "\(day.capitalizedFirst) devient un jour de repos."
                + (old.map { " \($0) n'est pas replacée ailleurs." } ?? "")
        }
        let new = SessionNameFormat.display(option)
        guard let old else { return "\(new) est ajoutée \(day)." }
        return "\(new) remplace \(old) \(day). \(old) n'est pas replacée ailleurs."
    }

    /// Avertissement si la séance est déjà ailleurs dans la même semaine (lun → dim) ; nil sinon.
    func duplicateWarning(_ option: String) -> String? {
        guard option != Self.rest else { return nil }
        guard let days = week?.days, let index = days.firstIndex(where: { $0.date == date }) else {
            return "Semaine non chargée : impossible de vérifier si cette séance est déjà prévue un autre jour."
        }
        let monday = index - index % 7
        let found = days[monday..<min(monday + 7, days.count)].flatMap { day in
            [(false, day.morning), (true, day.evening)].compactMap { isEvening, slot -> String? in
                guard day.date != date || isEvening != evening,
                      ProgrammeViewModel.displayedSession(slot, date: day.date, today: today) == option else { return nil }
                let name = (ProgrammeViewModel.dayNamesFR[day.day] ?? day.day) + (isEvening ? " soir" : "")
                guard day.date < today, let done = slot.done else { return name }
                return name + (done ? " (faite)" : " (pas faite)")
            }
        }
        return found.isEmpty ? nil
            : "\(SessionNameFormat.display(option)) est déjà dans ta semaine : \(found.joined(separator: ", "))."
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Portée d'un déplacement. Défaut : cette semaine seulement (changement daté).
enum MoveScope: Equatable {
    case thisWeek, allWeeks
    static let `default` = MoveScope.thisWeek
}

struct ShiftWeekPreview: Decodable, Equatable {
    struct Day: Decodable, Equatable {
        let date: String
        let day: String
        let morning: String?
        let evening: String?
    }
    let start: String
    let overflow: Bool
    let candidates: [Day]
    /// nil tant que la séance à sauter n'est pas choisie (débordement).
    let days: [Day]?
}

extension ProgrammeViewModel {
    static let dayNamesFR = ["Lun": "lundi", "Mar": "mardi", "Mer": "mercredi", "Jeu": "jeudi",
                             "Ven": "vendredi", "Sam": "samedi", "Dim": "dimanche"]

    var todayISO: String { DateFormatter.isoDate.string(from: now()) }

    /// Les 7 jours (lun → dim) de la semaine courante de la semaine effective.
    var currentWeekDays: [EffectiveDay] { Array(effectiveWeek?.days.prefix(7) ?? []) }

    /// Séance affichée d'un créneau — règle UNIQUE (écran Semaine, feuilles) : jour passé
    /// fait = séance réellement faite (actual) ; sinon séance effective.
    nonisolated static func displayedSession(_ slot: EffectiveSlot, date: String, today: String) -> String? {
        date < today && slot.done == true ? (slot.actual ?? slot.session) : slot.session
    }

    func displayedSession(day: EffectiveDay, evening: Bool) -> String? {
        Self.displayedSession(evening ? day.evening : day.morning, date: day.date, today: todayISO)
    }

    /// Lignes de l'écran Semaine. Soir : seulement s'il est planifié (ou fait).
    static func weekRows(days: [EffectiveDay], today: String, program: [String: [String: String]]) -> [WeekRow] {
        days.flatMap { day -> [WeekRow] in
            [(false, day.morning), (true, day.evening)].compactMap { evening, slot in
                let isPast = day.date < today
                let isDone = isPast && slot.done == true
                let shown = displayedSession(slot, date: day.date, today: today)
                if evening && shown == nil { return nil }
                let started = day.date == today && slot.done == true
                return WeekRow(date: day.date, day: day.day, evening: evening, session: shown,
                               exerciseCount: shown.flatMap { program[$0]?.count },
                               isToday: day.date == today, isPast: isPast, isDone: isDone,
                               isModifiedThisWeek: slot.modified,
                               canMove: !isPast && !started && slot.session != nil,
                               canChoose: !isPast && !started)
            }
        }
    }

    var weekRows: [WeekRow] { Self.weekRows(days: currentWeekDays, today: todayISO, program: fullProgram) }

    /// Jours de la semaine courante modifiés par un changement daté (bandeau + Rétablir).
    var modifiedDaysThisWeek: [EffectiveDay] {
        currentWeekDays.filter { $0.morning.modified || $0.evening.modified }
    }

    static func modifiedSummary(_ days: [EffectiveDay]) -> String {
        let names = days.map { dayNamesFR[$0.day] ?? $0.day }
        guard let first = names.first else { return "" }
        let list = names.count == 1 ? first : names.dropLast().joined(separator: ", ") + " et " + names.last!
        return (list.prefix(1).uppercased() + list.dropFirst()) + (names.count == 1 ? " modifié" : " modifiés")
            + " par rapport à ton programme."
    }

    /// Résumé volume : « N au-dessus, N en dessous » (statut serveur, muscles suivis).
    static func volumeSummary(_ volume: WeeklyVolume) -> String {
        let above = volume.muscles.filter { $0.tracked && $0.status == .above }.count
        let below = volume.muscles.filter { $0.tracked && $0.status == .below }.count
        return "\(above) au-dessus, \(below) en dessous"
    }

    // MARK: Déplacer

    /// Séance effective d'un créneau de la semaine courante.
    func effectiveSession(date: String, evening: Bool) -> String? {
        currentWeekDays.first { $0.date == date }.flatMap { evening ? $0.evening.session : $0.morning.session }
    }

    /// Aperçu en clair de l'effet d'un déplacement.
    func movePreview(from row: WeekRow, to date: String) -> String {
        guard let session = row.session else { return "" }
        let target = currentWeekDays.first { $0.date == date }
        let targetName = Self.dayNamesFR[target?.day ?? ""] ?? date
        let sourceName = Self.dayNamesFR[row.day] ?? row.day
        let name = SessionNameFormat.display(session)
        if let other = effectiveSession(date: date, evening: row.evening) {
            return "\(name) passe au \(targetName) et \(SessionNameFormat.display(other)) au \(sourceName)."
        }
        return "\(name) passe au \(targetName) ; le \(sourceName) devient un jour de repos."
    }

    /// Pourquoi un jour cible n'est pas sélectionnable (mention courte), nil s'il l'est.
    func moveTargetBlock(for row: WeekRow, day: EffectiveDay) -> String? {
        if day.date == row.date { return "séance actuelle" }
        if day.date < todayISO { return "passé" }
        let slot = row.evening ? day.evening : day.morning
        if day.date == todayISO && slot.done == true { return "séries enregistrées" }
        return nil
    }

    /// Corps de la requête : échange si le jour cible a une séance, sinon déplacement.
    func moveBody(from row: WeekRow, to date: String, allWeeks: Bool) -> [String: Any] {
        let a: [String: Any] = ["date": row.date, "slot": row.slot]
        let b: [String: Any] = ["date": date, "slot": row.slot]
        let swap = effectiveSession(date: date, evening: row.evening) != nil
        return swap ? ["action": "swap", "a": a, "b": b, "scope": allWeeks ? "always" : "week"]
                    : ["action": "move", "from": a, "to": b, "scope": allWeeks ? "always" : "week"]
    }

    @discardableResult
    func move(from row: WeekRow, to date: String, allWeeks: Bool) async -> Bool {
        await planningWrite(moveBody(from: row, to: date, allWeeks: allWeeks),
                            failure: "\(SessionNameFormat.display(row.session ?? "")) non déplacée")
    }

    // MARK: Choisir la séance

    func sessionChoice(for row: WeekRow) -> SessionChoice {
        SessionChoice(date: row.date, evening: row.evening, current: row.session,
                      sessions: orderedSeances, week: effectiveWeek, today: todayISO)
    }

    /// Écrit CE créneau seulement (aucun autre jour déplacé). nil = enregistré, sinon message d'échec.
    func choose(_ session: String?, for choice: SessionChoice) async -> String? {
        let ok = await planningWrite(
            APIService.sessionChange(date: choice.date, evening: choice.evening, session: session),
            failure: "\(choice.dayLabel.capitalizedFirst) non modifié")
        return ok ? nil : (mutationError ?? "Planning non enregistré")
    }

    @discardableResult
    func restoreWeek() async -> Bool {
        await planningWrite(["action": "restore_week"], failure: "Semaine non rétablie")
    }

    // MARK: Décaler la semaine

    /// Aperçu serveur (dry_run, rien d'écrit). nil + message en cas d'échec.
    func shiftWeekPreview(skip: String? = nil) async -> ShiftWeekPreview? {
        var body: [String: Any] = ["action": "shift_week", "dry_run": true]
        if let skip { body["skip"] = skip }
        do {
            return try JSONDecoder().decode(ShiftWeekPreview.self, from: try await writer.planning(body))
        } catch {
            fail("Aperçu du décalage indisponible", error)
            return nil
        }
    }

    /// Aperçu lisible : une ligne par créneau qui change (« Mercredi : Legs A → repos »).
    func shiftPreviewLines(_ preview: ShiftWeekPreview) -> [String] {
        guard let days = preview.days else { return [] }
        func label(_ s: String?) -> String { s.map { SessionNameFormat.display($0) } ?? "repos" }
        return days.flatMap { after -> [String] in
            let before = currentWeekDays.first { $0.date == after.date }
            let name = (Self.dayNamesFR[after.day] ?? after.day).capitalized
            return [("", before?.morning.session, after.morning), (" soir", before?.evening.session, after.evening)]
                .compactMap { suffix, old, new in
                    old == new ? nil : "\(name)\(suffix) : \(label(old)) → \(label(new))"
                }
        }
    }

    @discardableResult
    func shiftWeek(skip: String?) async -> Bool {
        var body: [String: Any] = ["action": "shift_week"]
        if let skip { body["skip"] = skip }
        return await planningWrite(body, failure: "Semaine non décalée")
    }
}

// MARK: - Lot 6 : séances et lignes d'exercice identifiées

/// Ligne d'exercice d'une séance = program_block_exercises.id. Toute écriture l'identifie
/// par `id` (et la séance par `SessionRows.sessionId`), jamais par nom.
struct ProgramRow: Equatable, Identifiable {
    let id: String
    let exercise: String
    let scheme: String
    var restSeconds: Int? = nil
    var rirMin: Int? = nil
    var rirMax: Int? = nil
    var isOptional = false
    var supersetGroup: String? = nil
    var supersetPosition: Int? = nil
    /// Repos après le tour du superset (s) ; nil = défaut de l'app (SupersetRest).
    var restAfterSuperset: Int? = nil
    /// exercises.id (lecture seule) — composés de la rampe RIR.
    var exerciseId: String? = nil
}

extension ProgramRow {
    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, let exercise = json["exercise"] as? String else { return nil }
        func int(_ key: String) -> Int? { (json[key] as? NSNumber)?.intValue }
        self.init(id: id, exercise: exercise, scheme: json["scheme"] as? String ?? "",
                  restSeconds: int("rest_seconds"), rirMin: int("target_rir_min"), rirMax: int("target_rir_max"),
                  isOptional: json["is_optional"] as? Bool ?? false,
                  supersetGroup: json["superset_group"] as? String, supersetPosition: int("superset_position"),
                  restAfterSuperset: int("rest_after_superset"), exerciseId: json["exercise_id"] as? String)
    }

    /// « 3 × 5-8 · repos 3:00 · RIR 1-2 » (repos / RIR omis s'ils ne sont pas fixés).
    var summary: String { summary(cycle: nil) }

    /// Idem, RIR décalé selon la semaine du mésocycle (« S3 · RIR 0-1 ») ; prescription inchangée.
    func summary(cycle: RirRamp.Cycle?) -> String {
        var parts = [scheme.replacing(#/^\s*(\d+)\s*[xX×]\s*/#, maxReplacements: 1) { "\($0.1) × " }]
        if let rest = restSeconds { parts.append("repos \(ProgramRow.clock(rest))") }
        if let r = RirRamp.adjust(exercise, id: exerciseId, rirMin, rirMax, cycle: cycle),
           let rir = ProgramRow.rirLabel(r.lo, r.hi) {
            parts.append([r.prefix, "RIR \(rir)"].compactMap { $0 }.joined(separator: " · "))
        }
        return parts.joined(separator: " · ")
    }

    static func clock(_ seconds: Int) -> String { "\(seconds / 60):\(String(format: "%02d", seconds % 60))" }

    static func rirLabel(_ lo: Int?, _ hi: Int?) -> String? {
        guard let lo, let hi else { return nil }
        return lo == hi ? "\(lo)" : "\(lo)-\(hi)"
    }
}

struct SessionRows: Equatable {
    let sessionId: String
    let rows: [ProgramRow]
    /// heavy|moderate|light|recovery (migration 120) ; nil = payload sans type.
    var sessionType: String? = nil

    /// Valeurs acceptées par session_edit.SESSION_TYPES, libellé affiché.
    static let types: [(id: String, label: String)] =
        [("heavy", "Lourde"), ("moderate", "Modérée"), ("light", "Légère"), ("recovery", "Récupération")]
}

extension SessionRows {
    init?(json: [String: Any]) {
        guard let id = json["session_id"] as? String else { return nil }
        self.init(sessionId: id, rows: ((json["rows"] as? [[String: Any]]) ?? []).compactMap(ProgramRow.init(json:)),
                  sessionType: json["session_type"] as? String)
    }
}

/// Séries × reps des steppers ; schéma canonique identique au serveur (session_edit.canonical_scheme).
struct SchemeParts: Equatable {
    static let maxSets = 12, maxReps = 50
    var sets: Int
    var repMin: Int
    var repMax: Int

    /// nil = schéma non éditable aux steppers (« 3x30s », « 1xmax »…) : affiché tel quel.
    init?(_ scheme: String) {
        guard let m = scheme.wholeMatch(of: #/\s*(\d+)\s*[xX×]\s*(\d+)(?:\s*-\s*(\d+))?\s*/#),
              let sets = Int(m.1), let lo = Int(m.2) else { return nil }
        self.init(sets: sets, repMin: lo, repMax: m.3.flatMap { Int($0) } ?? lo)
    }

    init(sets: Int, repMin: Int, repMax: Int) {
        self.sets = sets; self.repMin = repMin; self.repMax = repMax
    }

    var canonical: String { repMin == repMax ? "\(sets)x\(repMin)" : "\(sets)x\(repMin)-\(repMax)" }

    /// Bornes du serveur : séries 1…12, reps 1…50, min ≤ max (le stepper ne sort jamais de là).
    func adjusted(sets ds: Int = 0, repMin dlo: Int = 0, repMax dhi: Int = 0) -> SchemeParts {
        var next = self
        next.sets = min(max(sets + ds, 1), Self.maxSets)
        next.repMin = min(max(repMin + dlo, 1), Self.maxReps)
        next.repMax = min(max(repMax + dhi, 1), Self.maxReps)
        if dlo != 0 { next.repMax = max(next.repMax, next.repMin) }
        if dhi != 0 { next.repMin = min(next.repMin, next.repMax) }
        return next
    }
}

/// Valeurs en cours d'édition d'une ligne (steppers). `updateBody` n'envoie que ce qui change.
struct RowDraft: Equatable {
    static let restStep = 15, restMax = 600, rirMax = 5
    var scheme: SchemeParts?
    var restSeconds: Int?
    var rirMin: Int?
    var rirMax: Int?

    init(_ row: ProgramRow) {
        scheme = SchemeParts(row.scheme)
        restSeconds = row.restSeconds
        rirMin = row.rirMin
        rirMax = row.rirMax
    }

    /// Repos non fixé (bibliothèque) : le premier appui part du repos par défaut.
    mutating func stepRest(_ direction: Int) {
        let base = restSeconds ?? SupersetRest.defaultSeconds
        restSeconds = min(max(base + direction * Self.restStep, Self.restStep), Self.restMax)
    }

    /// Décale la plage RIR en gardant son écart (0…5). Sans cible : + crée « 0-1 ».
    mutating func stepRIR(_ direction: Int) {
        guard let lo = rirMin, let hi = rirMax else {
            if direction > 0 { rirMin = 0; rirMax = 1 }
            return
        }
        let shift = direction > 0 ? min(1, Self.rirMax - hi) : max(-1, -lo)
        rirMin = lo + shift
        rirMax = hi + shift
    }
}

/// Unité affichée : un exercice seul ou un superset (membres consécutifs du même groupe).
struct RowUnit: Equatable, Identifiable {
    let rows: [ProgramRow]
    var id: String { rows[0].id }
    var isSuperset: Bool { rows.count > 1 }
    var isBonus: Bool { rows.allSatisfy(\.isOptional) }
    /// Repos après le tour réglé (nil = défaut, comme la Séance : SupersetRest.secondMemberRest).
    var supersetRest: Int? { rows.lazy.compactMap(\.restAfterSuperset).first }
}

extension ProgrammeViewModel {
    static func units(_ rows: [ProgramRow]) -> [RowUnit] {
        var out: [[ProgramRow]] = []
        for row in rows {
            if let group = row.supersetGroup, let last = out.last?.last, last.supersetGroup == group {
                out[out.count - 1].append(row)
            } else {
                out.append([row])
            }
        }
        return out.map(RowUnit.init(rows:))
    }

    /// (Essentiels, Bonus) dans l'ordre serveur.
    func sections(_ seance: String) -> (essentials: [RowUnit], bonus: [RowUnit]) {
        let all = Self.units(sessionRows[seance]?.rows ?? [])
        return (all.filter { !$0.isBonus }, all.filter(\.isBonus))
    }

    /// Jours habituels (planning hebdo, matin ou soir), Lun → Dim. Programme actif seulement.
    func usualDays(_ seance: String) -> [String] {
        TrainingDoctrine.dayNames.filter { schedule[$0] == seance || eveningSchedule[$0] == seance }
    }

    /// « Pectoraux · Épaules · Triceps » : 3 groupes doctrinaux max, ordre d'apparition.
    func muscleSummary(_ seance: String) -> String {
        var seen: [String] = []
        for row in sessionRows[seance]?.rows ?? [] {
            guard let db = inventoryMuscleGroups[row.exercise],
                  let group = TrainingDoctrine.doctrinalMuscleGroup(for: db), !seen.contains(group) else { continue }
            seen.append(group)
        }
        return seen.prefix(3).joined(separator: " · ")
    }

    /// « 7 exercices + 2 bonus · ≈ 55 min ». Durée = essentiels seulement, forfait du Day
    /// Composer (40 s par série + repos fixé, sinon repos par défaut) : indicatif.
    func sessionSummary(_ seance: String) -> String {
        let (essentials, bonus) = sections(seance)
        let count = essentials.reduce(0) { $0 + $1.rows.count }
        let bonusCount = bonus.reduce(0) { $0 + $1.rows.count }
        var text = count == 1 ? "1 exercice" : "\(count) exercices"
        if bonusCount > 0 { text += " + \(bonusCount) bonus" }
        if let duration = durationLabel(seance) { text += " · \(duration)" }
        return text
    }

    /// Durée réelle si mesurée : « ~44 min en moyenne » (+ « (N séance[s]) » si N < 3) ;
    /// sinon l'estimation « ≈ 30 min estimé » (essentiels seulement) ; nil si rien d'estimable.
    func durationLabel(_ seance: String) -> String? {
        if let real = sessionDurations[seance] {
            let m = real.avgMin
            let time = m < 60 ? "\(m) min" : "\(m / 60) h \(String(format: "%02d", m % 60))"
            let count = real.n < 3 ? " (\(real.n) séance\(real.n > 1 ? "s" : ""))" : ""
            return "~\(time) en moyenne\(count)"
        }
        let seconds = DayComposerDuration.sessionSeconds(sections(seance).essentials.map(durationBlock))
        return seconds > 0 ? DayComposerDuration.totalLabel(seconds) + " estimé" : nil
    }

    /// Même formule que la Séance (DayComposerDuration). Pas de prescription du jour ici :
    /// le Programme montre le plan, les séries viennent du schéma.
    func durationBlock(_ unit: RowUnit) -> DayComposerDuration.Block {
        let sets = unit.rows.map {
            ExerciseCalculator.effectiveSetsCount(scheme: $0.scheme, prescription: nil,
                                                  tracking: inventoryTracking[$0.exercise] ?? "reps") ?? 0
        }
        return DayComposerDuration.block(sets: sets, unilateral: unit.rows.map { inventoryUnilateral[$0.exercise] ?? false },
                                         rest: unit.isSuperset ? unit.supersetRest : unit.rows[0].restSeconds,
                                         superset: unit.isSuperset)
    }

    /// « Lier au suivant » : la ligne suivante (ordre serveur, que le serveur lie) est dans la
    /// même section et aucune des deux n'est déjà en superset.
    func canLinkNext(_ row: ProgramRow, in seance: String) -> Bool {
        guard let rows = sessionRows[seance]?.rows, let i = rows.firstIndex(of: row), i + 1 < rows.count else { return false }
        let next = rows[i + 1]
        return row.supersetGroup == nil && next.supersetGroup == nil && row.isOptional == next.isOptional
    }

    // MARK: Écritures par identifiant (POST puis relecture du programme, succès ou échec)

    static func updateBody(sessionId: String, row: ProgramRow, draft: RowDraft) -> [String: Any]? {
        var body: [String: Any] = ["action": "session_row_update", "session_id": sessionId, "row_id": row.id]
        if let parts = draft.scheme, parts != SchemeParts(row.scheme) {
            body["sets"] = parts.sets; body["rep_min"] = parts.repMin; body["rep_max"] = parts.repMax
        }
        if draft.restSeconds != row.restSeconds { body["rest_seconds"] = draft.restSeconds ?? NSNull() }
        if draft.rirMin != row.rirMin || draft.rirMax != row.rirMax {
            body["target_rir_min"] = draft.rirMin ?? NSNull()
            body["target_rir_max"] = draft.rirMax ?? NSNull()
        }
        return body.count > 3 ? body : nil
    }

    private func sessionEdit(_ seance: String, _ fields: [String: Any], failure: String) async -> Bool {
        guard let sid = sessionRows[seance]?.sessionId else {
            lastSaveError = true
            lastSaveErrorIsNetwork = false
            mutationError = "\(failure) : séance sans identifiant — recharge."
            await reloadStructure(succeeded: false)
            return false
        }
        let ok = await postProgramme(fields.merging(["session_id": sid]) { a, _ in a }, failure: failure)
        await reloadStructure(succeeded: ok)
        return ok
    }

    @discardableResult
    func updateRow(_ seance: String, _ row: ProgramRow, draft: RowDraft) async -> Bool {
        guard let sid = sessionRows[seance]?.sessionId,
              let body = Self.updateBody(sessionId: sid, row: row, draft: draft) else { return false }
        return await sessionEdit(seance, body, failure: "« \(row.exercise) » non modifié")
    }

    @discardableResult
    func setBonus(_ seance: String, _ row: ProgramRow, _ isOptional: Bool) async -> Bool {
        await sessionEdit(seance, ["action": "session_row_update", "row_id": row.id, "is_optional": isOptional],
                          failure: "« \(row.exercise) » non modifié")
    }

    @discardableResult
    func removeRow(_ seance: String, _ row: ProgramRow) async -> Bool {
        await sessionEdit(seance, ["action": "session_row_remove", "row_id": row.id],
                          failure: "« \(row.exercise) » n'a pas pu être retiré")
    }

    /// Cette séance seulement ; schéma, repos, RIR, bonus et superset gardés (serveur).
    @discardableResult
    func replaceRow(_ seance: String, _ row: ProgramRow, with exercise: String) async -> Bool {
        await sessionEdit(seance, ["action": "session_row_replace", "row_id": row.id, "exercise": exercise],
                          failure: "« \(row.exercise) » non remplacé")
    }

    /// Ordre affiché (Essentiels puis Bonus) → toutes les lignes de la séance, par id.
    @discardableResult
    func reorder(_ seance: String, essentials: [RowUnit], bonus: [RowUnit]) async -> Bool {
        let ids = (essentials + bonus).flatMap { $0.rows.map(\.id) }
        guard ids != sessionRows[seance]?.rows.map(\.id) else { return true }
        return await sessionEdit(seance, ["action": "session_rows_reorder", "row_ids": ids],
                                 failure: "Nouvel ordre non enregistré")
    }

    /// Déplacement d'un cran dans sa section (actions VoiceOver « Monter » / « Descendre »).
    @discardableResult
    func move(_ seance: String, unit: RowUnit, by offset: Int) async -> Bool {
        var (essentials, bonus) = sections(seance)
        func shift(_ list: inout [RowUnit]) -> Bool {
            guard let i = list.firstIndex(of: unit), list.indices.contains(i + offset) else { return false }
            list.swapAt(i, i + offset)
            return true
        }
        guard unit.isBonus ? shift(&bonus) : shift(&essentials) else { return false }
        return await reorder(seance, essentials: essentials, bonus: bonus)
    }

    @discardableResult
    func linkSuperset(_ seance: String, _ row: ProgramRow) async -> Bool {
        await sessionEdit(seance, ["action": "session_superset_link", "row_id": row.id],
                          failure: "Superset non créé")
    }

    /// Repos après le tour, écrit sur tout le superset (nil = défaut de l'app).
    @discardableResult
    func setSupersetRest(_ seance: String, _ unit: RowUnit, seconds: Int?) async -> Bool {
        await sessionEdit(seance, ["action": "session_superset_rest", "row_id": unit.rows[0].id,
                                   "rest_seconds": seconds ?? NSNull()],
                          failure: "Repos du superset non enregistré")
    }

    @discardableResult
    func unlinkSuperset(_ seance: String, _ row: ProgramRow) async -> Bool {
        await sessionEdit(seance, ["action": "session_superset_unlink", "row_id": row.id],
                          failure: "Superset non défait")
    }

    /// Ajout séquentiel ; un échec n'interrompt pas les suivants. Relecture une fois à la fin.
    func addRows(_ seance: String, _ exercises: [(String, String)]) async {
        guard !exercises.isEmpty else { return }
        guard let sid = sessionRows[seance]?.sessionId else {
            _ = await sessionEdit(seance, [:], failure: "Exercices non ajoutés")
            return
        }
        mutationCount += 1
        lastSaveError = false
        defer { mutationCount = max(0, mutationCount - 1) }
        var added = 0, failed = 0
        var lastError: Error?
        for (exercise, scheme) in exercises {
            do {
                try await postProgrammeThrowing(["action": "session_row_add", "session_id": sid,
                                                 "exercise": exercise, "scheme": scheme])
                added += 1
            } catch {
                failed += 1
                lastError = error
            }
        }
        if let lastError {
            fail(failed == 1 ? "1 exercice non ajouté" : "\(failed) exercices non ajoutés", lastError)
        }
        await reloadStructure(succeeded: added > 0)
        if added > 0 { showSaveSuccess(added == 1 ? "1 exercice ajouté" : "\(added) exercices ajoutés") }
    }

    @discardableResult
    func renameSession(_ seance: String, to newName: String) async -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != seance, name != SessionNameFormat.display(seance) else { return false }
        let wasActive = !loadedProgramId.isEmpty && loadedProgramId == activeProgramId
        guard await sessionEdit(seance, ["action": "session_rename", "new_name": name],
                                failure: "Séance non renommée") else { return false }
        if wasActive { writer.planningChanged() }
        showSaveSuccess("Séance renommée")
        return true
    }

    @discardableResult
    func setSessionType(_ seance: String, _ type: String) async -> Bool {
        guard type != sessionRows[seance]?.sessionType else { return false }
        let wasActive = !loadedProgramId.isEmpty && loadedProgramId == activeProgramId
        guard await sessionEdit(seance, ["action": "session_set_type", "session_type": type],
                                failure: "Type non enregistré") else { return false }
        if wasActive { writer.planningChanged() }   // repos/entraînement et nutrition du jour en dépendent
        showSaveSuccess("Type enregistré")
        return true
    }

    @discardableResult
    func duplicateSession(_ seance: String) async -> Bool {
        guard await sessionEdit(seance, ["action": "session_duplicate"], failure: "Séance non dupliquée") else { return false }
        showSaveSuccess("Séance dupliquée")
        return true
    }

    @discardableResult
    func deleteSession(_ seance: String) async -> Bool {
        let wasActive = !loadedProgramId.isEmpty && loadedProgramId == activeProgramId
        guard await sessionEdit(seance, ["action": "session_delete"], failure: "Séance non supprimée") else { return false }
        if wasActive { writer.planningChanged() }
        return true
    }
}


// MARK: - Lot 7 : écran Cycle — calculs purs (testables). Données serveur seules.

/// Frise des phases (bornes de utils.get_mesocycle_info). Décharge = aucune étape accentuée.
enum CycleTimeline {
    struct Step: Equatable {
        let key: String
        let title: String
        let weeks: String
    }
    static let steps = [Step(key: "accumulation", title: "Accumulation", weeks: "S1–2"),
                        Step(key: "intensification", title: "Intensification", weeks: "S3–4"),
                        Step(key: "force", title: "Force", weeks: "S5–8"),
                        Step(key: "peak", title: "Pic", weeks: "S9+")]

    static func currentIndex(_ phase: String) -> Int? { steps.firstIndex { $0.key == phase.lowercased() } }

    static func title(_ phase: String) -> String {
        if phase.lowercased() == "deload" { return "Décharge" }
        return steps.first { $0.key == phase.lowercased() }?.title ?? phase
    }

    /// Ce que la phase change réellement : le seuil de réussite de la progression des charges
    /// (utils._PHASE_PARAMS, lu par smart_progression). Pas de schéma générique imposé.
    static let note = "La phase règle le seuil de progression des charges : la part des répétitions visées à réussir avant de monter. Le cycle dure jusqu'à ta décharge."
}

/// Carte Décharge : quoi afficher et quelle action proposer.
enum CycleDeloadAction: Equatable {
    case start                                  // pas de mésocycle : « Démarrer un mésocycle »
    case take                                   // « Je prends ma décharge »
    case planned(start: String, end: String)    // + « Annuler la décharge »
    case inProgress(end: String)

    static func resolve(_ state: MesocycleState) -> CycleDeloadAction {
        if let window = state.deload.active { return .inProgress(end: window.end) }
        if let window = state.deload.planned { return .planned(start: window.start, end: window.end) }
        return state.cycle == nil ? .start : .take
    }

    static func title(_ state: MesocycleState) -> String {
        switch resolve(state) {
        case .inProgress(let end): return "Décharge en cours jusqu'au \(MesocycleState.shortDate(end))"
        case .planned(let start, let end):
            return "Décharge planifiée du \(MesocycleState.shortDate(start)) au \(MesocycleState.shortDate(end))"
        case .start, .take: return "Décharge suggérée : \(state.suggestion.suggested ? "oui" : "non")"
        }
    }

    /// « 7 · seuil ≥ 2 » (valeur et seuil serveur, rien d'inventé).
    static func signalValue(_ signal: MesocycleState.Signal) -> String {
        let value = signal.value.map { WeeklyVolume.format($0) } ?? "—"
        return signal.threshold.map { "\(value) · seuil \($0)" } ?? value
    }

    /// Trois noms au plus, « … » s'il y en a d'autres ; nil sans détail.
    static func signalNames(_ signal: MesocycleState.Signal) -> String? {
        guard let detail = signal.detail, !detail.isEmpty else { return nil }
        return detail.prefix(3).joined(separator: ", ") + (detail.count > 3 ? ", …" : "")
    }
}

/// Ligne de volume : fractions de la barre (échelle COMMUNE à toutes les lignes), zone utile MEV → MAV,
/// statut serveur en texte. Muscle non suivi : ni zone ni statut.
struct VolumeBarLayout: Equatable {
    enum Tone: Equatable { case below, within, above, untracked, unknown }
    /// Légende en clair (même pondération et mêmes seuils que les Stats, weekly_volume serveur).
    static let legendItems = ["Zone utile (MEV → MAV)", "Prévu", "Fait"]
    static let legendNote = "1 série pour le muscle principal, ½ pour les secondaires, mêmes seuils que Stats."
    let zone: ClosedRange<Double>?
    let planned: Double
    let done: Double
    let tone: Tone
    let text: String

    /// Échelle commune : le plus grand MRV affiché (muscles suivis) ou le plus grand prévu,
    /// pour que les longueurs se comparent d'un muscle à l'autre.
    static func scale(_ muscles: [WeeklyMuscleVolume]) -> Double {
        let ceiling = muscles.filter(\.tracked).compactMap { $0.mrv ?? $0.mav }.max() ?? 0
        return max(Double(ceiling), muscles.map(\.planned).max() ?? 0, 1)
    }

    init(_ v: WeeklyMuscleVolume, scale: Double) {
        if v.tracked, let mev = v.mev, let mav = v.mav, mev <= mav {
            zone = (Double(mev) / scale)...(Double(mav) / scale)
        } else {
            zone = nil
        }
        planned = min(v.planned / scale, 1)
        done = min(v.done / scale, 1)   // fait au-delà de l'échelle : repère en bout de barre
        let status: String?
        if !v.tracked {
            tone = .untracked; status = "non suivi"
        } else {
            switch v.status {
            case .below?:  tone = .below;  status = "en dessous"
            case .within?: tone = .within; status = "dans la zone"
            case .above?:  tone = .above;  status = "au-dessus"
            case nil:      tone = .unknown; status = nil
            }
        }
        let count = "\(WeeklyVolume.format(v.planned)) prévue\(v.planned >= 2 ? "s" : "")"
        text = status.map { "\(count) · \($0)" } ?? count
    }
}
