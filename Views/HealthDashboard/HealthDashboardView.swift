import SwiftUI
import Charts

// MARK: - Main View

struct HealthDashboardView: View {
    // Shell
    @State private var activeTab: Int

    /// `initialTab` : onglet ouvert à l'apparition (0 Aujourd'hui, 1 Corrélations, 2 Journal). Galeries.
    init(initialTab: Int = 0) { _activeTab = State(initialValue: initialTab) }
    private var appTheme = AppTheme.shared
    @ObservedObject private var units = UnitSettings.shared
    @ObservedObject private var hk = HealthKitService.shared
    @ObservedObject private var watchSync = WatchSyncService.shared

    // Onglet Aujourd'hui (lot 5e) : UNE source, /api/health/today. Seed disque (dernier
    // résultat connu, avec son heure) puis un seul appel réseau qui LÈVE.
    @State private var todayState            = Loadable<HealthToday>()
    // Dernière ouverture (apparition de l'écran ou retour au premier plan) : sans succès
    // depuis, l'en-tête le dit (« pas encore rafraîchi »), annulation comprise.
    @State private var openedAt: Date?
    @State private var isVisible = false     // onglet Santé à l'écran (onAppear/onDisappear du TabView)
    @Environment(\.scenePhase) private var scenePhase
    @State private var showMealSheet: Bool = false
    // Onglet Corrélations (lot 6f) : /api/insights/correlations V3, chargé à sa première ouverture.
    @State private var correlationsState = Loadable<CorrelationsData>()
    @State private var correlationsRequested = false
    @State private var correlationFilter: String? = nil     // nil = Toutes
    // Onglet Journal (lot 7) : /api/health/journal, chargé à sa première ouverture.
    @State private var journalState = Loadable<HealthJournal>()
    @State private var journalRequested = false
    @State private var journalEdit: JournalEditTarget?
    // Récup du jour (« Compléter ma récupération », onglet Aujourd'hui).
    @State private var recoveryLogState = Loadable<[RecoveryEntry]>()

    private var recoveryLog: [RecoveryEntry] { recoveryLogState.value ?? [] }
    private var journalUnit: String { units.isKg ? "kg" : "lbs" }

    // Sync + sheet
    @State private var syncError: String? = nil
    @State private var isSyncing: Bool = false
    @State private var showLogSheet: Bool = false

    private var todayRecovery: RecoveryEntry? { recoveryLog.first }

    /// Bandeau d'erreur de l'onglet affiché. Aujourd'hui : l'appel agrégé (+ la relecture
    /// de la récup avant « Compléter ma récupération »). Autres onglets : leur Loadable.
    private var topFailureAggregator: LoadableAggregator {
        switch activeTab {
        case 0:
            return LoadableAggregator(groups: [
                LoadableRetryGroup(states: [todayState], retry: { await loadToday() }),
                LoadableRetryGroup(states: [recoveryLogState], retry: { await loadRecoveryLog() }),
            ])
        case 1:
            return LoadableAggregator(groups: [
                LoadableRetryGroup(states: [correlationsState], retry: { await loadCorrelations() })
            ])
        default:
            return LoadableAggregator(groups: [
                LoadableRetryGroup(states: [journalState], retry: { await loadJournal() })
            ])
        }
    }

