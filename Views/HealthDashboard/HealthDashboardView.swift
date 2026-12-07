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
    // Onglets Énergie / Historique (inchangés jusqu'à 5f) : chargés à leur première ouverture.
    // Seed synchrone depuis APIService.cachedSeed, puis réseau (forceRefresh: true).
    @State private var othersRequested: Bool = false
    @State private var weekState             = Loadable<[DailyHealthSummary]>()
    @State private var readinessState        = Loadable<ReadinessResponse>()
    @State private var recoveryLogState      = Loadable<[RecoveryEntry]>()
    @State private var energyState           = Loadable<EnergyDaily>()
    @State private var energyHistoryState    = Loadable<[EnergyHistoryDay]>()
    @State private var hrvAnalysisState      = Loadable<HRVAnalysis>()
    @State private var sleepHistoryState     = Loadable<[SleepEntry]>()
    @State private var readinessHistoryState = Loadable<[ReadinessHistoryPoint]>()
    @State private var editTarget: RecoveryEntry?

    // Accessors : garde le body intact. SwiftUI observe les Loadable via
    // Observation → chaque lecture `xxxState.value` est tracée automatiquement.
    private var week: [DailyHealthSummary]           { weekState.value ?? [] }
    private var readiness: ReadinessResponse?        { readinessState.value }
    private var recoveryLog: [RecoveryEntry]         { recoveryLogState.value ?? [] }
    private var energy: EnergyDaily?                 { energyState.value }
    private var energyHistory: [EnergyHistoryDay]    { energyHistoryState.value ?? [] }
    private var hrvAnalysis: HRVAnalysis?            { hrvAnalysisState.value }
    private var sleepHistory: [SleepEntry]           { sleepHistoryState.value ?? [] }
    private var readinessHistory: [ReadinessHistoryPoint] { readinessHistoryState.value ?? [] }

    // Sync + sheet
    @State private var syncError: String? = nil
    @State private var isSyncing: Bool = false
    @State private var showLogSheet: Bool = false

    private var today: DailyHealthSummary? { week.first }
    private var todayRecovery: RecoveryEntry? { recoveryLog.first }
    private var dailySummary: DailySummary? {
        readiness?.score.map { DailySummary(recoveryScore: Double($0)) }
    }

    /// Bandeau d'erreur de l'onglet affiché. Aujourd'hui : l'appel agrégé (+ la relecture
    /// de la récup avant « Compléter ma récupération »). Autres onglets : leurs Loadable.
    private var otherLoadableStates: [any LoadableStateView] {
        [
            weekState, readinessState, recoveryLogState,
            energyState, energyHistoryState,
            hrvAnalysisState, sleepHistoryState, readinessHistoryState,
        ]
    }

    private var topFailureAggregator: LoadableAggregator {
        activeTab == 0
            ? LoadableAggregator(groups: [
                LoadableRetryGroup(states: [todayState], retry: { await loadToday() }),
                LoadableRetryGroup(states: [recoveryLogState], retry: { await loadRecoveryLog() }),
              ])
            : LoadableAggregator(groups: [
                LoadableRetryGroup(states: otherLoadableStates, retry: { await loadOthers() })
              ])
    }

    /// AppLoadingView UNIQUEMENT en cold pur (aucun cache, chargement en cours).
    private var isInitialColdLoad: Bool {
        activeTab == 0
            ? todayState.isInitialLoad
            : otherLoadableStates.allSatisfy { !$0.hasValue } && otherLoadableStates.contains { $0.isLoading }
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
                                case 1: energyTab
                                default: historyTab
                                }
                                Spacer(minLength: 40)
                            }
                            .padding(.vertical, 16)
                            .padding(.bottom, contentBottomPadding)
                            .animation(.easeInOut(duration: 0.2), value: activeTab)
                        }
                        .refreshable {
                            if activeTab == 0 { await loadToday() } else { await loadOthers() }
                        }
                    }
                }
            }
            .navigationTitle("Santé")
            .navigationBarTitleDisplayMode(.large)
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
            guard activeTab != 0, !othersRequested else { return }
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

    // MARK: - Tab 1 — Énergie

    @ViewBuilder
    private var energyTab: some View {
        VStack(spacing: 16) {
            if let e = energy {
                if e.isError {
                    EnergyErrorCard(message: e.message ?? "Complète ton profil pour calculer ton bilan.")
                } else {
                    EnergyHeaderCard(energy: e)
                    EnergyBreakdownCard(energy: e, activeEnergy: todayRecovery?.activeEnergy)
                }
            } else {
                EnergyErrorCard(message: "Impossible de charger le bilan énergétique.")
            }

            if energyHistory.count >= 2 {
                EnergyChartSection(history: energyHistory, targetCalories: energy?.targetCalories)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)

        DynamicSuggestionsSection(
            energy: energy,
            recoveryToday: todayRecovery,
            sleepToday: sleepHistory.first,
            summary: dailySummary,
            hrv: hrvAnalysis
        )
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
        let readinessSeed       = api.cachedSeed(for: APIService.readinessCacheKey, as: ReadinessResponse.self)
        let recoveryRawSeed     = api.cachedSeed(for: APIService.recoveryDataCacheKey, as: RecoveryDataResponse.self)
        let energySeed          = api.cachedSeed(for: APIService.energyDailyCacheKey(), as: EnergyDaily.self)
        let energyHistorySeed   = api.cachedSeed(for: APIService.energyHistoryCacheKey(days: 7), as: [EnergyHistoryDay].self)
        let hrvSeed             = api.cachedSeed(for: APIService.hrvAnalysisCacheKey, as: HRVAnalysis.self)
        let sleepHistoryRawSeed = api.cachedSeed(for: APIService.sleepHistoryCacheKey(offset: 0), as: PagedResponse<SleepEntry>.self)
        let readinessHistoryRawSeed = api.cachedSeed(for: APIService.readinessHistoryCacheKey(days: 14), as: ReadinessHistoryResponse.self)

        // 2) 8 async let indépendants — déclaration et await dans le MÊME
        // ordre pour éviter le LIFO async-let crash iOS 26 beta. Chaque load
        // affecte seed+savedAt AVANT le await réseau → la vue est rendue
        // instantanément dès qu'un cache local existe.
        async let weekLoad: Void = weekState.load(seed: weekSeed.0, savedAt: weekSeed.1) {
            try await api.fetchWeeklyHealthSummary(days: 7, forceRefresh: true)
        }
        async let readinessLoad: Void = readinessState.load(seed: readinessSeed.0, savedAt: readinessSeed.1) {
            try await api.fetchReadiness(forceRefresh: true)
        }
        async let recoveryLogLoad: Void = recoveryLogState.load(seed: recoveryRawSeed.0?.recoveryLog, savedAt: recoveryRawSeed.1) {
            try await api.fetchRecoveryData(forceRefresh: true)
        }
        async let energyLoad: Void = energyState.load(seed: energySeed.0, savedAt: energySeed.1) {
            try await api.fetchEnergyDaily(forceRefresh: true)
        }
        async let energyHistoryLoad: Void = energyHistoryState.load(seed: energyHistorySeed.0, savedAt: energyHistorySeed.1) {
            try await api.fetchEnergyHistory(days: 7, forceRefresh: true)
        }
        async let hrvLoad: Void = hrvAnalysisState.load(seed: hrvSeed.0, savedAt: hrvSeed.1) {
            try await api.fetchHRVAnalysis(forceRefresh: true)
        }
        async let sleepHistoryLoad: Void = sleepHistoryState.load(seed: sleepHistoryRawSeed.0?.items, savedAt: sleepHistoryRawSeed.1) {
            let page = try await api.fetchSleepHistory(limit: 10, forceRefresh: true)
            return page.items
        }
        async let readinessHistoryLoad: Void = readinessHistoryState.load(seed: readinessHistoryRawSeed.0?.history, savedAt: readinessHistoryRawSeed.1) {
            try await api.fetchReadinessHistory(days: 14, forceRefresh: true)
        }

        _ = await weekLoad
        _ = await readinessLoad
        _ = await recoveryLogLoad
        _ = await energyLoad
        _ = await energyHistoryLoad
        _ = await hrvLoad
        _ = await sleepHistoryLoad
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
                    HealthNormalRow(item: item)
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

// MARK: - Tab Picker

private struct HealthTabPicker: View {
    @Binding var activeTab: Int
    private let titles = ["Aujourd'hui", "Énergie", "Historique"]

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

// MARK: - Recovery Score Ring

struct RecoveryScoreRing: View {
    let summary: DailyHealthSummary

    private var score: Double { summary.recoveryScore ?? 0 }
    private var scoreColor: Color {
        if score >= 70 { return .statusGreen }
        if score >= 50 { return .statusYellow }
        return .statusRed
    }

    var body: some View {
        HStack(spacing: 20) {
            ProgressRing(progress: score / 100, color: scoreColor, size: 100, lineWidth: 12,
                         backgroundColor: scoreColor.opacity(0.15), animation: .easeOut(duration: 0.8)) {
                VStack(spacing: 2) {
                    // KPI hero — .black volontaire (override displayWeight), densité > variance thème
                    if let s = summary.recoveryScore {
                        Text("\(Int(s))")
                            .font(.appTitle.weight(.black))
                            .foregroundColor(scoreColor)
                    } else {
                        Text("—")
                            .font(.appTitle.weight(.black))
                            .foregroundColor(.gray)
                    }
                    Text("/ 100").font(.appCaption).foregroundColor(.gray)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("SCORE DE RÉCUPÉRATION")
                    .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
                Text(scoreLabel)
                    .font(.appHeadline.weight(.bold))
                    .foregroundColor(scoreColor)
                Text(summary.date)
                    .font(.appCaption).foregroundColor(.gray)

                if let soreness = summary.soreness {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill").font(.appCaption).foregroundColor(Color.forge)
                        Text("Courbatures : \(Int(soreness))/10").font(.appCaption).foregroundColor(.gray)
                    }
                }
            }
            Spacer()
        }
        .padding(16)
        .glassCard(color: scoreColor, intensity: 0.06)
        .cornerRadius(16)
    }

    private var scoreLabel: String {
        if summary.recoveryScore == nil { return "Aucune donnée" }
        if score >= 80 { return "Excellente" }
        if score >= 60 { return "Bonne" }
        if score >= 40 { return "Moyenne" }
        return "Faible"
    }
}

// MARK: - Data Sources

struct DataSourcesRow: View {
    let sources: [String]

    private func sourceConfig(_ s: String) -> (String, Color) {
        switch s {
        case "healthkit": return ("apple.logo", .white)
        case "wearable":  return ("applewatch", .statusCyan)
        default:          return ("hand.point.up.fill", Color.forge)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("SOURCES").font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.gray)
            ForEach(sources, id: \.self) { src in
                let (icon, color) = sourceConfig(src)
                HStack(spacing: 4) {
                    Image(systemName: icon).font(.appCaption)
                    Text(src.capitalized).font(.appCaption.weight(.medium))
                }
                .foregroundColor(color)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(color.opacity(0.12))
                .cornerRadius(6)
            }
            Spacer()
        }
    }
}

// MARK: - KPI Grid with deltas

struct HealthKPIGrid: View {
    let summary: DailyHealthSummary
    let yesterday: DailyHealthSummary?
    var history: [DailyHealthSummary] = []
    var hkRestingHR: Double? = nil
    var hkHRV: Double? = nil
    var hkSpO2: Double? = nil
    var hkWristTemp: Double? = nil
    var hkActiveEnergy: Double? = nil

    @AppStorage("steps_daily_goal") private var stepsGoal: Int = 10000

    // Effective values: backend first, HealthKit as live fallback
    private var effectiveHR:  Double? { summary.restingHeartRate ?? hkRestingHR }
    private var effectiveHRV: Double? { summary.hrv ?? hkHRV }
    private var hrIsLive:  Bool { summary.restingHeartRate == nil && hkRestingHR != nil }
    private var hrvIsLive: Bool { summary.hrv == nil && hkHRV != nil }

    private func lastKnown(_ pick: (DailyHealthSummary) -> Double?) -> (value: Double, daysAgo: Int, label: String)? {
        for entry in history where entry.date != summary.date {
            if let v = pick(entry), let d = DateFormatter.isoDate.date(from: entry.date) {
                let days = max(1, Int((Calendar.current.startOfDay(for: Date()).timeIntervalSince(Calendar.current.startOfDay(for: d))) / 86400))
                let fmt = DateFormatter(); fmt.locale = Locale(identifier: "fr_FR")
                fmt.setLocalizedDateFormatFromTemplate("d MMM")
                return (v, days, fmt.string(from: d))
            }
        }
        return nil
    }

    private var lastHR: (value: Double, daysAgo: Int, label: String)? {
        effectiveHR == nil ? lastKnown { $0.restingHeartRate } : nil
    }
    private var lastHRV: (value: Double, daysAgo: Int, label: String)? {
        effectiveHRV == nil ? lastKnown { $0.hrv } : nil
    }
    private var staleBannerDays: Int? {
        let d = [lastHR?.daysAgo, lastHRV?.daysAgo].compactMap { $0 }.min()
        return (d.map { $0 > 2 } ?? false) ? d : nil
    }

    var body: some View {
        VStack(spacing: 10) {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            if let steps = summary.steps {
                let delta = yesterday?.steps.map { steps - $0 }
                let goalPct = stepsGoal > 0 ? "\(min(100, steps * 100 / stepsGoal))%" : nil
                StatCard(value: "\(steps)", label: "Pas", color: .statusGreen,
                         subtitle: goalPct.map { steps >= stepsGoal ? "✓ objectif" : "\($0) de l'objectif" },
                         delta: delta.map { deltaInt($0, invertGood: false) })
            }
            if let sleep = summary.sleepDuration {
                let delta = yesterday?.sleepDuration.map { sleep - $0 }
                StatCard(value: String(format: "%.1fh", sleep), label: "Sommeil", color: .statusBlue,
                         delta: delta.map { deltaDouble($0, unit: "h", invertGood: false) })
            }
            if let hr = effectiveHR {
                let delta = hrIsLive ? nil : yesterday?.restingHeartRate.map { hr - $0 }
                StatCard(value: String(format: "%.0f bpm", hr),
                         label: hrIsLive ? "FC repos ◆ live" : "FC repos", color: .statusRed,
                         delta: delta.map { deltaDouble($0, unit: "", invertGood: true) })
            } else if let last = lastHR {
                StatCard(value: String(format: "%.0f bpm", last.value),
                         label: "FC repos", color: .statusRed,
                         subtitle: "dernière mesure le \(last.label)")
            }
            if let hrv = effectiveHRV {
                let delta = hrvIsLive ? nil : yesterday?.hrv.map { hrv - $0 }
                StatCard(value: String(format: "%.0f ms", hrv),
                         label: hrvIsLive ? "HRV ◆ live" : "HRV", color: .statusCyan,
                         delta: delta.map { deltaDouble($0, unit: " ms", invertGood: false) })
            } else if let last = lastHRV {
                StatCard(value: String(format: "%.0f ms", last.value),
                         label: "HRV", color: .statusCyan,
                         subtitle: "dernière mesure le \(last.label)")
            }
            if let sp = hkSpO2 {
                StatCard(value: String(format: "%.0f%%", sp), label: "SpO₂ ◆ live", color: .statusCyan)
            }
            if let wt = hkWristTemp {
                StatCard(value: wt.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_CA"))) + " °C",
                         label: "Temp. poignet ◆ live", color: .statusPurple)
            }
            if let ae = hkActiveEnergy {
                StatCard(value: String(format: "%.0f kcal", ae), label: "Énergie active ◆ live", color: Color.forge)
            }
        }
        if staleBannerDays != nil {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "applewatch.slash")
                    .font(.appCaption).foregroundColor(Color.appTextMuted)
                Text("Aucune mesure récente : vérifie que ta Watch est portée et que le mode Économie d’énergie est désactivé.")
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.appSurfaceInset)
            .cornerRadius(8)
        }
        }
    }

    private func deltaInt(_ val: Int, invertGood: Bool) -> (String, Color) {
        let isGood = invertGood ? val < 0 : val >= 0
        let sign = val >= 0 ? "↑+" : "↓"
        return ("\(sign)\(val)", isGood ? .statusGreen : .statusRed)
    }

    private func deltaDouble(_ val: Double, unit: String, invertGood: Bool) -> (String, Color) {
        let isGood = invertGood ? val < 0 : val >= 0
        let sign = val >= 0 ? "↑+" : "↓"
        return ("\(sign)\(String(format: "%.1f", val))\(unit)", isGood ? .statusGreen : .statusRed)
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

// MARK: - Cardio Summary

struct CardioSummaryCard: View {
    let summary: DailyHealthSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CARDIO").font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
                if let t = summary.cardioType {
                    Text(t.capitalized).font(.appCaption.weight(.medium))
                        .foregroundColor(.statusCyan).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.statusCyan.opacity(0.12)).cornerRadius(4)
                }
            }
            HStack(spacing: 20) {
                if let d = summary.distanceKm {
                    MetricPill(value: String(format: "%.2f km", d), icon: "figure.run", color: .teal)
                }
                if let m = summary.activeMinutes {
                    MetricPill(value: String(format: "%.0f min", m), icon: "timer", color: Color.forge)
                }
                if let p = summary.pace {
                    MetricPill(value: p, icon: "speedometer", color: .statusBlue)
                }
                if let hr = summary.heartRateAvg {
                    MetricPill(value: String(format: "%.0f bpm", hr), icon: "heart.fill", color: .statusRed)
                }
            }
        }
        .padding(14).glassCard(color: .teal, intensity: 0.05)
    }
}

