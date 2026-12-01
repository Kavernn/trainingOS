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

// MARK: - Périodisation (source unique 5 phases)
// Une seule définition : cases, semaines, verbe, spec chiffrée, repos, pourquoi,
// short scheme, rôle badge. Tout consommateur (mesocycleCard, mesocycleRow,
// mesocycleActions) dérive d'ici.
fileprivate enum Phase: String, CaseIterable {
    case accumulation    = "Accumulation"
    case intensification = "Intensification"
    case force           = "Force"
    case peak            = "Peak"
    case deload          = "Deload"
    // .completed retiré (2026-11) : la décharge volontaire clôt le cycle —
    // plus d'auto-wrap calendaire. S11+ sans décharge = Peak prolongé.

    var weeks: ClosedRange<Int> {
        switch self {
        case .accumulation:    return 1...2
        case .intensification: return 3...4
        case .force:           return 5...8
        case .peak:            return 9...Int.max    // Peak prolongé après S10
        case .deload:          return 0...0           // jamais via `at(week:)` — backend only
        }
    }

    var verb: String {
        switch self {
        case .accumulation:    return "Empile le volume"
        case .intensification: return "Monte la charge"
        case .force:           return "Pousse tes charges"
        case .peak:            return "Vise le PR"
        case .deload:          return "Récupère"
        }
    }

    var scheme: String {
        switch self {
        case .accumulation:    return "4 × 10-12, 65-70% 1RM"
        case .intensification: return "4 × 6-8, 75-82% 1RM"
        case .force:           return "4-5 × 4-6, 82-90% 1RM"
        case .peak:            return "5 × 1-3, 90-95% 1RM"
        case .deload:          return "3 × 8-10, 55-65% 1RM"
        }
    }

    var shortScheme: String {
        switch self {
        case .accumulation:    return "4x11"
        case .intensification: return "4x7"
        case .force:           return "5x5"
        case .peak:            return "5x2"
        case .deload:          return "3x9"
        }
    }

    var rest: String {
        switch self {
        case .accumulation:    return "90s"
        case .intensification: return "2min"
        case .force:           return "3min"
        case .peak:            return "4min"
        case .deload:          return "90s"
        }
    }

    var why: String {
        switch self {
        case .accumulation:    return "Poser la base — préparer les tissus."
        case .intensification: return "Adapter le système nerveux."
        case .force:           return "Recruter les fibres, gagner du kilo."
        case .peak:            return "Test max, expression de la force."
        case .deload:          return "Vider la fatigue, préparer le prochain cycle."
        }
    }

    var badgeRole: BadgeRole {
        switch self {
        case .accumulation:    return .info
        case .intensification: return .warning
        case .force:           return .alert
        case .peak:            return .evening
        case .deload:          return .success
        }
    }

    var color: Color { badgeRole.color }

    var next: Phase {
        let all = Phase.allCases
        let i = all.firstIndex(of: self) ?? 0
        return all[(i + 1) % all.count]
    }

    /// Phase reçue du serveur (« accumulation », « deload »…) ; nil si inconnue.
    init?(serverKey: String) {
        guard let phase = Phase.allCases.first(where: { $0.rawValue.lowercased() == serverKey.lowercased() }) else { return nil }
        self = phase
    }
}

/// Hero du soir (onglet Programme) : PM planifiée, exos poussés seuls, ou rien.
enum EveningHero: Equatable {
    case planned(String), pushedOnly(Int), none
    static func resolve(eveningSchedule: String?, pushedCount: Int) -> EveningHero {
        if let name = eveningSchedule, !name.isEmpty, name != "Repos" { return .planned(name) }
        return pushedCount > 0 ? .pushedOnly(pushedCount) : .none
    }
}

struct ProgrammeView: View {
    // Toute donnée serveur + runtime mutation vit dans le VM (@Published). La vue
    // lit vm.xxx et écrit via bindings/setters directs. Seuls les états UI-LOCAL
    // (sheets, alerts, drag transitoire, clipboard @AppStorage, undo, périodisation)
    // restent ici.
    @StateObject private var vm = ProgrammeViewModel()
    @ObservedObject private var appTheme = AppTheme.shared
    // Sert au flush du delete-undo en attente si l'app quitte < 4 s
    // (cf. commitPendingDelete + .onChange(of: scenePhase)).
    @Environment(\.scenePhase) private var scenePhase

    private enum ProgrammeTab: String, CaseIterable, Identifiable {
        case today = "Aujourd'hui"
        case week = "Semaine"
        case structure = "Structure"
        var id: String { rawValue }
    }
    @State private var selectedTab: ProgrammeTab = .today
    @State private var expandedTodayCard: String? = nil
    @State private var showSeanceSoirSheet = false
    @State private var seance2ExosToday: Set<String> = []
    @State private var addTarget: SeanceName?
    @State private var editTarget: ExerciseTarget?
    @State private var showCreateSeance = false
    @State private var deleteSeanceTarget: String? = nil
    @State private var confirmDeleteSeance = false
    @State private var renameSeanceTarget: String? = nil
    @State private var renameSeanceName = ""
    @AppStorage("programme_clipboard")      private var clipboardData: String = "{}"
    @AppStorage("programme_clipboard_name") private var clipboardName: String = ""
    @State private var expandedWeekSlot: String? = nil

