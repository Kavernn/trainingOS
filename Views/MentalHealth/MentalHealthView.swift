import SwiftUI
import Charts

// MARK: - Entry point

struct MentalAmeView: View {
    @State private var moodDueState     = Loadable<MoodDueStatus>()
    @State private var summaryState     = Loadable<MentalHealthSummary>()
    @State private var emotionsState    = Loadable<[MoodEmotion]>()
    @State private var moodHistoryState = Loadable<PagedResponse<MoodEntry>>()
    @State private var lssState         = Loadable<LifeStressScore>()
    // Rappel PSS dû (déplacé de l'écran Santé, lot 5e) : même condition check_due.
    @State private var pssDueState      = Loadable<PSSDueStatus>()
    @State private var showMoodSheet    = false
    @AppStorage("mh_disclaimer_dismissed") private var disclaimerDismissed = false

    // Accessors : préservent les signatures des sous-vues (SignalDuJourHeader,
    // MesuresContent, PSSCard, LSSCard). lssFailed / moodHistoryFailed / initialLoaded
    // dérivent maintenant du Loadable (plus de @State flags redondants).
    private var moodDue: MoodDueStatus?            { moodDueState.value }
    private var summary: MentalHealthSummary?      { summaryState.value }
    private var cachedEmotions: [MoodEmotion]      { emotionsState.value ?? [] }
    private var recentMoods: [MoodEntry]           { moodHistoryState.value?.items ?? [] }
    private var lss: LifeStressScore?              { lssState.value }
    private var lssFailed: Bool                    { lssState.hasError }
    private var moodHistoryFailed: Bool            { moodHistoryState.hasError }
    private var initialLoaded: Bool {
        // Un Loadable "fini d'initialiser" = soit il a une value (seed OU fresh),
        // soit il a une erreur. Tant qu'il est en cold-load (isLoading && !value),
        // on considère l'écran pas encore prêt.
        allStates.allSatisfy { !($0.isLoading && !$0.hasValue) }
    }

    private var allStates: [any LoadableStateView] {
        [moodDueState, summaryState, emotionsState, moodHistoryState, lssState, pssDueState]
    }
    private var topFailureAggregator: LoadableAggregator {
        LoadableAggregator(groups: [
            LoadableRetryGroup(states: allStates, retry: { await loadData() })
        ])
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                AmbientBackground(color: .teal)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    ErrorBannerView.fromAggregator(topFailureAggregator)
                        .padding(.horizontal)
                        .padding(.top, 8)

                    if let pss = pssDueState.value, pss.isDue, let msg = pss.message {
                        PSSDueBanner(message: msg)
                            .padding(.horizontal)
                            .padding(.top, 8)
                    }

                    SignalDuJourHeader(
                        lss: lss,
                        recentMoods: recentMoods,
                        initialLoaded: initialLoaded,
                        lssFailed: lssFailed,
                        moodHistoryFailed: moodHistoryFailed
                    )
                        .padding(.horizontal)
                        .padding(.top, 8)
                        .padding(.bottom, 12)

                    MesuresContent(
                        summary: summary,
                        recentMoods: recentMoods,
                        moodDue: moodDue,
                        cachedEmotions: cachedEmotions,
                        lss: lss,
                        initialLoaded: initialLoaded,
                        lssFailed: lssFailed,
                        moodHistoryFailed: moodHistoryFailed,
                        disclaimerDismissed: $disclaimerDismissed,
                        showMoodSheet: $showMoodSheet
                    )
                }
            }
            .themeNavigationTitle("Mental & Âme")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showMoodSheet,
                   onDismiss: { Task { await loadData() } }) {
                MoodLogSheet(emotions: cachedEmotions)
            }
            .task { await loadData() }
        }
    }

    private func loadData() async {
        let api = APIService.shared
        let dSeed = api.cachedSeed(for: APIService.moodCheckDueCacheKey, as: MoodDueStatus.self)
        let sSeed = api.cachedSeed(for: APIService.mentalHealthSummaryCacheKey(days: 7), as: MentalHealthSummary.self)
        let eSeed = api.cachedSeed(for: APIService.moodEmotionsCacheKey, as: [MoodEmotion].self)
        let mSeed = api.cachedSeed(for: APIService.moodHistoryCacheKey(offset: 0), as: PagedResponse<MoodEntry>.self)
        let lSeed = api.cachedSeed(for: APIService.lifeStressScoreCacheKey(), as: LifeStressScore.self)
        let pSeed = api.cachedSeed(for: APIService.pssCheckDueCacheKey(type: "full"), as: PSSDueStatus.self)

        async let dLoad: Void = moodDueState.load(seed: dSeed.0, savedAt: dSeed.1) {
            try await api.checkMoodDue(forceRefresh: true)
        }
        async let sLoad: Void = summaryState.load(seed: sSeed.0, savedAt: sSeed.1) {
            try await api.fetchMentalHealthSummary(days: 7, forceRefresh: true)
        }
        async let eLoad: Void = emotionsState.load(seed: eSeed.0, savedAt: eSeed.1) {
            try await api.fetchMoodEmotions(forceRefresh: true)
        }
        async let mLoad: Void = moodHistoryState.load(seed: mSeed.0, savedAt: mSeed.1) {
            try await api.fetchMoodHistory(days: 14, limit: 7, forceRefresh: true)
        }
        async let lLoad: Void = lssState.load(seed: lSeed.0, savedAt: lSeed.1) {
            try await api.fetchLifeStressScore(forceRefresh: true)
        }
        async let pLoad: Void = pssDueState.load(seed: pSeed.0, savedAt: pSeed.1) {
            try await api.checkPSSDue(type: "full", forceRefresh: true)
        }
        _ = await dLoad
        _ = await sLoad
        _ = await eLoad
        _ = await mLoad
        _ = await lLoad
        _ = await pLoad
    }
}

