import SwiftUI
import os

private let seanceDoneLogger = Logger(subsystem: "TrainingOS", category: "seance_done")



struct SeanceView: View {
    @StateObject private var vm = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
    @ObservedObject private var appTheme = AppTheme.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()

                if vm.isLoading {
                    AppLoadingView()
                } else if let data = vm.seanceData {
                    seanceContent(data: data)
                        .id(vm.contentIdentity)
                } else if let err = vm.error {
                    ErrorView(message: err) { Task { await vm.reloadCurrentPlanning() } }
                }
            }
            .navigationTitle("Séance")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await vm.reloadCurrentPlanning() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await vm.reloadCurrentPlanning() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { await vm.reloadCurrentPlanning() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task { await vm.reloadCurrentPlanning() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sessionCompleted)) { _ in
            ActionFeedbackManager.shared.show(.sessionComplete(streak: nil))
        }
    }

    @ViewBuilder
    private func seanceContent(data: SeanceData) -> some View {
        if data.alreadyLogged {
            AlreadyLoggedSeanceView(data: data, vm: vm)
        } else if data.today == "Yoga / Tai Chi" || data.today == "Recovery" {
            SpecialSeanceView(sessionType: data.today, vm: vm)
        } else if (data.fullProgram[data.today] ?? [:]).isEmpty {
            NoProgramEmptyState()
        } else {
            WorkoutSeanceView(data: data, vm: vm)
        }
    }
}

// MARK: - Already Logged → séance terminée (Lot 4 : même modèle SessionRecap que le récap de fin)
struct AlreadyLoggedSeanceView: View {
    let data: SeanceData
    @ObservedObject var vm: SeanceViewModel
    @State private var showExtra = false
    @State private var showEditSheet = false
    @State private var editTarget: String?
    @State private var showRecap = false
    @State private var confirmReset = false
    @State private var showFinishRemaining = false
    @State private var showSeanceSoir = false
    @State private var isResetPending = false
    @State private var isResetQueued = false
    @State private var resetErrorMessage: String?
    @State private var hrvToday: Double?

    var todaySession: SessionEntry? {
        APIService.shared.dashboard?.sessions[data.todayDate]
    }

    /// Récap reconstruit depuis les données enregistrées (historique du jour + séance serveur) :
    /// marche après relance et hors ligne avec le cache ; couvre une reprise « Finir la séance ».
    /// Mémo : le récap n'est recalculé que si l'empreinte des sources change (données du jour,
    /// historique, séance serveur…). body ne fait qu'une lecture.
    @State private var recapMemo = SessionRecapMemo()

    private var recap: SessionRecap? {
        let dash = APIService.shared.dashboard
        let muscles = dash?.exerciseMuscleMetadata ?? [:]
        let sessions = dash?.sessions ?? [:]
        let session = todaySession
        let key = SessionRecapBuilder.savedSourceKey(data: data, session: session, muscles: muscles, sessions: sessions)
        return recapMemo.recap(key: key) {
            SessionRecapBuilder.build(saved: data, session: session, muscles: muscles, sessions: sessions)
        }
    }

    private var recovery: SeanceDoneRecovery {
        let dash = APIService.shared.dashboard
        return SeanceDoneRecovery(totals: dash?.nutritionTotals, settings: dash?.nutritionSettings,
                                  targetCalories: dash?.targetCalories, hrv: hrvToday)
    }

    private var tomorrow: TomorrowPlan? {
        TomorrowPlan.resolve(todayDate: data.todayDate, schedule: data.schedule, program: data.fullProgram)
    }

    private var tomorrowExercises: [(String, String)] {
        guard case .session(let name, _) = tomorrow?.kind, let program = data.fullProgram[name] else { return [] }
        let order = data.exerciseOrder[name] ?? program.keys.sorted()
        return order.compactMap { n in program[n].map { (n, $0.value) } }
    }

    var unloggedExercises: [(String, String)] {
        guard let program = data.fullProgram[data.today] else { return [] }
        let order = data.exerciseOrder[data.today] ?? program.keys.sorted()
        return order.compactMap { name -> (String, String)? in
            guard let scheme = program[name], WorkoutCompletion.tracks(data.inventoryTracking[name]) else { return nil }
            let loggedToday = data.weights[name]?.history?.first?.date == data.todayDate
            return loggedToday ? nil : (name, scheme.value)
        }
    }

    // MARK: - Séance PM (état 2 — AM loggée, soir prévu, pas fait)
    var resolvedEveningName: String {
        data.eveningSessionName ?? "Séance 2"
    }

