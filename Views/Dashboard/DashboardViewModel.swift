import SwiftUI
import Combine
import OSLog

// MARK: - Build 13 : ordre de la page selon le moment (l'état prime sur l'heure)

enum DashboardSection: Equatable {
    case alert        // alerte critique (deload, readiness < 40, HRV rouge, semaine en jeu)
    case today        // séance du jour (CTA / récap, séance PM) + Ma journée
    case coach        // « À SURVEILLER » : bannière réseau + coach / alerte proactive
    case moodPrompt   // invite humeur du matin
    case grid         // « MA JOURNÉE » : grille domaines
    case actions      // actions du jour
    case extras       // War Room, Leçon, Cardio, Pensée
    case budget       // jour de paie
    case sleep        // routine du soir (EveningSleepCard)
    case tomorrow     // séance de demain (TomorrowPreviewStrip, sortie de la carte)
}

enum DashboardMoment: Equatable { case beforeSession, afterSession, evening, eve }

enum DashboardLayout {
    /// Moment : séance du matin planifiée et non faite → « avant séance » jusqu'à 20 h ;
    /// 20 h–3 h → veille ; 18 h–20 h → soir ; sinon après séance (séance faite ou repos).
    static func moment(hour: Int, amPlanned: Bool, amDone: Bool) -> DashboardMoment {
        if hour >= 20 || hour < 3 { return .eve }
        if amPlanned && !amDone { return .beforeSession }
        return hour >= 18 ? .evening : .afterSession
    }

    /// Liste ordonnée des sections sous le hero. Une séance PM n'existe que si elle est
    /// planifiée ; planifiée et non faite → en tête. Séance du jour faite sans PM à venir
    /// → récap juste sous le hero, avant l'alerte critique (après séance comme le soir).
    static func sections(hour: Int, amPlanned: Bool, amDone: Bool,
                         pmPlanned: Bool, pmDone: Bool) -> [DashboardSection] {
        let pmPending = pmPlanned && !pmDone
        let recapFirst = amDone && !pmPending
        switch moment(hour: hour, amPlanned: amPlanned, amDone: amDone) {
        case .beforeSession:
            return [.alert, .today, .coach, .moodPrompt, .grid, .actions, .extras, .budget]
        case .afterSession:
            return (recapFirst ? [.today, .alert] : [.alert, .today])
                + [.grid, .coach, .moodPrompt, .actions, .extras, .budget]
        case .evening:
            if recapFirst { return [.today, .alert, .grid, .actions, .coach, .extras, .budget] }
            return pmPending ? [.alert, .today, .grid, .actions, .coach, .extras, .budget]
                             : [.alert, .grid, .actions, .coach, .today, .extras, .budget]
        case .eve:
            return [.alert] + (pmPending ? [.today] : []) + [.sleep, .tomorrow, .grid, .actions, .coach, .extras, .budget]
        }
    }
}

// MARK: - Main-actor phase results, published as each structured child completes

final class P2State: @unchecked Sendable {
    var deload: DeloadReport? = nil
    var moodDue: MoodDueStatus? = nil
    var morningBrief: MorningBriefData? = nil
    var morningBriefOtherDay: Date? = nil
    var morningBriefFailed = false
    var todayRecovery: RecoveryEntry? = nil
    var hrvAnalysis: HRVAnalysis? = nil
    var yesterdayNutrition: NutritionDayHistory? = nil
    var todayNutritionType: String? = nil
    var dailyPattern: PatternEntry? = nil
    var ritualToday: RitualToday? = nil
    var cardioToday: CardioEntry? = nil
    var budgetStatus: BudgetStatus? = nil
    var receivedRecovery = false
    var receivedCardio = false
    var receivedPattern = false
    var receivedNutrition = false
}

final class P3State: @unchecked Sendable {
    var readinessData: ReadinessResponse? = nil
    var healthToday: HealthToday? = nil
    var healthTodayOtherDay: Date? = nil
    var streakData: StreakResponse? = nil
    var warRoomEnabled: Bool?
    var warRoomHasResult: Bool?
    var warRoomHasTemptation: Bool?
    var weeklyTonnage: Int? = nil
}