// MARK: - Training Summary

struct TrainingSummaryCard: View {
    let summary: DailyHealthSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ENTRAÎNEMENT MUSCULAIRE")
                .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
            HStack(spacing: 16) {
                if let rpe = summary.trainingRpe {
                    VStack(spacing: 2) {
                        Text(String(format: "%.1f", rpe))
                            .font(.appTitle.weight(.black)).foregroundColor(Color.forge)
                        Text("RPE").font(.appCaption).foregroundColor(.gray)
                    }
                }
                if let dur = summary.trainingDurationMin {
                    VStack(spacing: 2) {
                        Text(String(format: "%.0f min", dur))
                            .font(.appTitle.weight(.black)).foregroundColor(.appTextPrimary)
                        Text("Durée").font(.appCaption).foregroundColor(.gray)
                    }
                }
                Spacer()
            }
            if let exos = summary.trainingExercises, !exos.isEmpty {
                Text(exos.prefix(4).joined(separator: " · "))
                    .font(.appCaption).foregroundColor(.gray)
                    .lineLimit(2)
            }
        }
        .padding(14).glassCard(color: Color.forge, intensity: 0.05)
    }
}

// MARK: - Nutrition Summary

struct NutritionSummaryHealthCard: View {
    let summary: DailyHealthSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NUTRITION").font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
                Spacer()
                if let m = summary.meals {
                    Text("\(m) repas").font(.appCaption).foregroundColor(.gray)
                }
            }
            HStack(spacing: 12) {
                if let cal = summary.calories {
                    MacroChip(value: "\(Int(cal))", label: "kcal", color: Color.forge)
                }
                if let p = summary.protein {
                    MacroChip(value: "\(Int(p))g", label: "protéines", color: .statusRed)
                }
                if let c = summary.carbs {
                    MacroChip(value: "\(Int(c))g", label: "glucides", color: .statusYellow)
                }
                if let f = summary.fat {
                    MacroChip(value: "\(Int(f))g", label: "lipides", color: .statusBlue)
                }
            }
        }
        .padding(14).glassCard(color: Color.forge, intensity: 0.05)
    }
}

