import SwiftUI

private enum SessionType {
    case pushA, pushB, pullA, pullB, legs, yoga, recovery, custom

    init(_ name: String) {
        switch name {
        case "Push A":             self = .pushA
        case "Push B":             self = .pushB
        case "Pull A":             self = .pullA
        case "Pull B + Full Body": self = .pullB
        case "Legs":               self = .legs
        case "Yoga / Tai Chi":     self = .yoga
        case "Recovery":           self = .recovery
        default:                   self = .custom
        }
    }

    var color: Color {
        switch self {
        case .pushA, .pushB: return .statusOrange
        case .pullA, .pullB: return .statusCyan
        case .legs:          return .statusYellow
        case .yoga:          return .statusPurple
        case .recovery:      return .appSuccess
        case .custom:        return .gray
        }
    }
}

/// Onglets du Programme (lot 7) : l'onglet « Aujourd'hui » est retiré — la séance du jour
/// vit dans Aujourd'hui (app) et Séance.
enum ProgrammeTab: String, CaseIterable, Identifiable {
    case week = "Semaine"
    case structure = "Séances"
    case cycle = "Cycle"
    var id: String { rawValue }
}

struct ProgrammeView: View {
    // Toute donnée serveur + runtime mutation vit dans le VM (@Published). La vue
    // lit vm.xxx et écrit via bindings/setters directs. Seuls les états UI-LOCAL
    // (sheets, alerts, navigation) restent ici. Édition de séance : SessionEditView (lot 6).
    @StateObject private var vm = ProgrammeViewModel()
    private var appTheme = AppTheme.shared
    // Retour au premier plan : relecture du programme actif.
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: ProgrammeTab = .week
    @State private var showCreateSeance = false
    // Écran Semaine (lot 5)
    @State private var confirmRestoreWeek = false
    @State private var moveRow: WeekRow?
    @State private var sessionChoice: SessionChoice?
    @State private var showShiftSheet = false
    // Écran Séances (lot 6)
    @State private var editingSessionId: String?
    @State private var showPlanningSheet = false
    @State private var confirmActivateProgram: ProgramInfo?

    // Structure tab : jour sélectionné dans la barre 7-pills. Init au jour courant
    // MTL. Aucun guard — un jour vide (Sam en repos, par ex.) est sélectionnable
    // et affiche ses 2 rows compactes en état "Aucune séance / Assigner".
    @State private var selectedDay: String = {
        let names = TrainingDoctrine.dayNames
        let idx = (Calendar.mtl.component(.weekday, from: Date()) + 5) % 7
        return idx < names.count ? names[idx] : (names.first ?? "Lun")
    }()

    // Multi-programmes : programs, selectedProgramId, activeProgramId, allSessions,
    // isSettingActive migrés dans vm.
    @State private var showCreateProgram = false
    @State private var newProgramName = ""
    @State private var renameProgramTarget: ProgramInfo? = nil
    @State private var renameProgramName = ""
    @State private var deleteProgramTarget: ProgramInfo? = nil
    @State private var confirmDeleteProgram = false
    /// Saisie du nom exigée pour confirmer la suppression d'un programme.
    @State private var deleteProgramTypedName = ""

    // MARK: - Helpers d'affichage
    // Volume : source unique serveur (vm.weeklyVolume, /api/weekly_volume). Doctrine
    // d'ordre (orderedSeances) testable dans le VM ; dayNames / canonicalSeanceOrder
    // dans TrainingDoctrine.swift.

    private var isSelectedProgramActive: Bool {
        !vm.selectedProgramId.isEmpty && vm.selectedProgramId == vm.activeProgramId
    }

    private var expectedVisibleProgramId: String {
        selectedTab == .structure ? vm.selectedProgramId : vm.activeProgramId
    }

    // MARK: - Planning UI helpers (structure tab)
    // Note : `todayDayName` déjà défini plus bas (utilisé aussi par weekContent).

    // "Repos" ou nil → nil (état "aucune séance"). Autre → nom séance.
    private var amSeanceForSelectedDay: String? {
        let s = vm.schedule[selectedDay] ?? "Repos"
        return s == "Repos" ? nil : s
    }
    private var pmSeanceForSelectedDay: String? { vm.eveningSchedule[selectedDay] }

    private var amExercisesForSelectedDay: [String: String] {
        amSeanceForSelectedDay.flatMap { vm.fullProgram[$0] } ?? [:]
    }
    private var pmExercisesForSelectedDay: [String: String] {
        pmSeanceForSelectedDay.flatMap { vm.fullProgram[$0] } ?? [:]
    }

    private var selectedDayDisplayName: String {
        let names = [
            "Lun": "LUNDI", "Mar": "MARDI", "Mer": "MERCREDI", "Jeu": "JEUDI",
            "Ven": "VENDREDI", "Sam": "SAMEDI", "Dim": "DIMANCHE"
        ]
        return names[selectedDay] ?? selectedDay.uppercased()
    }

    // Assignation AM/PM depuis les rows Structure. nil = vider le créneau.
    // AM : "Repos" est la convention "pas de séance" côté schedule ; PM : suppression clé.
    // Confirmation explicite « S'applique à toutes les semaines » AVANT l'écriture
    // (vm.pendingAssignment → alerte). « Cette semaine seulement » : lot 5.
    private func assignAM(seance: String?) {
        guard isSelectedProgramActive else { return }
        vm.requestAssignment(day: selectedDay, evening: false, seance: seance)
    }
    private func assignPM(seance: String?) {
        guard isSelectedProgramActive else { return }
        vm.requestAssignment(day: selectedDay, evening: true, seance: seance)
    }

    // orderedSeances migré dans vm — computed sur vm.fullProgram + TrainingDoctrine.

