import SwiftUI
import Charts

// MARK: - Dates (fr_CA)

/// « 2026-11-30 » → « 30/11 » — étiquettes d'axe des graphes Santé.
private func healthAxisDate(_ iso: String) -> String {
    let p = iso.prefix(10).split(separator: "-")
    return p.count == 3 ? "\(p[2])/\(p[1])" : iso
}

private let healthLongDateFmt: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "fr_CA")
    f.timeZone = DateFormatter.isoDate.timeZone
    f.dateFormat = "EEEE d MMMM"
    return f
}()

/// « 2026-11-30 » → « lundi 30 novembre ».
private func healthLongDate(_ iso: String) -> String {
    guard let d = DateFormatter.isoDate.date(from: String(iso.prefix(10))) else { return iso }
    return healthLongDateFmt.string(from: d)
}

// MARK: - Main View

struct HealthDashboardView: View {
    // Shell
    @State private var activeTab: Int = 0
    @ObservedObject private var appTheme = AppTheme.shared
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
    // Onglets Énergie / Historique (inchangés jusqu'à 5f) : chargés à leur première ouverture.
    // Seed synchrone depuis APIService.cachedSeed, puis réseau (forceRefresh: true).
    @State private var othersRequested: Bool = false
    @State private var weekState             = Loadable<[DailyHealthSummary]>()
    @State private var recoveryLogState      = Loadable<[RecoveryEntry]>()
    @State private var readinessHistoryState = Loadable<[ReadinessHistoryPoint]>()
    @State private var editTarget: RecoveryEntry?

    // Accessors : garde le body intact. SwiftUI observe les Loadable via
    // Observation → chaque lecture `xxxState.value` est tracée automatiquement.
    private var week: [DailyHealthSummary]           { weekState.value ?? [] }
    private var recoveryLog: [RecoveryEntry]         { recoveryLogState.value ?? [] }
    private var readinessHistory: [ReadinessHistoryPoint] { readinessHistoryState.value ?? [] }

    // Sync + sheet
    @State private var syncError: String? = nil
    @State private var isSyncing: Bool = false
    @State private var showLogSheet: Bool = false

    private var today: DailyHealthSummary? { week.first }
    private var todayRecovery: RecoveryEntry? { recoveryLog.first }

