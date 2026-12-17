import SwiftUI
import Combine

struct WarRoomView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var progressStore = WarRoomProgressStore.shared
    @StateObject private var vm = WarRoomViewModel()
    @State private var tab: WarRoomTab = .counter
    @State private var showTriggerSheet  = false
    @State private var showAddArsenal    = false
    @State private var showOath          = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color.appBg.ignoresSafeArea()

                VStack(spacing: 0) {
                    tabBar
                    tabContent
                }

            }
            .themeNavigationTitle("War Room")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("WAR ROOM")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.forge)
                        .tracking(3)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 16) {
                        Button { showOath = true } label: {
                            Image(systemName: "text.quote")
                                .foregroundStyle(Color.appTextSecondary)
                                .font(.system(size: 14))
                        }
                        .accessibilityLabel("Serment")
                        NavigationLink {
                            WarRoomSettingsView(vm: vm)
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(Color.appTextSecondary)
                        }
                        .accessibilityLabel("Réglages War Room")
                    }
                }
            }
        }
        .task { await vm.loadAll() }
        .task(id: scenePhase) {
            if scenePhase == .active { await progressStore.refresh(); await vm.loadHQ() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            progressStore.reprojectForCurrentDate()
            Task { await vm.loadHQ(force: true) }
        }
        .sheet(isPresented: $showOath) {
            OathGateView()
        }
        .sheet(isPresented: $showTriggerSheet, onDismiss: { Task { await vm.loadAll() } }) {
            TriggerLogView(vm: vm)
        }
        .sheet(isPresented: $showAddArsenal, onDismiss: { Task { await vm.loadArsenal() } }) {
            AddArsenalView(vm: vm)
        }
    }

    // MARK: Tab bar

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(WarRoomTab.allCases, id: \.self) { t in
                Button {
                    tab = t
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon)
                            .font(.system(size: 15, weight: tab == t ? .bold : .regular))
                        Text(t.label)
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.5)
                    }
                    .foregroundStyle(tab == t ? Color.forge : Color.appTextSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) {
                        if tab == t {
                            Rectangle().fill(Color.forge).frame(height: 2)
                        }
                    }
                }
            }
        }
        .background(Color.appCard)
    }

    // MARK: Tab content

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .counter:
            WarRoomHQView(vm: vm)
        case .trigger:
            TriggerHistoryView(vm: vm, showSheet: $showTriggerSheet)
        case .arsenal:
            ArsenalView(vm: vm, showAdd: $showAddArsenal)
        }
    }
}

// MARK: - Tabs

enum WarRoomTab: CaseIterable {
    case counter, trigger, arsenal

    var label: String {
        switch self {
        case .counter:  return "QG"
        case .trigger:  return "Journal"
        case .arsenal:  return "Arsenal"
        }
    }

    var icon: String {
        switch self {
        case .counter:  return "shield.fill"
        case .trigger:  return "exclamationmark.triangle.fill"
        case .arsenal:  return "bolt.fill"
        }
    }
}

// MARK: - ViewModel

@MainActor
class WarRoomViewModel: ObservableObject {
    @Published var summary:        WarRoomSummary?
    @Published var battles:        [WarRoomBattle]      = []
    @Published var triggers:       [WarRoomTrigger]     = []
    @Published var arsenal:        [WarRoomArsenalItem] = []
    @Published var patterns:       WarRoomPatterns?
    @Published var warMap:         [WarMapMonth]        = []
    @Published var currentOath:    OathModel?           = nil
    @Published var streakJustReset = false
    @Published var isLoading       = false
    @Published var error: String?
    @Published var hq: WarRoomHQ?
    @Published var hqError: String?
    @Published var moment: WarRoomMoment?
    @Published var logging = false

    private let api = APIService.shared

    func loadHQ(force: Bool = false) async {
        do {
            hq = try await api.getWarRoomHQ(force: force)
            hqError = nil
        } catch {
            hqError = "QG indisponible. Réessaie ; une interruption ne retire aucune victoire."
        }
    }