    var eveningColor: Color {
        switch resolvedEveningName {
        case "Push A", "Push B":             return .statusOrange
        case "Pull A", "Pull B + Full Body": return .statusCyan
        case "Legs":                         return .statusYellow
        case "Yoga / Tai Chi":               return .statusPurple
        case "Recovery":                     return .statusGreen
        default:                             return .forge
        }
    }

    var eveningExercises: [(String, String)] {
        guard let name = data.eveningSessionName,
              let program = data.fullProgram[name] else { return [] }
        let order = data.exerciseOrder[name] ?? program.keys.sorted()
        return order.compactMap { n in program[n].map { (n, $0.value) } }
    }

    var showEveningBlock: Bool {
        let dash = APIService.shared.dashboard
        return DashboardData.isSecondSessionPending(hasEveningSession: dash?.hasEveningSession ?? false,
                                                    pushedCount: data.pushedToEvening.count,
                                                    completed: dash?.secondSessionCompleted ?? false)
    }

    var body: some View {
        SeanceDoneContent(
            sessionName: data.today, date: data.todayDate, recap: recap, unlogged: unloggedExercises,
            recovery: recovery, tomorrow: tomorrow, tomorrowExercises: tomorrowExercises,
            comment: todaySession?.comment,
            resetDisabled: isResetPending || isResetQueued, resetQueued: isResetQueued, resetError: resetErrorMessage,
            onFinishRemaining: { showFinishRemaining = true },
            onOpenRecap: { showRecap = true },
            // Fonction de modification existante : la feuille d'édition de la séance du jour.
            onEdit: { name in editTarget = name; showEditSheet = true },
            onExtra: { showExtra = true },
            onReset: { confirmReset = true }
        ) {
            if showEveningBlock { eveningContinuationBlock }
        }
        .sheet(isPresented: $showRecap) {
            // Réouverture : pas de vibration record (elle ne vaut que juste après la séance).
            if let recap { SessionRecapSheet(recap: recap, haptics: false) }
        }
        .sheet(isPresented: $showFinishRemaining) {
            FinishRemainingSheet(data: data, remaining: unloggedExercises, sessionType: vm.draftSessionType) {
                await vm.load()
            }
        }
        .fullScreenCover(isPresented: $showSeanceSoir) {
            // nil = pas d'override → fetchSeanceSoirData() → plan evening seedé.
            // data.eveningSessionName est le nom seedé (get_today_evening), pas un
            // override utilisateur — le passer forçait le chemin matin (bug d26373c).
            SeanceSoirView()
        }
        .onReceive(NotificationCenter.default.publisher(for: .planOverridesDidChange)) { _ in
            // Étape 3b — refetch pour repopuler data.pushedToEvening depuis le backend.
            Task { await vm.load() }
        }
        .sheet(isPresented: $showExtra) {
            ExtraSessionSheet(data: data)
        }
        .sheet(isPresented: $showEditSheet) {
            PostSessionEditSheet(data: data, vm: vm, focusExercise: editTarget)
        }
        .confirmationDialog("Réinitialiser la séance d'aujourd'hui ?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Réinitialiser", role: .destructive) { Task { await resetToday() } }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les données loggées aujourd'hui seront effacées.")
        }
        .onReceive(SyncManager.shared.$pendingCount) { count in
            // File vidée après un rejeu (success OU rejet 4xx qui a dropped la
            // mutation) : on recharge pour refléter l'état réel du serveur, et
            // le bouton redevient actif.
            if count == 0 && isResetQueued {
                isResetQueued = false
                Task { await vm.load() }
            }
        }
        .task(id: data.todayDate) { await loadHRV() }
        .onAppear {
            Task { await vm.load() }
        }
    }

    /// HRV du jour enregistrée (recovery_log, cache). Absente ou erreur → ligne masquée, erreur loggée.
    private func loadHRV() async {
        do {
            let entries = try await APIService.shared.fetchRecoveryData()
            hrvToday = entries.first { $0.date == data.todayDate }?.hrv
        } catch {
            seanceDoneLogger.warning("HRV du jour indisponible : \(error.localizedDescription, privacy: .public)")
            hrvToday = nil
        }
    }

    private var eveningContinuationBlock: some View {
        let pmExos = eveningExercises
        let pmColor = eveningColor
        let pmName = resolvedEveningName

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("SÉANCE PM")
                    .font(.appMicro.weight(.bold))
                    .tracking(2)
                    .foregroundColor(.appTextSecondary)
                Spacer()
                Text(pmName)
                    .font(.appLabel.weight(.bold))
                    .foregroundColor(pmColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(pmColor.opacity(0.12))
                    .clipShape(Capsule())
            }

            if pmExos.isEmpty {
                Text("Aucun exercice défini")
                    .font(.appLabel)
                    .foregroundColor(.appTextSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(pmExos.prefix(5), id: \.0) { name, scheme in
                        HStack {
                            Circle()
                                .fill(pmColor.opacity(0.25))
                                .frame(width: 5, height: 5)
                            Text(name)
                                .font(.appLabel)
                                .foregroundColor(.appTextPrimary)
                            Spacer()
                            Text(scheme)
                                .font(.appCaption)
                                .foregroundColor(.appTextSecondary)
                        }
                        .padding(.vertical, 6)
                        Divider().background(Color.appSeparatorSubtle)
                    }
                    if pmExos.count > 5 {
                        Text("+ \(pmExos.count - 5) exercices")
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                            .padding(.top, 4)
                    }
                }
            }

            Button { showSeanceSoir = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.circle.fill")
                        .font(.appBody)
                    Text("Commencer la séance PM")
                        .font(.appBody.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(pmColor)
                .foregroundColor(.onAccent)
                .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
            }
            .buttonStyle(SpringButtonStyle())
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .background(Color.appCard)
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .stroke(pmColor.opacity(0.3), lineWidth: .appHairline)
        )
        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
    }

    private func resetToday() async {
        isResetPending = true
        resetErrorMessage = nil
        isResetQueued = false
        defer { isResetPending = false }

        do {
            try await APIService.shared.deleteSession(date: data.todayDate)
            // Succès serveur : la séance est effectivement supprimée côté backend.
            // SEULEMENT MAINTENANT on recharge la vue (règle : pas de retrait UI
            // optimiste qui réapparaîtrait si le serveur rejetait).
            await vm.load()
        } catch APIError.queuedOffline {
            // Mutation en file : la séance reste visible, bouton désactivé jusqu'à
            // ce que SyncManager vide la file (observateur onReceive ci-dessus).
            isResetQueued = true
        } catch APIError.serverError(_, let msg) {
            resetErrorMessage = msg.isEmpty ? "Erreur serveur" : msg
        } catch {
            resetErrorMessage = "Erreur réseau — réessaie"
        }
    }
}

