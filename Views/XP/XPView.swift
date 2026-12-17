import SwiftUI
import OSLog

private let xpLogger = Logger(subsystem: "TrainingOS", category: "xp")

// MARK: - Badge Model

struct Badge: Identifiable {
    let id: String
    let icon: String
    let label: String
    let desc: String
    let color: Color
    let unlocked: Bool
    let progress: Double?    // 0.0–1.0, nil if not quantifiable
    let progressLabel: String?
    let category: Category

    enum Category: String, CaseIterable {
        case volume     = "Volume"
        case force      = "Force"
        case regularite = "Régularité"
        case style      = "Style"
        case special    = "Spécial"
    }
}

// MARK: - XP View

struct XPView: View {
    @ObservedObject private var api = APIService.shared
    @State private var hiitLog:   [HIITEntry]        = []
    @State private var weights:   [String: WeightData] = [:]
    @State private var recovery:  [RecoveryEntry]    = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var selectedBadge: Badge? = nil

    // MARK: Computed stats

    private var sessions: [String: SessionEntry] { api.dashboard?.sessions ?? [:] }
    private var totalSessions: Int { sessions.count + hiitLog.count }
    private var totalExercices: Int { weights.filter { $0.value.history?.isEmpty == false }.count }
    private var profileWeight: Double? { api.dashboard?.profile.weight }

    var xp: Int { totalSessions * 100 + totalExercices * 50 + hiitLog.count * 75 }
    var level: Int { max(1, xp / 1500 + 1) }
    var xpInLevel: Int { xp % 1500 }
    var xpToNextLevel: Int { 1500 }

    private var unlockedCount: Int { allBadges.filter { $0.unlocked }.count }

    var levelTitle: String {
        switch level {
        case 1:    return "Débutant"
        case 2:    return "Athlète"
        case 3:    return "Warrior"
        case 4:    return "Élite"
        case 5:    return "Champion"
        case 6...: return "Légende"
        default:   return "Débutant"
        }
    }

    // MARK: - Badge factory

