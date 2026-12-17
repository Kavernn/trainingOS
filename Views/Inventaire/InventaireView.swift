import SwiftUI
import Combine
import Charts
import OSLog

private let kBaseURL = APIConfig.base
private let inventaireLogger = Logger(subsystem: "TrainingOS", category: "inventaire")

// MARK: - Catalogue serveur (C4) — tous les textes viennent de GET /api/catalogue

struct CatalogueListResponse: Decodable {
    struct Program: Decodable { let id: String; let name: String? }
    struct Option: Decodable, Hashable { let key: String; let label: String; let family: String? }
    struct Filters: Decodable { let muscles: [Option]; let equipment: [Option]; let movements: [Option] }
    struct Profile: Decodable, Hashable { let key: String; let label: String }
    struct Entry: Decodable, Identifiable, Hashable {
        var id: String { name }
        let catalogueId: String?
        let name: String
        let aliases: [String]
        let muscleGroup: String?
        let equipment: String?
        let movement: String?
        let subtitle: String
        let profile: Profile?
        let activeSessions: [String]
        enum CodingKeys: String, CodingKey {
            case catalogueId = "id", name, aliases, muscleGroup = "muscle_group", equipment, movement,
                 subtitle, profile, activeSessions = "active_sessions"
        }
    }
    let activeProgram: Program?
    let filters: Filters
    let exercises: [Entry]
    enum CodingKeys: String, CodingKey { case activeProgram = "active_program", filters, exercises }

    /// Recherche nom + alias insensible à la casse et aux accents (localizedStandardContains), filtres muscle / équipement / mouvement / programme actif. Ordre serveur conservé.
    static func filter(_ entries: [Entry], search: String, muscle: String?, equipment: String?,
                       movement: String?, inActiveProgram: Bool) -> [Entry] {
        entries.filter { e in
            (muscle == nil || e.muscleGroup == muscle) &&
            (equipment == nil || e.equipment == equipment) &&
            (movement == nil || e.movement == movement) &&
            (!inActiveProgram || !e.activeSessions.isEmpty) &&
            (search.isEmpty || e.name.localizedStandardContains(search)
             || e.aliases.contains { $0.localizedStandardContains(search) })
        }
    }
}

// MARK: - View

struct CatalogueView: View {
    @State private var catalogue: CatalogueListResponse?
    @State private var isLoading = true
    @State private var searchText = ""
    @State private var debouncedSearch = ""
    @State private var selectedMuscle: String?
    @State private var selectedEquipment: String?
    @State private var selectedMovement: String?
    @State private var filterProgram = false
    @State private var editTarget: CatalogueEditTarget?
    @State private var showAdd = false
    @State private var prefillName = ""
    @State private var showGaps = false
    @State private var gapsCount = 0
    @State private var mutationError: String?
    @State private var pendingDeletes: Set<String> = []  // names en vol
    @State private var queuedDeletes:  Set<String> = []  // names enfilés hors ligne
    @State private var loadError: String?
    @State private var pendingDelete: String?
    @State private var addToProgramTarget: ExerciseCardResponse?
    @State private var cardTarget: CatalogueCardRoute?
    @State private var variantSource: ExerciseCardResponse?

    private var entries: [CatalogueListResponse.Entry] { catalogue?.exercises ?? [] }