enum DashboardDayField: Sendable {
    case deload, moodDue, morningBrief, recovery, hrv, nutrition, alerts, pattern, ritual, cardio, budget
}

enum DashboardAnalyticsField: Sendable {
    case readiness, healthToday, streak, tonnage, warRoomConfig, warRoomStatus, effects
}

// MARK: - DashboardSignalEngine

struct DashboardSignalEngine {
    func criticalSignal(
        dash: DashboardData,
        deload: DeloadReport?,
        readiness: ReadinessResponse?,
        streakData: StreakResponse?
    ) -> CriticalSignal? {
        if let report = deload, report.fatigueLevel == 2 {
            return CriticalSignal(
                message: "Fatigue accumulée détectée — un deload s'impose cette semaine.",
                actionLabel: "Voir le plan deload",
                destination: .deload,
                icon: "bolt.fill"
            )
        }
        if let score = readiness?.score, score < 40 {
            return CriticalSignal(
                message: "Récupération à \(score)/100 — réduis le volume de ta séance aujourd'hui.",
                actionLabel: "Voir récupération",
                destination: .recovery,
                icon: "heart.fill"
            )
        }
        // Baseline HRV unifiée (Commit 4) : zone rouge backend = signal critique.
        // Plus de recalcul iOS — seuils + sensitivity user_profile vivent côté
        // hrv_engine.py. Futurs consommateurs à migrer (backlog commit 5) :
        // RecoveryPerformanceBanner.swift:43, RecoveryView.swift:1185.
        if let hrv = readiness?.hrvStatus,
           hrv.zone == "red",
           let today = hrv.todayRmssd, let baseline = hrv.baseline7d, baseline > 0 {
            let pct = Int(((baseline - today) / baseline) * 100)
            return CriticalSignal(
                message: "HRV \(pct) % sous ta moyenne 7 j — priorise la récupération aujourd'hui.",
                actionLabel: "Voir HRV",
                destination: .hrv,
                icon: "heart.fill"
            )
        }
        // Semaine en jeu : backend l'indique explicitement via week_at_risk.
        // Jamais vrai un jour de repos avec marge → pas de relance inutile.
        if let s = streakData, s.weekAtRisk, !dash.alreadyLoggedToday {
            let needed = max(0, s.weeklyTarget - s.currentWeek.daysActive)
            let streak = s.weeklyStreakCurrent
            let streakPart = streak > 0
                ? " pour garder ton streak de \(streak == 1 ? "1 semaine" : "\(streak) semaines")"
                : " pour valider ta semaine"
            let needPart = needed == 1
                ? "Il te reste 1 jour à bouger"
                : "Il te reste \(needed) jours à bouger"
            return CriticalSignal(
                message: "\(needPart)\(streakPart).",
                actionLabel: "Commencer la séance",
                destination: .workout,
                icon: "flame.fill"
            )
        }
        return nil
    }

    func computeMacroHint(
        dailyPattern: PatternEntry?,
        yesterdayNutrition: NutritionDayHistory?
    ) -> MacroNutritionHint? {
        guard let pattern = dailyPattern,
              pattern.family == "C",
              let t = pattern.macroThreshold,
              let yesterday = yesterdayNutrition else { return nil }
        let v: Double
        let label: String
        switch t.macro {
        case "proteines":
            guard yesterday.proteines > 0 else { return nil }
            v = yesterday.proteines; label = "protéines"
        case "calories":
            guard yesterday.calories > 0 else { return nil }
            v = yesterday.calories; label = "calories"
        default:
            return nil
        }
        return MacroNutritionHint(isAbove: v >= t.value, macro: label, value: v, threshold: t.value, unit: t.unit)
    }
}

// MARK: - Critical Alert Types

enum DashboardAlertDestination {
    case recovery, hrv, workout, deload
}

struct CriticalSignal {
    let message: String
    let actionLabel: String
    let destination: DashboardAlertDestination
    let icon: String
}

@MainActor
final class DashboardViewModel: ObservableObject {