    /// AppLoadingView UNIQUEMENT en cold pur (aucun cache, chargement en cours).
    private var isInitialColdLoad: Bool {
        switch activeTab {
        case 0:  return todayState.isInitialLoad
        case 1:  return correlationsState.isInitialLoad
        default: return journalState.isInitialLoad
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground(color: .statusCyan)

                VStack(spacing: 0) {
                    HealthTabPicker(activeTab: $activeTab)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                    ErrorBannerView.fromAggregator(topFailureAggregator)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)

                    if isInitialColdLoad {
                        Spacer()
                        AppLoadingView()
                        Spacer()
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 16) {
                                switch activeTab {
                                case 0: todayTab
                                case 1: correlationsTab
                                default: journalTab
                                }
                                Spacer(minLength: 40)
                            }
                            .padding(.vertical, 16)
                            .padding(.bottom, contentBottomPadding)
                            .animation(.easeInOut(duration: 0.2), value: activeTab)
                        }
                        .refreshable {
                            switch activeTab {
                            case 0:  await loadToday()
                            case 1:  await loadCorrelations()
                            default: await loadJournal()
                            }
                        }
                    }
                }
            }
            .themeNavigationTitle("Santé")
            .themeTabHeaderTag()
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: HealthIndicatorRoute.self) { route in
                HealthIndicatorView(route: route)
            }
            .sheet(isPresented: $showLogSheet) {
                LogRecoverySheet(prefillEntry: todayRecovery, onSaved: { await reloadAfterRecovery() })
            }
            .sheet(isPresented: $showMealSheet) {
                AddNutritionSheet { await loadToday() }
            }
        }
        .task { await openToday() }     // relancé à chaque retour sur l'onglet (probe 2)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .onChange(of: scenePhase) { _, phase in
            // .task ne se relance pas au retour au premier plan : l'onglet reste en mémoire.
            if HealthTodayFreshness.reloads(on: phase, visible: isVisible) { Task { await openToday() } }
        }
        .task(id: activeTab) {
            if activeTab == 1 {
                guard !correlationsRequested else { return }
                correlationsRequested = true
                await loadCorrelations()
                return
            }
            guard activeTab == 2, !journalRequested else { return }
            journalRequested = true
            await loadJournal()
        }
        .onChange(of: units.isKg) { _, _ in
            if journalRequested { Task { await loadJournal() } }   // poids rédigé dans l'unité de l'app
        }
    }

    // MARK: - Tab 0 — Aujourd'hui

    @ViewBuilder
    private var todayTab: some View {
        HKSyncHeader(watchSync: watchSync, isSyncing: isSyncing, syncError: syncError,
                     freshness: HealthTodayFreshness.text(serverDate: todayState.value?.date,
                                                          savedAt: todayState.lastUpdated,
                                                          isRefreshing: todayState.isLoading,
                                                          openedAt: openedAt),
                     onSync: { Task { await syncNow() } })
            .padding(.horizontal, 16)
            .appearAnimation(delay: 0.02)

        // Carte sans ligne à afficher : masquée. Section en erreur : « Indisponible » + raison.
        if let t = todayState.value {
            if t.recovery.value?.hasContent != false {
                HealthRecoveryCard(section: t.recovery)
                    .padding(.horizontal, 16)
                    .appearAnimation(delay: 0.04)
            }

            if t.advice.value?.hasContent != false {
                HealthAdviceCard(section: t.advice)
                    .padding(.horizontal, 16)
                    .appearAnimation(delay: 0.06)
            }

            HealthEnergyCard(section: t.energy, onLogMeal: { showMealSheet = true })
                .padding(.horizontal, 16)
                .appearAnimation(delay: 0.08)

            if t.normals.value?.hasContent != false {
                HealthNormalsCard(section: t.normals)
                    .padding(.horizontal, 16)
                    .appearAnimation(delay: 0.10)
            }
        }

        Button {
            Task {
                // Préremplissage inchangé (dernier log de récup) : relu à la demande, plus à l'ouverture.
                await loadRecoveryLog()
                if recoveryLogState.value != nil || recoveryLogState.error == nil { showLogSheet = true }
            }
        } label: {
            HStack(spacing: 6) {
                if recoveryLogState.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "pencil.line").font(.appCaption)
                }
                Text("Compléter ma récupération").font(.appCaption.weight(.semibold))
            }
            .foregroundColor(Color.appOnSurface)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.appSurfaceInset)
            .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(recoveryLogState.isLoading)
        .padding(.horizontal, 16)
        .appearAnimation(delay: 0.12)
    }

    // MARK: - Tab 1 — Corrélations (lot 6f)

    @ViewBuilder
    private var correlationsTab: some View {
        if let d = correlationsState.value {
            CorrelationFilterBar(filters: d.filters, selected: $correlationFilter)
                .appearAnimation(delay: 0.02)
            ForEach(d.sections, id: \.classification) { section in
                CorrelationSectionCard(section: section,
                                       items: d.items(section: section.classification, filter: correlationFilter))
                    .padding(.horizontal, 16)
                    .appearAnimation(delay: 0.04)
            }
            CorrelationHowToReadCard(info: d.howToRead)
                .padding(.horizontal, 16)
                .appearAnimation(delay: 0.06)
        }
    }

    // MARK: - Tab 2 — Journal (lot 7) — source unique /api/health/journal

    @ViewBuilder
    private var journalTab: some View {
        if let j = journalState.value {
            JournalTilesCard(section: j.tiles)
                .padding(.horizontal, 16)
                .appearAnimation(delay: 0.02)
            JournalBodyCard(section: j.body)
                .padding(.horizontal, 16)
                .appearAnimation(delay: 0.04)
            JournalDaysCard(section: j.days, note: j.note,
                            onEdit: { journalEdit = JournalEditTarget(id: $0) })
                .padding(.horizontal, 16)
                .appearAnimation(delay: 0.06)
                .sheet(item: $journalEdit) { target in
                    LogRecoverySheet(date: target.id, onSaved: { await reloadAfterRecovery() })
                }
        }
    }

    // MARK: - Data

    private func openToday() async {
        openedAt = DisplayClock.now
        await loadToday()
    }

    private func loadToday() async {
        let cached = HealthToday.splitSeed(
            APIService.shared.cachedSeed(for: APIService.healthTodayCacheKey, as: HealthToday.self))
        await todayState.load(seed: cached.seed.0, savedAt: cached.seed.1) {
            try await APIService.shared.fetchHealthToday(forceRefresh: true)
        }
        // Échec sans rien à l'écran : le résultat d'un autre jour, avec sa date d'enregistrement
        // (l'en-tête affiche alors « Données d'hier — hors ligne »).
        if todayState.value == nil, todayState.error != nil, let old = cached.fallback.0 {
            todayState.value = old
            todayState.lastUpdated = cached.fallback.1
        }
    }

    private func loadCorrelations() async {
        let api = APIService.shared
        let seed = api.cachedSeed(for: APIService.correlationsCacheKey, as: CorrelationsData.self)
        await correlationsState.load(seed: seed.0, savedAt: seed.1) {
            try await api.fetchCorrelations(forceRefresh: true)
        }
    }

    private func loadRecoveryLog() async {
        let api = APIService.shared
        let seed = api.cachedSeed(for: APIService.recoveryDataCacheKey, as: RecoveryDataResponse.self)
        await recoveryLogState.load(seed: seed.0?.recoveryLog, savedAt: seed.1) {
            try await api.fetchRecoveryData(forceRefresh: true)
        }
    }

    /// Après une saisie de récup : l'agrégat, et le Journal s'il a déjà été ouvert.
    private func reloadAfterRecovery() async {
        await loadToday()
        if journalRequested { await loadJournal() }
    }

    private func loadJournal() async {
        let api = APIService.shared
        let unit = journalUnit
        // Seed disque seulement s'il est d'aujourd'hui (dates et pastilles d'un autre jour = décalées).
        let cached = api.cachedSeed(for: APIService.healthJournalCacheKey(unit: unit), as: HealthJournal.self)
        let today = DateFormatter.isoDate.string(from: .now)
        let seed = cached.0?.date == today ? cached : (nil, nil)
        await journalState.load(seed: seed.0, savedAt: seed.1) {
            try await api.fetchHealthJournal(unit: unit, forceRefresh: true)
        }
    }

    // MARK: - HK sync
#if !targetEnvironment(macCatalyst)
    private func syncNow() async {
        syncError = nil
        isSyncing = true
        defer { isSyncing = false }
        let authorized = await hk.requestAuthorization()
        guard authorized else {
            syncError = "Accès refusé — activer dans Réglages > Confidentialité > Santé"
            return
        }
        let snapshot = await hk.fetchTodayHealthSnapshot()
        do {
            try await APIService.shared.syncWearableData(snapshot)
        } catch {
            syncError = "Erreur sync — réessaie"
        }
        await reloadAfterRecovery()
    }