// MARK: - Post Session Edit Sheet
struct PostSessionEditSheet: View {
    let data: SeanceData
    @ObservedObject var vm: SeanceViewModel
    /// Exercice du crayon (onglet Séance) : la feuille s'ouvre positionnée dessus. nil = haut de liste.
    var focusExercise: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var didScrollToFocus = false

    /// Cible du défilement : le nom s'il figure parmi les exercices éditables, sinon nil + log explicite.
    static func scrollTarget(_ name: String, in names: [String]) -> String? {
        guard names.contains(name) else {
            seanceDoneLogger.warning("Modifier : « \(name, privacy: .public) » absent de la feuille d'édition, pas de défilement")
            return nil
        }
        return name
    }

    struct SetEdit {
        var weight: String
        var reps: String
    }
    struct ExerciseEdit {
        let name: String
        let equipmentType: String
        var sets: [SetEdit]
        var rpe: Double
    }

    @State private var edits: [ExerciseEdit] = []
    @State private var isSaving = false
    @State private var saveError: String? = nil
    // W-D6 — snapshot for unsaved-changes detection on Annuler
    @State private var editsSnapshot: [ExerciseEdit] = []
    @State private var showDiscardConfirm = false

    private var exoNames: [String] {
        let session = APIService.shared.dashboard?.sessions[data.todayDate]
        return session?.exos ?? []
    }

    private func weightLabel(_ eq: String) -> String {
        let u = UnitSettings.shared.label.uppercased()
        switch eq {
        case "barbell":      return "PAR CÔTÉ (\(u))"
        case "dumbbell":     return "PAR HALTÈRE (\(u))"
        case "cable_double": return "PAR CÂBLE (\(u))"
        default:             return "POIDS (\(u))"
        }
    }

    private func displayWeight(_ stored: Double, eq: String) -> String {
        let perSide: Double
        switch eq {
        case "barbell":                  perSide = stored > 45 ? (stored - 45) / 2 : 0
        case "dumbbell", "cable_double": perSide = stored / 2
        default:                         perSide = stored
        }
        let display = UnitSettings.shared.display(perSide)
        return display > 0 ? UnitSettings.decimalString(display) : ""
    }