    @Published var deload: DeloadReport?
    @Published var moodDue: MoodDueStatus?
    @Published var morningBrief: MorningBriefData?
    @Published var morningBriefOtherDay: Date?          // brief d'un autre jour servi faute de réseau
    // Carte Bonsoir (lot 5f C5) : score, verdict et normales du serveur, comme l'écran Santé.
    @Published var healthToday: HealthToday?
    @Published var healthTodayOtherDay: Date?
    @Published var todayRecovery: RecoveryEntry?
    @Published var readinessData: ReadinessResponse?
    @Published var dailyPattern: PatternEntry?
    @Published var ritualToday: RitualToday?
    @Published var warRoomEnabled = false
    @Published var warRoomHasResult = false
    @Published var warRoomHasTemptation = false
    @Published var hrvAnalysis: HRVAnalysis? = nil
    @Published var yesterdayNutrition: NutritionDayHistory?
    @Published var todayNutritionType: String?
    @Published var cardioToday: CardioEntry? = nil
    @Published var budgetStatus: BudgetStatus? = nil
    @Published var streakData: StreakResponse? = nil
    @Published var weeklyTonnage: Int? = nil
    @Published var morningBriefFailed = false
    /// Ma journée : point d'entrée unique (onglet Aujourd'hui).
    @Published private(set) var dayComposerCandidate: DayComposerPreparationCandidate?
    private var dayComposerTask: Task<Void, Never>?

    /// Appelé à chaque publication du plan du Dashboard (fetch, changement de planning, jour).
    /// Filtre sans réseau : hors jour à double séance (ou plan non validé), aucune lecture et
    /// pas de carte. Échec ou annulation de la lecture : le candidat existant est conservé
    /// (`canPresent` filtre la date à l'affichage).
    @discardableResult
    func refreshDayComposerCandidate(plan: DashboardPlan?, planIsCurrent: Bool, now: Date = Date(),
        transport: @escaping DayComposerLoader.Transport = { try await URLSession.authed.data(for: $0) }) -> Task<Void, Never>? {
        dayComposerTask?.cancel()
        guard planIsCurrent, let plan, DayComposerLoader.isDoubleSessionDay(plan, on: now) else {
            dayComposerTask = nil
            dayComposerCandidate = nil
            return nil
        }
        let existing = dayComposerCandidate
        let task = Task { [weak self] in
            do {
                let candidate = try await DayComposerLoader.makeCandidate(date: now, reusing: existing, transport: transport)
                guard !Task.isCancelled, let self else { return }
                self.dayComposerCandidate = candidate
            } catch {
                guard !Task.isCancelled else { return }
                Logger(subsystem: "TrainingOS", category: "day-composer")
                    .warning("Candidat Ma journée non rechargé : \(String(describing: error), privacy: .public)")
            }
        }
        dayComposerTask = task
        return task
    }

    /// Changement de planning : l'ancien candidat ne vaut plus ; le prochain plan validé le recharge.
    func invalidateDayComposerCandidate() {
        dayComposerTask?.cancel()
        dayComposerTask = nil
        dayComposerCandidate = nil
    }

    // Loadables (migration série C) — alimentent les @Published ci-dessus par
    // pont dans la closure .load après canPublish, et exposent isLoading /
    // error / lastUpdated à la UI (SectionErrorView + bannière globale).
    // Dédup @Published ↔ Loadable = chantier dédié (cf. mémoire todo_loadable_dedup).
    let readinessState = Loadable<ReadinessResponse>()
    let streakState    = Loadable<StreakResponse>()
    let deloadState    = Loadable<DeloadReport>()
    let recoveryState  = Loadable<[RecoveryEntry]>()
    let hrvState       = Loadable<HRVAnalysis>()
    let moodDueState   = Loadable<MoodDueStatus>()
    let patternState   = Loadable<PatternResponse>()
    let ritualState    = Loadable<RitualToday>()
    let nutritionDetailState = Loadable<NutritionDataResponse>()
    let cardioState    = Loadable<[CardioEntry]>()
    let budgetState    = Loadable<BudgetStatus>()
    let warRoomConfigState = Loadable<WarRoomConfig>()
    let warRoomStatusState = Loadable<WarRoomTodayStatus>()