    private var clipboard: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(clipboardData.utf8))) ?? [:]
    }
    private func copySeance(name: String, exercises: [String: String]) {
        if let d = try? JSONEncoder().encode(exercises), let s = String(data: d, encoding: .utf8) {
            clipboardData = s
            clipboardName = name
            triggerNotificationFeedback(.success)
        }
    }
    private func pasteSeance(into seance: String) {
        let pasted = clipboard
        guard !pasted.isEmpty else { return }
        clipboardData = "{}"
        clipboardName = ""
        // Affichage conditionné au succès serveur, exercice par exercice (addExercises).
        Task { await vm.addExercises(seance: seance, exercises: pasted.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }) }
    }

    // MARK: - Périodisation : semaine et phase viennent du serveur (vm.mesocycle,
    // horloge unique) ; l'enum Phase ne sert plus qu'aux textes affichés.
    private var serverPhase: Phase? { vm.mesocycle?.cycle.flatMap { Phase(serverKey: $0.phase) } }

    // Accordion Structure : une seule séance dépliée à la fois. nil = tout replié
    // (défaut). Rempli par tap header, ou auto après createSeance pour amener
    // Vince direct sur la nouvelle carte + AddExerciseSheet.
    @State private var expandedSeance: String? = nil

    struct UndoDeleteItem {
        let seance: String
        let name: String
        let scheme: String
        let orderIndex: Int
    }
    @State private var undoDeleteItem: UndoDeleteItem? = nil
    @State private var undoDeleteTask: Task<Void, Never>? = nil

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

    private func isScheduledThisWeek(_ s: String) -> Bool {
        guard vm.selectedProgramId == vm.activeProgramId else { return false }
        return vm.schedule.values.contains(s) || vm.eveningSchedule.values.contains(s)
    }

    private var isSelectedProgramActive: Bool {
        !vm.selectedProgramId.isEmpty && vm.selectedProgramId == vm.activeProgramId
    }

    private var expectedVisibleProgramId: String {
        selectedTab == .structure ? vm.selectedProgramId : vm.activeProgramId
    }

    private var todaySessionName: String? {
        vm.plannedMorning(on: Date())
    }

    private var todayDateStr: String {
        DateFormatter.isoDate.string(from: Date())
    }

    private var activeProgrammeName: String {
        vm.programs.first { $0.id == vm.activeProgramId }?.name ?? ""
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
    private func assignAM(seance: String?) {
        guard isSelectedProgramActive else { return }
        let day = selectedDay
        Task { await vm.assignMorning(day: day, seance: seance) }
    }
    private func assignPM(seance: String?) {
        guard isSelectedProgramActive else { return }
        let day = selectedDay
        Task { await vm.assignEvening(day: day, seance: seance) }
    }

    // orderedSeances migré dans vm — computed sur vm.fullProgram + TrainingDoctrine.

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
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
                            case .today:     todayContent
                            case .week:      weekContent
                            case .structure: structureContent
                            }
                        }
                    }
                }

                // Undo toast
                if let item = undoDeleteItem {
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\"\(item.name)\" retiré du programme")
                                    .font(.appLabel)
                                    .foregroundColor(.appTextPrimary)
                                Text("L'inventaire n'est pas affecté")
                                    .font(.appCaption)
                                    .foregroundColor(.gray)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(item.name) retiré du programme. Annuler disponible.")
                            Spacer()
                            Button("Annuler") { undoDelete() }
                                .font(.appLabel.weight(.bold))
                                .foregroundColor(Color.forge)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityLabel("Annuler la suppression de \(item.name)")
                        }
                        .padding(.horizontal, .appCardInsetH).padding(.vertical, .appCardInsetV)
                        .glassCard()
                        .padding(.horizontal, .appPagePadding)
                        .padding(.bottom, fabBottomPadding)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: undoDeleteItem != nil)
                    .zIndex(10)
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
            .navigationTitle("Programme")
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
                                Text("Erreur réseau")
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
                        expandedSeance = name
                        addTarget = SeanceName(id: name)
                    }
                }
            }
            // Doctrine SeanceSoirView : toujours .fullScreenCover, jamais push
            // (voir la contrainte de présentation dans SeanceSoirView.swift).
            .fullScreenCover(isPresented: $showSeanceSoirSheet) {
                SeanceSoirView(sessionName: manualEveningSessionName)
            }
            .sheet(item: $addTarget) { sn in
                AddExerciseSheet(seance: sn.id, inventory: vm.inventory, inventorySchemes: vm.inventorySchemes, inventoryMuscleGroups: vm.inventoryMuscleGroups) { list in
                    Task { await vm.addExercises(seance: sn.id, exercises: list) }
                }
            }
            .sheet(item: $editTarget) { target in
                EditSchemeSheet(target: target) { newName, newScheme in
                    Task { await vm.editExercise(seance: target.seance, oldName: target.exercise, newName: newName, scheme: newScheme) }
                }
            }
            .alert(deleteSeanceTitle, isPresented: $confirmDeleteSeance) {
                Button("Supprimer", role: .destructive) {
                    if let target = deleteSeanceTarget {
                        Task { await vm.deleteSeance(name: target) }
                    }
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Tous les exercices de cette séance seront supprimés. Cette action est irréversible.")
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
            // ── Renommer séance (pas d'affichage optimiste : relecture serveur) ──
            .alert("Renommer la séance", isPresented: renameSeanceBinding) {
                TextField("Nom de la séance", text: $renameSeanceName)
                Button("Renommer") {
                    if let old = renameSeanceTarget {
                        let name = renameSeanceName
                        Task { await vm.renameSeance(old: old, new: name) }
                    }
                    renameSeanceTarget = nil
                }
                Button("Annuler", role: .cancel) { renameSeanceTarget = nil }
            } message: {
                Text("Le planning suit la séance renommée. L'historique garde l'ancien nom.")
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
            seance2ExosToday = APIService.shared.dashboard?.pushedToEvening ?? []
            // Reset synchrone AVANT le Task → applyJSON du refresh lira false.
            // Consolidé avec le loadData ici (au lieu de .task séparé) car
            // .task ne re-fire pas au retour d'onglet en TabView ; .onAppear si.
            // loadData(programId: nil) : à chaque réouverture, charge l'actif
            // serveur (cohérent avec reset). Une consultation en cours ne
            // survit pas à un aller-retour d'onglet — comportement voulu.
            vm.userDidSelect = false
            Task {
                await vm.loadData(programId: nil)
                await vm.loadSuggestions()
            }
        }
        .onDisappear { commitPendingDelete() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { commitPendingDelete() }
            else if selectedTab != .structure { Task { await vm.refreshActiveProgramme() } }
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
        // Rafraîchit inventory/inventorySchemes à l'ouverture d'AddExerciseSheet.
        // Résout le cas "exo fraîchement créé au catalogue absent du mapping local"
        // (racine du prefill scheme=nil et du muscle affiché par déduction).
        // Pattern budget : refresh au call site du bouton, pas d'infra de publisher.
        .onChange(of: addTarget?.id) { _, newId in
            guard newId != nil else { return }
            Task {
                await vm.loadData(programId: vm.selectedProgramId.isEmpty ? nil : vm.selectedProgramId)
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

    private var renameSeanceBinding: Binding<Bool> {
        Binding(
            get: { renameSeanceTarget != nil },
            set: { if !$0 { renameSeanceTarget = nil } }
        )
    }

    private var renameAlertBinding: Binding<Bool> {
        Binding(
            get: { renameProgramTarget != nil },
            set: { if !$0 { renameProgramTarget = nil } }
        )
    }

    private var deleteSeanceTitle: String  { "Supprimer \(deleteSeanceTarget ?? "") ?" }
    private var deleteProgramTitle: String { "Supprimer \(deleteProgramTarget?.name ?? "") ?" }
    private var deleteProgramNameMatches: Bool {
        guard let name = deleteProgramTarget?.name else { return false }
        return deleteProgramTypedName.trimmingCharacters(in: .whitespaces) == name
    }

    @ViewBuilder
    private func sessionCard(for seance: String) -> some View {
        // Binding proxy vers vm.fullProgram[seance] : la sous-vue reçoit un slice
        // du dict racine, écrit via setter. Publish sur mutation logique (add/delete/
        // edit) uniquement — pas de perte de focus car les sous-vues (Add/EditSheet)
        // ont leur propre @State pour la frappe.
        let exercisesBinding = Binding<[String: String]>(
            get: { self.vm.fullProgram[seance] ?? [:] },
            set: { self.vm.fullProgram[seance] = $0 }
        )
        let orderedNamesBinding = Binding<[String]>(
            get: {
                if let names = self.vm.exerciseOrder[seance] { return names }
                return self.vm.fullProgram[seance]?.keys.sorted() ?? []
            },
            set: { self.vm.exerciseOrder[seance] = $0 }
        )
        let pasteAction: Optional<() -> Void> = clipboard.isEmpty
            ? Optional<() -> Void>.none
            : Optional<() -> Void>.some({ self.pasteSeance(into: seance) })
        // Accordion single-open : ce binding traduit le tap header en toggle
        // dans expandedSeance (nil ↔ seance). Une seule carte dépliée à la fois.
        let expandedBinding = Binding<Bool>(
            get: { self.expandedSeance == seance },
            set: { open in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    self.expandedSeance = open ? seance : nil
                }
            }
        )
        EditableSeanceProgramCard(
            seance:       seance,
            exercises:    exercisesBinding,
            orderedNames: orderedNamesBinding,
            isExpanded:   expandedBinding,
            onAdd:        { addTarget = SeanceName(id: seance) },
            onEdit:       { ex, scheme in
                let w = vm.exerciseWeights[ex]
                editTarget = ExerciseTarget(seance: seance, exercise: ex, scheme: scheme, lastWeight: w?.weight, lastReps: w?.reps, lastDate: w?.date)
            },
            onDelete:     { ex in deleteWithUndo(seance: seance, exercise: ex) },
            onReorder:    { order, previous in Task { await vm.reorderExercises(seance: seance, order: order, previous: previous) } },
            onDeleteSeance: {
                deleteSeanceTarget = seance
                confirmDeleteSeance = true
            },
            onRenameSeance: {
                renameSeanceName = SessionNameFormat.display(seance)
                renameSeanceTarget = seance
            },
            onCopy:  { copySeance(name: seance, exercises: vm.fullProgram[seance] ?? [:]) },
            onPaste: pasteAction,
            isScheduled: isScheduledThisWeek(seance),
            isToday: seance == todaySessionName,
            seance2ExosToday: seance == todaySessionName ? seance2ExosToday : [],
            supersets:        vm.exerciseSupersets[seance] ?? [:],
            exerciseWeights:  vm.exerciseWeights,
            suggestions:      vm.programSuggestions[seance] ?? [:],
            inventoryPatterns: vm.inventoryPatterns,
            inventoryMuscleGroups: vm.inventoryMuscleGroups,
            inventoryOneRM:    vm.inventoryOneRM
        )
        .padding(.horizontal, .appPagePadding)
    }

    // MARK: – Undo delete (UI)
    //
    // Seuls handlers async encore en vue : delegate au VM après logique UI-locale.
    //  - deleteWithUndo : delete local optimiste + task 4s → vm.deleteExercise.
    //  - undoDelete : cancel task + restore local, zéro POST.
    //  - pasteSeance (plus haut) : clipboard @AppStorage → vm.addExercises.

    /// Flush immédiat du delete-undo en attente : cancel le Task différé et
    /// POST tout de suite. Anti-double-POST par construction : le Task original,
    /// s'il se réveille après cancel, voit `!Task.isCancelled == false` et
    /// return (cf. sleep+guard L637-642). Idempotent : 2e invocation quasi-
    /// simultanée voit undoDeleteItem=nil et no-op.
    ///
    /// Appelé depuis 3 sites :
    ///  - deleteWithUndo (nouveau delete pendant qu'un précédent attend)
    ///  - .onDisappear (l'onglet Programme quitte)
    ///  - .onChange(of: scenePhase) quand phase ≠ .active (app background/inactive)
    private func commitPendingDelete() {
        guard let item = undoDeleteItem else { return }
        undoDeleteTask?.cancel()
        undoDeleteTask = nil
        undoDeleteItem = nil
        Task { await vm.deleteExercise(seance: item.seance, exercise: item.name, scheme: item.scheme, orderIndex: item.orderIndex) }
    }

    /// Delete local optimiste + POST tardif via Task { sleep 4s }. Le cancel
    /// (undoDelete) restaure l'état local ET annule le task avant le POST — zéro
    /// trafic serveur si annulé dans les 4s.
    private func deleteWithUndo(seance: String, exercise: String) {
        // Commit any previous pending delete immediately
        commitPendingDelete()
        // Snapshot for undo
        let idx = vm.exerciseOrder[seance]?.firstIndex(of: exercise) ?? 0
        let scheme = vm.fullProgram[seance]?[exercise] ?? ""
        // Optimistic local removal
        vm.fullProgram[seance]?.removeValue(forKey: exercise)
        vm.exerciseOrder[seance]?.removeAll { $0 == exercise }
        // Show undo toast
        withAnimation { undoDeleteItem = UndoDeleteItem(seance: seance, name: exercise, scheme: scheme, orderIndex: idx) }
        // Auto-commit after 4 s
        undoDeleteTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await vm.deleteExercise(seance: seance, exercise: exercise, scheme: scheme, orderIndex: idx)
            await MainActor.run { withAnimation { undoDeleteItem = nil } }
        }
    }

    private func undoDelete() {
        guard let item = undoDeleteItem else { return }
        undoDeleteTask?.cancel()
        undoDeleteTask = nil
        // Restore local state
        vm.fullProgram[item.seance, default: [:]][item.name] = item.scheme
        let idx = min(item.orderIndex, vm.exerciseOrder[item.seance]?.count ?? 0)
        vm.exerciseOrder[item.seance, default: []].insert(item.name, at: idx)
        withAnimation { undoDeleteItem = nil }
    }
    // MARK: - Direction B — tab helpers

    // Soir = planning soir uniquement (miroir de planner.sessions_for_date) : vide ou
    // Repos = aucune séance du soir, jamais le nom du matin.
    // Soir effectif (planning hebdo + changements datés), même résolution que Séance.
    private var manualEveningSessionName: String? {
        vm.plannedEvening(on: Date())
    }

    private var eveningHero: EveningHero {
        EveningHero.resolve(eveningSchedule: manualEveningSessionName, pushedCount: seance2ExosToday.count)
    }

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

    // MARK: - Tab Aujourd'hui

    private var todayContent: some View {
        ScrollView {
            if vm.fullProgram.isEmpty {
                emptyProgrammePlaceholder
            } else {
                VStack(spacing: .appSectionSpacing) {
                    heroMatin
                    heroSoir
                    volumeRow
                    mesocycleRow
                }
                .padding(.vertical, 16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            seance2ExosToday = APIService.shared.dashboard?.pushedToEvening ?? []
            await vm.refreshActiveProgramme()
        }
    }

    @ViewBuilder
    private var heroMatin: some View {
        if let name = todaySessionName {
            let displayedName = displaySessionName(name)
            heroCard(sessionName: name, source: .morning, badge: "MATIN", role: .info) {
                NavigationLink(destination: SeanceView()) {
                    heroCTA
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Commencer la séance du matin, \(displayedName).")
            }
        } else {
            restCard(text: "Repos aujourd'hui")
        }
    }

    @ViewBuilder
    private var heroSoir: some View {
        switch eveningHero {
        case .planned(let name):
            let displayedName = displaySessionName(name)
            heroCard(sessionName: name, source: .evening, badge: "SOIR", role: .evening) {
                Button {
                    showSeanceSoirSheet = true
                } label: {
                    heroCTA
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Commencer la séance du soir, \(displayedName).")
            }
        case .pushedOnly(let n):
            pushedHeroSoir(count: n)
        case .none:
            restCard(text: "Repos ce soir")
        }
    }

    // Hero SOIR sans PM planifiée : seulement si des exos ont été envoyés vers le soir
    // (pseudo-séance « Séance soir » côté serveur, seance_soir_data).
    @ViewBuilder
    private func pushedHeroSoir(count n: Int) -> some View {
        let subtitle = "\(n) exercice\(n > 1 ? "s" : "") envoyé\(n > 1 ? "s" : "") ce matin"
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                AppBadge("SOIR", role: .evening)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Séance soir").font(.appHero).foregroundColor(.appTextPrimary)
                    Text(subtitle).font(.appLabel).foregroundColor(.appTextSecondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Soir. Séance soir. \(subtitle).")
            Button {
                showSeanceSoirSheet = true
            } label: {
                heroCTA
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Commencer la séance du soir, \(subtitle).")
        }
        .padding(.horizontal, .appCardInsetH).padding(.vertical, .appCardInsetV)
        .glassCard()
        .padding(.horizontal, .appPagePadding)
    }

    private var heroCTA: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.fill")
            Text("COMMENCER")
        }
        .font(.appLabel.weight(.bold))
        .tracking(1.5)
        .foregroundColor(.onAccent)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Color.forge)
        .cornerRadius(.appCardRadius)
    }

    @ViewBuilder
    private func heroCard<Cta: View>(
        sessionName: String,
        source: DayComposerSource,
        badge: String,
        role: BadgeRole,
        @ViewBuilder cta: () -> Cta
    ) -> some View {
        let plan = vm.todayPlan(session: sessionName, source: source)
        let exercises = plan?.fullProgram[sessionName]?.mapValues(\.value) ?? [:]
        let displayedName = displaySessionName(sessionName)
        let savedOrder = plan?.exerciseOrder[sessionName] ?? []
        let ordered = savedOrder.filter { exercises[$0] != nil }
            + exercises.keys.filter { !savedOrder.contains($0) }.sorted()
        let isExpanded = expandedTodayCard == badge
        let visibleExercises = isExpanded ? ordered : Array(ordered.prefix(3))
        let remainingCount = max(exercises.count - 3, 0)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                AppBadge(badge, role: role)
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayedName).font(.appHero).foregroundColor(.appTextPrimary)
                    Text(exercisesCountLabel(exercises.count))
                        .font(.appLabel).foregroundColor(.appTextSecondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(badge.capitalized). \(displayedName). \(exercisesCountLabel(exercises.count)).")
            if plan == nil {
                Text("Actualiser pour charger la séance du jour.")
                    .font(.appLabel).foregroundColor(.appTextSecondary)
                cta()
            } else if exercises.isEmpty {
                Text("Aucun exercice programmé.")
                    .font(.appLabel).foregroundColor(.appTextSecondary)
                    .accessibilityHidden(true)
                Button {
                    if !vm.activeProgramId.isEmpty {
                        vm.userDidSelect = true
                        vm.selectedProgramId = vm.activeProgramId
                    }
                    withAnimation { selectedTab = .structure }
                } label: {
                    HStack(spacing: 6) {
                        Text("Voir dans Structure")
                        Image(systemName: "arrow.right")
                    }
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.forge)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                cta()
                VStack(spacing: 10) {
                    ForEach(visibleExercises, id: \.self) { ex in
                        if let scheme = exercises[ex] {
                            HStack {
                                Text(ex).font(.appBody).foregroundColor(.appTextPrimary)
                                Spacer()
                                Text(scheme).font(.appLabel.weight(.medium)).foregroundColor(.appTextSecondary)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(exercisePreviewAccessibilityLabel(visibleExercises, exercises: exercises))
                if exercises.count > 3 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandedTodayCard = isExpanded ? nil : badge
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(isExpanded ? "Réduire" : "Voir les \(remainingCount) autres")
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .accessibilityHidden(true)
                        }
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextSecondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        isExpanded
                            ? "Réduire la liste des exercices."
                            : "Voir les \(remainingCount) autres exercices."
                    )
                    .accessibilityValue(isExpanded ? "Déplié" : "Replié")
                    .accessibilityHint(
                        isExpanded
                            ? "Réduit le détail des exercices."
                            : "Ouvre le détail des exercices."
                    )
                }
            }
        }
        .padding(.horizontal, .appCardInsetH).padding(.vertical, .appCardInsetV)
        .glassCard()
        .padding(.horizontal, .appPagePadding)
    }

    private func restCard(text: String) -> some View {
        HStack(spacing: 12) {
            AppBadge("REPOS", role: .evening)
            Text(text).font(.appLabel).foregroundColor(.appTextSecondary)
            Spacer()
        }
        .padding(.horizontal, .appCardInsetH).padding(.vertical, .appCardInsetV)
        .glassCard()
        .padding(.horizontal, .appPagePadding)
    }

    private func exercisesCountLabel(_ count: Int) -> String {
        count == 0 ? "Aucun exercice" : "\(count) exercice\(count > 1 ? "s" : "")"
    }

    /// Affichage sans jour (règle unique SessionNameFormat). Les noms stockés et les
    /// clés restent inchangés pour les lookups, mutations et navigations.
    private func displaySessionName(_ session: String) -> String {
        SessionNameFormat.display(session)
    }

    private func exercisePreviewAccessibilityLabel(
        _ exerciseNames: [String],
        exercises: [String: String]
    ) -> String {
        let details = exerciseNames.compactMap { name in
            exercises[name].map { "\(name), \($0)" }
        }
        return "Exercices. \(details.joined(separator: ". "))."
    }

    private var volumeRow: some View {
        Button {
            withAnimation { selectedTab = .week }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "chart.bar.fill").foregroundColor(.forge)
                Text("Volume").font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                Spacer()
                if vm.weeklyVolume == nil {
                    // Pas de volume chargé : jamais de « OK » supposé.
                    Text("Indisponible").font(.appLabel).foregroundColor(.appTextSecondary)
                } else if vm.volumeAlerts.isEmpty {
                    Text("OK").font(.appLabel).foregroundColor(.appTextSecondary)
                    Image(systemName: "checkmark").foregroundColor(.appSuccess)
                } else {
                    AppBadge("\(vm.volumeAlerts.count) sous MEV", role: .warning)
                }
                Image(systemName: "chevron.right").foregroundColor(.appTextSecondary)
            }
            .frame(height: 44)
            .padding(.horizontal, .appPagePadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var mesocycleRow: some View {
        Button {
            withAnimation { selectedTab = .week }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg").foregroundColor(.forge)
                Text("Mésocycle").font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                Spacer()
                Text(mesocycleRowText).font(.appLabel).foregroundColor(.appTextSecondary)
                Image(systemName: "chevron.right").foregroundColor(.appTextSecondary)
            }
            .frame(height: 44)
            .padding(.horizontal, .appPagePadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var mesocycleRowText: String {
        guard let state = vm.mesocycle else { return vm.mesocycleError == nil ? "…" : "Indisponible" }
        guard let cycle = state.cycle else { return "Non démarré" }
        if state.deload.active != nil { return "Décharge · S\(cycle.week)" }
        let verb = serverPhase?.verb ?? cycle.phaseLabel
        return state.suggestion.suggested ? "\(verb) · S\(cycle.week) · décharge suggérée" : "\(verb) · S\(cycle.week)"
    }

    private var emptyProgrammePlaceholder: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "list.bullet.clipboard")
                    .font(.system(size: 40))
                    .foregroundColor(.gray.opacity(0.4))
                Text("Aucun programme actif.")
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(Color.appOnBackground.opacity(0.75))
                Text("Crée un programme ou démarre une séance libre.")
                    .font(.appLabel.weight(.regular))
                    .foregroundColor(.gray)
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

    // MARK: - Tab Semaine (7 groupes de jour + volume + mésocycle)
    // Consultation pure : AM et PM sont comparables dans un même groupe,
    // un seul créneau peut dévoiler sa preview, puis « Modifier » bascule vers
    // Structure et déplie la bonne séance (expandedSeance + selectedTab).

    private var weekContent: some View {
        ScrollView {
            if vm.fullProgram.isEmpty {
                emptyProgrammePlaceholder
            } else {
                VStack(spacing: .appSectionSpacing) {
                    weekAgendaSection
                    volumeSection
                    mesocycleSection
                }
                .padding(.vertical, 16)
                .padding(.horizontal, .appPagePadding)
            }
        }
    }

    private var todayDayName: String {
        let weekday = Calendar.mtl.component(.weekday, from: Date())
        let idx = (weekday + 5) % 7
        guard idx < TrainingDoctrine.dayNames.count else { return "" }
        return TrainingDoctrine.dayNames[idx]
    }

    private func openInStructure(_ seance: String?) {
        guard let s = seance else { return }
        if !vm.activeProgramId.isEmpty {
            vm.userDidSelect = true
            vm.selectedProgramId = vm.activeProgramId
        }
        expandedSeance = s
        withAnimation { selectedTab = .structure }
    }

    private var weekAgendaSection: some View {
        VStack(spacing: 10) {
            ForEach(TrainingDoctrine.dayNames, id: \.self) { day in
                let am = vm.weekSlot(day: day, evening: false)
                let pm = vm.weekSlot(day: day, evening: true)
                WeekDayGroup(
                    day: day,
                    isToday: day == todayDayName,
                    amSession: am,
                    pmSession: pm,
                    amExercises: vm.fullProgram[am ?? ""] ?? [:],
                    pmExercises: vm.fullProgram[pm ?? ""] ?? [:],
                    expandedSlot: $expandedWeekSlot,
                    onEdit: openInStructure
                )
            }
        }
    }

    // Volume — source unique serveur (/api/weekly_volume, même calcul que les Stats) :
    // séries PRÉVUES de la semaine effective vs seuils serveur, statut serveur,
    // « faites cette semaine » en texte. Aucun seuil ni calcul côté app.

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppSectionHeader("VOLUME HEBDOMADAIRE")
            volumeCardView
        }
    }

    @ViewBuilder
    private var volumeCardView: some View {
        if let volume = vm.weeklyVolume {
            volumeCard(volume)
        } else {
            Text(vm.weeklyVolumeError ?? "Volume de la semaine en cours de chargement…")
                .font(.appLabel)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, .appCardInsetH)
                .padding(.vertical, .appCardInsetV)
                .glassCard()
        }
    }

    private func volumeAlertLines(_ volume: WeeklyVolume) -> [(text: String, color: Color)] {
        let under = vm.volumeAlerts.map { (text: $0, color: Color.statusOrange) }
        let over = volume.aboveMAV.map { v in
            (text: "\(v.muscle) — \(WeeklyVolume.format(v.planned))/\(v.mav ?? 0) séries max.", color: Color.appDanger)
        }
        let unreadable = volume.unreadable.isEmpty ? [] : [(
            text: "Non compté (schéma illisible) : " + volume.unreadable.map { "\(SessionNameFormat.display($0.session)) · \($0.exercise)" }.joined(separator: ", ") + ".",
            color: Color.statusOrange)]
        return under + over + unreadable
    }

    private func volumeCard(_ volume: WeeklyVolume) -> some View {
        // Muscles suivis avec seuils, plus ceux travaillés cette semaine ; non suivi sans volume masqué.
        let rows = volume.displayedMuscles
        let alerts = volumeAlertLines(volume)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(rows) { muscleVolume in
                volumeBar(muscleVolume)
            }
            if !alerts.isEmpty {
                Rectangle()
                    .fill(Color.appTextSecondary.opacity(0.10))
                    .frame(height: .appHairline)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(alerts.enumerated()), id: \.offset) { _, alert in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.appCaption)
                                .foregroundColor(alert.color)
                            Text(alert.text).font(.appLabel).foregroundColor(alert.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .glassCard()
    }

    private func volumeBar(_ v: WeeklyMuscleVolume) -> some View {
        // Statut SERVEUR : sous MEV = orange, zone = vert, au-dessus MAV = rouge ;
        // sans seuil = gris. Remplissage = prévu / MAV ; texte = « prévu/MAV · faites X ».
        let ratio = min(1.0, v.planned / Double(max((v.tracked ? v.mav : nil) ?? Int(v.planned.rounded(.up)), 1)))
        let color: Color = {
            switch v.status {
            case .below?:  return .statusOrange
            case .above?:  return .appDanger
            case .within?: return .appSuccess
            case nil:      return .appTextSecondary
            }
        }()
        // Muscle non suivi : ligne grisée, sans seuil affiché.
        let target = v.tracked ? (v.mav.map { "/\($0)" } ?? "") : ""
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                Text(v.muscle)
                    .frame(width: 110, alignment: .leading)
                    .font(.appLabel)
                    .foregroundColor(v.tracked ? .appTextPrimary : .appTextSecondary)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.appTextSecondary.opacity(0.15))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(color)
                            .frame(width: max(0, geo.size.width * ratio))
                    }
                }
                .frame(height: 8)
                Text("\(WeeklyVolume.format(v.planned))\(target)")
                    .frame(width: 56, alignment: .trailing)
                    .font(.appLabel.weight(.medium))
                    .foregroundColor(.appTextSecondary)
                    .monospacedDigit()
            }
            Text("faites cette semaine : \(WeeklyVolume.format(v.done))")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .monospacedDigit()
                .padding(.leading, 122)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(v.muscle)\(v.tracked ? "" : ", non suivi") : \(WeeklyVolume.format(v.planned)) séries prévues\(v.tracked ? (v.mav.map { " sur \($0) maximum" } ?? "") : ""), \(WeeklyVolume.format(v.done)) faites cette semaine.")
    }

    // Mésocycle — lecture pure (état serveur /api/mesocycle). Les actions (démarrer,
    // prendre / annuler une décharge) vivent dans le tab Structure (mesocycleActions).

    private var mesocycleSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppSectionHeader("MÉSOCYCLE")
            mesocycleCard
        }
    }

    private func mesocycleMessage(_ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg").foregroundColor(.appTextSecondary)
            Text(text).font(.appLabel).foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .glassCard()
    }

    @ViewBuilder
    private var mesocycleCard: some View {
        if let state = vm.mesocycle {
            if let cycle = state.cycle {
                mesocycleCycleCard(state: state, cycle: cycle)
            } else {
                mesocycleMessage("Aucun mésocycle en cours.")
            }
        } else {
            mesocycleMessage(vm.mesocycleError ?? "Mésocycle en cours de chargement…")
        }
    }

    private func mesocycleCycleCard(state: MesocycleState, cycle: MesocycleState.Cycle) -> some View {
        let phase = Phase(serverKey: cycle.phase)
        let active = state.suggestion.signals.filter(\.active)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Semaine \(cycle.week)")
                    .font(.appBody.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                Spacer()
                AppBadge(cycle.phaseLabel.uppercased(), role: phase?.badgeRole ?? .info)
            }
            if let phase {
                Text(phase.verb).font(.appBody.weight(.semibold)).foregroundColor(.appTextPrimary)
                Text(phase.scheme).font(.appLabel).foregroundColor(.appTextSecondary)
                Text("Repos \(phase.rest)").font(.appLabel).foregroundColor(.appTextSecondary)
            }
            Rectangle().fill(Color.appTextSecondary.opacity(0.10)).frame(height: .appHairline)
            if let window = state.deload.active {
                Text("Décharge en cours jusqu'au \(MesocycleState.shortDate(window.end)).")
                    .font(.appLabel.weight(.semibold)).foregroundColor(.forge)
            } else if let window = state.deload.planned {
                Text("Décharge planifiée du \(MesocycleState.shortDate(window.start)) au \(MesocycleState.shortDate(window.end)).")
                    .font(.appLabel.weight(.semibold)).foregroundColor(.forge)
            } else {
                Text(state.suggestion.suggested ? "Décharge suggérée : oui" : "Décharge suggérée : non")
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(state.suggestion.suggested ? .statusOrange : .appTextSecondary)
                ForEach(active) { signal in
                    Text("• \(Self.signalText(signal))")
                        .font(.appCaption).foregroundColor(.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .glassCard()
    }

    /// « Semaines depuis le début du mésocycle : 7 (seuil ≥ 6) » ; détail des exercices si présent.
    static func signalText(_ signal: MesocycleState.Signal) -> String {
        var text = signal.label
        if let value = signal.value { text += " : \(WeeklyVolume.format(value))" }
        if let threshold = signal.threshold { text += " (seuil \(threshold))" }
        if let detail = signal.detail, !detail.isEmpty { text += " — \(detail.joined(separator: ", "))" }
        return text
    }

    // MARK: - Tab Structure (édition pure — clôture Direction B)

    private var deletableProgram: ProgramInfo? {
        if let selectedProgram = vm.programs.first(where: { $0.id == vm.selectedProgramId }) {
            return selectedProgram
        }
        return vm.programs.first { $0.id == vm.activeProgramId }
    }

    // Actions mésocycle (état serveur, aucune horloge locale). « Réinitialiser » et
    // « Appliquer le schéma de la phase » retirés (lot 4) ; décision au lot 7.
    @ViewBuilder
    private var mesocycleActions: some View {
        if let state = vm.mesocycle {
            if state.cycle == nil {
                PrimaryButton(title: "Démarrer un mésocycle", icon: "play.fill") {
                    Task { await vm.startMesocycle() }
                }
                .padding(.horizontal, .appPagePadding)
            } else if let planned = state.deload.planned {
                Text("Décharge planifiée du \(MesocycleState.shortDate(planned.start)) au \(MesocycleState.shortDate(planned.end)).")
                    .font(.appLabel).foregroundColor(.appTextSecondary)
                    .padding(.horizontal, .appPagePadding)
                PrimaryButton(title: "Annuler la décharge", style: .ghost, size: .medium) {
                    Task { await vm.cancelDeload() }
                }
                .padding(.horizontal, .appPagePadding)
            } else if state.deload.active == nil {
                PrimaryButton(title: "Je prends ma décharge", icon: "bed.double.fill", style: .outlined, size: .medium) {
                    Task { await vm.planDeload() }
                }
                .padding(.horizontal, .appPagePadding)
            }
        } else if let error = vm.mesocycleError {
            Text(error).font(.appLabel).foregroundColor(.appTextSecondary)
                .padding(.horizontal, .appPagePadding)
        }
    }

    private var activateSelectedProgramButton: some View {
        Button {
            Task { await vm.setActiveProgramme() }
        } label: {
            HStack(spacing: 8) {
                if vm.isSettingActive {
                    ProgressView().tint(.appSuccess).scaleEffect(0.8)
                } else {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.appLabel.weight(.regular))
                }
                Text("Définir comme programme actif")
                    .font(.appLabel.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.appSuccess.opacity(0.15))
            .foregroundColor(.appSuccess)
            .cornerRadius(.appCardRadius)
            .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(Color.appSuccess.opacity(0.3), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vm.isSettingActive)
        .accessibilityHint("Active ce programme et permet de modifier son planning.")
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

    private var structureContent: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: .appSectionSpacing) {
                // ── Onglets programmes (multi-progs seulement) ────
                if vm.programs.count > 1 {
                    ProgramTabsView(
                        programs: vm.programs,
                        selectedId: $vm.selectedProgramId,
                        activeId: vm.activeProgramId,
                        onSelect: { vm.userDidSelect = true },
                        onAdd: { showCreateProgram = true },
                        onRename: { p in
                            renameProgramTarget = p
                            renameProgramName   = p.name
                        },
                        onDelete: { p in
                            // Le programme actif n'est jamais supprimable (serveur 409).
                            guard p.id != vm.activeProgramId else { return }
                            deleteProgramTypedName = ""
                            deleteProgramTarget  = p
                            confirmDeleteProgram = true
                        }
                    )
                    .padding(.horizontal, .appPagePadding)

                }

                // ── Clipboard (si non-vide) ───────────────────────
                if !clipboard.isEmpty {
                    let clipboardCount = clipboard.count == 1
                        ? "1 exercice"
                        : "\(clipboard.count) exercices"
                    let clipboardLabel: String = clipboardName.isEmpty
                        ? clipboardCount
                        : "\(clipboardName) · \(clipboardCount)"
                    HStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.on.clipboard.fill")
                                .font(.appLabel.weight(.regular))
                                .foregroundColor(Color.forge)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Clipboard")
                                    .font(.appCaption.weight(.bold))
                                    .tracking(1)
                                    .foregroundColor(.gray)
                                Text(clipboardLabel)
                                    .font(.appLabel.weight(.semibold))
                                    .foregroundColor(.appTextPrimary)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Clipboard. \(clipboardLabel).")
                        Spacer()
                        Button {
                            clipboardData = "{}"
                            clipboardName = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.appBody)
                                .foregroundColor(.gray.opacity(0.5))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Effacer le clipboard")
                    }
                    .padding(.horizontal, .appCardInsetH).padding(.vertical, .appCardInsetV)
                    .background(Color.forge.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: .appCardRadius).stroke(Color.forge.opacity(0.2), lineWidth: 1))
                    .cornerRadius(.appCardRadius)
                    .padding(.horizontal, .appPagePadding)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // ── PLANNING (barre semaine + 2 cartes du jour sélectionné) ──
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        AppSectionHeader("PLANNING")
                        Text("Choisis quand chaque séance est prévue.")
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                    }
                    .padding(.horizontal, .appPagePadding)
                    if isSelectedProgramActive {
                        activePlanningEditor
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("Active ce programme pour modifier son planning.",
                                  systemImage: "lock.fill")
                                .font(.appLabel)
                                .foregroundColor(.appTextSecondary)
                                .accessibilityLabel("Planning non modifiable. Active ce programme pour modifier son planning.")
                            activateSelectedProgramButton
                        }
                        .padding(.horizontal, .appCardInsetH)
                        .padding(.vertical, .appCardInsetV)
                        .glassCard()
                        .padding(.horizontal, .appPagePadding)
                    }
                }

                // ── SÉANCES ───────────────────────────────────────
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        AppSectionHeader("SÉANCES")
                        Text("Modifie le contenu de tes séances.")
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                    }
                    .padding(.horizontal, .appPagePadding)
                    if vm.orderedSeances.isEmpty {
                        VStack(spacing: 20) {
                            VStack(spacing: 8) {
                                Image(systemName: "list.bullet.clipboard")
                                    .font(.system(size: 40))
                                    .foregroundColor(.gray.opacity(0.4))
                                Text("Aucun programme actif.")
                                    .font(.appBody.weight(.semibold))
                                    .foregroundColor(Color.appOnBackground.opacity(0.75))
                                Text("Crée un programme ou démarre une séance libre.")
                                    .font(.appLabel.weight(.regular))
                                    .foregroundColor(.gray)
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
                    } else {
                        ForEach(vm.orderedSeances, id: \.self) { seance in
                            sessionCard(for: seance)
                                .id(seance)
                        }
                        PrimaryButton(title: "Nouvelle séance", icon: "plus",
                                      style: .outlined, size: .medium) {
                            showCreateSeance = true
                        }
                        .padding(.horizontal, .appPagePadding)
                    }
                }

                // ── MÉSOCYCLE — actions pures ─────────────────────
                VStack(alignment: .leading, spacing: 12) {
                    AppSectionHeader("MÉSOCYCLE")
                        .padding(.horizontal, .appPagePadding)
                    mesocycleActions
                }

                // ── DANGER ────────────────────────────────────────
                if let target = deletableProgram {
                    VStack(alignment: .leading, spacing: 12) {
                        AppSectionHeader("DANGER")
                            .padding(.horizontal, .appPagePadding)
                        let isActive = target.id == vm.activeProgramId
                        PrimaryButton(title: "Supprimer \(target.name)", icon: "trash.fill",
                                      style: .destructive, size: .medium, isDisabled: isActive) {
                            deleteProgramTypedName = ""
                            deleteProgramTarget = target
                            confirmDeleteProgram = true
                        }
                        .padding(.horizontal, .appPagePadding)
                        if isActive {
                            Text("Programme actif : impossible de le supprimer. Active un autre programme d'abord.")
                                .font(.appCaption)
                                .foregroundColor(.appTextSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, .appPagePadding)
                        }
                    }
                }
            }
            .padding(.vertical, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            CacheService.shared.clear(for: "programme_data")
            seance2ExosToday = APIService.shared.dashboard?.pushedToEvening ?? []
            await vm.loadData(programId: vm.selectedProgramId.isEmpty ? nil : vm.selectedProgramId, mode: .refresh)
        }
        .onChange(of: expandedSeance) { _, new in
            guard let s = new else { return }
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                withAnimation { proxy.scrollTo(s, anchor: .top) }
            }
        }
        }
    }

}