#else
    private func syncNow() async {}
#endif
}

// MARK: - Onglet Aujourd'hui (lot 5e) — source unique /api/health/today
//
// Règle : les textes du serveur sont affichés tels quels. Aucun seuil local, aucun
// String(format:). Les seules décisions côté app traduisent une clé serveur en token
// de couleur (verdict, tone).

private enum HealthTone {
    static func color(_ tone: String?) -> Color {
        switch tone {
        case "favorable":   return .appHolds         // « ce qui tient » du thème (défaut : accent, pas de vert)
        case "unfavorable": return .appWeighs        // « ce qui pèse » du thème (défaut : statusOrange)
        default:            return .appTextMuted     // neutre = gris
        }
    }

    /// Valeur affichée en grand (écran Indicateur, lot 6i) : neutre = texte principal, jamais gris.
    static func valueColor(_ tone: String?) -> Color {
        tone == "favorable" || tone == "unfavorable" ? color(tone) : .appTextPrimary
    }

    static func verdictColor(_ verdict: String?) -> Color {
        switch verdict {
        case "go":       return .forge                // Prêt : accent de l'app, pas de vert
        case "moderate": return .statusOrange
        case "rest":     return .statusRed
        default:         return .appTextMuted
        }
    }
}

/// Heure du dernier résultat connu (« Mis à jour à 22 h 39 », fr_CA 24 h) ;
/// « · mise à jour en cours » si ce résultat n'est pas d'aujourd'hui et qu'un appel tourne ;
/// « · pas encore rafraîchi » si aucun succès depuis la dernière ouverture (échec ou annulation).
enum HealthTodayFreshness {
    private static let hour: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_CA")
        f.dateFormat = "H' h 'mm"
        return f
    }()

    static func text(serverDate: String?, savedAt: Date?, isRefreshing: Bool, openedAt: Date?) -> String? {
        guard let savedAt else { return nil }
        // Résultat d'un autre jour sans appel en cours (échec) : jamais présenté comme aujourd'hui.
        if !isRefreshing, let offline = OfflineDayLabel.text(savedAt: savedAt) { return offline }
        var line = "Mis à jour à " + hour.string(from: savedAt)
        if let serverDate, serverDate != DateFormatter.isoDate.string(from: DisplayClock.now), isRefreshing {
            line += " · mise à jour en cours"
        } else if !isRefreshing, let openedAt, savedAt < openedAt {
            line += " · pas encore rafraîchi"
        }
        return line
    }

    /// Retour au premier plan : relecture seulement si l'onglet Santé est visible
    /// (le retour sur l'onglet recharge déjà via .task).
    static func reloads(on phase: ScenePhase, visible: Bool) -> Bool { phase == .active && visible }
}

/// Section en erreur : sa raison, rien d'inventé.
private struct HealthSectionUnavailable: View {
    let title: String
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AppSectionHeader(title)
            Text("Indisponible pour l'instant")
                .font(.appLabel)
                .foregroundColor(.appTextPrimary)
            Text(reason)
                .font(.appCaption)
                .foregroundColor(.appTextMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(windowTitle: title)
        .accessibilityElement(children: .combine)
    }
}

private struct HealthRecoveryCard: View {
    let section: HealthSection<HealthTodayRecovery>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Récupération", reason: reason ?? error)
        case .data(let r):
            content(r)
        }
    }

    /// VoiceOver : une phrase (score, verdict, normale · hier), textes serveur tels quels.
    static func spokenSummary(_ r: HealthTodayRecovery, context: [String]) -> String {
        var parts: [String] = ["Récupération"]
        if let score = r.score { parts.append("\(score) sur 100") }
        if let label = r.verdictLabel ?? r.text { parts.append(label) }
        parts.append(contentsOf: context)
        return parts.joined(separator: ", ")
    }

    private func content(_ r: HealthTodayRecovery) -> some View {
        let color = HealthTone.verdictColor(r.verdict)
        let context = [r.normalText, r.yesterdayText].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(Color.appRingTrack, lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: r.score.map { CGFloat($0) / 100 } ?? 0)
                        .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.6), value: r.score)
                    Text(r.score.map { "\($0)" } ?? "—")
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundColor(color)
                }
                .frame(width: 68, height: 68)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("RÉCUPÉRATION")
                        .font(.appCaption.weight(.bold))
                        .tracking(2)
                        .foregroundColor(.appTextSecondary)
                    Text(r.verdictLabel ?? r.text ?? "—")
                        .font(r.verdictLabel != nil ? Font.appTitle : Font.appLabel)
                        .themeTitle(size: AppTheme.shared.identity.titleSize ?? 22, enabled: r.verdictLabel != nil)
                        .foregroundColor(r.verdictLabel != nil ? color : Color.appTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !context.isEmpty {
                        Text(context.joined(separator: " · "))
                            .font(.appCaption)
                            .foregroundColor(.appTextMuted)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Self.spokenSummary(r, context: context))

            if !r.weighs.isEmpty || !r.holds.isEmpty {
                Divider()
                if !r.weighs.isEmpty {
                    HealthRecoveryList(title: "Ce qui pèse aujourd'hui", items: r.weighs, color: HealthTone.color("unfavorable"),
                                       mark: AppTheme.shared.identity.weighsMark)
                }
                if !r.holds.isEmpty {
                    HealthRecoveryList(title: "Ce qui tient", items: r.holds, color: HealthTone.color("favorable"),
                                       mark: AppTheme.shared.identity.holdsMark)
                }
            }
        }
        .padding(14)
        .glassCard(color: color, intensity: 0.07)
    }
}