    /// Agrège toutes les lectures Dashboard pour la bannière globale
    /// (offline/network). Un seul groupe = un seul retry (loadAll).
    var topFailureAggregator: LoadableAggregator {
        LoadableAggregator(groups: [
            LoadableRetryGroup(
                states: [
                    deloadState, readinessState, streakState,
                    recoveryState, hrvState, moodDueState,
                    patternState, ritualState,
                    nutritionDetailState, cardioState, budgetState,
                    warRoomConfigState, warRoomStatusState,
                ],
                retry: { [weak self] in await self?.loadAll() }
            )
        ])
    }

    private let logger = Logger(subsystem: "TrainingOS", category: "dashboard")
    // PERF-5: skip expensive analytics if already loaded today
    private var analyticsLoadedDate = ""
    private var publishedProgram: String?
    private var publishedDate = ""
    private var lastLoad: Date?
    private var lastVersion: Int?

    var hasCurrentDayContext: Bool {
        publishedDate == DateFormatter.isoDate.string(from: Date())
            && publishedProgram == APIService.shared.dashboardPlan?.programme.active_program_id
            && APIService.shared.dashboard?.todayDate == publishedDate
    }

    func loadIfNeeded() async {
        let api = APIService.shared
        guard !Self.canReuse(lastLoad: lastLoad, now: Date(),
                            loadedDate: api.dashboard?.todayDate,
                            sameContext: lastVersion == api.dashboardContextVersion) else { return }
        await loadAll(mode: .initial)
    }

    static func canReuse(lastLoad: Date?, now: Date, loadedDate: String?, sameContext: Bool) -> Bool {
        guard let lastLoad else { return false }
        return sameContext && loadedDate == DateFormatter.isoDate.string(from: now)
            && now.timeIntervalSince(lastLoad) >= 0 && now.timeIntervalSince(lastLoad) < 300
    }

    private let publicationPermission: ((Int, String) -> Bool)?
    private let publishMacroHint: @MainActor (MacroNutritionHint?) -> Void

    private func canPublish(_ version: Int, today: String) -> Bool {
        if let publicationPermission { return !Task.isCancelled && publicationPermission(version, today) }
        return !Task.isCancelled && APIService.shared.dashboardContextVersion == version
            && today == DateFormatter.isoDate.string(from: Date())
    }

    // D-D2: localize raw API error strings
    func localizeAPIError(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("timeout") || lower.contains("timed out") { return "Connexion lente, réessaie" }
        if lower.contains("401") || lower.contains("unauthorized") { return "Session expirée, reconnecte-toi" }
        if lower.contains("network") || lower.contains("internet") { return "Pas de connexion internet" }
        return "Une erreur est survenue — réessaie"
    }

    private var sessionObserver: (any NSObjectProtocol)?
    private var recoveryObserver: (any NSObjectProtocol)?

    init(publicationPermission: ((Int, String) -> Bool)? = nil,
         publishMacroHint: @escaping @MainActor (MacroNutritionHint?) -> Void = { AppState.shared.macroSessionHint = $0 }) {
        self.publicationPermission = publicationPermission
        self.publishMacroHint = publishMacroHint
        sessionObserver = NotificationCenter.default.addObserver(
            forName: .sessionCompleted,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { await self?.reloadAfterMutation(refreshAnalytics: true) }
        }
        // Check-in / fiche récupération enregistrés côté serveur : readiness recalculée.
        recoveryObserver = NotificationCenter.default.addObserver(
            forName: .recoveryLogged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { await self?.reloadAfterMutation(refreshAnalytics: true) }
        }
    }

    deinit {
        if let sessionObserver { NotificationCenter.default.removeObserver(sessionObserver) }
        if let recoveryObserver { NotificationCenter.default.removeObserver(recoveryObserver) }
    }

    private var refreshRunning = false
    private var refreshRequested = false
    /// Recharge forcée des analytics (readiness, streak…) au prochain chargement, cache
    /// client contourné. Consommé par loadAnalytics ; survit à un chargement mis en file.
    private var analyticsForced = false

    /// Analytics chargées une fois par jour, sauf recharge forcée (check-in, séance
    /// terminée, tirer-pour-rafraîchir) : avant, la readiness d'avant le check-in restait
    /// affichée toute la journée.
    static func shouldLoadAnalytics(forced: Bool, loadedDate: String, today: String) -> Bool {
        forced || loadedDate != today
    }