/// Bandeau « questionnaire PSS dû » — texte du serveur (check_due), lien vers PSSView.
private struct PSSDueBanner: View {
    let message: String

    var body: some View {
        NavigationLink(destination: PSSView()) {
            HStack(spacing: 10) {
                Image(systemName: "brain.head.profile")
                    .font(.appLabel.weight(.regular)).foregroundColor(.statusPurple)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.appCaption.weight(.medium))
                    .foregroundColor(.appTextPrimary)
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.appCaption).foregroundColor(.appTextMuted)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .frame(minHeight: 44)
            .glassCard(color: .statusPurple, intensity: 0.07)
            .cornerRadius(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Signal du jour header

private struct SignalDuJourHeader: View {
    let lss: LifeStressScore?
    let recentMoods: [MoodEntry]
    let initialLoaded: Bool
    let lssFailed: Bool
    let moodHistoryFailed: Bool

    private var todayMood: MoodEntry? {
        let today = String(Date().ISO8601Format().prefix(10))
        return recentMoods.first { $0.date.hasPrefix(today) }
    }

    private var lssColor: Color {
        guard let s = lss?.score else { return .appTextMuted }
        return s >= 70 ? Color.appSuccess : s >= 40 ? Color.appWarning : Color.appDanger
    }

    private var lssLabel: String {
        guard let s = lss?.score else { return "—" }
        return s >= 70 ? "Équilibre" : s >= 40 ? "Vigilance" : "Stress élevé"
    }

    private var moodColor: Color {
        guard let s = todayMood?.score else { return .appTextMuted }
        return Color.moodColor(for: s)
    }

    private var lssScoreText: String {
        if !initialLoaded { return "…" }
        if lss == nil     { return "—" }
        return "\(lss!.score)"
    }

    private var lssStatusText: String {
        if !initialLoaded            { return "" }
        if lss == nil && lssFailed   { return "Indisponible" }
        return lssLabel
    }

    private var moodScoreText: String {
        if !initialLoaded { return "…" }
        return todayMood.map { "\($0.score)" } ?? "—"
    }

    private var moodStatusText: String {
        if !initialLoaded                            { return "" }
        if todayMood == nil && moodHistoryFailed     { return "Indisponible" }
        return todayMood != nil ? "Aujourd'hui" : "Non loggé"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ÉQUILIBRE DE VIE")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.appOnSurface.opacity(0.4))
                    .tracking(2)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(lssScoreText)
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .foregroundStyle(lss != nil ? lssColor : Color.appOnSurface.opacity(0.4))
                    if lss != nil {
                        Text("/ 100")
                            .font(.appMicro.weight(.light))
                            .foregroundStyle(Color.appOnSurface.opacity(0.4))
                    }
                }
                Text(lssStatusText)
                    .font(.appMicro.weight(.medium))
                    .foregroundStyle(lss != nil ? lssColor.opacity(0.8) : Color.appOnSurface.opacity(0.4))
                Text("Sommeil · HRV · Fatigue")
                    .font(.system(size: 8, weight: .light))
                    .foregroundStyle(Color.appOnSurface.opacity(0.25))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(Color.appSurfaceInset)
                .frame(width: 0.5)
                .padding(.vertical, 6)

            VStack(alignment: .trailing, spacing: 2) {
                Text("HUMEUR")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.appOnSurface.opacity(0.4))
                    .tracking(2)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(moodScoreText)
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .foregroundStyle(todayMood != nil ? moodColor : Color.appOnSurface.opacity(0.4))
                    if todayMood != nil {
                        Text("/ 10")
                            .font(.appMicro.weight(.light))
                            .foregroundStyle(Color.appOnSurface.opacity(0.4))
                    }
                }
                Text(moodStatusText)
                    .font(.appMicro.weight(.medium))
                    .foregroundStyle(todayMood != nil ? moodColor.opacity(0.8) : Color.appTextMuted.opacity(0.5))
                Text("Humeur subjective /10")
                    .font(.system(size: 8, weight: .light))
                    .foregroundStyle(Color.appOnSurface.opacity(0.25))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.appSurfaceInset)
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.appSurfaceInset, lineWidth: 0.5)
                }
        }
    }
}