// MARK: - Weekly Sleep Chart (interactive)

struct WeeklySleepChart: View {
    let week: [DailyHealthSummary]
    @State private var selectedDay: DailyHealthSummary?

    private var data: [(String, Double, DailyHealthSummary)] {
        week.compactMap { d in
            guard let h = d.sleepDuration else { return nil }
            return (healthAxisDate(d.date), h, d)
        }.reversed()
    }

    var maxH: Double { max(data.map(\.1).max() ?? 1, 9) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("SOMMEIL — 7 DERNIERS JOURS")
                    .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
                Spacer()
                Text("Tap pour détails")
                    .font(.appMicro).foregroundColor(.gray.opacity(0.6))
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(data.enumerated()), id: \.0) { i, item in
                    let pct = maxH > 0 ? item.1 / maxH : 0
                    let color: Color = item.1 >= 7 ? .statusBlue : (item.1 >= 5 ? Color.forge : .statusRed)
                    let isLast = i == data.count - 1
                    VStack(spacing: 3) {
                        Text(String(format: "%.0fh", item.1))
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
        .padding(14).glassCard(color: .statusBlue, intensity: 0.05)
        .sheet(item: $selectedDay) { day in
            HealthDayDetailSheet(day: day)
        }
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

// MARK: - Sub-components

struct MetricPill: View {
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.appCaption).foregroundColor(color)
            Text(value).font(.appCaption.weight(.semibold)).foregroundColor(.appTextPrimary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(color.opacity(0.1)).cornerRadius(8)
    }
}

struct MacroChip: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.appLabel.weight(.bold)).foregroundColor(color)
            Text(label).font(.appMicro).foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(color.opacity(0.08))
        .cornerRadius(8)
    }
}

