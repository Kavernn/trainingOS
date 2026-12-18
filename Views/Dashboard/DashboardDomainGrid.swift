import SwiftUI

// MARK: - Domain Tile (contenu pur, pas de tap propre)
private struct DomainTile: View {
    let icon: String
    let title: String
    let value: String
    let subtext: String
    let tint: Color

    var body: some View {
        if case .lcd(let label) = AppTheme.shared.identity.readouts {
            lcdTile(label: label)
        } else if case .scoreboard = AppTheme.shared.identity.readouts, let board = AppTheme.shared.identity.scoreboard {
            scoreboardTile(board)
        } else {
            standardTile
        }
    }

    /// Lecteur (readouts .lcd) : mini-écran LCD encastré, libellé en police pixel, valeur en chiffres LCD verts.
    private func lcdTile(label: ThemeFont) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(tint)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.appMicro.weight(.semibold))
                    .foregroundColor(.appTextTertiary)
            }
            // Libellé pixel sur sa propre ligne : 11 pt minimum, Dynamic Type, jamais réduit (retour à la ligne).
            Text(title)
                .font(label.font(size: 11, weight: .regular, relativeTo: .caption2))
                .foregroundColor(.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .pixelTypeCap()
            Text(value)
                .font(.themeNumber(20))
                .foregroundColor(.appTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(subtext)
                .font(.themeNumber(12))
                .foregroundColor(.appTextSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .lcdScreen()
    }

    /// Altitude (readouts .scoreboard) : mini-tableau, bord haut 4 pt et valeur en chiffres du thème.
    private func scoreboardTile(_ board: ThemeScoreboard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(ScoreboardSessionView.labelFont(13, .bold))
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.appMicro.weight(.semibold))
                    .foregroundColor(.appTextTertiary)
            }
            Text(value)
                .font(.themeNumber(20))
                .foregroundColor(board.digits)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(subtext)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .lineLimitUnlessAccessibility(2)
        }
        .padding(10)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ScoreboardPanel())
        .overlay(alignment: .top) { Rectangle().fill(board.digits).frame(height: 4) }
        .clipShape(RoundedRectangle(cornerRadius: .appFieldRadius))
    }

    private var standardTile: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.appLabel.weight(.semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.appMicro.weight(.semibold))
                    .tracking(1.2)
                    .foregroundColor(.appTextSecondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.appMicro.weight(.semibold))
                    .foregroundColor(.appTextTertiary)
            }
            Text(value)
                .font(.appHeadline.weight(.bold))
                .foregroundColor(.appTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(subtext)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, .appCardInsetH)
        .padding(.vertical, .appCardInsetV)
        .background(Color.appCard)
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .stroke(Color.appSeparator, lineWidth: .appHairline)
        )
        .cornerRadius(.appCardRadius)
        .themeCardHardShadow()   // tuile Ma journée : carte de premier niveau
    }
}

// MARK: - Domain Grid 2×2
struct DashboardDomainGrid: View {
    let dash: DashboardData
    let hrv: HealthNormalItem?          // normale « hrv » de /api/health/today
    /// Même règle que la streak et l'alerte « semaine en jeu » (weekly_streaks.py, cible 5).
    let streak: StreakResponse?
    let budgetStatus: BudgetStatus?
    var onOpenSession: (() -> Void)? = nil
    var onOpenHealth:  (() -> Void)? = nil
    var onOpenNutrition: () -> Void

    // Build 10 — finances masquées par défaut (téléphone posé en salle) ; œil ≥ 44 pt ;
    // remasquées dès que l'app quitte le premier plan.
    @State private var financeRevealed = false
    @Environment(\.scenePhase) private var scenePhase

    /// « x / 5 jours actifs » ; « — » tant que la streak n'est pas chargée (build 8).
    static func trainingValue(_ streak: StreakResponse?) -> String {
        guard let s = streak else { return "—" }
        return "\(s.currentWeek.daysActive) / \(s.weeklyTarget) jours actifs"
    }