    private func storedWeight(_ input: Double, eq: String) -> Double {
        switch eq {
        case "barbell":                  return input * 2 + 45
        case "dumbbell", "cable_double": return input * 2
        default:                         return input
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(edits.indices, id: \.self) { i in
                            exerciseCard(index: i)
                                .id(edits[i].name)
                        }

                        if let err = saveError {
                            Text(err)
                                .font(.system(size: 12)).foregroundColor(.statusRed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                        }

                        Button(action: save) {
                            HStack {
                                if isSaving { ProgressView().tint(.onAccent).scaleEffect(0.8) }
                                Text(isSaving ? "Enregistrement…" : (saveError != nil ? "Réessayer" : "Sauvegarder les modifications"))
                                    .font(.appBody.weight(.bold))
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Color.statusBlue).foregroundColor(.white).cornerRadius(14)
                        }
                        .disabled(isSaving)
                        .padding(.horizontal, 16).padding(.bottom, 24)
                    }
                    .padding(.top, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: edits.count) { _, _ in
                    // Après buildEdits : défilement unique vers l'exercice du crayon.
                    guard !didScrollToFocus, let focusExercise, !edits.isEmpty else { return }
                    didScrollToFocus = true
                    guard let target = Self.scrollTarget(focusExercise, in: edits.map(\.name)) else { return }
                    DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
                }
                }
            }
            .navigationTitle("Modifier la séance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    // W-D6 — confirm discard if edits were made
                    Button("Annuler") {
                        if hasUnsavedEdits {
                            showDiscardConfirm = true
                        } else {
                            dismiss()
                        }
                    }
                    .foregroundColor(Color.forge)
                }
            }
            .confirmationDialog("Abandonner les modifications ?", isPresented: $showDiscardConfirm, titleVisibility: .visible) {
                Button("Abandonner", role: .destructive) { dismiss() }
                Button("Continuer à éditer", role: .cancel) {}
            }
        }
        .onAppear {
            buildEdits()
            // W-D6 — snapshot must be taken after buildEdits() populates edits
            DispatchQueue.main.async { editsSnapshot = edits }
        }
    }

    // W-D6 — detect if the user has modified anything since the sheet opened
    private var hasUnsavedEdits: Bool {
        guard edits.count == editsSnapshot.count else { return true }
        for (a, b) in zip(edits, editsSnapshot) {
            if a.sets.count != b.sets.count { return true }
            for (sa, sb) in zip(a.sets, b.sets) {
                if sa.weight != sb.weight || sa.reps != sb.reps { return true }
            }
            if a.rpe != b.rpe { return true }
        }
        return false
    }

    @ViewBuilder
    private func exerciseCard(index i: Int) -> some View {
        let eq = edits[i].equipmentType
        VStack(alignment: .leading, spacing: 10) {
            Text(edits[i].name)
                .font(.appLabel.weight(.bold)).foregroundColor(.appTextPrimary)

            HStack(spacing: 6) {
                Text("S#").font(.appMicro.weight(.bold)).foregroundColor(.clear)
                    .frame(width: 22)
                Text(weightLabel(eq))
                    .font(.appMicro.weight(.bold)).tracking(1).foregroundColor(.gray)
                Spacer()
                Text("REPS")
                    .font(.appMicro.weight(.bold)).tracking(1).foregroundColor(.gray)
                    .frame(width: 60)
            }
            .padding(.horizontal, 2)

            ForEach(edits[i].sets.indices, id: \.self) { j in
                HStack(spacing: 6) {
                    Text("S\(j + 1)")
                        .font(.appCaption.weight(.bold)).foregroundColor(.gray)
                        .frame(width: 22)
                    TextField("0.0", text: $edits[i].sets[j].weight)
                        .keyboardType(.decimalPad)
                        .font(.appBody.weight(.semibold)).foregroundColor(.appTextPrimary)
                        .padding(8).background(Color.appSurfaceInset).cornerRadius(8)
                    TextField("0", text: $edits[i].sets[j].reps)
                        .keyboardType(.numberPad)
                        .font(.appBody.weight(.semibold)).foregroundColor(.appTextPrimary)
                        .padding(8).background(Color.appSurfaceInset).cornerRadius(8)
                        .frame(width: 60)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("RPE").font(.appMicro.weight(.bold)).tracking(1).foregroundColor(.gray)
                    Spacer()
                    Text(String(format: "%.1f", edits[i].rpe))
                        .font(.appLabel.weight(.black)).foregroundColor(Color.forge)
                }
                Slider(value: $edits[i].rpe, in: 1...10, step: 0.5).tint(Color.forge)
            }
        }
        .padding(14).background(Color.appCard).cornerRadius(12)
        .padding(.horizontal, 16)
    }

    private func buildEdits() {
        edits = exoNames.map { name in
            let eq = data.inventoryTypes[name] ?? "barbell"
            let entry = data.weights[name]?.history?.first
            let setEdits: [SetEdit]
            if let rawSets = entry?.sets, !rawSets.isEmpty {
                setEdits = rawSets.map { s in
                    SetEdit(weight: displayWeight(s.weight, eq: eq), reps: s.reps)
                }
            } else {
                let stored = entry?.weight ?? 0
                let repsStr = entry?.reps ?? ""
                let repParts = repsStr.split(separator: ",").map(String.init)
                if repParts.count > 1 {
                    setEdits = repParts.map { r in
                        SetEdit(weight: displayWeight(stored, eq: eq), reps: r.trimmingCharacters(in: .whitespaces))
                    }
                } else {
                    setEdits = [SetEdit(weight: displayWeight(stored, eq: eq), reps: repsStr)]
                }
            }
            return ExerciseEdit(name: name, equipmentType: eq, sets: setEdits, rpe: 7.0)
        }
    }

    private func save() {
        isSaving = true
        saveError = nil
        Task {
            for edit in edits {
                let validSets = edit.sets.filter { !$0.weight.isEmpty || !$0.reps.isEmpty }
                guard !validSets.isEmpty else { continue }
                let setsPayload: [[String: Any]] = validSets.map { s in
                    let input = Double(s.weight.replacingOccurrences(of: ",", with: ".")) ?? 0
                    let stored = storedWeight(UnitSettings.shared.toStorage(input), eq: edit.equipmentType)
                    return ["weight": stored, "reps": s.reps]
                }
                let weights = setsPayload.compactMap { $0["weight"] as? Double }
                let avgStored = weights.isEmpty ? 0 : weights.reduce(0, +) / Double(weights.count)
                let repsStr = validSets.map(\.reps).joined(separator: ",")
                do {
                    try await APIService.shared.logExercise(
                        exercise: edit.name, weight: avgStored, reps: repsStr,
                        rpe: edit.rpe, sets: setsPayload, force: true,
                        equipmentType: edit.equipmentType)
                } catch {
                    await MainActor.run { saveError = "Erreur: \(error.localizedDescription)"; isSaving = false }
                    return
                }
            }
            await vm.load()
            await MainActor.run { isSaving = false; dismiss() }
        }
    }
}