private struct HealthRecoveryList: View {
    let title: String
    let items: [String]
    let color: Color
    var mark: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text.marked(title, mark)
                .font(.appLabel.weight(.semibold))
                .foregroundColor(color)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(item)
                        .font(.appLabel)
                        .foregroundColor(.appTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct HealthAdviceCard: View {
    let section: HealthSection<HealthTodayAdvice>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Conseils du jour", reason: reason ?? error)
        case .data(let a):
            VStack(alignment: .leading, spacing: 12) {
                AppSectionHeader("Conseils du jour")
                if a.advice.isEmpty {
                    if let empty = a.adviceEmptyText {
                        Text(empty)
                            .font(.appLabel)
                            .foregroundColor(.appTextSecondary)
                    }
                } else {
                    ForEach(a.advice, id: \.ruleId) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(Color.forge).frame(width: 8, height: 8).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.appBody.weight(.semibold))
                                    .foregroundColor(.appTextPrimary)
                                Text(item.why)
                                    .font(.appLabel)
                                    .foregroundColor(.appTextSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Source : " + item.sources.joined(separator: " · "))
                                    .font(.appCaption)
                                    .foregroundColor(.appTextMuted)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(windowTitle: "Conseils du jour")
        }
    }
}

private struct HealthNormalsCard: View {
    let section: HealthSection<HealthTodayNormals>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Comparé à ta normale", reason: reason ?? error)
        case .data(let n):
            let style = AppTheme.shared.identity.healthIndicatorsStyle
            let equalizer: [HealthNormalItem] = style != .standard
                ? HealthEqualizer.keys.compactMap { k in n.items.first { $0.key == k && HealthNormalRow.hasBand($0) } } : []
            let rows = n.items.filter { item in !equalizer.contains { $0.key == item.key } }
            VStack(alignment: .leading, spacing: 0) {
                AppSectionHeader("Comparé à ta normale")
                if !equalizer.isEmpty {
                    if style == .matchSheet, let board = AppTheme.shared.identity.scoreboard {
                        HealthMatchSheet(items: equalizer, board: board)
                    } else {
                        HealthEqualizer(items: equalizer)
                    }
                    if !rows.isEmpty { Divider() }
                }
                ForEach(Array(rows.enumerated()), id: \.element.key) { idx, item in
                    // Lot 6g : chaque ligne ouvre l'écran Indicateur.
                    NavigationLink(value: HealthIndicatorRoute(key: item.key, name: item.name)) {
                        HStack(spacing: 8) {
                            HealthNormalRow(item: item)
                            Image(systemName: "chevron.right")
                                .font(.appCaption.weight(.semibold))
                                .foregroundColor(.appTextMuted)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 10)
                    if idx < rows.count - 1 { Divider() }
                }
            }
            .padding(14)
            .glassCard(windowTitle: "Comparé à ta normale")
        }
    }
}

private struct HealthNormalRow: View {
    let item: HealthNormalItem