    var body: some View {
        NavigationStack {
            ZStack {
                ThemeScreenBackground()
                if vm.isLoading {
                    ProgressView().tint(Color.forge)
                } else {
                    VStack(spacing: 0) {
                        segmentedControl
                        if let msg = vm.mutationError {
                            ErrorBannerView(error: msg,
                                onDismiss: { vm.mutationError = nil })
                                .padding(.top, 8)
                        }
                        if let msg = vm.loadError {
                            ErrorBannerView(error: msg,
                                onRetry: { Task { await vm.loadData(programId: vm.loadedProgramId.isEmpty ? nil : vm.loadedProgramId, mode: .refresh, invalidate: true) } },
                                onDismiss: { vm.loadError = nil })
                                .padding(.top, 8)
                        }
                        if let msg = vm.suggestionsError {
                            ErrorBannerView(error: msg,
                                onRetry: { Task { await vm.loadSuggestions() } },
                                onDismiss: { vm.suggestionsError = nil })
                                .padding(.top, 8)
                        }
                        if !expectedVisibleProgramId.isEmpty,
                           vm.loadedProgramId != expectedVisibleProgramId {
                            programmeContextLoadError
                        } else {
                            switch selectedTab {
                            case .week:      weekContent
                            case .structure: structureContent
                            case .cycle:     cycleContent
                            }
                        }
                    }
                }

                if let msg = vm.saveSuccessMsg {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(Color.forge)
                            Text(msg)
                                .font(.appLabel.weight(.medium))
                                .foregroundColor(.appTextPrimary)
                        }
                        .padding(.horizontal, .appCardInsetH).padding(.vertical, .appCardInsetV)
                        .glassCard()
                        .padding(.horizontal, .appPagePadding)
                        .padding(.bottom, fabBottomPadding)
                    }
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: vm.saveSuccessMsg != nil)
                    .zIndex(9)
                }
            }
            .themeNavigationTitle("Programme")
            .themeTabHeaderTag()
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 10) {
                        if vm.mutationCount > 0 {
                            HStack(spacing: 5) {
                                ProgressView().scaleEffect(0.7).tint(Color.forge)
                                Text("Sauvegarde…")
                                    .font(.appCaption.weight(.semibold))
                                    .foregroundColor(Color.forge)
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        } else if vm.lastSaveError {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.appCaption)
                                Text(vm.saveErrorLabel)
                                    .font(.appCaption.weight(.semibold))
                            }
                            .foregroundColor(Color.appDanger)
                            .transition(.opacity)
                        }
                        Button { showCreateSeance = true } label: {
                            Image(systemName: "plus")
                                .font(.appBody.weight(.semibold))
                                .foregroundColor(Color.forge)
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: vm.mutationCount)
                    .animation(.easeInOut(duration: 0.2), value: vm.lastSaveError)
                }
            }
            .sheet(isPresented: $showCreateSeance) {
                CreateSeanceSheet { name in
                    Task {
                        // Focus auto uniquement si la séance existe vraiment côté serveur.
                        guard await vm.createSeance(name: name) else { return }
                        openSession(name)
                    }
                }
            }
            // ── Écran Séances : séance ouverte, planning permanent, programme actif ──
            .navigationDestination(item: $editingSessionId) { id in
                SessionEditView(vm: vm, sessionId: id)
            }
            .sheet(isPresented: $showPlanningSheet) { permanentPlanningSheet }
            .alert("Changer de programme actif ?", isPresented: activateProgramBinding,
                   presenting: confirmActivateProgram) { program in
                Button("Activer « \(program.name) »") {
                    vm.userDidSelect = true
                    vm.selectedProgramId = program.id
                    Task { await vm.setActiveProgramme() }
                }
                Button("Annuler", role: .cancel) { confirmActivateProgram = nil }
            } message: { _ in
                Text("Le planning et la séance du jour suivront ce programme.")
            }
            // ── Créer programme ──────────────────────────────────
            .alert("Nouveau programme", isPresented: $showCreateProgram) {
                TextField("Nom du programme", text: $newProgramName)
                Button("Créer") {
                    let name = newProgramName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    Task { await vm.createProgram(name: name) }
                    newProgramName = ""
                }
                Button("Annuler", role: .cancel) { newProgramName = "" }
            }
            // ── Renommer programme ───────────────────────────────
            .alert("Renommer", isPresented: renameAlertBinding) {
                TextField("Nouveau nom", text: $renameProgramName)
                Button("Renommer") {
                    let name = renameProgramName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty, let target = renameProgramTarget else { return }
                    Task { await vm.renameProgram(id: target.id, name: name) }
                    renameProgramTarget = nil
                }
                Button("Annuler", role: .cancel) { renameProgramTarget = nil }
            }
            // ── Supprimer programme ──────────────────────────────
            .alert(deleteProgramTitle, isPresented: $confirmDeleteProgram) {
                TextField(deleteProgramTarget?.name ?? "", text: $deleteProgramTypedName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Supprimer", role: .destructive) {
                    // Nom exact obligatoire (bouton aussi désactivé tant qu'il diffère).
                    if let target = deleteProgramTarget, deleteProgramNameMatches {
                        Task { await vm.deleteProgram(id: target.id) }
                    }
                    deleteProgramTarget = nil
                    deleteProgramTypedName = ""
                }
                .disabled(!deleteProgramNameMatches)
                Button("Annuler", role: .cancel) {
                    deleteProgramTarget = nil
                    deleteProgramTypedName = ""
                }
            } message: {
                Text("Toutes les séances de ce programme et son planning seront supprimés. Cette action est irréversible. Tape « \(deleteProgramTarget?.name ?? "") » pour confirmer.")
            }
        }
        .onAppear {
            // Reset synchrone AVANT le Task → applyJSON du refresh lira false.
            // Consolidé avec le loadData ici (au lieu d'un .task séparé) : un seul point
            // d'entrée pour reset + chargement. (.task se relance lui aussi au retour d'onglet.)
            // loadData(programId: nil) : à chaque réouverture, charge l'actif
            // serveur (cohérent avec reset). Une consultation en cours ne
            // survit pas à un aller-retour d'onglet — comportement voulu.
            vm.userDidSelect = false
            Task {
                await vm.loadData(programId: nil)
                await vm.loadSuggestions()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, selectedTab != .structure { Task { await vm.refreshActiveProgramme() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeProgrammePlanningDidChange)) { _ in
            guard selectedTab != .structure else { return }
            Task { await vm.refreshActiveProgramme(invalidate: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            guard selectedTab != .structure else { return }
            Task { await vm.refreshActiveProgramme() }
        }
        .onChange(of: vm.selectedProgramId) { _, newId in
            guard selectedTab == .structure, !newId.isEmpty else { return }
            Task { await vm.loadData(programId: newId); await vm.loadSuggestions() }
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab != .structure {
                Task { await vm.refreshActiveProgramme(); await vm.loadSuggestions() }
                return
            }
            let targetId = newTab == .structure ? vm.selectedProgramId : vm.activeProgramId
            guard !targetId.isEmpty, targetId != vm.loadedProgramId else { return }
            Task {
                await vm.loadData(programId: targetId)
                await vm.loadSuggestions()
            }
        }
    }

    // MARK: – Body helpers (extracted to keep type-checker happy)

    private var sessionsList: [String] {
        // Source unique = orderedSeances (dérivé du programme actif via
        // fullProgram.keys + planning). vm.allSessions retirée du picker :
        // c'était un dump cross-programmes qui polluait avec des séances legacy
        // (Legs / Legs B / Lower A) d'anciens programmes archivés.
        // vm.allSessions reste peuplée (VM L47/181) mais sans consommateur
        // runtime — dead-code candidat pour lot de nettoyage futur :
        //   - VM L47 (@Published) + L181 (assignation dans applyJSON)
        //   - backend api/db_programs.py:248 get_all_session_names
        //   - test TrainingOSTests/ProgrammeViewModelTests.swift:39
        //     (vert aujourd'hui mais protège plus rien — à retirer AVEC allSessions,
        //     pas à « réparer » machinalement).
        var seen = Set<String>()
        return vm.orderedSeances.filter { seen.insert($0).inserted }
    }

    private var activateProgramBinding: Binding<Bool> {
        Binding(get: { confirmActivateProgram != nil }, set: { if !$0 { confirmActivateProgram = nil } })
    }

    private var pendingAssignmentBinding: Binding<Bool> {
        Binding(
            get: { vm.pendingAssignment != nil },
            set: { if !$0 { vm.cancelAssignment() } }
        )
    }

    private var renameAlertBinding: Binding<Bool> {
        Binding(
            get: { renameProgramTarget != nil },
            set: { if !$0 { renameProgramTarget = nil } }
        )
    }

    private var deleteProgramTitle: String { "Supprimer \(deleteProgramTarget?.name ?? "") ?" }
    private var deleteProgramNameMatches: Bool {
        guard let name = deleteProgramTarget?.name else { return false }
        return deleteProgramTypedName.trimmingCharacters(in: .whitespaces) == name
    }

    // MARK: - Direction B — tab helpers

    @ViewBuilder
    private var segmentedControl: some View {
        HStack(spacing: 0) {
            ForEach(ProgrammeTab.allCases) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { selectedTab = tab }
                } label: {
                    VStack(spacing: 6) {
                        Text(tab.rawValue)
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(selectedTab == tab ? .appTextPrimary : .appTextSecondary)
                            .frame(maxWidth: .infinity)
                        Rectangle()
                            .frame(height: 2)
                            .foregroundColor(selectedTab == tab ? .forge : .clear)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .accessibilityValue(selectedTab == tab ? "Sélectionné" : "Non sélectionné")
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, .appPagePadding)
        .padding(.top, 4)
    }

    private var programmeContextLoadError: some View {
        VStack(spacing: 12) {
            Text("Impossible de charger ce programme.")
                .font(.appBody.weight(.semibold))
                .foregroundColor(.appTextPrimary)
            Button("Réessayer") {
                Task {
                    await vm.loadData(programId: expectedVisibleProgramId.isEmpty ? nil : expectedVisibleProgramId)
                    await vm.loadSuggestions()
                }
            }
            .font(.appLabel.weight(.semibold))
            .foregroundColor(.forge)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, .appPagePadding)
        .accessibilityElement(children: .contain)
    }

    private var emptyProgrammePlaceholder: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "list.bullet.clipboard")
                    .font(.system(size: 40))
                    .foregroundColor(Color.appTextSecondary)
                Text("Aucun programme actif.")
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(Color.appOnBackground)
                Text("Crée un programme ou démarre une séance libre.")
                    .font(.appLabel.weight(.regular))
                    .foregroundColor(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, .appPagePadding)
            }
            VStack(spacing: 12) {
                Button { showCreateProgram = true } label: {
                    Text("Nouveau programme")
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(Color.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.forge)
                        .cornerRadius(.appCardRadius)
                }
                .buttonStyle(.plain)
                Button {
                    AppState.shared.pendingDeepLink = "seance"
                } label: {
                    Text("Séance libre")
                        .font(.appBody.weight(.medium))
                        .foregroundColor(Color.forge)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.forge.opacity(0.10))
                        .cornerRadius(.appCardRadius)
                        .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(Color.forge.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
        }
        .padding(.vertical, 40)
    }

    // MARK: - Onglet Cycle (lot 7) — mésocycle, décharge, volume de la semaine.
    // Actions de cycle ici seulement (sorties de l'écran Séances).

    private var cycleContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appSectionSpacing) {
                mesocycleSection
                deloadSection
                volumeSection
            }
            .padding(.vertical, 16)
            .padding(.horizontal, .appPagePadding)
        }
        .refreshable { await vm.refreshActiveProgramme() }
    }

    // MARK: - Tab Semaine (lot 5) — semaine effective serveur, une ligne par jour.
    // Bande mésocycle et résumé volume ouvrent les écrans existants (feuilles).
    // Écritures (rétablir, déplacer, décaler) : /api/planning_change, relecture après.

    private var weekContent: some View {
        ScrollView {
            if vm.fullProgram.isEmpty {
                emptyProgrammePlaceholder
            } else {
                VStack(spacing: .appSectionSpacing) {
                    weekMesocycleBand
                    if !vm.modifiedDaysThisWeek.isEmpty { weekModifiedBanner }
                    weekRowsCard
                    weekShiftButton
                    weekVolumeSummary
                }
                .padding(.vertical, 16)
                .padding(.horizontal, .appPagePadding)
            }
        }
        .sheet(item: $moveRow) { row in
            MoveSessionSheet(vm: vm, row: row)
        }
        .sheet(item: $sessionChoice) { choice in
            SessionChoiceSheet(choice: choice) { await vm.choose($0, for: choice) }
        }
        .sheet(isPresented: $showShiftSheet) {
            ShiftWeekSheet(vm: vm)
        }
        .confirmationDialog("Rétablir la semaine ?", isPresented: $confirmRestoreWeek, titleVisibility: .visible) {
            Button("Rétablir") { Task { await vm.restoreWeek() } }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("D'aujourd'hui à dimanche, chaque jour revient à ton programme.")
        }
    }

    private var todayDayName: String {
        let weekday = Calendar.mtl.component(.weekday, from: Date())
        let idx = (weekday + 5) % 7
        guard idx < TrainingDoctrine.dayNames.count else { return "" }
        return TrainingDoctrine.dayNames[idx]
    }

    private var weekMesocycleText: String {
        guard let state = vm.mesocycle else { return vm.mesocycleError ?? "Mésocycle en cours de chargement…" }
        guard let cycle = state.cycle else { return "Mésocycle non démarré" }
        let phase = CycleTimeline.title(cycle.phase)
        return "Semaine \(cycle.week) · \(phase) · Décharge suggérée : \(state.suggestion.suggested ? "oui" : "non")"
    }

    private var weekMesocycleBand: some View {
        Button { withAnimation { selectedTab = .cycle } } label: {
            weekLinkRow(icon: "waveform.path.ecg", text: weekMesocycleText)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Ouvre l'onglet Cycle")
    }

    private var weekVolumeSummary: some View {
        Button { withAnimation { selectedTab = .cycle } } label: {
            weekLinkRow(icon: "chart.bar.fill",
                        text: vm.weeklyVolume.map { "Volume : " + ProgrammeViewModel.volumeSummary($0) }
                            ?? (vm.weeklyVolumeError ?? "Volume en cours de chargement…"))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Ouvre l'onglet Cycle")
    }

    private func weekLinkRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundColor(.forge)
            Text(text)
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.appCaption.weight(.semibold))
                .foregroundColor(.appTextSecondary)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, 10)
        .glassCard()
        .contentShape(Rectangle())
    }

    private var weekModifiedBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Cette semaine est modifiée")
                .font(.appLabel.weight(.bold))
                .foregroundColor(.appTextPrimary)
            Text(ProgrammeViewModel.modifiedSummary(vm.modifiedDaysThisWeek))
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Rétablir") { confirmRestoreWeek = true }
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.forge)
                .frame(minHeight: 44)
                .accessibilityHint("Remet les jours restants de la semaine selon ton programme")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, .appCardInsetH)
        .padding(.top, .appCardInsetV)
        .glassCard()
    }

    private var weekShiftButton: some View {
        Button { showShiftSheet = true } label: {
            Label("Décaler la semaine d'un jour", systemImage: "calendar.badge.clock")
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.forge)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Chaque séance restante glisse d'un jour, cette semaine seulement")
    }

    private var weekRowsCard: some View {
        let rows = vm.weekRows
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Rectangle().fill(Color.appTextSecondary.opacity(0.10)).frame(height: .appHairline)
                }
                WeekScreenRow(row: row, onMove: { moveRow = row },
                              onChoose: { sessionChoice = vm.sessionChoice(for: row) })
            }
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, 6)
        .glassCard()
    }

    // Cycle (lot 7) — état serveur seul : /api/mesocycle (horloge unique) et
    // /api/weekly_volume (même calcul et mêmes seuils que les Stats). Aucun seuil côté app.

    private func cycleCaption(_ text: String) -> some View {
        Text(text)
            .font(.appCaption.weight(.bold))
            .tracking(1.2)
            .foregroundColor(.appTextSecondary)
    }

    private func cycleMessage(_ text: String) -> some View {
        Text(text)
            .font(.appLabel)
            .foregroundColor(.appTextSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, .appCardInsetH)
            .padding(.vertical, .appCardInsetV)
            .glassCard()
    }

    @ViewBuilder
    private var mesocycleSection: some View {
        if let state = vm.mesocycle {
            if let cycle = state.cycle {
                mesocycleCard(cycle)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    cycleCaption("MÉSOCYCLE")
                    Text("Aucun mésocycle en cours.")
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                    PrimaryButton(title: "Démarrer un mésocycle", icon: "play.fill") {
                        Task { await vm.startMesocycle() }
                    }
                }
                .padding(.horizontal, .appCardInsetH)
                .padding(.vertical, .appCardInsetV)
                .glassCard()
            }
        } else {
            cycleMessage(vm.mesocycleError ?? "Mésocycle en cours de chargement…")
        }
    }

    private func mesocycleCard(_ cycle: MesocycleState.Cycle) -> some View {
        let current = CycleTimeline.currentIndex(cycle.phase)
        let phaseTitle = CycleTimeline.title(cycle.phase)
        let since = MesocycleState.shortDate(cycle.start).uppercased()
        return VStack(alignment: .leading, spacing: 12) {
            cycleCaption("MÉSOCYCLE · DEPUIS LE \(since)")
            HStack(alignment: .firstTextBaseline) {
                Text("Semaine \(cycle.week)")
                    .themeTitle(size: 42).font(.appHero)
                    .foregroundColor(.appTextPrimary)
                Spacer(minLength: 8)
                Text(phaseTitle)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.forge)
            }
            .accessibilityElement(children: .combine)
            phaseTimeline(current: current)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Phases : Accumulation S1 à 2, Intensification S3 à 4, Force S5 à 8, Pic S9 et plus. Phase actuelle : \(phaseTitle).")
            Text(CycleTimeline.note)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .glassCard()
    }

    private func phaseTimeline(current: Int?) -> some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(Array(CycleTimeline.steps.enumerated()), id: \.offset) { index, step in
                phaseStep(step, isCurrent: index == current)
            }
        }
    }

    private func phaseStep(_ step: CycleTimeline.Step, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Capsule()
                .fill(isCurrent ? Color.forge : Color.appTextSecondary.opacity(0.20))
                .frame(height: 6)
            Text(step.title)
                .font(.appCaption.weight(isCurrent ? .semibold : .regular))
                .foregroundColor(isCurrent ? .forge : .appTextSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(step.weeks)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Décharge : suggestion serveur, signaux actifs (valeur + seuil + 3 noms max), action.
    /// Sans mésocycle : rien ici (« Démarrer » vit dans la carte mésocycle).
    @ViewBuilder
    private var deloadSection: some View {
        if let state = vm.mesocycle, CycleDeloadAction.resolve(state) != .start {
            deloadCard(state)
        }
    }

    private func deloadCard(_ state: MesocycleState) -> some View {
        let action = CycleDeloadAction.resolve(state)
        let signals = action == .take ? state.suggestion.signals.filter(\.active) : []
        return VStack(alignment: .leading, spacing: 12) {
            cycleCaption("DÉCHARGE")
            Text(CycleDeloadAction.title(state))
                .font(.appBody.weight(.semibold))
                .foregroundColor(state.suggestion.suggested && action == .take ? .statusOrange : .appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(signals) { signal in
                signalRow(signal)
            }
            deloadActionView(action)
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .glassCard()
    }

    private func signalRow(_ signal: MesocycleState.Signal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(signal.label)
                    .font(.appLabel)
                    .foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(CycleDeloadAction.signalValue(signal))
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                    .monospacedDigit()
            }
            if let names = CycleDeloadAction.signalNames(signal) {
                Text(names)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func deloadActionView(_ action: CycleDeloadAction) -> some View {
        switch action {
        case .take:
            PrimaryButton(title: "Je prends ma décharge", icon: "bed.double.fill", style: .outlined, size: .medium) {
                Task { await vm.planDeload() }
            }
            Text("C'est toi qui décides. La semaine prochaine devient une semaine de décharge, puis un nouveau mésocycle démarre.")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        case .planned:
            PrimaryButton(title: "Annuler la décharge", style: .ghost, size: .medium) {
                Task { await vm.cancelDeload() }
            }
        case .inProgress, .start:
            EmptyView()
        }
    }

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppSectionHeader(title: "VOLUME DE LA SEMAINE") {
                Text("séries").font(.appCaption).foregroundColor(.appTextSecondary)
            }
            if let volume = vm.weeklyVolume {
                volumeCard(volume)
            } else {
                cycleMessage(vm.weeklyVolumeError ?? "Volume de la semaine en cours de chargement…")
            }
        }
    }

    private func volumeCard(_ volume: WeeklyVolume) -> some View {
        // Muscles suivis (avec seuils) + travaillés cette semaine ; non suivi sans volume masqué.
        let unreadable = volume.unreadable.map { "\(SessionNameFormat.display($0.session)) · \($0.exercise)" }
        let muscles = volume.displayedMuscles
        let scale = VolumeBarLayout.scale(muscles)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(muscles) { muscle in
                volumeRow(muscle, scale: scale)
            }
            if !unreadable.isEmpty {
                Text("Non compté (schéma illisible) : \(unreadable.joined(separator: ", ")).")
                    .font(.appCaption)
                    .foregroundColor(.statusOrange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(Color.appTextSecondary.opacity(0.10)).frame(height: .appHairline)
            volumeLegend
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .glassCard()
    }

    private static func volumeColor(_ tone: VolumeBarLayout.Tone) -> Color {
        switch tone {
        case .below:               return .statusOrange
        case .within:              return .forge
        case .above:               return .appDanger
        case .untracked, .unknown: return .appTextSecondary
        }
    }

    private func volumeRow(_ v: WeeklyMuscleVolume, scale: Double) -> some View {
        let layout = VolumeBarLayout(v, scale: scale)
        let color = Self.volumeColor(layout.tone)
        let textColor: Color = (layout.tone == .below || layout.tone == .above) ? color : .appTextSecondary
        let zoneText = v.tracked ? (v.mev.flatMap { mev in v.mav.map { ", zone utile \(mev) à \($0)" } } ?? "") : ", non suivi"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(v.muscle)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(v.tracked ? .appTextPrimary : .appTextSecondary)
                Spacer(minLength: 8)
                Text(layout.text)
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(textColor)
                    .monospacedDigit()
            }
            VolumeBar(layout: layout, color: color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(v.muscle) : \(WeeklyVolume.format(v.planned)) séries prévues, \(WeeklyVolume.format(v.done)) faites\(zoneText). \(layout.text).")
    }

    private var volumeLegend: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                legendItem(VolumeBarLayout.legendItems[0]) {
                    Capsule().fill(Color.appTextSecondary.opacity(0.35)).frame(width: 18, height: 6)
                }
                legendItem(VolumeBarLayout.legendItems[1]) { Capsule().fill(Color.forge).frame(width: 18, height: 6) }
                legendItem(VolumeBarLayout.legendItems[2]) { Rectangle().fill(Color.appTextPrimary).frame(width: 2, height: 12) }
            }
            Text(VolumeBarLayout.legendNote)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func legendItem<Swatch: View>(_ text: String, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(spacing: 5) {
            swatch()
            Text(text).font(.appCaption).foregroundColor(.appTextSecondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private var activePlanningEditor: some View {
        Group {
            WeekPillsCard(
                schedule: vm.schedule,
                eveningSchedule: vm.eveningSchedule,
                dayNames: TrainingDoctrine.dayNames,
                todayDayName: todayDayName,
                selectedDay: $selectedDay
            )
            .padding(.horizontal, .appPagePadding)

            HStack(spacing: 8) {
                Text(selectedDayDisplayName)
                    .font(.appCaption.weight(.bold))
                    .tracking(1)
                    .foregroundColor(selectedDay == todayDayName ? .forge : .appTextPrimary)
                if selectedDay == todayDayName {
                    Text("AUJOURD'HUI")
                        .font(.appMicro.weight(.black))
                        .tracking(1)
                        .foregroundColor(.forge)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.forge.opacity(0.12))
                        .cornerRadius(5)
                }
                Spacer()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                selectedDay == todayDayName
                    ? "\(selectedDayDisplayName.capitalized), aujourd’hui."
                    : "\(selectedDayDisplayName.capitalized)."
            )
            .padding(.horizontal, .appPagePadding)

            StructurePlanningSlotRow(
                moment: .am,
                seance: amSeanceForSelectedDay,
                exerciseCount: amExercisesForSelectedDay.count,
                sessionsList: sessionsList,
                onPick: { assignAM(seance: $0) }
            )
            .padding(.horizontal, .appPagePadding)

            StructurePlanningSlotRow(
                moment: .pm,
                seance: pmSeanceForSelectedDay,
                exerciseCount: pmExercisesForSelectedDay.count,
                sessionsList: sessionsList,
                onPick: { assignPM(seance: $0) }
            )
            .padding(.horizontal, .appPagePadding)
        }
    }

    // MARK: - Écran Séances (lot 6) : une carte par séance, menu ⋯ du programme

    private var displayedProgram: ProgramInfo? {
        vm.programs.first { $0.id == vm.selectedProgramId }
    }

    /// Jour habituel (planning hebdo du programme actif) ; nil hors programme actif.
    private func dayLabel(_ seance: String) -> String? {
        guard isSelectedProgramActive else { return nil }
        let days = vm.usualDays(seance)
        return days.isEmpty ? "Non planifiée" : days.joined(separator: " · ")
    }

    private func openSession(_ seance: String) {
        guard let id = vm.sessionRows[seance]?.sessionId else {
            vm.mutationError = "« \(SessionNameFormat.display(seance)) » : séance sans identifiant — tire pour recharger."
            return
        }
        editingSessionId = id
    }

    private var programHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isSelectedProgramActive ? "PROGRAMME ACTIF" : "PROGRAMME NON ACTIF")
                    .font(.appCaption.weight(.bold))
                    .tracking(1.5)
                    .foregroundColor(isSelectedProgramActive ? .appTextSecondary : .appWarning)
                Text((displayedProgram?.name ?? "Programme").uppercased())
                    .themeTitle(size: 22).font(.appTitle)
                    .foregroundColor(.appTextPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            programMenu
        }
    }

    private var programMenu: some View {
        Menu {
            if let program = displayedProgram {
                Button {
                    renameProgramTarget = program
                    renameProgramName = program.name
                } label: { Label("Renommer", systemImage: "pencil") }
                Button {
                    Task { await vm.duplicateProgram(id: program.id) }
                } label: { Label("Dupliquer", systemImage: "plus.square.on.square") }
            }
            let others = vm.programs.filter { $0.id != vm.activeProgramId }
            if !others.isEmpty {
                Menu {
                    ForEach(others) { p in
                        Button(p.name) { confirmActivateProgram = p }
                    }
                } label: { Label("Changer de programme actif", systemImage: "checkmark.seal") }
            }
            if vm.programs.count > 1 {
                Menu {
                    ForEach(vm.programs) { p in
                        Button {
                            vm.userDidSelect = true
                            vm.selectedProgramId = p.id
                        } label: {
                            if p.id == vm.selectedProgramId {
                                Label(p.name, systemImage: "checkmark")
                            } else {
                                Text(p.id == vm.activeProgramId ? "\(p.name) (actif)" : p.name)
                            }
                        }
                    }
                } label: { Label("Afficher un programme", systemImage: "rectangle.stack") }
            }
            Button { showCreateProgram = true } label: { Label("Nouveau programme", systemImage: "plus") }
            if isSelectedProgramActive {
                Button { showPlanningSheet = true } label: {
                    Label("Planning de toutes les semaines", systemImage: "calendar")
                }
            }
            Divider()
            if isSelectedProgramActive {
                Button {} label: { Label("Supprimer : impossible, programme actif", systemImage: "trash") }
                    .disabled(true)
            } else if let program = displayedProgram {
                Button(role: .destructive) {
                    deleteProgramTypedName = ""
                    deleteProgramTarget = program
                    confirmDeleteProgram = true
                } label: { Label("Supprimer le programme…", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.appBody.weight(.semibold))
                .foregroundColor(.appTextPrimary)
                .frame(width: 48, height: 48)
                .background(Circle().fill(Color.appCard))
                .overlay(Circle().stroke(Color.appSeparator, lineWidth: 1))
                .contentShape(Circle())
        }
        .accessibilityLabel("Options du programme")
    }

    private var newSessionButton: some View {
        Button { showCreateSeance = true } label: {
            Label("Nouvelle séance", systemImage: "plus")
                .font(.appBody.weight(.semibold))
                .foregroundColor(.forge)
                .frame(maxWidth: .infinity, minHeight: 56)
                .overlay(
                    RoundedRectangle(cornerRadius: .appCardRadius)
                        .strokeBorder(Color.forge.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyProgrammeState: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "list.bullet.clipboard")
                    .font(.system(size: 40))
                    .foregroundColor(Color.appTextSecondary)
                    .accessibilityHidden(true)
                Text("Aucune séance dans ce programme.")
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                Text("Crée une séance, un programme, ou démarre une séance libre.")
                    .font(.appLabel)
                    .foregroundColor(.appTextSecondary)
                    .multilineTextAlignment(.center)
            }
            PrimaryButton(title: "Nouveau programme", style: .outlined, size: .medium) { showCreateProgram = true }
            PrimaryButton(title: "Séance libre", style: .ghost, size: .medium) {
                AppState.shared.pendingDeepLink = "seance"
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private var structureContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appCardSpacing) {
                programHeader
                    .padding(.bottom, 4)
                if vm.orderedSeances.isEmpty {
                    emptyProgrammeState
                }
                ForEach(vm.orderedSeances, id: \.self) { seance in
                    Button { openSession(seance) } label: {
                        SessionListCard(name: SessionNameFormat.display(seance),
                                        dayLabel: dayLabel(seance),
                                        muscles: vm.muscleSummary(seance),
                                        summary: vm.sessionSummary(seance))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Ouvre la séance pour la modifier.")
                }
                newSessionButton
                Text("Le jour affiché est le jour habituel de la séance. Supprimer ou dupliquer une séance : depuis la séance. Supprimer le programme : menu ⋯, jamais le programme actif.")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.vertical, 16)
        }
        .refreshable {
            CacheService.shared.clear(for: "programme_data")
            await vm.loadData(programId: vm.selectedProgramId.isEmpty ? nil : vm.selectedProgramId, mode: .refresh)
        }
    }

    /// Planning de toutes les semaines (créneaux matin / soir). Chaque choix demande la
    /// confirmation « S'applique à toutes les semaines » avant d'écrire.
    private var permanentPlanningSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ce planning se répète chaque semaine. Pour changer une seule semaine : onglet Semaine.")
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, .appPagePadding)
                    activePlanningEditor
                }
                .padding(.vertical, 16)
            }
            .background(Color.appBg.ignoresSafeArea())
            .themeNavigationTitle("Planning de toutes les semaines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { showPlanningSheet = false } label: {
                        Image(systemName: "xmark")
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.appTextPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Fermer")
                }
            }
            // L'alerte vit DANS la feuille (une alerte du parent ne s'affiche pas par-dessus).
            .alert(ProgrammeViewModel.PendingAssignment.title, isPresented: pendingAssignmentBinding,
                   presenting: vm.pendingAssignment) { pending in
                Button("Modifier toutes les semaines") {
                    Task { await vm.confirmAssignment(pending) }
                }
                Button("Annuler", role: .cancel) { vm.cancelAssignment() }
            } message: { pending in
                Text(pending.message)
            }
        }
    }

}

