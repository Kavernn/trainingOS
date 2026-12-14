import SwiftUI

/// Régularités des tentations (GET /api/war_room/patterns), affichées dans l'historique des tentations
/// seulement si le critère serveur est atteint (enough_data). L'onglet Patterns a été retiré.
struct PatternInsightRow: View {
    let insight: WarRoomInsight

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(insight.title.uppercased(), systemImage: Self.icon(insight.type))
                .font(.appCaption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(Color.accentOnSurface)
            Text(insight.body)
                .font(.appBody.weight(.semibold))
                .foregroundStyle(Color.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = insight.detail, !detail.isEmpty {
                Text(detail)
                    .font(.appCaption)
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    static func icon(_ type: String) -> String {
        switch type {
        case "context_dominant":    return "chart.pie.fill"
        case "workout_correlation": return "figure.strengthtraining.traditional"
        case "pss_correlation":     return "brain.head.profile"
        case "time_pattern":        return "clock.fill"
        case "intensity":           return "flame.fill"
        default:                    return "waveform.path.ecg"
        }
    }
}