// MARK: - Mesures content

private struct MesuresContent: View {
    let summary: MentalHealthSummary?
    let recentMoods: [MoodEntry]
    let moodDue: MoodDueStatus?
    let cachedEmotions: [MoodEmotion]
    let lss: LifeStressScore?
    let initialLoaded: Bool
    let lssFailed: Bool
    let moodHistoryFailed: Bool
    @Binding var disclaimerDismissed: Bool
    @Binding var showMoodSheet: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                if !disclaimerDismissed {
                    DisclaimerBanner(onDismiss: { disclaimerDismissed = true })
                }

                LifeStressBreakdownCard(
                    lss: lss,
                    initialLoaded: initialLoaded,
                    lssFailed: lssFailed
                )
                .appearAnimation(delay: 0.02)

                MoodQuickLogCard(
                    moodDue: moodDue,
                    recentMoods: recentMoods,
                    cachedEmotions: cachedEmotions,
                    initialLoaded: initialLoaded,
                    moodHistoryFailed: moodHistoryFailed,
                    onLog: { showMoodSheet = true }
                )
                .appearAnimation(delay: 0.03)

                EmotionsCard(
                    recentMoods: recentMoods,
                    cachedEmotions: cachedEmotions,
                    initialLoaded: initialLoaded,
                    moodHistoryFailed: moodHistoryFailed
                )
                .appearAnimation(delay: 0.04)

                if recentMoods.count >= 2 {
                    MoodSparklineCard(entries: recentMoods)
                        .appearAnimation(delay: 0.05)
                }

                PSSCard(summary: summary, initialLoaded: initialLoaded)
                    .appearAnimation(delay: 0.06)