// MARK: - ProgramTabsView

private struct ProgramTabsView: View {
    let programs: [ProgramInfo]
    @Binding var selectedId: String
    let activeId: String
    let onSelect: () -> Void
    let onAdd: () -> Void
    let onRename: (ProgramInfo) -> Void
    let onDelete: (ProgramInfo) -> Void

    private var sortedPrograms: [ProgramInfo] {
        programs.sorted { a, _ in a.id == activeId }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sortedPrograms) { prog in
                    let isSelected = selectedId == prog.id
                    let isActive   = prog.id == activeId

                    Button {
                        onSelect()
                        selectedId = prog.id
                    } label: {
                        HStack(spacing: 5) {
                            if isActive {
                                Circle()
                                    .fill(Color.appSuccess)
                                    .frame(width: 6, height: 6)
                                    .accessibilityHidden(true)
                            }
                            Text(prog.name)
                                .font(.appLabel.weight(isSelected ? .semibold : .regular))
                                .foregroundColor(
                                    isSelected ? .onAccent
                                    : isActive  ? .appOnSurface
                                                : Color.appOnSurface.opacity(0.55)
                                )
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 20)
                                .fill(isSelected ? Color.forge : Color.appSurfaceInset)
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(prog.name)
                    .accessibilityValue(
                        [isSelected ? "Sélectionné" : "Non sélectionné", isActive ? "Actif" : nil]
                            .compactMap { $0 }
                            .joined(separator: ". ")
                    )
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .contextMenu {
                        Button("Renommer") { onRename(prog) }
                        Button("Supprimer", role: .destructive) { onDelete(prog) }
                            .disabled(isActive)
                    }
                }
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(Color.forge)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.forge.opacity(0.5), lineWidth: 1)
                        )
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Ajouter un programme")
            }
            .padding(.vertical, 4)
        }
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