    static func hasBand(_ item: HealthNormalItem) -> Bool {
        item.low != nil && item.high != nil && item.scaleMin != nil && item.scaleMax != nil
            && item.bandText != nil
    }
    private var hasBand: Bool { Self.hasBand(item) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name)
                    .font(.appLabel)
                    .foregroundColor(.appTextPrimary)
                Spacer()
                if let v = item.valueText {
                    Text(v)
                        .font(.appBody.weight(.semibold))
                        .foregroundColor(HealthTone.color(item.tone))
                }
            }
            if hasBand {
                HealthNormalBar(item: item)
                    .frame(height: 10)
                HStack {
                    if let band = item.bandText {
                        Text(band)
                    }
                    Spacer()
                    if let st = item.statusText { Text(st) }
                }
                .font(.appCaption)
                .foregroundColor(.appTextMuted)
            } else if let st = item.statusText {
                Text(st)
                    .font(.appCaption)
                    .foregroundColor(.appTextMuted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.name, item.valueText, item.statusText].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Bande low–high sur l'échelle min–max du serveur ; point = valeur, couleur selon tone.
private struct HealthNormalBar: View {
    let item: HealthNormalItem

    /// Fraction (0–1) d'une valeur sur l'échelle fournie par le serveur.
    static func fraction(_ v: Double, _ item: HealthNormalItem) -> CGFloat {
        let lo = item.scaleMin ?? 0
        let span = max((item.scaleMax ?? 1) - lo, .ulpOfOne)
        return CGFloat(min(max((v - lo) / span, 0), 1))
    }

    /// Position horizontale d'une valeur sur l'échelle fournie par le serveur.
    private func x(_ v: Double, _ width: CGFloat) -> CGFloat { Self.fraction(v, item) * width }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.appSurfaceInset)
                    .frame(height: 4)
                if let low = item.low, let high = item.high {
                    Capsule()
                        .fill(Color.appTextMuted.opacity(0.45))
                        .frame(width: max(x(high, geo.size.width) - x(low, geo.size.width), 2), height: 4)
                        .offset(x: x(low, geo.size.width))
                }
                if let v = item.value {
                    Circle()
                        .fill(HealthTone.color(item.tone))
                        .frame(width: 10, height: 10)
                        .offset(x: x(v, geo.size.width) - 5)
                }
            }
            .frame(height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// Égaliseur (ThemeIdentity.healthIndicatorsStyle .equalizer, Lecteur) : un curseur vertical par indicateur, bande
/// jaune = ta normale (low–high du serveur), bouton = valeur ; position = même échelle que HealthNormalBar.
/// Textes (nom, valeur, statut) tels quels de /api/health/today ; toucher = écran Indicateur.
private struct HealthEqualizer: View {
    /// Indicateurs en curseurs, dans cet ordre. « Charge » : aucune ligne de normale côté serveur → pas de curseur.
    static let keys = ["hrv", "resting_hr", "sleep_hours"]
    let items: [HealthNormalItem]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(items, id: \.key) { item in
                NavigationLink(value: HealthIndicatorRoute(key: item.key, name: item.name)) {
                    VStack(spacing: 6) {
                        HealthEqualizerSlider(item: item).frame(height: 140)
                        Text(item.name)
                            .font(.appCaption)
                            .foregroundColor(.appTextPrimary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if let v = item.valueText {
                            Text(v)
                                .font(.appBody.weight(.semibold))
                                .foregroundColor(HealthTone.color(item.tone))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        if let st = item.statusText {
                            Text(st)
                                .font(.appCaption)
                                .foregroundColor(.appTextMuted)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([item.name, item.valueText, item.statusText, item.bandText].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.vertical, 10)
    }
}

/// Curseur vertical : rail, bande de la normale, bouton à la valeur (bas = scaleMin, haut = scaleMax).
private struct HealthEqualizerSlider: View {
    let item: HealthNormalItem

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let y = { (v: Double) in h - HealthNormalBar.fraction(v, item) * h }
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(Color.appSurfaceInset)
                    .frame(width: 8)
                    .overlay(Rectangle().strokeBorder(Color.appSeparator, lineWidth: 1))
                    .frame(maxHeight: .infinity)
                if let low = item.low, let high = item.high {
                    Rectangle()
                        .fill(Color.accentOnSurface)
                        .frame(width: 16, height: max(y(low) - y(high), 2))
                        .offset(y: y(high))
                }
                if let v = item.value {
                    let button = AppTheme.shared.identity.button
                    RoundedRectangle(cornerRadius: 2)
                        .fill(HealthTone.color(item.tone))
                        .frame(width: 28, height: 12)
                        .overlay { ThemeBevelView(bevel: button.bevel, pressed: false, cornerRadius: 2) }
                        .offset(y: min(max(y(v) - 6, 0), h - 12))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// Feuille de match (ThemeIdentity.healthIndicatorsStyle .matchSheet, Altitude) : mêmes indicateurs et même règle que
/// l'égaliseur (pas de barre sans normale). Trait blanc = milieu de ta normale ; écart favorable : barre pleine à
/// droite ; défavorable : barre rayée à gauche ; dans la normale : repère sur le trait. Textes du serveur tels quels.
private struct HealthMatchSheet: View {
    let items: [HealthNormalItem]
    let board: ThemeScoreboard

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.key) { item in
                NavigationLink(value: HealthIndicatorRoute(key: item.key, name: item.name)) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.name)
                                .font(.appLabel)
                                .foregroundColor(.appTextPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if let v = item.valueText {
                                Text(v)
                                    .font(.themeNumber(16))
                                    .foregroundColor(HealthTone.valueColor(item.tone))
                                    .fixedSize()
                            }
                        }
                        bar(item).frame(height: 18)
                        if let st = item.statusText {
                            Text(st)
                                .font(.appCaption)
                                .foregroundColor(.appTextMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([item.name, item.valueText, item.statusText, item.bandText].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.vertical, 6)
    }

    private func bar(_ item: HealthNormalItem) -> some View {
        let gap = HealthMatchGap.signed(item)
        return Canvas { ctx, size in
            let mid = size.width / 2
            ctx.fill(Path(CGRect(x: 0, y: size.height / 2 - 1, width: size.width, height: 2)), with: .color(board.border))
            if let gap {
                let width = max(abs(gap) * mid, 4)
                let rect = CGRect(x: gap >= 0 ? mid : mid - width, y: 2, width: width, height: size.height - 4)
                if gap > 0 {
                    ctx.fill(Path(rect), with: .color(board.digits))
                } else if gap < 0 {
                    var striped = ctx
                    striped.clip(to: Path(rect))
                    striped.fill(Path(rect), with: .color(board.against.1))
                    var x = rect.minX - rect.height
                    while x < rect.maxX {
                        striped.fill(Path { $0.addLines([CGPoint(x: x, y: rect.maxY), CGPoint(x: x + rect.height, y: rect.minY),
                                                         CGPoint(x: x + rect.height + 4, y: rect.minY), CGPoint(x: x + 4, y: rect.maxY)]) },
                                     with: .color(board.against.0))
                        x += 8
                    }
                } else {
                    ctx.fill(Path(ellipseIn: CGRect(x: mid - 6, y: size.height / 2 - 6, width: 12, height: 12)), with: .color(board.line))
                }
            }
            ctx.fill(Path(CGRect(x: mid - 1, y: 0, width: 2, height: size.height)), with: .color(board.line))
        }
        .accessibilityHidden(true)
    }
}

/// Écart dessiné par la feuille de match : longueur = distance au milieu de la normale sur l'échelle du serveur (0 à 1),
/// signe = ton du serveur (+ favorable, − défavorable, 0 = neutre). nil = pas de normale ou pas de mesure.
enum HealthMatchGap {
    static func signed(_ item: HealthNormalItem) -> CGFloat? {
        guard let value = item.value, let low = item.low, let high = item.high,
              let scaleMin = item.scaleMin, let scaleMax = item.scaleMax else { return nil }
        let mid = (low + high) / 2
        let span = max(scaleMax - mid, mid - scaleMin, .ulpOfOne)
        let length = CGFloat(min(abs(value - mid) / span, 1))
        switch item.tone {
        case "favorable": return max(length, 0.02)
        case "unfavorable": return -max(length, 0.02)
        default: return 0
        }
    }
}

private struct HealthEnergyCard: View {
    let section: HealthSection<HealthTodayEnergy>
    let onLogMeal: () -> Void

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Bilan énergétique", reason: reason ?? error)
        case .data(let e):
            VStack(alignment: .leading, spacing: 8) {
                AppSectionHeader("Bilan énergétique")
                Text(e.title)
                    .font(.appHeadline)
                    .foregroundColor(.appTextPrimary)
                if let d = e.detail {
                    Text(d)
                        .font(.appLabel)
                        .foregroundColor(.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if e.state == "no_meals" {
                    PrimaryButton(title: "Saisir", icon: "fork.knife", style: .outlined, size: .medium,
                                  action: onLogMeal)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(windowTitle: "Bilan énergétique")
        }
    }
}

// MARK: - Corrélations (lot 6f) — textes du serveur affichés tels quels

/// Filtres par domaine (« Toutes » = clé nil). Libellés et comptes : serveur.
private struct CorrelationFilterBar: View {
    let filters: [CorrelationFilter]
    @Binding var selected: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.label) { f in
                    let isOn = selected == f.key
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { selected = f.key }
                    } label: {
                        Text("\(f.label) \(f.count)")
                            .font(.appLabel.weight(isOn ? .bold : .medium))
                            .foregroundColor(isOn ? Color.selectedControlForeground : .appTextSecondary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(isOn ? Color.selectedControlBackground : Color.appCard)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

/// Une section (Confirmées / Pistes à surveiller) ; liste vide → texte du serveur.
private struct CorrelationSectionCard: View {
    let section: CorrelationSection
    let items: [CorrelationInsight]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HealthCardHeader(section.title)
            if items.isEmpty {
                Text(section.emptyText)
                    .font(.appLabel)
                    .foregroundColor(.appTextSecondary)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    CorrelationRow(item: item)
                        .padding(.vertical, 10)
                    if idx < items.count - 1 { Divider() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .healthCard(windowTitle: section.title)
    }
}

/// Phrase, barres des deux groupes, méta. Piste : barres en gris (jamais la couleur d'une confirmée).
private struct CorrelationRow: View {
    let item: CorrelationInsight

    var body: some View {
        let accent: Color = item.isConfirmed ? .forge : .appTextMuted
        VStack(alignment: .leading, spacing: 10) {
            Text(item.sentence)
                .font(.appBody)
                .foregroundColor(.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            CorrelationBars(groups: item.groups, accent: accent)
            Text(item.metaText)
                .font(.appCaption)
                .foregroundColor(.appTextMuted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.sentence,
                             "\(item.groups.low.label) : \(item.groups.low.valueText)",
                             "\(item.groups.high.label) : \(item.groups.high.valueText)",
                             item.metaText].joined(separator: ", "))
    }
}

/// Moyenne du résultat dans chaque groupe ; longueur relative à la plus grande des deux.
private struct CorrelationBars: View {
    let groups: CorrelationGroups
    let accent: Color

    var body: some View {
        let top = max(groups.low.mean, groups.high.mean)
        VStack(spacing: 6) {
            ForEach([groups.low, groups.high], id: \.label) { g in
                HStack(spacing: 8) {
                    Text(g.label)
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                        .frame(width: 112, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.appSurfaceInset)
                            Capsule().fill(accent)
                                .frame(width: top > 0 ? geo.size.width * max(0, g.mean) / top : 0)
                        }
                    }
                    .frame(height: 8)
                    Text(g.valueText)
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                        .frame(minWidth: 64, alignment: .trailing)
                }
            }
        }
    }
}

private struct CorrelationHowToReadCard: View {
    let info: CorrelationHowToRead

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HealthCardHeader(info.title)
            ForEach(info.lines, id: \.self) { line in
                Text(line)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .healthCard(windowTitle: info.title)
    }
}

// MARK: - Écran Indicateur (lot 6g) — /api/health/indicator, textes serveur tels quels

struct HealthIndicatorView: View {
    let route: HealthIndicatorRoute
    @State private var days = 30
    @State private var state = Loadable<HealthIndicator>()

    var body: some View {
        ZStack {
            AmbientBackground(color: .statusCyan)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    ErrorBannerView.fromAggregator(LoadableAggregator(groups: [
                        LoadableRetryGroup(states: [state], retry: { await load() })
                    ]))
                    Picker("Période", selection: $days) {
                        Text("7 j").tag(7)
                        Text("30 j").tag(30)
                        Text("90 j").tag(90)
                    }
                    .pickerStyle(.segmented)

                    if let ind = state.value {
                        IndicatorHeader(indicator: ind)
                        IndicatorChart(chart: ind.chart, tone: ind.today.tone)
                            .frame(height: 200)
                            .padding(14)
                            .glassCard()
                        VStack(spacing: 10) {
                            ForEach(ind.stats, id: \.label) { StatRow(label: $0.label, value: $0.valueText) }
                        }
                        .padding(14)
                        .glassCard()
                        if let comps = ind.components {
                            IndicatorComponentsCard(section: comps)
                        }
                        IndicatorAdviceCard(section: ind.advice)
                        if let drivers = ind.drivers {
                            IndicatorDriversCard(section: drivers)
                        }
                    } else if state.isLoading {
                        AppLoadingView()
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
        .themeNavigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: days) { await load() }
    }

    private func load() async {
        let api = APIService.shared
        let seed = api.cachedSeed(for: APIService.healthIndicatorCacheKey(route.key, days: days), as: HealthIndicator.self)
        await state.load(seed: seed.0, savedAt: seed.1) {
            try await api.fetchHealthIndicator(key: route.key, days: days, forceRefresh: true)
        }
    }
}

private struct IndicatorHeader: View {
    let indicator: HealthIndicator

    var body: some View {
        let t = indicator.today
        VStack(alignment: .leading, spacing: 4) {
            Text(t.valueText ?? "Pas de mesure")
                .themeTitle(size: 36).font(HealthLCD.isOn ? .themeNumber(36) : .appCardHero)
                .foregroundColor(t.valueText == nil ? .appTextMuted : HealthTone.valueColor(t.tone))
            if let st = t.statusText {
                Text(st).font(.appLabel).foregroundColor(.appTextPrimary)
            }
            if let delta = indicator.deltaText {
                Text(delta).font(.appLabel).foregroundColor(HealthTone.valueColor(t.tone))
            }
            if let band = t.bandText {
                Text(band).font(.appCaption).foregroundColor(.appTextMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(HealthLCD(standardPadding: 14, standardGlass: true))
        .accessibilityElement(children: .combine)
    }
}

/// Bande de normale de chaque jour, moyenne (pointillés), valeurs, point du jour.
private struct IndicatorChart: View {
    let chart: HealthIndicatorChart
    let tone: String?

    private struct Pt: Identifiable { let id: String; let d: Date; let p: HealthIndicatorPoint }

    var body: some View {
        let pts = chart.series.compactMap { p in DateFormatter.isoDate.date(from: p.date).map { Pt(id: p.date, d: $0, p: p) } }
        let last = pts.last(where: { $0.p.value != nil })
        let lo = chart.scaleMin ?? 0, hi = chart.scaleMax ?? 1
        Chart {
            ForEach(pts.filter { $0.p.low != nil && $0.p.high != nil }) { pt in
                // Accent à 35 % : contraste bande/carte 1,37:1 (Blood) à 3,11:1 (Monochrome) sur les
                // 21 thèmes, contre ≈ 1,1:1 pour l'ancien gris (calcul WCAG, lot 6i).
                AreaMark(x: .value("Jour", pt.d), yStart: .value("Basse", pt.p.low!), yEnd: .value("Haute", pt.p.high!))
                    // Oscilloscope : bande en trace atténuée du thème, translucide : la courbe et la grille restent lisibles.
                    .foregroundStyle(AppTheme.shared.identity.oscilloscope?.traceDim ?? Color.forge)
                    .opacity(AppTheme.shared.identity.oscilloscope == nil ? 1 : 0.45)
                    .interpolationMethod(.linear)
            }
            ForEach(pts.filter { $0.p.mean != nil }) { pt in
                LineMark(x: .value("Jour", pt.d), y: .value("Moyenne", pt.p.mean!), series: .value("s", "moyenne"))
                    .foregroundStyle(Color.appTextMuted)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(pts.filter { $0.p.value != nil }) { pt in
                LineMark(x: .value("Jour", pt.d), y: .value("Valeur", pt.p.value!), series: .value("s", "valeur"))
                    .foregroundStyle(AppTheme.shared.identity.oscilloscope?.trace ?? Color.forge)
                    .interpolationMethod(.linear)        // segments droits : jamais au-delà des mesures
            }
            if let last, let v = last.p.value {
                PointMark(x: .value("Jour", last.d), y: .value("Valeur", v))
                    .foregroundStyle(tone == "favorable" || tone == "unfavorable" ? HealthTone.color(tone) : Color.forge)
                    .symbolSize(80)
            }
        }
        .chartYScale(domain: lo...max(hi, lo + 1))
        .oscilloscopePlot()
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_CA")))
            }
        }
        .accessibilityHidden(true)      // valeurs lues dans l'en-tête et les stats
    }
}

private struct IndicatorAdviceCard: View {
    let section: HealthSection<HealthIndicatorAdvice>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Conseil", reason: reason ?? error)
        case .data(let a):
            VStack(alignment: .leading, spacing: 8) {
                HealthCardHeader("Conseil")
                if a.items.isEmpty {
                    Text(a.emptyText).font(.appLabel).foregroundColor(.appTextSecondary)
                }
                ForEach(a.items, id: \.ruleId) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.appBody.weight(.semibold)).foregroundColor(.appTextPrimary)
                        Text(item.why).font(.appLabel).foregroundColor(.appTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .healthCard(windowTitle: "Conseil")
        }
    }
}

/// Readiness (lot 6i) : tous les composants du score, phrases du serveur ; pastille = côté (pèse / tient).
private struct IndicatorComponentsCard: View {
    let section: HealthSection<HealthIndicatorComponents>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Composants du score", reason: reason ?? error)
        case .data(let c):
            VStack(alignment: .leading, spacing: 8) {
                HealthCardHeader("Composants du score")
                if c.items.isEmpty {
                    Text(c.emptyText).font(.appLabel).foregroundColor(.appTextSecondary)
                }
                ForEach(c.items, id: \.key) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(item.side == "weighs" ? Color.statusOrange
                                  : item.side == "holds" ? Color.forge : Color.appTextMuted)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(item.text)
                            .font(.appLabel)
                            .foregroundColor(.appTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .healthCard(windowTitle: "Composants du score")
        }
    }
}

/// « Ce qui fait bouger … » : corrélations où l'indicateur est le résultat (pistes en gris).
private struct IndicatorDriversCard: View {
    let section: HealthSection<HealthIndicatorDrivers>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Ce qui le fait bouger", reason: reason ?? error)
        case .data(let d):
            VStack(alignment: .leading, spacing: 0) {
                HealthCardHeader(d.title)
                if d.items.isEmpty {
                    Text(d.emptyText).font(.appLabel).foregroundColor(.appTextSecondary)
                }
                ForEach(Array(d.items.enumerated()), id: \.element.id) { idx, item in
                    CorrelationRow(item: item).padding(.vertical, 10)
                    if idx < d.items.count - 1 { Divider() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .healthCard(windowTitle: d.title)
        }
    }
}

/// Titre de carte Santé : porté par la barre de fenêtre si le thème en a une (Lecteur), sinon en-tête de section.
private struct HealthCardHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        if !AppTheme.shared.identity.hasWindowBar { AppSectionHeader(title) }
    }
}

private extension View {
    /// Carte Santé : fenêtre titrée (Lecteur), sinon carte d'origine.
    @ViewBuilder func healthCard(windowTitle: String) -> some View {
        if AppTheme.shared.identity.hasWindowBar { glassCard(windowTitle: windowTitle) } else { glassCard() }
    }
}

/// readouts .lcd (Lecteur) : écran LCD encastré ; sinon fond d'origine (carte de champ ou glassCard).
private struct HealthLCD: ViewModifier {
    let standardPadding: CGFloat
    var standardGlass = false

    static var isOn: Bool {
        if case .lcd = AppTheme.shared.identity.readouts { return true }
        return false
    }

    func body(content: Content) -> some View {
        if Self.isOn {
            content.padding(standardPadding - 8).lcdScreen()
        } else if standardGlass {
            content.padding(standardPadding).glassCard()
        } else {
            content.padding(standardPadding)
                .background(Color.appCard)
                .clipShape(RoundedRectangle(cornerRadius: .appFieldRadius))
        }
    }
}

// MARK: - Tab Picker

private struct HealthTabPicker: View {
    @Binding var activeTab: Int
    private let titles = ["Aujourd'hui", "Corrélations", "Journal"]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { i in
                let selected = activeTab == i
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { activeTab = i }
                } label: {
                    Text(titles[i])
                        .font(.appLabel.weight(selected ? .bold : .medium))
                        .foregroundColor(selected ? Color.selectedControlForeground : Color.appTextSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(selected ? Color.selectedControlBackground : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: .appFieldRadius))
                        .padding(3)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: .appFieldRadius))
    }
}

// MARK: - HK Sync Header

private struct HKSyncHeader: View {
    @ObservedObject var watchSync: WatchSyncService
    let isSyncing: Bool
    let syncError: String?
    let freshness: String?
    let onSync: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("APPLE HEALTH")
                        .font(.appCaption.weight(.black))
                        .tracking(2)
                        .foregroundColor(Color.appTextSecondary)
                    // Une seule ligne d'horodatage : celle des données affichées (lot 5e).
                    if let freshness {
                        Text(freshness)
                            .font(.appMicro)
                            .foregroundColor(.appTextMuted)
                    }
                }
                Spacer()
#if !targetEnvironment(macCatalyst)
                Button(action: onSync) {
                    HStack(spacing: 4) {
                        if isSyncing {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.7)
                                .tint(.statusCyan)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.appCaption.weight(.semibold))
                                .foregroundColor(.statusCyan)
                        }
                    }
                    .padding(8)
                    .background(Color.statusCyan.opacity(0.12))
                    .clipShape(Circle())
                }
                .disabled(isSyncing)
#endif
            }
            if let err = syncError ?? watchSync.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.appCaption)
                        .foregroundColor(Color.appDanger)
                    Text(err)
                        .font(.appCaption)
                        .foregroundColor(Color.appDanger)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(10)
                .background(Color.appDanger.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: .appPillRadius))
            }
        }
    }
}

// MARK: - Journal (lot 7) — /api/health/journal, textes serveur tels quels

/// Jour à modifier depuis le Journal (sheet(item:)).
struct JournalEditTarget: Identifiable {
    let id: String     // yyyy-MM-dd
}

/// « 30 derniers jours vs les 30 précédents » : 4 tuiles, chacune ouvre l'écran Indicateur.
private struct JournalTilesCard: View {
    let section: HealthSection<HealthJournalTiles>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "30 derniers jours", reason: reason ?? error)
        case .data(let t):
            VStack(alignment: .leading, spacing: 10) {
                HealthCardHeader(t.title)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(t.items) { tile in
                        NavigationLink(value: HealthIndicatorRoute(key: tile.indicatorKey, name: tile.name)) {
                            JournalTile(tile: tile)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .healthCard(windowTitle: t.title)
        }
    }
}

private struct JournalTile: View {
    let tile: HealthJournalTile

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tile.name)
                .font(.appCaption)
                .foregroundColor(.appTextMuted)
                .lineLimit(1)
            if let v = tile.valueText {
                Text(v)
                    .themeTitle(size: 22).font(HealthLCD.isOn ? .themeNumber(22) : .appTitle.weight(.bold))
                    .foregroundColor(.appTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if let d = tile.deltaText {
                Text(d)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(HealthTone.color(tile.tone))
            } else if let r = tile.reasonText {
                Text(r)
                    .font(.appCaption)
                    .foregroundColor(.appTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .modifier(HealthLCD(standardPadding: 12))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([tile.name, tile.valueText, tile.deltaText ?? tile.reasonText].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Ouvre le détail")
    }
}

/// Poids / masse grasse / tour de taille : dernière mesure + tendance 30 j. Masquée sans aucune mesure.
private struct JournalBodyCard: View {
    let section: HealthSection<HealthJournalBody>

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Composition corporelle", reason: reason ?? error)
        case .data(let b):
            let measured = b.items.filter { $0.valueText != nil }
            if !measured.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HealthCardHeader(b.title)
                    ForEach(Array(measured.enumerated()), id: \.element.id) { idx, item in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.appLabel)
                                    .foregroundColor(.appTextPrimary)
                                if let d = item.dateText {
                                    Text(d)
                                        .font(.appCaption)
                                        .foregroundColor(.appTextMuted)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(item.valueText ?? "")
                                    .font(.appBody.weight(.semibold))
                                    .foregroundColor(.appTextPrimary)
                                if let t = item.deltaText ?? item.reasonText {
                                    Text(t)
                                        .font(.appCaption)
                                        .foregroundColor(.appTextMuted)
                                        .multilineTextAlignment(.trailing)
                                }
                            }
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                        if idx < measured.count - 1 { Divider() }
                    }
                }
                .padding(14)
                .healthCard(windowTitle: b.title)
            }
        }
    }
}

/// « Jour par jour » : résumé, pastilles d'état, bouton Modifier ; mention du serveur en pied.
private struct JournalDaysCard: View {
    let section: HealthSection<HealthJournalDays>
    let note: String?
    let onEdit: (String) -> Void