                NavigationLink { BreathworkPracticeView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wind")
                            .font(.title2).foregroundColor(Color.forge)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Respiration")
                                .font(.headline).foregroundColor(.appTextPrimary)
                            Text("4 techniques guidées")
                                .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.6))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(.appTextMuted)
                    }
                    .padding(14)
                    .glassCard()
                    .padding(.horizontal)
                }
                .appearAnimation(delay: 0.065)

                NavigationLink { SelfCareView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "heart.fill")
                            .font(.title2).foregroundColor(Color.forge)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Self-care")
                                .font(.headline).foregroundColor(.appTextPrimary)
                            Text("Habitudes quotidiennes + streaks")
                                .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.6))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(.appTextMuted)
                    }
                    .padding(14)
                    .glassCard()
                    .padding(.horizontal)
                }
                .appearAnimation(delay: 0.068)

                NavigationLink { MeditationView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "brain.head.profile")
                            .font(.title2).foregroundColor(Color.forge)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Méditation")
                                .font(.headline).foregroundColor(.appTextPrimary)
                            Text("Minuteur + cloche d'intervalle")
                                .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.6))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(.appTextMuted)
                    }
                    .padding(14)
                    .glassCard()
                    .padding(.horizontal)
                }
                .appearAnimation(delay: 0.069)

                NavigationLink { MoodTrackerView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "face.smiling.fill")
                            .font(.title2).foregroundColor(Color.forge)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Humeur")
                                .font(.headline).foregroundColor(.appTextPrimary)
                            Text(moodSubtitle)
                                .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.6))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(.appTextMuted)
                    }
                    .padding(14)
                    .glassCard()
                    .padding(.horizontal)
                }
                .appearAnimation(delay: 0.07)

                NavigationLink { MentalHealthDashboardView() } label: {
                    HStack {
                        Label("Résumé & insights", systemImage: "chart.bar.fill")
                            .foregroundColor(.appTextPrimary)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(.appTextMuted)
                    }
                    .padding()
                    .glassCard(color: .teal, intensity: 0.08)
                    .padding(.horizontal)
                }
                .appearAnimation(delay: 0.09)

                NavigationLink { CrisisResourcesView() } label: {
                    HStack {
                        Image(systemName: "phone.fill").foregroundColor(Color.appDanger)
                        Text("Ressources en cas de crise")
                            .foregroundColor(Color.appDanger).fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundColor(.appTextMuted)
                    }
                    .padding()
                    .glassCard(color: Color.appDanger, intensity: 0.06)
                    .padding(.horizontal)
                }
                .appearAnimation(delay: 0.11)

                Spacer(minLength: contentBottomPadding)
            }
            .padding(.top, 8)
        }
    }

    private var moodSubtitle: String {
        if let avg = summary?.avgMood { return String(format: "Moy. %.1f/10", avg) }
        return moodDue?.isDue == true ? "À loguer" : "À jour"
    }
}

// MARK: - Composants Mesures

private struct DisclaimerBanner: View {
    let onDismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundColor(Color.appInfo)
            Text("Auto-suivi — consulte un professionnel de santé mentale si tu en as besoin.")
                .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.7))
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.appCaption.weight(.medium)).foregroundColor(.appTextMuted)
            }
        }
        .padding(12)
        .glassCard(color: Color.appInfo, intensity: 0.06)
        .padding(.horizontal)
    }
}

private struct MoodQuickLogCard: View {
    let moodDue: MoodDueStatus?
    let recentMoods: [MoodEntry]
    let cachedEmotions: [MoodEmotion]
    let initialLoaded: Bool
    let moodHistoryFailed: Bool
    let onLog: () -> Void

    private var todayEntry: MoodEntry? {
        let today = String(Date().ISO8601Format().prefix(10))
        return recentMoods.first { $0.date.hasPrefix(today) }
    }

    private var scoreColor: Color {
        guard let s = todayEntry?.score else { return Color.forge }
        return Color.moodColor(for: s)
    }

    private var isLoadingState: Bool { !initialLoaded }
    private var isErrorState:   Bool { initialLoaded && todayEntry == nil && moodHistoryFailed }