    /// Victoire / Pas aujourd'hui depuis le QG. Victoire → Moment de victoire (contenu serveur).
    func logToday(_ status: BattleStatus) async {
        logging = true
        defer { logging = false }
        do {
            moment = try await api.logWarRoomDay(status: status)
            error = nil
        } catch APIError.queuedOffline {
            error = APIError.queuedOffline.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
        await loadHQ(force: true)
    }

    func loadAll() async {
        isLoading = true
        error = nil
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await WarRoomProgressStore.shared.refresh() }
            g.addTask { await self.loadTriggers() }
            g.addTask { await self.loadArsenal() }
            g.addTask { await self.loadOath() }
            g.addTask { await self.loadHQ() }
            g.addTask { await self.loadPatterns() }
        }
        isLoading = false
    }

    func loadOath() async {
        currentOath = try? await api.getCurrentOath()
    }

    func loadSummary() async {
        summary = try? await api.getWarRoomSummary()
    }

    func loadBattles() async {
        await WarRoomProgressStore.shared.refresh(force: true)
        if let progress = WarRoomProgressStore.shared.progress { battles = progress.history.battles }
    }

    func loadTriggers() async {
        if let result = try? await api.getWarRoomTriggers() { triggers = result }
    }

    func loadArsenal() async {
        if let result = try? await api.getWarRoomArsenal() { arsenal = result }
    }

    func loadPatterns() async {
        patterns = try? await api.getWarRoomPatterns()
    }

    func loadWarMap() async {
        warMap = (try? await api.getWarMap()) ?? []
    }

    func logBattle(_ status: BattleStatus, force: Bool = false) async {
        let prevStreak = summary?.victoryStreak ?? 0
        let today = DateFormatter.isoDate.string(from: Date())
        do {
            let s = try await api.upsertBattle(date: today, status: status, force: force)
            if status == .lost && prevStreak > 0 && s.victoryStreak == 0 {
                streakJustReset = true
            }
            summary = s
        } catch APIError.queuedOffline {
            // mutation enfilée hors-ligne — rien à signaler à l'user
        } catch let err as APIError {
            if case .serverError(409, _) = err {
                await loadSummary()  // re-sync : un log existe déjà côté serveur
            }
            error = err.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
        await loadBattles()
    }

    func deployWeapon(_ item: WarRoomArsenalItem) async {
        try? await api.deployArsenalItem(item.id)
        holdPending = NotificationService.WarRoomHold.deployed(weaponLabel: item.label)
        await loadArsenal()
    }

    /// Question « Tu as tenu ? » en attente (déploiement d'une arme).
    @Published var holdPending: NotificationService.WarRoomHold.Pending? = NotificationService.WarRoomHold.pending

    func answerHold(held: Bool, context: TriggerContext?) async {
        guard let p = holdPending else { return }
        do {
            try await NotificationService.WarRoomHold.answer(held: held, context: context ?? .custom, weaponLabel: p.weaponLabel)
            holdPending = nil
            await loadTriggers()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func deleteWeapon(_ item: WarRoomArsenalItem) async {
        try? await api.deleteArsenalItem(item.id)
        await loadArsenal()
    }
}

// MARK: - QG (maquette War Room) — affiche le contenu serveur de GET /api/war_room

struct WarRoomHQView: View {
    @ObservedObject var vm: WarRoomViewModel
    @ObservedObject private var progressStore = WarRoomProgressStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appCardSpacing + 4) {
                if let hq = vm.hq {
                    WarRoomLevelCard(level: hq.level)
                    todayCard(hq.today)
                    if let error = vm.error { Text(error).font(.appCaption).foregroundStyle(Color.appTextSecondary) }
                    WarRoomWeekCard(week: hq.week)
                    WarRoomWeeksCard(weeks: hq.weeks)
                    WarRoomMonthCard(month: hq.month)
                    NavigationLink { WarRoomTrophiesView(hq: hq) } label: { trophyRow(hq) }
                        .buttonStyle(.plain)
                } else if let error = vm.hqError {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(error).font(.appBody).foregroundStyle(Color.appTextSecondary)
                        PrimaryButton(title: "Réessayer", style: .outlined, size: .medium) {
                            Task { await vm.loadHQ(force: true) }
                        }
                    }
                } else {
                    ProgressView("Chargement du QG…")
                        .tint(Color.forge)
                        .foregroundStyle(Color.appTextSecondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
                NavigationLink { CoupDeMainView(vm: vm) } label: { coupDeMainLabel }
                    .buttonStyle(.plain)
                NavigationLink { WarRoomProgressView(store: progressStore).themeNavigationTitle("Calendrier") } label: {
                    HStack {
                        Text("Calendrier et corrections")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .font(.appLabel)
                    .foregroundStyle(Color.appTextSecondary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let hq = vm.hq {
                    Text(hq.footer).font(.appCaption).foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.appPagePadding)
            .padding(.bottom, 32)
        }
        .background(Color.appBg)
        .refreshable { await vm.loadHQ(force: true) }
        .fullScreenCover(item: $vm.moment) { moment in
            WarRoomMomentView(moment: moment) { vm.moment = nil }
        }
    }

    private func todayCard(_ today: WarRoomHQ.Today) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            WarRoomCardHeader(title: "AUJOURD’HUI", trailing: today.dateText)
            if let statusText = today.statusText {
                Label(statusText, systemImage: today.status == "victory" ? "checkmark.seal.fill" : "minus.circle")
                    .font(.appHeadline)
                    .foregroundStyle(today.status == "victory" ? Color.accentOnSurface : Color.appTextPrimary)
            } else {
                Text(today.question)
                    .font(.appHeadline)
                    .foregroundStyle(Color.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    PrimaryButton(title: "Victoire", isLoading: vm.logging) { Task { await vm.logToday(.victory) } }
                    PrimaryButton(title: "Pas aujourd’hui", style: .outlined, isDisabled: vm.logging) {
                        Task { await vm.logToday(.lost) }
                    }
                }
            }
        }
        .warRoomCard()
    }

    private func trophyRow(_ hq: WarRoomHQ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                WarRoomCardHeader(title: hq.nextTrophy == nil ? "TROPHÉES" : "PROCHAIN TROPHÉE")
                Text(hq.nextTrophy?.title ?? "Tous les trophées sont obtenus")
                    .font(.appHeadline)
                    .foregroundStyle(Color.appTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let text = hq.nextTrophy?.progressText {
                    Text(text).font(.appCaption).foregroundStyle(Color.accentOnSurface)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").foregroundStyle(Color.appTextSecondary)
        }
        .warRoomCard()
        .contentShape(Rectangle())
    }

    private var coupDeMainLabel: some View {
        Label("Besoin d’un coup de main", systemImage: "bolt.fill")
            .font(.appHeadline)
            .foregroundStyle(Color.accentOnSurface)
            .frame(maxWidth: .infinity, minHeight: 56)
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.forge, lineWidth: 2))
            .contentShape(Rectangle())
    }
}

struct WarRoomCardHeader: View {
    let title: String
    var trailing: String? = nil
    var trailingAccent = false
    /// En-tête d'une carte qui devient fenêtre (warRoomCard(windowTitle:)) : titre porté par la barre si le thème en a une.
    var windowed = false

    var body: some View {
        if windowed && AppTheme.shared.identity.hasWindowBar {
            trailingText
        } else {
            standard
        }
    }

    private var standard: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { titleText; Spacer(minLength: 8); trailingText }
            VStack(alignment: .leading, spacing: 4) { titleText; trailingText }
        }
    }

    private var titleText: some View {
        Text(title).font(.appLabel.weight(.bold)).tracking(1.2).foregroundStyle(Color.appTextSecondary)
    }

    @ViewBuilder private var trailingText: some View {
        if let trailing {
            Text(trailing).font(.appLabel)
                .foregroundStyle(trailingAccent ? Color.accentOnSurface : Color.appTextSecondary)
        }
    }
}