    /// Bandeau d'erreur de l'onglet affiché. Aujourd'hui : l'appel agrégé (+ la relecture
    /// de la récup avant « Compléter ma récupération »). Autres onglets : leurs Loadable.
    private var otherLoadableStates: [any LoadableStateView] {
        [
            weekState, recoveryLogState, readinessHistoryState,
        ]
    }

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
                LoadableRetryGroup(states: otherLoadableStates, retry: { await loadOthers() })
            ])
        }
    }

    /// AppLoadingView UNIQUEMENT en cold pur (aucun cache, chargement en cours).
    private var isInitialColdLoad: Bool {
        switch activeTab {
        case 0:  return todayState.isInitialLoad
        case 1:  return correlationsState.isInitialLoad
        default: return otherLoadableStates.allSatisfy { !$0.hasValue } && otherLoadableStates.contains { $0.isLoading }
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
                                default: historyTab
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
                            default: await loadOthers()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Santé")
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
            guard activeTab == 2, !othersRequested else { return }
            othersRequested = true
            await loadOthers()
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
            .foregroundColor(Color.appOnSurface.opacity(0.7))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.appSurfaceInset)
            .clipShape(RoundedRectangle(cornerRadius: 8))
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

    // MARK: - Tab 2 — Historique

    @ViewBuilder
    private var historyTab: some View {
        VStack(spacing: 16) {
            // Déplacée de l'onglet Aujourd'hui (lot 5e), en attendant le Journal (5f).
            if let t = today, t.bodyWeight != nil || t.bodyFatPct != nil {
                BodyMetricsCard(summary: t)
                    .padding(.horizontal, 16)
            }

            if !readinessHistory.isEmpty {
                Recovery14dChart(history: readinessHistory)
                    .padding(14)
                    .glassCard()
                    .padding(.horizontal, 16)
            }

            let entries30 = Array(recoveryLog.prefix(30))
            let sleepPts  = Array(entries30.filter { $0.sleepHours != nil }.prefix(30).reversed())   // chronologique, gauche → droite
            if sleepPts.count >= 2 {
                RecoverySleepBarChart(entries: sleepPts, goalHours: 8.0)
                    .padding(.horizontal, 16)
            }

            if week.filter({ $0.steps != nil }).count >= 2 {
                WeeklyStepsChart(week: week)
                    .padding(.horizontal, 16)
            }

            if !entries30.isEmpty {
                VStack(spacing: 0) {
                    ForEach(entries30) { entry in
                        AccordionRow(entry: entry, onEdit: { editTarget = entry })
                        if entry.id != entries30.last?.id {
                            Divider().padding(.leading, 14)
                        }
                    }
                }
                .background(Color.appCard)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
            } else {
                Text("Aucun log de récupération pour le moment.")
                    .font(.appCaption)
                    .foregroundColor(.gray)
                    .padding(.top, 40)
            }
        }
        .sheet(item: $editTarget) { entry in
            LogRecoverySheet(prefillEntry: entry, onSaved: { await reloadAfterRecovery() })
        }
    }

    // MARK: - Data

    private func openToday() async {
        openedAt = .now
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

    /// Après une saisie de récup : l'agrégat, et les autres onglets s'ils ont déjà été ouverts.
    private func reloadAfterRecovery() async {
        await loadToday()
        if othersRequested { await loadOthers() }
    }

    private func loadOthers() async {
        let api = APIService.shared

        // 1) Seeds synchrones depuis le cache local (frais OU stale).
        let weekSeed            = api.cachedSeed(for: APIService.weeklyHealthSummaryCacheKey(days: 7), as: [DailyHealthSummary].self)
        let recoveryRawSeed     = api.cachedSeed(for: APIService.recoveryDataCacheKey, as: RecoveryDataResponse.self)
        let readinessHistoryRawSeed = api.cachedSeed(for: APIService.readinessHistoryCacheKey(days: 14), as: ReadinessHistoryResponse.self)

        // 2) 3 async let indépendants — déclaration et await dans le MÊME
        // ordre pour éviter le LIFO async-let crash iOS 26 beta. Chaque load
        // affecte seed+savedAt AVANT le await réseau → la vue est rendue
        // instantanément dès qu'un cache local existe.
        async let weekLoad: Void = weekState.load(seed: weekSeed.0, savedAt: weekSeed.1) {
            try await api.fetchWeeklyHealthSummary(days: 7, forceRefresh: true)
        }
        async let recoveryLogLoad: Void = recoveryLogState.load(seed: recoveryRawSeed.0?.recoveryLog, savedAt: recoveryRawSeed.1) {
            try await api.fetchRecoveryData(forceRefresh: true)
        }
        async let readinessHistoryLoad: Void = readinessHistoryState.load(seed: readinessHistoryRawSeed.0?.history, savedAt: readinessHistoryRawSeed.1) {
            try await api.fetchReadinessHistory(days: 14, forceRefresh: true)
        }

        _ = await weekLoad
        _ = await recoveryLogLoad
        _ = await readinessHistoryLoad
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
        case "favorable":   return .forge            // accent de l'app, pas de vert
        case "unfavorable": return .statusOrange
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
        if let serverDate, serverDate != DateFormatter.isoDate.string(from: .now), isRefreshing {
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
        .glassCard()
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
                        .stroke(Color.appSurfaceInset, lineWidth: 6)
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
                    HealthRecoveryList(title: "Ce qui pèse aujourd'hui", items: r.weighs, color: HealthTone.color("unfavorable"))
                }
                if !r.holds.isEmpty {
                    HealthRecoveryList(title: "Ce qui tient", items: r.holds, color: HealthTone.color("favorable"))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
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
            .glassCard()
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
            VStack(alignment: .leading, spacing: 0) {
                AppSectionHeader("Comparé à ta normale")
                ForEach(Array(n.items.enumerated()), id: \.element.key) { idx, item in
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
                    if idx < n.items.count - 1 { Divider() }
                }
            }
            .padding(14)
            .glassCard()
        }
    }
}

private struct HealthNormalRow: View {
    let item: HealthNormalItem

    private var hasBand: Bool {
        item.low != nil && item.high != nil && item.scaleMin != nil && item.scaleMax != nil
            && item.bandText != nil
    }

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

    /// Position horizontale d'une valeur sur l'échelle fournie par le serveur.
    private func x(_ v: Double, _ width: CGFloat) -> CGFloat {
        let lo = item.scaleMin ?? 0
        let span = max((item.scaleMax ?? 1) - lo, .ulpOfOne)
        return CGFloat(min(max((v - lo) / span, 0), 1)) * width
    }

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
            .glassCard()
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
            AppSectionHeader(section.title)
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
        .glassCard()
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
            AppSectionHeader(info.title)
            ForEach(info.lines, id: \.self) { line in
                Text(line)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard()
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
        .navigationTitle(route.name)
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
                .font(.appCardHero)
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
        .padding(14)
        .glassCard()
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
                    .foregroundStyle(Color.forge.opacity(0.35))
                    .interpolationMethod(.linear)
            }
            ForEach(pts.filter { $0.p.mean != nil }) { pt in
                LineMark(x: .value("Jour", pt.d), y: .value("Moyenne", pt.p.mean!), series: .value("s", "moyenne"))
                    .foregroundStyle(Color.appTextMuted)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(pts.filter { $0.p.value != nil }) { pt in
                LineMark(x: .value("Jour", pt.d), y: .value("Valeur", pt.p.value!), series: .value("s", "valeur"))
                    .foregroundStyle(Color.forge)
                    .interpolationMethod(.linear)        // segments droits : jamais au-delà des mesures
            }
            if let last, let v = last.p.value {
                PointMark(x: .value("Jour", last.d), y: .value("Valeur", v))
                    .foregroundStyle(tone == "favorable" || tone == "unfavorable" ? HealthTone.color(tone) : Color.forge)
                    .symbolSize(80)
            }
        }
        .chartYScale(domain: lo...max(hi, lo + 1))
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
                AppSectionHeader("Conseil")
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
            .glassCard()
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
                AppSectionHeader("Composants du score")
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
            .glassCard()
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
                AppSectionHeader(d.title)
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
            .glassCard()
        }
    }
}