// MARK: - Life Stress Card

struct LifeStressCard: View {
    let score: LifeStressScore
    let trend: [LifeStressScore]

    private var color: Color {
        switch score.score {
        case 80...: return .statusGreen
        case 60..<80: return .statusYellow
        case 40..<60: return .statusOrange
        default: return .statusRed
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ÉQUILIBRE DE VIE")
                        .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
                    Text(stressLabel)
                        .font(.appBody.weight(.bold)).foregroundColor(color)
                }
                Spacer()
                // Score ring
                ZStack {
                    Circle()
                        .stroke(color.opacity(0.15), lineWidth: 10)
                        .frame(width: 72, height: 72)
                    Circle()
                        .trim(from: 0, to: CGFloat(score.score / 100))
                        .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 72, height: 72)
                        .animation(.easeOut(duration: 0.8), value: score.score)
                    Text(String(format: "%.0f", score.score))
                        .font(.appTitle.weight(.black)).foregroundColor(color)
                }
            }

            // Flags
            let activeFlags = flagItems.filter(\.1)
            if !activeFlags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(activeFlags, id: \.0) { label, _ in
                        Text(label)
                            .font(.appCaption.weight(.semibold))
                            .foregroundColor(.statusRed)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.statusRed.opacity(0.12))
                            .cornerRadius(5)
                    }
                }
            }

            // Recommendations
            if !score.recommendations.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(score.recommendations, id: \.self) { rec in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "lightbulb.fill")
                                .font(.appCaption).foregroundColor(.statusYellow)
                            Text(rec)
                                .font(.appCaption).foregroundColor(.gray)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            // 7-day trend
            if trend.count >= 2 {
                LifeStressTrendChart(trend: trend)
            }

            // Data coverage
            if score.dataCoverage < 0.6 {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.appCaption).foregroundColor(Color.forge)
                    Text("Données partielles (\(Int(score.dataCoverage * 100))% de couverture)")
                        .font(.appCaption).foregroundColor(.gray)
                }
            }
        }
        .padding(16)
        .glassCard(color: color, intensity: 0.06)
        .cornerRadius(16)
    }

    private var stressLabel: String {
        switch score.score {
        case 80...: return "Récupération optimale"
        case 60..<80: return "Bonne forme"
        case 40..<60: return "Fatigue modérée"
        default: return "Surmenage détecté"
        }
    }

    private var flagItems: [(String, Bool)] {
        [
            ("Chute HRV",          score.flags.hrvDrop),
            ("Manque sommeil",     score.flags.sleepDeprivation),
            ("Surcharge d'entraîn.", score.flags.trainingOverload),
        ]
    }
}

// MARK: - Life Stress Trend Chart

struct LifeStressTrendChart: View {
    let trend: [LifeStressScore]

    private var data: [(String, Double)] {
        trend.reversed().map { (healthAxisDate($0.date), $0.score) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TENDANCE 7 JOURS")
                .font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.gray)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(data.enumerated()), id: \.0) { i, item in
                    let pct = item.1 / 100.0
                    let barColor: Color = item.1 >= 80 ? .statusGreen : (item.1 >= 60 ? .statusYellow : (item.1 >= 40 ? .statusOrange : .statusRed))
                    let isLast = i == data.count - 1
                    VStack(spacing: 2) {
                        Text(String(format: "%.0f", item.1))
                            .font(.system(size: 10)).foregroundColor(barColor.opacity(0.8))
                        RoundedRectangle(cornerRadius: 3)
                            .fill(barColor.opacity(isLast ? 1.0 : 0.5))
                            .frame(height: max(CGFloat(pct) * 48, 3))
                        Text(item.0).font(.system(size: 10)).foregroundColor(.gray).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: 64, alignment: .bottom)
                }
            }
            .frame(height: 64)
        }
    }
}

// MARK: - Day Status Header (Fix 1: Recovery hero + LSS secondary)

struct DayStatusHeaderView: View {
    let summary: DailyHealthSummary
    let lifeStress: LifeStressScore?
    let readinessScore: Int?