// MARK: - Extra Session Sheet
/// Extra displays a selected template but owns the shared daily Bonus draft.
@MainActor
class ExtraSessionViewModel: SeanceViewModel {
    init() { super.init(draftSessionType: "bonus") }

    @discardableResult
    func adoptSelectedData(_ data: SeanceData) -> Bool {
        seanceData = data
        restoreLogResults(from: data, serverSessionType: "bonus", serverCompleted: nil)
        let names = Set((data.fullProgram[data.today] ?? [:]).keys)
        let incompatible = Set(logResults.keys).subtracting(names)
        error = incompatible.isEmpty ? nil : "Un Bonus en cours contient des exercices absents de cette séance. Choisis une séance compatible pour le reprendre ou le réinitialiser explicitement. Aucune donnée n’a été supprimée."
        return incompatible.isEmpty
    }

    override func load() async {
        // Generic workout callbacks must not replace this adopted template with Morning.
        // Its local recovery state is already live; reloading it would overwrite edits.
    }

    func fetchBonusCompletion() async throws -> SeanceBonusData {
        guard let url = URL(string: "\(APIConfig.base)/api/seance_bonus_data") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (data, response) = try await URLSession.authed.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(SeanceBonusData.self, from: data)
    }

    override func verifyFinishCompletion() async -> Bool {
        guard let expectedDate = seanceData?.todayDate, !expectedDate.isEmpty,
              let bonus = try? await fetchBonusCompletion() else { return false }
        // This proves server status only. The shared store separately protects local content.
        return seanceData?.todayDate == expectedDate && bonus.hasBonusSession
            && bonus.todayDate == expectedDate && bonus.alreadyLogged
    }
}

struct ExtraSessionSheet: View {
    let data: SeanceData
    @StateObject private var extraVM = ExtraSessionViewModel()
    @Environment(\.dismiss) private var dismiss

    @State private var selectedSession: String? = nil
    @State private var bonusData: SeanceData? = nil
    @State private var isLoading = false
    @State private var loadError: String? = nil

    /// Lot 1 bug 1 : « Retour » avec logs → fin par la porte unique de WorkoutSeanceView (récap rempli).
    @State private var finishRequested = false

    private func isSpecial(_ session: String) -> Bool { session == "Yoga / Tai Chi" || session == "Recovery" }

    private var sessionList: [String] {
        let known  = TrainingDoctrine.canonicalSeanceOrder.filter { data.fullProgram[$0] != nil }
        let custom = data.fullProgram.keys.filter { !TrainingDoctrine.canonicalSeanceOrder.contains($0) }.sorted()
        return known + custom
    }

    private func sessionColor(_ s: String) -> Color {
        switch s {
        case "Push A", "Push B":             return .statusOrange
        case "Pull A", "Pull B + Full Body": return .statusCyan
        case "Legs":                         return .statusYellow
        case "Yoga / Tai Chi":               return .statusPurple
        case "Recovery":                     return .statusGreen
        default:                             return .statusBlue
        }
    }