    var filtered: [CatalogueListResponse.Entry] {
        CatalogueListResponse.filter(entries, search: debouncedSearch, muscle: selectedMuscle,
                                     equipment: selectedEquipment, movement: selectedMovement,
                                     inActiveProgram: filterProgram)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                if isLoading {
                    CatalogueSkeletonView()
                } else if let err = loadError, catalogue == nil {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 52)).foregroundColor(.forge)
                        Text(err)
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("Réessayer") { Task { await loadData() } }
                            .buttonStyle(.borderedProminent).tint(Color.forge)
                    }
                } else {
                    VStack(spacing: 0) {
                        if let msg = loadError {
                            ErrorBannerView(error: msg,
                                onRetry: { Task { await loadData() } },
                                onDismiss: { loadError = nil })
                        }
                        mutationBanner
                        searchBar
                        muscleFilter
                        secondaryFilters
                        countLabel
                        if filtered.isEmpty {
                            emptyState
                        } else {
                            itemList
                        }
                    }
                }
            }
            .themeNavigationTitle("Catalogue")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                // Item créé seulement s'il a un contenu : un ToolbarItem vide (HStack vide)
                // s'affichait comme un bouton rond vide (iOS 26).
                if gapsCount > 0 {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button { showGaps = true } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "tag.fill")
                                    .font(.appBody.weight(.semibold))
                                    .foregroundColor(Color.forge)
                                Text("\(gapsCount)")
                                    .font(.appMicro.weight(.black))
                                    .foregroundColor(.onDanger)
                                    .padding(2)
                                    .background(Color.appDanger)
                                    .clipShape(Circle())
                                    .offset(x: 6, y: -6)
                            }
                        }
                        .accessibilityLabel("\(gapsCount) exercices à classer")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        prefillName = ""
                        showAdd = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.appBody.weight(.semibold))
                            .foregroundColor(Color.forge)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Créer un exercice")
                }
            }
            .sheet(isPresented: $showGaps) {
                ClassificationGapsSheet { newCount in
                    gapsCount = newCount
                }
            }
            .sheet(isPresented: $showAdd) {
                ExerciseFormSheet(existing: nil, prefillName: prefillName.isEmpty ? nil : prefillName) {
                    Task { await loadData() }
                }
            }
            .sheet(item: $editTarget) { target in
                ExerciseFormSheet(existing: target.values) { Task { await loadData() } }
            }
            .sheet(item: $addToProgramTarget) { target in
                AddExerciseToProgramSheet(exerciseName: target.name, scheme: target.formValues.defaultScheme) {
                    Task { await loadData() }
                }
            }
            .sheet(item: $cardTarget) { route in
                CatalogueCardSheet(route: route, actions: CatalogueCardActions(
                    edit: { card in editTarget = CatalogueEditTarget(values: ExerciseFormValues(name: card.name, card.formValues)) },
                    addToSession: { card in addToProgramTarget = card },
                    createVariant: { card in variantSource = card },
                    archive: { name in pendingDelete = name }))
            }
            .sheet(isPresented: Binding(get: { variantSource != nil }, set: { if !$0 { variantSource = nil } })) {
                if let src = variantSource {
                    let fv = src.formValues
                    CreateVariantSheet(originalName: src.name, sourceId: src.id, existingNames: entries.map(\.name),
                                       originalMuscles: fv.muscleSpecific.map { [$0] } ?? [],
                                       originalPattern: fv.movementPattern ?? "",
                                       originalScheme: fv.defaultScheme ?? "", originalCategory: "",
                                       onCreated: { _ in Task { await loadData() } })
                }
            }
        }
        .task { await loadData() }
        .onReceive(SyncManager.shared.$pendingCount) { count in
            // File vidée (succès OU rejet 4xx) : reload = état serveur réel,
            // les boutons désactivés redeviennent utilisables.
            if count == 0 && !queuedDeletes.isEmpty {
                queuedDeletes.removeAll()
                Task { await loadData() }
            }
        }
        .onChange(of: searchText) { _, new in
            if new.isEmpty {
                debouncedSearch = ""
            } else {
                Task {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if searchText == new { debouncedSearch = new }
                }
            }
        }
        .confirmationDialog(
            "Archiver \(pendingDelete ?? "") ?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Archiver", role: .destructive) {
                if let name = pendingDelete {
                    Task { await deleteItem(name) }
                    pendingDelete = nil
                }
            }
            Button("Annuler", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Ton historique et tes stats sont préservés. L'exercice n'apparaîtra plus dans le catalogue.")
        }
    }

    // MARK: – Subviews

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundColor(Color.appTextSecondary)
            TextField("Rechercher...", text: $searchText)
                .foregroundColor(.appTextPrimary)
                .tint(Color.forge)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .padding(12)
        .background(Color.appCard)
        .cornerRadius(.appFieldRadius)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var muscleFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ChipButton(label: "Tous", isSelected: selectedMuscle == nil, size: .small) { selectedMuscle = nil }
                ForEach(catalogue?.filters.muscles ?? [], id: \.key) { m in
                    ChipButton(label: m.label, isSelected: selectedMuscle == m.key, size: .small) {
                        selectedMuscle = selectedMuscle == m.key ? nil : m.key
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 6)
    }

    private var secondaryFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterMenu(title: "Équipement", options: catalogue?.filters.equipment ?? [], selection: $selectedEquipment)
                movementMenu
                if let program = catalogue?.activeProgram?.name {
                    ChipButton(label: "Dans \(program)", isSelected: filterProgram, size: .small) {
                        filterProgram.toggle()
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }

    private func filterMenu(title: String, options: [CatalogueListResponse.Option],
                            selection: Binding<String?>) -> some View {
        Menu {
            Button("Tous") { selection.wrappedValue = nil }
            ForEach(options, id: \.key) { o in
                Button { selection.wrappedValue = o.key } label: {
                    if selection.wrappedValue == o.key { Label(o.label, systemImage: "checkmark") } else { Text(o.label) }
                }
            }
        } label: {
            menuChip(options.first { $0.key == selection.wrappedValue }?.label ?? title,
                     isSelected: selection.wrappedValue != nil)
        }
    }

    /// Mouvements groupés par famille (libellés serveur).
    private var movementMenu: some View {
        let options = catalogue?.filters.movements ?? []
        let families = options.reduce(into: [String]()) { acc, o in
            if let f = o.family, !acc.contains(f) { acc.append(f) }
        }
        return Menu {
            Button("Tous") { selectedMovement = nil }
            ForEach(families, id: \.self) { family in
                Section(family) {
                    ForEach(options.filter { $0.family == family }, id: \.key) { o in
                        Button { selectedMovement = o.key } label: {
                            if selectedMovement == o.key { Label(o.label, systemImage: "checkmark") } else { Text(o.label) }
                        }
                    }
                }
            }
        } label: {
            menuChip(options.first { $0.key == selectedMovement }?.label ?? "Mouvement",
                     isSelected: selectedMovement != nil)
        }
    }

    /// Même rendu que ChipButton(.small) avec un chevron : un Menu ne peut pas contenir de Button.
    private func menuChip(_ text: String, isSelected: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .modifier(ThemeChipStyle(isSelected: isSelected, tint: Color.forge))
    }

    private var countLabel: some View {
        HStack {
            Text("\(filtered.count) exercice\(filtered.count != 1 ? "s" : "")")
                .font(.appCaption.weight(.medium))
                .foregroundColor(.appTextSecondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var emptyState: some View {
        if debouncedSearch.isEmpty {
            EmptyStateView(icon: "books.vertical.fill", title: "Catalogue vide", compact: true)
                .padding(.top, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 14) {
                EmptyStateView(icon: "magnifyingglass", title: "Aucun exercice pour « \(debouncedSearch) »", compact: true)
                Button {
                    prefillName = debouncedSearch
                    showAdd = true
                } label: {
                    Text("Créer « \(debouncedSearch) »")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(Color.forge)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Color.forge.opacity(0.12))
                        .cornerRadius(.appFieldRadius)
                        .overlay(RoundedRectangle(cornerRadius: .appFieldRadius).stroke(Color.forge.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var itemList: some View {
        List {
            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, entry in
                CatalogueRow(entry: entry,
                             trackNumber: AppTheme.shared.identity.listStyle.isPlaylist ? index + 1 : nil)
                    .listRowBackground(Color.appCard)
                    .listRowSeparatorTint(Color.appSeparator)
                    .contentShape(Rectangle())
                    .onTapGesture { cardTarget = entry.catalogueId.map(CatalogueCardRoute.init(id:)) }
                    .accessibilityAddTraits(.isButton)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: – Network

    private func loadData() async {
        isLoading = true
        defer { Task { @MainActor in isLoading = false } }
        do {
            guard let listURL = URL(string: "\(kBaseURL)/api/catalogue") else { return }
            let (listData, listResp) = try await URLSession.authed.data(from: listURL)
            if let http = listResp as? HTTPURLResponse, http.statusCode != 200 {
                throw URLError(.badServerResponse)
            }
            let list = try JSONDecoder().decode(CatalogueListResponse.self, from: listData)
            await MainActor.run { catalogue = list; loadError = nil }
        } catch {
            let msg = LoadError.from(error)?.message ?? "Impossible de charger le catalogue — réessaie."
            await MainActor.run { loadError = msg }
        }
        await loadGapsCount()
    }

    private func loadGapsCount() async {
        guard let url = URL(string: "\(kBaseURL)/api/exercises/classification_gaps") else { return }
        do {
            let (data, _) = try await URLSession.authed.data(from: url)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let total = json["total"] as? Int {
                await MainActor.run { gapsCount = total }
            }
        } catch {
            await MainActor.run {
                if loadError == nil {
                    loadError = LoadError.from(error)?.message ?? "Compteur gaps indisponible."
                }
            }
            inventaireLogger.error("loadGapsCount: \(error, privacy: .public)")
        }
    }

    @ViewBuilder
    private var mutationBanner: some View {
        let total = queuedDeletes.count
        if total > 0 {
            Text("\(total) mutation\(total > 1 ? "s" : "") en attente — hors ligne")
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 4)
        }
        if let msg = mutationError {
            Text(msg)
                .font(.appCaption)
                .foregroundColor(.appDanger)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 4)
        }
    }

    private func deleteItem(_ name: String) async {
        // Anti-double-queue : si déjà en file hors ligne, on ignore.
        guard !queuedDeletes.contains(name) else { return }
        pendingDeletes.insert(name)
        mutationError = nil
        defer { pendingDeletes.remove(name) }
        do {
            try await APIService.shared.deleteExerciseItem(name: name)
            // Succès serveur UNIQUEMENT : retrait de la liste APRÈS confirmation
            // (règle anti-optimiste : pas de disparition qui réapparaît si rejet).
            await loadData()
        } catch APIError.queuedOffline {
            queuedDeletes.insert(name)
        } catch APIError.serverError(_, let msg) {
            mutationError = msg.isEmpty ? "Erreur serveur" : msg
        } catch {
            mutationError = "Erreur réseau — réessaie"
        }
    }
}

// MARK: - Row

struct CatalogueRow: View {
    let entry: CatalogueListResponse.Entry
    /// Playlist (Lecteur) : numéro de piste devant le nom. nil = inchangé.
    var trackNumber: Int? = nil

    /// Couleur de présentation seulement ; le libellé vient du serveur.
    static func profileColor(_ key: String) -> Color {
        switch key {
        case "compound_heavy":       return .statusRed
        case "compound_hypertrophy": return .statusOrange
        case "isolation":            return .statusYellow
        case "endurance":            return .statusCyan
        default:                     return .statusPurple   // explosive
        }
    }

    /// Badge de profil : jetons Force / Hypertrophie du thème s'il en a (ThemeIdentity.tags),
    /// sinon couleur de statut sur fond à 15 %, rayon 4.
    static func profileStyle(_ key: String) -> (ink: Color, background: Color, radius: CGFloat) {
        if let tags = AppTheme.shared.identity.tags {
            switch key {
            case "compound_heavy":       return (tags.forceInk, tags.forceBackground, .appPillRadius)
            case "compound_hypertrophy": return (tags.hypertrophyInk, tags.hypertrophyBackground, .appPillRadius)
            default: break
            }
        }
        let color = profileColor(key)
        return (color, color.opacity(0.15), 4)
    }

    var icon: String {
        switch entry.equipment {
        case "barbell", "landmine": return "chart.bar.fill"
        case "dumbbell":            return "dumbbell.fill"
        case "cable_single":        return "link"
        case "cable_double":        return "arrow.left.and.right.circle"
        case "bodyweight":          return "figure.walk"
        case "endurance":           return "timer"
        default:                    return "figure.strengthtraining.traditional"
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.appBody)
                .foregroundColor(Color.forge)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: .appPillRadius).fill(Color.forge.opacity(0.12)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(trackNumber.map { "\($0). \(entry.name)" } ?? entry.name)
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                    if let p = entry.profile {
                        let style = Self.profileStyle(p.key)
                        Text(p.label)
                            .font(.appMicro.weight(.bold))
                            .foregroundColor(style.ink)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(style.background)
                            .cornerRadius(style.radius)
                    }
                }
                Text(entry.subtitle)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                if !entry.activeSessions.isEmpty {
                    Label(entry.activeSessions.joined(separator: " · "), systemImage: "calendar")
                        .font(.appCaption.weight(.medium))
                        .foregroundColor(Color.forge)
                        .labelStyle(.titleAndIcon)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.appCaption)
                .foregroundColor(.appTextTertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Skeleton

private struct CatalogueSkeletonView: View {
    @State private var shimmer = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<12, id: \.self) { i in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: .appPillRadius)
                        .fill(Color.appSurfaceInset)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: .appPillRadius)
                            .fill(Color.appSurfaceInset)
                            .frame(width: CGFloat([140, 110, 160, 90, 130][i % 5]), height: 12)
                        RoundedRectangle(cornerRadius: .appPillRadius)
                            .fill(Color.appSurfaceInset)
                            .frame(width: CGFloat([80, 60, 100, 70, 90][i % 5]), height: 9)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .opacity(shimmer ? 0.5 : 1.0)
                .animation(.easeInOut(duration: 0.9).repeatForever().delay(Double(i) * 0.05), value: shimmer)
                Divider().background(Color.appSeparatorSubtle).padding(.horizontal, 16)
            }
            Spacer()
        }
        .onAppear { shimmer = true }
    }
}

// MARK: - Flow Layout (muscle chips)

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 0
        var x: CGFloat = 0; var y: CGFloat = 0; var rowH: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x + s.width > maxW && x > 0 { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX; var y = bounds.minY; var rowH: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX && x > bounds.minX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            sv.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Fiche (C5) — GET /api/exercises/<id>, tous les textes rédigés par le serveur

private let catalogueDecoder: JSONDecoder = {
    let d = JSONDecoder()
    d.keyDecodingStrategy = .convertFromSnakeCase
    return d
}()

struct CatalogueCardRoute: Identifiable, Hashable { let id: String }

/// Modification depuis la fiche : valeurs pré-remplies du formulaire.
struct CatalogueEditTarget: Identifiable {
    let values: ExerciseFormValues
    var id: String { values.id ?? values.name }
}

struct ExerciseCardResponse: Decodable, Identifiable {
    struct Attribute: Decodable, Hashable { let label: String; let value: String }
    struct Session: Decodable, Hashable { let name: String; let prescription: String? }
    struct Program: Decodable, Hashable { let name: String?; let active: Bool; let sessions: [Session] }
    struct Merged: Decodable { let text: String }
    struct Performance: Decodable {
        let kind: String?; let label: String?; let unit: String?; let current: Double?; let best: Double?
        let currentText: String?; let bestText: String?
    }
    struct Point: Decodable, Hashable { let date: String; let value: Double }
    struct LastSession: Decodable, Hashable { let date: String; let dateText: String; let summary: String; let fromName: String? }
    struct Alternative: Decodable, Hashable { let id: String?; let name: String; let subtitle: String }
    let id: String?
    let name: String
    let attributes: [Attribute]
    let programs: [Program]
    let merged: Merged?
    let performance: Performance
    let progression: [Point]
    let lastSessions: [LastSession]
    let alternatives: [Alternative]
    /// Valeurs brutes pour le formulaire en modification (C6a).
    struct FormValues: Decodable {
        let id: String?; let alternateName: String?; let movementPattern: String?; let muscleSpecific: String?
        let secondaryMuscles: [String]?; let weightType: String?; let trackingType: String?
        let defaultScheme: String?; let restSeconds: Int?; let increment: Double?; let barWeight: Double?
        let isUnilateral: Bool?; let tips: String?
    }
    let formValues: FormValues

    /// Archivé avec remplaçant : le serveur renvoie { redirect_id } (C3).
    struct Redirect: Decodable { let redirectId: String }

    enum Loaded { case card(ExerciseCardResponse), redirect(String) }

    static func decode(_ data: Data) throws -> Loaded {
        if let r = try? catalogueDecoder.decode(Redirect.self, from: data) { return .redirect(r.redirectId) }
        return .card(try catalogueDecoder.decode(ExerciseCardResponse.self, from: data))
    }
}

/// Actions de la fiche, exécutées par la liste après fermeture de la feuille.
struct CatalogueCardActions {
    let edit: (ExerciseCardResponse) -> Void
    let addToSession: (ExerciseCardResponse) -> Void
    let createVariant: (ExerciseCardResponse) -> Void
    let archive: (String) -> Void       // nom
}

struct CatalogueCardSheet: View {
    let route: CatalogueCardRoute
    let actions: CatalogueCardActions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CatalogueCardContent(exerciseId: route.id, actions: actions, close: { dismiss() })
                .navigationDestination(for: CatalogueCardRoute.self) { alt in
                    CatalogueCardContent(exerciseId: alt.id, actions: actions, close: { dismiss() })
                }
        }
    }
}

private struct CatalogueCardContent: View {
    let exerciseId: String
    let actions: CatalogueCardActions
    let close: () -> Void

    @State private var card: ExerciseCardResponse?
    @State private var loadError: String?

    var body: some View {
        ZStack {
            Color.appBg.ignoresSafeArea()
            if let card {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        // Nom en tête du contenu, sur plusieurs lignes : un grand titre de barre ne passe pas à la ligne.
                        Text(card.name)
                            .themeTitle(size: 22).font(.appTitle)
                            .foregroundColor(.appTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        attributesSection(card)
                        performanceSection(card)
                        if !card.lastSessions.isEmpty { lastSessionsSection(card.lastSessions) }
                        if !card.programs.isEmpty { programsSection(card.programs) }
                        if !card.alternatives.isEmpty { alternativesSection(card.alternatives) }
                        actionsSection(card)
                    }
                    .padding(16)
                }
            } else if let loadError {
                VStack(spacing: 12) {
                    ErrorBannerView(error: loadError, onRetry: { Task { await load() } }, onDismiss: {})
                }
                .padding(16)
            } else {
                ProgressView().tint(Color.forge)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Fermer")
            }
            if let card {
                ToolbarItem(placement: .primaryAction) {
                    Button { run { actions.edit(card) } } label: {
                        Image(systemName: "pencil")
                            .font(.appBody.weight(.semibold))
                            .foregroundColor(Color.forge)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Modifier l'exercice")
                }
            }
        }
        .task(id: exerciseId) { await load() }
    }

    private func run(_ action: @escaping () -> Void) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    // MARK: Sections

    @ViewBuilder
    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        if AppTheme.shared.identity.hasWindowBar {
            // Lecteur : fenêtre, le titre passe dans la barre.
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(windowTitle: title)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(title.uppercased())
                    .font(.appCaption.weight(.black)).tracking(2)
                    .foregroundColor(.appTextSecondary)
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appCard)
            .cornerRadius(.appFieldRadius)
        }
    }

    private func attributesSection(_ c: ExerciseCardResponse) -> some View {
        section("Attributs") {
            ForEach(c.attributes, id: \.self) { a in StatRow(label: a.label, value: a.value) }
        }
    }

    @ViewBuilder
    private func performanceSection(_ c: ExerciseCardResponse) -> some View {
        let p = c.performance
        section("Progression") {
            if let label = p.label, let cur = p.currentText, let best = p.bestText {
                StatRow(label: "\(label) — dernière séance", value: cur)
                StatRow(label: "\(label) — record", value: best, valueColor: Color.forge)
                if c.progression.count > 1 {
                    Chart(Array(c.progression.enumerated()), id: \.offset) { i, pt in
                        LineMark(x: .value("Séance", i), y: .value(label, pt.value))
                            .foregroundStyle(AppTheme.shared.identity.oscilloscope?.trace ?? Color.forge)   // segments droits, comme l'écran Indicateur
                    }
                    .chartXAxis(.hidden)
                    .chartYScale(domain: .automatic(includesZero: false))
                    .oscilloscopePlot()
                    .frame(height: 90)
                    .accessibilityLabel("Progression : \(label)")
                }
            } else {
                Text("Aucune séance enregistrée")
                    .font(.appCaption).foregroundColor(.appTextSecondary)
            }
            if let merged = c.merged {
                Text(merged.text).font(.appCaption).foregroundColor(.appTextSecondary)
            }
        }
    }

    private func lastSessionsSection(_ sessions: [ExerciseCardResponse.LastSession]) -> some View {
        section("Dernières séances") {
            ForEach(sessions, id: \.self) { s in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(s.dateText)
                            .font(.appCaption.weight(.semibold))
                            .foregroundColor(.appTextSecondary)
                            .frame(width: 56, alignment: .leading)
                        Text(s.summary)
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.appTextPrimary)
                    }
                    if let from = s.fromName {
                        Text("sous le nom \(from)")
                            .font(.appMicro).foregroundColor(.appTextSecondary)
                            .padding(.leading, 64)
                    }
                }
            }
        }
    }

    private func programsSection(_ programs: [ExerciseCardResponse.Program]) -> some View {
        section("Dans tes programmes") {
            ForEach(programs, id: \.self) { p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(p.name ?? "Programme")
                            .font(.appLabel.weight(.semibold))
                            .foregroundColor(.appTextPrimary)
                        if p.active {
                            Text("Actif")
                                .font(.appMicro.weight(.bold))
                                .foregroundColor(Color.forge)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.forge.opacity(0.15))
                                .clipShape(Capsule())
                        }
                    }
                    ForEach(p.sessions, id: \.self) { s in
                        StatRow(label: s.name, value: s.prescription ?? "—", compact: true)
                    }
                }
            }
        }
    }

    private func alternativesSection(_ alts: [ExerciseCardResponse.Alternative]) -> some View {
        section("Alternatives") {
            ForEach(alts, id: \.self) { a in
                if let id = a.id {
                    NavigationLink(value: CatalogueCardRoute(id: id)) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name).font(.appLabel.weight(.semibold)).foregroundColor(.appTextPrimary)
                                Text(a.subtitle).font(.appCaption).foregroundColor(.appTextSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.appCaption).foregroundColor(.appTextSecondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func actionsSection(_ c: ExerciseCardResponse) -> some View {
        VStack(spacing: 10) {
            PrimaryButton(title: "Ajouter à une séance", icon: "plus.circle.fill") {
                run { actions.addToSession(c) }
            }
            if c.id != nil {
                PrimaryButton(title: "Créer une variante", icon: "arrow.triangle.branch", style: .outlined) {
                    run { actions.createVariant(c) }
                }
            }
            Button("Archiver l'exercice") { run { actions.archive(c.name) } }
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .frame(minHeight: 44)
        }
        .padding(.top, 8)
    }

    // MARK: Réseau

    private func load(id: String? = nil) async {
        let target = id ?? exerciseId
        guard let url = URL(string: "\(kBaseURL)/api/exercises/\(target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? target)") else { return }
        do {
            let (data, resp) = try await URLSession.authed.data(from: url)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
            switch try ExerciseCardResponse.decode(data) {
            case .card(let c): card = c; loadError = nil
            case .redirect(let newId) where id == nil: await load(id: newId)
            case .redirect: throw URLError(.cannotParseResponse)   // une seule redirection
            }
        } catch {
            loadError = LoadError.from(error)?.message ?? "Fiche indisponible — réessaie."
            inventaireLogger.error("card load: \(error, privacy: .public)")
        }
    }

}

// MARK: - Formulaire (C5) — choix de GET /api/exercises/form_options, encadré POST /api/exercises/deduce

struct ExerciseFormOptions: Decodable {
    struct Option: Decodable, Hashable { let key: String; let label: String }
    struct Family: Decodable, Hashable { let family: String; let options: [Option] }
    struct MuscleGroup: Decodable, Hashable { let group: String; let muscles: [String] }
    let movements: [Family]
    let muscles: [MuscleGroup]
    let equipment: [Option]
    let tracking: [Option]
    let barWeightEquipment: [String]
    let secondaryMax: Int
    struct Rest: Decodable, Hashable { let seconds: Int; let label: String }
    let rest: [Rest]

    static func decode(_ data: Data) throws -> ExerciseFormOptions {
        try catalogueDecoder.decode(ExerciseFormOptions.self, from: data)
    }
}

struct ExerciseDeduction: Decodable, Equatable {
    struct Item: Decodable, Hashable { let label: String; let value: String }
    let items: [Item]
    let errors: [String]

    static func decode(_ data: Data) throws -> ExerciseDeduction {
        try catalogueDecoder.decode(ExerciseDeduction.self, from: data)
    }
}

/// Valeurs saisies. Le serveur déduit groupe, catégorie, type, badge, pattern et muscles :
/// l'app ne les envoie jamais (C5c/C5d).
struct ExerciseFormValues: Equatable {
    var id: String?
    var name = ""
    var alias = ""
    var movement = ""
    var muscle = ""
    var secondary: [String] = []
    var equipment = ""
    var tracking = "reps"
    var scheme = ""
    var rest: Int?
    var increment = "5"
    var barWeight = "45"
    var unilateral = false
    var notes = ""

    init() {}
    /// Pré-remplissage en modification : valeurs brutes de la fiche (form_values), jamais
    /// /api/inventaire_data. Champ absent → valeur du formulaire vide (le serveur garde la colonne
    /// seulement si le champ n'est pas envoyé : ici tous les champs du formulaire sont envoyés).
    init(name: String, _ f: ExerciseCardResponse.FormValues) {
        id = f.id; self.name = name; alias = f.alternateName ?? ""
        movement = f.movementPattern ?? ""; muscle = f.muscleSpecific ?? ""; secondary = f.secondaryMuscles ?? []
        equipment = f.weightType ?? ""; tracking = f.trackingType ?? "reps"; scheme = f.defaultScheme ?? ""
        rest = f.restSeconds; increment = f.increment.map(Self.plain) ?? "5"
        barWeight = f.barWeight.map(Self.plain) ?? "45"; unilateral = f.isUnilateral ?? false; notes = f.tips ?? ""
    }

    /// Valeur pré-remplie d'un champ numérique (« 5 », « 2.5 »).
    static func plain(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(v) }

    /// Enregistrer : nom, mouvement, équipement, prescription, repos, et un encadré déduit SANS erreur.
    func canSave(deduction: ExerciseDeduction?) -> Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !movement.isEmpty && !equipment.isEmpty
            && !scheme.trimmingCharacters(in: .whitespaces).isEmpty
            && rest != nil && deduction?.errors.isEmpty == true
    }

    private static func trimmed(_ s: String) -> Any {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? NSNull() : t
    }

    /// Clé de relance de l'encadré : change quand un choix envoyé à /deduce change.
    var deduceKey: String { [movement, muscle, secondary.joined(separator: ","), equipment, tracking, scheme].joined(separator: "|") }

    var deduceBody: [String: Any] {
        ["movement_pattern": movement, "muscle_specific": muscle, "secondary_muscles": secondary,
         "weight_type": equipment, "tracking_type": tracking, "default_scheme": scheme]
    }

    /// Corps de /api/save_exercise. Modification = par id (C0a) ; sans id en modification → nil.
    func saveBody(editing: Bool, barWeightEquipment: [String]) -> [String: Any]? {
        var body: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespaces),
            "alternate_name": Self.trimmed(alias),
            "movement_pattern": movement,
            "muscle_specific": muscle,
            "secondary_muscles": secondary,
            "weight_type": equipment,
            "tracking_type": tracking,
            "default_scheme": scheme.trimmingCharacters(in: .whitespaces),
            "rest_seconds": rest.map { $0 as Any } ?? NSNull(),
            "increment": Double(increment.replacingOccurrences(of: ",", with: ".")) ?? 5,
            "is_unilateral": unilateral,
            "tips": Self.trimmed(notes),
        ]
        if barWeightEquipment.contains(equipment) {
            body["bar_weight"] = Double(barWeight.replacingOccurrences(of: ",", with: ".")) ?? 0
        }
        if editing {
            guard let id else { return nil }
            body["id"] = id
        }
        return body
    }
}