extension View {
    /// Carte War Room : carte du thème, pleine largeur.
    func warRoomCard() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }

    /// Carte titrée : fenêtre (barre de titre) si le thème en a une, sinon carte d'origine.
    @ViewBuilder func warRoomCard(windowTitle: String) -> some View {
        if AppTheme.shared.identity.hasWindowBar {
            padding(16).frame(maxWidth: .infinity, alignment: .leading).glassCard(windowTitle: windowTitle)
        } else {
            warRoomCard()
        }
    }
}

/// readouts .lcd (Lecteur) : chiffres War Room en afficheur. Sinon rendu d'origine.
enum WarRoomLCD {
    static var isOn: Bool {
        if case .lcd = AppTheme.shared.identity.readouts { return true }
        return false
    }
}

/// Barre de progression aux jetons du thème (piste surfaceInset, remplissage accent).
struct WarRoomBar: View {
    let fraction: Double
    var body: some View {
        Capsule().fill(Color.appRingTrack).frame(height: 8)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(Color.forge).frame(width: g.size.width * max(0, min(1, fraction)), height: 8)
                }
            }
            .accessibilityHidden(true)
    }
}

struct WarRoomLevelCard: View {
    let level: WarRoomHQ.Level
    var body: some View {
        HStack(spacing: 16) {
            if WarRoomLCD.isOn, case .lcd(let labelFont) = AppTheme.shared.identity.readouts {
                VStack(spacing: 2) {
                    Text("\(level.number)").font(.themeNumber(40)).foregroundStyle(Color.appTextPrimary)
                    Text("NIVEAU").font(labelFont.font(size: 11, weight: .regular, relativeTo: .caption2))
                        .foregroundStyle(Color.appTextSecondary)
                        .fixedSize()
                }
                .frame(minWidth: 72, minHeight: 72)
                .lcdScreen()
                .fixedSize()
            } else {
                VStack(spacing: 0) {
                    Text("\(level.number)").font(.appCardHero).foregroundStyle(Color.accentOnSurface)
                    Text("NIVEAU").font(.appMicro.weight(.semibold)).tracking(0.8).foregroundStyle(Color.appTextSecondary)
                }
                .frame(width: 72, height: 72)
                .background(Circle().fill(Color.appSurfaceInset))
                .overlay(Circle().strokeBorder(Color.forge, lineWidth: 3))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(level.name).font(.appTitle).foregroundStyle(Color.appTextPrimary)
                    .minimumScaleFactor(0.7).lineLimit(1)
                Text(level.totalText).font(.appLabel).foregroundStyle(Color.appTextSecondary)
                WarRoomBar(fraction: level.fraction)
                Text(level.remainingText).font(.appCaption).foregroundStyle(Color.accentOnSurface)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .warRoomCard(windowTitle: "Niveau")
        .accessibilityElement(children: .combine)
    }
}

struct WarRoomWeekCard: View {
    let week: WarRoomHQ.Week
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WarRoomCardHeader(title: "CETTE SEMAINE", trailing: week.questText, trailingAccent: true, windowed: true)
            HStack(spacing: 6) {
                ForEach(week.days) { day in
                    VStack(spacing: 4) {
                        cell(day)
                        Text(day.letter).font(.appCaption).foregroundStyle(Color.appTextSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.date), \(Self.stateLabel(day.state))")
                }
            }
            if WarRoomLCD.isOn {
                VStack(alignment: .leading, spacing: 4) { progress; last }.lcdScreen()
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { progress; Spacer(minLength: 8); last }
                    VStack(alignment: .leading, spacing: 4) { progress; last }
                }
            }
        }
        .warRoomCard(windowTitle: "Cette semaine")
    }

