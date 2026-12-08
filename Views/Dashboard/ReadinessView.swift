import SwiftUI

// MARK: - Compact badge (shown on TodayCard above the button)

struct ReadinessBadge: View {
    let readiness: ReadinessResponse?
    var cap: EffortCap = .none   // ponytail: conservé pour signature (a11y label cap-aware)

    // Verdict brut, aligné sur DashboardReadinessHero — jamais cap-aware ici.
    private var dotColor: Color {
        switch readiness?.verdict {
        case "go":       return .statusGreen
        case "moderate": return .statusYellow
        case "rest":     return .statusOrange
        default:         return .gray
        }
    }

    private var a11yLabel: String {
        guard let r = readiness else { return "Readiness indisponible" }
        return "Readiness : \(label(r)), score \(r.score.map { "\($0)" } ?? "indisponible"). \(r.why ?? "")"
    }

    // Label a11y = mention explicite du cap quand il downgrade (info accessible non
    // visible dans le dot). Conservé pour VoiceOver malgré le dot verdict-brut.
    private func label(_ r: ReadinessResponse) -> String {
        switch cap {
        case .rest:                             return "Repos actif"
        case .moderate where r.verdict == "go": return "Modère (signal repos)"
        default:                                return r.verdictLabel
        }
    }

    var body: some View {
        Circle()
            .fill(dotColor)
            .frame(width: 7, height: 7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(a11yLabel)
    }
}