// MARK: - Tab Picker

private struct HealthTabPicker: View {
    @Binding var activeTab: Int
    private let titles = ["Aujourd'hui", "Corrélations", "Historique"]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { i in
                let selected = activeTab == i
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { activeTab = i }
                } label: {
                    Text(titles[i])
                        .font(.appLabel.weight(selected ? .bold : .medium))
                        .foregroundColor(selected ? Color.selectedControlForeground : .gray)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(selected ? Color.selectedControlBackground : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(3)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Body Metrics

struct BodyMetricsCard: View {
    let summary: DailyHealthSummary
    @ObservedObject private var units = UnitSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("COMPOSITION CORPORELLE")
                .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
            HStack(spacing: 20) {
                if let w = summary.bodyWeight {
                    VStack(spacing: 2) {
                        Text(units.format(w, decimals: 1))
                            .font(.appTitle.weight(.black)).foregroundColor(Color.forge)
                        Text("Poids").font(.appCaption).foregroundColor(.gray)
                    }
                }
                if let bf = summary.bodyFatPct {
                    VStack(spacing: 2) {
                        Text(String(format: "%.1f%%", bf))
                            .font(.appTitle.weight(.black)).foregroundColor(.statusBlue)
                        Text("Masse grasse").font(.appCaption).foregroundColor(.gray)
                    }
                }
                if let wc = summary.waistCm {
                    VStack(spacing: 2) {
                        Text(String(format: "%.0f cm", wc))
                            .font(.appTitle.weight(.black)).foregroundColor(.statusPurple)
                        Text("Tour taille").font(.appCaption).foregroundColor(.gray)
                    }
                }
                Spacer()
            }
        }
        .padding(14).glassCard(color: Color.forge, intensity: 0.05)
    }
}

// MARK: - Weekly Steps Chart (interactive)

struct WeeklyStepsChart: View {
    let week: [DailyHealthSummary]
    @State private var selectedDay: DailyHealthSummary?

    private var data: [(String, Int, DailyHealthSummary)] {
        week.compactMap { d in
            guard let s = d.steps else { return nil }
            return (healthAxisDate(d.date), s, d)
        }.reversed()
    }

