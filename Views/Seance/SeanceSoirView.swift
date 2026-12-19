import SwiftUI
import Combine
import OSLog

private let seanceSoirLogger = Logger(subsystem: "TrainingOS", category: "seance_soir")

// MARK: - ViewModel

class SeanceSoirViewModel: SeanceViewModel {
    @Published var saveStatusMessage: String?

    // Narrow test seams: no change to the shared exercise gate or offline queue.
    func sendEveningSession(exos: [String], rpe: Double?, comment: String,
                            durationMin: Double?, energyPre: Int?, sessionName: String?,
                            exerciseLogs: [[String: Any]]) async throws -> SessionSaveOutcome {
        try await APIService.shared.logEveningSessionOutcome(exos: exos, rpe: rpe, comment: comment,
            durationMin: durationMin, energyPre: energyPre, sessionName: sessionName, exerciseLogs: exerciseLogs,
            date: finishSourceDate, partStartedAt: chrono.startedAt)
    }

    func refreshEveningDashboard() async { await APIService.shared.fetchDashboard() }

    func observeEveningCompletion(date: String) async -> Bool {
        struct Status: Decodable {
            let today_date: String
            let second_session_completed: Bool
        }
        guard !date.isEmpty, var components = URLComponents(string: "\(APIConfig.base)/api/dashboard") else { return false }
        components.queryItems = [URLQueryItem(name: "date", value: date)]
        guard let url = components.url else { return false }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        // Verif conservative : échec = non confirmé. Le caller surface
        // `saveStatusMessage` "Réponse serveur reçue. La clôture n'est pas
        // confirmée." au user. Logger explicite + knownBackgroundSideEffects.
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.authed.data(for: request)
        } catch {
            seanceSoirLogger.error("observeEveningCompletion: \(error.localizedDescription)")
            return false
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let status = try? JSONDecoder().decode(Status.self, from: data) else { return false }
        return status.today_date == date && status.second_session_completed
    }

    func recordEveningWorkout() async {
        await saveStrengthWorkoutToHealth()   // chrono : fin = arrêt, durée nette
    }
    /// Explicit PM planning name from Dashboard/Programme. Without a name,
    /// the server resolves the evening slot, including exercises sent from AM.
    let overrideSessionName: String?

    init(sessionName: String? = nil) {
        self.overrideSessionName = sessionName
        super.init(draftSessionType: "evening")
    }

    func fetchNamedSession(_ name: String) async throws -> SeanceData {
        try await APIService.shared.fetchSeanceData(sessionName: name)
    }

    override func load() async {
        // Never seed a PM owner from the AM cache: WorkoutSeanceView captures
        // its editable plan on appearance, before the named PM read completes.
        if seanceData == nil { isLoading = true }
        error = nil
        do {
            let fresh: SeanceData
            if let name = overrideSessionName {
                fresh = try await fetchNamedSession(name)
            } else {
                let soir = try await APIService.shared.fetchSeanceSoirData()
                guard let bridged = soir.asSeanceData() else {
                    isLoading = false
                    return  // seanceData reste nil → vue affiche "Pas de séance du soir"
                }
                fresh = bridged
            }
            seanceData = fresh
            // PM alreadyLogged means "session exists", including partial sessions.
            // Dashboard provides actual completion, scoped to the same date and slot.
            // With no matching snapshot, preserve the draft rather than infer completion.
            let dashboard = APIService.shared.dashboard
            let completed: Bool? = dashboard?.todayDate == fresh.todayDate
                ? dashboard?.secondSessionCompleted : nil
            restoreLogResults(from: fresh, serverSessionType: "evening", serverCompleted: completed)
        } catch {
            if seanceData == nil { self.error = error.localizedDescription }
        }
        isLoading = false
    }

    override func finish(rpe: Double?, comment: String, durationMin: Double? = nil, energyPre: Int? = nil, sessionName: String? = nil, bonusSession: Bool = false, closeSession: Bool = true) async {
        precondition(!bonusSession, "SeanceSoirViewModel ne supporte pas bonus — path bonus via SeanceViewModel(draftSessionType: \"bonus\") + ExtraSessionSheet.")
        // Guard double-submit — symétrie avec SeanceViewModel.finish (L778-788, parent
        // matin). Sans ça, un tap répété sur "Terminer" pouvait lancer 2 tâches
        // parallèles qui postent chacune la même séance 2 (bouton .disabled sur
        // vm.isFinishing devenait inefficace car le flag restait toujours false).
        guard !isFinishing else { return }
        isFinishing = true
        defer { isFinishing = false }
        prepareFinishRetry(rpe: rpe, comment: comment, durationMin: durationMin, energyPre: energyPre,
                           sessionName: sessionName, bonusSession: bonusSession, closeSession: closeSession)

        let (exos, exerciseLogs) = WorkoutPayloadBuilder.summaries(logResults)
        guard await saveExercisesForFinish(isSecond: true, isBonus: false) else { return }
        guard let date = finishSourceDate else { return }

        // Reprendre plus tard : persist les exos (loop ci-dessus déjà fait) et sort.
        // On SKIP logSession → workout_sessions.completed reste false → showEveningBlock
        // (SeanceView.swift:132) reste vrai → Vince peut rouvrir. On SKIP aussi le
        // clear du draft (safety net local si logExercise a échoué offline). Restitution
        // à la reprise : exercices de CETTE séance affichés comme faits (WorkoutCompletion.loggedElsewhere).
        if !closeSession {
            await refreshEveningDashboard()
            acceptPartialSave()
            return
        }

        saveStatusMessage = nil
        do {
            let outcome = try await sendEveningSession(exos: exos, rpe: rpe, comment: comment,
                                                   durationMin: durationMin, energyPre: energyPre,
                                                   sessionName: sessionName,
                                                   exerciseLogs: exerciseLogs)
            endPartTiming()
            if case .queuedOffline = outcome {
                saveStatusMessage = "Synchronisation en attente. Données conservées sur cet appareil. Tu peux fermer la séance et la reprendre plus tard."
                return
            }
        } catch {
            submitError = "Erreur lors de l'enregistrement : \(error.localizedDescription)"
            closureFailed()
            await refreshEveningDashboard()
            return
        }

        guard await observeEveningCompletion(date: date), seanceData?.todayDate == date else {
            saveStatusMessage = "Réponse serveur reçue. La clôture n’est pas confirmée. Les données locales sont conservées."
            closurePending = true
            return
        }
        await refreshEveningDashboard()
        guard seanceData?.todayDate == date else { return }
        closurePending = false
        if hasPerformedTrackedWork { await recordEveningWorkout() }
        // completed is server status only. Never retire unacknowledged local content.
        if SessionDraftStore.isAutomaticCleanupAllowed(date: date, sessionType: draftSessionType) {
            SessionDraftStore.clear(date: date, sessionType: draftSessionType)
        }
        commitWarning = "Séance complétée côté serveur. Les données locales sont conservées ; leur synchronisation complète n’est pas confirmée."
        commitWarningStyle = .success
        showSuccess = true
    }
}