// MARK: - Editable Seance Card

private struct ProgramRowHeightKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

struct EditableSeanceProgramCard: View {
    let seance: String
    @Binding var exercises: [String: String]
    @Binding var orderedNames: [String]
    @Binding var isExpanded: Bool
    let onAdd:          () -> Void
    let onEdit:         (String, String) -> Void
    let onDelete:       (String) -> Void
    /// (nouvel ordre, ordre d'avant) — l'ordre d'avant sert au retour arrière.
    let onReorder:      ([String], [String]) -> Void
    var onDeleteSeance:       (() -> Void)? = nil
    var onRenameSeance:       (() -> Void)? = nil
    var onCopy:               (() -> Void)? = nil
    var onPaste:              (() -> Void)? = nil
    var isScheduled:          Bool = true
    var isToday:              Bool = false
    var seance2ExosToday:     Set<String> = []
    var supersets: [String: SupersetEntry] = [:]
    var exerciseWeights: [String: (weight: Double?, reps: String?, date: String?)] = [:]
    var suggestions: [String: ProgressionSuggestion] = [:]
    var inventoryPatterns: [String: String] = [:]
    var inventoryMuscleGroups: [String: String] = [:]
    var inventoryOneRM: [String: Double] = [:]

    @State private var dragging:   String? = nil
    @State private var dragY:      CGFloat = 0
    @State private var rowHeights: [String: CGFloat] = [:]