    private var recoveryColor: Color {
        guard let s = readinessScore else { return .gray }
        if s >= 70 { return .statusGreen }
        if s >= 50 { return .statusYellow }
        return .statusRed
    }
    private var recoveryLabel: String {
        guard let s = readinessScore else { return "Aucune donnée" }
        if s >= 80 { return "Excellente" }
        if s >= 60 { return "Bonne" }
        if s >= 40 { return "Moyenne" }
        return "Faible"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 20) {
                // Recovery ring — hero
                ZStack {
                    Circle()
                        .stroke(recoveryColor.opacity(0.15), lineWidth: 12)
                        .frame(width: 90, height: 90)
                    Circle()
                        .trim(from: 0, to: readinessScore.map { CGFloat($0) / 100 } ?? 0)
                        .stroke(recoveryColor, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 90, height: 90)
                        .animation(.easeOut(duration: 0.8), value: readinessScore)
                    VStack(spacing: 1) {
                        if let s = readinessScore {
                            Text("\(s)")
                                .font(.appTitle.weight(.black)).foregroundColor(recoveryColor)
                        } else {
                            Text("—").font(.appTitle.weight(.black)).foregroundColor(.gray)
                        }
                        Text("/ 100").font(.appMicro).foregroundColor(.gray)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("ÉTAT DU JOUR")
                        .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
                    Text(recoveryLabel)
                        .font(.appTitle.weight(.bold)).foregroundColor(recoveryColor)

                    // LSS — indicateur secondaire
                    if let lss = lifeStress {
                        let lssColor: Color = lss.score >= 80 ? .statusGreen : lss.score >= 60 ? .statusYellow : lss.score >= 40 ? .statusOrange : .statusRed
                        let lssLabel: String = lss.score >= 80 ? "Récup. optimale" : lss.score >= 60 ? "Bonne forme" : lss.score >= 40 ? "Fatigue modérée" : "Surmenage"
                        HStack(spacing: 4) {
                            Text("Équilibre de vie")
                                .font(.appCaption).foregroundColor(.gray)
                            Text(String(format: "%.0f", lss.score))
                                .font(.appCaption.weight(.bold)).foregroundColor(lssColor)
                            Text("·").font(.appCaption).foregroundColor(.gray)
                            Text(lssLabel)
                                .font(.appCaption).foregroundColor(lssColor)
                        }
                    }

                    if let soreness = summary.soreness {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill").font(.appCaption).foregroundColor(Color.forge)
                            Text("Courbatures \(Int(soreness))/10")
                                .font(.appCaption).foregroundColor(.gray)
                        }
                    }
                }
                Spacer()
            }

            // Flags LSS actifs
            if let lss = lifeStress {
                let active = [("Chute HRV", lss.flags.hrvDrop),
                              ("Manque sommeil", lss.flags.sleepDeprivation),
                              ("Surcharge entraîn.", lss.flags.trainingOverload)]
                    .filter(\.1)
                if !active.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(active, id: \.0) { label, _ in
                            Text(label)
                                .font(.appCaption.weight(.semibold))
                                .foregroundColor(.statusRed)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Color.statusRed.opacity(0.12))
                                .cornerRadius(5)
                        }
                        Spacer()
                    }
                }
            }
        }
        .padding(16)
        .glassCard(color: recoveryColor, intensity: 0.07)
        .cornerRadius(16)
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
                if day.recoveryScore != nil || day.soreness != nil {
                    Section("Récupération") {
                        if let rec = day.recoveryScore {
                            DetailMetricRow(icon: "bolt.fill", color: Color.forge, label: "Score",
                                            value: "\(Int(rec)) / 100")
                        }
                        if let soreness = day.soreness {
                            DetailMetricRow(icon: "figure.strengthtraining.traditional", color: Color.forge,
                                            label: "Courbatures", value: "\(Int(soreness)) / 10")
                        }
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

// MARK: - Readiness Hero

private struct ReadinessHero: View {
    let score: Int?

    private var scoreColor: Color {
        guard let s = score else { return .gray }
        if s >= 75 { return .statusGreen }
        if s >= 50 { return .statusOrange }
        return .statusRed
    }
    private var statusLabel: String {
        guard let s = score else { return "Aucune donnée" }
        if s >= 75 { return "Bon" }
        if s >= 50 { return "Moyen" }
        return "Faible"
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.appSurfaceInset, lineWidth: 6)
                    .frame(width: 64, height: 64)
                Circle()
                    .trim(from: 0, to: score.map { CGFloat($0) / 100 } ?? 0)
                    .stroke(scoreColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .frame(width: 64, height: 64)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: score)
                Text(score.map { "\($0)" } ?? "—")
                    .font(.system(size: 18, weight: .black, design: .rounded))
                    .foregroundColor(scoreColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("READINESS")
                    .font(.appCaption.weight(.bold))
                    .tracking(2)
                    .foregroundColor(.gray)
                Text(statusLabel)
                    .font(.appHeadline.weight(.bold))
                    .foregroundColor(scoreColor)
            }
            Spacer()
        }
        .padding(14)
        .glassCard(color: scoreColor, intensity: 0.07)
        .cornerRadius(16)
        .overlay {
            TappableMetricOverlay(entry: InfoEntry.readinessMetric, title: "Readiness")
        }
    }
}

// MARK: - Tappable helpers

private struct TappableMetricOverlay: View {
    let entry: InfoEntry
    let title: String
    @State private var showInfo = false

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { showInfo = true }
            .sheet(isPresented: $showInfo) {
                InfoSheetView(title: title, entries: [entry])
            }
    }
}

private struct TappableSleepStat: View {
    let label: String
    let value: String
    @State private var showInfo = false

    var body: some View {
        Button { showInfo = true } label: {
            VStack(spacing: 2) {
                Text(value)
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .foregroundColor(.appTextPrimary)
                HStack(spacing: 2) {
                    Text(label)
                        .font(.appMicro.weight(.medium))
                        .foregroundColor(.gray)
                    Image(systemName: "info.circle")
                        .font(.system(size: 7))
                        .foregroundColor(.gray.opacity(0.4))
                }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showInfo) {
            InfoSheetView(title: label, entries: [InfoEntry.sleepStreakMetric])
        }
    }
}

// MARK: - Sleep Stats Row

private struct SleepStatsRow: View {
    let stats: SleepStats

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SOMMEIL — MOYENNES")
                .font(.appCaption.weight(.bold)).tracking(2).foregroundColor(.gray)
            HStack(spacing: 0) {
                if let d = stats.avgDuration {
                    sleepStat(label: "Moy. durée", value: String(format: "%.1fh", d))
                    Spacer()
                }
                if let q = stats.avgQuality {
                    sleepStat(label: "Moy. qualité", value: String(format: "%.1f/5", q))
                    Spacer()
                }
                if stats.streak > 0 {
                    // Série comptée sur 90 jours d'historique (sleep.py) : au-delà, « 90+ ».
                    TappableSleepStat(label: "Jours consécutifs",
                                      value: stats.streak >= 90 ? "90+ j" : "\(stats.streak) j")
                }
            }
            .padding(.vertical, 4)
        }
        .padding(14)
        .glassCard(color: .statusBlue, intensity: 0.05)
    }

    private func sleepStat(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .black, design: .rounded))
                .foregroundColor(.appTextPrimary)
            Text(label)
                .font(.appMicro.weight(.medium))
                .foregroundColor(.gray)
        }
    }
}