    var body: some View {
        Button(action: onLog) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(scoreColor.opacity(0.15)).frame(width: 48, height: 48)
                    if let entry = todayEntry {
                        Text("\(entry.score)")
                            .font(.system(size: 20, weight: .bold)).foregroundColor(scoreColor)
                    } else if isLoadingState {
                        Text("…")
                            .font(.system(size: 20, weight: .bold)).foregroundColor(Color.appOnSurface.opacity(0.4))
                    } else if isErrorState {
                        Image(systemName: "wifi.slash")
                            .font(.system(size: 20)).foregroundColor(Color.appOnSurface.opacity(0.4))
                    } else {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 22)).foregroundColor(.statusYellow)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    if let entry = todayEntry {
                        Text("Humeur loggée")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(.appTextPrimary)
                        if !entry.emotions.isEmpty {
                            Text(entry.emotions.prefix(3).joined(separator: " · "))
                                .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.6)).lineLimit(1)
                        } else {
                            Text("Appuie pour modifier")
                                .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.6))
                        }
                    } else if isLoadingState {
                        Text("Chargement…")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(Color.appOnSurface.opacity(0.6))
                        Text(" ")
                            .font(.caption)
                    } else if isErrorState {
                        Text("Indisponible")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(Color.appOnSurface.opacity(0.6))
                        Text("Réessaie plus tard")
                            .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.5))
                    } else {
                        Text(moodDue?.isDue == true ? "Note ton humeur" : "Comment tu te sens ?")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(.appTextPrimary)
                        Text("30 secondes · émotions + score")
                            .font(.caption).foregroundColor(Color.appOnSurface.opacity(0.6))
                    }
                }
                Spacer()
                Image(systemName: todayEntry == nil ? "plus.circle.fill" : "pencil.circle")
                    .font(.system(size: 22))
                    .foregroundColor(todayEntry == nil ? .statusYellow : Color.appOnSurface.opacity(0.4))
            }
            .padding(14)
            .glassCard(color: todayEntry != nil ? scoreColor : .statusYellow, intensity: 0.08)
        }
        .buttonStyle(SpringButtonStyle())
        .padding(.horizontal)
        .disabled(isLoadingState || isErrorState)
    }
}

private struct MoodSparklineCard: View {
    let entries: [MoodEntry]

    private var last7: [MoodEntry] { Array(entries.prefix(7).reversed()) }

    private func color(for score: Int) -> Color {
        Color.moodColor(for: score)
    }

    var body: some View {
        let avg = last7.isEmpty ? 5.0 : Double(last7.map(\.score).reduce(0, +)) / Double(last7.count)
        let lineColor = color(for: Int(avg.rounded()))

        VStack(alignment: .leading, spacing: 10) {
            Text("Humeur — 7 derniers jours")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color.appOnSurface.opacity(0.65))
                .padding(.horizontal, 16)

            Chart(last7) { entry in
                LineMark(x: .value("Date", entry.date), y: .value("Score", entry.score))
                    .foregroundStyle(lineColor.opacity(0.7))
                    .interpolationMethod(.catmullRom)
                PointMark(x: .value("Date", entry.date), y: .value("Score", entry.score))
                    .foregroundStyle(color(for: entry.score))
                    .symbolSize(60)
            }
            .chartYScale(domain: 1...10)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: [1, 5, 10]) { v in
                    AxisValueLabel {
                        Text("\(v.as(Int.self) ?? 0)")
                            .font(.appMicro).foregroundColor(Color.appOnSurface.opacity(0.65))
                    }
                }
            }
            .frame(height: 72)
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 12)
        .glassCard(color: .teal, intensity: 0.05)
        .padding(.horizontal)
    }
}

// MARK: - Life Stress Breakdown Card (Équilibre enrichi — composantes + coverage + reco)

private struct LifeStressBreakdownCard: View {
    let lss: LifeStressScore?
    let initialLoaded: Bool
    let lssFailed: Bool

    private struct Item: Identifiable {
        let name: String
        let value: Double
        var id: String { name }
    }

    private var items: [Item] {
        guard let c = lss?.components else { return [] }
        let raw: [(String, Double?)] = [
            ("Sommeil",                c.sleepQuality),
            ("Variabilité cardiaque",  c.hrvTrend),
            ("FC repos",               c.rhrTrend),
            ("Tension perçue",         c.subjectiveStress),
            ("Charge d'entraînement",  c.trainingFatigue),
        ]
        return raw.compactMap { name, v -> Item? in
            guard let v = v else { return nil }
            return Item(name: name, value: v)
        }
    }