// MARK: - Carte de séance (écran Séances)

struct SessionListCard: View {
    let name: String
    let dayLabel: String?
    let muscles: String
    let summary: String

    private var playlist: Bool { AppTheme.shared.identity.listStyle.isPlaylist }

    private func title(lines: Int?) -> some View {
        Text(name.uppercased())
            .font(.appHeadline.weight(.heavy))
            .foregroundColor(.appTextPrimary)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: lines == nil)
    }

    private var dayPill: (some View)? {
        dayLabel.map { dayLabel in
            let planned = dayLabel != "Non planifiée"
            return Text(dayLabel)
                .font(.appCaption.weight(.semibold))
                .foregroundColor(planned ? .forge : .appTextSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background((planned ? Color.forge : Color.appTextSecondary).opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if playlist { PlaylistAlbumCover() }
            VStack(alignment: .leading, spacing: 4) {
                if playlist {
                    // Pochette : la place se prend sur le texte, qui passe à la ligne au lieu d'être coupé.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { title(lines: 1); dayPill?.fixedSize() }
                        VStack(alignment: .leading, spacing: 4) { title(lines: nil); dayPill?.fixedSize() }
                    }
                } else {
                    HStack(spacing: 8) { title(lines: 1); dayPill }
                }
                if !muscles.isEmpty {
                    Text(muscles)
                        .font(.appLabel)
                        .foregroundColor(.appTextPrimary)
                        .lineLimit(playlist ? nil : 1)
                        .fixedSize(horizontal: false, vertical: playlist)
                }
                Text(summary)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .lineLimit(playlist ? nil : 1)
                    .fixedSize(horizontal: false, vertical: playlist)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.appTextSecondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name, dayLabel, muscles.isEmpty ? nil : muscles.replacingOccurrences(of: " · ", with: ", "), summary]
            .compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Écran Modifier une séance (lot 6)

/// Édition d'une séance PAR IDENTIFIANT : chaque action envoie session_id + id de ligne,
/// puis le programme est relu. Aucun nom ne sert à identifier une séance ou un exercice.
struct SessionEditView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var headerWidth: CGFloat = .infinity
    @ObservedObject var vm: ProgrammeViewModel
    let sessionId: String
    @Environment(\.dismiss) private var dismiss
    @State private var expandedRowId: String?
    @State private var showAdd = false
    @State private var replaceTarget: ProgramRow?
    @State private var removeTarget: ProgramRow?
    @State private var showRename = false
    @State private var renameText = ""
    @State private var confirmDelete = false
    /// Ordre glissé affiché le temps de l'écriture ; la relecture serveur le remplace toujours.
    @State private var pendingOrder: [String]?

    /// Résolu par id à chaque relecture : un renommage garde l'écran ouvert.
    private var seance: String? { vm.sessionRows.first { $0.value.sessionId == sessionId }?.key }

    private static let fullDays = ["Lun": "Lundi", "Mar": "Mardi", "Mer": "Mercredi", "Jeu": "Jeudi",
                                   "Ven": "Vendredi", "Sam": "Samedi", "Dim": "Dimanche"]

    private func subtitle(_ seance: String) -> String {
        var parts: [String] = []
        if !vm.loadedProgramId.isEmpty, vm.loadedProgramId == vm.activeProgramId {
            let days = vm.usualDays(seance).map { Self.fullDays[$0] ?? $0 }
            parts.append(days.isEmpty ? "Non planifiée" : days.joined(separator: ", ") + ", chaque semaine")
        }
        if let duration = vm.durationLabel(seance) { parts.append(duration) }
        return parts.joined(separator: " · ")
    }

    private func displayed(_ seance: String) -> (essentials: [RowUnit], bonus: [RowUnit]) {
        let sections = vm.sections(seance)
        guard let order = pendingOrder else { return sections }
        func sorted(_ units: [RowUnit]) -> [RowUnit] {
            units.sorted { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
        }
        return (sorted(sections.essentials), sorted(sections.bonus))
    }

    /// Playlist (Lecteur) : rang de l'exercice dans la séance affichée (essentiels puis bonus). Sinon nil.
    private func trackNumber(_ seance: String, _ row: ProgramRow) -> Int? {
        guard AppTheme.shared.identity.listStyle.isPlaylist else { return nil }
        let sections = displayed(seance)
        return (sections.essentials + sections.bonus).flatMap(\.rows).firstIndex { $0.id == row.id }.map { $0 + 1 }
    }

    private func moveUnits(_ seance: String, bonus: Bool, from: IndexSet, to: Int) {
        let current = displayed(seance)
        var essentials = current.essentials
        var bonusUnits = current.bonus
        if bonus { bonusUnits.move(fromOffsets: from, toOffset: to) } else { essentials.move(fromOffsets: from, toOffset: to) }
        pendingOrder = (essentials + bonusUnits).map(\.id)
        Task {
            await vm.reorder(seance, essentials: essentials, bonus: bonusUnits)
            pendingOrder = nil
        }
    }

    var body: some View {
        Group {
            if let seance {
                editList(seance)
            } else {
                Text("Cette séance n'existe plus.")
                    .font(.appBody)
                    .foregroundColor(.appTextSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.appBg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if vm.mutationCount > 0 {
                    ProgressView().tint(.forge).accessibilityLabel("Sauvegarde en cours")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            if let seance {
                ExercisePickerSheet(context: .programme, sessionId: vm.sessionRows[seance]?.sessionId) { list in
                    Task { await vm.addRows(seance, list) }
                }
            }
        }
        .sheet(item: $replaceTarget) { row in
            if let seance {
                ExercisePickerSheet(context: .programme, sessionId: vm.sessionRows[seance]?.sessionId,
                                    replaceId: vm.inventoryIds[row.exercise], singleSelection: true) { list in
                    guard let name = list.first?.0 else { return }
                    Task { await vm.replaceRow(seance, row, with: name) }
                }
            }
        }
        .confirmationDialog(removeTarget.map { "Retirer « \($0.exercise) » de la séance ?" } ?? "",
                            isPresented: removeBinding, titleVisibility: .visible, presenting: removeTarget) { row in
            Button("Retirer", role: .destructive) {
                guard let seance else { return }
                expandedRowId = nil
                Task { await vm.removeRow(seance, row) }
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("L'exercice reste dans l'inventaire et l'historique.")
        }
        .alert("Renommer la séance", isPresented: $showRename) {
            TextField("Nom de la séance", text: $renameText)
            Button("Renommer") {
                guard let seance else { return }
                let name = renameText
                Task { await vm.renameSession(seance, to: name) }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le planning suit la séance renommée. L'historique garde l'ancien nom.")
        }
        .alert("Supprimer la séance ?", isPresented: $confirmDelete) {
            Button("Supprimer", role: .destructive) {
                guard let seance else { return }
                Task { if await vm.deleteSession(seance) { dismiss() } }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Ses exercices sont retirés et ses créneaux du planning vidés. L'historique des séances faites est conservé.")
        }
    }

    private var removeBinding: Binding<Bool> {
        Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } })
    }

    private func editList(_ seance: String) -> some View {
        let sections = displayed(seance)
        let essentialCount = sections.essentials.reduce(0) { $0 + $1.rows.count }
        let bonusCount = sections.bonus.reduce(0) { $0 + $1.rows.count }
        return List {
            header(seance).sessionListRow()
            if let message = vm.mutationError {
                ErrorBannerView(error: message, onDismiss: { vm.mutationError = nil }).sessionListRow()
            }
            sectionTitle("ESSENTIELS · \(essentialCount)").sessionListRow()
            ForEach(sections.essentials) { unit in unitView(seance, unit) }
                .onMove { moveUnits(seance, bonus: false, from: $0, to: $1) }
            if bonusCount > 0 {
                sectionTitle("BONUS · \(bonusCount) OPTIONNEL\(bonusCount > 1 ? "S" : "")").sessionListRow()
                ForEach(sections.bonus) { unit in unitView(seance, unit) }
                    .onMove { moveUnits(seance, bonus: true, from: $0, to: $1) }
            }
            footer(seance).sessionListRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
    }

    private func header(_ seance: String) -> some View {
        // Contenu sous 320 pt (écran 320) ou texte d'accessibilité : boutons sous le titre au lieu de couper
        // « Renommer ». Sinon la rangée d'origine, inchangée.
        Group {
            if headerWidth < 320 || dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    headerTitle(seance)
                    HStack(spacing: 12) { headerActions(seance) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    headerTitle(seance)
                    Spacer(minLength: 8)
                    headerActions(seance)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0 }
        .padding(.top, 8)
    }

    private func headerTitle(_ seance: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SessionNameFormat.display(seance).uppercased())
                .themeTitle(size: 22).font(.appTitle)
                .foregroundColor(.appTextPrimary)
            Text(subtitle(seance))
                .font(.appLabel)
                .foregroundColor(.appTextSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func headerActions(_ seance: String) -> some View {
            typeMenu(seance)
            Button {
                renameText = SessionNameFormat.display(seance)
                showRename = true
            } label: {
                Text("Renommer")
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.appCard))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.appSeparator, lineWidth: 1))
            }
            .buttonStyle(.borderless)
    }

    /// Type de séance (repos / entraînement, nutrition du jour) : choisi ici, jamais deviné par le nom.
    private func typeMenu(_ seance: String) -> some View {
        let current = vm.sessionRows[seance]?.sessionType
        let label = SessionRows.types.first { $0.id == current }?.label ?? "Type"
        return Menu {
            ForEach(SessionRows.types, id: \.id) { t in
                Button {
                    Task { await vm.setSessionType(seance, t.id) }
                } label: {
                    if t.id == current { Label(t.label, systemImage: "checkmark") } else { Text(t.label) }
                }
            }
        } label: {
            Text(label)
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.appTextPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.appCard))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.appSeparator, lineWidth: 1))
        }
        .disabled(vm.sessionRows[seance] == nil)
        .accessibilityLabel("Type de séance : \(label)")
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.appCaption.weight(.bold))
            .tracking(1.5)
            .foregroundColor(.appTextSecondary)
            .padding(.top, 8)
    }

    /// Un exercice seul, ou un superset (A1 / A2, repos après le tour) déplacé d'un bloc.
    private func unitView(_ seance: String, _ unit: RowUnit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if unit.isSuperset {
                // Repos du superset : valeur réglée, sinon le défaut que la Séance applique.
                Text("SUPERSET · REPOS \(ProgramRow.clock(SupersetRest.secondMemberRest(unit.supersetRest))) APRÈS LE TOUR")
                    .font(.appCaption.weight(.bold))
                    .tracking(1)
                    .foregroundColor(.forge)
            }
            ForEach(Array(unit.rows.enumerated()), id: \.element.id) { index, row in
                rowView(seance, unit, row, badge: unit.isSuperset ? "A\(index + 1)" : nil)
            }
            if unit.isSuperset {
                SupersetRestEditor(vm: vm, seance: seance, unit: unit)
                Button {
                    Task { await vm.unlinkSuperset(seance, unit.rows[0]) }
                } label: {
                    Text("Défaire le superset")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 8).stroke(Color.appSeparator, lineWidth: 1))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.leading, unit.isSuperset ? 12 : 0)
        .overlay(alignment: .leading) {
            if unit.isSuperset {
                RoundedRectangle(cornerRadius: 2).fill(Color.forge).frame(width: 3)
            }
        }
        .sessionListRow()
    }

    @ViewBuilder
    private func rowView(_ seance: String, _ unit: RowUnit, _ row: ProgramRow, badge: String?) -> some View {
        if expandedRowId == row.id {
            RowEditor(vm: vm, seance: seance, row: row, canLinkNext: vm.canLinkNext(row, in: seance),
                      onCollapse: { withAnimation { expandedRowId = nil } },
                      onReplace: { replaceTarget = row },
                      onRemove: { removeTarget = row })
        } else {
            Button {
                withAnimation { expandedRowId = row.id }
            } label: {
                SessionRowCard(row: row, badge: badge, bonus: unit.isBonus,
                               cycle: vm.mesocycle?.cycle.map { ($0.week, $0.isDeloadToday) },
                               trackNumber: trackNumber(seance, row))
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Ouvre le réglage. Maintenir puis glisser pour déplacer.")
            .accessibilityAction(named: "Monter") { Task { await vm.move(seance, unit: unit, by: -1) } }
            .accessibilityAction(named: "Descendre") { Task { await vm.move(seance, unit: unit, by: 1) } }
        }
    }

    private func footer(_ seance: String) -> some View {
        VStack(spacing: 12) {
            Button { showAdd = true } label: {
                Label("Ajouter un exercice", systemImage: "plus")
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(.forge)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .overlay(
                        RoundedRectangle(cornerRadius: .appCardRadius)
                            .strokeBorder(Color.forge.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            HStack(spacing: 12) {
                Button {
                    Task { await vm.duplicateSession(seance) }
                } label: {
                    Text("Dupliquer la séance")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.appCard))
                }
                .buttonStyle(.borderless)
                Button { confirmDelete = true } label: {
                    Text("Supprimer la séance")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appDanger)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.appDanger.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 16)
    }
}

private extension View {
    /// Ligne de la liste Modifier une séance : sans fond, sans séparateur, marges de page.
    func sessionListRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: .appPagePadding, bottom: 5, trailing: .appPagePadding))
    }
}