// MARK: - Secondary Metrics Grid

private struct SecondaryMetricsGrid: View {
    let entry: RecoveryEntry

    var body: some View {
        let deltaFC: Double? = entry.hrMorning.flatMap { m in entry.hrPostWorkout.map { p in p - m } }
        let deltaColor: Color = deltaFC.map { d in d <= 10 ? .statusGreen : d <= 20 ? .statusOrange : .statusRed } ?? .gray

        LazyVGrid(
            columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
            spacing: 8
        ) {
            TappableMetricCell(label: "FC Matin", value: entry.hrMorning.map { "\(Int($0)) bpm" } ?? "—",
                               icon: "sun.max.fill", color: .statusYellow, infoEntry: InfoEntry.hrMorningMetric)
            TappableMetricCell(label: "FC Post-Séance", value: entry.hrPostWorkout.map { "\(Int($0)) bpm" } ?? "—",
                               icon: "figure.strengthtraining.traditional", color: Color.forge,
                               infoEntry: InfoEntry.hrPostWorkoutMetric)
            TappableMetricCell(label: "FC Soir", value: entry.hrEvening.map { "\(Int($0)) bpm" } ?? "—",
                               icon: "moon.fill", color: .indigo, infoEntry: InfoEntry.hrEveningMetric)
            if let d = deltaFC {
                TappableMetricCell(
                    label: "Delta FC",
                    value: (d >= 0 ? "+" : "") + "\(Int(d)) bpm",
                    icon: "arrow.up.arrow.down", color: deltaColor, valueColor: deltaColor,
                    infoEntry: InfoEntry.deltaFcMetric
                )
            }
        }
    }
}

// MARK: - Delta FC Card (copié de RecoveryView.deltaFCCard — matin vs repos)

private struct DeltaFCCard: View {
    let entry: RecoveryEntry

    var body: some View {
        Group {
            if let hrM = entry.hrMorning, let rhr = entry.restingHr {
                let delta = hrM - rhr
                let dColor: Color = delta < 10 ? Color.appSuccess : (delta < 20 ? Color.statusOrange : Color.appDanger)
                HStack(spacing: 0) {
                    VStack(spacing: 3) {
                        Text("FC MATIN").font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.gray)
                        Text(String(format: "%.0f bpm", hrM))
                            .font(.system(size: 22, weight: .black, design: .rounded)).foregroundColor(Color.statusCyan)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 3) {
                        Text("DELTA").font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.gray)
                        Text(String(format: "%+.0f", delta))
                            .font(.system(size: 22, weight: .black, design: .rounded)).foregroundColor(dColor)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 3) {
                        Text("FC REPOS").font(.appMicro.weight(.bold)).tracking(2).foregroundColor(.gray)
                        Text(String(format: "%.0f bpm", rhr))
                            .font(.system(size: 22, weight: .black, design: .rounded)).foregroundColor(Color.appDanger)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 14)
                .glassCard()
            }
        }
    }
}

// MARK: - Energy Header Card

private struct EnergyHeaderCard: View {
    let energy: EnergyDaily

    var body: some View {
        let score  = energy.energyScore
        let color  = energy.statusColor
        let status = energy.statusLabel
        let bal    = energy.formattedBalance

        VStack(spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .stroke(Color.appSurfaceInset, lineWidth: 6)
                        .frame(width: 68, height: 68)
                    Circle()
                        .trim(from: 0, to: CGFloat(score) / 100)
                        .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .frame(width: 68, height: 68)
                        .rotationEffect(.degrees(-90))
                    Text("\(score)")
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundColor(color)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(status)
                        .font(.appHeadline.weight(.bold))
                        .foregroundColor(color)
                    if let obj = energy.objective {
                        Text("Objectif : \(obj.capitalized)")
                            .font(.appCaption)
                            .foregroundColor(.gray)
                    }
                    if let target = energy.targetBalance {
                        Text("Cible : \(target)")
                            .font(.appCaption)
                            .foregroundColor(.gray)
                    }
                }
                Spacer()
            }

            Divider().background(Color.appSeparatorStrong)

            HStack(spacing: 0) {
                energyKPI(label: "Dépenses",
                          value: energy.tdee.map { "\($0)" } ?? "—",
                          unit: "kcal", color: .statusBlue)
                Spacer()
                energyKPI(label: "Apports",
                          value: energy.intake.map { "\($0)" } ?? "—",
                          unit: "kcal", color: .statusGreen)
                Spacer()
                energyKPI(label: "Bilan",
                          value: bal,
                          unit: "", color: energy.statusColor)
            }

            if energy.isTooEarly == true {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.appCaption)
                        .foregroundColor(.gray)
                    Text("Bilan partiel — BMR proraté au temps écoulé")
                        .font(.appCaption)
                        .foregroundColor(.gray)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(color.opacity(0.25), lineWidth: 1)
        )
    }

    private func energyKPI(label: String, value: String, unit: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.appCaption.weight(.semibold))
                .tracking(0.5)
                .foregroundColor(.gray)
            Text(value)
                .font(.system(size: 16, weight: .black, design: .rounded))
                .foregroundColor(color)
            if !unit.isEmpty {
                Text(unit)
                    .font(.appCaption)
                    .foregroundColor(.gray)
            }
        }
    }
}

// MARK: - Energy Breakdown Card

private struct EnergyBreakdownCard: View {
    let energy: EnergyDaily
    var activeEnergy: Double? = nil