    var allBadges: [Badge] {
        var badges: [Badge] = []
        let goals = api.dashboard?.goals ?? [:]

        // ── Volume ──────────────────────────────────────────────
        let sc = totalSessions
        badges += [
            badge("volume.1",    "figure.walk",               "Premier pas",     "Ta toute première séance.",            Color.forge,  sc >= 1,   sc, 1),
            badge("volume.10",   "flame.fill",                "10 séances",       "10 séances au compteur.",              .statusRed,     sc >= 10,  sc, 10),
            badge("volume.25",   "star.fill",                 "25 séances",       "Régularité installée.",                .statusYellow,  sc >= 25,  sc, 25),
            badge("volume.50",   "chart.line.uptrend.xyaxis", "50 séances",       "La moitié du centenaire.",             .statusPurple,  sc >= 50,  sc, 50),
            badge("volume.100",  "crown.fill",                "Centurion",        "100 séances — engagement total.",      .statusYellow,  sc >= 100, sc, 100),
            badge("volume.200",  "trophy.fill",               "Légende 200",      "200 séances. Tu es une machine.",      Color.forge,  sc >= 200, sc, 200),
        ]

        // ── Force ────────────────────────────────────────────────
        let maxLift     = weights.values.compactMap { $0.currentWeight }.max() ?? 0
        let liftCount   = totalExercices
        let bwRatio     = profileWeight.map { maxLift / $0 } ?? 0

        badges += [
            badge("force.first", "dumbbell.fill",             "Premier lift",     "Ton premier exercice logué.",          Color.forge,  liftCount >= 1,    liftCount, 1),
            badge("force.5exos", "figure.strengthtraining.traditional", "5 exercices", "5 exercices différents maîtrisés.", .statusBlue, liftCount >= 5, liftCount, 5),
            badge("force.15exo", "figure.cross.training",     "Polyvalent",       "15 exercices différents maîtrisés.",   .statusCyan,    liftCount >= 15,   liftCount, 15),
        ]

        // Charge maximale vs poids de corps
        if bwRatio >= 1.5 {
            badges.append(Badge(id: "force.bw1.5", icon: "scalemass.fill", label: "1.5× poids corps",
                                desc: "Charge max = \(String(format: "%.0f", maxLift)) lbs, soit 1.5× ton poids.",
                                color: .statusBlue, unlocked: true, progress: nil, progressLabel: nil, category: .force))
        } else if bwRatio > 0 {
            badges.append(Badge(id: "force.bw1.5", icon: "scalemass.fill", label: "1.5× poids corps",
                                desc: "Charge max = \(String(format: "%.0f", maxLift)) lbs. Objectif : \(String(format: "%.0f", (profileWeight ?? 0) * 1.5)) lbs.",
                                color: .statusBlue, unlocked: false,
                                progress: min(1.0, bwRatio / 1.5),
                                progressLabel: "\(Int(bwRatio * 100))%", category: .force))
        }

        // Exercice maîtrisé (≥ 20 sessions)
        let masteredCount = weights.values.filter { ($0.history?.count ?? 0) >= 20 }.count
        badges.append(badge("force.master", "medal.fill", "Maîtrise", "\(masteredCount) exercice(s) avec 20+ sessions.", .statusYellow, masteredCount >= 1, masteredCount, 1))

        // ── Régularité ────────────────────────────────────────────
        let hiitCount = hiitLog.count
        badges += [
            badge("reg.hiit1",  "bolt.fill",                 "Premier HIIT",     "Ta première séance HIIT.",             .statusRed,    hiitCount >= 1,  hiitCount, 1),
            badge("reg.hiit10", "bolt.circle.fill",          "10 HIIT",          "10 HIIT complétés.",                   Color.forge, hiitCount >= 10, hiitCount, 10),
            badge("reg.hiit25", "figure.run.circle.fill",    "25 HIIT",          "Machine cardio.",                      .statusRed,    hiitCount >= 25, hiitCount, 25),
        ]

        // Semaine parfaite (≥ 4 séances dans une même semaine ISO)
        let perfectWeek = hasPerfectWeek(sessions: sessions)
        badges.append(Badge(id: "reg.perfect", icon: "calendar.badge.checkmark",
                            label: "Semaine parfaite", desc: "4+ séances dans une même semaine.",
                            color: .statusGreen, unlocked: perfectWeek, progress: nil, progressLabel: nil, category: .regularite))

        // ── Style ─────────────────────────────────────────────────
        let recentSessions = Array(sessions.sorted { $0.key > $1.key }.prefix(8).map { $0.value })
        let avgRPE       = recentSessions.compactMap { $0.rpe }.average
        let avgDur       = recentSessions.compactMap { $0.durationMin }.average

        if let rpe = avgRPE {
            badges.append(Badge(id: "style.smart", icon: "brain.head.profile",
                                label: "Entraîneur intelligent", desc: "RPE moyen ≤ 7 sur 8 séances récentes — effort mesuré.",
                                color: .statusCyan, unlocked: rpe <= 7.0, progress: nil, progressLabel: "RPE \(String(format: "%.1f", rpe))", category: .style))
            badges.append(Badge(id: "style.beast", icon: "flame.circle.fill",
                                label: "Beast mode", desc: "RPE moyen ≥ 8.5 sur 8 séances récentes — tu pousses à fond.",
                                color: .statusRed, unlocked: rpe >= 8.5, progress: nil, progressLabel: "RPE \(String(format: "%.1f", rpe))", category: .style))
        }

        if let dur = avgDur {
            badges.append(Badge(id: "style.iron", icon: "clock.badge.fill",
                                label: "Iron session", desc: "Séances longues et denses (moy. > 90 min).",
                                color: .statusBlue, unlocked: dur > 90, progress: nil, progressLabel: "\(Int(dur))min moy.", category: .style))
            badges.append(Badge(id: "style.efficient", icon: "bolt.badge.checkmark.fill",
                                label: "Efficace", desc: "Résultats en < 55 min (moy. séances).",
                                color: .teal, unlocked: dur < 55 && avgRPE.map { $0 >= 7 } ?? false,
                                progress: nil, progressLabel: "\(Int(dur))min moy.", category: .style))
        }

        // Récupération : sommeil moyen ≥ 8h
        let avgSleep = recovery.compactMap { $0.sleepHours }.average
        if let sl = avgSleep {
            badges.append(Badge(id: "style.sleep", icon: "moon.stars.fill",
                                label: "Dormeur d'or", desc: "Sommeil moyen ≥ 8h.",
                                color: .statusBlue, unlocked: sl >= 8.0,
                                progress: min(1.0, sl / 8.0),
                                progressLabel: "\(String(format: "%.1f", sl))h moy.", category: .style))
        }

        // ── Spécial ───────────────────────────────────────────────
        let achievedGoals = goals.filter { $0.value.achieved }.count
        if achievedGoals > 0 {
            badges.append(Badge(id: "special.goal1", icon: "checkmark.seal.fill",
                                label: "Objectif atteint", desc: "\(achievedGoals) objectif(s) accompli(s).",
                                color: .statusGreen, unlocked: true, progress: nil, progressLabel: nil, category: .special))
        }

        badges.append(Badge(id: "special.lvl5", icon: "star.circle.fill",
                            label: "Niveau 5", desc: "Atteindre le niveau 5.",
                            color: .statusYellow, unlocked: level >= 5,
                            progress: min(1.0, Double(level) / 5.0),
                            progressLabel: "Niv. \(level)/5", category: .special))

        return badges
    }