/// Réglage d'un exercice : steppers (écriture ~0,8 s après le dernier appui, puis relecture),
/// bonus, remplacer, retirer, lier au suivant.
private struct RowEditor: View {
    @ObservedObject var vm: ProgrammeViewModel
    let seance: String
    let row: ProgramRow
    let canLinkNext: Bool
    let onCollapse: () -> Void
    let onReplace: () -> Void
    let onRemove: () -> Void
    @State private var draft: RowDraft
    /// Dernière valeur envoyée : évite de renvoyer la même à la fermeture.
    @State private var sent: RowDraft?

    init(vm: ProgrammeViewModel, seance: String, row: ProgramRow, canLinkNext: Bool,
         onCollapse: @escaping () -> Void, onReplace: @escaping () -> Void, onRemove: @escaping () -> Void) {
        self.vm = vm
        self.seance = seance
        self.row = row
        self.canLinkNext = canLinkNext
        self.onCollapse = onCollapse
        self.onReplace = onReplace
        self.onRemove = onRemove
        _draft = State(initialValue: RowDraft(row))
    }

    private var isDirty: Bool { draft != RowDraft(row) && draft != sent }

    /// Envoi hors de la tâche du stepper : un nouvel appui n'annule jamais une requête partie.
    private func send() {
        let value = draft
        sent = value
        Task {
            let ok = await vm.updateRow(seance, row, draft: value)
            if !ok { draft = RowDraft(row); sent = nil }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: onCollapse) {
                HStack {
                    Text(row.exercise)
                        .font(.appHeadline)
                        .foregroundColor(.appTextPrimary)
                    Spacer()
                    Image(systemName: "chevron.up")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextSecondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Replie le réglage.")

            steppers

            if draft.scheme == nil {
                Text("Schéma « \(row.scheme) » : séries et reps non modifiables ici.")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
            }

            Toggle(isOn: Binding(get: { row.isOptional },
                                 set: { value in Task { await vm.setBonus(seance, row, value) } })) {
                Text("Exercice bonus (optionnel)")
                    .font(.appBody)
                    .foregroundColor(.appTextPrimary)
            }
            .tint(Color.appToggle)

            HStack(spacing: 12) {
                Button(action: onReplace) {
                    Text("Remplacer")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 10).stroke(Color.appSeparator, lineWidth: 1))
                }
                .buttonStyle(.borderless)
                Button(action: onRemove) {
                    Text("Retirer")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appDanger)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 10).stroke(Color.appDanger.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(.borderless)
            }

            if canLinkNext {
                Button {
                    Task { await vm.linkSuperset(seance, row) }
                } label: {
                    Label("Lier au suivant (superset)", systemImage: "link")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.forge)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderless)
            }

