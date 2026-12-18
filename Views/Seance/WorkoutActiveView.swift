import SwiftUI
import OSLog

private let logger = Logger(subsystem: "TrainingOS", category: "workout_active")

// MARK: - Workout Seance (Upper/Lower)

struct SessionRecapSnapshot {
    let sessionName: String
    let coachingContext: ProgressionContext
    let durationMin: Double?   // nil = heure de début inconnue
    let logResults: [String: ExerciseLogResult]
    let exercises: [String]
    let rpe: Double?   // nil = aucun RPE de séance envoyé (5b)
    let comment: String
    let energyPre: Int?   // nil = non renseignée
    let previousVolume: Double?
}

/// Lot 1 bug 1 : jamais de feuille de récap vide. Sans instantané : log explicite, et la suite du flux
/// (`continueFlow`) s'enchaîne comme à la fermeture du récap.
enum RecapPresentationGate {
    static func shouldPresent(_ snapshot: SessionRecapSnapshot?, continueFlow: () -> Void) -> Bool {
        guard snapshot != nil else {
            logger.warning("récap non présenté : aucun recapSnapshot (fin hors porte unique) — suite enchaînée")
            continueFlow()
            return false
        }
        return true
    }
}

struct WorkoutSeanceView: View {
    let data: SeanceData
    @ObservedObject var vm: SeanceViewModel
    var isSecondSession: Bool = false
    var isBonusSession: Bool = false
    /// true = séance soir override manuel (Yoga, séance dédiée). Bypass le filtre
    /// split (assignments) : montre TOUS les exos de la séance, pas seulement
    /// ceux envoyés depuis le matin. Défaut false = comportement historique
    /// (héritage matin filtré par SeanceSplitStore).
    var isOverride: Bool = false
    /// Appelé quand le flow visible est fini (récap fermé, ou PR path sans récap).
    /// Nil pour AM/soir (parent stable). Set en bonus pour fermer ExtraSessionSheet
    /// après le récap, pas pendant (fix race showSuccess vs showRecap).
    var onDidFinish: (() -> Void)? = nil
    /// Lot 1 bug 1 : un parent (« Sauvegarder », « Retour ») demande la fin ; elle passe par la porte
    /// unique de cet écran (finishSheet → performFinishSubmit), qui remplit recapSnapshot.
    var finishRequested: Binding<Bool> = .constant(false)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var rpe: Double? = nil   // choix confirmé ; aucun 7 par défaut (5b)
    private var comment: String { vm.sessionComment }
    private var commentBinding: Binding<String> {
        $vm.sessionComment
    }

    private func restoreComment() {
        vm.restoreSessionComment()
    }
    @State private var showFinish = false
    @State private var showFinishConfirm = false
    @State private var showUnloggedWarning = false
    @State private var confirmedFromWarning = false
    @State private var showDurationConfirm = false
    @State private var durationOriginalMin: Int = 0
    @State private var durationOverrideText: String = ""
    @State private var showRestartConfirmation = false
    @State private var exercisePendingDeletion: String? = nil
    @State private var activeSetProgress: (setIndex: Int, setCount: Int) = (0, 0)
    // PM partielle : dialogue "Reprendre plus tard / Clore la séance" quand
    // isSecondSession && exos loggés < plan total. Route dédiée, court-circuite
    // WorkoutSummarySheet (AM/bonus conservent l'existant).
    @State private var showPartialSecondDialog = false
    @State private var partialDoneCount = 0
    @State private var partialTotalCount = 0
    @State private var showSummary = false
    @State private var ghostData: GhostData? = nil
    @State private var ghostFetchError = false  // cold-start fetchStatsData échec → mention discrète
    @State private var weightFetchFailed: Set<String> = []  // exos dont fetchExerciseWeightData a échoué → "Poids précédent indisponible"
    @State private var weightFetchRetryFailed: Set<String> = []  // bouton "Réessayer" a échoué → libellé explicite au lieu du générique
    @State private var inventoryLoadError: String? = nil  // /api/programme_data échec → sélecteur affiche erreur + Réessayer
    @State private var swapWeightEstimated: Set<String> = []  // exos remplacés dont le poids affiché vient d'une CONVERSION (pas de l'historique réel)
    // W-C3 — showGhost persists per session so the dismissed banner doesn't reappear
    @State private var showGhost: Bool = {
        // Default: show. Will be corrected in onAppear with session-specific key.
        return true
    }()
    @State private var ghostBeaten = false

    // Programme edit
    @State private var localProgram: [String: String] = [:]
    @State private var exerciseOrder: [String] = []
    @State private var inventoryTypes: [String: String] = [:]
    @State private var inventoryTracking: [String: String] = [:]
    @State private var inventoryUnilateral: [String: Bool] = [:]
    @State private var inventoryRest: [String: Int] = [:]
    @State private var inventoryHints: [String: String] = [:]
    @State private var inventorySchemes: [String: String] = [:]
    @State private var inventoryMuscleGroups: [String: String] = [:]
    @State private var sessionSupersets: [String: SupersetEntry] = [:]
    @State private var draggingName: String?
    @State private var dragOffset: CGFloat = 0
    @State private var cardHeights: [String: CGFloat] = [:]
    @State private var inventory: [String] = []
    @State private var inventoryMuscles: [String: [String]] = [:]
    @State private var inventoryPatterns: [String: String] = [:]
    /// exercises.id par nom (programme_data.inventory_ids) : source d'une variante.
    @State private var inventoryIds: [String: String] = [:]
    /// Id de séance du programme par nom (programme_data.session_rows) : sélecteur unique (C6).
    @State private var sessionIds: [String: String] = [:]

    // Swap d'exercice à la volée
    @State private var swappedExercises: [String: String] = [:]   // replacementName → originalName
    @State private var swapWeightData: [String: WeightData] = [:]
    @State private var swapConversions: [String: EquipmentConversion] = [:]
    @State private var swapPending: String? = nil                  // original name awaiting swap
    @State private var showSwapSheet = false
    @State private var showCreateVariant = false

    @State private var addTarget: SeanceName?
    @State private var showAddLocal = false   // session-only add (doesn't touch programme)
    @State private var editTarget: ExerciseTarget?
    @State private var isEditMode = false
    // Mutations : messages d'erreur inline discrets (nil = pas d'erreur active).
    // Doctrine CLAUDE.md : erreurs visibles mais non bloquantes, à l'endroit
    // concerné. Pas de ErrorBannerView.fromAggregator sur WorkoutActiveView (séance LIVE).
    @State private var orderSaveError: String? = nil
    @State private var addError: String? = nil
    @State private var editError: String? = nil
    @State private var sessionOverrideError: String? = nil
    @State private var expandedExercises: Set<String> = []
    @State private var skippedExercises: Set<String> = []
    @State private var collapsedCompleted = false   // D1 — section Complétés (repli manuel)
    @State private var lastOpenedExercise: String? = nil
    @State private var scrollProxy: ScrollViewProxy? = nil
    @ObservedObject private var timer = RestTimerManager.shared
    @Environment(\.scenePhase) private var scenePhase

    // Progression
    @State private var showProgressionSheet = false
    @StateObject private var progressionFlow = ProgressionFlow()
    @State private var showProgressionError = false
    private var progressionContext: ProgressionContext {
        .init(date: data.todayDate, sessionType: ProgressionContext.sessionType(second: isSecondSession, bonus: isBonusSession), sessionName: data.today)
    }

    // Session recap
    @State private var showRecap = false
    @State private var recapSnapshot: SessionRecapSnapshot? = nil

    // Étape 4.3 — écran Focus (flag désactivé par défaut ; la liste reste le repli complet).
    @AppStorage(FocusModePreference.key) private var focusModeEnabled = FocusModePreference.defaultValue
    @State private var focusShowsList = false
    /// Exercice réellement affiché en Focus. Modifié UNIQUEMENT via FocusSwitch.perform (porte unique) :
    /// flag, liste, édition, récap, démarrage, éligibilité, exercice courant passent tous par focusDesiredName.
    @State private var focusPresentedName: String?
    /// 4.4c : exercice loggé en Focus, épinglé jusqu'à « Exercice suivant » (sortie manuelle).
    @State private var focusTransitionName: String?
    /// 4.4d (C) : dernière action d'un membre de superset, affichée 8 s sur l'écran du partenaire.
    @State private var focusPairUndo: FocusPairUndo?
    @State private var focusPairUndoTask: Task<Void, Never>?
    /// 4.4d : undo touché → retour sur ce membre, que sa carte applique au montage.
    @State private var focusPendingUndo: FocusPairUndo?

    // Session override (calendrier)
    @State private var showSessionPicker = false

    // Optional add-ons
    @State private var showAddCardio = false
    @State private var showAddHIIT   = false
    @State private var cardioCount   = 0
    @State private var hiitCount     = 0
    @State private var lastScrollY: CGFloat? = nil
    @State private var isRestTimerCompact = false

    // AI analysis pre-load

    // Toast
    @State private var toast: ToastMessage? = nil

    // Swap inline banner (Fix #11)
    @State private var lastSwap: (old: String, new: String)? = nil

    // Readiness score
    @State private var readiness: ReadinessResponse? = nil  // unifié sur le modèle de APIService.fetchReadiness (plus de décodage local)
    @State private var readinessFetchFailed = false  // échec → chip "—" discret (pas de disparition silencieuse)
    @ObservedObject private var appState = AppState.shared

    // W-D11 — abandon session
    @State private var showAbandonAlert = false
    @State private var allLoggedPulse = false
    @State private var completionGlow = false

    // Context panel — collapsed by default (Vince skips it mid-session)
    @State private var showContextPanel = false

    // Add-ons panel — collapsed by default (cardio/HIIT rarely added mid-session)
    @State private var showAddonsPanel = false

    // Resume banner — dismissable per view instance
    @State private var showResumeBanner = true

    // Warmup guidance banner — shown pre-session, dismissable
    @State private var showWarmupBanner = true

    // Split de séance — exos envoyés vers la séance 2 (Set local UserDefaults)
    @State private var assignments: Set<String> = []
    // Restored from the existing card draft; checklist state never counts as performance.
    @State private var mobilityChecked: Set<String> = []
    @State private var showSeanceSoir = false
    @State private var showRefusionConfirm = false

    /// Proposition de RPE de séance (RPE réels uniquement) ; nil si aucun — pas de 7 par défaut.
    private var sessionRPEProposal: Double? { RPEHelper.sessionProposal(vm.logResults.values) }

    /// Bonus du programme (is_optional) : hors progression de séance et passage automatique,
    /// jamais compté comme sauté (seul le geste « Sauter » marque sauté).
    private func isBonus(_ name: String) -> Bool { data.exerciseMeta[name]?.isOptional == true }

    /// Séries réduites de la séance du jour pendant une décharge active (vide sinon).
    @State private var deloadSets: [String: DeloadReport.SessionDeload] = [:]
    /// Statut de décharge illisible : séries non réduites, signalé (jamais un repli silencieux).
    @State private var deloadStatusUnavailable = false

    private func prescription(for name: String, scheme: String) -> ExercisePrescription? {
        let base = data.prescriptions?[name]
        guard let d = deloadSets[name] else { return base }
        return ExercisePrescription.deload(sets: d.sets_deload, base: base, scheme: scheme, note: d.annonce) ?? base
    }

    private var trackedExercises: [(String, String)] {
        exercises.filter { WorkoutCompletion.tracks(inventoryTracking[$0.0] ?? data.inventoryTracking[$0.0]) && !isBonus($0.0) }
    }
    private var trackedResults: [String: ExerciseLogResult] {
        WorkoutCompletion.performed(vm.logResults, tracking: inventoryTracking.merging(data.inventoryTracking) { local, _ in local })
    }
    private var progressDone: Int { trackedExercises.filter { trackedResults[$0.0] != nil }.count }
    private var progressTotal: Int { trackedExercises.count }
    private var progressComplete: Bool { progressTotal > 0 && progressDone >= progressTotal }
    private var canFinishChecklist: Bool { !exercises.isEmpty && trackedExercises.isEmpty }

    private func abandonMessage() -> String {
        let logged = trackedResults.count
        if logged == 0 {
            return "La séance n'a pas encore commencé. Aucune donnée ne sera perdue."
        }
        let totalSets = vm.logResults.values.reduce(0) { $0 + $1.sets.count }
        let minutes = vm.chrono.elapsedSeconds / 60
        var parts: [String] = []
        if totalSets > 0 {
            parts.append("\(totalSets) série\(totalSets > 1 ? "s" : "")")
        }
        parts.append("\(logged) exercice\(logged > 1 ? "s" : "")")
        let workPart = parts.joined(separator: " sur ")
        let durationPart = minutes > 0 ? " en \(minutes) min" : ""
        return "Tu as fait \(workPart)\(durationPart). Ces données seront perdues."
    }

    private var warmupGuidance: String? {
        let warmupMap: [String: String] = [
            "squat":           "Barre vide × 10 → 50% × 5 → 70% × 3, puis working sets",
            "hinge":           "Barre vide × 10 → 50% × 5 → 70% × 3, puis working sets",
            "horizontal_push": "Band pull-aparts × 15, barre vide × 10 → 50% × 5, puis working sets",
            "vertical_push":   "Rotations d'épaules × 15, 50% × 8 → 70% × 5, puis working sets",
            "horizontal_pull": "Band pull-aparts × 15, 50% × 8 → 70% × 5, puis working sets",
            "vertical_pull":   "Mobilité épaules × 10, 50% × 8 → 70% × 5, puis working sets",
            "carry":           "Mobilité hanches × 10, 50% × 5, puis working sets",
            "core":            "Activation : dead bug × 10, planche 20s, puis working sets"
        ]
        for name in exerciseOrder {
            if let pattern = inventoryPatterns[name], let guidance = warmupMap[pattern] {
                return guidance
            }
        }
        return nil
    }

    private var exercises: [(String, String)] {
        let ordered = exerciseOrder.filter { localProgram[$0] != nil }
        let extra   = localProgram.keys.filter { !exerciseOrder.contains($0) }.sorted()
        let loggedToday = data.loggedTodayNames
        return (ordered + extra).compactMap { name -> (String, String)? in
            guard let scheme = localProgram[name] else { return nil }
            if loggedToday.contains(name) { return nil }
            // Soir : localProgram = _day_plan["evening"] (union plan PM seedé + poussés
            // matin→soir, planner.py:227+284). Aucun filtre vue — override manuel OU
            // héritage, on affiche tout. Absorbe l'ancien cas isSecondSession && isOverride.
            if isSecondSession { return (name, scheme) }
            // Matin : cache les exos poussés vers le soir (backend les retire déjà via
            // morning_exos.pop planner.py:267 — filtre défensif iOS).
            return assignments.contains(name) ? nil : (name, scheme)
        }
    }
    private var currentVolume: Double {
        vm.logResults.values.reduce(0.0) { acc, r in
            let s = r.reps.trimmingCharacters(in: .whitespaces).lowercased()
            let reps: Double
            if s.contains(",") {
                reps = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.reduce(0, +)
            } else if let rx = s.range(of: "x"),
                      let sets = Double(s[s.startIndex..<rx.lowerBound]),
                      let rep  = Double(s[rx.upperBound...]) {
                reps = sets * rep
            } else {
                reps = Double(s) ?? 0
            }
            return acc + r.weight * reps
        }
    }