// MARK: - View

/// ⚠️ CONTRAINTE DE PRÉSENTATION : cette vue doit être présentée en `.sheet`
/// ou `.fullScreenCover`, JAMAIS en `NavigationLink` push. Ses `.alert` et
/// `.sheet` empilés (via WorkoutSeanceView) ne firent pas en contexte push
/// (bug prouvé 2026-07-13, volet G : bouton "Terminer" muet — le tap set le
/// @State mais l'alert de confirmation ne s'affiche pas). Call sites en règle :
/// WorkoutActiveView.swift:1315 (sheet), SeanceView.swift:502 (sheet),
/// DashboardTodayCards.swift (sheet), DashboardView.swift (sheet).
struct SeanceSoirView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm: SeanceSoirViewModel
    private let hasOverride: Bool
    @State private var showCloseConfirm = false

    init(sessionName: String? = nil) {
        self.hasOverride = sessionName != nil
        _vm = StateObject(wrappedValue: SeanceSoirViewModel(sessionName: sessionName))
    }

    // Titre : nom du soir planifié, ou « Séance soir » (exos poussés). Plus de « — suite » :
    // le soir n'hérite plus jamais du matin.
    private var seanceTitle: String {
        guard let name = vm.seanceData?.today, !name.isEmpty, name != "Repos" else {
            return "Séance du Soir"
        }
        return name
    }

    var body: some View {
        NavigationStack {
            // Pas de ZStack : même défaut iOS 26.5 que SeanceView (feuille de fin recréée, « Enregistrer » perdu).
            Group {
                if vm.isLoading {
                    ProgressView().tint(.statusBlue)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)   // fond plein écran
                } else if let data = vm.seanceData {
                    seanceContent(data: data)
                } else if let err = vm.error {
                    ErrorView(message: err) { Task { await vm.load() } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 48)).foregroundColor(.statusBlue)
                        Text("Pas de séance du soir ce soir")
                            .foregroundColor(Color.appTextSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background { Color.appBg.ignoresSafeArea() }
            .themeNavigationTitle(seanceTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        // fullScreenCover n'a pas de swipe-dismiss : bouton = seule sortie non-terminale.
                        // Les résultats loggués sont déjà conservés dans SessionDraftStore →
                        // dismiss() suffit pour permettre une reprise ultérieure.
                        if vm.logResults.isEmpty {
                            dismiss()
                        } else {
                            showCloseConfirm = true
                        }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Fermer la séance")
                }
            }
            .confirmationDialog(
                "Quitter la séance ?",
                isPresented: $showCloseConfirm,
                titleVisibility: .visible
            ) {
                Button("Quitter", role: .destructive) { dismiss() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Les exercices déjà loggués restent enregistrés. Tu pourras reprendre plus tard.")
            }
        }
        .task { await vm.load() }
        .alert("Sauvegarde de la séance", isPresented: Binding(
            get: { vm.saveStatusMessage != nil },
            set: { if !$0 { vm.saveStatusMessage = nil } }
        )) {
            Button("OK") { vm.saveStatusMessage = nil }
        } message: {
            Text(vm.saveStatusMessage ?? "")
        }
    }

    @ViewBuilder
    private func seanceContent(data: SeanceData) -> some View {
        // Séance 2 : on n'affiche JAMAIS AlreadyLoggedSeanceView — ce récap appartient
        // à séance 1. data.alreadyLogged reflète le statut matin (backend ne distingue
        // pas séance 2). Les exos loggués dans une autre séance sont masqués (WorkoutCompletion.loggedElsewhere).
        if data.isRecoveryWithoutExercises {
            SpecialSeanceView(sessionType: data.today, vm: vm)
        } else {
            // isOverride bypass le filtre split (assignments) côté WorkoutSeanceView :
            // un override manuel (Yoga, séance dédiée) montre TOUS ses exos, pas
            // seulement ceux envoyés depuis le matin.
            WorkoutSeanceView(data: data, vm: vm, isSecondSession: true, isOverride: hasOverride, onDidFinish: { dismiss() })
        }
    }
}