            Text("Remplacer change l'exercice dans cette séance seulement. Renommer un exercice partout se fait dans l'Inventaire.")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: .appCardRadius).fill(Color.appCard))
        .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(Color.forge.opacity(0.6), lineWidth: 1.5))
        .task(id: draft) {
            guard isDirty else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, isDirty else { return }
            send()
        }
        .onChange(of: row) { _, newRow in
            draft = RowDraft(newRow)
            sent = nil
        }
        .onDisappear { if isDirty { send() } }
    }

    private var steppers: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], alignment: .leading, spacing: 12) {
            if let parts = draft.scheme {
                StepperCell(title: "SÉRIES", value: "\(parts.sets)",
                            minus: { draft.scheme = parts.adjusted(sets: -1) },
                            plus: { draft.scheme = parts.adjusted(sets: 1) })
                StepperCell(title: "REPS MIN", value: "\(parts.repMin)",
                            minus: { draft.scheme = parts.adjusted(repMin: -1) },
                            plus: { draft.scheme = parts.adjusted(repMin: 1) })
                StepperCell(title: "REPS MAX", value: "\(parts.repMax)",
                            minus: { draft.scheme = parts.adjusted(repMax: -1) },
                            plus: { draft.scheme = parts.adjusted(repMax: 1) })
            }
            StepperCell(title: "REPOS", value: draft.restSeconds.map(ProgramRow.clock) ?? "—",
                        minus: { draft.stepRest(-1) }, plus: { draft.stepRest(1) })
            StepperCell(title: "RIR CIBLE", value: ProgramRow.rirLabel(draft.rirMin, draft.rirMax) ?? "—",
                        minus: { draft.stepRIR(-1) }, plus: { draft.stepRIR(1) })
        }
    }
}

/// Repos après le tour du superset : stepper (pas de 15 s), écrit ~0,8 s après le dernier
/// appui sur les deux membres, puis relecture. Sans réglage, part du défaut de la Séance.
private struct SupersetRestEditor: View {
    @ObservedObject var vm: ProgrammeViewModel
    let seance: String
    let unit: RowUnit
    @State private var value: Int?
    @State private var sent: Int?

    init(vm: ProgrammeViewModel, seance: String, unit: RowUnit) {
        self.vm = vm
        self.seance = seance
        self.unit = unit
        _value = State(initialValue: unit.supersetRest)
    }

    private var isDirty: Bool { value != unit.supersetRest && value != sent }

    private func step(_ direction: Int) {
        let base = value ?? SupersetRest.defaultSeconds
        value = min(max(base + direction * RowDraft.restStep, RowDraft.restStep), RowDraft.restMax)
    }

    private func send() {
        let seconds = value
        sent = seconds
        Task {
            if !(await vm.setSupersetRest(seance, unit, seconds: seconds)) { value = unit.supersetRest; sent = nil }
        }
    }

    var body: some View {
        StepperCell(title: "REPOS APRÈS LE TOUR",
                    value: ProgramRow.clock(value ?? SupersetRest.defaultSeconds) + (value == nil ? " (défaut)" : ""),
                    minus: { step(-1) }, plus: { step(1) })
            .task(id: value) {
                guard isDirty else { return }
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled, isDirty else { return }
                send()
            }
            .onChange(of: unit.supersetRest) { _, newValue in
                value = newValue
                sent = nil
            }
            .onDisappear { if isDirty { send() } }
    }
}

private struct StepperCell: View {
    let title: String
    let value: String
    let minus: () -> Void
    let plus: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.appCaption.weight(.bold))
                .tracking(1)
                .foregroundColor(.appTextSecondary)
            HStack(spacing: 0) {
                Button(action: minus) {
                    Image(systemName: "minus").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                Text(value)
                    .font(.appHeadline.weight(.bold))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                Button(action: plus) {
                    Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            .foregroundColor(.appTextPrimary)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.appSurfaceInset))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.capitalized)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: plus()
            case .decrement: minus()
            @unknown default: break
            }
        }
    }
}