    var maxSteps: Int { max(data.map(\.1).max() ?? 1, 10000) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("PAS — 7 DERNIERS JOURS")
                    .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
                Spacer()
                Text("Tap pour détails")
                    .font(.appMicro).foregroundColor(.gray.opacity(0.6))
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(data.enumerated()), id: \.0) { i, item in
                    let pct = Double(item.1) / Double(maxSteps)
                    let color: Color = item.1 >= 10000 ? .statusGreen : (item.1 >= 6000 ? .statusOrange : .statusRed)
                    let isLast = i == data.count - 1
                    VStack(spacing: 3) {
                        Text(item.1 >= 1000 ? "\(item.1 / 1000)k" : "\(item.1)")
                            .font(.system(size: 10)).foregroundColor(color.opacity(0.8))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(color.opacity(isLast ? 1 : 0.5))
                            .frame(height: max(CGFloat(pct) * 60, 4))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(color, lineWidth: selectedDay?.date == item.2.date ? 2 : 0)
                            )
                        Text(item.0).font(.system(size: 10)).foregroundColor(.gray).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: 80, alignment: .bottom)
                    .onTapGesture { selectedDay = item.2 }
                }
            }
            .frame(height: 80)
        }
        .padding(14).glassCard(color: .statusGreen, intensity: 0.05)
        .sheet(item: $selectedDay) { day in
            HealthDayDetailSheet(day: day)
        }
    }
}

// MARK: - Health Day Detail Sheet (Fix 5: tap on bar)

struct HealthDayDetailSheet: View {
    let day: DailyHealthSummary
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var units = UnitSettings.shared
    @AppStorage("steps_daily_goal") private var stepsGoal: Int = 10000

    var body: some View {
        NavigationStack {
            List {
                if let sleep = day.sleepDuration {
                    Section("Sommeil") {
                        DetailMetricRow(icon: "moon.fill", color: .statusBlue, label: "Durée",
                                        value: String(format: "%.1fh", sleep))
                        if let q = day.sleepQuality {
                            DetailMetricRow(icon: "star.fill", color: .statusYellow, label: "Qualité",
                                            value: String(format: "%.0f%%", q))
                        }
                    }
                }
                Section("Activité") {
                    if let steps = day.steps {
                        DetailMetricRow(icon: "figure.walk", color: .statusGreen, label: "Pas",
                                        value: "\(steps)" + (steps >= stepsGoal ? " ✓" : ""))
                    }
                    if let active = day.activeMinutes {
                        DetailMetricRow(icon: "timer", color: Color.forge, label: "Minutes actives",
                                        value: String(format: "%.0f min", active))
                    }
                }
                Section("Cardio") {
                    if let hr = day.restingHeartRate {
                        DetailMetricRow(icon: "heart.fill", color: .statusRed, label: "FC repos",
                                        value: String(format: "%.0f bpm", hr))
                    }
                    if let hrv = day.hrv {
                        DetailMetricRow(icon: "waveform.path.ecg", color: .statusCyan, label: "HRV",
                                        value: String(format: "%.0f ms", hrv))
                    }
                }
                if let soreness = day.soreness {
                    Section("Récupération") {
                        DetailMetricRow(icon: "figure.strengthtraining.traditional", color: Color.forge,
                                        label: "Courbatures", value: "\(Int(soreness)) / 10")
                    }
                }
                if let w = day.bodyWeight {
                    Section("Corps") {
                        DetailMetricRow(icon: "scalemass.fill", color: Color.forge, label: "Poids",
                                        value: units.format(w, decimals: 1))
                        if let bf = day.bodyFatPct {
                            DetailMetricRow(icon: "chart.pie.fill", color: .statusBlue, label: "Masse grasse",
                                            value: String(format: "%.1f%%", bf))
                        }
                    }
                }
            }
            .navigationTitle(healthLongDate(day.date))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
    }
}

private struct DetailMetricRow: View {
    let icon: String
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(color)
                .frame(width: 24)
            Text(label)
                .foregroundColor(.primary)
            Spacer()
            Text(value)
                .fontWeight(.semibold)
                .foregroundColor(color)
        }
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
                        .foregroundColor(.gray)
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
                        .foregroundColor(Color.appDanger.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(10)
                .background(Color.appDanger.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

// MARK: - Accordion Row (copié de RecoveryView.AccordionRow L422)

private struct AccordionRow: View {
    let entry: RecoveryEntry
    var onEdit: () -> Void

    private static let isoFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    private static let displayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_CA")
        f.dateFormat = "EEE d MMM"
        return f
    }()

    private var formattedDate: String {
        guard let d = entry.date,
              let date = Self.isoFmt.date(from: d) else { return entry.date ?? "—" }
        return Self.displayFmt.string(from: date).capitalized
    }

    var body: some View {
        Button(action: onEdit) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(formattedDate)
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(Color.appOnSurface.opacity(0.9))
                    if let src = entry.source {
                        Text(src == "manual" ? "Manuel" : "Apple Santé")
                            .font(.appMicro)
                            .foregroundColor(.gray.opacity(0.55))
                    }
                }
                Spacer()
                Group {
                    metricChip(icon: "moon.zzz.fill",
                               value: entry.sleepHours.map { String(format: "%.1fh", $0) },
                               color: Color.statusBlue)
                    metricChip(icon: "waveform.path.ecg",
                               value: entry.hrv.map { String(format: "%.0f", $0) },
                               color: Color.appSuccess)
                    metricChip(icon: "heart.fill",
                               value: entry.restingHr.map { String(format: "%.0f", $0) },
                               color: Color.appDanger)
                }
                Image(systemName: "pencil")
                    .font(.appMicro)
                    .foregroundColor(.gray.opacity(0.35))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
    }

    private func metricChip(icon: String, value: String?, color: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon)
                .font(.appMicro)
                .foregroundColor(value != nil ? color : .gray.opacity(0.3))
            Text(value ?? "—")
                .font(.appCaption.weight(.semibold))
                .foregroundColor(value != nil ? Color.appOnSurface.opacity(0.85) : .gray.opacity(0.35))
        }
    }
}