    // MARK: - View

    var body: some View {
        ZStack {
            AmbientBackground(color: .statusYellow)
            if isLoading {
                AppLoadingView()
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        if let msg = loadError {
                            ErrorBannerView(error: msg,
                                onRetry: { Task { await loadData() } },
                                onDismiss: { loadError = nil })
                        }
                        levelCard
                        statsRow
                        badgesSection
                    }
                    .padding(.top, 16)
                    .padding(.bottom, contentBottomPadding)
                }
            }
        }
        .themeNavigationTitle("XP & Niveau")
        .navigationBarTitleDisplayMode(.large)
        .task { await loadData() }
        .sheet(item: $selectedBadge) { b in
            BadgeDetailSheet(badge: b)
        }
    }

    // MARK: - Subviews

    private var levelCard: some View {
        VStack(spacing: 16) {
            if ThemeLCD.isOn {
                // readouts .lcd (Lecteur) : niveau dans un afficheur LCD carré.
                VStack(spacing: 2) {
                    Text("LVL")
                        .font(ThemeLCD.label(standard: .appCaption))
                        .foregroundColor(Color.appTextSecondary)
                    Text("\(level)")
                        .font(.themeNumber(40))
                        .foregroundColor(Color.forge)
                }
                .frame(minWidth: 84, minHeight: 84)
                .lcdScreen()
                .frame(width: 110)
            } else {
                ZStack {
                    Circle()
                        .fill(Color.forge.opacity(0.15))
                        .frame(width: 100, height: 100)
                    VStack(spacing: 2) {
                        Text("LVL")
                            .font(.appCaption.weight(.bold)).tracking(2)
                            .foregroundColor(Color.forge)
                        Text("\(level)")
                            .themeTitle(size: 42).font(.appHero)
                            .foregroundColor(Color.forge)
                    }
                }
            }

            Text(levelTitle)
                .themeTitle(size: 22).font(.appTitle.weight(.bold))
                .foregroundColor(.appTextPrimary)

            VStack(spacing: 6) {
                StatRow(
                    label: "\(xp) XP total",
                    value: "\(xpInLevel) / \(xpToNextLevel) XP",
                    valueColor: .forge,
                    compact: true
                )
                Capsule()
                    .fill(Color.appSurfaceInset)
                    .frame(height: 8)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule()
                                .fill(LinearGradient(colors: [Color.forge, .statusRed], startPoint: .leading, endPoint: .trailing))
                                .frame(width: geo.size.width * Double(xpInLevel) / Double(xpToNextLevel))
                        }
                    }
            }
            .padding(.horizontal, 8)

            HStack(spacing: 4) {
                Image(systemName: "shield.checkered")
                    .font(.appCaption).foregroundColor(Color.forge)
                Text("\(unlockedCount)/\(allBadges.count) badges débloqués")
                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
            }
        }
        .padding(20)
        .glassCard(windowTitle: AppTheme.shared.identity.hasWindowBar ? "Niveau" : nil)
        .cornerRadius(20)
        .padding(.horizontal, 16)
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            KPICard(value: "\(totalSessions)", label: "Séances", color: Color.forge)
            KPICard(value: "\(hiitLog.count)", label: "HIIT", color: .statusRed)
            KPICard(value: "\(totalExercices)", label: "Exercices", color: .statusBlue)
        }
        .padding(.horizontal, 16)
    }

    private func badgeGrid(_ catBadges: [Badge]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
            ForEach(catBadges) { b in
                BadgeCell(badge: b)
                    .onTapGesture { selectedBadge = b }
            }
        }
    }

    private var badgesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Badge.Category.allCases, id: \.self) { cat in
                let catBadges = allBadges.filter { $0.category == cat }
                if !catBadges.isEmpty {
                    let unlocked = catBadges.filter { $0.unlocked }.count
                    if AppTheme.shared.identity.hasWindowBar {
                        // Lecteur : catégorie en fenêtre titrée (nom et compte dans la barre).
                        badgeGrid(catBadges)
                            .padding(.vertical, 12)
                            .glassCard(windowTitle: "\(cat.rawValue) · \(unlocked)/\(catBadges.count)")
                            .padding(.horizontal, 16)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                Text(cat.rawValue.uppercased())
                                    .font(.appCaption.weight(.bold)).tracking(2)
                                    .foregroundColor(Color.appTextSecondary)
                                Spacer()
                                Text("\(unlocked)/\(catBadges.count)")
                                    .font(.appCaption).foregroundColor(Color.appTextSecondary)
                            }
                            .padding(.horizontal, 16)

                            badgeGrid(catBadges)
                                .padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func badge(_ id: String, _ icon: String, _ label: String, _ desc: String,
                       _ color: Color, _ unlocked: Bool, _ current: Int, _ target: Int) -> Badge {
        let ratio = min(1.0, Double(current) / Double(target))
        let pLabel = unlocked ? nil : "\(current)/\(target)"
        return Badge(id: id, icon: icon, label: label, desc: desc, color: color,
                     unlocked: unlocked, progress: unlocked ? nil : ratio,
                     progressLabel: pLabel, category: categoryFor(id))
    }

    private func categoryFor(_ id: String) -> Badge.Category {
        if id.hasPrefix("volume")  { return .volume }
        if id.hasPrefix("force")   { return .force }
        if id.hasPrefix("reg")     { return .regularite }
        if id.hasPrefix("style")   { return .style }
        return .special
    }

    private func hasPerfectWeek(sessions: [String: SessionEntry]) -> Bool {
        var weekCounts: [String: Int] = [:]
        let tz = Calendar.mtl.timeZone.secondsFromGMT()
        for dateStr in sessions.keys {
            guard let date = DateFormatter.isoDate.date(from: dateStr) else { continue }
            let epochDays = (Int(date.timeIntervalSince1970) + tz) / 86400
            let key = "W\((epochDays + 3) / 7)"
            weekCounts[key, default: 0] += 1
        }
        return weekCounts.values.contains { $0 >= 4 }
    }

    private func loadData() async {
        isLoading = true
        defer { isLoading = false }
        loadError = nil
        if api.dashboard == nil { await api.fetchDashboard() }
        var firstError: String? = nil
        // sequential — async let LIFO crash on iOS 26 beta
        do { hiitLog = try await APIService.shared.fetchHIITData() }
        catch {
            firstError = firstError ?? (LoadError.from(error)?.message ?? "HIIT indisponible.")
            xpLogger.error("fetchHIITData: \(error, privacy: .public)")
        }
        do { weights = try await APIService.shared.fetchWeights() }
        catch {
            firstError = firstError ?? (LoadError.from(error)?.message ?? "Charges indisponibles.")
            xpLogger.error("fetchWeights: \(error, privacy: .public)")
        }
        do { recovery = try await APIService.shared.fetchRecoveryData() }
        catch {
            firstError = firstError ?? (LoadError.from(error)?.message ?? "Récupération indisponible.")
            xpLogger.error("fetchRecoveryData: \(error, privacy: .public)")
        }
        loadError = firstError
    }
}

// MARK: - Badge Cell

struct BadgeCell: View {
    let badge: Badge

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(badge.unlocked ? badge.color.opacity(0.15) : Color.appSurfaceInset)
                    .frame(width: 52, height: 52)

                if !badge.unlocked, let p = badge.progress {
                    Circle()
                        .trim(from: 0, to: p)
                        .stroke(badge.color.opacity(0.4), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 52, height: 52)
                        .rotationEffect(.degrees(-90))
                }

                Image(systemName: badge.icon)
                    .themeTitle(size: 22).font(.appTitle.weight(.regular))
                    .foregroundColor(badge.unlocked ? badge.color : Color.appTextSecondary)
            }

            Text(badge.label)
                .font(.appMicro.weight(.medium))
                .foregroundColor(badge.unlocked ? Color.appTextPrimary : Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            if !badge.unlocked, let pl = badge.progressLabel {
                Text(pl)
                    .font(.system(size: 8))
                    .foregroundColor(Color.appTextSecondary)
            }
        }
        .opacity(badge.unlocked ? 1.0 : 0.35)
    }
}

