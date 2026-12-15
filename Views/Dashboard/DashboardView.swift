
import SwiftUI
import Combine

// Accent du jour (Color.sessionTypeColor) — intensités de rayonnement sur le chrome.
// Réversibles : réduire d'un cran si trop présent sur device.
enum DashboardAccentRadiance {
    // Point 1 — Bande/halo en haut, sous la StatusBar iOS
    static let topBandPeak:   Double  = 0.22
    static let topBandHeight: CGFloat = 120

}

struct DashboardView: View {
    @StateObject private var vm = DashboardViewModel()
    @State private var showReadinessIndicator = false
    @State private var showPlanSeance = false
    private var appTheme = AppTheme.shared
    @ObservedObject var api = APIService.shared
    @ObservedObject private var loadingState = APILoadingState.shared
    @ObservedObject private var alertService = AlertService.shared
    @State private var showMoodSheet = false
    @State private var lastRefresh: Date = .distantPast
    @State private var actionErrorMessage: String? = nil
    @State private var showNutritionAddSheet = false
    @State private var showQuickTrigger = false
    @State private var showQuickBattle = false
    @Environment(\.accessibilityReduceMotion) private var reduceWarRoomMotion
    @State private var warRoomToastMessage: String? = nil
    @State private var educationalCapsules: [EducationalCapsule] = []
    @State private var educationalLoadedDate: String? = nil
    @State private var lessonOfDay: LessonOfDayStore.DailyPick? = nil
    @State private var lessonSheetCapsule: EducationalCapsule? = nil
    @State private var lessonBypassAttemptedDate: String? = nil
    @State private var lessonRefreshFailed: Bool = false
    // Mode Jour de Paie — sheet pré-remplie + célébration après log.
    @State private var budgetPrefill: PlannedTransfer? = nil
    /// Montants du jour de paie masqués par défaut (comme la tuile Finances), remasqués hors premier plan.
    @State private var paydayRevealed = false
    @State private var pendingBudgetCelebration: BudgetCelebrationData? = nil
    @State private var budgetCelebrationData: BudgetCelebrationData? = nil
    @Environment(\.scenePhase) private var scenePhase
    var onOpenSession: (() -> Void)? = nil
    var onOpenHealth: (() -> Void)? = nil

    private var todayStr: String {
        DateFormatter.isoDate.string(from: Date())
    }
    /// `carriedByWindow` : la carte qui suit porte ce titre dans sa barre de fenêtre (Lecteur) → en-tête effacé.
    @ViewBuilder private func dashboardHeading(_ title: String, carriedByWindow: Bool = false) -> some View {
        if !(carriedByWindow && AppTheme.shared.identity.hasWindowBar) {
            DashboardHeading(title: title).padding(.top, 12)
        }
    }

    /// Build 13 : entrées de l'ordre de page (hors view builder : type-checker).
    private func dashboardSections(_ dash: DashboardData, now: Date = DisplayClock.now) -> (sections: [DashboardSection], isEve: Bool) {
        let hour = Calendar.current.component(.hour, from: now)
        let plan = api.dashboardPlan
        let amPlanned = plan.map { $0.morning(on: now) != "Repos" } ?? false
        let pmPlanned = plan?.evening(on: now) != nil
        let sections = DashboardLayout.sections(hour: hour, amPlanned: amPlanned, amDone: dash.alreadyLoggedToday,
                                                pmPlanned: pmPlanned, pmDone: dash.secondSessionCompleted)
        let isEve = DashboardLayout.moment(hour: hour, amPlanned: amPlanned, amDone: dash.alreadyLoggedToday) == .eve
        return (sections, isEve)
    }

    private var isMorningMoodPrompt: Bool {
        let hour = Calendar.current.component(.hour, from: DisplayClock.now)
        return hour >= 6 && hour < 14 && vm.moodDue?.isDue == true
    }