    private func sessionIcon(_ s: String) -> String {
        switch s {
        case "Push A", "Push B":             return "arrow.up.circle.fill"
        case "Pull A", "Pull B + Full Body": return "arrow.down.circle.fill"
        case "Legs":                         return "figure.run"
        case "Yoga / Tai Chi":               return "figure.mind.and.body"
        case "Recovery":                     return "heart.fill"
        default:                             return "dumbbell.fill"
        }
    }

    private func pick(_ session: String) {
        selectedSession = session
        isLoading = true
        loadError = nil
        Task {
            do {
                let d = try await APIService.shared.fetchSeanceData(sessionName: session)
                await MainActor.run {
                    let compatible = extraVM.adoptSelectedData(d)
                    bonusData = compatible ? d : nil
                    loadError = extraVM.error
                    if !compatible { selectedSession = nil }
                    isLoading = false
                }
            } catch {
                await MainActor.run { loadError = error.localizedDescription; isLoading = false }
            }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                if let bonus = bonusData, let session = selectedSession {
                    Group {
                        if isSpecial(session) {
                            SpecialSeanceView(sessionType: session, vm: extraVM)
                        } else {
                            WorkoutSeanceView(data: bonus, vm: extraVM, isBonusSession: true, onDidFinish: { dismiss() },
                                              finishRequested: $finishRequested)
                        }
                    }
                } else if isLoading {
                    VStack(spacing: 16) {
                        ProgressView().tint(Color.forge)
                        Text("Chargement…")
                            .font(.system(size: 14))
                            .foregroundColor(.gray)
                    }
                } else {
                    sessionPickerBody
                }
            }
            .navigationTitle(selectedSession.map { "Séance — \($0)" } ?? "Séance supplémentaire")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(bonusData != nil ? "Retour" : "Fermer") {
                        if bonusData != nil {
                            // SpecialSeanceView n'écrit pas logResults et n'écoute pas finishRequested.
                            if !extraVM.showSuccess && !extraVM.logResults.isEmpty,
                               let session = selectedSession, !isSpecial(session) {
                                finishRequested = true
                            } else {
                                bonusData = nil
                                selectedSession = nil
                            }
                        } else {
                            dismiss()
                        }
                    }
                    .foregroundColor(Color.forge)
                }
            }
            // Dismiss déferré : WorkoutSeanceView appelle onDidFinish après récap fermé
            // (fix race parent-dismiss vs child-showRecap → "not in window hierarchy").
        }
    }

    private var sessionPickerBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("QUELLE SÉANCE ?")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.5)
                    .foregroundColor(.gray)
                    .padding(.horizontal)
                    .padding(.top, 8)

                if let err = loadError {
                    Text(err)
                        .font(.appLabel)
                        .foregroundColor(.statusRed)
                        .padding(.horizontal)
                }

                VStack(spacing: 1) {
                    ForEach(sessionList, id: \.self) { session in
                        let color = sessionColor(session)
                        let exoCount = data.fullProgram[session]?.count ?? 0
                        Button { pick(session) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: sessionIcon(session))
                                    .font(.system(size: 18))
                                    .foregroundColor(color)
                                    .frame(width: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(.appTextPrimary)
                                    if exoCount > 0 {
                                        Text("\(exoCount) exercices")
                                            .font(.system(size: 12))
                                            .foregroundColor(.gray)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.appLabel.weight(.semibold))
                                    .foregroundColor(Color.gray.opacity(0.4))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(Color.appCard)
                        }
                    }
                }
                .cornerRadius(12)
                .padding(.horizontal)
            }
            .padding(.bottom, 32)
        }
    }
}

// MARK: - Finish Remaining Sheet
struct FinishRemainingSheet: View {
    let data: SeanceData
    let remaining: [(String, String)]
    var onDone: () async -> Void

    @StateObject private var finishVM: SeanceViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showExitAlert = false
    /// Lot 1 bug 1 : « Sauvegarder » → fin par la porte unique de WorkoutSeanceView (récap rempli).
    @State private var finishRequested = false

    init(data: SeanceData, remaining: [(String, String)], sessionType: String = "morning", onDone: @escaping () async -> Void) {
        self.data = data
        self.remaining = remaining
        self.onDone = onDone
        _finishVM = StateObject(wrappedValue: SeanceViewModel(draftSessionType: sessionType))
    }

    private var loggedExercises: [(name: String, scheme: String, weight: Double?, reps: String?)] {
        guard let program = data.fullProgram[data.today] else { return [] }
        let order = data.exerciseOrder[data.today] ?? program.keys.sorted()
        let remainingNames = Set(remaining.map(\.0))
        return order.compactMap { name -> (String, String, Double?, String?)? in
            guard !remainingNames.contains(name), let scheme = program[name] else { return nil }
            let h = data.weights[name]?.history?.first
            guard h?.date == data.todayDate else { return nil }
            return (name, scheme.value, h?.weight, h?.reps)
        }
    }