    /// Résumé muscles pour le header replié : 3 groupes doctrinaux max,
    /// « +N » si plus. Dérivé de inventoryMuscleGroups filtré sur les exos
    /// de la séance, ordonnancement d'apparition dans orderedPairs.
    private var muscleSummary: String {
        var seen: [String] = []
        for (name, _) in orderedPairs {
            guard let db = inventoryMuscleGroups[name],
                  let doctrinal = TrainingDoctrine.doctrinalMuscleGroup(for: db) else { continue }
            if !seen.contains(doctrinal) { seen.append(doctrinal) }
        }
        if seen.isEmpty { return "" }
        if seen.count <= 3 { return seen.joined(separator: " · ") }
        return seen.prefix(2).joined(separator: " · ") + " +\(seen.count - 2)"
    }

    /// Affichage sans jour (règle unique SessionNameFormat) ; nom stocké inchangé.
    private var displayedSessionName: String {
        SessionNameFormat.display(seance)
    }

    private var exerciseCountLabel: String {
        exercises.count == 1 ? "1 exercice" : "\(exercises.count) exercices"
    }

    private var secondarySummary: String {
        var parts: [String] = []
        if !isScheduled { parts.append("Non planifiée") }
        if !muscleSummary.isEmpty { parts.append(muscleSummary) }
        return parts.joined(separator: " · ")
    }

    private var disclosureAccessibilityLabel: String {
        var parts = [displayedSessionName]
        if !isScheduled { parts.append("Non planifiée") }
        if !muscleSummary.isEmpty {
            parts.append(muscleSummary.replacingOccurrences(of: " · ", with: ", "))
        }
        parts.append(exerciseCountLabel)
        return parts.joined(separator: ". ") + "."
    }

    var color: Color { SessionType(seance).color }