    var body: some View {
        let bmrVal   = energy.bmrElapsed ?? energy.bmr ?? 0
        let eatW     = energy.eatWorkouts ?? 0
        let eatC     = energy.eatCardio ?? 0
        let neatVal  = energy.neat ?? 0
        let tdee     = energy.tdee ?? 0
        let isRestDay = eatW == 0 && eatC == 0

        VStack(alignment: .leading, spacing: 12) {
            Text("DÉPENSES DU JOUR")
                .font(.appCaption.weight(.black))
                .tracking(2)
                .foregroundColor(.gray)

            VStack(spacing: 8) {
                breakdownRow(label: "BMR",
                             subtitle: energy.bmrFormulaProgressLabel,
                             value: bmrVal,
                             color: .statusBlue,
                             total: tdee)
                if eatW > 0 {
                    breakdownRow(label: "Musculation",
                                 subtitle: "\(energy.breakdown?.workouts?.count ?? 0) séance(s)",
                                 value: eatW,
                                 color: Color.forge,
                                 total: tdee)
                }
                if eatC > 0 {
                    breakdownRow(label: "Cardio",
                                 subtitle: "\(energy.breakdown?.cardio?.count ?? 0) session(s)",
                                 value: eatC,
                                 color: Color.statusCyan,
                                 total: tdee)
                }
                if neatVal > 0 {
                    let stepsLabel: String = {
                        if let net = energy.breakdown?.stepsNet, let total = energy.breakdown?.steps, net < total {
                            return "\(net) pas nets (\(total) bruts)"
                        }
                        return energy.breakdown?.stepsNet.map { "\($0) pas" }
                            ?? energy.breakdown?.steps.map { "\($0) pas" }
                            ?? "Activité légère"
                    }()
                    breakdownRow(label: "NEAT",
                                 subtitle: stepsLabel,
                                 value: neatVal,
                                 color: .statusGreen,
                                 total: tdee)
                } else if energy.breakdown?.steps == nil {
                    HStack(spacing: 8) {
                        Image(systemName: "figure.walk")
                            .font(.appCaption)
                            .foregroundColor(.gray)
                        Text("Active Apple Watch pour calculer ton NEAT")
                            .font(.appCaption)
                            .foregroundColor(.gray)
                    }
                    .padding(.top, 2)
                }

                if let ae = activeEnergy, ae > 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "applewatch")
                            .font(.appCaption)
                            .foregroundColor(isRestDay && ae > 800 ? Color.forge : .gray)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Dépense active (HealthKit)")
                                .font(.appCaption.weight(.medium))
                                .foregroundColor(Color.appOnSurface.opacity(0.75))
                            if isRestDay && ae > 800 {
                                Text("Activité élevée malgré le repos")
                                    .font(.appCaption)
                                    .foregroundColor(Color.forge)
                            }
                        }
                        Spacer()
                        Text("\(Int(ae)) kcal")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundColor(isRestDay && ae > 800 ? Color.forge : .gray)
                    }
                    .padding(.top, 2)
                }

                Divider().background(Color.appSeparatorStrong)

                HStack {
                    Text("Total TDEE")
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                    Spacer()
                    Text("\(tdee) kcal")
                        .font(.system(size: 15, weight: .black, design: .rounded))
                        .foregroundColor(Color.forge)
                }
            }
        }
        .padding(16)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func breakdownRow(label: String, subtitle: String,
                              value: Int, color: Color, total: Int) -> some View {
        let pct = total > 0 ? CGFloat(value) / CGFloat(total) : 0

        return VStack(spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.appLabel.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                    Text(subtitle)
                        .font(.appCaption)
                        .foregroundColor(.gray)
                }
                Spacer()
                Text("\(value) kcal")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.appSurfaceInset)
                        .frame(height: 4)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color)
                        .frame(width: geo.size.width * pct, height: 4)
                }
            }
            .frame(height: 4)
        }
    }
}

// MARK: - Energy Error Card

private struct EnergyErrorCard: View {
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.appTitle.weight(.regular))
                .foregroundColor(Color.forge)
            Text(message)
                .font(.appLabel.weight(.regular))
                .foregroundColor(Color.appOnSurface.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.forge.opacity(0.2), lineWidth: 1)
        )
    }
}

// MARK: - Energy Chart Section

private struct EnergyChartSection: View {
    let history: [EnergyHistoryDay]
    var targetCalories: Int? = nil
    @State private var selectedDay: EnergyHistoryDay?

    private var yDomain: ClosedRange<Int> {
        let allVals = history.flatMap { day -> [Int] in
            var v = [day.tdee]
            if let i = day.intake { v.append(i) }
            return v
        }
        let lo = (allVals.min() ?? 0) - 200
        let hi = (allVals.max() ?? 3000) + 200
        return max(0, lo)...hi
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("DÉPENSES VS APPORTS — 7J")
                    .font(.appCaption.weight(.black))
                    .tracking(2)
                    .foregroundColor(.gray)
                Spacer()
                HStack(spacing: 12) {
                    legendDot(color: .statusBlue,   label: "TDEE")
                    legendDot(color: .statusGreen,  label: "Apports")
                    if targetCalories != nil {
                        legendDot(color: .statusYellow, label: "Cible")
                    }
                }
            }

            Chart {
                ForEach(history) { day in
                    if let intake = day.intake {
                        let lo = min(intake, day.tdee)
                        let hi = max(intake, day.tdee)
                        AreaMark(
                            x: .value("Date", day.shortDate),
                            yStart: .value("Lo", lo),
                            yEnd: .value("Hi", hi)
                        )
                        .foregroundStyle(
                            (intake >= day.tdee ? Color.statusGreen : Color.statusRed).opacity(0.14)
                        )
                        .interpolationMethod(.catmullRom)
                    }
                }

                ForEach(history) { day in
                    LineMark(
                        x: .value("Date", day.shortDate),
                        y: .value("TDEE", day.tdee),
                        series: .value("Série", "Dépenses")
                    )
                    .foregroundStyle(Color.statusBlue)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2))