struct ExerciseFormSheet: View {
    let existing: ExerciseFormValues?
    var prefillName: String? = nil
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var v = ExerciseFormValues()
    @State private var options: ExerciseFormOptions?
    @State private var deduction: ExerciseDeduction?
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var isSaving = false

    private var isEditing: Bool { existing != nil }
    private var canSave: Bool { v.canSave(deduction: deduction) && !isSaving }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                if let options {
                    form(options)
                } else if let loadError {
                    ErrorBannerView(error: loadError, onRetry: { Task { await loadOptions() } }, onDismiss: {})
                        .padding(16)
                } else {
                    ProgressView().tint(Color.forge)
                }
            }
            .themeNavigationTitle(isEditing ? "Modifier" : "Nouvel exercice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Annuler").fixedSize() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { Text(isEditing ? "Enregistrer" : "Créer").fixedSize() }
                        .disabled(!canSave)
                }
            }
        }
        .onAppear {
            if let existing { v = existing } else if let prefillName { v.name = prefillName }
        }
        .task { await loadOptions() }
        .task(id: v.deduceKey) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await deduce()
        }
    }

    private func label(_ key: String, in opts: [ExerciseFormOptions.Option]) -> String? {
        opts.first { $0.key == key }?.label
    }

    private func form(_ o: ExerciseFormOptions) -> some View {
        let movementLabel = o.movements.flatMap(\.options).first { $0.key == v.movement }?.label
        return Form {
            Section(themed: "Nom") {
                TextField("Nom de l'exercice", text: $v.name)
                TextField("Autre nom (optionnel)", text: $v.alias)
            }
            .listRowBackground(Color.appCard)

            Section(themed: "Mouvement") {
                Menu {
                    ForEach(o.movements, id: \.self) { f in
                        Section(f.family) {
                            ForEach(f.options, id: \.self) { opt in Button(opt.label) { v.movement = opt.key } }
                        }
                    }
                } label: { choiceRow("Mouvement", movementLabel) }
            }
            .listRowBackground(Color.appCard)

            Section(themed: "Muscles") {
                Menu {
                    ForEach(o.muscles, id: \.self) { g in
                        Section(g.group) {
                            ForEach(g.muscles, id: \.self) { m in
                                Button(m) { v.muscle = m; v.secondary.removeAll { $0 == m } }
                            }
                        }
                    }
                } label: { choiceRow("Muscle principal", v.muscle.isEmpty ? nil : v.muscle) }
                ForEach(v.secondary, id: \.self) { m in
                    HStack {
                        Text(m).font(.appLabel).foregroundColor(.appTextPrimary)
                        Spacer()
                        Button { v.secondary.removeAll { $0 == m } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.appTextSecondary)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Retirer \(m)")
                    }
                }
                if v.secondary.count < o.secondaryMax {
                    Menu {
                        ForEach(o.muscles, id: \.self) { g in
                            Section(g.group) {
                                ForEach(g.muscles.filter { $0 != v.muscle && !v.secondary.contains($0) }, id: \.self) { m in
                                    Button(m) { v.secondary.append(m) }
                                }
                            }
                        }
                    } label: {
                        Label("Ajouter un muscle secondaire", systemImage: "plus.circle")
                            .font(.appLabel).foregroundColor(Color.forge)
                    }
                }
            }
            .listRowBackground(Color.appCard)

            Section(themed: "Équipement") {
                Picker("Équipement", selection: $v.equipment) {
                    Text("Choisir…").tag("")
                    ForEach(o.equipment, id: \.self) { e in Text(e.label).tag(e.key) }
                }
                .pickerStyle(.menu)
                if o.barWeightEquipment.contains(v.equipment) {
                    HStack {
                        Text("Poids de la barre (lb)").foregroundColor(.appTextSecondary)
                        Spacer()
                        TextField("45", text: $v.barWeight)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                    }
                }
                Toggle("Unilatéral", isOn: $v.unilateral).tint(Color.appToggle)
            }
            .listRowBackground(Color.appCard)

            Section(themed: "Mesure et prescription") {
                Picker("Mesure", selection: $v.tracking) {
                    ForEach(o.tracking, id: \.self) { t in Text(t.label).tag(t.key) }
                }
                .pickerStyle(.menu)
                HStack {
                    Text("Prescription").foregroundColor(.appTextSecondary)
                    Spacer()
                    TextField("3x8-12", text: $v.scheme)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                HStack {
                    Text("Incrément (lb)").foregroundColor(.appTextSecondary)
                    Spacer()
                    TextField("5", text: $v.increment)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                }
                Picker("Repos", selection: $v.rest) {
                    Text("Choisir…").tag(Int?.none)
                    ForEach(o.rest, id: \.self) { r in Text(r.label).tag(Int?.some(r.seconds)) }
                }
                .pickerStyle(.menu)
            }
            .listRowBackground(Color.appCard)

            Section(themed: "Déduit automatiquement") {
                if let d = deduction {
                    ForEach(d.items, id: \.self) { StatRow(label: $0.label, value: $0.value) }
                    ForEach(d.errors, id: \.self) { e in
                        Label(e, systemImage: "exclamationmark.circle")
                            .font(.appCaption).foregroundColor(.appDanger)
                    }
                } else {
                    ProgressView().tint(Color.forge)
                }
            }
            .listRowBackground(Color.appCard)

            Section(themed: "Notes") {
                TextField("Repères techniques", text: $v.notes, axis: .vertical).lineLimit(2...6)
            }
            .listRowBackground(Color.appCard)

            if let saveError {
                Section {
                    Text(saveError).font(.appCaption).foregroundColor(.appDanger)
                }
                .listRowBackground(Color.appCard)
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .foregroundColor(.appTextPrimary)
    }

    private func choiceRow(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title).foregroundColor(.appTextPrimary)
            Spacer()
            Text(value ?? "Choisir…").foregroundColor(value == nil ? .appTextSecondary : Color.forge)
            Image(systemName: "chevron.up.chevron.down").font(.appCaption).foregroundColor(.appTextSecondary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: Réseau

    private func loadOptions() async {
        guard let url = URL(string: "\(kBaseURL)/api/exercises/form_options") else { return }
        do {
            let (data, resp) = try await URLSession.authed.data(from: url)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
            options = try ExerciseFormOptions.decode(data)
            loadError = nil
        } catch {
            loadError = LoadError.from(error)?.message ?? "Choix du formulaire indisponibles — réessaie."
            inventaireLogger.error("form options: \(error, privacy: .public)")
        }
    }

    private func deduce() async {
        guard let url = URL(string: "\(kBaseURL)/api/exercises/deduce") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            req.httpBody = try JSONSerialization.data(withJSONObject: v.deduceBody)
            let (data, resp) = try await URLSession.authed.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
            deduction = try ExerciseDeduction.decode(data)
        } catch {
            // Pas de déduction = pas d'enregistrement (canSave exige un encadré sans erreur).
            deduction = ExerciseDeduction(items: [], errors: ["Déduction indisponible — vérifie la connexion"])
            inventaireLogger.error("deduce: \(error, privacy: .public)")
        }
    }

    private func save() async {
        guard let options,
              let body = v.saveBody(editing: isEditing, barWeightEquipment: options.barWeightEquipment) else {
            saveError = "Exercice sans identifiant — recharge le catalogue"
            return
        }
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            try await APIService.shared.saveExercise(body)
            onSaved()
            dismiss()
        } catch APIError.serverError(_, let msg) {
            saveError = msg.isEmpty ? "Erreur serveur" : msg
        } catch {
            saveError = "Erreur réseau — réessaie"
        }
    }
}


// MARK: - Add to Programme Sheet

struct AddExerciseToProgramSheet: View {
    let exerciseName: String
    let scheme: String?
    let onAdded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var seances: [String] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var pendingSeance: String? = nil
    @State private var addError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                if isLoading {
                    ProgressView().tint(Color.forge)
                } else if let msg = loadError {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .themeTitle(size: 22).font(.appTitle).foregroundColor(.forge)
                        Text(msg)
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("Réessayer") { Task { await loadSeances() } }
                            .buttonStyle(.borderedProminent).tint(Color.forge)
                    }
                    .padding(.top, 60)
                } else if seances.isEmpty {
                    EmptyStateView(icon: "list.bullet.clipboard", title: "Aucune séance dans ton programme", compact: true)
                        .padding(.top, 60)
                } else {
                    VStack(spacing: 0) {
                        if let msg = addError {
                            Text(msg)
                                .font(.appCaption)
                                .foregroundColor(.appDanger)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.top, 8)
                        }
                        List {
                            Section {
                                ForEach(seances, id: \.self) { seance in
                                    Button {
                                        guard pendingSeance == nil else { return }
                                        Task { await addTo(seance: seance) }
                                    } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: "dumbbell.fill")
                                            .font(.appLabel)
                                            .foregroundColor(Color.appTextSecondary)
                                            .frame(width: 28)
                                        Text(seance)
                                            .font(.appLabel.weight(.semibold))
                                            .foregroundColor(.appTextPrimary)
                                        Spacer()
                                        if pendingSeance == seance {
                                            ProgressView().tint(.forge).scaleEffect(0.8)
                                        } else {
                                            Image(systemName: "plus.circle")
                                                .foregroundColor(.statusGreen)
                                                .font(.appBody)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.appCard)
                                .listRowSeparatorTint(Color.appSeparator)
                            }
                        } header: {
                            Text("Ajouter à quelle séance ?")
                                .font(.appCaption.weight(.semibold))
                                .foregroundColor(Color.appTextSecondary)
                                .textCase(nil)
                        }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .themeNavigationTitle(exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }.foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .task { await loadSeances() }
    }

    private func loadSeances() async {
        isLoading = true
        defer { Task { @MainActor in isLoading = false } }
        loadError = nil
        guard let url = URL(string: "\(kBaseURL)/api/programme_data") else { return }
        do {
            let (data, _) = try await URLSession.authed.data(from: url)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let prog = json["full_program"] as? [String: Any] {
                let names = prog.keys.sorted()
                await MainActor.run { seances = names }
            }
        } catch {
            await MainActor.run {
                loadError = LoadError.from(error)?.message ?? "Programme indisponible — réessaie."
            }
            inventaireLogger.error("loadSeances: \(error, privacy: .public)")
        }
    }

    private func addTo(seance seanceName: String) async {
        await MainActor.run { pendingSeance = seanceName; addError = nil }
        // Prescription du catalogue, jamais inventée : absente → échec visible.
        guard let scheme = self.scheme?.trimmingCharacters(in: .whitespaces), !scheme.isEmpty else {
            await MainActor.run { pendingSeance = nil; addError = "Cet exercice n'a pas de prescription : complète sa fiche." }
            return
        }
        do {
            try await APIService.shared.postProgrammeMutation([
                "action": "add", "jour": seanceName,
                "exercise": exerciseName, "scheme": scheme
            ])
            // Succès serveur UNIQUEMENT : dismiss + onAdded (règle anti-optimiste).
            // postProgrammeMutation = POST direct, pas de queuedOffline par design
            // (voir APIService+Workout : les mutations de structure ne sont jamais
            // enfilées).
            await MainActor.run {
                pendingSeance = nil
                onAdded()
                dismiss()
            }
        } catch APIError.serverError(_, let msg) {
            await MainActor.run {
                pendingSeance = nil
                addError = msg.isEmpty ? "Erreur serveur" : msg
            }
        } catch {
            await MainActor.run {
                pendingSeance = nil
                addError = "Erreur réseau — réessaie"
            }
        }
    }
}