    private var progress: some View {
        Text(week.progressText).font(WarRoomLCD.isOn ? .themeNumber(17) : .appLabel).foregroundStyle(Color.appTextPrimary)
    }
    private var last: some View { Text(week.lastWeekText).font(.appLabel).foregroundStyle(Color.appTextSecondary) }

    @ViewBuilder private func cell(_ day: WarRoomHQ.Day) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        ZStack {
            switch day.state {
            case "victory":
                shape.fill(Color.forge)
                Image(systemName: "checkmark").font(.appLabel.weight(.heavy)).foregroundStyle(Color.onAccent)
            case "lost":
                shape.fill(Color.appSurfaceInset)
                Image(systemName: "minus").font(.appLabel.weight(.bold)).foregroundStyle(Color.appTextSecondary)
            default:
                shape.strokeBorder(day.isToday ? Color.forge : Color.appSeparatorStrong,
                                   style: StrokeStyle(lineWidth: day.isToday ? 2 : 1, dash: day.isToday ? [] : [3, 3]))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 44)
    }

    static func stateLabel(_ state: String) -> String {
        switch state {
        case "victory": return "victoire"
        case "lost": return "sans victoire"
        case "today": return "aujourd’hui, à venir"
        case "future": return "à venir"
        default: return "non renseigné"
        }
    }
}