    /// Tirer-pour-rafraîchir : tout recharger, analytics comprises.
    func refreshFromUser() async {
        analyticsForced = true
        await loadAll(mode: .refresh)
    }

    func reloadAfterMutation(refreshAnalytics: Bool = false) async {
        if refreshAnalytics { analyticsForced = true }
        lastLoad = nil
        if refreshRunning {
            refreshRequested = true
            return
        }
        await loadAll()
    }

    func loadAll(mode: DashboardLoadMode = .refresh) async {
        guard !refreshRunning else {
            if APIService.shared.dashboard == nil { refreshRequested = true }
            return
        }
        refreshRunning = true
        defer {
            refreshRunning = false
            if refreshRequested { lastLoad = nil }
        }
        morningBriefFailed = false

        // Each Dashboard request owns its timeout and loading state. A second
        // timer must not reopen the gate or turn cancellation into an error.
        repeat {
            refreshRequested = false
            await performLoad(mode: mode)
        } while refreshRequested && !Task.isCancelled
    }

    private func performLoad(mode: DashboardLoadMode) async {
        // Phase 1: dashboard first — populates skeleton UI immediately
        guard await APIService.shared.fetchDashboard(mode: mode), !Task.isCancelled else { return }
        let contextVersion = APIService.shared.dashboardContextVersion

        // Single source of truth: dashboard.todayDate echoes the device date sent via ?date=.
        // Falls back to device date if dashboard failed to load (network + cache both failed).
        let today = APIService.shared.dashboard?.todayDate ?? DateFormatter.isoDate.string(from: Date())
        let yesterdayStr: String = {
            let base = DateFormatter.isoDate.date(from: today) ?? Date()
            return DateFormatter.isoDate.string(from: Calendar.mtl.date(byAdding: .day, value: -1, to: base) ?? base)
        }()

        let program = APIService.shared.dashboardPlan?.programme.active_program_id
        if publishedProgram != program || publishedDate != today {
            deload = nil; moodDue = nil; morningBrief = nil; todayRecovery = nil
            morningBriefOtherDay = nil; healthToday = nil; healthTodayOtherDay = nil
            readinessData = nil; ritualToday = nil; hrvAnalysis = nil
            resetMacroInputs()
            todayNutritionType = nil; cardioToday = nil
            budgetStatus = nil; streakData = nil; weeklyTonnage = nil
            warRoomEnabled = false; warRoomHasResult = false; warRoomHasTemptation = false
            analyticsLoadedDate = ""
            publishedProgram = program; publishedDate = today
        }
        lastLoad = Date()
        lastVersion = contextVersion
        // Both groups belong to this load. Reports cannot hold back day summaries.
        await Self.enrich(day: {
            await self.loadDay(today: today, yesterdayStr: yesterdayStr, contextVersion: contextVersion)
        }, analytics: {
            await self.loadAnalytics(today: today, contextVersion: contextVersion)
        })
    }

    // Structured children are cancelled with their owner; either stream may publish first.
    static func enrich(day: @escaping @MainActor @Sendable () async -> Void,
                       analytics: @escaping @MainActor @Sendable () async -> Void) async {
        await withTaskGroup(of: Void.self) { phases in
            phases.addTask { await day() }
            phases.addTask { await analytics() }
        }
    }