private struct SessionRowCard: View {
    let row: ProgramRow
    let badge: String?
    let bonus: Bool
    let cycle: RirRamp.Cycle?
    /// Playlist (Lecteur) : numéro de piste dans la séance. nil = pas de numéro.
    var trackNumber: Int? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.appLabel)
                .foregroundColor(.appTextSecondary)
                .accessibilityHidden(true)
            if let trackNumber {
                Text(String(format: "%02d", trackNumber))
                    .font(.themeNumber(15))
                    .foregroundColor(.appTextSecondary)
                    .accessibilityLabel("Piste \(trackNumber)")
            }
            if let badge {
                Text(badge)
                    .font(.appLabel.weight(.heavy))
                    .foregroundColor(.forge)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.exercise)
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                Text(row.summary(cycle: cycle))
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bonus ? Color.clear : Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: .appCardRadius))
        .overlay {
            if bonus {
                RoundedRectangle(cornerRadius: .appCardRadius)
                    .strokeBorder(Color.appSeparator, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Playlist (Lecteur) : pochette d'album d'une séance — écran encastré et disque. Décoratif.
private struct PlaylistAlbumCover: View {
    var body: some View {
        Image(systemName: "opticaldisc.fill")
            .font(.system(size: 26))
            .foregroundColor(.appTextPrimary)
            .frame(width: 48, height: 48)
            .background(Color.appSurfaceInset, in: RoundedRectangle(cornerRadius: AppTheme.shared.identity.fieldRadius))
            .overlay { ThemeBevelView(bevel: AppTheme.shared.identity.button.bevel, pressed: true,
                                      cornerRadius: AppTheme.shared.identity.fieldRadius) }
            .accessibilityHidden(true)
    }
}

// MARK: - Models

struct SeanceName: Identifiable {
    let id: String   // id == seance name
}

struct ExerciseTarget: Identifiable {
    var id: String { "\(seance)/\(exercise)" }
    let seance: String
    let exercise: String
    let scheme: String
    var lastWeight: Double? = nil
    var lastReps: String? = nil
    var lastDate: String? = nil
}

// MARK: - Sélecteur unique (C6) — GET /api/exercise_picker, textes rédigés par le serveur

struct ExercisePickerResponse: Decodable {
    struct Target: Decodable { let title: String; let muscles: [String] }
    struct Item: Decodable, Hashable {
        let id: String?; let name: String; let subtitle: String; let reason: String?
        let present: Bool; let scheme: String?; let aliases: [String]
    }
    struct Section: Decodable, Hashable { let key: String; let title: String; let items: [Item] }
    let target: Target
    let sections: [Section]

    static func decode(_ data: Data) throws -> ExercisePickerResponse {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(ExercisePickerResponse.self, from: data)
    }

    /// Recherche : nom ou alias dans « Tout le catalogue », insensible à la casse et aux accents.
    func search(_ query: String) -> [Item] {
        (sections.first { $0.key == "all" }?.items ?? []).filter { item in
            ([item.name] + item.aliases).contains { $0.localizedStandardContains(query) }
        }
    }

    /// Prescription posée à l'ajout, par nom (la même pour toutes les sections).
    func scheme(for name: String) -> String? {
        sections.lazy.flatMap(\.items).first { $0.name == name }?.scheme
    }
}

/// Seul sélecteur d'exercices de l'app : ajouter (programme, séance en cours, bonus) et remplacer.
/// La sémantique de chaque appelant (programme vs séance seule) reste dans son callback.
struct ExercisePickerSheet: View {
    enum Context: String { case programme, active, bonus }
    let context: Context
    /// Id de la séance du programme ; requis hors bonus (le serveur renvoie 400 sinon).
    let sessionId: String?
    var replaceId: String? = nil
    var singleSelection = false
    var onCreateVariant: (() -> Void)? = nil
    /// [(nom, prescription)] dans l'ordre alphabétique.
    let onPick: ([(String, String)]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var response: ExercisePickerResponse?
    @State private var loadError: String?
    @State private var query = ""
    @State private var selected: Set<String> = []
    @State private var confirmDiscard = false
    @State private var pickError: String?

    private var isDirty: Bool { !selected.isEmpty }

    private var ctaLabel: String {
        if singleSelection { return selected.first.map { "Remplacer par \($0)" } ?? "Choisis un exercice" }
        switch selected.count {
        case 0: return "Ajouter des exercices"
        case 1: return "Ajouter 1 exercice"
        default: return "Ajouter \(selected.count) exercices"
        }
    }

    private func toggle(_ name: String) {
        if singleSelection { selected = selected.contains(name) ? [] : [name]; return }
        if selected.contains(name) { selected.remove(name) } else { selected.insert(name) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                if let response {
                    VStack(spacing: 0) {
                        searchBar
                        list(response)
                    }
                } else if let loadError {
                    ErrorBannerView(error: loadError, onRetry: { Task { await load() } }, onDismiss: {})
                        .padding(16)
                } else {
                    ProgressView().tint(Color.forge)
                }
            }
            .themeNavigationTitle(response?.target.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if isDirty { confirmDiscard = true } else { dismiss() } } label: {
                        Text("Annuler").fixedSize()
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomCTA }
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Abandonner la saisie ?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Abandonner", role: .destructive) { dismiss() }
                Button("Continuer", role: .cancel) {}
            } message: {
                Text("Les exercices cochés seront perdus.")
            }
        }
        .task { await load() }
    }

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundColor(.appTextSecondary)
            TextField("Rechercher un exercice…", text: $query).foregroundColor(.appTextPrimary)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.appTextSecondary)
                }
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(10)
        .background(Color.appCard)
        .cornerRadius(10)
        .padding(.horizontal, .appPagePadding)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func list(_ r: ExercisePickerResponse) -> some View {
        List {
            if query.isEmpty {
                ForEach(r.sections.filter { !$0.items.isEmpty }, id: \.key) { section in
                    Section {
                        ForEach(section.items, id: \.self) { row($0) }
                    } header: {
                        Text(section.title).font(.appCaption.weight(.bold)).foregroundColor(.appTextSecondary)
                    }
                }
            } else {
                ForEach(r.search(query), id: \.self) { row($0) }
            }
            if let onCreateVariant {
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: onCreateVariant)
                } label: {
                    Label("Créer une variante", systemImage: "arrow.triangle.branch")
                        .font(.appLabel.weight(.semibold)).foregroundColor(Color.forge)
                        .frame(minHeight: 44)
                }
                .listRowBackground(Color.appCard)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private func row(_ item: ExercisePickerResponse.Item) -> some View {
        let isSelected = selected.contains(item.name)
        return Button { toggle(item.name) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                    Text(item.reason ?? item.subtitle).font(.appCaption).foregroundColor(.appTextSecondary)
                    if item.present {
                        Text("Déjà dans la séance").font(.appMicro.weight(.bold)).foregroundColor(Color.forge)
                    }
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isSelected ? Color.forge : .appTextSecondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.appCard)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var bottomCTA: some View {
        if let response {
            VStack(spacing: 0) {
                Divider().background(Color.appSeparatorSubtle)
                if let pickError {
                    Text(pickError).font(.appCaption).foregroundColor(.appTextSecondary)
                        .padding(.horizontal, .appPagePadding).padding(.top, 8)
                }
                PrimaryButton(title: ctaLabel, isDisabled: selected.isEmpty) {
                    // Prescription = celle du catalogue, jamais inventée : absente → échec visible.
                    let names = selected.sorted()
                    let missing = names.filter { (response.scheme(for: $0) ?? "").isEmpty }
                    guard missing.isEmpty else {
                        pickError = "Sans prescription : \(missing.joined(separator: ", ")). Complète la fiche."
                        return
                    }
                    onPick(names.map { ($0, response.scheme(for: $0)!) })
                    dismiss()
                }
                .padding(.horizontal, .appPagePadding)
                .padding(.vertical, 10)
            }
            .background(Color.appCard)
        }
    }

    static func url(context: Context, sessionId: String?, replaceId: String?) -> URL? {
        var c = URLComponents(string: "\(APIConfig.base)/api/exercise_picker")
        c?.queryItems = [URLQueryItem(name: "context", value: context.rawValue)]
            + (sessionId.map { [URLQueryItem(name: "session_id", value: $0)] } ?? [])
            + (replaceId.map { [URLQueryItem(name: "replace_id", value: $0)] } ?? [])
        return c?.url
    }

    private func load() async {
        guard let url = Self.url(context: context, sessionId: sessionId, replaceId: replaceId) else { return }
        do {
            let (data, resp) = try await URLSession.authed.data(from: url)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                loadError = msg ?? "Sélecteur indisponible — réessaie."
                return
            }
            response = try ExercisePickerResponse.decode(data)
            loadError = nil
        } catch {
            loadError = LoadError.from(error)?.message ?? "Sélecteur indisponible — réessaie."
        }
    }
}

// MARK: - Edit Scheme Sheet

struct EditSchemeSheet: View {
    let target: ExerciseTarget
    let onSave: (String, String) -> Void  // (newName, newScheme)

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var units = UnitSettings.shared
    @State private var name: String = ""
    @State private var scheme: String = ""
    @State private var initialName: String = ""
    @State private var initialScheme: String = ""
    @State private var confirmDiscard = false
    @State private var confirmRename = false

    /// Même règle que le volume : « séries x reps » lisible, sinon enregistrement refusé.
    private var schemeIsValid: Bool { TrainingDoctrine.setCount(in: scheme) != nil }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && schemeIsValid }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    private func save() {
        guard !trimmedName.isEmpty, schemeIsValid else { return }
        onSave(trimmedName, scheme)
        dismiss()
    }
    private var isDirty: Bool { name != initialName || scheme != initialScheme }

    private var lastLogLabel: String? {
        guard let w = target.lastWeight else { return nil }
        let wStr = units.format(w, decimals: 0)
        if let r = target.lastReps, !r.isEmpty {
            return "\(wStr) × \(r)"
        }
        return wStr
    }

    private var lastDateLabel: String? {
        guard let dt = target.lastDate, !dt.isEmpty else { return nil }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        guard let date = fmt.date(from: dt) else { return dt }
        let days = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
        if days == 0 { return "aujourd'hui" }
        if days == 1 { return "hier" }
        return "il y a \(days) j"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg
                    .ignoresSafeArea()
                    .onTapGesture { hideKeyboard() }
                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Nom de l'exercice")
                            .font(.appCaption.weight(.bold))
                            .tracking(1)
                            .foregroundColor(Color.appTextSecondary)
                            .padding(.horizontal)
                        TextField("Nom", text: $name)
                            .font(.appHeadline.weight(.regular))
                            .foregroundColor(.appTextPrimary)
                            .padding()
                            .background(Color.appCard)
                            .cornerRadius(10)
                            .padding(.horizontal)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Schéma de sets/reps")
                            .font(.appCaption.weight(.bold))
                            .tracking(1)
                            .foregroundColor(Color.appTextSecondary)
                            .padding(.horizontal)
                        TextField("ex: 4x6-8", text: $scheme)
                            .font(.appHeadline.weight(.regular))
                            .foregroundColor(.appTextPrimary)
                            .padding()
                            .background(Color.appCard)
                            .cornerRadius(10)
                            .padding(.horizontal)
                        if !scheme.isEmpty && !schemeIsValid {
                            Text("Format non reconnu. Attendu : séries x reps, ex. 4x6-8 ou 3x30s.")
                                .font(.appCaption)
                                .foregroundColor(.appDanger)
                                .padding(.horizontal)
                        }
                    }

                    // Dernier log
                    if let logLabel = lastLogLabel {
                        HStack(spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.appCaption)
                                .foregroundColor(Color.appTextSecondary)
                            Text("Dernier : \(logLabel)")
                                .font(.appCaption.weight(.medium))
                                .foregroundColor(Color.appTextSecondary)
                            if let dateLabel = lastDateLabel {
                                Text("· \(dateLabel)")
                                    .font(.appCaption)
                                    .foregroundColor(Color.appTextSecondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal)
                    }

                    // Suggestions rapides
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["3x5", "4x5-7", "3x8-10", "4x8-10", "3x10-12", "4x12-15", "3x15"], id: \.self) { s in
                                Button { scheme = s } label: {
                                    Text(s)
                                        .font(.appCaption.weight(.medium))
                                        .foregroundColor(scheme == s ? .onAccent : .appOnSurface)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(scheme == s ? Color.forge : Color.appCard)
                                        .cornerRadius(20)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }

                    Spacer()
                }
                .padding(.top, 24)
            }
            .themeNavigationTitle("Modifier l'exercice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }.foregroundColor(Color.appTextSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        // Un renommage touche le catalogue entier : confirmation obligatoire.
                        if trimmedName != initialName { confirmRename = true } else { save() }
                    }
                    .foregroundColor(canSave ? Color.forge : Color.appTextSecondary)
                    .disabled(!canSave)
                }
            }
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Abandonner la saisie ?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Abandonner", role: .destructive) { dismiss() }
                Button("Continuer", role: .cancel) {}
            } message: {
                Text("Les valeurs saisies seront perdues.")
            }
            .alert("Renommer partout ?", isPresented: $confirmRename) {
                Button("Renommer partout", role: .destructive) { save() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("« \(initialName) » deviendra « \(trimmedName) ». Cela renomme l'exercice dans tout le catalogue et dans toutes les séances.")
            }
        }
        .onAppear {
            name = target.exercise
            scheme = target.scheme
            initialName = target.exercise
            initialScheme = target.scheme
        }
    }
}