    /// CTA pied de carte dépliée + empty state (même expression, deux emplois).
    /// Plein largeur, ghost avec accent séance. Cible tap 48pt garantie.
    @ViewBuilder
    private var addExerciseFooter: some View {
        Button(action: onAdd) {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.appLabel.weight(.semibold))
                Text("Ajouter un exercice")
                    .font(.appLabel.weight(.semibold))
            }
            .foregroundColor(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(color.opacity(0.10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func trendFor(_ name: String) -> String? {
        guard let entry = exerciseWeights[name], entry.weight != nil else { return nil }
        guard let dateStr = entry.date, !dateStr.isEmpty else { return "→" }
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        guard let date = fmt.date(from: dateStr) else { return "→" }
        let days = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 999
        return days <= 7 ? "↑" : "→"
    }

    /// Exercises in user-defined order; unordered extras appended alphabetically.
    var orderedPairs: [(String, String)] {
        let named = orderedNames.compactMap { n -> (String, String)? in
            guard let s = exercises[n] else { return nil }
            return (n, s)
        }
        let extra = exercises.keys.filter { !orderedNames.contains($0) }.sorted()
        return named + extra.map { ($0, exercises[$0]!) }
    }

    private static let compoundPatterns: Set<String> = [
        "squat", "hinge", "horizontal_push", "vertical_push", "horizontal_pull", "vertical_pull"
    ]
    private var firstCompoundName: String? {
        orderedPairs.first { Self.compoundPatterns.contains(inventoryPatterns[$0.0] ?? "") }?.0
    }

    private var proposedDrop: Int {
        guard let name = dragging,
              let from = orderedNames.firstIndex(of: name) else { return 0 }
        let h = (rowHeights[name] ?? 46)
        let steps = Int((dragY / h).rounded())
        return max(0, min(orderedNames.count - 1, from + steps))
    }

    private func shiftFor(_ cardName: String) -> CGFloat {
        guard let dr = dragging, dr != cardName,
              let from = orderedNames.firstIndex(of: dr),
              let idx  = orderedNames.firstIndex(of: cardName) else { return 0 }
        let to = proposedDrop
        let h  = rowHeights[dr] ?? 46
        if from < to, idx > from, idx <= to { return -h }
        if from > to, idx >= to,  idx < from { return  h }
        return 0
    }

    private func dragGesture(for name: String) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { val in
                if dragging == nil {
                    dragging = name
                    triggerImpact(style: .light)
                }
                dragY = val.translation.height
            }
            .onEnded { _ in
                if let dr = dragging {
                    let to = proposedDrop
                    if let from = orderedNames.firstIndex(of: dr), from != to {
                        let previous = orderedNames
                        withAnimation(.spring(response: 0.25)) {
                            orderedNames.move(fromOffsets: IndexSet(integer: from),
                                              toOffset: to > from ? to + 1 : to)
                        }
                        onReorder(orderedNames, previous)
                    }
                }
                withAnimation(.spring(response: 0.25)) { dragging = nil; dragY = 0 }
            }
    }

    /// Déplacement accessible d'un cran. Utilise le même ordre local complet et
    /// la même callback persistante que le drag, sans introduire de mutation parallèle.
    private func moveExercise(_ name: String, by offset: Int) {
        var order = orderedPairs.map { $0.0 }
        guard let from = order.firstIndex(of: name) else { return }
        let to = from + offset
        guard order.indices.contains(to) else { return }
        let previous = orderedNames
        order.swapAt(from, to)
        orderedNames = order
        onReorder(order, previous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 4) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayedSessionName)
                                .font(.appBody.weight(.bold))
                                .foregroundColor(color)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if !secondarySummary.isEmpty {
                                Text(secondarySummary)
                                    .font(.appCaption)
                                    .foregroundColor(.appTextSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 4)
                        Text(exerciseCountLabel)
                            .font(.appCaption.weight(.semibold))
                            .foregroundColor(.appTextSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(disclosureAccessibilityLabel)
                .accessibilityValue(isExpanded ? "Déplié" : "Replié")
                .accessibilityHint(
                    isExpanded
                        ? "Ferme l’éditeur de cette séance."
                        : "Ouvre l’éditeur de cette séance."
                )

                if onCopy != nil || onPaste != nil || onDeleteSeance != nil {
                    Menu {
                        if let copy = onCopy {
                            Button { copy() } label: {
                                Label("Copier", systemImage: "doc.on.doc")
                            }
                        }
                        if let paste = onPaste {
                            Button { paste() } label: {
                                Label("Coller", systemImage: "doc.on.clipboard")
                            }
                        }
                        if let rename = onRenameSeance {
                            Button { rename() } label: {
                                Label("Renommer", systemImage: "pencil")
                            }
                        }
                        if let del = onDeleteSeance {
                            Button(role: .destructive) { del() } label: {
                                Label("Supprimer", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.appLabel.weight(.regular))
                            .foregroundColor(Color.forge.opacity(0.7))
                            .padding(7)
                            .background(Color.forge.opacity(0.08))
                            .cornerRadius(8)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Options de la séance \(displayedSessionName)")
                }
            }
            .padding(.leading, .appPagePadding)
            .padding(.trailing, 4)
            .padding(.vertical, 8)

            if isExpanded {
                Divider().background(Color.appSeparator)

                if orderedPairs.isEmpty {
                    addExerciseFooter
                } else {
                    ForEach(Array(orderedPairs.enumerated()), id: \.element.0) { entry in
                        let index = entry.offset
                        let name = entry.element.0
                        let scheme = entry.element.1
                        let total = orderedPairs.count
                        let isDragging = dragging == name
                        SwipeToDeleteRow(onDelete: { onDelete(name) }) {
                            HStack(spacing: 0) {
                                // ≡ Drag handle (reorder vertical — zone dédiée 44pt)
                                Image(systemName: "line.3.horizontal")
                                    .font(.appLabel.weight(.regular))
                                    .foregroundColor(.gray.opacity(0.5))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                                    .gesture(dragGesture(for: name))
                                    .accessibilityHidden(true)

                                ExerciseRow(
                                    name:          name,
                                    scheme:        scheme,
                                    color:         color,
                                    onTap:         { onEdit(name, scheme) },
                                    isSupersetted: supersets[name] != nil,
                                    trend:         trendFor(name),
                                    suggestion:    suggestions[name],
                                    isCompound:    name == firstCompoundName,
                                    e1rm:          inventoryOneRM[name],
                                    isSeance2:     seance2ExosToday.contains(name),
                                    position:      index + 1,
                                    totalCount:    total,
                                    onMoveUp:      index > 0 ? { moveExercise(name, by: -1) } : nil,
                                    onMoveDown:    index < total - 1 ? { moveExercise(name, by: 1) } : nil,
                                    onDelete:      { onDelete(name) }
                                )
                            }
                        }
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: ProgramRowHeightKey.self,
                                    value: [name: geo.size.height]
                                )
                            }
                        )
                        .scaleEffect(isDragging ? 1.02 : 1.0, anchor: .center)
                        .background(isDragging ? color.opacity(0.06) : Color.clear)
                        .offset(y: isDragging ? dragY : shiftFor(name))
                        .zIndex(isDragging ? 1 : 0)
                        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: shiftFor(name))
                        .animation(.spring(response: 0.2,  dampingFraction: 0.9),  value: isDragging)

                        if name != orderedPairs.last?.0 {
                            Divider().background(Color.appSeparatorSubtle)
                        }
                    }
                    .onPreferenceChange(ProgramRowHeightKey.self) { rowHeights.merge($0) { $1 } }

                    Divider().background(Color.appSeparator)
                    addExerciseFooter
                }
            }
        }
        .background(Color.appCard)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isToday ? Color.forge.opacity(0.7) : color.opacity(0.2), lineWidth: isToday ? 1.5 : 1))
        .cornerRadius(.appCardRadius)
        .shadow(color: isToday ? Color.forge.opacity(0.18) : .clear, radius: 14, y: 4)
    }
}

/// Wrap une row d'exercice avec swipe-to-delete horizontal. La zone du swipe
/// est le CONTENU (donc le corps de la row + son handle ≡), pas les zones
/// filles avec gestures déjà attachées : la dragGesture(for:) du handle vit
/// sur l'Image intérieure et reste prioritaire sur ses 44pt (résolution
/// SwiftUI : geste enfant gagne le touch qui démarre sur lui). Résultat :
///  - Touch sur ≡ → reorder vertical (dragGesture handle)
///  - Touch ailleurs sur la row → swipe horizontal (ce composant)
/// Départage par zone, pas par direction — jamais ambigu.
///
/// Seuil 90pt : au-delà, delete + undo 4s via onDelete (call site =
/// deleteWithUndo). Sous le seuil, spring-back. Pas d'état intermédiaire
/// « open » — un seul geste, deleteWithUndo est le safety net.
struct SwipeToDeleteRow<Content: View>: View {
    let onDelete: () -> Void
    let content: Content
    @State private var offset: CGFloat = 0
    // Position reposée : 0 fermé, openOffset ouvert (corbeille révélée tap-actionnable).
    // Visuel = offset (drag en cours) + restingOffset (position stable).
    @State private var restingOffset: CGFloat = 0

    private let deleteThreshold: CGFloat = 60
    private let openOffset: CGFloat = -80

    init(onDelete: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.onDelete = onDelete
        self.content = content()
    }

    private var visualOffset: CGFloat { offset + restingOffset }

    private func close() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            offset = 0
            restingOffset = 0
        }
    }

    private func triggerDelete() {
        triggerImpact(style: .medium)
        withAnimation(.easeOut(duration: 0.22)) {
            offset = -600
            restingOffset = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onDelete() }
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Fond rouge révélé au swipe. En état open (restingOffset != 0), tap = delete.
            // allowsHitTesting gate : fermé = pas de bouton tapable (couvert par content).
            Button(action: triggerDelete) {
                HStack {
                    Spacer()
                    Image(systemName: "trash.fill")
                        .foregroundColor(.white)
                        .font(.appBody.weight(.semibold))
                        .padding(.trailing, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color.appDanger)
            .opacity(visualOffset < -10 ? min(1, -visualOffset / 40) : 0)
            .allowsHitTesting(restingOffset != 0)
            .accessibilityLabel("Supprimer")
            .accessibilityHidden(restingOffset == 0)

            content
                .background(Color.appCard)
                .offset(x: visualOffset)
                .overlay(
                    // Tap-close en état open UNIQUEMENT. Overlay conditionnel :
                    // absent quand fermé → taps passent au Button interne (ExerciseRow
                    // → EditSchemeSheet). Zéro vol de tap en état fermé.
                    Group {
                        if restingOffset != 0 {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { close() }
                        }
                    }
                )
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { val in
                            let dx = val.translation.width
                            let dy = val.translation.height
                            // Tolérance 1.0 (45°) : accepte les diagonales au pouce.
                            // Scroll vertical parent capture avant nous les gestes clairement verticaux.
                            guard abs(dx) > abs(dy) else { return }
                            offset = min(0, dx)
                        }
                        .onEnded { val in
                            let dx = val.translation.width
                            let dy = val.translation.height
                            let horiz = abs(dx) > abs(dy)
                            if horiz && dx < -deleteThreshold {
                                triggerDelete()
                            } else if horiz && dx < -30 {
                                // Swipe partiel : snap open, corbeille tap-actionnable.
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                                    offset = 0
                                    restingOffset = openOffset
                                }
                            } else {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                                    offset = 0
                                    restingOffset = 0
                                }
                            }
                        }
                )
        }
        .clipped()
    }
}