    private func loadDay(today: String, yesterdayStr: String, contextVersion: Int) async {
        await receiveDay(today: today, contextVersion: contextVersion) { group, p2 in
            group.addTask { @MainActor in
                await self.deloadState.load {
                    let r = try await APIService.shared.fetchDeloadData()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.deload = r
                    return r
                }
                return (.deload, 0)
            }
            group.addTask { @MainActor in
                await self.moodDueState.load {
                    let r = try await APIService.shared.checkMoodDue()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.moodDue = r
                    return r
                }
                return (.moodDue, 0)
            }
            group.addTask { @MainActor in
                do {
                    (p2.morningBrief, p2.morningBriefOtherDay) = try await APIService.shared.fetchMorningBriefDated()
                    return (.morningBrief, 0)
                }
                catch is CancellationError { return (.morningBrief, 0) }
                catch let error as URLError where error.code == .cancelled { return (.morningBrief, 0) }
                catch {
                    self.logger.error("fetchMorningBrief: \(error, privacy: .public)")
                    p2.morningBriefFailed = true
                    return (.morningBrief, 0)
                }
            }
            // CRITICAL: drives the readiness score displayed on the dashboard
            group.addTask { @MainActor in
                await self.recoveryState.load {
                    let log = try await APIService.shared.fetchRecoveryData()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.todayRecovery = log.first(where: { $0.date == today })
                    p2.receivedRecovery = true
                    return log
                }
                return (.recovery, 0)
            }
            group.addTask { @MainActor in
                await self.hrvState.load {
                    let r = try await APIService.shared.fetchHRVAnalysis()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.hrvAnalysis = r
                    return r
                }
                return (.hrv, 0)
            }
            group.addTask { @MainActor [yesterdayStr] in
                await self.nutritionDetailState.load {
                    // Un seul fetch — même cache key que fetchNutritionHistory. Extrait :
                    // - todayType (source unique serveur, pas de mapping client)
                    // - yesterdayNutrition (existant)
                    let detail = try await APIService.shared.fetchNutritionDetail()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.receivedNutrition = true
                    p2.todayNutritionType = detail.todayType
                    p2.yesterdayNutrition = detail.history.first(where: { $0.date == yesterdayStr })
                    return detail
                }
                return (.nutrition, 0)
            }
            group.addTask { @MainActor in
                await AlertService.shared.fetch()
                return (.alerts, 0)
            }
            group.addTask { @MainActor in
                await self.patternState.load {
                    let resp = try await APIService.shared.fetchPatterns()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.dailyPattern = resp.daily
                    p2.receivedPattern = true
                    return resp
                }
                return (.pattern, 0)
            }
            group.addTask { @MainActor in
                await self.ritualState.load {
                    let r = try await APIService.shared.fetchRitualToday()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.ritualToday = r
                    return r
                }
                return (.ritual, 0)
            }
            group.addTask { @MainActor in
                await self.cardioState.load {
                    let all = try await APIService.shared.fetchCardioData()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.cardioToday = all.first(where: { $0.date == today })
                    p2.receivedCardio = true
                    return all
                }
                return (.cardio, 0)
            }
            group.addTask { @MainActor in
                await self.budgetState.load {
                    let r = try await APIService.shared.fetchBudgetStatus()
                    guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                    p2.budgetStatus = r
                    return r
                }
                return (.budget, 0)
            }
        }
    }

    // Same production receiver, with isolated child operations available to focused tests.
    func receiveDay(today: String, contextVersion: Int,
                    addTasks: (inout TaskGroup<(DashboardDayField, Int)>, P2State) -> Void) async {
        let p2 = P2State()
        await withTaskGroup(of: (DashboardDayField, Int).self) { group in
            addTasks(&group, p2)
            for await (field, _) in group {
                guard canPublish(contextVersion, today: today) else { group.cancelAll(); continue }
                // Only this child's destination may change. Pending/failed children retain
                // their previous value; a successful optional response can explicitly clear it.
                switch field {
                case .deload:
                    if let value = p2.deload { deload = value }
                case .moodDue:
                    if let value = p2.moodDue { moodDue = value }
                case .morningBrief:
                    if let value = p2.morningBrief { morningBrief = value; morningBriefOtherDay = p2.morningBriefOtherDay }
                    let failed = p2.morningBriefFailed && morningBrief == nil
                    if morningBriefFailed != failed { morningBriefFailed = failed }
                case .recovery:
                    if p2.receivedRecovery { todayRecovery = p2.todayRecovery }
                case .hrv:
                    if let value = p2.hrvAnalysis { hrvAnalysis = value }
                case .nutrition:
                    if p2.receivedNutrition {
                        yesterdayNutrition = p2.yesterdayNutrition
                        todayNutritionType = p2.todayNutritionType
                        publishMacroHint(computeMacroHint())
                    }
                case .pattern:
                    if p2.receivedPattern {
                        dailyPattern = p2.dailyPattern
                        publishMacroHint(computeMacroHint())
                    }
                case .ritual:
                    if let value = p2.ritualToday { ritualToday = value }
                case .cardio:
                    if p2.receivedCardio { cardioToday = p2.cardioToday }
                case .budget:
                    if let value = p2.budgetStatus { budgetStatus = value }
                case .alerts:
                    break
                }
            }
        }
    }