    private var visible: [Item] {
        let sorted = items.sorted { $0.value < $1.value }
        switch sorted.count {
        case 0:      return []
        case 1, 2:   return sorted
        default:
            let mid = sorted.count / 2
            return [sorted.first!, sorted[mid], sorted.last!]
        }
    }

    private func componentColor(_ v: Double) -> Color {
        v >= 70 ? Color.appSuccess : v >= 40 ? Color.appWarning : Color.appDanger
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("COMPOSANTES")
                .font(.appMicro.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.4))
                .tracking(2)

            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 14)
        .padding(.horizontal)
    }

    @ViewBuilder
    private var content: some View {
        if !initialLoaded {
            Text("…")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.4))
        } else if lss == nil && lssFailed {
            Text("Indisponible")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.5))
        } else if let lss = lss {
            loadedContent(lss)
        } else {
            Text("Indisponible")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.5))
        }
    }

    @ViewBuilder
    private func loadedContent(_ lss: LifeStressScore) -> some View {
        if visible.isEmpty {
            emptyDataContent
        } else {
            componentsList
            footer(lss)
        }
    }

    private var emptyDataContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connecte ta Watch ou logge ta récup pour activer ce signal.")
                .font(.appCaption)
                .foregroundStyle(Color.appOnSurface.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            // Lot 7 : la récup se consulte et se saisit dans l'onglet Santé (RecoveryView retirée).
            Button { AppState.shared.pendingDeepLink = "recovery" } label: {
                HStack(spacing: 6) {
                    Text("Ouvrir Santé")
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(.appTextPrimary)
                    Image(systemName: "chevron.right")
                        .font(.appMicro.weight(.semibold))
                        .foregroundColor(.appTextMuted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.appInfo.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.appInfo.opacity(0.25), lineWidth: 1))
                .cornerRadius(20)
            }
            .buttonStyle(.plain)
        }
    }

    private var componentsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(visible) { item in
                componentRow(item)
            }
        }
    }

    private func componentRow(_ item: Item) -> some View {
        let color = componentColor(item.value)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.name)
                    .font(.appLabel.weight(.medium))
                    .foregroundStyle(Color.appOnSurface.opacity(0.85))
                Spacer()
                Text("\(Int(item.value))/100")
                    .font(.appLabel.weight(.medium))
                    .foregroundStyle(color)
            }
            segmentBar(value: item.value, color: color)
        }
    }

    private func segmentBar(value: Double, color: Color) -> some View {
        let filled = min(10, max(0, Int(value / 10)))
        return HStack(spacing: 2) {
            ForEach(0..<10, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i < filled ? color : Color.appTextMuted.opacity(0.18))
                    .frame(height: 6)
            }
        }
    }

    private func footer(_ lss: LifeStressScore) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(coverageBadge(lss.dataCoverage))
                .font(.appMicro)
                .foregroundStyle(Color.appTextMuted)
            Text(footerMessage(lss))
                .font(.appCaption)
                .foregroundStyle(Color.appOnSurface.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private func coverageBadge(_ coverage: Double) -> String {
        let pct = Int((coverage * 100).rounded())
        if coverage >= 0.8 { return "Basé sur \(pct) % de tes données" }
        if coverage >= 0.4 { return "Basé sur \(pct) % de tes données ⓘ" }
        return "Basé sur \(pct) % de tes données ⚠"
    }

    private func footerMessage(_ lss: LifeStressScore) -> String {
        if lss.dataCoverage < 0.4 {
            return "Ajoute des logs ou active la synchro Watch pour un signal plus complet."
        }
        if let first = lss.recommendations.first { return first }
        return "Équilibre stable, rien à ajuster."
    }
}

// MARK: - Emotions Card (Histoire 2 — refléter Aujourd'hui + Cette semaine, sans juger)

private struct EmotionsCard: View {
    let recentMoods: [MoodEntry]
    let cachedEmotions: [MoodEmotion]
    let initialLoaded: Bool
    let moodHistoryFailed: Bool

    private var todayEntry: MoodEntry? {
        let today = String(Date().ISO8601Format().prefix(10))
        return recentMoods.first { $0.date.hasPrefix(today) }
    }