    var body: some View {
        switch section {
        case .unavailable(let error, let reason):
            HealthSectionUnavailable(title: "Jour par jour", reason: reason ?? error)
        case .data(let d):
            VStack(alignment: .leading, spacing: 0) {
                HealthCardHeader("Jour par jour")
                ForEach(Array(d.items.enumerated()), id: \.element.id) { idx, day in
                    JournalDayRow(day: day, onEdit: { onEdit(day.date) })
                        .padding(.vertical, 10)
                    if idx < d.items.count - 1 { Divider() }
                }
                if let note {
                    Text(note)
                        .font(.appCaption)
                        .foregroundColor(.appTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
            }
            .padding(14)
            .healthCard(windowTitle: "Jour par jour")
        }
    }
}

private struct JournalDayRow: View {
    let day: HealthJournalDay
    let onEdit: () -> Void

    private var badges: some View {
        ForEach(day.badges) { b in
            Text(b.text)
                .font(.appMicro.weight(.semibold))
                .foregroundColor(HealthTone.color(b.tone))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(HealthTone.color(b.tone).opacity(0.12))
                .clipShape(Capsule())
                .fixedSize()
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(day.dateText)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                Text(day.summaryText)
                    .font(.appCaption)
                    .foregroundColor(.appTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if !day.badges.isEmpty {
                    // Petit écran : les pastilles passent sur plusieurs lignes plutôt que d'être coupées.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { badges }
                        VStack(alignment: .leading, spacing: 4) { badges }
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if day.editable {
                Button(action: onEdit) {
                    Text("Modifier")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(.forge)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Modifier le \(day.dateText)")
            }
        }
    }
}
