import SwiftUI

// MARK: - Readiness Chip

struct ReadinessChip: View {
    let score: Double
    let label: String
    let color: String

    private var swiftColor: Color {
        switch color {
        case "green":  return Color.appSuccess
        case "yellow": return Color.statusYellow
        case "orange": return Color.statusOrange
        case "red":    return Color.appDanger
        default:       return .gray
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "bolt.heart.fill")
                .font(.system(size: 10))
                .foregroundColor(swiftColor)
            Text("READINESS")
                .font(.appMicro.weight(.bold)).tracking(1)
                .foregroundColor(Color.appTextSecondary)
            Text(String(format: "%.1f", score))
                .font(.system(size: 11, weight: .black, design: .monospaced))
                .foregroundColor(swiftColor)
            Text("· \(label)")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(swiftColor)
            Spacer()
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Start Session Banner

struct StartSessionBanner: View {
    let onStart: () -> Void
    @State private var pressed = false

    var body: some View {
        Button(action: {
            triggerNotificationFeedback(.success)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { onStart() }
        }) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: .appPillRadius)
                        .fill(Color.forge)
                        .frame(width: 40, height: 40)
                    Image(systemName: "play.fill")
                        .font(.appBody.weight(.bold))
                        .foregroundColor(Color.onAccent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Commencer la séance")
                        .font(.appBody.weight(.bold))
                        .foregroundColor(.appTextPrimary)
                    Text("Le chrono démarre maintenant")
                        .font(.appCaption)
                        .foregroundColor(Color.appTextMuted)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(Color.appTextMuted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.appSurfaceInset.opacity(0.72))
            .cornerRadius(12)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.forge.opacity(0.32), lineWidth: .appHairline)
            )
        }
        .buttonStyle(SpringButtonStyle(scale: 0.97))
    }
}