    // Dédoublonne par date (recentMoods trié desc → garde la 1re entrée par jour).
    private var dailyLogs: [MoodEntry] {
        var seen = Set<String>()
        return recentMoods.filter { entry in
            seen.insert(String(entry.date.prefix(10))).inserted
        }
    }

    private var weekCounts: [(id: String, count: Int)] {
        let dict = Dictionary(grouping: dailyLogs.flatMap { $0.emotions }, by: { $0 })
                       .mapValues { $0.count }
        return dict.map { (id: $0.key, count: $0.value) }
    }

    private func valence(_ id: String) -> Int {
        cachedEmotions.first { $0.id == id }?.valence ?? 0
    }

    private func label(_ id: String) -> String {
        cachedEmotions.first { $0.id == id }?.label ?? id
    }

    private func emoji(_ id: String) -> String {
        cachedEmotions.first { $0.id == id }?.emoji ?? ""
    }

    private func chipColor(_ id: String) -> Color {
        switch valence(id) {
        case  1:  return Color.appSuccess
        case -1:  return Color.appDanger
        default:  return Color.appTextMuted
        }
    }

    private var positives: [(id: String, count: Int)] {
        weekCounts.filter { valence($0.id) > 0 }.sorted { $0.count > $1.count }
    }

    private var difficult: [(id: String, count: Int)] {
        weekCounts.filter { valence($0.id) < 0 }.sorted { $0.count > $1.count }
    }