    private struct GhostSnapshot: Codable {
        let sessions: [String: SessionEntry]
    }

    /// Suite du flux après le récap (ou à sa place, sans instantané) : Coaching puis onDidFinish / vm.load().
    private func recapDismissed() {
        if trackedResults.isEmpty { progressionFlow.finish() }
        else { Task { await progressionFlow.fetch { await APIService.shared.fetchProgressionSuggestions(context: $0) } } }
    }

    // ponytail: hoisté du sheet builder pour dégager le type-checker (body déjà lourd).
    @ViewBuilder
    private var recapSheetContent: some View {
        // Récap serveur de toute la séance (toutes les parties d'une reprise), lu après l'enregistrement.
        if recapSnapshot != nil {
            SessionRecapRemoteSheet(date: data.todayDate, sessionType: vm.draftSessionType)
        }
    }

    private func computeGhost() {
        if CacheService.shared.load(for: "stats_data") == nil {
            // Cold start : fetch alimente le cache puis re-tente. Un échec de
            // fetch (pas "aucune séance comparable") → mention discrète UI.
            Task {
                do {
                    _ = try await APIService.shared.fetchStatsData()
                    await MainActor.run { ghostFetchError = false }
                    computeGhost()
                } catch {
                    await MainActor.run { ghostFetchError = true }
                }
            }
            return
        }
        // Cache dispo : si on arrive ici, pas d'erreur de fetch à signaler.
        ghostFetchError = false
        guard let cached  = CacheService.shared.load(for: "stats_data"),
              let snap    = try? APIService.decoder.decode(GhostSnapshot.self, from: cached)
        else { return }
        let currentExos = Set(localProgram.keys.map { $0.lowercased() })
        guard !currentExos.isEmpty else { return }

        let best = snap.sessions
            .filter { $0.key != data.todayDate && ($0.value.sessionVolume ?? 0) > 0 }
            .compactMap { date, s -> (String, SessionEntry)? in
                guard let exos = s.exos else { return nil }
                let overlap = currentExos.intersection(Set(exos.map { $0.lowercased() })).count
                guard Double(overlap) / Double(min(currentExos.count, exos.count)) >= 0.5 else { return nil }
                return (date, s)
            }
            .max { ($0.1.sessionVolume ?? 0) < ($1.1.sessionVolume ?? 0) }

        if let (date, s) = best, let vol = s.sessionVolume {
            ghostData = GhostData(date: date, volume: vol, rpe: s.rpe, sets: s.totalSets)
        }
    }

