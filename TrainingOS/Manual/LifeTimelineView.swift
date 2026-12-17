import SwiftUI

/// Ligne du temps (M3) : événements de vie, du plus récent au plus ancien, groupés par mois.
/// Filtres Tout / Détecté / Noté par toi. Textes rédigés par le serveur (display).
struct LifeTimelineView: View {
    @State private var state = Loadable<LifeEventsPayload>()
    @State private var filter: LifeTimelineFilter = .all
    @State private var showNewEvent = false
    @State private var pendingDelete: LifeEvent?
    @State private var editing: LifeEvent?
    @State private var deleteError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appCardSpacing) {
                if let payload = state.value {
                    LifeTimelineContent(events: payload.events, filter: $filter,
                                        staleError: deleteError ?? state.error?.message,
                                        onDelete: { pendingDelete = $0 }, onEdit: { editing = $0 })
                } else if let error = state.error {
                    ErrorBannerView(error: error.message, onRetry: { Task { await load() } })
                } else {
                    AppLoadingView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.horizontal, .appPagePadding)
            .padding(.bottom, 96)
        }
        .background(Color.appBg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: "Noter un événement", icon: "plus") { showNewEvent = true }
                .padding(.horizontal, .appPagePadding)
                .padding(.bottom, 8)
        }
        .refreshable { await load() }
        .themeNavigationTitle("Ligne du temps")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showNewEvent) {
            LifeEventSheet(onSaved: { Task { await load() } })
        }
        .sheet(item: $editing) { event in
            LifeEventSheet(event: event, onSaved: { Task { await load() } })
        }
        .confirmationDialog("Supprimer cet événement ?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { event in
            Button("Supprimer", role: .destructive) { Task { await delete(event) } }
        }
        .task { await load() }
    }

    private func load() async {
        let api = APIService.shared
        let seed = api.cachedSeed(for: APIService.lifeEventsCacheKey, as: LifeEventsPayload.self)
        await state.load(seed: seed.0, savedAt: seed.1) {
            try await api.fetchLifeEvents(forceRefresh: true)
        }
    }

    private func delete(_ event: LifeEvent) async {
        do {
            try await APIService.shared.deleteLifeEvent(id: event.id)
            deleteError = nil
            await load()
        } catch {
            deleteError = error.localizedDescription
        }
    }
}

enum LifeTimelineFilter: String, CaseIterable, Identifiable {
    case all = "Tout", detected = "Détecté", user = "Noté par toi"
    var id: String { rawValue }

    func keeps(_ event: LifeEvent) -> Bool {
        switch self {
        case .all: true
        case .detected: !event.isUser
        case .user: event.isUser
        }
    }

    /// Mois consécutifs (ordre du serveur conservé) → événements filtrés.
    func grouped(_ events: [LifeEvent]) -> [(month: String, events: [LifeEvent])] {
        var out: [(month: String, events: [LifeEvent])] = []
        for e in events where keeps(e) {
            if out.last?.month == e.display.month { out[out.count - 1].events.append(e) }
            else { out.append((e.display.month, [e])) }
        }
        return out
    }
}

/// Contenu sans état réseau (rendu aussi par la galerie).
struct LifeTimelineContent: View {
    let events: [LifeEvent]
    @Binding var filter: LifeTimelineFilter
    var staleError: String? = nil
    var onDelete: (LifeEvent) -> Void = { _ in }
    var onEdit: (LifeEvent) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: .appCardSpacing) {
            Text("Le contexte de ta vie, pour lire tes données.")
                .font(.appLabel)
                .foregroundColor(.appTextSecondary)
            if let staleError {
                Text(staleError).font(.appCaption).foregroundColor(.appDanger)
            }
            Picker("Filtre", selection: $filter) {
                ForEach(LifeTimelineFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            let groups = filter.grouped(events)
            if groups.isEmpty {
                EmptyStateView(icon: "calendar", title: "Aucun événement",
                               subtitle: "Blessure, maladie, voyage, stress : note-les pour lire tes données dans leur contexte.",
                               compact: true)
            }
            ForEach(groups, id: \.month) { group in
                let windowed = AppTheme.shared.identity.hasWindowBar
                VStack(alignment: .leading, spacing: 0) {
                    if !windowed { AppSectionHeader(group.month) }
                    ForEach(Array(group.events.enumerated()), id: \.element.id) { index, event in
                        LifeEventRow(event: event, isLast: index == group.events.count - 1, plain: windowed)
                            .contentShape(Rectangle())
                            .onTapGesture { onEdit(event) }
                            .contextMenu {
                                Button { onEdit(event) } label: {
                                    Label(event.isUser ? "Modifier" : "Ajouter une raison", systemImage: "pencil")
                                }
                                if event.isUser {
                                    Button(role: .destructive) { onDelete(event) } label: {
                                        Label("Supprimer", systemImage: "trash")
                                    }
                                }
                            }
                            .accessibilityAction(named: event.isUser ? "Modifier" : "Ajouter une raison") { onEdit(event) }
                            .accessibilityAction(named: "Supprimer") { if event.isUser { onDelete(event) } }
                    }
                }
                .modifier(LifeMonthWindow(title: group.month, on: windowed))
            }
        }
    }
}

/// Mois de la ligne du temps en fenêtre titrée (Lecteur) ; sinon inchangé.
private struct LifeMonthWindow: ViewModifier {
    let title: String
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.padding(.horizontal, 12).padding(.vertical, 4).glassCard(windowTitle: title) } else { content }
    }
}