// MARK: - Recovery Sleep Bar Chart (copié de RecoveryView.RecoverySleepBarChart L331)

private struct RecoverySleepBarChart: View {
    let entries: [RecoveryEntry]
    let goalHours: Double

    private func barColor(_ h: Double) -> Color {
        if h < 5 { return Color.appDanger }
        if h < goalHours * 0.85 { return Color.statusOrange }
        if h <= goalHours * 1.15 { return Color.appSuccess }
        return Color.statusBlue
    }


    var body: some View {
        let yMax = max((entries.compactMap(\.sleepHours).max() ?? 9) + 0.5, goalHours + 0.5)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "moon.zzz.fill").font(.appMicro).foregroundColor(Color.statusBlue)
                Text("SOMMEIL — \(entries.count) JOURS").font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.gray)
                Spacer()
                Text(String(format: "Obj. %.0fh", goalHours))
                    .font(.appMicro.weight(.semibold)).foregroundColor(Color.appSuccess.opacity(0.7))
            }
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let barW = w / CGFloat(entries.count) - 4
                let goalY = h - CGFloat(goalHours / yMax) * h

                ZStack(alignment: .topLeading) {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: goalY))
                        p.addLine(to: CGPoint(x: w, y: goalY))
                    }
                    .stroke(Color.appSuccess.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

                    ForEach(Array(entries.enumerated()), id: \.1.id) { i, entry in
                        let x = CGFloat(i) * (w / CGFloat(entries.count)) + 2
                        let bh = entry.sleepHours.map { CGFloat($0 / yMax) * h } ?? 0
                        let color = barColor(entry.sleepHours ?? 0)

                        RoundedRectangle(cornerRadius: 4)
                            .fill(color.opacity(0.75))
                            .frame(width: barW, height: bh)
                            .position(x: x + barW / 2, y: h - bh / 2)

                        if let q = entry.sleepQuality {
                            let qColor: Color = q >= 7 ? Color.appSuccess : (q >= 4 ? Color.statusYellow : Color.appDanger)
                            Circle()
                                .fill(qColor)
                                .frame(width: 5, height: 5)
                                .position(x: x + barW / 2, y: h - bh - 6)
                        }
                    }
                }
            }
            .frame(height: 90)

            // Une étiquette sur 5 (la plus récente toujours), centrée sous sa barre.
            GeometryReader { geo in
                let slot = geo.size.width / CGFloat(max(entries.count, 1))
                ZStack(alignment: .topLeading) {
                    ForEach(Array(entries.enumerated()), id: \.1.id) { i, entry in
                        if (entries.count - 1 - i) % 5 == 0 {
                            Text(healthAxisDate(entry.date ?? ""))
                                .font(.appMicro)
                                .foregroundColor(.gray)
                                .fixedSize()
                                .position(x: slot * (CGFloat(i) + 0.5), y: 6)
                        }
                    }
                }
            }
            .frame(height: 12)
        }
        .padding(14)
        .glassCard()
    }
}

// MARK: - Recovery 14d Chart

private struct Recovery14dChart: View {
    let history: [ReadinessHistoryPoint]

    private struct ChartPoint: Identifiable {
        let id: String
        let label: String
        let score: Double
        let color: Color
    }