    // Nutrition — règle anti-fantôme : "0 / —" si cible nil, jamais un chiffre inventé.
    private var nutritionValue: String {
        let consumed = Int(dash.nutritionTotals.calories ?? 0)
        if let tc = dash.targetCalories { return "\(consumed) / \(tc)" }
        return "\(consumed) / —"
    }
    private var nutritionSubtext: String {
        let consumed = Int(dash.nutritionTotals.calories ?? 0)
        if consumed == 0 { return "Aucun repas loggé" }
        if let tc = dash.targetCalories {
            let remaining = max(0, tc - consumed)
            return "\(remaining) kcal restants"
        }
        return "Cible non configurée"
    }

    // Récupération — textes du serveur (lot 5g) : value_text + status_text de la normale HRV.
    static func recoveryValue(_ hrv: HealthNormalItem?) -> String { "HRV \(hrv?.valueText ?? "—")" }
    static func recoverySubtext(_ hrv: HealthNormalItem?) -> String { hrv?.statusText ?? "—" }

    // Finances — état vide honnête si budgetStatus nil. Formatage AU SITE d'affichage.
    static func financeText(cents: Int?, revealed: Bool) -> String {
        guard let cents else { return "—" }
        return revealed ? BudgetFormat.dollars(cents) : "•••• $"
    }
    private var financeSubtext: String {
        guard let bs = budgetStatus else { return "Budget indisponible" }
        return "Paie dans \(bs.daysToNextPayday) j"
    }

    var body: some View {
        windowed
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { financeRevealed = false }
            }
    }

    /// Lecteur : la grille dans une fenêtre « Ma journée » (l'en-tête de section s'efface) ; sinon inchangée.
    @ViewBuilder private var windowed: some View {
        if AppTheme.shared.identity.hasWindowBar {
            grid.padding(8).glassCard(windowTitle: "Ma journée")
        } else {
            grid
        }
    }

    private var grid: some View {
        VStack(spacing: .appCardSpacing) {
            AccessibilityStack(spacing: .appCardSpacing) {
                Button { onOpenSession?() } label: {
                    DomainTile(
                        icon: "dumbbell.fill",
                        title: "ENTRAÎNEMENT",
                        value: Self.trainingValue(streak),
                        subtext: "Cette semaine",
                        tint: Color.domainAccent(.training)
                    )
                }
                .buttonStyle(.plain)

                Button(action: onOpenNutrition) {
                    DomainTile(
                        icon: "fork.knife",
                        title: "NUTRITION",
                        value: nutritionValue,
                        subtext: nutritionSubtext,
                        tint: Color.domainAccent(.nutrition)
                    )
                }
                .buttonStyle(.plain)
            }
            AccessibilityStack(spacing: .appCardSpacing) {
                Button { onOpenHealth?() } label: {
                    DomainTile(
                        icon: "heart.text.square.fill",
                        title: "RÉCUPÉRATION",
                        value: Self.recoveryValue(hrv),
                        subtext: Self.recoverySubtext(hrv),
                        tint: Color.domainAccent(.recovery)
                    )
                }
                .buttonStyle(.plain)

                NavigationLink { BudgetView() } label: {
                    DomainTile(
                        icon: "dollarsign.circle.fill",
                        title: "FINANCES",
                        value: Self.financeText(cents: budgetStatus?.totalVariableCents, revealed: financeRevealed),
                        subtext: financeSubtext,
                        tint: Color.domainAccent(.finance)
                    )
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottomTrailing) {
                    if budgetStatus != nil {
                        Button { financeRevealed.toggle() } label: {
                            Image(systemName: financeRevealed ? "eye.slash" : "eye")
                                .font(.appLabel.weight(.semibold))
                                .foregroundColor(.appTextSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(financeRevealed ? "Masquer le montant" : "Afficher le montant")
                    }
                }
            }
        }
    }
}