    private var patchedData: SeanceData {
        var filteredProgram = data.fullProgram
        filteredProgram[data.today] = Dictionary(uniqueKeysWithValues: remaining.map { ($0.0, SafeString($0.1)) })
        var filteredOrder = data.exerciseOrder
        filteredOrder[data.today] = remaining.map(\.0)
        let remainingNames = Set(remaining.map(\.0))
        let todaySupersets = data.exerciseSupersets[data.today] ?? [:]
        let filteredSupersets = todaySupersets.filter { remainingNames.contains($0.value.a) && remainingNames.contains($0.value.b) }
        var patchedSupersets = data.exerciseSupersets
        patchedSupersets[data.today] = filteredSupersets
        return SeanceData(
            today: data.today, todayDate: data.todayDate, alreadyLogged: false,
            schedule: data.schedule, fullProgram: filteredProgram,
            weights: data.weights, week: data.week, mesocycle: data.mesocycle,
            inventoryTypes: data.inventoryTypes, inventoryTracking: data.inventoryTracking,
            inventoryUnilateral: data.inventoryUnilateral,
            inventoryRest: data.inventoryRest, inventoryHints: data.inventoryHints,
            exerciseOrder: filteredOrder, exerciseSupersets: patchedSupersets,
            prescriptions: data.prescriptions, exerciseMeta: data.exerciseMeta,
            exerciseSuggestions: data.exerciseSuggestions
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                WorkoutSeanceView(data: patchedData, vm: finishVM, onDidFinish: {
                    dismiss()
                    Task { await onDone() }
                }, finishRequested: $finishRequested)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if !loggedExercises.isEmpty {
                            VStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("DÉJÀ LOGGÉS")
                                        .font(.appMicro.weight(.bold))
                                        .tracking(2)
                                        .foregroundColor(.gray)
                                    ForEach(loggedExercises, id: \.name) { ex in
                                        HStack(spacing: 8) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.appLabel)
                                                .foregroundColor(Color.statusGreen.opacity(0.7))
                                            Text(ex.name)
                                                .font(.appLabel)
                                                .foregroundColor(Color.appOnSurface.opacity(0.5))
                                            Spacer()
                                            if let w = ex.weight {
                                                Text(UnitSettings.shared.format(w))
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundColor(Color.statusGreen.opacity(0.6))
                                            }
                                            if let r = ex.reps {
                                                Text("· \(r)")
                                                    .font(.appCaption)
                                                    .foregroundColor(.gray)
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Color.appBg)
                                Divider().background(Color.appSeparator)
                            }
                        }
                    }
            }
            .onAppear { finishVM.seanceData = patchedData }
            .navigationTitle("Finir la séance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Fermer") {
                        if !finishVM.logResults.isEmpty {
                            showExitAlert = true
                        } else {
                            dismiss()
                        }
                    }
                    .foregroundColor(Color.forge)
                }
            }
            .alert("Exercices non sauvegardés", isPresented: $showExitAlert) {
                Button("Sauvegarder") { finishRequested = true }
                Button("Abandonner", role: .destructive) { dismiss() }
                Button("Continuer", role: .cancel) {}
            } message: {
                Text("Tu as \(finishVM.logResults.count) exercice(s) loggé(s) non sauvegardés.")
            }
        }

    }
}

// MARK: - Empty state shown when no program is configured for today

struct NoProgramEmptyState: View {
    @State private var showFreePicker = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 8) {
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: 44))
                    .foregroundColor(.gray.opacity(0.35))
                    .padding(.bottom, 4)

                Text("Aucun programme pour aujourd'hui")
                    .font(.appHeadline)
                    .foregroundColor(.appOnBackground)
                    .multilineTextAlignment(.center)

                Text("Tu peux partir en séance libre ou créer un programme.")
                    .font(.appLabel)
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            Spacer()

            VStack(spacing: 12) {
                Button { showFreePicker = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.fill")
                            .font(.appBody.weight(.semibold))
                        Text("Séance libre")
                            .font(.appHeadline.weight(.bold))
                    }
                    .foregroundColor(Color.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(Color.forge)
                    .cornerRadius(16)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: ProgrammeView()) {
                    Text("Créer mon programme")
                        .font(.appBody.weight(.medium))
                        .foregroundColor(Color.forge)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.forge.opacity(0.1))
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.forge.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showFreePicker) {
            FreeSessionPickerView()
        }
    }
}

// MARK: - Free session exercise picker