                    PointMark(
                        x: .value("Date", day.shortDate),
                        y: .value("TDEE", day.tdee)
                    )
                    .foregroundStyle(Color.statusBlue)
                    .symbolSize(20)
                }

                ForEach(history.filter { $0.intake != nil }) { day in
                    LineMark(
                        x: .value("Date", day.shortDate),
                        y: .value("Apports", day.intake ?? 0),
                        series: .value("Série", "Apports")
                    )
                    .foregroundStyle(Color.statusGreen)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2))

                    PointMark(
                        x: .value("Date", day.shortDate),
                        y: .value("Apports", day.intake ?? 0)
                    )
                    .foregroundStyle(Color.statusGreen)
                    .symbolSize(20)
                }

                if let target = targetCalories {
                    RuleMark(y: .value("Cible", target))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 3]))
                        .foregroundStyle(Color.statusYellow.opacity(0.5))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Cible \(target) kcal")
                                .font(.system(size: 8))
                                .foregroundColor(Color.statusYellow.opacity(0.7))
                        }
                }

                if let sel = selectedDay {
                    RuleMark(x: .value("Sélection", sel.shortDate))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4]))
                        .foregroundStyle(Color.appOnSurface.opacity(0.3))
                        .annotation(position: .top, alignment: .center) {
                            dayAnnotation(sel)
                        }
                }
            }
            .chartYScale(domain: yDomain)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                        .foregroundStyle(Color.appSurfaceInset)
                    AxisValueLabel {
                        if let v = val.as(Int.self) {
                            Text("\(v / 100 * 100)")
                                .font(.appMicro)
                                .foregroundColor(.gray)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { val in
                    AxisValueLabel()
                        .font(.appMicro)
                        .foregroundStyle(Color.gray)
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let x = value.location.x - geo[plotFrame].origin.x
                                if let label: String = proxy.value(atX: x) {
                                    selectedDay = history.first { $0.shortDate == label }
                                }
                            }
                            .onEnded { _ in
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                    selectedDay = nil
                                }
                            }
                        )
                }
            }
            .frame(height: 180)
        }
        .padding(16)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.appCaption).foregroundColor(.gray)
        }
    }

    private func dayAnnotation(_ day: EnergyHistoryDay) -> some View {
        VStack(spacing: 2) {
            Text(healthLongDate(day.date))
                .font(.appMicro.weight(.semibold))
                .foregroundColor(.appTextPrimary)
            Text("TDEE \(day.tdee) kcal")
                .font(.appMicro)
                .foregroundColor(.statusBlue)
            if let i = day.intake {
                Text("Apports \(i) kcal")
                    .font(.appMicro)
                    .foregroundColor(.statusGreen)
            }
            if let b = day.balance {
                Text(b >= 0 ? "+\(b) kcal" : "\(b) kcal")
                    .font(.appMicro.weight(.bold))
                    .foregroundColor(b >= 0 ? .statusGreen : .statusRed)
            }
        }
        .padding(6)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Dynamic Suggestions Section

private struct DynamicSuggestionsSection: View {
    let energy: EnergyDaily?
    let recoveryToday: RecoveryEntry?
    let sleepToday: SleepEntry?
    let summary: DailySummary?
    let hrv: HRVAnalysis?

    private struct Suggestion: Identifiable {
        let id = UUID()
        let icon: String
        let color: Color
        let title: String
        let detail: String
        let priority: Int
    }

    private var suggestions: [Suggestion] {
        var list: [Suggestion] = []

        let balance       = energy?.balance ?? 0
        let balanceStatus = energy?.balanceStatus ?? ""
        let intake        = energy?.intake ?? 0
        let neat          = energy?.neat
        let sleepHours    = sleepToday?.durationHours ?? 0
        let fatigue       = recoveryToday?.fatigue ?? 0
        let soreness      = recoveryToday?.soreness ?? 0
        let readiness     = summary?.recoveryScore ?? hrv?.hrvScore
        let hrvZone       = hrv?.hrvZone ?? ""

        let tooEarly = energy?.isTooEarly == true

        if let r = readiness, r < 40 {
            list.append(Suggestion(
                icon: "moon.zzz.fill", color: .statusRed,
                title: "Récupération critique",
                detail: "Score de récupération très bas — journée de repos total recommandée.",
                priority: 2
            ))
        }

        if !tooEarly && balance <= -700 {
            list.append(Suggestion(
                icon: "exclamationmark.triangle.fill", color: .statusRed,
                title: "Déficit sévère",
                detail: "Ton bilan est inférieur à -700 kcal — risque de perte musculaire. Augmente tes apports.",
                priority: 1
            ))
        } else if !tooEarly && balanceStatus == "deficit_aggressive" {
            list.append(Suggestion(
                icon: "flame.fill", color: .statusRed,
                title: "Déficit agressif",
                detail: "Déficit entre -500 et -700 kcal. Ajoute une collation protéinée pour préserver la masse musculaire.",
                priority: 2
            ))
        }

        if sleepHours > 0 && sleepHours < 6 {
            list.append(Suggestion(
                icon: "bed.double.fill", color: Color.forge,
                title: "Sommeil insuffisant",
                detail: "Moins de 6h cette nuit — la récupération et la synthèse protéique sont compromises. Couche-toi plus tôt.",
                priority: 3
            ))
        }

        if fatigue >= 7 || soreness >= 7 {
            let field = fatigue >= soreness ? "fatigue" : "courbatures"
            list.append(Suggestion(
                icon: "bolt.slash.fill", color: Color.forge,
                title: "Récupération insuffisante",
                detail: "Score de \(field) élevé — envisage une séance légère ou un jour de repos actif aujourd'hui.",
                priority: 3
            ))
        }

        if !tooEarly && balanceStatus == "surplus_high" {
            list.append(Suggestion(
                icon: "arrow.up.circle.fill", color: Color.forge,
                title: "Surplus trop élevé",
                detail: "Ton surplus dépasse +600 kcal. Ajoute 20-30 min de cardio ou réduis de ~200 kcal.",
                priority: 4
            ))
        }

        if !tooEarly && intake == 0 && !(energy?.isError ?? true) {
            list.append(Suggestion(
                icon: "fork.knife", color: .statusBlue,
                title: "Nutrition non enregistrée",
                detail: "Aucun apport saisi aujourd'hui — log tes repas pour calculer ton bilan réel.",
                priority: 5
            ))
        }

        if neat == nil && !(energy?.isError ?? true) {
            list.append(Suggestion(
                icon: "applewatch", color: .statusBlue,
                title: "NEAT non calculé",
                detail: "Porte ton Apple Watch pour mesurer tes pas et inclure le NEAT dans ton TDEE.",
                priority: 6
            ))
        }

        if hrvZone == "green" && sleepHours >= 7 {
            list.append(Suggestion(
                icon: "waveform.path.ecg.rectangle.fill", color: .statusGreen,
                title: "HRV optimal + bon sommeil",
                detail: "Système nerveux bien récupéré. Journée idéale pour une séance intense ou un record personnel.",
                priority: 7
            ))
        }

        let hasAlert = list.contains { $0.priority <= 4 }
        if !hasAlert {
            let isBalanced = ["balanced", "deficit_optimal", "surplus_optimal"].contains(balanceStatus)
            let goodSleep  = sleepHours >= 7
            let goodRecov  = (readiness ?? 0) >= 65
            if isBalanced && goodSleep && goodRecov {
                list.append(Suggestion(
                    icon: "checkmark.seal.fill", color: .statusGreen,
                    title: "Journée optimale",
                    detail: "Bilan énergétique, sommeil et récupération sont tous au vert — continue sur cette lancée.",
                    priority: 8
                ))
            }
        }

        return list.sorted { $0.priority < $1.priority }.prefix(3).map { $0 }
    }

    var body: some View {
        let items = suggestions
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("SUGGESTIONS")
                    .font(.appCaption.weight(.black))
                    .tracking(2)
                    .foregroundColor(.gray)
                    .padding(.horizontal, 16)

                VStack(spacing: 8) {
                    ForEach(items) { s in
                        suggestionRow(s)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func suggestionRow(_ s: Suggestion) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: s.icon)
                .font(.appBody)
                .foregroundColor(s.color)
                .frame(width: 32, height: 32)
                .background(s.color.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(s.title)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.appTextPrimary)
                Text(s.detail)
                    .font(.appCaption)
                    .foregroundColor(.gray)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCard)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(s.color.opacity(0.2), lineWidth: 1)
        )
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