/// Carte d'un événement : pastille pleine = noté par toi, creuse = détecté.
private struct LifeEventRow: View {
    let event: LifeEvent
    let isLast: Bool
    /// Dans une fenêtre de mois (Lecteur) : pas de carte propre.
    var plain = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle()
                    .fill(event.isUser ? Color.appTextPrimary : Color.clear)
                    .overlay(Circle().strokeBorder(Color.appTextPrimary, lineWidth: 2))
                    .frame(width: 12, height: 12)
                    .padding(.top, 14)
                if !isLast {
                    Rectangle().fill(Color.appSeparator).frame(width: 2).frame(maxHeight: .infinity)
                }
            }
            .frame(width: 14)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(event.display.title).font(.appBody.weight(.bold)).foregroundColor(.appTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(event.display.source).font(.appCaption).foregroundColor(.appTextSecondary)
                }
                Text(event.display.dates).font(.appCaption).foregroundColor(.appTextSecondary)
                if let excluded = event.display.excluded {
                    Text(excluded).font(.appCaption).foregroundColor(.appTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(plain ? Color.clear : Color.appCard, in: RoundedRectangle(cornerRadius: .appCardRadius))
            .overlay(RoundedRectangle(cornerRadius: .appCardRadius).strokeBorder(plain ? Color.clear : Color.appSeparator))
            .padding(.bottom, plain ? 0 : 10)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Feuille « Noter un événement » ou « Modifier » (POST / PATCH direct qui lève : pas de file hors ligne).
struct LifeEventSheet: View {
    var onSaved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var draft: LifeEventDraft
    @State private var saving = false
    @State private var error: String?

    init(event: LifeEvent? = nil, onSaved: @escaping () -> Void = {}) {
        self.onSaved = onSaved
        _draft = State(initialValue: event.map(LifeEventDraft.init(event:)) ?? LifeEventDraft(start: DisplayClock.now))
    }

    private var title: String {
        draft.editingId == nil ? "Noter un événement" : draft.isDetected ? "Ajouter une raison" : "Modifier l'événement"
    }

    var body: some View {
        NavigationStack {
            LifeEventForm(draft: $draft, error: error, saving: saving, save: { Task { await save() } })
                .themeNavigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                }
        }
        .presentationDetents([.large])
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            if let id = draft.editingId {
                try await APIService.shared.updateLifeEvent(id: id, draft)
            } else {
                try await APIService.shared.createLifeEvent(draft)
            }
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Formulaire (rendu aussi par la galerie).
struct LifeEventForm: View {
    @Binding var draft: LifeEventDraft
    var error: String? = nil
    var saving = false
    var save: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(draft.isDetected ? "Pourquoi ?" : "En une ligne").font(.appCaption).foregroundColor(.appTextSecondary)
                    TextField(draft.isDetected ? "Ex. : voyage, blessure, rush au travail…" : "Ex. : mal au dos, rhume, gros rush au travail…",
                              text: $draft.note)
                        .font(.appBody)
                        .foregroundColor(.appTextPrimary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(Color.appSurfaceInset, in: RoundedRectangle(cornerRadius: .appFieldRadius))
                        .overlay(RoundedRectangle(cornerRadius: .appFieldRadius).strokeBorder(Color.appSeparatorStrong))
                }

                // Détecté : type et dates viennent du serveur (recalculés à chaque passage), non modifiables.
                if !draft.isDetected {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Type").font(.appCaption).foregroundColor(.appTextSecondary)
                    FlowChips(selection: $draft.kind)
                }

                VStack(alignment: .leading, spacing: 8) {
                    DatePicker("Début", selection: $draft.start, displayedComponents: .date)
                    Toggle("En cours", isOn: Binding(
                        get: { draft.end == nil },
                        set: { draft.end = $0 ? nil : max(draft.start, DisplayClock.now) }))
                    if let end = draft.end {
                        DatePicker("Fin", selection: Binding(get: { end }, set: { draft.end = $0 }),
                                   in: draft.start..., displayedComponents: .date)
                    }
                }
                .font(.appBody)
                .foregroundColor(.appTextPrimary)
                .tint(Color.appToggle)
                .environment(\.locale, Locale(identifier: "fr_CA"))
                .environment(\.calendar, Calendar.mtl)   // jour choisi = jour envoyé (isoDate : Montréal)
                }

                Toggle(isOn: $draft.exclude) {
                    Text("Exclure ces jours des énoncés du Manuel (coché d'office pour blessure et maladie)")
                        .font(.appLabel)
                        .foregroundColor(.appTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .tint(Color.appToggle)

                if let error {
                    Text(error).font(.appLabel).foregroundColor(.appDanger)
                }

                PrimaryButton(title: draft.editingId == nil ? "Ajouter" : "Enregistrer", isLoading: saving,
                              isDisabled: !draft.canSave, action: save)

                Text("Programmes, décharges et pauses sont détectés tout seuls.")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .padding(.appPagePadding)
        }
        .background(Color.appBg.ignoresSafeArea())
    }
}

/// Types en pastilles : sélection = fond accent + onAccent, sinon contour.
private struct FlowChips: View {
    @Binding var selection: LifeEventDraft.Kind

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: 96), spacing: 8)]
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(LifeEventDraft.Kind.allCases) { kind in
                let on = kind == selection
                Button { selection = kind } label: {
                    Text(kind.label)
                        .font(.appLabel.weight(on ? .bold : .regular))
                        .foregroundColor(on ? AppTheme.shared.onAccent : .appTextPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? Color.forge : Color.clear,
                                    in: RoundedRectangle(cornerRadius: .appPillRadius))
                        .overlay(RoundedRectangle(cornerRadius: .appPillRadius)
                            .strokeBorder(on ? Color.forge : Color.appSeparatorStrong))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