    func dashboardContent(_ dash: DashboardData) -> some View {
        let layout = dashboardSections(dash)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(layout.sections.enumerated()), id: \.offset) { _, section in
                dashboardSection(section, dash: dash, isEve: layout.isEve)
            }
        }
        .id(appTheme.selectedTheme)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }


    @ViewBuilder
    private func dashboardSection(_ section: DashboardSection, dash: DashboardData, isEve: Bool) -> some View {
        switch section {
        case .alert:
            // Alerte critique (build 7) : sous le hero, sauf après la séance du jour (récap d'abord).
            if let signal = vm.criticalSignal(dash: dash) {
                CriticalAlertCard(signal: signal) { handleAlertAction(signal: signal, dash: dash) }
            }
        case .today:      todaySection(dash, isEve: isEve)
        case .coach:      coachSection(dash)
        case .moodPrompt: moodPromptSection
        case .grid:       gridSection(dash)
        case .actions:    actionsSection
        case .extras:     extrasSection
        case .budget:     budgetSection
        case .sleep:      EveningSleepCard()
        case .tomorrow:   TomorrowPreviewStrip(dash: dash, plan: api.dashboardPlan)
        }
    }

    @ViewBuilder
    private func todaySection(_ dash: DashboardData, isEve: Bool) -> some View {
            dashboardHeading("MAINTENANT", carriedByWindow: api.dashboardPlan != nil)

            // 4 — Séance du jour
            if let plan = api.dashboardPlan {
                TodayCardView(
                    dash: dash,
                    plan: plan,
                    plannedDate: DateFormatter.isoDate.date(from: dash.todayDate) ?? DisplayClock.now,
                    showGreatDayBadge: Self.showsGreatDayBadge(recommendation: vm.morningBrief?.recommendation,
                                                               fatigueLevel: vm.deload?.fatigueLevel,
                                                               sessionLoggedToday: dash.sessions[todayStr] != nil),
                    onOpenSession: onOpenSession,
                    readiness: vm.readinessData,
                    effortCap: DashboardVerdictArbiter.cap(signal: vm.criticalSignal(dash: dash)),
                    showsTomorrowPreview: !isEve
                )

                .padding(.vertical, 8)
            }

            // Ma journée — sous la séance du jour, jours à double séance uniquement.
            if let candidate = vm.dayComposerCandidate,
               candidate.preview.activeProgramID == api.dashboardPlan?.programme.active_program_id {
                DayComposerTodayEntry(candidate: candidate)
            }

    }

    @ViewBuilder
    private func gridSection(_ dash: DashboardData) -> some View {
            dashboardHeading("MA JOURNÉE", carriedByWindow: true)
            // 2 — Grille domaines (Entraînement · Nutrition · Récupération · Finances)
            DashboardDomainGrid(
                dash: dash,
                hrv: heroNormal("hrv"),
                streak: vm.hasCurrentDayContext ? vm.streakData : nil,
                budgetStatus: vm.budgetStatus,
                onOpenSession: onOpenSession,
                onOpenHealth:  onOpenHealth,
                onOpenNutrition: { showNutritionAddSheet = true }
            )

    }

    @ViewBuilder
    private var actionsSection: some View {
            // 10 — Actions du jour
            DayActionsRow(
                moodDone: vm.moodDue?.isDue == false,
                hideMoodChip: isMorningMoodPrompt,
                onMoodTap: { showMoodSheet = true }
            )
            .padding(.top, 14)

    }

    @ViewBuilder
    private var extrasSection: some View {
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    // 11 — War Room strip
                    if vm.warRoomEnabled {
                        WarRoomStripView(
                            hasResult:      vm.warRoomHasResult,
                            hasTemptation:  vm.warRoomHasTemptation,
                            onResultTap: {
                                if vm.warRoomHasResult {
                                    warRoomToastMessage = "Résultat déjà loggué aujourd'hui"
                                } else {
                                    showQuickBattle = true
                                }
                            },
                            onTemptationTap: {
                                if vm.warRoomHasTemptation {
                                    warRoomToastMessage = "Tentation déjà loggée aujourd'hui"
                                } else {
                                    showQuickTrigger = true
                                }
                            }
                        )
                        .frame(maxWidth: .infinity)

                    }

                    // 9 — Leçon du jour (registre calme). Résolution canonique
                    // via LessonOfDayStore.presentation : garantit qu'aucun combo
                    // ne produit de carte invisible (hors pool live vide).
                    switch LessonOfDayStore.presentation(pick: lessonOfDay, refreshFailedToday: lessonRefreshFailedToday) {
                    case .present(let lesson):
                        LessonOfDayCard(
                            capsule: lesson.capsule,
                            isRevision: lesson.isRevision,
                            refreshFailed: false,
                            onTap: { lessonSheetCapsule = lesson.capsule },
                            onRetry: { }
                        )
                        .frame(maxWidth: .infinity)
                    case .refreshFailed:
                        LessonOfDayCard(
                            capsule: nil,
                            isRevision: false,
                            refreshFailed: true,
                            onTap: { },
                            onRetry: {
                                lessonBypassAttemptedDate = nil
                                lessonRefreshFailed = false
                                educationalLoadedDate = nil
                                Task { await loadEducationalIfNeeded() }
                            }
                        )
                        .frame(maxWidth: .infinity)
                    case .absent:
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 6) {
                                Image(systemName: "book.closed")
                                    .font(.appLabel)
                                    .foregroundColor(Color.appTextMuted)
                                if !AppTheme.shared.identity.hasWindowBar {
                                    Text("LEÇON DU JOUR")
                                        .font(.appMicro.weight(.black))
                                        .foregroundColor(Color.appTextMuted)
                                        .tracking(1.4)
                                }
                            }
                            Text("Aucune capsule pour l'instant.")
                                .font(.appLabel)
                                .foregroundColor(Color.appTextSecondary)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                        .glassCard(windowTitle: "Leçon du jour")
                        .opacity(0.6)
                    }
                }

                HStack(alignment: .top, spacing: 10) {
                    // 11 — Cardio du jour. Colonne seulement s'il y a une carte ou une erreur à
                    // montrer (build 5) : sinon la Pensée du jour restait seule à droite d'un trou.
                    if Self.showsCardioColumn(hasCardio: vm.cardioToday != nil, hasError: vm.cardioState.hasError) {
                        VStack(spacing: 4) {
                            SectionErrorView(state: vm.cardioState) { await vm.loadAll() }
                            if let cardio = vm.cardioToday {
                                DashboardCardioCard(entry: cardio)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // 13 — Pensée du jour (fermeture calme du scroll)
                    QuoteCard()
                        .frame(maxWidth: .infinity)

                }
            }
            .padding(.top, 8)

    }

    @ViewBuilder
    private func coachSection(_ dash: DashboardData) -> some View {
            // Section renommée (build 7) : elle ne contient pas de tendances.
            dashboardHeading("À SURVEILLER", carriedByWindow: vm.morningBrief != nil || alertService.dashboardAlert != nil)
            // SYSTÈME — bannière offline/network unifiée (série C.4).
            // Remplace partialLoadWarning. Les erreurs server/decoding
            // apparaissent via SectionErrorView au-dessus de chaque carte.
            ErrorBannerView.fromAggregator(vm.topFailureAggregator)

            // 7 — Coach + alerte proactive (priorité : alerte > coach)
            if vm.morningBrief != nil || alertService.dashboardAlert != nil {
                CoachInsightCard(
                    brief: vm.morningBrief,
                    sessionCompletedToday: dash.alreadyLoggedToday,
                    alert: alertService.dashboardAlert,
                    onDismissAlert: {
                        withAnimation(.easeOut(duration: 0.25)) {
                            if let a = alertService.dashboardAlert { alertService.dismiss(a) }
                        }
                    }
                )

            } else if vm.morningBriefFailed {
                HStack(spacing: 8) {
                    Image(systemName: "brain.head.profile")
                        .font(.appCaption)
                        .foregroundColor(Color.appTextMuted)
                    Text("Coaching non disponible")
                        .font(.appCaption)
                        .foregroundColor(Color.appTextMuted)
                    Spacer()
                    Button {
                        Task { await vm.refreshMorningBrief() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.appCaption)
                            .foregroundColor(Color.appTextMuted)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 4)

            }

    }

    @ViewBuilder
    private var moodPromptSection: some View {
            if isMorningMoodPrompt {
                MorningMoodPromptCard(action: { showMoodSheet = true })

            }
    }

    @ViewBuilder
    private var budgetSection: some View {
            // 12 — Budget & finances
            SectionErrorView(state: vm.budgetState) { await vm.loadAll() }
            if let bs = vm.budgetStatus {
                if bs.isPaydayToday == true {
                    VStack(alignment: .leading, spacing: 6) {
                        BudgetCard(status: bs, onTransferTap: { pt in
                            budgetPrefill = pt
                        })
                        .redacted(reason: paydayRevealed ? [] : .placeholder)
                        .allowsHitTesting(paydayRevealed)
                        .overlay(alignment: .topTrailing) {
                            Button { paydayRevealed.toggle() } label: {
                                Image(systemName: paydayRevealed ? "eye.slash" : "eye")
                                    .font(.appLabel.weight(.semibold))
                                    .foregroundColor(.appTextSecondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(paydayRevealed ? "Masquer les montants" : "Afficher les montants")
                        }
                        NavigationLink { BudgetView() } label: {
                            HStack {
                                Spacer()
                                Text("Voir tout →")
                                    .font(.appCaption)
                                    .foregroundStyle(Color.appTextSecondary)
                            }
                        }
                        .padding(.horizontal, 4)
                    }

                }
            }

    }

    // Carte Bonsoir (lot 5f C5) : entrées sorties du view builder (type-check).
    private var heroToday: HealthToday? { vm.hasCurrentDayContext ? vm.healthToday : nil }
    private func heroNormal(_ key: String) -> HealthNormalItem? {
        heroToday?.normals.value?.items.first { $0.key == key }
    }
    /// La plus ancienne des deux sources servies faute de réseau d'un autre jour.
    private var heroOfflineLabel: String? {
        guard vm.hasCurrentDayContext,
              let day = [vm.healthTodayOtherDay, vm.morningBriefOtherDay].compactMap({ $0 }).min() else { return nil }
        return OfflineDayLabel.text(savedAt: day)
    }

    var appearanceBanner: some View {
            // 6 — Hero State (salutation, ring readiness, HRV, sommeil, streak hebdo, synthèse).
            // Lot 6i : anneau → écran Indicateur readiness ; « Fais ton check-in » sans score ;
            // reste du hero → onglet Santé (tap + action VoiceOver).
            DashboardHeroState(
                recovery:     heroToday?.recovery.value,
                hrv:          heroNormal("hrv"),
                sleep:        heroNormal("sleep_hours"),
                message:      vm.hasCurrentDayContext ? vm.morningBrief?.message : nil,
                offlineLabel: heroOfflineLabel,
                weeklyStreak: vm.hasCurrentDayContext ? (vm.streakData?.weeklyStreakCurrent ?? 0) : 0,
                userName:     api.dashboard?.profile.name,
                onRingTap:    { showReadinessIndicator = true },
                onCheckIn:    { AppState.shared.enqueueLaunchPrompt(.morningReveal) }
            )
            .contentShape(Rectangle())
            .onTapGesture { onOpenHealth?() }
            .accessibilityAction(named: "Ouvrir l'onglet Santé") { onOpenHealth?() }
            .padding(.top, 8)

    }

    var pageContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                DashboardBrandingBar(
                    profile: api.dashboard?.profile,
                    dash: api.dashboard,
                    plannedSession: api.dashboardPlan?.morning(on: DisplayClock.now) ?? "Planning indisponible"
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            appearanceBanner
            .padding(.horizontal, 16)
            if loadingState.isLoading && api.dashboard == nil && api.dashboardPlan == nil {
                VStack(spacing: 0) {
                    DashboardSkeletonView()
                    // D-B2: show retry button alongside slow-load message
                    if loadingState.isSlow {
                        VStack(spacing: 10) {
                            Text("Connexion lente. Attends ou relance.")
                            .font(.appLabel).fontWeight(.regular)
                            .foregroundColor(Color.appTextSecondary)
                            PrimaryButton(title: "Relancer", size: .small) {
                                APILoadingState.shared.isLoading = false
                                Task { await vm.loadAll() }
                            }
                        }
                        .padding(.top, 8)
                    }
                }
            } else if let dash = api.dashboard, dash.todayDate == todayStr {
                dashboardContent(dash)
            } else if let plan = api.dashboardPlan {
                VStack(alignment: .leading, spacing: 12) {
                    Text("MAINTENANT").font(.appHeadline)
                    Text(plan.morning(on: DisplayClock.now)).themeTitle(size: 22).font(.appTitle)
                    if let evening = plan.evening(on: DisplayClock.now) {
                        Text("Soir · \(evening)").font(.appBody)
                    }
                    Text(api.dashboardPlanIsCurrent(on: DisplayClock.now)
                    ? (loadingState.isLoading || loadingState.isRefreshing ? "Planning vérifié. Chargement du suivi…" : "Planning vérifié. Suivi indisponible.")
                    : "Planning enregistré · vérification nécessaire")
                    .font(.appCaption).foregroundColor(.appTextSecondary)
                    if plan.morning(on: DisplayClock.now) != "Repos" {
                        // Bouton principal du thème ; sans onOpenSession (Mac) : navigation locale.
                        PrimaryButton(title: "Ouvrir ma séance", icon: "play.fill", size: .medium,
                                      isDisabled: !api.dashboardPlanIsCurrent(on: DisplayClock.now)) {
                            if let onOpenSession { onOpenSession() } else { showPlanSeance = true }
                        }
                        .navigationDestination(isPresented: $showPlanSeance) { SeanceView() }
                    }
                    Button("Réessayer") { Task { await vm.loadAll() } }
                    .frame(minHeight: 44)
                }
                .foregroundColor(.appTextPrimary).padding()
            } else if let err = loadingState.error {
                VStack(spacing: 16) {
                    // Incohérence de planning ≠ panne réseau : état explicite + accès au Programme.
                    Image(systemName: loadingState.contextIssue != nil ? "calendar.badge.exclamationmark" : "wifi.exclamationmark")
                    .font(.system(size: 48)).foregroundColor(Color.appTextSecondary)
                    Text(Self.fullPageTitle(loadingState.contextIssue))
                        .foregroundColor(.appOnBackground).fontWeight(.semibold)
                    Text(err).font(.caption).foregroundColor(Color.appTextSecondary).multilineTextAlignment(.center)
                    if loadingState.contextIssue != nil {
                        PrimaryButton(title: "Ouvrir Programme", icon: "list.bullet.clipboard", size: .medium) {
                            AppState.shared.pendingDeepLink = "programme"
                        }
                    }
                    PrimaryButton(title: "Réessayer", size: .small) {
                        Task { await api.fetchDashboard() }
                    }
                }
                .padding()
            }

        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AmbientBackground(color: dailyAccent)
                    .id(appTheme.selectedTheme)

                // Point 1 — Bande/halo accent en haut, ancre le type de jour dès l'ouverture.
                // Réversible via DashboardAccentRadiance.topBandPeak.
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [dailyAccent.opacity(DashboardAccentRadiance.topBandPeak), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: DashboardAccentRadiance.topBandHeight)
                    .ignoresSafeArea(edges: .top)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)

                ScrollView(showsIndicators: false) {
                    pageContent
                }
                // Lot 6i : l'anneau ouvre l'écran Indicateur « readiness » (remplace la fiche Readiness Score).
                .navigationDestination(isPresented: $showReadinessIndicator) {
                    HealthIndicatorView(route: HealthIndicatorRoute(key: "readiness", name: "Récupération"))
                }
                .refreshable {
                    await vm.refreshFromUser()
                    guard !Task.isCancelled else { return }
                    await loadEducationalIfNeeded()
                    lastRefresh = Date()
                    checkAndShowMorningReveal()
                }

            }
            .navigationBarHidden(true)
        }
        .task {
            await vm.loadIfNeeded()
            await loadEducationalIfNeeded()
            lastRefresh = Date()
            checkAndShowMorningReveal()
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active { paydayRevealed = false }
            if scenePhase == .active {
                BehaviorTracker.shared.record(.appOpen)
                if !loadingState.isLoading, api.dashboard?.todayDate != todayStr || Date().timeIntervalSince(lastRefresh) > 300 {
                    Task { await vm.loadAll(); lastRefresh = Date(); checkAndShowMorningReveal() }
                }
            }
        }
        // Ma journée : rechargé à chaque plan publié (fetch, changement de planning, nouveau jour).
        // receive(on:) : @Published émet en willSet ; on relit le plan une fois affecté.
        .onReceive(api.$dashboardPlan.receive(on: DispatchQueue.main)) { _ in
            vm.refreshDayComposerCandidate(plan: api.dashboardPlan, planIsCurrent: api.dashboardPlanIsCurrent(on: DisplayClock.now))
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeProgrammePlanningDidChange)) { _ in
            vm.invalidateDayComposerCandidate()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            vm.refreshDayComposerCandidate(plan: api.dashboardPlan, planIsCurrent: api.dashboardPlanIsCurrent(on: DisplayClock.now))
        }
        .onChange(of: api.dashboardPlan?.programme.active_program_id) { old, new in
            if old != nil, new == nil {
                Task { await vm.loadAll() }
            }
        }
        .sheet(isPresented: $showMoodSheet, onDismiss: {
            Task { await vm.refreshMoodDue() }
        }) {
            MoodLogSheet()
        }
        .sheet(isPresented: $showQuickTrigger, onDismiss: {
            Task { await vm.refreshWarRoomTodayStatus() }
        }) {
            QuickWarRoomTriggerSheet()
        }
        .sheet(isPresented: $showQuickBattle, onDismiss: {
            Task { await vm.refreshWarRoomTodayStatus() }
        }) {
            QuickBattleSheet { feedback in
                if let feedback { warRoomToastMessage = feedback }
            }
        }
        .overlay(alignment: .top) {
            if let msg = warRoomToastMessage {
                Text(msg)
                    .font(.appCaption).fontWeight(.medium)
                    .foregroundColor(.appOnSurface)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Color.appCard.opacity(0.96))
                    .overlay(RoundedRectangle(cornerRadius: .appPillRadius).stroke(Color.appSeparator, lineWidth: 0.5))
                    .cornerRadius(.appPillRadius)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    .padding(.top, 12)
                    .transition(reduceWarRoomMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .onAppear {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                            withAnimation(reduceWarRoomMotion ? nil : .easeOut(duration: 0.3)) { warRoomToastMessage = nil }
                        }
                    }
                    .animation(reduceWarRoomMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: warRoomToastMessage)
            }
        }
        .alert("Erreur", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { actionErrorMessage = nil }
        } message: {
            Text(actionErrorMessage ?? "")
        }
        .sheet(isPresented: $showNutritionAddSheet) {
            AddNutritionSheet {
                Task { await vm.reloadAfterMutation() }
            }
        }
        .sheet(item: $lessonSheetCapsule) { capsule in
            EducationalCapsuleDetailSheet(capsule: capsule) {
                lessonSheetCapsule = nil
            }
        }
        // Mode Jour de Paie : tap sur un transfert planifié → sheet pré-remplie
        // → sur log, calcul du delta et présentation de la célébration en fullScreenCover
        // (différé 0.3s pour éviter le conflit sheet→cover — même piège qu'en 3B).
        .sheet(item: $budgetPrefill, onDismiss: {
            if let data = pendingBudgetCelebration {
                pendingBudgetCelebration = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    budgetCelebrationData = data
                }
            }
        }) { pt in
            if let bs = vm.budgetStatus {
                BudgetLogSheet(
                    envelopes:  bs.envelopes,
                    debts:      bs.debts,
                    activeDebt: bs.activeDebt,
                    prefill:    pt,
                    onSaved:    { entry, total in
                        let old = vm.budgetStatus
                        do {
                            vm.budgetStatus = try await APIService.shared.fetchBudgetStatus()
                        } catch {
                            // logBudget a réussi côté serveur ; le refetch a échoué.
                            // L'user doit savoir que l'écran affiche du stale, pas
                            // croire que son log n'a rien fait (chip "à faire" trompeur).
                            actionErrorMessage = "Log enregistré, actualisation du budget impossible — tire pour rafraîchir."
                        }
                        if let data = BudgetCelebrationData.build(
                            entry: entry, old: old, new: vm.budgetStatus, totalCents: total
                        ) {
                            pendingBudgetCelebration = data
                        }
                    }
                )
            }
        }
        .fullScreenCover(item: $budgetCelebrationData) { data in
            BudgetCelebrationView(data: data) { budgetCelebrationData = nil }
        }
    }

    static func showsCardioColumn(hasCardio: Bool, hasError: Bool) -> Bool { hasCardio || hasError }

    /// Titre de l'erreur pleine page : un état de programme n'est jamais « Connexion impossible ».
    static func fullPageTitle(_ issue: DashboardContextError?) -> String {
        switch issue {
        case .planningMismatch?: return "Planning à mettre à jour"
        case .noActiveProgram?:  return "Aucun programme actif"
        default:                 return "Connexion impossible"
        }
    }

    /// « Parfait » : recommandation `go` réelle ET deload réellement chargé à 0.
    /// Un deload pas encore chargé ne compte plus comme « aucune fatigue » (build 2a).
    static func showsGreatDayBadge(recommendation: String?, fatigueLevel: Int?, sessionLoggedToday: Bool) -> Bool {
        recommendation == "go" && fatigueLevel == 0 && sessionLoggedToday
    }

    private func checkAndShowMorningReveal() {
        // Check-in matinal indépendant du brief : enqueue dès que la date du jour
        // n'a pas été consommée. La vue fetch le brief elle-même après le check-in.
        let hour = (Int(Date().timeIntervalSince1970) + TimeZone.current.secondsFromGMT()) / 3600 % 24
        guard hour < 14,
              UserDefaults.standard.string(forKey: "morningRevealDate") != todayStr else { return }
        AppState.shared.enqueueLaunchPrompt(.morningReveal)
    }

    private var dailyAccent: Color {
        Color.sessionTypeColor(api.dashboardPlan?.morning(on: DisplayClock.now) ?? "")
    }

    private func handleAlertAction(signal: CriticalSignal, dash: DashboardData) {
        switch signal.destination {
        case .recovery, .hrv:
            AppState.shared.pendingDeepLink = "recovery"
        case .workout:
            onOpenSession?()
        case .deload:
            guard let report = vm.deload else { return }
            Task { await applyDeload(report: report) }
        }
    }

    private func applyDeload(report: DeloadReport) async -> Bool {
        do {
            try await api.applyDeload(poidsDeload: report.poidsDeload)
        } catch {
            actionErrorMessage = "Erreur lors du déload — réessaie."
            return false
        }
        await api.fetchDashboard()
        vm.deload = nil
        return true
    }

    private func loadEducationalIfNeeded() async {
        if educationalLoadedDate != todayStr {
            do {
                educationalCapsules = try await api.fetchEducationalContent()
                educationalLoadedDate = todayStr
            } catch {
                // Échec du premier chargement : surface comme "vérification impossible"
                // + Réessayer, jamais une carte vide. Marque le jour pour que le
                // Retry puisse réinitialiser proprement.
                lessonBypassAttemptedDate = todayStr
                lessonRefreshFailed = true
                return
            }
        }
        resolveLessonOfDay()
        // Vérification quotidienne du pool live : détecte les nouvelles capsules
        // (qui supplantent une révision) et confirme l'épuisement avant de laisser
        // la carte en révision. Une seule tentative par session (@State reset au
        // cold-start → nouvelle vérification au relaunch du lendemain).
        if !educationalCapsules.isEmpty && lessonBypassAttemptedDate != todayStr {
            await refreshEducationalLive()
        }
    }

    /// Bypass cache : rafraîchit le pool depuis la DB, purge les IDs zombie,
    /// et si la capsule du jour est en révision ET que des capsules neuves
    /// existent → elle est supplantée par une nouveauté.
    /// Erreur : pas de fallback silencieux — `lessonRefreshFailed = true`
    /// bascule l'UI sur l'état "vérification impossible" + Réessayer.
    private func refreshEducationalLive() async {
        lessonBypassAttemptedDate = todayStr
        do {
            let live = try await api.fetchEducationalContent(bypassCache: true)
            LessonOfDayStore.reconcileSeen(against: Set(live.map(\.id)))
            educationalCapsules = live
            lessonRefreshFailed = false
            if let fresh = LessonOfDayStore.supersedeRevisionIfPossible(from: live, todayStr: todayStr) {
                lessonOfDay = fresh
            } else {
                resolveLessonOfDay()
            }
        } catch {
            lessonRefreshFailed = true
        }
    }

    private func resolveLessonOfDay() {
        lessonOfDay = LessonOfDayStore.todayPick(from: educationalCapsules, todayStr: todayStr)
    }

    private var lessonRefreshFailedToday: Bool {
        lessonRefreshFailed && lessonBypassAttemptedDate == todayStr
    }
}

#Preview {
    DashboardView()
}

/// Libellé de section du Dashboard (« MAINTENANT », « MA JOURNÉE », « EXERCICES PRÉVUS ») : police du corps
/// du thème, gras, interlettrage 1,5, texte secondaire du thème.
struct DashboardHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.appCaption.weight(.bold))
            .tracking(1.5)
            .foregroundStyle(Color.appTextSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}