struct WarRoomWeeksCard: View {
    let weeks: WarRoomHQ.Weeks
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WarRoomCardHeader(title: "TES 8 DERNIÈRES SEMAINES", windowed: true)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(weeks.weeks) { w in
                    let h = max(6, 96 * CGFloat(min(w.victories, 7)) / 7)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(w.reached ? Color.forge : Color.appSurfaceInset)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(
                            w.current ? Color.forge : Color.clear, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .frame(maxWidth: .infinity)
                        .frame(height: h)
                        .accessibilityElement()
                        .accessibilityLabel("Semaine du \(w.label)\(w.current ? ", en cours" : "")")
                        .accessibilityValue("\(w.victories) victoires\(w.reached ? ", quête atteinte" : "")")
                }
            }
            .frame(height: 96, alignment: .bottom)
            Text("\(weeks.legend) \(weeks.trendText)")
                .font(.appLabel).foregroundStyle(Color.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .warRoomCard(windowTitle: "Tes 8 dernières semaines")
    }
}

struct WarRoomMonthCard: View {
    let month: WarRoomHQ.Month
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WarRoomCardHeader(title: month.title, windowed: true)
            HStack(alignment: .top, spacing: 16) {
                stat("\(month.victories)", month.victoriesLabel, accent: true)
                stat("\(month.previousTotal)", month.previousLabel)
                stat(month.deltaText, month.deltaLabel)
            }
        }
        .warRoomCard(windowTitle: String(month.title.prefix(1)) + month.title.dropFirst().lowercased())
    }

    private func stat(_ value: String, _ label: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.appCardMetric).foregroundStyle(accent ? Color.accentOnSurface : Color.appTextPrimary)
            Text(label).font(.appCaption).foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Trophées