    private var neutralCount: Int {
        weekCounts.first { valence($0.id) == 0 }?.count ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ÉMOTIONS")
                .font(.appMicro.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.4))
                .tracking(2)

            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 14)
        .padding(.horizontal)
    }

    @ViewBuilder
    private var content: some View {
        if !initialLoaded {
            Text("…")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.4))
        } else if recentMoods.isEmpty && moodHistoryFailed {
            Text("Indisponible")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.5))
        } else if recentMoods.isEmpty {
            Text("Note ton humeur pour te refléter.")
                .font(.appCaption)
                .foregroundStyle(Color.appOnSurface.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            loadedContent
        }
    }

    @ViewBuilder
    private var loadedContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let today = todayEntry, !today.emotions.isEmpty {
                todaySection(today.emotions)
            }
            weekSection
        }
    }

    private func todaySection(_ ids: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Aujourd'hui")
                .font(.appMicro.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.55))
                .tracking(1.5)
            FlowChips(ids: ids, emoji: emoji, label: label, color: chipColor)
        }
    }

    @ViewBuilder
    private var weekSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cette semaine")
                .font(.appMicro.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.55))
                .tracking(1.5)

            HStack(alignment: .top, spacing: 16) {
                emotionColumn(title: "Positives", items: positives, color: Color.appSuccess)
                emotionColumn(title: "Difficiles", items: difficult, color: Color.appDanger)
            }

            if neutralCount > 0 {
                HStack(spacing: 4) {
                    Text(emoji("neutre"))
                    Text("\(label("neutre"))")
                        .font(.appCaption)
                        .foregroundStyle(Color.appOnSurface.opacity(0.65))
                    Text("× \(neutralCount)")
                        .font(.appCaption.weight(.medium))
                        .foregroundStyle(Color.appTextMuted)
                }
                .padding(.top, 4)
            }
        }
    }

    private func emotionColumn(title: String, items: [(id: String, count: Int)], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.appCaption.weight(.semibold))
                .foregroundStyle(color.opacity(0.85))

            if items.isEmpty {
                Text("—")
                    .font(.appCaption)
                    .foregroundStyle(Color.appTextMuted)
            } else {
                ForEach(items, id: \.id) { item in
                    HStack(spacing: 4) {
                        Text(emoji(item.id))
                        Text(label(item.id))
                            .font(.appCaption)
                            .foregroundStyle(Color.appOnSurface.opacity(0.8))
                        Spacer(minLength: 4)
                        Text("× \(item.count)")
                            .font(.appCaption.weight(.medium))
                            .foregroundStyle(color)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - FlowChips (chips wrap horizontal pour émotions du jour)

private struct FlowChips: View {
    let ids: [String]
    let emoji: (String) -> String
    let label: (String) -> String
    let color: (String) -> Color

    var body: some View {
        // Wrap simple : plusieurs HStacks empilés si nécessaire, mais pour <= 5 chips on tient sur 1 ligne.
        // Pattern SwiftUI natif ; si dépassement, la ligne wrap via .fixedSize horizontal:false.
        HStack(spacing: 6) {
            ForEach(ids, id: \.self) { id in
                HStack(spacing: 4) {
                    Text(emoji(id))
                    Text(label(id))
                        .font(.appCaption.weight(.medium))
                        .foregroundStyle(color(id))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(color(id).opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(color(id).opacity(0.25), lineWidth: 1))
                .cornerRadius(14)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - PSS Card (Histoire 6 — sources de tension nommees + fraicheur honnete)

private struct PSSCard: View {
    let summary: MentalHealthSummary?
    let initialLoaded: Bool

    private func daysSince(_ dateString: String) -> Int? {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone.current
        guard let date = df.date(from: dateString) else { return nil }
        return Calendar.current.dateComponents([.day], from: date, to: Date()).day
    }

    private func maxScore(for type: String?) -> Int {
        type == "short" ? 16 : 40
    }

    private func categoryColor(_ category: String?) -> Color {
        switch category {
        case "low":      return Color.appSuccess
        case "moderate": return Color.appWarning
        case "high":     return Color.appDanger
        default:         return Color.appTextMuted
        }
    }

    private func categoryLabel(_ category: String?) -> String {
        switch category {
        case "low":      return "Stress faible"
        case "moderate": return "Stress modéré"
        case "high":     return "Stress élevé"
        default:         return "—"
        }
    }

    private func hotItemsText(_ items: [String]) -> String {
        "Sources de tension : \(items.joined(separator: " · "))."
    }

    private func freshnessText(days: Int) -> String {
        switch days {
        case 0:  return "Bilan aujourd'hui"
        case 1:  return "Bilan hier"
        default: return "Bilan il y a \(days) jours"
        }
    }

    var body: some View {
        NavigationLink { PSSView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                Text("STRESS")
                    .font(.appMicro.weight(.medium))
                    .foregroundStyle(Color.appOnSurface.opacity(0.4))
                    .tracking(2)

                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 14)
            .padding(.horizontal)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        if !initialLoaded {
            Text("…")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.4))
        } else if summary == nil {
            Text("Indisponible")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appOnSurface.opacity(0.5))
        } else if let s = summary, s.pssScore == nil {
            neverTestedContent
        } else if let s = summary, let score = s.pssScore {
            loadedContent(s, score: score)
        }
    }

    private var neverTestedContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Fais le point sur ton stress.")
                .font(.appLabel.weight(.medium))
                .foregroundStyle(Color.appTextPrimary)
            Text("3 minutes pour le bilan complet.")
                .font(.appCaption)
                .foregroundStyle(Color.appOnSurface.opacity(0.6))
        }
    }

    private func loadedContent(_ s: MentalHealthSummary, score: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Score : \(score)/\(maxScore(for: s.pssType))")
                    .font(.appLabel.weight(.semibold))
                    .foregroundStyle(Color.appTextPrimary)
                Text("·")
                    .font(.appLabel)
                    .foregroundStyle(Color.appTextMuted)
                Text(categoryLabel(s.pssCategory))
                    .font(.appLabel.weight(.medium))
                    .foregroundStyle(categoryColor(s.pssCategory))
            }

            if let date = s.pssDate, let days = daysSince(date) {
                HStack(spacing: 4) {
                    Text(freshnessText(days: days))
                        .font(.appMicro)
                        .foregroundStyle(Color.appTextMuted)
                    if s.pssIsDue {
                        Text("· à refaire")
                            .font(.appMicro.weight(.medium))
                            .foregroundStyle(Color.appWarning)
                    }
                }
            }

            if !s.pssHotItems.isEmpty {
                Text(hotItemsText(s.pssHotItems))
                    .font(.appCaption)
                    .foregroundStyle(Color.appOnSurface.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }
}