    private func loadAnalytics(today: String, contextVersion: Int) async {
        // Analytics — once per calendar day, or forced (check-in, séance, pull-to-refresh)
        let forced = analyticsForced
        if Self.shouldLoadAnalytics(forced: forced, loadedDate: analyticsLoadedDate, today: today) {
            analyticsForced = false
            await receiveAnalytics(today: today, contextVersion: contextVersion) { group, p3 in
                group.addTask { @MainActor in
                    await self.readinessState.load {
                        let r = try await APIService.shared.fetchReadiness(forceRefresh: forced)
                        guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                        p3.readinessData = r
                        return r
                    }
                    return .readiness
                }
                group.addTask { @MainActor in
                    do {
                        let (t, otherDay) = try await APIService.shared.fetchHealthTodayDated(forceRefresh: forced)
                        guard self.canPublish(contextVersion, today: today) else { return .healthToday }
                        p3.healthToday = t
                        p3.healthTodayOtherDay = otherDay
                    } catch {
                        if LoadError.from(error) != nil { self.logger.error("fetchHealthToday: \(error, privacy: .public)") }
                    }
                    return .healthToday
                }
                group.addTask { @MainActor in
                    await self.streakState.load {
                        let r = try await APIService.shared.fetchStreaks(date: today)
                        guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                        p3.streakData = r
                        return r
                    }
                    return .streak
                }
                // weeklyTonnage : appel supprimé en C.5 — zéro consommateur UI
                // (dead chain : @Published + P3State + switch case gardés comme
                // dette dédup tests, cf. todo_loadable_dedup).
                group.addTask { @MainActor in
                    await self.warRoomConfigState.load {
                        let config = try await APIService.shared.getWarRoomConfig()
                        guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                        let enabled = config.warStartDate != nil
                        p3.warRoomEnabled = enabled
                        UserDefaults.standard.set(enabled, forKey: "warRoomEnabled")
                        let notificationEnabled = NotificationService.isEnabled("notif_on_war_room_checkin")
                        NotificationService.scheduleWarRoomDailyCheckin(
                            isEnabled: enabled && notificationEnabled
                        )
                        return config
                    }
                    return .warRoomConfig
                }
                group.addTask { @MainActor in
                    await self.warRoomStatusState.load {
                        let ts = try await APIService.shared.getWarRoomTodayStatus()
                        guard self.canPublish(contextVersion, today: today) else { throw CancellationError() }
                        p3.warRoomHasResult     = ts.hasResult
                        p3.warRoomHasTemptation = ts.hasTemptation
                        return ts
                    }
                    return .warRoomStatus
                }
                // Background side-effects (notifications only, no UI consumer).
                // Convention : `logger.error("fnName: …")` → opt-in du garde-fou
                // knownBackgroundSideEffects (cf. NoSilentAPIErrorsInViewsTests).
                group.addTask { @MainActor in
                    do {
                        let report = try await APIService.shared.fetchWeeklyReport()
                        guard self.canPublish(contextVersion, today: today) else { return .effects }
                        NotificationService.scheduleWeeklyRecapWithData(report: report, tracker: BehaviorTracker.shared)
                    } catch {
                        self.logger.error("fetchWeeklyReport: \(error, privacy: .public)")
                    }
                    return .effects
                }
                group.addTask { @MainActor in
                    do {
                        let s = try await APIService.shared.getActiveSeason()
                        guard self.canPublish(contextVersion, today: today) else { return .effects }
                        if let s { NotificationService.scheduleSeasonMilestones(seasonStartISO: s.startedAt, seasonNumber: s.number) }
                    } catch {
                        self.logger.error("getActiveSeason: \(error, privacy: .public)")
                    }
                    return .effects
                }
                group.addTask { @MainActor in
                    do {
                        let dna = try await APIService.shared.fetchWorkoutDNA()
                        guard self.canPublish(contextVersion, today: today) else { return .effects }
                        NotificationService.notifyDNAArchetypeChange(newKey: dna.archetype.key, newLabel: dna.archetype.label)
                    } catch {
                        self.logger.error("fetchWorkoutDNA: \(error, privacy: .public)")
                    }
                    return .effects
                }
            }
            guard canPublish(contextVersion, today: today) else { return }
            analyticsLoadedDate = today
        }
    }