struct WarRoomTrophiesView: View {
    let hq: WarRoomHQ
    private let two = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    private let three = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: .appCardSpacing + 4) {
                WarRoomCardHeader(title: "TES RECORDS")
                LazyVGrid(columns: two, spacing: 10) {
                    ForEach(Array(hq.records.all.enumerated()), id: \.offset) { _, r in
                        if WarRoomLCD.isOn {
                            VStack(alignment: .leading, spacing: 4) {
                                StatsReadout(value: "\(r.value)", size: 34) { EmptyView() }
                                Text(r.label).font(.appLabel).foregroundStyle(Color.appTextPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(r.detail).font(.appCaption).foregroundStyle(Color.appTextSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .accessibilityElement(children: .combine)
                        } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(r.value)").font(.appCardHero).foregroundStyle(Color.accentOnSurface)
                            Text(r.label).font(.appLabel).foregroundStyle(Color.appTextPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(r.detail).font(.appCaption).foregroundStyle(Color.appTextSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                        .padding(14)
                        .glassCard()
                        .accessibilityElement(children: .combine)
                        }
                    }
                }
                WarRoomCardHeader(title: "BADGES", trailing: hq.badgesText)
                LazyVGrid(columns: three, spacing: 14) {
                    ForEach(hq.badges) { b in badge(b) }
                }
                WarRoomCardHeader(title: "PALIERS", windowed: true)
                VStack(spacing: 0) {
                    ForEach(hq.levels) { step in
                        HStack {
                            Text(step.title).font(step.state == "current" ? .appBody.weight(.bold) : .appBody)
                            Spacer(minLength: 8)
                            Text(step.stateText).font(.appLabel)
                        }
                        .foregroundStyle(step.state == "current" ? Color.accentOnSurface
                                         : step.state == "earned" ? Color.appTextSecondary : Color.appTextPrimary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        if step.number < hq.levels.count { Divider().overlay(Color.appSeparator) }
                    }
                }
                .modifier(WarRoomWindow(title: "Paliers"))
                Text(hq.footer).font(.appCaption).foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.appPagePadding)
        }
        .background(Color.appBg)
        .themeNavigationTitle("Trophées")
    }

    private func badge(_ b: WarRoomHQ.BadgeItem) -> some View {
        VStack(spacing: 6) {
            ZStack {
                if b.earned { Circle().fill(Color.forge) }
                else { Circle().strokeBorder(Color.appSeparatorStrong, style: StrokeStyle(lineWidth: 2, dash: [4, 3])) }
                if let symbol = b.symbol {
                    Text(symbol).font(.appHeadline.weight(.bold))
                        .foregroundStyle(b.earned ? Color.onAccent : Color.appTextSecondary)
                        .minimumScaleFactor(0.6).lineLimit(1).padding(6)
                } else {
                    Image(systemName: "arrow.counterclockwise").font(.appHeadline.weight(.bold))
                        .foregroundStyle(b.earned ? Color.onAccent : Color.appTextSecondary)
                }
            }
            .frame(width: 64, height: 64)
            Text(b.title).font(.appCaption)
                .foregroundStyle(b.earned ? Color.appTextPrimary : Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !b.earned {
                Text(b.progressText).font(.appCaption).foregroundStyle(Color.appTextSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityValue(b.earned ? "obtenu" : b.progressText)
    }
}

// MARK: - Moment de victoire

struct WarRoomMomentView: View {
    let moment: WarRoomMoment
    var haptics = true
    let onContinue: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                ZStack {
                    Circle().fill(Color.forge).frame(width: 132, height: 132)
                    Image(systemName: "checkmark").font(.system(size: 56, weight: .heavy)).foregroundStyle(Color.onAccent)
                }
                .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                .opacity(shown || reduceMotion ? 1 : 0)
                .accessibilityHidden(true)
                .padding(.top, 48)
                VStack(spacing: 6) {
                    Text(moment.title).font(.appHero).foregroundStyle(Color.accentOnSurface)
                    Text(moment.rankText).font(.appHeadline).foregroundStyle(Color.appTextPrimary)
                    if let up = moment.levelUpText {
                        Text(up).font(.appLabel).foregroundStyle(Color.accentOnSurface)
                    }
                }
                .multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    progress(moment.quest)
                    progress(moment.level)
                    if let record = moment.record {
                        HStack(spacing: 12) {
                            Image(systemName: "star.fill").foregroundStyle(Color.onAccent)
                                .frame(width: 40, height: 40).background(Circle().fill(Color.forge))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.title).font(.appLabel.weight(.bold)).tracking(1)
                                    .foregroundStyle(Color.accentOnSurface)
                                Text(record.text).font(.appBody).foregroundStyle(Color.appTextPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .glassCard()
                        .overlay(RoundedRectangle(cornerRadius: .appCardRadius).strokeBorder(Color.forge, lineWidth: 1))
                        .accessibilityElement(children: .combine)
                    }
                }
                PrimaryButton(title: moment.button, action: onContinue)
                    .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Color.appBg.ignoresSafeArea())
        .onAppear {
            guard !reduceMotion else { return }   // Réduire les animations : ni animation ni haptique
            withAnimation(.spring(response: 0.45, dampingFraction: 0.65)) { shown = true }
            if haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
    }

    private func progress(_ p: WarRoomMoment.Progress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(p.title).font(.appBody).foregroundStyle(Color.appTextPrimary)
                Spacer(minLength: 8)
                Text(p.valueText).font(WarRoomLCD.isOn ? .themeNumber(20) : .appBody.weight(.bold))
                    .foregroundStyle(Color.accentOnSurface)
            }
            WarRoomBar(fraction: p.fraction)
        }
        .modifier(WarRoomMomentReadout())
        .accessibilityElement(children: .combine)
    }
}

/// Moment : progression en afficheur LCD (Lecteur), sinon carte d'origine.
private struct WarRoomMomentReadout: ViewModifier {
    func body(content: Content) -> some View {
        if WarRoomLCD.isOn { content.padding(6).lcdScreen() } else { content.padding(14).glassCard() }
    }
}

/// Bloc sans marge propre : fenêtre titrée (Lecteur), sinon glassCard d'origine.
private struct WarRoomWindow: ViewModifier {
    let title: String
    func body(content: Content) -> some View {
        if AppTheme.shared.identity.hasWindowBar { content.glassCard(windowTitle: title) } else { content.glassCard() }
    }
}