    @ViewBuilder private var sessionSummaryTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("VUE RÉSUMÉ")
                    .font(.appMicro).fontWeight(.bold).tracking(2).foregroundColor(Color.appTextSecondary)
                Spacer()
                Text(progressTotal == 0 ? "Checklist" : "\(progressDone)/\(progressTotal)")
                    .font(.appCaption).fontWeight(.bold)
                    .foregroundColor(progressComplete ? Color.appSuccess : Color.appTextSecondary)
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
            ForEach(exercises, id: \.0) { name, scheme in
                let r = vm.logResults[name]
                HStack(spacing: 8) {
                    Image(systemName: r != nil ? "checkmark.circle.fill" : "circle")
                        .font(.appLabel)
                        .foregroundColor(r != nil ? Color.appSuccess : Color.appTextSecondary)
                    VStack(alignment: .leading, spacing: 1) { // ponytail: micro-align, hors échelle volontaire
                        Text(name).font(.appLabel).fontWeight(r != nil ? .semibold : .regular)
                            .foregroundColor(r != nil ? Color.appTextPrimary : Color.appTextSecondary)
                        // Prescription du jour si présente (même source que le nombre de séries, E point 2).
                        Text(prescription(for: name, scheme: scheme)?.label ?? scheme).font(.appMicro).foregroundColor(Color.appTextSecondary)
                    }
                    Spacer()
                    if let r = r {
                        VStack(alignment: .trailing, spacing: 1) { // ponytail: micro-align, hors échelle volontaire
                            Text(UnitSettings.shared.format(r.weight))
                                .font(.appCaption).fontWeight(.bold).foregroundColor(Color.forge)
                            Text(r.reps).font(.appMicro).foregroundColor(Color.appTextSecondary)
                        }
                    } else {
                        Text("—").font(.appCaption).foregroundColor(Color.appTextSecondary)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                Divider().background(Color.appSeparatorSubtle).padding(.horizontal, 16)
            }
        }
        .background(Color.appCard).cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appSurfaceInset, lineWidth: 1))
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var exerciseSection: some View {
        if showSummary {
            sessionSummaryTable
        } else if isEditMode {
            editableExerciseSection
        } else {
            activeExerciseSection
        }
    }

    private var editableExerciseSection: some View {
        VStack(spacing: 0) {
            ForEach(exercises, id: \.0) { name, scheme in
                editModeRow(name: name, scheme: scheme)
            }
            Button { addTarget = SeanceName(id: data.today) } label: {
                HStack {
                    Image(systemName: "plus.circle.fill").foregroundColor(Color.forge)
                    Text("Ajouter un exercice")
                        .font(.appLabel)
                        .foregroundColor(Color.forge)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .background(Color.appCard)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.forge.opacity(0.2), lineWidth: 1))
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var activeExerciseSection: some View {
        VStack(spacing: 8) {
            ForEach(partitionedItems.map { (identity: renderIdentity($0), item: $0) }, id: \.identity) { row in
                let item = row.item
                if item.id == partitionedItems.first(where: { presentationState($0) == .logged })?.id {
                    completedHeader
                }
                let isInCompleted = presentationState(item) == .logged
                let hidden = collapsedCompleted && isInCompleted
                renderExerciseItem(item)
                    .frame(height: hidden ? 0 : nil)
                    .clipped()
                    .opacity(hidden ? 0 : 1)
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: vm.logResults.count)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: collapsedCompleted)
        .onPreferenceChange(CardHeightKey.self) { cardHeights.merge($0) { $1 } }

        if let msg = orderSaveError {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundColor(Color.appDanger)
                    Text("Ordre non sauvegardé — il sera perdu si tu quittes")
                        .font(.appCaption).foregroundColor(Color.appDanger)
                    Spacer()
                    Button("Réessayer") {
                        orderSaveError = nil
                        Task { await saveOrder(exerciseOrder) }
                    }
                    .font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.forge)
                    Button { orderSaveError = nil } label: {
                        Image(systemName: "xmark").font(.appCaption).foregroundColor(Color.appTextSecondary)
                    }
                }
                if !msg.isEmpty {
                    Text(msg)
                        .font(.appMicro).foregroundColor(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.appDanger.opacity(0.08))
            .cornerRadius(8)
            .padding(.horizontal, 16)
        }

        if let msg = addError {
            inlineMutationError(label: "Ajout exercice échoué", detail: msg) {
                addError = nil
            }
        }

        if let msg = editError {
            inlineMutationError(label: "Modification exercice échouée", detail: msg) {
                editError = nil
            }
        }

        if let msg = sessionOverrideError {
            inlineMutationError(label: "Changement de séance échoué", detail: msg) {
                sessionOverrideError = nil
            }
        }

        if deloadStatusUnavailable {
            Text("Statut de décharge indisponible — séries non réduites")
                .font(.appCaption).foregroundColor(Color.appTextSecondary)
                .padding(.horizontal, 16)
        }

        if inventoryLoadError != nil && inventory.isEmpty {
            // Le sélecteur d'exercices n'a pas pu charger → remplace le bouton
            // "Ajouter un exercice" par un message + Réessayer (sinon l'utilisateur
            // ouvrirait un sheet avec une liste vide, sans comprendre pourquoi).
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundColor(Color.appDanger)
                Text("Impossible de charger les exercices")
                    .font(.appCaption).foregroundColor(Color.appDanger)
                Spacer()
                Button {
                    Task { await loadInventory() }
                } label: {
                    Text("Réessayer")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(Color.forge)
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.appDanger.opacity(0.08))
            .cornerRadius(8)
            .padding(.horizontal, 16)
        } else {
        Button { showAddLocal = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle")
                    .font(.appCaption)
                Text("Ajouter un exercice")
                    .font(.appCaption).fontWeight(.semibold)
            }
            .foregroundColor(Color.appTextSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        }
    }

    /// Banner d'erreur mutation inline et discret. Pattern unique pour
    /// add/edit/session : label court en rouge + msg serveur en gris + [x] dismiss.
    /// Pas de retry : l'utilisateur relance l'action en répétant son geste.
    @ViewBuilder
    private func inlineMutationError(label: String, detail: String, onDismiss: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill").foregroundColor(Color.appDanger)
                Text(label).font(.appCaption).foregroundColor(Color.appDanger)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.appCaption).foregroundColor(Color.appTextSecondary)
                }
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(.appMicro).foregroundColor(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.appDanger.opacity(0.08))
        .cornerRadius(8)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func editModeRow(name: String, scheme: String) -> some View {
        HStack(spacing: 12) {
            Button { exercisePendingDeletion = name } label: {
                Image(systemName: "minus.circle.fill")
                    .themeTitle(size: 22).font(.appTitle).foregroundColor(Color.appDanger)
            }
            .accessibilityLabel("Supprimer \(name)")
            .confirmationDialog("Supprimer cet exercice ?", isPresented: Binding(
                get: { exercisePendingDeletion == name },
                set: { if !$0 { exercisePendingDeletion = nil } }
            ), titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) {
                    exercisePendingDeletion = nil
                    Task { await deleteExercise(name) }
                }
                Button("Annuler", role: .cancel) { exercisePendingDeletion = nil }
            } message: {
                Text("« \(name) » sera retiré de cette séance uniquement. Le programme enregistré et les logs existants ne seront pas supprimés.")
            }
            Button {
                editTarget = ExerciseTarget(seance: data.today, exercise: name, scheme: scheme)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).font(.appLabel).fontWeight(.regular).foregroundColor(.appTextPrimary)
                        Text(scheme).font(.appCaption).foregroundColor(Color.appTextSecondary)
                    }
                    Spacer()
                    Image(systemName: "pencil").font(.appLabel).foregroundColor(Color.forge)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.appCard)
        Divider().background(Color.appSeparatorSubtle).padding(.horizontal, 16)
    }

    // MARK: - Section separator helpers (PROB-11)

    private func isItemLogged(_ item: ExerciseRenderItem) -> Bool {
        switch item {
        case .superset(_, _, let entry, _, _, _):
            return vm.logResults[entry.a] != nil && vm.logResults[entry.b] != nil
        case .solo(let name, _, _):
            return vm.logResults[name] != nil || mobilityChecked.contains(name)
        }
    }

    // MARK: - Partition Complétés (D1)

    private func presentationState(_ item: ExerciseRenderItem) -> ActiveExercisePresentation {
        func state(_ name: String) -> ActiveExercisePresentation {
            if vm.logResults[name] != nil || mobilityChecked.contains(name) { return .logged }
            return skippedExercises.contains(name) ? .skipped : .pending
        }
        switch item {
        case .solo(let name, _, _): return state(name)
        case .superset(_, _, let entry, _, _, _): return .unit([state(entry.a), state(entry.b)])
        }
    }

    private func renderIdentity(_ item: ExerciseRenderItem) -> String {
        let scope = "\(data.todayDate)|\(vm.draftSessionType)|\(data.today)"
        switch item {
        case .solo(let name, _, _): return "\(scope)|\(data.exerciseIds[name] ?? name)"
        case .superset(_, let group, let entry, _, _, _):
            return "\(scope)|superset|\(group)|\(data.exerciseIds[entry.a] ?? entry.a)|\(data.exerciseIds[entry.b] ?? entry.b)"
        }
    }

    private var partitionedItems: [ExerciseRenderItem] {
        ActiveExercisePresentation.ordered(exerciseRenderItems, state: presentationState)
    }

    private var loggedCount: Int {
        exerciseRenderItems.filter { isItemLogged($0) }.count
    }

    // MARK: - Sticky header (D2)

    private var firstUnloggedName: String? {
        return exercises.first { vm.logResults[$0.0] == nil && !mobilityChecked.contains($0.0) && !skippedExercises.contains($0.0) && !isBonus($0.0) }?.0
    }

    private var currentExerciseName: String {
        lastOpenedExercise ?? firstUnloggedName ?? data.today
    }

    /// « 2/4 » : série en cours de l'exercice présenté ; nil sans compteur.
    private var setCounter: String? {
        activeSetProgress.setCount > 0
            ? "\(min(activeSetProgress.setIndex + 1, activeSetProgress.setCount))/\(activeSetProgress.setCount)" : nil
    }

    // MARK: - Focus (étape 4.3)

    /// Focus demandé : flag actif, séance démarrée, hors récap/édition, liste non demandée.
    private var focusRequested: Bool {
        focusModeEnabled && vm.sessionStarted && !showSummary && !isEditMode && !focusShowsList
    }

    /// Exercice courant affiché en Focus (nom, schéma, suivant) — nil s'il n'y en a pas.
    private var focusTarget: (name: String, scheme: String, next: String?)? {
        let name = currentExerciseName
        guard name != data.today, let idx = exercises.firstIndex(where: { $0.0 == name }) else { return nil }
        return (name, exercises[idx].1, idx + 1 < exercises.count ? exercises[idx + 1].0 : nil)
    }

    /// Focus réellement affiché : une seule carte (l'exercice courant), uniquement s'il compte des reps.
    private var focusEngaged: Bool {
        guard focusRequested, let target = focusTarget else { return false }
        return FocusEligibility.isEligible(trackingType: trackingType(for: target.name))
    }

    /// Ce que Focus devrait afficher ; la vue n'affiche que focusPresentedName, synchronisé par la porte.
    private var focusDesiredName: String? {
        if focusRequested, let pinned = focusTransitionName, exercises.contains(where: { $0.0 == pinned }) { return pinned }
        return focusEngaged ? focusTarget?.name : nil
    }

    /// Sortie de la Transition : exercice suivant non loggé, sinon la séance (liste, « Terminer la séance »).
    private var focusContinue: FocusContinue {
        let next = firstUnloggedName
        return FocusContinue(label: next.map { "Suivant : \($0)" } ?? "Voir la séance") {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { focusTransitionName = nil }
        }
    }
    private var focusShown: Bool { focusPresentedName != nil }

    /// Lot 0 : bannière non touchée → la séance démarre à la première vraie saisie (même signal que la
    /// première écriture du brouillon). startSession() est idempotent ; la bannière reste prioritaire.
    private func startOnFirstInput() {
        guard !vm.sessionStarted else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82)) {
            vm.startSession()
        }
    }

    // MARK: - Focus superset (étape 4.4d)

    /// Partenaire de superset encore à faire (ni loggé, ni sauté), sinon nil.
    private func pendingPartner(of name: String) -> String? {
        guard let e = sessionSupersets.values.first(where: { $0.a == name || $0.b == name }) else { return nil }
        let partner = e.a == name ? e.b : e.a
        return vm.logResults[partner] == nil && !skippedExercises.contains(partner) ? partner : nil
    }

    /// Une seule fenêtre d'undo croisé (~8 s, comme l'undo de série) : la dernière action remplace la précédente.
    private func armFocusPairUndo(_ undo: FocusPairUndo?) {
        focusPairUndoTask?.cancel(); focusPairUndoTask = nil
        focusPairUndo = undo
        guard undo != nil else { return }
        focusPairUndoTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { focusPairUndo = nil }
        }
    }

    /// Série (ou log) d'un membre, partenaire à faire → main au partenaire PAR LA PORTE
    /// (lastOpenedExercise → focusDesiredName → FocusSwitch.perform), undo affiché chez lui.
    private func focusHandOff(from name: String, _ kind: FocusPairUndoKind) {
        guard let partner = pendingPartner(of: name) else { armFocusPairUndo(nil); return }   // on reste : undo local
        let label: String
        switch kind {
        case .set(let undo): label = "Annuler · \(name) S\(undo.fromIndex + 1)"
        case .log: label = "Annuler le log · \(name)"
        }
        armFocusPairUndo(FocusPairUndo(exercise: name, kind: kind, label: label))
        lastOpenedExercise = partner
    }

    /// Undo croisé touché : retour sur le membre (par la porte) ; sa carte applique l'undo au montage.
    private func undoAcrossPair(_ undo: FocusPairUndo) {
        armFocusPairUndo(nil)
        focusPendingUndo = undo
        lastOpenedExercise = undo.exercise
    }

    private func toggleEditMode() { FocusSwitch.perform { withAnimation { isEditMode.toggle() } } }
    private func toggleSummary() { FocusSwitch.perform { withAnimation { showSummary.toggle() } } }

    /// Focus demandé mais exercice non éligible (chronométré, cardio, mobilité) → liste + bandeau.
    private var focusFallbackToList: Bool {
        guard focusRequested, let target = focusTarget else { return false }
        return !FocusEligibility.isEligible(trackingType: trackingType(for: target.name))
    }

    /// Chrome sur UNE ligne : « Pendlay Row · S2/4 » + « Liste ».
    @ViewBuilder private var focusChrome: some View {
        HStack(spacing: 12) {
            let progress = activeSetProgress.setCount > 0
                ? " · S\(min(activeSetProgress.setIndex + 1, activeSetProgress.setCount))/\(activeSetProgress.setCount)" : ""
            if let name = focusPresentedName, let partner = pendingPartner(of: name) {
                // 4.4d : « Bench S2/4 ⇄ Dips » — seul le partenaire est tronqué, jamais le compteur.
                HStack(spacing: 6) {
                    Text(name).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(2)
                    if activeSetProgress.setCount > 0 {
                        Text("S\(min(activeSetProgress.setIndex + 1, activeSetProgress.setCount))/\(activeSetProgress.setCount)")
                            .fixedSize().layoutPriority(3)
                    }
                    Text("⇄ \(partner)").lineLimit(1).truncationMode(.tail)
                        .foregroundColor(Color.appTextSecondary)
                }
                .font(.appHeadline).foregroundColor(.appTextPrimary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(name)\(progress), superset avec \(partner)")
            } else {
                Text((focusPresentedName ?? "") + progress)
                    .font(.appHeadline).foregroundColor(.appTextPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 8)
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { focusShowsList = true }
            } label: {
                Label("Liste", systemImage: "list.bullet")
                    .font(.appLabel.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(Color.forge)
            .accessibilityLabel("Afficher la liste des exercices")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    /// Une seule carte, en présentation .focus (même builder que la liste → même logique, mêmes callbacks).
    @ViewBuilder private var focusExerciseSection: some View {
        if let name = focusPresentedName, let idx = exercises.firstIndex(where: { $0.0 == name }) {
            let target = (name: name, scheme: exercises[idx].1,
                          next: exercises[(idx + 1)...].first { !isBonus($0.0) }?.0)
            let member = sessionSupersets.values.first { $0.a == target.name || $0.b == target.name }
            draggableCard(name: target.name, scheme: target.scheme, nextExerciseName: target.next,
                          forceNoRest: member?.a == target.name,
                          restOverride: member.flatMap { $0.b == target.name ? SupersetRest.secondMemberRest($0.rest) : nil },
                          presentation: .focus)
            // 4.4a : la carte occupe la hauteur visible → « Série terminée » fixé en bas, sous le pouce.
            .containerRelativeFrame(.vertical, alignment: .top) { height, _ in max(0, height - 32) }
        }
    }

    /// Retour en Focus depuis la liste (la liste reste à un geste dans l'autre sens).
    @ViewBuilder private var focusReturnBanner: some View {
        if focusModeEnabled && focusShowsList && vm.sessionStarted && !showSummary && !isEditMode {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { focusShowsList = false }
            } label: {
                Label("Revenir au mode Focus", systemImage: "scope")
                    .font(.appLabel.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundColor(Color.forge)
            .padding(.horizontal, 16)
        }
    }

    private var showStickyHeader: Bool {
        !isEditMode && !showSummary && !exerciseRenderItems.isEmpty
            && currentExerciseName != data.today
    }

    @ViewBuilder private var stickyHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            if progressComplete {
                Text("SÉANCE TERMINÉE")
                    .font(.appMicro).fontWeight(.bold).tracking(2)
                    .foregroundColor(Color.appTextMuted)
            } else if progressTotal == 0 {
                Text("MOBILITÉ")
                    .font(.appMicro).fontWeight(.bold).tracking(2)
                    .foregroundColor(Color.appTextMuted)
            } else if let counter = setCounter {
                // Progression séance = puces du navigateur (représentation unique).
                // Ici seulement le compteur de séries, absent ailleurs.
                Text("S\(counter)")
                    .font(.appMicro).fontWeight(.bold).tracking(2)
                    .foregroundColor(Color.appTextMuted)
            }
            Text(currentExerciseName)
                .font(dynamicTypeSize.isAccessibilitySize ? .headline : .appHeadline).fontWeight(.bold)
                .foregroundColor(Color.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.appSurfaceInset).frame(height: 1)
        }
    }

    @ViewBuilder private var completedHeader: some View {
        Button {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                collapsedCompleted.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Rectangle().fill(Color.appSurfaceInset).frame(height: 1)
                HStack(spacing: 8) {
                    Image(systemName: collapsedCompleted ? "chevron.down" : "chevron.up")
                        .font(.appMicro).fontWeight(.bold)
                    Text("COMPLÉTÉS (\(loggedCount))")
                        .font(.appMicro).fontWeight(.bold).tracking(2)
                }
                .foregroundColor(Color.appTextMuted)
                .fixedSize()
                Rectangle().fill(Color.appSurfaceInset).frame(height: 1)
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .transition(.opacity)
    }

    // MARK: - Superset render model

    private enum ExerciseRenderItem: Identifiable {
        case superset(id: String, group: String, entry: SupersetEntry, schemeA: String, schemeB: String, nextName: String?)
        case solo(name: String, scheme: String, next: String?)
        var id: String {
            switch self {
            case .superset(let id, _, _, _, _, _): return id
            case .solo(let name, _, _): return name
            }
        }
    }

    private var exerciseRenderItems: [ExerciseRenderItem] {
        guard !sessionSupersets.isEmpty else {
            let exs = exercises
            return exs.enumerated().map { idx, pair in
                .solo(name: pair.0, scheme: pair.1, next: idx + 1 < exs.count ? exs[idx + 1].0 : nil)
            }
        }
        var ssLookup: [String: (group: String, entry: SupersetEntry)] = [:]
        for (group, entry) in sessionSupersets {
            ssLookup[entry.a] = (group, entry)
            ssLookup[entry.b] = (group, entry)
        }
        var rendered = Set<String>()
        var items: [ExerciseRenderItem] = []
        let exs = exercises
        for (idx, pair) in exs.enumerated() {
            let name = pair.0
            guard !rendered.contains(name) else { continue }
            if let ss = ssLookup[name], ss.entry.a == name {
                let bName = ss.entry.b
                let schemeB = exs.first(where: { $0.0 == bName })?.1 ?? ""
                let bIdx = exs.firstIndex(where: { $0.0 == bName }) ?? idx
                let nextAfterB = bIdx + 1 < exs.count ? exs[bIdx + 1].0 : nil
                items.append(.superset(id: "ss_\(ss.group)", group: ss.group, entry: ss.entry,
                                       schemeA: pair.1, schemeB: schemeB, nextName: nextAfterB))
                rendered.insert(name)
                rendered.insert(bName)
            } else {
                let next = idx + 1 < exs.count ? exs[idx + 1].0 : nil
                items.append(.solo(name: name, scheme: pair.1, next: next))
                rendered.insert(name)
            }
        }
        return items
    }

    @ViewBuilder
    private func renderExerciseItem(_ item: ExerciseRenderItem) -> some View {
        switch item {
        case .superset(_, let group, let entry, let schemeA, let schemeB, let nextName):
            supersetBlock(group: group, entry: entry, schemeA: schemeA, schemeB: schemeB, nextName: nextName)
        case .solo(let name, let scheme, let next):
            draggableCard(name: name, scheme: scheme, nextExerciseName: next)
        }
    }

    @ViewBuilder
    private func supersetBlock(group: String, entry: SupersetEntry, schemeA: String, schemeB: String, nextName: String?) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(group)
                    .font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.forge)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.forge.opacity(0.15))
                    .clipShape(Capsule())
                Text("Superset")
                    .font(.appCaption).fontWeight(.medium)
                    .foregroundColor(Color.appTextSecondary)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.appMicro)
                    Text("\(SupersetRest.secondMemberRest(entry.rest)) s repos")
                        .font(.appCaption).fontWeight(.medium)
                }
                .foregroundColor(Color.appTextSecondary)
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        _ = sessionSupersets.removeValue(forKey: entry.a)
                    }
                } label: {
                    Text("Dissocier")
                        .font(.appCaption)
                        .foregroundColor(Color.appTextSecondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 16)

            draggableCard(name: entry.a, scheme: schemeA, nextExerciseName: nil, forceNoRest: true)

            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.appCaption)
                Text("enchaîner")
                    .font(.appCaption).fontWeight(.semibold)
            }
            .foregroundColor(Color.forge)
            .frame(maxWidth: .infinity, alignment: .center)

            draggableCard(name: entry.b, scheme: schemeB, nextExerciseName: nextName,
                          restOverride: SupersetRest.secondMemberRest(entry.rest))
        }
    }

    @ViewBuilder
    private func draggableCard(name: String, scheme: String, nextExerciseName: String? = nil,
                               forceNoRest: Bool = false, restOverride: Int? = nil,
                               presentation: ExerciseCardPresentation = .list) -> some View {
        let isDragging = draggingName == name
        let shift = shiftY(for: name)
        let originalName = swappedExercises[name]
        let effectiveWeightData = swapWeightData[name] ?? data.weights[name]
        let logged   = vm.logResults[name] != nil
        let hasDraft = SessionDraftStore.load(date: data.todayDate, sessionType: vm.draftSessionType)
            .contains(where: { $0.name == name })
        let canMove  = !logged && !hasDraft
        let moveAccessory: AnyView? = canMove ? AnyView(
            // Étape 3b/4 — bouton flèche visible (tap direct) + contextMenu long-press
            // pour destination bonus. Intégré via topAccessory pour rester dans le flux
            // de la carte (auparavant overlay topTrailing → chevauchait headerTrailing).
            Button {
                let targetSlot: SessionKind = isSecondSession ? .morning : .evening
                performMove(name: name, to: targetSlot)
            } label: {
                HStack(spacing: 4) {
                    if isSecondSession {
                        Image(systemName: "arrow.left")
                        Text("Matin")
                    } else {
                        Text("Soir")
                        Image(systemName: "arrow.right")
                    }
                }
                .font(.appMicro.weight(.semibold))
                .foregroundColor(Color.forge)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.appCard)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.forge.opacity(0.3), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    performMove(name: name, to: .bonus)
                } label: {
                    Label("Déplacer vers Bonus", systemImage: "sparkles")
                }
            }
        ) : nil
        let card = ExerciseCard(
            name: name,
            scheme: scheme,
            weightData: effectiveWeightData,
            equipmentType: equipmentType(for: name),
            trackingType: trackingType(for: name),
            isUnilateral: isUnilateral(for: name),
            bodyWeight: APIService.shared.dashboard?.profile.weight ?? 0,
            isSecondSession: isSecondSession,
            isBonusSession: isBonusSession, isBonus: isBonus(name),
            rirLabel: data.exerciseMeta[name]?.rirLabel(
                exercise: name, cycle: data.mesocycle.map { ($0.week, $0.isDeloadToday) }),
            restSeconds: forceNoRest ? nil : (restOverride ?? restSeconds(for: name)),
            prescription: prescription(for: name, scheme: scheme),
            suggestion: data.exerciseSuggestions?[name],
            hint: inventoryHints[name],
            logResult: Binding(get: { vm.logResults[name] },
                               set: { vm.logResults[name] = vm.mergingRestoredSets($0, name: name) }),
            onLogged: {
                // 4.4c : Transition, sortie manuelle — 4.4d : seulement à la fin réelle de la paire.
                if presentation == .focus && pendingPartner(of: name) == nil {
                    armFocusPairUndo(nil)
                    focusTransitionName = name
                }
                let loggedNames = Set(vm.logResults.keys)
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                    expandedExercises.remove(name)
                }
                if let next = exercises.first(where: { !loggedNames.contains($0.0) && !skippedExercises.contains($0.0) && $0.0 != name && !isBonus($0.0) }) {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                        expandedExercises.insert(next.0)
                        lastOpenedExercise = next.0
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                            scrollProxy?.scrollTo(next.0, anchor: .top)
                        }
                    }
                }
            },
            isExpanded: expandedExercises.contains(name),
            isFocused: name == lastOpenedExercise,
            onToggle: {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                    if expandedExercises.contains(name) {
                        expandedExercises.remove(name)
                        if lastOpenedExercise == name { lastOpenedExercise = expandedExercises.first }
                    } else {
                        expandedExercises.insert(name)
                        lastOpenedExercise = name
                    }
                }
            },
            nextExerciseName: nextExerciseName,
            isReplaced: originalName != nil,
            originalName: originalName,
            onSwap: {
                swapPending = name
                showSwapSheet = true
            },
            movementPattern: inventoryPatterns[name] ?? "",
            topAccessory: moveAccessory,
            showsReorderHandle: true,
            isChecked: mobilityChecked.contains(name),
            onCheckToggle: {
                let checked = !mobilityChecked.contains(name)
                let store = ExerciseDraftPersistence(date: data.todayDate, sessionType: vm.draftSessionType, exerciseName: name)
                if store.saveMobilityChecked(checked) {
                    if checked { mobilityChecked.insert(name) } else { mobilityChecked.remove(name) }
                    startOnFirstInput()   // case cochée = saisie (brouillon écrit)
                }
            },
            sessionDate: data.todayDate,
            recoveredInitialState: vm.restoredHydration(name: name, equipment: equipmentType(for: name),
                                                        tracking: trackingType(for: name),
                                                        unilateral: isUnilateral(for: name),
                                                        displayWeight: UnitSettings.shared.display),
            restoredLogUnreadable: vm.restoredLogUnreadable(name: name, equipment: equipmentType(for: name),
                                                            tracking: trackingType(for: name),
                                                            unilateral: isUnilateral(for: name),
                                                            displayWeight: UnitSettings.shared.display),
            onSkippedChanged: { skipped in
                if skipped {
                    skippedExercises.insert(name)
                    expandedExercises.remove(name)
                    if lastOpenedExercise == name { lastOpenedExercise = firstUnloggedName }
                } else {
                    skippedExercises.remove(name)
                }
            },
            // Compteur « S n/N » piloté par la carte PRÉSENTÉE (Focus : épinglée en Transition), sinon la courante.
            onSetChange: name == (focusPresentedName ?? currentExerciseName) ? { idx, count in
                activeSetProgress = (idx, count)
                #if DEBUG
                FocusSwitch.debugSetProgress = (name, idx, count)
                #endif
            } : nil,
            onFirstInput: startOnFirstInput,
            presentation: presentation,
            focusContinue: presentation == .focus ? focusContinue : nil,
            pairPartnerPending: presentation == .focus && pendingPartner(of: name) != nil,
            onSetCompleted: presentation == .focus ? { kind in focusHandOff(from: name, kind) } : nil,
            pairUndo: presentation == .focus ? focusPairUndo.flatMap { undo in
                undo.exercise == name ? nil : FocusContinue(label: undo.label) { undoAcrossPair(undo) }
            } : nil,
            pendingPairUndo: presentation == .focus ? focusPendingUndo.flatMap { undo in
                undo.exercise == name ? (kind: undo.kind, consumed: { focusPendingUndo = nil }) : nil
            } : nil,
            // 6c : Repos pour un exercice seul et pour B (fin de tour) ; jamais pour A.
            focusRestAllowed: presentation == .focus && !sessionSupersets.values.contains { $0.a == name },
            focusRestIsDefault: presentation == .focus && sessionSupersets.values.contains { $0.b == name && $0.rest == nil }
        )

        // Row sous la carte selon la SOURCE réelle du poids affiché :
        //  - Historique réel → rien.
        //  - Estimé (conversion) → "estimé" + "Réessayer" uniquement si le fetch a raté.
        //  - Aucun poids + fetch raté → "Poids précédent indisponible · Réessayer".
        //  - Aucun poids + pas de fetch raté → rien (branche "no weight at all").
        let isEstimated = swapWeightEstimated.contains(name)
        let fetchFailed = weightFetchFailed.contains(name)
        let hasWeight   = (effectiveWeightData?.currentWeight ?? 0) > 0
        let showEstimatedBadge      = isEstimated
        let showUnavailableRow      = fetchFailed && !hasWeight && !isEstimated

        VStack(spacing: 4) {
            card
            if showEstimatedBadge {
                estimatedWeightRow(for: name, showRetry: fetchFailed)
            } else if showUnavailableRow {
                weightFetchFailedRow(for: name)
            }
        }
            .id(name)
            .padding(.horizontal, 16)
            .background(GeometryReader { geo in
                Color.clear.preference(key: CardHeightKey.self, value: [name: geo.size.height])
            })
            .overlay(alignment: .topLeading) {
                // Gesture is restricted to the drag handle area so ScrollView can scroll freely
                Color.clear
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .padding(.leading, 16)
                    .gesture(dragGesture(for: name))
            }
            .scaleEffect(isDragging ? 1.03 : 1.0, anchor: .center)
            .shadow(color: isDragging ? .black.opacity(0.45) : .clear, radius: isDragging ? 18 : 0)
            .offset(y: isDragging ? dragOffset : shift)
            .zIndex(isDragging ? 1 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: shift)
            .animation(.spring(response: 0.2, dampingFraction: 0.9), value: isDragging)
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    @ViewBuilder
    private func estimatedWeightRow(for name: String, showRetry: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.appMicro).foregroundColor(Color.appTextSecondary)
            Text("estimé")
                .font(.appMicro).foregroundColor(Color.appTextSecondary)
            Spacer(minLength: 4)
            if showRetry {
                Button {
                    Task { await retryWeightFetch(for: name) }
                } label: {
                    Text("Réessayer")
                        .font(.appMicro.weight(.semibold))
                        .foregroundColor(Color.forge)
                        .frame(minWidth: 44, minHeight: 32)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(Color.appSurfaceInset)
        .cornerRadius(6)
    }

    @ViewBuilder
    private func weightFetchFailedRow(for name: String) -> some View {
        let retried = weightFetchRetryFailed.contains(name)
        HStack(spacing: 6) {
            Image(systemName: retried ? "exclamationmark.triangle.fill" : "chart.bar.doc.horizontal")
                .font(.appMicro).foregroundColor(retried ? .appDanger : Color.appTextSecondary)
            Text(retried ? "Nouvel échec — réessayer ?" : "Poids précédent indisponible")
                .font(.appMicro).foregroundColor(retried ? .appDanger : Color.appTextSecondary)
            Spacer(minLength: 4)
            Button {
                Task { await retryWeightFetch(for: name) }
            } label: {
                Text("Réessayer")
                    .font(.appMicro.weight(.semibold))
                    .foregroundColor(Color.forge)
                    .frame(minWidth: 44, minHeight: 32)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(Color.appSurfaceInset)
        .cornerRadius(6)
    }

    /// Relance fetchExerciseWeightData pour cet exercice seulement. Succès →
    /// retire de weightFetchFailed + met à jour swapWeightData. Échec → marque
    /// weightFetchRetryFailed pour que le libellé passe en "Nouvel échec" (le
    /// user voit que son clic a été pris en compte et a raté).
    private func retryWeightFetch(for name: String) async {
        do {
            let fetched = try await APIService.shared.fetchExerciseWeightData(name: name)
            await MainActor.run {
                // Succès avec historique RÉEL → remplace l'estimation + badge disparaît.
                // Succès sans historique → on garde l'estimation existante si elle existe.
                if let fetched, (fetched.currentWeight ?? 0) > 0 {
                    swapWeightData[name] = fetched
                    swapWeightEstimated.remove(name)
                }
                weightFetchFailed.remove(name)
                weightFetchRetryFailed.remove(name)
            }
        } catch {
            logger.error("retryWeightFetch: \(error.localizedDescription)")
            await MainActor.run { weightFetchRetryFailed.insert(name) }
        }
    }

    /// Étape 5 — aligné sur SeanceView L511 / BonusSeanceView L318 : écouter
    /// l'événement (pas l'action) pour rafraîchir le plan local (localProgram
    /// + exerciseOrder + inventoryXxx). Sans ça, un move pendant séance active
    /// retire l'exo côté backend mais la vue reste sur son snapshot @State —
    /// l'exo ne disparaît pas.
    ///
    /// vm.load() D'ABORD : refetch /api/seance_data qui applique les overrides
    /// via _day_plan["morning"] (workout_schedule.py:63-66). loadInventory
    /// seul tape sur /api/programme_data qui ignore les overrides
    /// (data_views.py:254-257) → l'exo pushed to soir réapparaîtrait dans le
    /// plan brut. Puis reseed manuellement depuis vm.seanceData car `data`
    /// (let du struct) reste stale dans cette Task — SwiftUI re-render le
    /// struct avec le nouveau data mais notre closure garde l'ancien.
    /// loadInventory ensuite pour rafraîchir le catalogue (types/schemes/muscles).
    private func handlePlanOverridesChanged(_ note: Notification) {
        Task {
            await vm.load()
            await MainActor.run {
                guard let sd = vm.seanceData else { return }
                let fresh = sd.fullProgram[sd.today]?.mapValues { $0.value } ?? [:]
                let order = sd.exerciseOrder[sd.today] ?? fresh.keys.sorted()
                self.localProgram     = fresh
                self.exerciseOrder    = order
                self.sessionSupersets = sd.exerciseSupersets[sd.today] ?? [:]
            }
            await loadInventory()
        }
    }

    /// Extrait du tap "→ Soir"/"← Matin" (étape 3b) — même logique réutilisée
    /// par le contextMenu long-press "→ Bonus" (étape 4b-ii). Lookup id
    /// AVANT le POST : fail fast si nil (doctrine — jamais de matching
    /// name→id à l'écrit).
    private func performMove(name: String, to slot: SessionKind) {
        // Étape 5 — race guard : entre l'ouverture du contextMenu et le tap,
        // l'exo peut être devenu loggé/draft (séance active, état bouge en
        // temps réel). canMove au render ne couvre pas cette fenêtre — on
        // re-check à l'exécution. Abort silencieux si périmé.
        let nowLogged = vm.logResults[name] != nil
        let nowDraft  = SessionDraftStore.load(date: data.todayDate, sessionType: vm.draftSessionType)
            .contains(where: { $0.name == name })
        guard !nowLogged && !nowDraft else { return }

        guard let exoId = data.exerciseIds[name] else {
            toast = ToastMessage(message: "Impossible de résoudre '\(name)' — recharge la séance.", style: .error)
            return
        }
        Task {
            do {
                try await APIService.shared.movePlannedExercise(
                    date: data.todayDate, exerciseId: exoId, to: slot
                )
                let dest: String
                switch slot {
                case .morning: dest = "Matin"
                case .evening: dest = "Soir"
                case .bonus:   dest = "Bonus"
                }
                await MainActor.run {
                    toast = ToastMessage(message: "Déplacé vers \(dest)", style: .success)
                }
                NotificationCenter.default.post(name: .planOverridesDidChange, object: nil)
            } catch let APIError.serverError(code, _) where code == 409 {
                await MainActor.run {
                    toast = ToastMessage(message: "Exo déjà loggé aujourd'hui — non déplaçable.", style: .error)
                }
            } catch {
                await MainActor.run {
                    toast = ToastMessage(message: "Déplacement échoué : \(error.localizedDescription)", style: .error)
                }
            }
        }
    }

    private func dragGesture(for name: String) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                switch value {
                case .second(true, let drag?):
                    if draggingName == nil {
                        draggingName = name
                        triggerImpact(style: .medium)
                    }
                    dragOffset = drag.translation.height
                default:
                    break
                }
            }
            .onEnded { _ in
                if let dragging = draggingName {
                    let to = proposedDropIndex
                    if let from = exerciseOrder.firstIndex(of: dragging), from != to {
                        withAnimation(.spring(response: 0.28)) {
                            exerciseOrder.move(fromOffsets: IndexSet(integer: from),
                                               toOffset: to > from ? to + 1 : to)
                        }
                        let newOrder = exerciseOrder
                        Task { await saveOrder(newOrder) }
                    }
                }
                withAnimation(.spring(response: 0.28)) {
                    draggingName = nil
                    dragOffset   = 0
                }
            }
    }

    // MARK: - Drag helpers

    private var proposedDropIndex: Int {
        guard let name = draggingName,
              let fromIdx = exerciseOrder.firstIndex(of: name) else { return 0 }
        let slotH = (cardHeights[name] ?? 200) + 12
        let steps = Int((dragOffset / slotH).rounded())
        return max(0, min(exerciseOrder.count - 1, fromIdx + steps))
    }

    private func shiftY(for cardName: String) -> CGFloat {
        guard let dragging = draggingName, dragging != cardName,
              let from = exerciseOrder.firstIndex(of: dragging),
              let idx  = exerciseOrder.firstIndex(of: cardName) else { return 0 }
        let to = proposedDropIndex
        let h  = (cardHeights[dragging] ?? 200) + 12
        if from < to, idx > from, idx <= to { return -h }
        if from > to, idx >= to,  idx < from { return  h }
        return 0
    }

    @ViewBuilder private var optionalAddonsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OPTIONNEL")
                .font(.appMicro).fontWeight(.bold).tracking(2)
                .foregroundColor(Color.appTextMuted)
            HStack(spacing: 8) {
                Button(action: { showAddCardio = true }) {
                    HStack(spacing: 8) {
                        Image(systemName: cardioCount > 0 ? "plus.circle.fill" : "figure.run")
                            .font(.appLabel)
                        Text(cardioCount > 0 ? "Cardio ×\(cardioCount) — Ajouter +" : "Ajouter Cardio")
                            .font(.appLabel).fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 12)
                    .background(Color.appSurfaceInset.opacity(0.55))
                    .foregroundColor(cardioCount > 0 ? Color.appSuccess : Color.appTextSecondary)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.appSeparator, lineWidth: .appHairline)
                    )
                }

                Button(action: { showAddHIIT = true }) {
                    HStack(spacing: 8) {
                        Image(systemName: hiitCount > 0 ? "plus.circle.fill" : "bolt.fill")
                            .font(.appLabel)
                        Text(hiitCount > 0 ? "HIIT ×\(hiitCount) — Ajouter +" : "Ajouter HIIT")
                            .font(.appLabel).fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 12)
                    .background(Color.appSurfaceInset.opacity(0.55))
                    .foregroundColor(hiitCount > 0 ? Color.appSuccess : Color.appTextSecondary)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.appSeparator, lineWidth: .appHairline)
                    )
                }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Lecteur : afficheur LCD (ThemeIdentity.sessionDisplay)

    /// Exercice précédent dans l'ordre de la séance ; nil au premier.
    private var previousExerciseName: String? {
        guard let idx = exercises.firstIndex(where: { $0.0 == currentExerciseName }), idx > 0 else { return nil }
        return exercises[idx - 1].0
    }

    private var lecteurPlayer: some View {
        let name = currentExerciseName
        var parts = ["*** \(name.uppercased()) ***"]
        if let counter = setCounter { parts.append("SÉRIE \(counter)") }
        if let scheme = exercises.first(where: { $0.0 == name })?.1 {
            parts.append(prescription(for: name, scheme: scheme)?.label ?? scheme)
        }
        return LecteurPlayerView(title: "Séance · \(data.today)", marquee: parts.joined(separator: " · "),
                                 done: progressDone, total: progressTotal, chrono: vm.chrono, transport: sessionTransport)
    }

    /// Tableau de pointage (Altitude) : exercice · série · charge · RPE, chaque champ seulement s'il existe.
    private func scoreboard(_ board: ThemeScoreboard) -> some View {
        let name = currentExerciseName
        var parts = [name.uppercased()]
        if let counter = setCounter { parts.append("SÉRIE \(counter)") }
        // Charge saisie aujourd'hui, sinon dernière charge enregistrée (dite comme telle).
        if let logged = vm.logResults[name]?.weight, logged > 0 {
            parts.append(UnitSettings.shared.format(logged).uppercased())
        } else if let last = data.weights[name]?.currentWeight, last > 0 {
            parts.append("DERNIÈRE CHARGE \(UnitSettings.shared.format(last).uppercased())")
        }
        if let rpe = vm.logResults[name]?.rpe {
            parts.append("RPE \(rpe.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "fr_CA"))))")
        }
        return ScoreboardSessionView(title: "Séance · \(data.today)",
                                     setNumber: activeSetProgress.setCount > 0 ? min(activeSetProgress.setIndex + 1, activeSetProgress.setCount) : nil,
                                     ticker: parts.joined(separator: " · "), done: progressDone, total: progressTotal,
                                     chrono: vm.chrono, transport: sessionTransport, board: board)
    }

    /// Actions existantes de la séance (afficheur Lecteur, tableau Altitude) ; action absente → bouton absent.
    private var sessionTransport: [LecteurPlayerView.Transport] {
        var transport: [LecteurPlayerView.Transport] = []
        if let prev = previousExerciseName {
            transport.append(.init(id: "Exercice précédent", systemImage: "backward.end.fill", play: "RECUL") {
                // Même geste que toucher l'en-tête de la carte : ouverte et courante, puis amenée à l'écran.
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                    expandedExercises.insert(prev)
                    lastOpenedExercise = prev
                }
                revealExercise(prev)
            })
        }
        if timer.isVisible && !timer.isFinished {
            transport.append(.init(id: timer.isRunning ? "Mettre le repos en pause" : "Reprendre le repos",
                                   systemImage: timer.isRunning ? "pause.fill" : "play.fill",
                                   play: timer.isRunning ? "TEMPS MORT" : "REPRISE ▶\u{FE0E}", accent: true) {
                if timer.isRunning { timer.stop() } else { timer.resume() }
            })
        }
        transport.append(.init(id: "Terminer la séance", systemImage: "stop.fill", play: "FIN", disabled: finishBlocked, action: requestFinish))
        return transport
    }

    /// Amène un exercice à l'écran (puces, playlist, transport) : section Complétés dépliée si besoin, défilement.
    private func revealExercise(_ name: String) {
        if (vm.logResults[name] != nil || mobilityChecked.contains(name)) && collapsedCompleted {
            collapsedCompleted = false
        }
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                scrollProxy?.scrollTo(name, anchor: .top)
            }
        }
    }

    /// Fait, sauté, en cours : état d'un exercice pour les puces et la playlist.
    private func trackState(_ name: String) -> (logged: Bool, skipped: Bool, current: Bool) {
        let logged = vm.logResults[name] != nil || mobilityChecked.contains(name)
        let skipped = !logged && skippedExercises.contains(name)
        return (logged, skipped, !logged && !skipped && name == currentExerciseName)
    }

    /// Playlist (Lecteur) : exercices numérotés, prescription du programme à droite (même source que la vue résumé).
    @ViewBuilder private var sessionPlaylist: some View {
        if let current = AppTheme.shared.identity.listStyle.current,
           !isEditMode, !showSummary, !exercises.isEmpty {
            SessionPlaylistView(
                tracks: exercises.enumerated().map { index, ex in
                    let st = trackState(ex.0)
                    return .init(id: ex.0, number: index + 1, prescription: prescription(for: ex.0, scheme: ex.1)?.label ?? ex.1,
                                 isCurrent: st.current, isDone: st.logged, isSkipped: st.skipped)
                },
                highlight: current.fill, highlightInk: current.ink, onSelect: revealExercise)
        }
    }

    @ViewBuilder private var exerciseNavigator: some View {
        if exercises.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(exercises.enumerated()), id: \.element.0) { index, ex in
                        let st = trackState(ex.0)
                        let isLogged = st.logged, isSkipped = st.skipped, isCurrent = st.current
                        Button {
                            // Reveal the existing destination even when its section is folded.
                            revealExercise(ex.0)
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(index + 1)")
                                    .font(dynamicTypeSize.isAccessibilitySize ? .body.weight(.semibold) : .appLabel.weight(.semibold))
                                    .strikethrough(isSkipped)
                                    .fixedSize()
                                if isLogged {
                                    Image(systemName: "checkmark")
                                        .font(.appCaption)
                                } else if isSkipped {
                                    Image(systemName: "xmark")
                                        .font(.appCaption)
                                }
                            }
                            .foregroundColor(isCurrent ? Color.forge : Color.appTextSecondary)
                            .opacity(isSkipped ? 0.5 : 1)
                            .padding(.horizontal, 8)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(isCurrent ? Color.forge.opacity(0.12) : Color.appSurfaceInset)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(
                                        isCurrent ? Color.forge : Color.appSeparator,
                                        style: StrokeStyle(lineWidth: 1, dash: isSkipped ? [3, 3] : [])
                                    )
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Exercice \(index + 1) sur \(exercises.count), \(ex.0)")
                        .accessibilityValue(
                            isLogged ? (isCurrent ? "Terminé, courant" : "Terminé")
                            : isSkipped ? "Sauté"
                            : (isCurrent ? "Courant" : "Non terminé")
                        )
                        .accessibilityHint("Afficher cet exercice")
                        .accessibilityAddTraits(isCurrent ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
        }
    }

    private var contextSummaryText: String {
        var parts: [String] = []
        if let score = readiness?.score {
            parts.append("readiness \(score)")
        }
        return parts.joined(separator: " · ")
    }

    /// Dérive le label chip depuis le verdict (API unifiée, pas de champ `label`).
    private func readinessLabel(for verdict: String) -> String {
        switch verdict {
        case "go":        return "Go"
        case "moderate":  return "Modéré"
        case "rest":      return "Repos"
        default:          return verdict.capitalized
        }
    }

    /// Dérive la clé couleur pour ReadinessChip depuis le verdict.
    private func readinessColor(for verdict: String) -> String {
        switch verdict {
        case "go":        return "green"
        case "moderate":  return "yellow"
        case "rest":      return "red"
        default:          return "gray"
        }
    }

    @ViewBuilder private var contextToggleButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.22)) { showContextPanel.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text("Contexte")
                    .font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.appTextSecondary)
                Text(contextSummaryText)
                    .font(.appCaption)
                    .foregroundColor(Color.appTextSecondary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.appMicro).fontWeight(.bold)
                    .foregroundColor(Color.appTextSecondary)
                    .rotationEffect(.degrees(showContextPanel ? 180 : 0))
            }
            .frame(minHeight: 44)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.appSeparatorSubtle).frame(height: .appHairline)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var contextPanel: some View {
        VStack(spacing: 8) {
            // Readiness chip — label + color dérivés du verdict (API unifiée).
            // Échec de fetch → "—" discret au lieu de disparition silencieuse.
            // Score ou verdict absent (données insuffisantes) → même « — » discret qu'un échec.
            if let r = readiness, let score = r.score, let verdict = r.verdict {
                ReadinessChip(score: Double(score),
                              label: readinessLabel(for: verdict),
                              color: readinessColor(for: verdict))
            } else if readinessFetchFailed || readiness != nil {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.heart")
                        .font(.system(size: 10))
                        .foregroundColor(Color.appTextSecondary)
                    Text("READINESS")
                        .font(.appMicro.weight(.bold)).tracking(1)
                        .foregroundColor(Color.appTextSecondary)
                    Text("—")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundColor(Color.appTextSecondary)
                    Spacer()
                }
                .padding(.vertical, 6)
            }

            // Macro nutrition hint — lecture seule, calculé depuis DashboardViewModel
            if let hint = appState.macroSessionHint {
                HStack(spacing: 8) {
                    Image(systemName: hint.isAbove ? "fork.knife" : "exclamationmark.circle")
                        .font(.appMicro).fontWeight(.medium)
                        .foregroundColor(hint.isAbove ? Color.appSuccess : Color.appTextSecondary)
                    Text(hint.isAbove
                         ? "Bonne nutrition hier — conditions optimales"
                         : "Nutrition de la veille sous ton seuil optimal (\(hint.macro))")
                        .font(.appCaption)
                        .foregroundColor(hint.isAbove ? Color.appSuccess : Color.appTextSecondary)
                        .lineLimit(1)
                    Spacer()
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    @ViewBuilder private var addonsToggleButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.22)) { showAddonsPanel.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .font(.appCaption)
                    .foregroundColor(Color.appTextSecondary)
                Text("Ajouter cardio / HIIT")
                    .font(.appCaption).fontWeight(.semibold)
                    .foregroundColor(Color.appTextSecondary)
                if cardioCount > 0 || hiitCount > 0 {
                    Text("· \(cardioCount + hiitCount) ajouté(s)")
                        .font(.appCaption)
                        .foregroundColor(Color.appTextSecondary)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.appMicro).fontWeight(.bold)
                    .foregroundColor(Color.appTextSecondary)
                    .rotationEffect(.degrees(showAddonsPanel ? 180 : 0))
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
            .background(Color.appSurfaceInset.opacity(0.45))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.appSeparator, lineWidth: .appHairline)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private var unloggedWarningSheet: some View {
        WorkoutSummarySheet(
            exercises: trackedExercises.map(\.0),
            logResults: trackedResults
        ) {
            confirmedFromWarning = true
        }
        .presentationDetents([.medium, .large])
    }

    private var finishSheet: some View {
        FinishSessionSheet(
            exercises: trackedExercises.map(\.0),
            logResults: trackedResults,
            elapsedMin: vm.chrono.knownElapsedMinutes,
            rpe: $rpe,
            comment: commentBinding,
            onSubmit: { chosenRPE in
                rpe = chosenRPE   // exactement la valeur affichée sur le bouton de fin
                let dur = vm.chrono.stop().map(Double.init)   // nil = heure de début inconnue
                // Garde-fou chrono oublié : > 180 min → confirmation éditable
                // avant d'envoyer. Backend rejette > 300 min (fail-loud), ici
                // on attrape plus tôt pour laisser l'utilisateur corriger.
                if let dur, dur > 180 {
                    durationOriginalMin = Int(dur)
                    durationOverrideText = String(Int(dur))
                    showDurationConfirm = true
                } else {
                    performFinishSubmit(durationMin: dur, rpe: chosenRPE)
                }
            }
        )
        .presentationDetents([.medium, .large])
        .onAppear {
            restoreComment()
            rpe = nil   // le choix se fait dans la feuille ; la proposition y est affichée
        }
        .alert("Durée inhabituelle", isPresented: $showDurationConfirm) {
            TextField("Durée (min, max 300)", text: $durationOverrideText)
                .keyboardType(.numberPad)
            Button("Confirmer") {
                // Refus local > 300 min : évite l'aller-retour vers le 400
                // backend. Si invalide, ré-ouvre l'alerte au cycle suivant.
                guard let dur = Double(durationOverrideText), dur >= 1, dur <= 300 else {
                    DispatchQueue.main.async { showDurationConfirm = true }
                    return
                }
                performFinishSubmit(durationMin: dur, rpe: rpe)
            }
            Button("Annuler", role: .cancel) { }
        } message: {
            Text("Durée détectée : \(durationOriginalMin) min — chrono probablement oublié. Corrige (1–300 min) si nécessaire.")
        }
    }

    private func performFinishSubmit(durationMin dur: Double?, rpe: Double?) {
        recapSnapshot = SessionRecapSnapshot(
            sessionName: data.today,
            coachingContext: progressionContext,
            durationMin: dur,
            logResults: trackedResults,
            exercises: trackedExercises.map(\.0),
            rpe: trackedResults.isEmpty ? nil : rpe,
            comment: comment,
            energyPre: nil,
            previousVolume: ghostData?.volume
        )
        Task { await vm.finish(rpe: rpe, comment: comment, durationMin: dur, sessionName: data.today, bonusSession: isBonusSession) }
    }

    private var progressionSheet: some View {
        ProgressionSuggestionsSheet(
            suggestions: progressionFlow.suggestions,
            context: progressionFlow.context ?? progressionContext
        ) {
            showProgressionSheet = false
        }
    }

    /// Séance du programme → contexte « séance en cours » ; séance hors programme (sans id) →
    /// contexte bonus (mêmes présents : exercices loggés aujourd'hui).
    private func pickerSheet(for seance: String, replaceId: String? = nil, single: Bool = false,
                             onCreateVariant: (() -> Void)? = nil,
                             onPick: @escaping ([(String, String)]) -> Void) -> ExercisePickerSheet {
        let sid = sessionIds[seance]
        return ExercisePickerSheet(context: sid == nil ? .bonus : .active, sessionId: sid, replaceId: replaceId,
                                   singleSelection: single, onCreateVariant: onCreateVariant, onPick: onPick)
    }

    private func addTargetSheet(for sn: SeanceName) -> some View {
        pickerSheet(for: sn.id) { list in
            Task {
                for (ex, scheme) in list {
                    await addExercise(ex, scheme: scheme)
                }
            }
        }
    }

    private var addLocalSheet: some View {
        pickerSheet(for: data.today) { list in
            // Local-only: adds to this session without modifying the programme.
            // Mirror pattern swap L2285 : fetch l'historique AVANT d'écrire
            // dans localProgram — ExerciseCard L61 lock weightData dans son
            // @StateObject au premier init, donc la map doit être prête avant
            // que la carte apparaisse.
            Task {
                // do-catch par exercice : l'ordre "poids avant carte" est
                // préservé (await MainActor.run par exo), et l'échec isolé
                // d'un exo marque l'entrée dans weightFetchFailed sans bloquer
                // les autres. L'exo apparaît quand même (localProgram[ex] = scheme).
                await withTaskGroup(of: (String, String, Result<WeightData?, Error>).self) { group in
                    for (ex, scheme) in list {
                        group.addTask {
                            do {
                                let data = try await APIService.shared.fetchExerciseWeightData(name: ex)
                                return (ex, scheme, .success(data))
                            } catch {
                                return (ex, scheme, .failure(error))
                            }
                        }
                    }
                    for await (ex, scheme, result) in group {
                        await MainActor.run {
                            switch result {
                            case .success(let w):
                                if let w { swapWeightData[ex] = w }
                                weightFetchFailed.remove(ex)
                            case .failure:
                                weightFetchFailed.insert(ex)
                            }
                            localProgram[ex] = scheme
                        }
                    }
                }
            }
        }
    }

    private func editSchemeSheet(for target: ExerciseTarget) -> some View {
        EditSchemeSheet(target: target) { newName, newScheme in
            Task { await editExercise(oldName: target.exercise, newName: newName, scheme: newScheme) }
        }
    }

    private var sessionPickerSheet: some View {
        SessionPickerSheet(
            currentSession: data.today,
            availableSessions: Array(data.fullProgram.keys).sorted()
        ) { selected in
            Task {
                await changeTodaySession(selected)
            }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private var swapSheet: some View {
        if let pending = swapPending {
            pickerSheet(for: data.today, replaceId: inventoryIds[pending], single: true,
                        onCreateVariant: { showCreateVariant = true }) { list in
                guard let replacement = list.first?.0 else { return }
                Task { await performSwap(original: pending, replacement: replacement) }
            }
            .presentationDetents([.large])
        }
    }

    @ViewBuilder
    private var createVariantSheet: some View {
        if let pending = swapPending {
            CreateVariantSheet(
                originalName: pending,
                sourceId: inventoryIds[pending],
                existingNames: inventory,
                originalMuscles: inventoryMuscles[pending] ?? [],
                originalPattern: inventoryPatterns[pending] ?? "",
                originalScheme: localProgram[pending] ?? "",
                originalCategory: "",
                onCreated: { newName in
                    // Refresh inventory then perform swap
                    Task {
                        await loadInventory()
                        await performSwap(original: pending, replacement: newName)
                    }
                }
            )
            .presentationDetents([.large])
        }
    }

    // Extractions pour désengorger le type-checker sur le VStack englobant du body
    // (accumulation ternaires + confirmationDialog + Task async). Comportement et
    // rendu strictement identiques à la version inline précédente.
    @ViewBuilder
    private var resumeBanner: some View {
        if vm.isResuming && showResumeBanner {
            let loggedNames = exercises.map(\.0).filter { vm.logResults[$0] != nil }
            let loggedPreview = loggedNames.prefix(3).joined(separator: " · ")
            let loggedExtra = max(0, loggedNames.count - 3)
            let loggedLabel = loggedExtra > 0 ? "\(loggedPreview) · +\(loggedExtra) autres" : loggedPreview
            HStack(spacing: 8) {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.appBody)
                    .foregroundColor(Color.forge)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Continuer la séance")
                        .font(.appLabel).fontWeight(.semibold)
                        .foregroundColor(Color.forge)
                    // W-D2 — show WHICH exercises are already logged (compact, in program order)
                    Text(loggedNames.isEmpty
                         ? "Reprise sans exercice loggé."
                         : "Déjà fait : \(loggedLabel)")
                        .font(.appCaption)
                        .foregroundColor(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Recommencer") {
                    showRestartConfirmation = true
                }
                .font(.appCaption).fontWeight(.semibold)
                .foregroundColor(Color.appDanger)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.appDanger.opacity(0.1))
                .cornerRadius(8)
                .confirmationDialog("Recommencer la séance ?", isPresented: $showRestartConfirmation, titleVisibility: .visible) {
                    Button("Recommencer", role: .destructive) {
                        withAnimation {
                            vm.logResults.removeAll()
                            vm.isResuming = false
                            SessionDraftStore.clear(date: data.todayDate, sessionType: vm.draftSessionType)
                            restoreComment()
                        }
                    }
                    Button("Annuler", role: .cancel) {}
                } message: {
                    Text("Les logs restaurés et le brouillon local de cette séance seront effacés. Les données déjà enregistrées sur le serveur ne seront pas supprimées.")
                }
                Button { withAnimation { showResumeBanner = false } } label: {
                    Image(systemName: "xmark")
                        .font(.appCaption).fontWeight(.semibold)
                        .foregroundColor(Color.appTextSecondary)
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.appSurfaceInset)
            .cornerRadius(8)
            .padding(.horizontal, 16)
            .transition(.opacity)
            .onAppear {
                // W-D2 — scroll to first unlogged exercise on resume
                let logged = Set(vm.logResults.keys)
                if let firstUnlogged = exercises.first(where: { !logged.contains($0.0) })?.0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                            scrollProxy?.scrollTo(firstUnlogged, anchor: .top)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var ghostBanner: some View {
        // Pré-séance uniquement : retiré au démarrage (le pouce est sur le CTA Démarrer,
        // pas sur une série) et absent du mode récap.
        if showGhost, let ghost = ghostData, !vm.isResuming, isPreSessionContext {
            GhostBanner(
                ghost: ghost,
                currentVolume: currentVolume,
                beaten: ghostBeaten,
                onDismiss: {
                    withAnimation { showGhost = false }
                    // W-C3 — persist dismissal so banner doesn't reappear on resume
                    UserDefaults.standard.set(true, forKey: "ghostDismissed_\(data.today)")
                }
            )
            .padding(.horizontal, 16)
            .onChange(of: currentVolume) {
                if !ghostBeaten && currentVolume >= ghost.volume {
                    ghostBeaten = true
                }
            }
        } else if ghostFetchError, showGhost, !vm.isResuming, isPreSessionContext {
            // Mention discrète : uniquement quand fetchStatsData échoue
            // (cold start sans cache). Distingué de "aucune séance
            // comparable" (< 50 % d'overlap) qui ne montre rien.
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
                Text("Comparaison indisponible")
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appSurfaceInset)
            .cornerRadius(6)
            .padding(.horizontal, 16)
        }
    }

    /// Fantôme + échauffement : avant démarrage, sans log, hors mode récap.
    /// logResults.isEmpty conservé : même garantie qu'avant si la séance démarre sans passer par startSession.
    private var isPreSessionContext: Bool {
        !vm.sessionStarted && vm.logResults.isEmpty && !showSummary
    }

    @ViewBuilder
    private var warmupBanner: some View {
        if showWarmupBanner && isPreSessionContext {
            let guidance = warmupGuidance
            if guidance != nil {
                WarmupGuidanceBanner(guidance: guidance!) {
                    withAnimation(.easeOut(duration: 0.2)) { showWarmupBanner = false }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var volumeTotalRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "scalemass.fill")
                .font(.appCaption)
                .foregroundColor(currentVolume > 0 ? Color.forge : Color.appTextMuted)
            Text("Volume validé")
                .font(.appCaption).fontWeight(.semibold).foregroundColor(Color.appTextMuted)
            Spacer()
            Text("\(Int(currentVolume)) \(UnitSettings.shared.label)")
                .font(.appLabel).fontWeight(.black)
                .foregroundColor(currentVolume > 0 ? Color.appTextPrimary : Color.appTextMuted)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.appSeparatorSubtle).frame(height: .appHairline)
        }
        .padding(.horizontal, 16)
        .animation(.spring(response: 0.4), value: currentVolume)
    }

    @ViewBuilder
    private var effortLiveBanner: some View {
        // Proposition seulement (RPE réels) ; rien à montrer sans RPE saisi.
        if let proposal = sessionRPEProposal {
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.appLabel)
                    .foregroundColor(RPEHelper.color(for: proposal))
                VStack(alignment: .leading, spacing: 1) { // ponytail: micro-align, hors échelle volontaire
                    Text("Effort proposé")
                        .font(.appCaption).fontWeight(.semibold)
                        .foregroundColor(Color.appTextSecondary)
                    Text(RPEHelper.option(for: RPEHelper.rirFromRPE(proposal)).label)
                        .font(.appCaption)
                        .foregroundColor(RPEHelper.color(for: proposal))
                }
                Spacer()
                Text("RPE \(RPEHelper.display(proposal))")
                    .font(.appBody).fontWeight(.black)
                    .foregroundColor(RPEHelper.color(for: proposal))
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.appSeparatorSubtle).frame(height: .appHairline)
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var seance2CTAButton: some View {
        if !isSecondSession && !assignments.isEmpty {
            Button { showSeanceSoir = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "2.circle.fill")
                        .font(.appLabel)
                    Text("Séance 2 (\(assignments.count) exo\(assignments.count > 1 ? "s" : "")) →")
                        .font(.appLabel).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 12)
                .background(Color.forge.opacity(0.12))
                .foregroundColor(Color.forge)
                .cornerRadius(8)
            }
            .padding(.horizontal, 16)
        }
    }

    /// « Terminer la séance » : confirmation, avertissement des exercices non loggés ou séance 2 partielle.
    private func requestFinish() {
        let unlogged = trackedExercises.filter { trackedResults[$0.0] == nil }
        if unlogged.isEmpty {
            showFinishConfirm = true
        } else if isSecondSession {
            let total = trackedExercises.count
            partialTotalCount = total
            partialDoneCount = total - unlogged.count
            showPartialSecondDialog = true
        } else {
            showUnloggedWarning = true
        }
    }

    private var finishBlocked: Bool {
        (trackedResults.isEmpty && !canFinishChecklist) || vm.isFinishing || showFinishConfirm || showUnloggedWarning
            || showFinish || showPartialSecondDialog
    }

    private var finishSessionButton: some View {
        VStack(spacing: 0) {
            if (trackedResults.isEmpty && !canFinishChecklist) {
                Text("Loggue au moins 1 exercice pour terminer")
                    .font(.appCaption)
                    .foregroundColor(Color.appTextMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 8)
                    .transition(.opacity)
            }
            Button(action: requestFinish) {
                HStack(spacing: 8) {
                    if vm.isFinishing {
                        ProgressView().tint(.onAccent).scaleEffect(0.8)
                    } else {
                        Image(systemName: completionGlow ? "flag.checkered" : "checkmark.circle.fill")
                    }
                    Text(vm.isFinishing ? "Enregistrement…"
                         : (completionGlow ? "Séance complète · Terminer" : "Terminer la séance"))
                        .font(.appBody).fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 16)
                .background((trackedResults.isEmpty && !canFinishChecklist) || vm.isFinishing ? Color.appCard : Color.forge)
                .foregroundColor(!(trackedResults.isEmpty && !canFinishChecklist) && !vm.isFinishing ? Color.onAccent : Color.appTextMuted)
                .cornerRadius(14)
                .overlay(
                    !(trackedResults.isEmpty && !canFinishChecklist) && !vm.isFinishing ? nil :
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.appSeparator, lineWidth: .appHairline)
                )
            }
            .disabled(finishBlocked)
            .animation(.easeInOut(duration: 0.25), value: (trackedResults.isEmpty && !canFinishChecklist))
            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: completionGlow)
        }
        .padding(.horizontal, 16)
        .padding(.top, 32)
        .padding(.bottom, 48)
    }

    @ViewBuilder
    private var refusionButton: some View {
        if isSecondSession && !assignments.isEmpty {
            Button { showRefusionConfirm = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "1.circle.fill")
                        .font(.appLabel)
                    Text("Tout ramener à la séance 1")
                        .font(.appLabel).fontWeight(.medium)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.vertical, 12)
                .foregroundColor(Color.forge)
                .background(Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.forge.opacity(0.4), lineWidth: 1)
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .confirmationDialog(
                "Vider la séance 2 ?",
                isPresented: $showRefusionConfirm,
                titleVisibility: .visible
            ) {
                Button("Tout ramener", role: .destructive) {
                    // Étape 3b — bulk clear via backend. Notif conservée pour
                    // que les listeners existants (SeanceView, DashboardView)
                    // refetchent leur payload.
                    Task {
                        do {
                            _ = try await APIService.shared.clearPlanOverrides(date: data.todayDate)
                            NotificationCenter.default.post(name: .planOverridesDidChange, object: nil)
                        } catch {
                            await MainActor.run {
                                toast = ToastMessage(message: "Annulation échouée : \(error.localizedDescription)", style: .error)
                            }
                        }
                    }
                }
                Button("Annuler", role: .cancel) {}
            }
        }
    }

    private var sessionCommandSection: some View {
        // Session command strip
        VStack(alignment: .leading, spacing: 12) {
            WorkoutSessionCommands(
                sessionName: data.today,
                sessionStarted: vm.sessionStarted,
                chrono: vm.chrono,
                showSummary: showSummary,
                isEditMode: isEditMode,
                onSelectSession: { showSessionPicker = true },
                onToggleSummary: { toggleSummary() },
                onToggleEditing: { toggleEditMode() },
                onAbandon: { showAbandonAlert = true }
            )

            HStack(spacing: 8) {
                Text("SEMAINE \(data.week)")
                    .font(.appMicro).fontWeight(.bold).tracking(1)
                    .foregroundColor(Color.appTextSecondary)
                if let meso = data.mesocycle {
                    Rectangle()
                        .fill(Color.appSeparatorStrong)
                        .frame(width: .appHairline, height: 12)
                    Text("\(meso.phaseLabel) · \(meso.phase)")
                        .font(.appCaption).fontWeight(.semibold)
                        .foregroundColor(Color.appTextSecondary)
                        .lineLimit(1)
                    Rectangle()
                        .fill(Color.appSeparatorStrong)
                        .frame(width: .appHairline, height: 12)
                    Text("RPE \(meso.rpeTarget)")
                        .font(.appCaption).fontWeight(.bold)
                        .foregroundColor(Color.forge)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }


            contextToggleButton
            if showContextPanel {
                contextPanel
            }
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .background(Color.appCard)
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .stroke(Color.appSeparator, lineWidth: .appHairline)
        )
        .cornerRadius(.appCardRadius)
        .padding(.horizontal, .appPagePadding)
        .padding(.top, 12)
    }

    var body: some View {
        ScrollViewReader { proxy in
        let content = ScrollView {
            VStack(spacing: 16) {
                if focusShown {
                    // Étape 4.3 : une seule carte à la fois ; aucune autre section (chrome = 1 ligne en haut).
                    focusExerciseSection
                } else {
                focusReturnBanner
                sessionCommandSection

                // Bandeaux pré-séance AU-DESSUS de la liste : ils servent avant le 1er
                // exercice ; sous une liste longue ils restaient hors écran.
                // Resume banner — shown when exercises were already logged (partial prior session)
                resumeBanner

                // Ghost mode banner — suppressed while resume banner is active to avoid header clutter
                ghostBanner

                // Warmup guidance — shown pre-session, dismissable
                warmupBanner

                sessionPlaylist

                exerciseSection

                // Volume cumulé temps réel
                volumeTotalRow

                // Swap confirmation banner (Fix #11)
                if let swap = lastSwap {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.left.arrow.right.circle.fill")
                            .font(.appLabel)
                            .foregroundColor(Color.forge)
                        Text("\(swap.old) → \(swap.new)")
                            .font(.appCaption).fontWeight(.semibold)
                            .foregroundColor(.appTextPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Annuler") {
                            Task {
                                await performSwap(original: swap.new, replacement: swap.old)
                                lastSwap = nil
                            }
                        }
                        .font(.appCaption).fontWeight(.semibold)
                        .foregroundColor(Color.forge)
                        Button { withAnimation { lastSwap = nil } } label: {
                            Image(systemName: "xmark").font(.appCaption).foregroundColor(Color.appTextSecondary)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.forge.opacity(0.08))
                    .cornerRadius(8)
                    .padding(.horizontal, 16)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                addonsToggleButton
                if showAddonsPanel {
                    optionalAddonsSection
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Effort live — visible dès qu'un exercice est loggé
                effortLiveBanner

                // CTA Séance 2 — visible uniquement en séance matin avec assignments non vide
                seance2CTAButton

                Rectangle()
                    .fill(Color.appSurfaceInset)
                    .frame(height: 0.5)
                    .padding(.horizontal, 32)
                    .padding(.top, 24)

                // Terminer la séance — dernier élément du scroll, jamais sticky
                finishSessionButton

                // Refusion — geste second niveau, séance 2 uniquement.
                // Medium-tier : bordure forge sans fill (visible mais sobre, contraste
                // volontaire avec le CTA d'envoi premium).
                refusionButton
                }
            }
            .padding(.bottom, 4)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ScrollOffsetKey.self,
                        value: geo.frame(in: .named("workoutScroll")).minY
                    )
                }
            )
        }
        .coordinateSpace(name: "workoutScroll")
        .onPreferenceChange(ScrollOffsetKey.self) { offset in
            guard let last = lastScrollY else { lastScrollY = offset; return }
            if abs(offset - last) > 4, timer.isVisible, !isRestTimerCompact {
                isRestTimerCompact = true
            }
            lastScrollY = offset
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: timer.isVisible) { _, visible in
            if !visible { isRestTimerCompact = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            if timer.isVisible { isRestTimerCompact = true }
        }
        .dismissKeyboardOnTap()
        .onAppear {
            scrollProxy = proxy
            assignments = data.pushedToEvening
        }
        .onReceive(NotificationCenter.default.publisher(for: .planOverridesDidChange),
                   perform: handlePlanOverridesChanged)
        .fullScreenCover(isPresented: $showSeanceSoir) {
            SeanceSoirView()
        }
        .onChange(of: showSeanceSoir) { isPresented in
            if !isPresented {
                // Au retour de la sheet, resynchroniser depuis le payload — le parent
                // aura refetché via .planOverridesDidChange (posté par les mutations).
                assignments = data.pushedToEvening
            }
        }
        .sheet(isPresented: $showUnloggedWarning) { unloggedWarningSheet }
        .onChange(of: showUnloggedWarning) { _, isShowing in
            guard !isShowing, confirmedFromWarning else { return }
            confirmedFromWarning = false
            showFinish = true
        }
        .sheet(isPresented: $showFinish) { finishSheet }
        .onChange(of: finishRequested.wrappedValue) { _, requested in
            guard requested else { return }
            finishRequested.wrappedValue = false
            showFinish = true
        }
        .onChange(of: vm.logResults.count) { count in
            guard count > 0 else { completionGlow = false; return }
            triggerImpact(style: .light)
            let allDone = progressComplete
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { completionGlow = allDone }
            guard allDone else { return }
            allLoggedPulse = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { allLoggedPulse = false }
        }
        .onChange(of: vm.showSuccess) { success in
            guard success else { return }
            triggerNotificationFeedback(.success)
            vm.showSuccess = false
            // W-D1 — clear resume banner on session completion
            vm.isResuming = false
            if let warning = vm.commitWarning {
                toast = ToastMessage(message: warning, style: vm.commitWarningStyle)
                vm.commitWarning = nil
                vm.commitWarningStyle = .error
            }
            // Lot F : plus de court-circuit — le récap s'affiche toujours, les PRs
            // apparaissent dans le bandeau du récap (fullScreenCover PR supprimé).
            progressionFlow.begin(recapSnapshot?.coachingContext ?? progressionContext) {
                if let onDidFinish { onDidFinish() }
                else { Task { await vm.load() } }
            }
            showRecap = RecapPresentationGate.shouldPresent(recapSnapshot, continueFlow: recapDismissed)
        }
        .sheet(isPresented: $showRecap, onDismiss: recapDismissed) {
            recapSheetContent
        }
        .sheet(isPresented: $showProgressionSheet, onDismiss: { progressionFlow.finish() }) { progressionSheet }
        .overlay(alignment: .bottom) {
            if progressionFlow.phase == .loading {
                ProgressView("Chargement du Coaching…")
                    .padding().background(Color.appCard).cornerRadius(12).padding()
            }
        }
        .onChange(of: progressionFlow.phase) { _, phase in
            if phase == .coaching { showProgressionSheet = true }
            if case .failed(let error) = phase, error != .cancelled, error != .staleContext { showProgressionError = true }
        }
        .alert("Coaching indisponible", isPresented: $showProgressionError) {
            Button("Réessayer") { Task { await progressionFlow.fetch { await APIService.shared.fetchProgressionSuggestions(context: $0) } } }
            Button("Terminer", role: .cancel) { progressionFlow.finish() }
        } message: {
            if case .failed(let error) = progressionFlow.phase { Text(error.message) }
        }
        .onChange(of: progressionContext) { _, context in
            progressionFlow.contextChanged(to: context)
            showProgressionSheet = false
        }
        .onDisappear { progressionFlow.invalidate() }
        .alert(vm.failedExerciseNames.isEmpty ? "Erreur d'enregistrement" : "Certains exercices n’ont pas été sauvegardés", isPresented: Binding(
            get: { vm.submitError != nil },
            set: { if !$0 { vm.submitError = nil } }
        )) {
            Button("Réessayer") {
                if vm.canRetryFinish {
                    Task {
                        await vm.retryFinish(comment: comment)
                        if vm.partialSaveAccepted { dismiss() }
                    }
                } else {
                    vm.submitError = nil
                    showFinish = true
                }
            }
            .disabled(vm.isFinishing)
            Button("Plus tard", role: .cancel) { vm.submitError = nil }
        } message: {
            Text(vm.submitError ?? "")
        }
        .alert("Terminer la séance ?", isPresented: $showFinishConfirm) {
            Button("Terminer") { showFinish = true }
            Button("Annuler", role: .cancel) {}
        } message: {
            let logged = trackedResults.count
            let total = trackedExercises.count
            if total == 0 {
                Text("Terminer cette checklist de mobilité ?")
            } else if logged < total {
                Text("\(logged) / \(total) exercices loggués. Les exercices non loggués ne seront pas enregistrés.")
            } else {
                Text("Tous les exercices sont loggués.")
            }
        }
        // Bound the accumulated modifier value at this existing boundary. Keeping
        // its full generic type in the remaining chain exhausts the iPhone stack
        // while ScrollView builds its content, before any workout interaction.
        partialSecondSessionDialog(AnyView(content))
        // W-D11 — abandon session alert
        .alert("Quitter la séance ?", isPresented: $showAbandonAlert) {
            if vm.logResults.count > 0 {
                Button("Sauvegarder l'effort") { showFinish = true }
            }
            Button("Quitter sans sauvegarder", role: .destructive) {
                vm.logResults.removeAll()
                vm.isResuming = false
                if let date = vm.seanceData?.todayDate {
                    SessionDraftStore.clear(date: date, sessionType: vm.draftSessionType)
                    restoreComment()
                }
            }
            Button("Continuer", role: .cancel) {}
        } message: {
            Text(abandonMessage())
        }
        .sheet(item: $addTarget) { addTargetSheet(for: $0) }
        .sheet(isPresented: $showAddLocal) { addLocalSheet }
        .sheet(item: $editTarget) { editSchemeSheet(for: $0) }
        .sheet(isPresented: $showSessionPicker) { sessionPickerSheet }
        .sheet(isPresented: $showAddCardio) {
            AddCardioSheet { cardioCount += 1 }
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showAddHIIT) {
            AddHIITSheet { hiitCount += 1 }
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showSwapSheet) { swapSheet }
        .sheet(isPresented: $showCreateVariant) { createVariantSheet }
        .onAppear(perform: handleWorkoutAppear)
        .onAppear(perform: restoreComment)
        // Couvre aussi SeanceSoirView et le bonus de SeanceView (même vue).
        .keepsScreenAwake(vm.sessionStarted && !showSummary)
        .onChange(of: data.todayDate) { _, _ in restoreComment(); restoreMobilityChecklist() }
        .onChange(of: data.inventoryTypes) { fresh in
            if !fresh.isEmpty { inventoryTypes = fresh }
        }
        .onChange(of: data.inventoryTracking) { fresh in
            if !fresh.isEmpty { inventoryTracking = fresh }
            // ponytail: piggyback — inventoryUnilateral arrive toujours dans la même
            // payload que inventoryTracking (backend Lot 3a). Éviter un 9e .onChange
            // qui pousse le view builder au-delà du seuil type-check SwiftUI.
            if !data.inventoryUnilateral.isEmpty { inventoryUnilateral = data.inventoryUnilateral }
        }
        .onChange(of: data.inventoryRest) { fresh in
            inventoryRest = fresh
        }
        .onChange(of: data.inventoryHints) { fresh in
            if !fresh.isEmpty { inventoryHints = fresh }
        }
        .onChange(of: data.inventorySchemes) { fresh in
            if !fresh.isEmpty { inventorySchemes = fresh }
        }
        .onChange(of: data.inventoryMuscleGroups) { fresh in
            if !fresh.isEmpty { inventoryMuscleGroups = fresh }
        }
        .onChange(of: data.exerciseSupersets) { fresh in
            let updated = fresh[data.today] ?? [:]
            if !updated.isEmpty { sessionSupersets = updated }
        }
        .toast($toast)
        // Étape 4.3 : tab bar ET barre de navigation masquées en Focus (sonde iOS 26 : TabBarHidingProbeTests).
        .toolbar(focusShown ? .hidden : .visible, for: .tabBar)
        .toolbar(focusShown ? .hidden : .visible, for: .navigationBar)
        .onAppear { FocusSwitch.perform { focusPresentedName = focusDesiredName } }
        .onChange(of: focusDesiredName) { _, desired in
            FocusSwitch.perform {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { focusPresentedName = desired }
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.debugToggleEditMode)) { _ in toggleEditMode() }
        .onReceive(NotificationCenter.default.publisher(for: FocusSwitch.debugShowList)) { _ in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { focusShowsList = true }
        }
        #endif
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !vm.sessionStarted && !vm.isResuming {
                StartSessionBanner { vm.startSession() }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if focusShown {
                focusChrome.background(.ultraThinMaterial)
            } else if !isEditMode && !showSummary && !exerciseRenderItems.isEmpty {
                VStack(spacing: 0) {
                    if AppTheme.shared.identity.sessionDisplay == .lcdPlayer {
                        lecteurPlayer
                    } else if AppTheme.shared.identity.sessionDisplay == .scoreboard, let board = AppTheme.shared.identity.scoreboard {
                        scoreboard(board)
                    } else if showStickyHeader {
                        stickyHeader
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(currentExerciseName, anchor: .top) }
                            }
                    }
                    if case .standard = AppTheme.shared.identity.listStyle {
                        exerciseNavigator
                    }
                    // Zone fixe : reste visible quand la liste défile vers l'exercice courant.
                    if focusFallbackToList {
                        Text("Exercice chronométré — vue liste")
                            .font(.appCaption).foregroundColor(Color.appTextSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .padding(.horizontal, 16)
                    }
                }
                .background(.ultraThinMaterial)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if timer.isVisible {
                FloatingRestTimerCard(isCompact: isRestTimerCompact, onExpand: {
                    isRestTimerCompact = false
                })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82), value: timer.isVisible)
            }
        }
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        } // end ScrollViewReader
    }

    // Opaque view boundary: keep the large body modifier chain tractable for Swift's
    // type checker while preserving the dialog's position in the modifier order.
    private func partialSecondSessionDialog<Content: View>(_ content: Content) -> some View {
        content.confirmationDialog(
            partialSecondSessionDialogTitle,
            isPresented: $showPartialSecondDialog,
            titleVisibility: .visible
        ) {
            Button("Reprendre plus tard", action: resumePartialSecondSession)
            Button("Clore la séance") { showFinish = true }
            Button("Annuler", role: .cancel) {}
        }
    }

    private var partialSecondSessionDialogTitle: String {
        "Séance partielle · \(partialDoneCount)/\(partialTotalCount) exercices"
    }

    private func resumePartialSecondSession() {
        // Dismiss APRÈS await finish : vue reste montée pendant la boucle
        // logExercise, vm retenu par @StateObject (pas seulement la capture Task),
        // spinner isFinishing visible, submitError → alert avant dismiss.
        Task {
            await vm.finish(rpe: nil, comment: comment, sessionName: data.today, closeSession: false)
            await MainActor.run { if vm.partialSaveAccepted { dismiss() } }
        }
    }

    private func restoreMobilityChecklist() {
        mobilityChecked = Set((data.fullProgram[data.today] ?? [:]).keys.filter { name in
            !WorkoutCompletion.tracks(data.inventoryTracking[name]) &&
            ExerciseDraftPersistence(date: data.todayDate, sessionType: vm.draftSessionType, exerciseName: name).loadCard()?.mobilityChecked == true
        })
    }

    private func handleWorkoutAppear() {
        restoreMobilityChecklist()
        // W-C3 — restore ghost dismissal state for this session
        if UserDefaults.standard.bool(forKey: "ghostDismissed_\(data.today)") {
            showGhost = false
        }
        guard inventory.isEmpty else { return }
        Task { await prepareWorkoutInventory() }
        computeGhost()
    }

    private func prepareWorkoutInventory() async {
        // La carte courante s'ouvre dès le montage avec les données déjà en mémoire ;
        // le réseau (inventaire, readiness) ne fait que rafraîchir. Avant, elle attendait
        // deux allers-retours serveur (réseau lent en salle → carte repliée).
        await MainActor.run {
            seedFromSeanceData()
            openFirstPendingExercise()
        }
        await loadInventory()
        await loadReadiness()
        do {
            let sets = try await APIService.shared.fetchDeloadData().activeDeloadSets(session: data.today)
            await MainActor.run { deloadSets = sets; deloadStatusUnavailable = false }
        } catch {
            logger.error("fetchDeloadData: \(error.localizedDescription)")
            await MainActor.run { deloadStatusUnavailable = true }
        }
    }

    /// Ouvre le premier exercice non fait, sans jamais écraser un choix déjà fait
    /// (main passée au partenaire de superset, carte ouverte, reprise).
    private func openFirstPendingExercise() {
        guard expandedExercises.isEmpty, lastOpenedExercise == nil else { return }
        let loggedExercises = Set(vm.logResults.keys)
        if let first = exercises.first(where: { !loggedExercises.contains($0.0) && !isBonus($0.0) })?.0 {
            expandedExercises.insert(first)
            lastOpenedExercise = first
        }
    }

    /// Amorce la vue depuis `data` (déjà chargé), sans réseau.
    private func seedFromSeanceData() {
        let fromCache  = data.fullProgram[data.today]?.mapValues { $0.value } ?? [:]
        localProgram   = fromCache
        exerciseOrder  = data.exerciseOrder[data.today] ?? fromCache.keys.sorted()
        inventoryTypes    = data.inventoryTypes
        inventoryTracking = data.inventoryTracking
        inventoryUnilateral = data.inventoryUnilateral
        inventoryRest     = data.inventoryRest
        inventoryHints    = data.inventoryHints
        inventorySchemes  = data.inventorySchemes
        inventoryMuscleGroups = data.inventoryMuscleGroups
        sessionSupersets  = data.exerciseSupersets[data.today] ?? [:]
    }

    private func rpeColor(_ v: Double) -> Color { RPEHelper.color(for: v) }

    // Lookup equipment type with fuzzy name matching.
    // Handles e.g. program "Deadlift" matching inventory "Barbell Deadlift".
    private func equipmentType(for name: String) -> String {
        let types = inventoryTypes.isEmpty ? data.inventoryTypes : inventoryTypes
        return types[name] ?? "machine"
    }

    private func trackingType(for name: String) -> String {
        let tracking = inventoryTracking.isEmpty ? data.inventoryTracking : inventoryTracking
        return tracking[name] ?? "reps"
    }

    private func isUnilateral(for name: String) -> Bool {
        let m = inventoryUnilateral.isEmpty ? data.inventoryUnilateral : inventoryUnilateral
        return m[name] ?? false
    }

    private func restSeconds(for name: String) -> Int? {
        let rest = inventoryRest.isEmpty ? data.inventoryRest : inventoryRest
        return ProgramExerciseMeta.effectiveRest(session: data.exerciseMeta[name]?.restSeconds, library: rest[name])
    }

    // MARK: - Readiness

    private func loadReadiness() async {
        // Unifié sur APIService.fetchReadiness (un seul modèle ReadinessResponse).
        // Échec = chip readiness "—" discret (plus de disparition silencieuse).
        do {
            let r = try await APIService.shared.fetchReadiness(forceRefresh: true)
            await MainActor.run {
                readiness = r
                readinessFetchFailed = false
            }
        } catch {
            logger.error("loadReadiness: \(error.localizedDescription)")
            await MainActor.run { readinessFetchFailed = true }
        }
    }

    // MARK: - Programme mutations

    private func loadInventory() async {
        // Seed immediately from already-loaded seanceData
        await MainActor.run { seedFromSeanceData() }

        // Fetch fresh programme + inventory types from network. Un échec
        // doit remonter au sélecteur d'exercices (sans ça, la liste reste
        // vide silencieusement et l'utilisateur ne peut rien ajouter).
        guard let url = URL(string: "\(APIService.shared.baseURL)/api/programme_data") else {
            await MainActor.run { inventoryLoadError = "URL invalide" }
            return
        }
        let networkData: Data
        do {
            let (d, resp) = try await URLSession.authed.data(from: url)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            networkData = d
        } catch {
            let msg: String
            if let url = error as? URLError, url.code == .notConnectedToInternet {
                msg = "Hors ligne — réessaie quand tu es en ligne"
            } else {
                msg = "Erreur réseau — réessaie"
            }
            await MainActor.run { inventoryLoadError = msg }
            return
        }
        guard let json = try? JSONSerialization.jsonObject(with: networkData) as? [String: Any] else {
            await MainActor.run { inventoryLoadError = "Réponse invalide — réessaie" }
            return
        }

        let inv      = (json["inventory"] as? [String]) ?? []
        let types    = (json["inventory_types"] as? [String: String]) ?? [:]
        let tracking = (json["inventory_tracking"] as? [String: String]) ?? [:]
        let unilateral = (json["inventory_unilateral"] as? [String: Bool]) ?? [:]
        let rest     = (json["inventory_rest"] as? [String: Int]) ?? [:]
        let muscles  = (json["inventory_muscles"] as? [String: [String]]) ?? [:]
        let patterns = (json["inventory_patterns"] as? [String: String]) ?? [:]
        let ids      = (json["inventory_ids"] as? [String: String]) ?? [:]
        let sessIds  = ((json["session_rows"] as? [String: [String: Any]]) ?? [:])
            .compactMapValues { $0["session_id"] as? String }
        let schemes  = (json["inventory_schemes"] as? [String: String]) ?? [:]
        let muscleGroups = (json["inventory_muscle_groups"] as? [String: String]) ?? [:]
        // full_program / exercise_order NE sont PAS lus ici : /api/programme_data
        // renvoie le programme brut sans overrides (data_views.py:254-257, ne
        // passe jamais par _day_plan). Le plan du jour est autoritatif via
        // /api/seance_data (seed L1718-1730 depuis `data` au premier onAppear,
        // ou via handlePlanOverridesChanged L665-680 qui fait vm.load() + reseed
        // manuel depuis vm.seanceData après un move). Vestige retiré :
        // écrasement fromNetwork/orderNet réintroduisait les exos pushed to
        // soir → régression "carte ne disparaît pas" au move pendant séance
        // active.

        await MainActor.run {
            self.inventory = inv
            if !types.isEmpty    { self.inventoryTypes    = types }
            if !tracking.isEmpty { self.inventoryTracking = tracking }
            if !unilateral.isEmpty { self.inventoryUnilateral = unilateral }
            self.inventoryRest = rest
            if !muscles.isEmpty  { self.inventoryMuscles  = muscles }
            if !patterns.isEmpty { self.inventoryPatterns = patterns }
            self.inventoryIds = ids
            self.sessionIds = sessIds
            if !schemes.isEmpty  { self.inventorySchemes  = schemes }
            if !muscleGroups.isEmpty { self.inventoryMuscleGroups = muscleGroups }
            inventoryLoadError = nil
        }
    }

    /// Extrait un message utilisateur à partir d'une erreur de mutation.
    /// `APIError.serverError` → message serveur (déjà extrait par
    /// postProgrammeDirect depuis le body `{"error": "..."}`).
    /// `URLError.notConnectedToInternet` → "Hors ligne". Autre → "Erreur réseau".
    private func mutationErrorMessage(_ error: Error) -> String {
        APIError.userMessage(for: error)
    }

    private func saveOrder(_ order: [String]) async {
        guard order.count >= localProgram.count else { return }
        do {
            try await APIService.shared.postProgrammeMutation([
                "action": "reorder", "jour": data.today, "ordre": order,
            ])
            await MainActor.run { orderSaveError = nil }
        } catch {
            let msg = mutationErrorMessage(error)
            await MainActor.run { orderSaveError = msg }
        }
    }

    func performSwap(original: String, replacement: String) async {
        let scheme = localProgram[original] ?? ""   // absent → erreur visible sur la carte
        let originalType = inventoryTypes[original] ?? "machine"
        let replacementType = inventoryTypes[replacement] ?? "machine"
        let originalWeight = data.weights[original]?.currentWeight ?? 0

        // Fetch weight history for the replacement exercise. do-catch : succès
        // nil distinct de l'échec réseau pour signaler correctement au user
        // (badge "estimé · Réessayer" uniquement si l'appel a VRAIMENT échoué).
        var fetchFailed = false
        var fetchedData: WeightData? = nil
        do {
            fetchedData = try await APIService.shared.fetchExerciseWeightData(name: replacement)
        } catch {
            fetchFailed = true
            logger.error("performSwap: fetchExerciseWeightData failed for \(replacement) — \(error.localizedDescription)")
        }

        let conversion = EquipmentConversion(from: originalType, to: replacementType)
        let effectiveWeightData: WeightData
        var usedEstimation = false
        if let fetched = fetchedData, (fetched.currentWeight ?? 0) > 0 {
            effectiveWeightData = fetched
        } else if let converted = conversion.convert(originalWeight), converted > 0 {
            effectiveWeightData = WeightData(currentWeight: converted,
                                             lastReps: nil, lastLogged: nil, history: nil)
            usedEstimation = true
        } else {
            effectiveWeightData = fetchedData ?? WeightData(currentWeight: nil,
                                                            lastReps: nil, lastLogged: nil, history: nil)
        }

        await MainActor.run {
            // Update local program (session only — programme original intact)
            localProgram.removeValue(forKey: original)
            localProgram[replacement] = scheme
            if let idx = exerciseOrder.firstIndex(of: original) {
                exerciseOrder[idx] = replacement
            } else {
                exerciseOrder.append(replacement)
            }
            // Record swap
            swappedExercises[replacement] = original
            swapWeightData[replacement]   = effectiveWeightData
            swapConversions[replacement]  = conversion
            // Marque la SOURCE réelle du poids affiché : estimé (conversion)
            // → badge "estimé" persistant sur la carte. Fetch raté → bouton
            // "Réessayer" en plus. Ni l'un ni l'autre ne concerne les cas
            // "historique réel" (fetched + currentWeight > 0) ou "aucun poids".
            if usedEstimation {
                swapWeightEstimated.insert(replacement)
            } else {
                swapWeightEstimated.remove(replacement)
            }
            if fetchFailed {
                weightFetchFailed.insert(replacement)
            } else {
                weightFetchFailed.remove(replacement)
            }
            // Clear any in-progress log for the original
            vm.logResults.removeValue(forKey: original)
            // Show toast + undo banner (Fix #11)
            // W-D4 — if a weight conversion was applied, show conversion details in toast
            if let conv = conversion.convert(originalWeight), conv > 0 && (fetchedData?.currentWeight ?? 0) == 0 {
                let u = UnitSettings.shared
                toast = ToastMessage(
                    message: "Charge convertie : \(u.format(originalWeight)) → \(u.format(conv))",
                    style: .info
                )
            } else {
                toast = ToastMessage(message: "Remplacé : \(original) → \(replacement)", style: .info)
            }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                lastSwap = (old: original, new: replacement)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                withAnimation { lastSwap = nil }
            }
        }
    }

    private func addExercise(_ name: String, scheme: String) async {
        // Doctrine mutation : état local modifié SEULEMENT après succès serveur.
        do {
            try await APIService.shared.postProgrammeMutation([
                "action": "add", "jour": data.today,
                "exercise": name, "scheme": scheme, "block_type": "strength",
            ])
        } catch {
            let msg = mutationErrorMessage(error)
            await MainActor.run { addError = msg }
            return
        }
        await MainActor.run {
            localProgram[name] = scheme
            addError = nil
        }
        CacheService.shared.clear(for: "seance_data")
        await vm.load()
    }

    private func deleteExercise(_ name: String) async {
        // Local-only: remove from this session view without touching the database
        await MainActor.run { localProgram.removeValue(forKey: name) }
    }

    private func editExercise(oldName: String, newName: String, scheme: String) async {
        // Rename + scheme en UN appel atomique (backend 2026-11-08 : action
        // rename accepte new_scheme optionnel + jour). Évite le split state
        // qui existait quand rename réussissait et scheme échouait.
        let payload: [String: Any] = oldName != newName
            ? ["action": "rename", "jour": data.today,
               "old_exercise": oldName, "new_exercise": newName, "new_scheme": scheme]
            : ["action": "scheme", "jour": data.today,
               "exercise": oldName, "scheme": scheme]
        do {
            try await APIService.shared.postProgrammeMutation(payload)
            await MainActor.run {
                if oldName != newName { localProgram.removeValue(forKey: oldName) }
                localProgram[newName] = scheme
                editError = nil
            }
        } catch {
            let msg = mutationErrorMessage(error)
            await MainActor.run { editError = msg }
        }
    }

    /// Change la séance d'aujourd'hui = changement daté du planning effectif (cette
    /// semaine), sur le créneau de cet écran. Rechargement uniquement après succès.
    private func changeTodaySession(_ session: String) async {
        guard !isBonusSession else {
            await MainActor.run { sessionOverrideError = "Une séance bonus n'est pas au planning : rien à changer." }
            return
        }
        do {
            try await APIService.shared.postPlanningChange(
                APIService.todaySessionChange(date: data.todayDate, evening: isSecondSession, session: session))
        } catch {
            let msg = mutationErrorMessage(error)
            await MainActor.run { sessionOverrideError = msg }
            return
        }
        await MainActor.run { sessionOverrideError = nil }
        CacheService.shared.clear(for: "seance_data")
        await vm.load()
    }
}