    func receiveAnalytics(today: String, contextVersion: Int,
                          addTasks: (inout TaskGroup<DashboardAnalyticsField>, P3State) -> Void) async {
        let p3 = P3State()
        await withTaskGroup(of: DashboardAnalyticsField.self) { group in
            addTasks(&group, p3)
            for await field in group {
                guard canPublish(contextVersion, today: today) else { group.cancelAll(); continue }
                switch field {
                case .readiness:
                    if let value = p3.readinessData { readinessData = value }
                case .healthToday:
                    if let value = p3.healthToday { healthToday = value; healthTodayOtherDay = p3.healthTodayOtherDay }
                case .streak:
                    if let value = p3.streakData { streakData = value }
                case .tonnage:
                    if let value = p3.weeklyTonnage { weeklyTonnage = value }
                case .warRoomConfig:
                    if let value = p3.warRoomEnabled { warRoomEnabled = value }
                case .warRoomStatus:
                    if let value = p3.warRoomHasResult { warRoomHasResult = value }
                    if let value = p3.warRoomHasTemptation { warRoomHasTemptation = value }
                case .effects:
                    break
                }
            }
        }
    }

    func refreshMoodDue() async {
        await moodDueState.load {
            let r = try await APIService.shared.checkMoodDue()
            self.moodDue = r
            return r
        }
    }

    func refreshWarRoomTodayStatus() async {
        CacheService.shared.clear(for: "war_room_today_status")
        await warRoomStatusState.load {
            let ts = try await APIService.shared.getWarRoomTodayStatus()
            self.warRoomHasResult     = ts.hasResult
            self.warRoomHasTemptation = ts.hasTemptation
            return ts
        }
    }

    func refreshRitual() async {
        CacheService.shared.clear(for: "ritual_today")
        await ritualState.load {
            let r = try await APIService.shared.fetchRitualToday()
            self.ritualToday = r
            return r
        }
    }

    func refreshMorningBrief() async {
        morningBriefFailed = false
        do {
            (morningBrief, morningBriefOtherDay) = try await APIService.shared.fetchMorningBriefDated()
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            logger.error("refreshMorningBrief: \(error, privacy: .public)")
            morningBriefFailed = true
        }
    }

    // MARK: - Critical Alert System

    func criticalSignal(dash: DashboardData) -> CriticalSignal? {
        DashboardSignalEngine().criticalSignal(
            dash: dash, deload: deload, readiness: readinessData, streakData: streakData
        )
    }

    // A new day/program removes both inputs even if their next requests fail.
    func resetMacroInputs() {
        dailyPattern = nil
        yesterdayNutrition = nil
        publishMacroHint(computeMacroHint())
    }

    private func computeMacroHint() -> MacroNutritionHint? {
        DashboardSignalEngine().computeMacroHint(dailyPattern: dailyPattern, yesterdayNutrition: yesterdayNutrition)
    }
}

// MARK: - Verdict Arbiter (Commit 2)
//
// Plafonne l'affichage du verdict effort quand un CriticalSignal s'affiche.
// L'arbitre COMPARE deux flux déjà présents côté client (readiness backend
// + criticalSignal iOS), il ne recalcule rien. Le verdict backend reste
// intact dans les logs/API — seul l'affichage est plafonné.
// Règle absolue : jamais "Go hard" sous un CriticalSignal actif.

enum EffortCap: String {
    case none, moderate, rest
}

struct DashboardVerdictArbiter {
    /// Deload / readiness<40 = rest. HRV signal = moderate. Rappel séance
    /// (streak, destination .workout) ne plafonne pas — aucune contradiction
    /// physiologique, c'est un signal d'engagement, pas de risque.
    static func cap(signal: CriticalSignal?) -> EffortCap {
        guard let signal = signal else { return .none }
        switch signal.destination {
        case .deload, .recovery: return .rest
        case .hrv:               return .moderate
        case .workout:           return .none
        }
    }
}
