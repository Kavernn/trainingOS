import SwiftUI

// MARK: - Dashboard Skeleton (fix #5)
struct DashboardSkeletonView: View {
    var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                // Greeting
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(width: 80, height: 10)
                        SkeletonBar(width: 200, height: 26)
                        SkeletonBar(width: 140, height: 12)
                    }
                    Spacer()
                    SkeletonBar(width: 36, height: 36, radius: 18)
                }
                .padding(.top, 12)

                // TodayCard (~120pt height)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        SkeletonBar(width: 36, height: 36, radius: 18)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonBar(width: 70, height: 9)
                            SkeletonBar(width: 130, height: 16)
                        }
                        Spacer()
                    }
                    SkeletonBar(height: 48, radius: 12)
                    SkeletonBar(width: 180, height: 12)
                }
                .padding(16)
                .background(Color.appSurfaceInset)
                .cornerRadius(.appCardRadius)

                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 6) {
                            SkeletonBar(width: 14, height: 14, radius: 7)
                            SkeletonBar(width: 44, height: 13)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(Color.appSurfaceInset)
                        .cornerRadius(.appPillRadius)
                    }
                    Spacer(minLength: 0)
                }

                SkeletonBar(height: 48, radius: 12)
                SkeletonBar(height: 60, radius: 14)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
    }
}

struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 16
    var radius: CGFloat = 6
    @State private var opacity: Double = 0.04

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(Color.appOnSurface.opacity(opacity))
            .frame(width: width, height: height)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    opacity = 0.13
                }
            }
    }
}

// MARK: - Dashboard Branding Bar
// Build 11 — haut de page compact : la date et le point du jour (ex-bandeau
// DashboardStatusBar) rejoignent la barre de marque. Une ligne de moins, identité gardée
// (logo, nom, slogan, avatar). Le halo de couleur du jour reste porté par le fond.
struct DashboardBrandingBar: View {
    let profile: UserProfile?
    let dash: DashboardData?
    let plannedSession: String

    private var dateShort: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_CA")
        f.dateFormat = "EEE d MMM"
        return f.string(from: dash.flatMap { DateFormatter.isoDate.date(from: $0.todayDate) } ?? DisplayClock.now).capitalized
    }

    private var isLoggedToday: Bool {
        guard let dash else { return false }
        return dash.alreadyLoggedToday || dash.sessions[dash.todayDate] != nil
    }

    /// Couleur du type de séance ; vert une fois la séance loggée ; neutre un jour de repos.
    private var dotColor: Color {
        if isLoggedToday { return Color.statusGreen }
        let low = plannedSession.lowercased()
        if low.contains("repos") || low.contains("recovery") || low.contains("rest") {
            return Color.secondary
        }
        return Color.sessionTypeColor(plannedSession)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "bolt.fill")  // TODO: remplacer par asset logo
                .themeTitle(size: 22).font(.appTitle)
                .foregroundColor(Color.forge)

            VStack(alignment: .leading, spacing: 0) {
                Text("VinceSeven")
                    .themeTitle(size: 22).font(.appTitle.weight(.bold))
                    .foregroundColor(.appTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)   // Arcade : Press Start 2P très large, une ligne quel que soit le thème
                Text("Do fucking more.")
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                ThemeHeaderTag()
            }

            Spacer(minLength: 0)

            HStack(spacing: 5) {
                Text(dateShort)
                    .font(.appLabel.weight(.medium))
                    .foregroundColor(.appTextPrimary)
                    .lineLimit(1)
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }

            NavigationLink { ProfileView() } label: {
                ProfileAvatarView(profile: profile, size: 46)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(profileAccessibilityLabel)
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }

    private var profileAccessibilityLabel: String {
        guard let name = profile?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "Profil"
        }
        return "Profil de \(name)"
    }
}

// MARK: - Daily Status Stack — readout nutrition en un coup d'œil
// Entraînement absorbé par TodayCard, récupération absorbée par DashboardReadinessHero.

struct DailyStatusStack: View {
    let dash: DashboardData
    let todayNutritionType: String?

    var body: some View {
        nutritionRow
    }

    // MARK: Nutrition

    private var nutritionRow: some View {
        let totals = dash.nutritionTotals
        let consumed = Int(totals.calories ?? 0)
        // Source unique : tdee.compute_target_calories() via payload dashboard.target_calories.
        // nil si <7j historique → affichage "—" (règle anti-fantôme, jamais de nombre inventé).
        let targetCal = dash.targetCalories

        // ponytail: jamais de cible inventée — tiret explicite si data absente.
        let valueText = targetCal.map { "\(consumed)/\($0)" } ?? "\(consumed)/—"

        let subtext: String
        if consumed == 0 {
            subtext = "Aucun repas loggé"
        } else if let tc = targetCal {
            let remaining = max(0, tc - consumed)
            subtext = "\(remaining) kcal restants"
        } else {
            let prot = Int(totals.proteines ?? 0)
            subtext = prot > 0 ? "\(prot)g protéines" : "Cible non configurée"
        }

        let color: Color = {
            guard let tc = targetCal, tc > 0, consumed > 0 else { return .secondary }
            let pct = Double(consumed) / Double(tc)
            if pct >= 0.85 && pct <= 1.15 { return .statusGreen }
            if pct > 1.15 { return Color.forge }
            return Color.sessionTypeColor(dash.today)
        }()

        return DailyStatusRow(
            icon: "fork.knife",
            iconColor: color,
            title: "Nutrition",
            statusText: valueText,
            statusIcon: nil,
            statusColor: color,
            subtext: subtext
        )
    }
}

// MARK: - Daily Status Row (mini-card réutilisable)

private struct DailyStatusRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    let statusText: String
    let statusIcon: String?
    let statusColor: Color
    let subtext: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.appBody.weight(.semibold))
                .foregroundColor(iconColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased())
                    .font(.appCaption.weight(.medium))
                    .foregroundColor(Color.appTextSecondary)
                Text(subtext)
                    .font(.appCaption)
                    .foregroundColor(Color.appOnSurface)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                if let statusIcon {
                    Image(systemName: statusIcon)
                        .font(.appCaption.weight(.semibold))
                        .foregroundColor(statusColor)
                }
                Text(statusText)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(statusColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassCard()
    }
}