// Non-generic boundary: the command row's nested Button types stay out of
// WorkoutSeanceView's scroll-content type. State and actions remain in its owner.
private struct WorkoutSessionCommands: View {
    let sessionName: String
    let sessionStarted: Bool
    let chrono: WorkoutChronoViewModel
    let showSummary: Bool
    let isEditMode: Bool
    let onSelectSession: () -> Void
    let onToggleSummary: () -> Void
    let onToggleEditing: () -> Void
    let onAbandon: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                onSelectSession()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(sessionName)
                        .themeTitle(size: 22).font(.appTitle).fontWeight(.heavy)
                        .foregroundColor(Color.appTextPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Image(systemName: "chevron.down")
                        .font(.appCaption).fontWeight(.bold)
                        .foregroundColor(Color.forge)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            if sessionStarted {
                SessionTimerView(chrono: chrono)
            }
            Button {
                onToggleSummary()
            } label: {
                Image(systemName: showSummary ? "list.bullet.rectangle.fill" : "list.bullet.rectangle")
                    .font(.appHeadline)
                    .foregroundColor(showSummary ? Color.forge : Color.appTextMuted)
                    .frame(width: 34, height: 34)
                    .background(Color.appSurfaceInset)
                    .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showSummary ? "Masquer le résumé" : "Afficher le résumé")
            Button {
                onToggleEditing()
            } label: {
                Image(systemName: isEditMode ? "checkmark.circle.fill" : "pencil.circle")
                    .font(.appHeadline)
                    .foregroundColor(isEditMode ? Color.appSuccess : Color.appTextMuted)
                    .frame(width: 34, height: 34)
                    .background(Color.appSurfaceInset)
                    .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isEditMode ? "Terminer la modification" : "Modifier la séance")
            // W-D11 — abandon session button
            if sessionStarted {
                Button {
                    onAbandon()
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.appHeadline)
                        .foregroundColor(Color.appDanger)
                        .frame(width: 34, height: 34)
                        .background(Color.appSurfaceInset)
                        .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Quitter la séance")
            }
        }
    }
}