// MARK: - Planning (Week Pills + Day Session Cards)

private enum DayMoment {
    case am, pm
    var color: Color { self == .am ? .forge : .statusBlue }
    var label: String { self == .am ? "AM" : "PM" }
    var icon: String  { self == .am ? "sun.max.fill" : "moon.stars.fill" }
    var spokenLabel: String { self == .am ? "Matin" : "Soir" }
}

/// Écran Semaine (lot 5) : une ligne par créneau. Pastille jour/date (aujourd'hui
/// accentué), séance sans jour, « N exercices », coche « Faite » (jour passé fait),
/// étiquette « Cette semaine » (changement daté), bouton déplacer 44 pt.
private struct WeekScreenRow: View {
    let row: WeekRow
    let onMove: (() -> Void)?
    let onChoose: () -> Void

    private var title: String { row.session.map { SessionNameFormat.display($0) } ?? "Repos" }
    private var dayNumber: String { String(Int(row.date.suffix(2)) ?? 0) }

    var body: some View {
        HStack(spacing: 12) {
            if row.canChoose {
                Button(action: onChoose) {
                    HStack(spacing: 12) {
                        summary
                        Image(systemName: "chevron.right")
                            .font(.appCaption.weight(.semibold))
                            .foregroundColor(.appTextSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityText)
                .accessibilityHint("Choisir une autre séance ou un repos")
            } else {
                summary
            }
            if row.canMove, let onMove {
                Button(action: onMove) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.forge)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Déplacer \(title)")
            }
        }
        .padding(.vertical, 6)
        .opacity(row.isPast && !row.isDone ? 0.55 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityText)
    }

    /// Pastille du jour, séance, coche : contenu de la ligne (bouton « Choisir la séance » si modifiable).
    @ViewBuilder
    private var summary: some View {
        VStack(spacing: 0) {
            Text(row.day.uppercased()).font(.appMicro.weight(.bold))
            Text(dayNumber).font(.appLabel.weight(.semibold)).monospacedDigit()
        }
        .frame(width: 44, height: 44)
        .foregroundColor(row.isToday ? .forge : .appTextPrimary)
        .background((row.isToday ? Color.forge : Color.appTextSecondary).opacity(row.isToday ? 0.15 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .opacity(row.evening ? 0 : 1)       // soir : même jour, pastille non répétée
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if row.evening {
                    Image(systemName: "moon.stars.fill").font(.appCaption).foregroundColor(.statusBlue)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(row.session == nil ? .appTextSecondary : .appTextPrimary)
                    .lineLimit(1)
                if row.isModifiedThisWeek {
                    Text("Cette semaine")
                        .font(.appMicro.weight(.bold))
                        .foregroundColor(.forge)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.forge.opacity(0.12))
                        .cornerRadius(5)
                }
            }
            if row.session != nil, let count = row.exerciseCount {
                Text("\(count) exercice\(count > 1 ? "s" : "")")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
            }
        }
        Spacer(minLength: 8)
        if row.isDone {
            Label("Faite", systemImage: "checkmark.circle.fill")
                .font(.appCaption.weight(.semibold))
                .foregroundColor(.appSuccess)
        }
    }

    private var accessibilityText: String {
        let day = ProgrammeViewModel.dayNamesFR[row.day] ?? row.day
        var parts = ["\(day.capitalized) \(dayNumber)\(row.evening ? ", soir" : "")", title]
        if row.isToday { parts.append("aujourd'hui") }
        if row.isModifiedThisWeek { parts.append("modifié cette semaine") }
        if row.isDone { parts.append("faite") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Feuilles Semaine (lot 5) : fermeture ×, lignes compactes 44 pt, action en bas
// après l'aperçu. Mise en page maîtrisée (pas de Form : hauteurs de ligne imprévisibles).

private struct WeekSheetScaffold<Content: View>: View {
    let title: String
    let actionTitle: String
    let actionEnabled: Bool
    let isSaving: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: .appSectionSpacing) { content() }
                    .padding(.horizontal, .appPagePadding)
                    .padding(.vertical, 16)
            }
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: actionTitle, isLoading: isSaving, isDisabled: !actionEnabled, action: action)
                    .padding(.horizontal, .appPagePadding)
                    .padding(.vertical, 8)
                    .background(Color.appBg.opacity(0.95))
            }
            .themeNavigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.appTextPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Annuler")
                }
            }
        }
    }
}