// MARK: - ClassificationGapsSheet

private struct ClassificationGap: Identifiable, Decodable {
    var id: String { name }
    let name: String
    let currentMuscleGroup:   String?
    let currentMuscleSpecific: String?
    let suggestedMuscleGroup:  String?
    let suggestedMuscleSpecific: String?
    let suggestedMovementPattern: String?

    enum CodingKeys: String, CodingKey {
        case name
        case currentMuscleGroup      = "current_muscle_group"
        case currentMuscleSpecific   = "current_muscle_specific"
        case suggestedMuscleGroup    = "suggested_muscle_group"
        case suggestedMuscleSpecific  = "suggested_muscle_specific"
        case suggestedMovementPattern = "suggested_movement_pattern"
    }
}

struct ClassificationGapsSheet: View {
    let onCountChange: (Int) -> Void

    @State private var gaps: [ClassificationGap] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var appliedNames: Set<String> = []
    @State private var skippedNames: Set<String> = []
    @State private var applyingName: String?
    @State private var applyErrors: [String: String] = [:]   // par nom d'exo
    @State private var queuedApplies: Set<String> = []       // par nom d'exo (hors ligne)
    @Environment(\.dismiss) private var dismiss

    private var visible: [ClassificationGap] {
        gaps.filter { !skippedNames.contains($0.name) && !appliedNames.contains($0.name) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.appBg.ignoresSafeArea()
                if isLoading {
                    ProgressView().tint(.forge)
                } else if let msg = loadError {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .themeTitle(size: 22).font(.appTitle).foregroundColor(.forge)
                        Text(msg)
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("Réessayer") { Task { await loadGaps() } }
                            .buttonStyle(.borderedProminent).tint(Color.forge)
                    }
                } else if visible.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 44))
                            .foregroundColor(.statusGreen)
                        Text("Tout est classifié")
                            .themeTitle(size: 22).font(.appTitle)
                            .foregroundColor(.appTextPrimary)
                        Text("Tous les exercices ont un groupe musculaire et un muscle spécifique.")
                            .font(.appBody)
                            .foregroundColor(Color.appTextSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        Section {
                            Text("Ces exercices ont des suggestions basées sur leur nom. Applique-les un à un ou passe.")
                                .font(.appCaption)
                                .foregroundColor(Color.appTextSecondary)
                                .listRowBackground(Color.appBg)
                        }
                        ForEach(visible) { gap in
                            gapRow(gap)
                                .listRowBackground(Color.appCard)
                                .listRowSeparatorTint(Color.appSeparator)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .themeNavigationTitle("\(visible.count) suggestion\(visible.count == 1 ? "" : "s")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }.foregroundColor(Color.appTextSecondary)
                }
            }
        }
        .task { await loadGaps() }
        .onReceive(SyncManager.shared.$pendingCount) { count in
            // File vidée : les classifications hors ligne sont rejouées. On
            // marque appliquées + reload pour refléter l'état serveur.
            if count == 0 && !queuedApplies.isEmpty {
                for name in queuedApplies { appliedNames.insert(name) }
                queuedApplies.removeAll()
                onCountChange(visible.count)
                Task { await loadGaps() }
            }
        }
    }

    @ViewBuilder
    private func gapRow(_ gap: ClassificationGap) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(gap.name)
                .font(.appBody.weight(.semibold))
                .foregroundColor(.appTextPrimary)

            VStack(alignment: .leading, spacing: 3) {
                if let mg = gap.suggestedMuscleGroup ?? gap.currentMuscleGroup {
                    tagLine(icon: "person.crop.circle", label: "Groupe", value: mg, color: .statusBlue)
                }
                if let ms = gap.suggestedMuscleSpecific {
                    tagLine(icon: "target", label: "Spécifique", value: ms, color: .forge)
                }
                if let mp = gap.suggestedMovementPattern {
                    tagLine(icon: "arrow.triangle.2.circlepath", label: "Pattern", value: mp, color: .statusPurple)
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task { await applyGap(gap) }
                } label: {
                    HStack(spacing: 4) {
                        if applyingName == gap.name {
                            ProgressView().tint(.onAccent).scaleEffect(0.7)
                        } else {
                            Image(systemName: "checkmark")
                        }
                        Text("Appliquer")
                    }
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(Color.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.forge)
                    .cornerRadius(.appPillRadius)
                }
                .buttonStyle(.plain)
                .disabled(applyingName != nil || queuedApplies.contains(gap.name))

                Button {
                    withAnimation { skippedNames.insert(gap.name) }
                    onCountChange(visible.count - 1)
                } label: {
                    Text("Passer")
                        .font(.appLabel)
                        .foregroundColor(Color.appTextSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Color.appSurfaceInset)
                        .cornerRadius(.appPillRadius)
                }
                .buttonStyle(.plain)
                .disabled(applyingName != nil)
            }
            if let msg = applyErrors[gap.name] {
                Text(msg)
                    .font(.appCaption)
                    .foregroundColor(.appDanger)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if queuedApplies.contains(gap.name) {
                Text("En attente — hors ligne")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
    }

    private func tagLine(icon: String, label: String, value: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundColor(color)
            Text("\(label): ")
                .font(.appCaption)
                .foregroundColor(Color.appTextSecondary)
            + Text(value)
                .font(.appCaption.weight(.semibold))
                .foregroundColor(Color.appOnSurface)
        }
    }

    private func loadGaps() async {
        isLoading = true
        defer { Task { @MainActor in isLoading = false } }
        loadError = nil
        guard let url = URL(string: "\(kBaseURL)/api/exercises/classification_gaps") else { return }
        do {
            let (data, _) = try await URLSession.authed.data(from: url)
            if let json = try? JSONDecoder().decode([String: [ClassificationGap]].self, from: data),
               let loaded = json["gaps"] {
                await MainActor.run { gaps = loaded }
                onCountChange(loaded.count)
            }
        } catch {
            await MainActor.run {
                loadError = LoadError.from(error)?.message ?? "Gaps indisponibles — réessaie."
            }
            inventaireLogger.error("loadGaps: \(error, privacy: .public)")
        }
    }

    private func applyGap(_ gap: ClassificationGap) async {
        await MainActor.run {
            applyingName = gap.name
            applyErrors.removeValue(forKey: gap.name)
        }
        defer { Task { @MainActor in applyingName = nil } }

        var body: [String: Any] = ["name": gap.name]
        if let v = gap.suggestedMuscleGroup  ?? gap.currentMuscleGroup  { body["muscle_group"]     = v }
        if let v = gap.suggestedMuscleSpecific                           { body["muscle_specific"]  = v }
        if let v = gap.suggestedMovementPattern                          { body["movement_pattern"] = v }

        do {
            try await APIService.shared.classifyExercise(body)
            // Succès serveur UNIQUEMENT : la classification locale change
            // (le gap disparaît de la liste visible).
            await MainActor.run {
                appliedNames.insert(gap.name)
                onCountChange(visible.count)
            }
        } catch APIError.queuedOffline {
            // Hors ligne : le gap RESTE visible, bouton désactivé jusqu'au
            // rejeu (observer SyncManager plus bas).
            await MainActor.run { queuedApplies.insert(gap.name) }
        } catch APIError.serverError(_, let msg) {
            await MainActor.run {
                applyErrors[gap.name] = msg.isEmpty ? "Erreur serveur — réessaie" : msg
            }
        } catch {
            await MainActor.run {
                applyErrors[gap.name] = "Erreur réseau — réessaie"
            }
        }
    }
}