    private static let mtl = TimeZone(identifier: "America/Toronto")!
    private static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.calendar   = Calendar(identifier: .iso8601)
        f.locale     = Locale(identifier: "en_US_POSIX")
        f.timeZone   = mtl
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var chartPoints: [ChartPoint] {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = Self.mtl
        let today = cal.startOfDay(for: Date())
        let byDate: [String: Int] = Dictionary(uniqueKeysWithValues: history.map { ($0.date, $0.score) })
        return (0..<14).reversed().compactMap { offset in
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.ymd.string(from: day)
            guard let s = byDate[key] else { return nil }
            let score = Double(s)
            let parts = key.split(separator: "-")
            let label = parts.count == 3 ? "\(parts[2])/\(parts[1])" : key
            let color: Color = score >= 75 ? .statusGreen : score >= 50 ? .statusOrange : .statusRed
            return ChartPoint(id: key, label: label, score: score, color: color)
        }
    }

    private var trend: (slope: Double, intercept: Double)? {
        let pts = chartPoints.enumerated().map { (x: Double($0.offset), y: $0.element.score) }
        guard pts.count >= 2 else { return nil }
        let n    = Double(pts.count)
        let sumX = pts.reduce(0) { $0 + $1.x }
        let sumY = pts.reduce(0) { $0 + $1.y }
        let sumXY = pts.reduce(0) { $0 + $1.x * $1.y }
        let sumX2 = pts.reduce(0) { $0 + $1.x * $1.x }
        let denom = n * sumX2 - sumX * sumX
        guard denom != 0 else { return nil }
        let slope     = (n * sumXY - sumX * sumY) / denom
        let intercept = (sumY - slope * sumX) / n
        return (slope, intercept)
    }

    var body: some View {
        let points      = chartPoints
        let trendResult = trend
        let trendLabel: String = {
            guard let t = trendResult else { return "Stable" }
            if t.slope > 0.5  { return "En hausse" }
            if t.slope < -0.5 { return "En baisse" }
            return "Stable"
        }()
        let trendColor: Color = {
            guard let t = trendResult else { return .statusOrange }
            if t.slope > 0.5  { return .statusGreen }
            if t.slope < -0.5 { return .statusRed }
            return .statusOrange
        }()
        let trendIcon: String = {
            guard let t = trendResult else { return "arrow.right" }
            if t.slope > 0.5  { return "arrow.up.right" }
            if t.slope < -0.5 { return "arrow.down.right" }
            return "arrow.right"
        }()

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("READINESS 14J")
                    .font(.appCaption.weight(.black))
                    .tracking(2)
                    .foregroundColor(.gray)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: trendIcon)
                        .font(.appMicro.weight(.bold))
                        .foregroundColor(trendColor)
                    Text(trendLabel)
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(trendColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(trendColor.opacity(0.12))
                .clipShape(Capsule())
            }

            Chart {
                ForEach(points) { p in
                    BarMark(
                        x: .value("Date", p.label),
                        y: .value("Score", p.score)
                    )
                    .foregroundStyle(p.color.opacity(0.75))
                    .cornerRadius(3)
                }

                if let t = trendResult, let first = points.first, let last = points.last {
                    let y0 = t.intercept
                    let yN = t.slope * Double(points.count - 1) + t.intercept
                    LineMark(
                        x: .value("Date", first.label),
                        y: .value("Tendance", max(0, min(100, y0))),
                        series: .value("S", "Tendance")
                    )
                    .foregroundStyle(Color.appOnSurface.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4]))
                    LineMark(
                        x: .value("Date", last.label),
                        y: .value("Tendance", max(0, min(100, yN))),
                        series: .value("S", "Tendance")
                    )
                    .foregroundStyle(Color.appOnSurface.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4]))
                }
            }
            .chartYScale(domain: 0.0...100.0)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) {
                    AxisValueLabel()
                        .font(.appMicro)
                        .foregroundStyle(Color.gray)
                }
            }
            .chartYAxis {
                AxisMarks(values: [0.0, 50.0, 75.0, 100.0]) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                        .foregroundStyle(Color.appSurfaceInset)
                    AxisValueLabel {
                        if let v = val.as(Double.self) {
                            Text("\(Int(v))")
                                .font(.appMicro)
                                .foregroundColor(.gray)
                        }
                    }
                }
            }
            .frame(height: 130)
        }
    }
}