// MARK: - Badge Detail Sheet

struct BadgeDetailSheet: View {
    let badge: Badge
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 24) {
            Capsule()
                .fill(Color.appOnSurface.opacity(0.15))
                .frame(width: 36, height: 4)
                .padding(.top, 12)

            ZStack {
                Circle()
                    .fill(badge.unlocked ? badge.color.opacity(0.15) : Color.appSurfaceInset)
                    .frame(width: 90, height: 90)
                if !badge.unlocked, let p = badge.progress {
                    Circle()
                        .trim(from: 0, to: p)
                        .stroke(badge.color.opacity(0.5), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 90, height: 90)
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: badge.icon)
                    .font(.system(size: 38))
                    .foregroundColor(badge.unlocked ? badge.color : Color.appTextSecondary)
            }

            VStack(spacing: 8) {
                Text(badge.label)
                    .themeTitle(size: 22).font(.appTitle.weight(.bold))
                    .foregroundColor(.appTextPrimary)
                Text(badge.desc)
                    .font(.appLabel.weight(.regular))
                    .foregroundColor(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            if badge.unlocked {
                Label("Badge débloqué", systemImage: "checkmark.seal.fill")
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(.statusGreen)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.statusGreen.opacity(0.12))
                    .clipShape(Capsule())
            } else if let pl = badge.progressLabel {
                Label(pl, systemImage: "hourglass")
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(Color.forge)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.forge.opacity(0.1))
                    .clipShape(Capsule())
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color.appBg.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

// MARK: - Array average helper

private extension Array where Element == Double {
    var average: Double? {
        guard !isEmpty else { return nil }
        return reduce(0, +) / Double(count)
    }
}