struct ExerciseRow: View {
    let name: String
    let scheme: String
    let color: Color
    let onTap: () -> Void
    var isSupersetted: Bool = false
    var trend: String? = nil
    var suggestion: ProgressionSuggestion? = nil
    var isCompound: Bool = false
    var e1rm: Double? = nil
    var isSeance2: Bool = false
    var position: Int = 1
    var totalCount: Int = 1
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    @ObservedObject private var units = UnitSettings.shared

    /// "↑ 4×5-7" si trend positif, "4×5-7" sinon. → (neutre) n'est pas préfixé
    /// pour ne pas confondre avec la flèche de suggestion (→ 185).
    private var displayScheme: String {
        trend == "↑" ? "↑ \(scheme)" : scheme
    }

    /// Sous-titre méta ligne 2 (SS · e1rm), un seul point-median.
    /// Vide → ligne 2 non rendue, row à 46pt. Peuplée → ~60pt (hauteur assumée).
    /// Séance 2 sortie de metaLine — rendue en badge capsule inline (voir body)
    /// pour restaurer la saillance perdue en D6 (sous-titre gris peu visible).
    private var metaLine: String {
        var parts: [String] = []
        if isSupersetted { parts.append("SS") }
        if let e = e1rm  { parts.append("~\(units.format(e, decimals: 0)) max") }
        return parts.joined(separator: " · ")
    }

    private var accessibleScheme: String {
        let normalized = scheme
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "×", with: "x")
        let components = normalized.split(separator: "x", maxSplits: 1, omittingEmptySubsequences: false)
        guard components.count == 2,
              let sets = Int(components[0].trimmingCharacters(in: .whitespaces)) else {
            return scheme
        }

        let repsText = String(components[1]).trimmingCharacters(in: .whitespaces)
        let range = repsText.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let minimum = range.first.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else {
            return scheme
        }

        let seriesLabel = sets == 1 ? "1 série" : "\(sets) séries"
        if range.count == 1 {
            let repetitions = minimum == 1 ? "1 répétition" : "\(minimum) répétitions"
            return "\(seriesLabel) de \(repetitions)"
        }
        guard let maximum = Int(range[1].trimmingCharacters(in: .whitespaces)) else {
            return scheme
        }
        return "\(seriesLabel) de \(minimum) à \(maximum) répétitions"
    }

    private func accessibleWeight(_ storedWeight: Double) -> String {
        units.format(storedWeight, decimals: 0)
            .replacingOccurrences(of: " kg", with: " kilogrammes")
            .replacingOccurrences(of: " lbs", with: " livres")
    }

    private var accessibleSummary: String {
        var parts = [name]
        if isSeance2 { parts.append("Séance 2") }
        parts.append(accessibleScheme)
        if isSupersetted { parts.append("Superset") }
        if let e1rm { parts.append("Maximum estimé \(accessibleWeight(e1rm))") }
        if let suggestion,
           suggestion.suggestionType == "increase_weight",
           let suggestedWeight = suggestion.suggestedWeight {
            parts.append("Charge suggérée \(accessibleWeight(suggestedWeight))")
        }
        parts.append("Exercice \(position) sur \(totalCount)")
        return parts.joined(separator: ". ") + "."
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name)
                            .font(isCompound ? .appBody.weight(.semibold) : .appLabel.weight(.medium))
                            .foregroundColor(.appTextPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if isSeance2 {
                            Text("Séance 2")
                                .font(.appMicro.weight(.semibold))
                                .foregroundColor(.onAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.forge)
                                .cornerRadius(4)
                        }
                    }
                    if !metaLine.isEmpty {
                        Text(metaLine)
                            .font(.appMicro)
                            .foregroundColor(.gray)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Colonne scheme 86pt — anchor trailing, alignement vertical stable.
                Text(displayScheme)
                    .font(.appCaption.weight(.bold))
                    .foregroundColor(color)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(color.opacity(0.15))
                    .cornerRadius(6)
                    .lineLimit(1)
                    .frame(width: 86, alignment: .trailing)

                // Colonne suggestion 64pt — frame réservée même vide pour que
                // le trailing edge du scheme reste aligné entre toutes les rows.
                Group {
                    if let sug = suggestion,
                       sug.suggestionType == "increase_weight",
                       let sw = sug.suggestedWeight {
                        Text("→ \(units.format(sw, decimals: 0))")
                            .font(.appCaption.weight(.semibold))
                            .foregroundColor(Color.appSuccess)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.appSuccess.opacity(0.12))
                            .cornerRadius(5)
                            .lineLimit(1)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 64, alignment: .trailing)
            }
            .padding(.horizontal, .appPagePadding).padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleSummary)
        .accessibilityHint("Modifie cet exercice.")
        .accessibilityActions {
            if let onMoveUp {
                Button("Monter", action: onMoveUp)
            }
            if let onMoveDown {
                Button("Descendre", action: onMoveDown)
            }
            if let onDelete {
                Button("Supprimer", role: .destructive, action: onDelete)
            }
        }
    }
}

// MARK: - Add Exercise Sheet

struct AddExerciseSheet: View {
    let seance: String
    let inventory: [String]
    let inventorySchemes: [String: String]
    let inventoryMuscleGroups: [String: String]
    var recentExercises: [String] = []
    /// Callback multi : la sheet collecte la sélection, le VM boucle séquentiellement
    /// (une intention côté VM, cf. addExercises). Schemes = défauts inventaire,
    /// ajustables ensuite via EditSchemeSheet (tap row en carte).
    let onAddMultiple: ([(String, String)]) -> Void

    @Environment(\.dismiss) private var dismiss
    // query = recherche pure (ex-name qui servait double rôle recherche/valeur).
    // selected = Set → dédup naturel (récents ∪ liste = 1 seule entrée).
    @State private var query = ""
    @State private var selected: Set<String> = []
    @State private var selectedGroup: String? = nil
    @State private var confirmDiscard = false

    private var isDirty: Bool { !selected.isEmpty }

    // Ordre canonique + append trié des nouveaux groupes (Cou, Hanches, etc.)
    // que le catalogue peut porter — évite un sorted() alphabétique pur qui
    // casserait l'ergonomie du picker.
    private let canonicalMuscleOrder = ["Pecs", "Dos", "Jambes", "Épaules", "Biceps", "Triceps", "Fessiers", "Core"]
    private var muscleGroupOrder: [String] {
        let present = Set(inventoryMuscleGroups.values)
        let canonical = canonicalMuscleOrder.filter { present.contains($0) }
        let extras = present.subtracting(canonicalMuscleOrder).sorted()
        return canonical + extras
    }

    private var filtered: [String] {
        var result = query.isEmpty ? inventory : inventory.filter { $0.localizedCaseInsensitiveContains(query) }
        if let grp = selectedGroup {
            result = result.filter { (inventoryMuscleGroups[$0] ?? "Autre") == grp }
        }
        return result
    }

    /// Label CTA bas : pluriel géré, "Ajouter des exercices" en état vide (disabled).
    private var ctaLabel: String {
        switch selected.count {
        case 0: return "Ajouter des exercices"
        case 1: return "Ajouter 1 exercice"
        default: return "Ajouter \(selected.count) exercices"
        }
    }

    private func toggle(_ ex: String) {
        if selected.contains(ex) { selected.remove(ex) } else { selected.insert(ex) }
    }

    // Sections extraites en @ViewBuilder pour dénouer le type-check du body.
    // Le module avait franchi le seuil du solver Swift (cf. lessons.md /
    // feedback_swiftui_typechecker) — chaque section type-check en isolation.