struct FreeSessionPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var items: [InventoryItem] = []
    @State private var isLoading = true
    @State private var searchText = ""
    @State private var selectedNames: Set<String> = []
    @State private var showWorkout = false

    private let categories = ["push", "pull", "legs", "core", "mobility"]
    private let categoryLabels = [
        "push": "Poussée",
        "pull": "Tirage",
        "legs": "Jambes",
        "core": "Gainage",
        "mobility": "Mobilité",
    ]

    private var filtered: [InventoryItem] {
        let q = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return items }
        return items.filter { $0.name.lowercased().contains(q) }
    }

    private func exercises(for category: String) -> [InventoryItem] {
        filtered.filter { $0.category == category }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()

                if isLoading {
                    ProgressView().tint(Color.forge)
                } else {
                    exerciseList
                }
            }
            .navigationTitle("Séance libre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annuler") { dismiss() }
                        .foregroundColor(.gray)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !selectedNames.isEmpty {
                        Button("Commencer (\(selectedNames.count))") { showWorkout = true }
                            .font(.appBody.weight(.bold))
                            .foregroundColor(Color.forge)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Chercher un exercice")
            .navigationDestination(isPresented: $showWorkout) {
                FreeWorkoutView(exerciseNames: Array(selectedNames).sorted())
            }
        }
        .task { await loadInventory() }
    }

    private var exerciseList: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                if !selectedNames.isEmpty {
                    selectedBar
                }
                ForEach(categories, id: \.self) { cat in
                    let exos = exercises(for: cat)
                    if !exos.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text((categoryLabels[cat] ?? cat).uppercased())
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.5)
                                .foregroundColor(.gray)
                                .padding(.horizontal, 16)
                            VStack(spacing: 0) {
                                ForEach(exos) { item in
                                    exerciseRow(item)
                                    if item.id != exos.last?.id {
                                        Divider()
                                            .background(Color.appSurfaceInset)
                                            .padding(.leading, 56)
                                    }
                                }
                            }
                            .background(Color.appCard)
                            .cornerRadius(12)
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
    }

    private var selectedBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(selectedNames).sorted(), id: \.self) { name in
                    HStack(spacing: 4) {
                        Text(name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color.forge)
                            .lineLimit(1)
                        Button {
                            selectedNames.remove(name)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.appMicro.weight(.bold))
                                .foregroundColor(Color.forge.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.forge.opacity(0.12))
                    .cornerRadius(20)
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.forge.opacity(0.25), lineWidth: 1))
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func exerciseRow(_ item: InventoryItem) -> some View {
        let selected = selectedNames.contains(item.name)
        return Button {
            triggerImpact(style: .light)
            if selected { selectedNames.remove(item.name) } else { selectedNames.insert(item.name) }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(selected ? Color.forge.opacity(0.15) : Color.appSurfaceInset)
                        .frame(width: 32, height: 32)
                    Image(systemName: selected ? "checkmark" : "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(selected ? Color.forge : .gray)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.appTextPrimary)
                    Text(item.defaultScheme)
                        .font(.appCaption)
                        .foregroundColor(.gray)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(Color.forge)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadInventory() async {
        guard let url = URL(string: "\(APIConfig.base)/api/inventory") else {
            isLoading = false; return
        }
        do {
            let (data, _) = try await URLSession.authed.data(from: url)
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let inv = json["inventory"] as? [String: [String: Any]] {
                let parsed = inv.map { InventoryItem(name: $0.key, $0.value) }.sorted { $0.name < $1.name }
                await MainActor.run { items = parsed; isLoading = false }
            } else {
                await MainActor.run { isLoading = false }
            }
        } catch {
            await MainActor.run { isLoading = false }
        }
    }
}

// MARK: - Lightweight free workout view

struct FreeWorkoutView: View {
    let exerciseNames: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var logResults: [String: ExerciseLogResult?] = [:]
    @State private var expandedIndex: Int? = 0

    var body: some View {
        ZStack {
            Color.appBg.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    ForEach(exerciseNames.indices, id: \.self) { i in
                        let name = exerciseNames[i]
                        ExerciseCard(
                            name: name,
                            scheme: "3x8-12",
                            weightData: nil,
                            logResult: Binding(
                                get: { logResults[name] ?? nil },
                                set: { logResults[name] = $0 }
                            ),
                            isExpanded: expandedIndex == i,
                            onToggle: {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    expandedIndex = expandedIndex == i ? nil : i
                                }
                            }
                        )
                    }
                    Button {
                        triggerImpact(style: .medium)
                        dismiss()
                    } label: {
                        Text("Terminer la séance")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(Color.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(Color.forge)
                            .cornerRadius(16)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
                .padding(16)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle("Séance libre")
        .navigationBarTitleDisplayMode(.inline)
    }
}