private func weekSheetSection<Content: View>(_ title: String, footer: String? = nil,
                                             @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title.uppercased())
            .font(.appCaption.weight(.bold))
            .foregroundColor(.appTextSecondary)
        VStack(spacing: 2) { content() }
            .padding(6)
            .glassCard()
        if let footer {
            Text(footer).font(.appCaption).foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Ligne de choix compacte : coche + accent si choisie ; mention courte si indisponible.
private struct WeekChoiceRow: View {
    let title: String
    let detail: String
    let selected: Bool
    var blockedReason: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.appLabel.weight(selected ? .bold : .regular))
                    .foregroundColor(selected ? .forge : .appTextPrimary)
                Text(detail)
                    .font(.appLabel)
                    .foregroundColor(.appTextSecondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let blockedReason {
                    Text(blockedReason).font(.appCaption).foregroundColor(.appTextSecondary)
                } else if selected {
                    Image(systemName: "checkmark").font(.appLabel.weight(.bold)).foregroundColor(.forge)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(selected ? Color.forge.opacity(0.12) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blockedReason != nil)
        .opacity(blockedReason == nil ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail, blockedReason].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Feuille « Déplacer <séance> » : jour cible (indisponibles avec leur raison), aperçu
/// juste sous la liste dès qu'un jour est choisi, portée (« Cette semaine seulement » par
/// défaut), puis « Déplacer » (actif seulement avec un jour choisi). Jamais optimiste.
private struct MoveSessionSheet: View {
    @ObservedObject var vm: ProgrammeViewModel
    let row: WeekRow
    @Environment(\.dismiss) private var dismiss
    @State private var target: String?
    @State private var scope: MoveScope = .default
    @State private var isSaving = false
    @State private var failed = false

    private var name: String { SessionNameFormat.display(row.session ?? "") }

    var body: some View {
        WeekSheetScaffold(title: "Déplacer \(name)", actionTitle: "Déplacer",
                          actionEnabled: target != nil, isSaving: isSaving, action: save) {
            weekSheetSection("Vers quel jour ?") {
                ForEach(vm.currentWeekDays, id: \.date) { day in
                    let session = vm.displayedSession(day: day, evening: row.evening)
                    WeekChoiceRow(title: (ProgrammeViewModel.dayNamesFR[day.day] ?? day.day).capitalized,
                                  detail: session.map { SessionNameFormat.display($0) } ?? "Repos",
                                  selected: target == day.date,
                                  blockedReason: vm.moveTargetBlock(for: row, day: day)) { target = day.date }
                }
            }
            if let target {
                Text(vm.movePreview(from: row, to: target))
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, .appCardInsetH)
                    .padding(.vertical, 12)
                    .glassCard()
                    .accessibilityLabel("Aperçu : \(vm.movePreview(from: row, to: target))")
            }
            weekSheetSection("Portée") {
                scopeOption(.thisWeek, title: "Cette semaine seulement", detail: nil)
                scopeOption(.allWeeks, title: "Toutes les semaines",
                            detail: "Modifie ton programme de façon permanente.")
            }
            if failed, let message = vm.mutationError {
                Text(message).font(.appLabel).foregroundColor(.appDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        guard let target else { return }
        isSaving = true
        failed = false
        Task {
            let ok = await vm.move(from: row, to: target, allWeeks: scope == .allWeeks)
            isSaving = false
            if ok { dismiss() } else { failed = true }
        }
    }

    private func scopeOption(_ option: MoveScope, title: String, detail: String?) -> some View {
        Button { scope = option } label: {
            HStack(spacing: 10) {
                Image(systemName: scope == option ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(scope == option ? .forge : .appTextSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.appLabel).foregroundColor(.appTextPrimary)
                    if let detail {
                        Text(detail).font(.appCaption).foregroundColor(.statusOrange)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(scope == option ? [.isButton, .isSelected] : .isButton)
    }
}

/// « Choisir la séance » : feuille UNIQUE des écrans Semaine et Séance. Toutes les séances du
/// programme actif + « Repos », effet et doublon annoncés avant d'enregistrer. Jamais optimiste.
struct SessionChoiceSheet: View {
    let choice: SessionChoice
    /// Séance choisie (nil = repos) → nil si enregistré, sinon message d'échec.
    let save: (String?) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var picked: String?
    @State private var isSaving = false
    @State private var failure: String?

    var body: some View {
        WeekSheetScaffold(title: "Choisir la séance", actionTitle: "Enregistrer",
                          actionEnabled: picked != nil, isSaving: isSaving, action: submit) {
            // Effet annoncé en tête : visible sans défiler, quelle que soit la longueur de la liste.
            VStack(alignment: .leading, spacing: 6) {
                Text(picked.map { choice.preview($0) } ?? "Pour \(choice.dayLabel), cette semaine seulement.")
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                if let warning = picked.flatMap({ choice.duplicateWarning($0) }) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.appCaption)
                        .foregroundColor(.appWarning)
                }
                if let failure {
                    Text(failure).font(.appLabel).foregroundColor(.appDanger)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, .appCardInsetH)
            .padding(.vertical, 12)
            .glassCard()
            weekSheetSection("Séances du programme") {
                ForEach(choice.options, id: \.self) { option in
                    WeekChoiceRow(title: option == SessionChoice.rest ? option : SessionNameFormat.display(option),
                                  detail: "", selected: picked == option,
                                  blockedReason: option == (choice.current ?? SessionChoice.rest) ? "actuelle" : nil) {
                        picked = option
                        failure = nil
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func submit() {
        guard let picked else { return }
        isSaving = true
        failure = nil
        Task {
            failure = await save(picked == SessionChoice.rest ? nil : picked)
            isSaving = false
            if failure == nil { dismiss() }
        }
    }
}

/// « Décaler la semaine d'un jour » : aperçu serveur (dry_run) ; si la dernière séance
/// dépasse dimanche, choix de la séance à sauter, puis aperçu de la semaine résultante
/// AVANT « Décaler ». Cette semaine seulement ; « Rétablir » l'annule.
private struct ShiftWeekSheet: View {
    @ObservedObject var vm: ProgrammeViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var preview: ShiftWeekPreview?
    @State private var skip: String?
    @State private var loading = true
    @State private var isSaving = false
    @State private var failed = false

    var body: some View {
        WeekSheetScaffold(title: "Décaler la semaine", actionTitle: "Décaler",
                          actionEnabled: preview?.days != nil && !loading, isSaving: isSaving, action: save) {
            if let preview, preview.overflow {
                weekSheetSection("Quelle séance sauter ?",
                                 footer: "Ta dernière séance dépasse dimanche : choisis celle que tu sautes cette semaine.") {
                    ForEach(preview.candidates, id: \.date) { day in
                        WeekChoiceRow(title: (ProgrammeViewModel.dayNamesFR[day.day] ?? day.day).capitalized,
                                      detail: [day.morning, day.evening].compactMap { $0 }
                                          .map { SessionNameFormat.display($0) }.joined(separator: " + "),
                                      selected: skip == day.date) { choose(day.date) }
                    }
                }
            }
            if loading {
                ProgressView("Calcul de l'aperçu…").frame(maxWidth: .infinity, minHeight: 44)
            } else if let preview, preview.days != nil {
                let lines = vm.shiftPreviewLines(preview)
                weekSheetSection("Aperçu — cette semaine seulement") {
                    if lines.isEmpty {
                        Text("Aucun changement.").font(.appLabel).foregroundColor(.appTextSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 10)
                    }
                    ForEach(lines, id: \.self) { line in
                        Text(line).font(.appLabel).foregroundColor(.appTextPrimary)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .padding(.horizontal, 10)
                    }
                }
            }
            if failed, let message = vm.mutationError {
                Text(message).font(.appLabel).foregroundColor(.appDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .presentationDetents([.large])
        .task { await load(skip: nil) }
    }

    private func choose(_ date: String) {
        skip = date
        Task { await load(skip: date) }
    }

    private func load(skip: String?) async {
        loading = true
        failed = false
        let result = await vm.shiftWeekPreview(skip: skip)
        if let result { preview = result } else { failed = true }
        loading = false
    }

    private func save() {
        isSaving = true
        failed = false
        Task {
            let ok = await vm.shiftWeek(skip: skip)
            isSaving = false
            if ok { dismiss() } else { failed = true }
        }
    }
}

/// Barre semaine unifiée : 7 pills en une seule rangée, 2 indicateurs
/// AM (forge) + PM (statusBlue) par pill, un point discret sous les
/// indicateurs pour aujourd'hui. Jour actif = anneau forge + fond teinté.
/// Aucun texte pivoté, aucun blob marron. Tap = sélection uniquement.
private struct WeekPillsCard: View {
    let schedule: [String: String]
    let eveningSchedule: [String: String]
    let dayNames: [String]
    let todayDayName: String
    @Binding var selectedDay: String

    private static let spokenDayNames: [String: String] = [
        "Lun": "Lundi", "Mar": "Mardi", "Mer": "Mercredi", "Jeu": "Jeudi",
        "Ven": "Vendredi", "Sam": "Samedi", "Dim": "Dimanche"
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(dayNames, id: \.self) { day in
                pill(for: day)
            }
        }
        .padding(12)
        .glassCard()
    }

    @ViewBuilder
    private func pill(for day: String) -> some View {
        let isSelected = day == selectedDay
        let isToday    = day == todayDayName
        let hasAM      = (schedule[day] ?? "Repos") != "Repos"
        let hasPM      = eveningSchedule[day] != nil

        Button {
            selectedDay = day
        } label: {
            VStack(spacing: 6) {
                Text(day.uppercased())
                    .font(.appMicro.weight(.bold))
                    .tracking(0.5)
                    .foregroundColor(isSelected ? .appOnSurface : Color.appTextSecondary)
                HStack(spacing: 4) {
                    Circle().fill(Color.forge).frame(width: 5, height: 5)
                        .opacity(hasAM ? 1 : 0.15)
                    Circle().fill(Color.statusBlue).frame(width: 5, height: 5)
                        .opacity(hasPM ? 1 : 0.15)
                }
                // Signal aujourd'hui = point discret (le libellé "AUJOURD'HUI"
                // vit sur le header unique du jour sélectionné sous le strip).
                Circle().fill(Color.forge).frame(width: 3, height: 3)
                    .opacity(isToday ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isSelected ? Color.forge.opacity(0.12) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.forge : Color.clear, lineWidth: 1.5)
            )
            .cornerRadius(10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(Self.spokenDayNames[day] ?? day). "
            + "Matin \(hasAM ? "assigné" : "non assigné"). "
            + "Soir \(hasPM ? "assigné" : "non assigné")."
        )
        .accessibilityValue(
            isToday
                ? (isSelected ? "Aujourd’hui, sélectionné" : "Aujourd’hui")
                : (isSelected ? "Sélectionné" : "")
        )
    }
}

/// Row d'assignation compacte propre à Structure. Le contenu détaillé reste
/// dans SÉANCES : ici on choisit uniquement quand la séance est prévue.
private struct StructurePlanningSlotRow: View {
    let moment: DayMoment
    let seance: String?
    let exerciseCount: Int
    let sessionsList: [String]
    let onPick: (String?) -> Void

    @State private var showingChoices = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var displayedSessionName: String? {
        guard let seance else { return nil }
        return StructureSessionOption(id: seance).title
    }

    private var countLabel: String {
        exerciseCount == 1 ? "1 exercice" : "\(exerciseCount) exercices"
    }

    private var accessibilitySummary: String {
        guard let displayedSessionName else {
            return "\(moment.spokenLabel). Aucune séance assignée."
        }
        return "\(moment.spokenLabel). \(displayedSessionName). \(countLabel). Assigné."
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(moment.color.opacity(seance == nil ? 0.35 : 0.9))
                .frame(width: 3)

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Image(systemName: moment.icon)
                            .font(.appMicro.weight(.regular))
                        Text(moment.label)
                            .font(.appMicro.weight(.black))
                            .tracking(1)
                    }
                    .foregroundColor(moment.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(moment.color.opacity(0.12))
                    .cornerRadius(4)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayedSessionName ?? "Aucune séance")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(seance == nil ? .appTextSecondary : .appTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if seance != nil {
                            Text(countLabel)
                                .font(.appCaption)
                                .foregroundColor(.appTextSecondary)
                        }
                    }
                }
                .layoutPriority(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilitySummary)

                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                HStack(spacing: 0) {
                    assignmentButton
                    optionsMenu
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.appCard)
        .cornerRadius(.appCardRadius)
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .stroke(moment.color.opacity(seance == nil ? 0.12 : 0.28), lineWidth: 1)
        )
    }

    private var assignmentButton: some View {
        Button { showingChoices = true } label: {
            Text(seance == nil ? "Assigner" : "Changer")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(moment.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            seance == nil
                ? "Assigner une séance au créneau du \(moment.spokenLabel.lowercased())."
                : "Faire changer la séance du \(moment.spokenLabel.lowercased())."
        )
        .accessibilityIdentifier("structure-choose-\(moment.label.lowercased())")
        .sheet(isPresented: $showingChoices) {
            StructureSessionChoiceSheet(
                moment: moment.spokenLabel,
                sessions: sessionsList,
                selectedSession: seance,
                onPick: { onPick($0) }
            )
            .environment(\.dynamicTypeSize, dynamicTypeSize)
            .presentationDetents([.large])
        }
    }

    @ViewBuilder
    private var optionsMenu: some View {
        if seance != nil {
            Menu {
                Button(role: .destructive) {
                    onPick(nil)
                } label: {
                    Label("Vider ce créneau", systemImage: "xmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.appBody)
                    .foregroundColor(.appTextSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options du créneau \(moment.spokenLabel.lowercased()).")
        }
    }

}

/// Names remain the business identity, even when historical prefixes are hidden.
/// The historical prefix disambiguates otherwise identical display titles.
struct StructureSessionOption: Identifiable, Equatable {
    let id: String

    /// Préfixe retiré par la règle unique (« Lundi », « Lundi AM »), affiché en contexte
    /// pour départager deux séances au même titre.
    var context: String? {
        guard title != id else { return nil }
        let prefix = id.trimmingCharacters(in: .whitespacesAndNewlines).dropLast(title.count)
        let cleaned = prefix.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "—–-")))
        return cleaned.isEmpty ? nil : cleaned
    }

    var title: String { SessionNameFormat.display(id) }
}

/// The parent owns the assignment. This view only gates taps during dismissal;
/// it never stores a draft business selection or writes a schedule itself.
struct StructureSessionChoiceSheet: View {
    let moment: String
    let sessions: [String]
    let selectedSession: String?
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var didChoose = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(sessions.map { StructureSessionOption(id: $0) }) { option in
                        Button {
                            guard !didChoose else { return }
                            didChoose = true
                            // Existing synchronous parent callback: exactly one mutation.
                            // Server persistence and error feedback remain with the parent.
                            if option.id != selectedSession { onPick(option.id) }
                            dismiss()
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(option.title)
                                        .font(.body)
                                    if let context = option.context {
                                        Text(context)
                                            .font(.subheadline)
                                            .foregroundStyle(Color.appTextSecondary)
                                    }
                                    if option.id == selectedSession {
                                        Text("Sélection actuelle")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if option.id == selectedSession {
                                    Image(systemName: "checkmark")
                                        .accessibilityHidden(true)
                                }
                            }
                            .foregroundStyle(.primary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(didChoose)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(option.id == selectedSession ? .isSelected : [])
                        .accessibilityIdentifier("structure-session-\(option.id)")
                    }
                    if sessions.isEmpty {
                        Text("Aucune séance disponible dans ce programme.")
                    }
                } header: {
                    Text("Créneau du \(moment.lowercased())")
                }
            }
            .themeNavigationTitle("Choisir une séance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                        .accessibilityIdentifier("structure-choice-cancel")
                }
            }
        }
    }
}

// MARK: - Create Seance Sheet

struct CreateSeanceSheet: View {
    let onCreate: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirmDiscard = false
    @State private var hasSubmitted = false

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }
    private var isDirty: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                VStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("NOM DE LA SÉANCE")
                            .font(.appCaption.weight(.bold))
                            .tracking(1)
                            .foregroundColor(Color.appTextSecondary)
                            .padding(.horizontal)
                        TextField("ex: Upper A, Core, Mobility…", text: $name)
                            .font(.appHeadline.weight(.regular))
                            .foregroundColor(.appTextPrimary)
                            .padding()
                            .background(Color.appCard)
                            .cornerRadius(10)
                            .padding(.horizontal)
                    }

                    // Quick name chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["Upper A", "Upper B", "Lower A", "Lower B", "Core", "Mobility", "Full Body", "Cardio"], id: \.self) { preset in
                                Button { name = preset } label: {
                                    Text(preset)
                                        .font(.appCaption.weight(.medium))
                                        .foregroundColor(name == preset ? .onAccent : .appOnSurface)
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .background(name == preset ? Color.forge : Color.appCard)
                                        .cornerRadius(20)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }

                    Spacer()
                }
                .padding(.top, 24)
            }
            .themeNavigationTitle("Nouvelle séance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }.foregroundColor(Color.appTextSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Créer") {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty else { return }
                        hasSubmitted = true
                        onCreate(trimmed)
                        dismiss()
                    }
                    .foregroundColor(canSave ? Color.forge : Color.appTextSecondary)
                    .disabled(!canSave || hasSubmitted)
                }
            }
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Abandonner la saisie ?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Abandonner", role: .destructive) { dismiss() }
                Button("Continuer", role: .cancel) {}
            } message: {
                Text("Les valeurs saisies seront perdues.")
            }
        }
    }
}

/// Barre de volume (lot 7) : fond, zone utile MEV → MAV, séries prévues, repère des faites.
private struct VolumeBar: View {
    let layout: VolumeBarLayout
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let zoneStart = width * (layout.zone?.lowerBound ?? 0)
            let zoneWidth = width * ((layout.zone?.upperBound ?? 0) - (layout.zone?.lowerBound ?? 0))
            let tick = min(max(width * layout.done - 1, 0), max(width - 2, 0))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.appTextSecondary.opacity(0.12)).frame(height: 6)
                if layout.zone != nil {
                    Capsule().fill(Color.appTextSecondary.opacity(0.35))
                        .frame(width: zoneWidth, height: 6)
                        .offset(x: zoneStart)
                }
                Capsule().fill(color).frame(width: width * layout.planned, height: 6)
                Rectangle().fill(Color.appTextPrimary).frame(width: 2, height: 12).offset(x: tick)
            }
            .frame(height: 12)
        }
        .frame(height: 12)
    }
}