    @ViewBuilder private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundColor(.gray)
            TextField("Rechercher un exercice...", text: $query)
                .foregroundColor(.appTextPrimary)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.gray)
                }
            }
        }
        .padding(10)
        .background(Color.appCard)
        .cornerRadius(10)
        .padding(.horizontal, .appPagePadding)
        .padding(.top, 8)
    }

    @ViewBuilder private var muscleChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    selectedGroup = nil
                } label: {
                    Text("Tous")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(selectedGroup == nil ? .onAccent : Color.appOnSurface.opacity(0.7))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(selectedGroup == nil ? Color.forge : Color.appSurfaceInset)
                        .cornerRadius(.appCardRadius)
                }
                .buttonStyle(.plain)
                ForEach(muscleGroupOrder, id: \.self) { grp in
                    let active = selectedGroup == grp
                    Button {
                        selectedGroup = active ? nil : grp
                    } label: {
                        Text(grp)
                            .font(.appCaption.weight(.semibold))
                            .foregroundColor(active ? .onAccent : Color.appOnSurface.opacity(0.7))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(active ? Color.forge : Color.appSurfaceInset)
                            .cornerRadius(.appCardRadius)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var recentsSection: some View {
        if !recentExercises.isEmpty && query.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("RÉCENTS")
                    .font(.appCaption.weight(.bold))
                    .tracking(1.5)
                    .foregroundColor(.gray.opacity(0.55))
                    .padding(.horizontal, .appPagePadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recentExercises, id: \.self) { ex in
                            recentChip(ex)
                        }
                    }
                    .padding(.horizontal, .appPagePadding)
                }
                Divider()
                    .background(Color.appSeparatorSubtle)
                    .padding(.horizontal, .appPagePadding)
                    .padding(.top, 2)
            }
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder private func recentChip(_ ex: String) -> some View {
        let isSelected = selected.contains(ex)
        let iconName: String = isSelected ? "checkmark.circle.fill" : "clock.arrow.circlepath"
        let iconColor: Color = isSelected ? Color.forge : Color.forge.opacity(0.7)
        let bgColor: Color = isSelected ? Color.forge.opacity(0.25) : Color.forge.opacity(0.1)
        let strokeColor: Color = isSelected ? Color.forge : Color.forge.opacity(0.22)
        let strokeWidth: CGFloat = isSelected ? 1.5 : 1
        Button {
            toggle(ex)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: iconName)
                    .font(.appCaption)
                    .foregroundColor(iconColor)
                Text(ex)
                    .font(.appLabel)
                    .foregroundColor(.appTextPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(bgColor)
            .cornerRadius(10)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(strokeColor, lineWidth: strokeWidth))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var inventoryList: some View {
        if !filtered.isEmpty {
            List(filtered, id: \.self) { ex in
                let isSelected = selected.contains(ex)
                Button {
                    toggle(ex)
                } label: {
                    HStack {
                        Text(ex)
                            .foregroundColor(.appTextPrimary)
                            .font(.appLabel.weight(.regular))
                        Spacer()
                        Text(inventoryMuscleGroups[ex] ?? "Autre")
                            .font(.appCaption)
                            .foregroundColor(.gray.opacity(0.6))
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(isSelected ? Color.forge : .gray.opacity(0.4))
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.appCard)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder private var bottomCTA: some View {
        let isEmpty = selected.isEmpty
        let ctaFg: Color = isEmpty ? .gray : .onAccent
        let ctaBg: Color = isEmpty ? Color.appSurfaceInset : Color.forge
        VStack(spacing: 0) {
            Divider().background(Color.appSeparatorSubtle)
            Button {
                // Ordre alphabétique stable (Set → sorted). Ordre visuel final
                // dans la séance = ordre d'append côté VM ; ré-ordonnançable
                // via handle ≡ après ajout.
                let list = selected.sorted().map { ($0, inventorySchemes[$0] ?? "3x8-12") }
                onAddMultiple(list)
                dismiss()
            } label: {
                Text(ctaLabel)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(ctaFg)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                    .background(ctaBg)
                    .cornerRadius(10)
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)
            .padding(.horizontal, .appPagePadding)
            .padding(.vertical, 10)
        }
        .background(Color.appCard)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                VStack(spacing: 0) {
                    searchBar
                    muscleChips
                    recentsSection
                    inventoryList
                }
            }
            .navigationTitle("Ajouter à \(seance)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }.foregroundColor(.gray)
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
                            .foregroundColor(.gray)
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
                            .foregroundColor(.gray)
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
                                .foregroundColor(.gray)
                            Text("Dernier : \(logLabel)")
                                .font(.appCaption.weight(.medium))
                                .foregroundColor(.gray)
                            if let dateLabel = lastDateLabel {
                                Text("· \(dateLabel)")
                                    .font(.appCaption)
                                    .foregroundColor(.gray.opacity(0.6))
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
            .navigationTitle("Modifier l'exercice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }.foregroundColor(.gray)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        // Un renommage touche le catalogue entier : confirmation obligatoire.
                        if trimmedName != initialName { confirmRename = true } else { save() }
                    }
                    .foregroundColor(canSave ? Color.forge : .gray)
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

/// Lecture compacte du template hebdomadaire. Chaque jour n'apparaît qu'une
/// fois, avec ses créneaux AM/PM côte à côte. Les mutations restent dans
/// Structure : un créneau vide est descriptif et « Modifier » ne fait que
/// naviguer vers l'éditeur existant.
private struct WeekDayGroup: View {
    let day: String
    let isToday: Bool
    let amSession: String?
    let pmSession: String?
    let amExercises: [String: String]
    let pmExercises: [String: String]
    @Binding var expandedSlot: String?
    let onEdit: (String?) -> Void

    private static let fullDayNames: [String: String] = [
        "Lun": "LUNDI", "Mar": "MARDI", "Mer": "MERCREDI", "Jeu": "JEUDI",
        "Ven": "VENDREDI", "Sam": "SAMEDI", "Dim": "DIMANCHE"
    ]

    private var fullDayName: String {
        Self.fullDayNames[day] ?? day.uppercased()
    }

    private var amSlotID: String { "\(day)-am" }
    private var pmSlotID: String { "\(day)-pm" }

    private var dayAccessibilitySummary: String {
        let today = isToday ? ", aujourd’hui" : ""
        return "\(fullDayName.capitalized)\(today). \(slotSummary(moment: .am, session: amSession, exercises: amExercises)) \(slotSummary(moment: .pm, session: pmSession, exercises: pmExercises))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(fullDayName)
                    .font(.appCaption.weight(.bold))
                    .tracking(1)
                    .foregroundColor(isToday ? .forge : .appTextPrimary)
                if isToday {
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
            .accessibilityLabel(dayAccessibilitySummary)

            HStack(alignment: .top, spacing: 8) {
                slot(
                    moment: .am,
                    session: amSession,
                    exercises: amExercises,
                    slotID: amSlotID
                )
                slot(
                    moment: .pm,
                    session: pmSession,
                    exercises: pmExercises,
                    slotID: pmSlotID
                )
            }

            if expandedSlot == amSlotID, let amSession {
                preview(moment: .am, session: amSession, exercises: amExercises)
            } else if expandedSlot == pmSlotID, let pmSession {
                preview(moment: .pm, session: pmSession, exercises: pmExercises)
            }
        }
        .padding(12)
        .background(Color.appCard)
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .stroke(isToday ? Color.forge.opacity(0.45) : Color.appSeparatorSubtle, lineWidth: 1)
        )
        .cornerRadius(.appCardRadius)
    }

    @ViewBuilder
    private func slot(
        moment: DayMoment,
        session: String?,
        exercises: [String: String],
        slotID: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let session {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expandedSlot = expandedSlot == slotID ? nil : slotID
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            momentLabel(moment)
                            Spacer()
                            Image(systemName: expandedSlot == slotID ? "chevron.up" : "chevron.down")
                                .font(.appMicro.weight(.semibold))
                                .foregroundColor(.appTextSecondary)
                                .accessibilityHidden(true)
                        }
                        Text(displaySessionName(session))
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.appTextPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(exercisesCountLabel(exercises.count))
                            .font(.appMicro)
                            .foregroundColor(.appTextSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(slotAccessibilityLabel(moment: moment, session: session, exercises: exercises))
                .accessibilityValue(expandedSlot == slotID ? "Déplié" : "Replié")
                .accessibilityHint("Affiche les exercices de la séance.")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    momentLabel(moment)
                    Text("Repos")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(10)
        .background(moment.color.opacity(session == nil ? 0.04 : 0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(moment.color.opacity(session == nil ? 0.12 : 0.25), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    private func momentLabel(_ moment: DayMoment) -> some View {
        HStack(spacing: 4) {
            Image(systemName: moment.icon)
                .font(.appMicro.weight(.regular))
            Text(moment.label)
                .font(.appMicro.weight(.bold))
                .tracking(1)
        }
        .foregroundColor(moment.color)
    }

    private func modifyButton(session: String, moment: DayMoment) -> some View {
        Button {
            onEdit(session)
        } label: {
            HStack(spacing: 4) {
                Text("Modifier")
                    .font(.appMicro.weight(.semibold))
                Image(systemName: "arrow.right")
                    .font(.appMicro.weight(.semibold))
            }
            .foregroundColor(moment.color)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(modifyAccessibilityLabel(session: session, moment: moment))
        .accessibilityHint("Ouvre cette séance dans Structure.")
    }

    private func preview(moment: DayMoment, session: String, exercises: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(moment.label) · \(displaySessionName(session))")
                .font(.appMicro.weight(.bold))
                .tracking(0.5)
                .foregroundColor(moment.color)
            if exercises.isEmpty {
                Text("Aucun exercice programmé.")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
            } else {
                ForEach(Array(exercises.sorted(by: { $0.key < $1.key }).prefix(6)), id: \.key) { exercise, scheme in
                    HStack(spacing: 8) {
                        Text(exercise)
                            .font(.appCaption)
                            .foregroundColor(.appTextPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Text(scheme)
                            .font(.appMicro.weight(.semibold))
                            .foregroundColor(moment.color)
                    }
                }
                if exercises.count > 6 {
                    Text("+ \(exercises.count - 6) autres")
                        .font(.appMicro)
                        .foregroundColor(.appTextSecondary)
                }
            }
            modifyButton(session: session, moment: moment)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceInset)
        .cornerRadius(10)
    }

    private func exercisesCountLabel(_ count: Int) -> String {
        count == 0 ? "Aucun exercice" : "\(count) exercice\(count > 1 ? "s" : "")"
    }

    private func displaySessionName(_ session: String) -> String {
        SessionNameFormat.display(session)
    }

    private func slotSummary(moment: DayMoment, session: String?, exercises: [String: String]) -> String {
        guard let session else { return "\(moment.spokenLabel), repos." }
        return "\(moment.spokenLabel), \(displaySessionName(session)), \(exercisesCountLabel(exercises.count))."
    }

    private func slotAccessibilityLabel(moment: DayMoment, session: String, exercises: [String: String]) -> String {
        "\(moment.spokenLabel), \(displaySessionName(session)), \(exercisesCountLabel(exercises.count))."
    }

    private func modifyAccessibilityLabel(session: String, moment: DayMoment) -> String {
        "Modifier \(displaySessionName(session)), \(moment.spokenLabel.lowercased()) de \(fullDayName.lowercased())"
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
                    .foregroundColor(isSelected ? .appOnSurface : Color.appOnSurface.opacity(0.55))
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
                                            .foregroundStyle(.secondary)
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
            .navigationTitle("Choisir une séance")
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
                            .foregroundColor(.gray)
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
            .navigationTitle("Nouvelle séance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }.foregroundColor(.gray)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Créer") {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty else { return }
                        hasSubmitted = true
                        onCreate(trimmed)
                        dismiss()
                    }
                    .foregroundColor(canSave ? Color.forge : .gray)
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
