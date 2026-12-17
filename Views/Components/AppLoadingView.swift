import SwiftUI

struct AppLoadingView: View {
    var color: Color = Color.forge
    var scale: CGFloat = 1.3

    var body: some View {
        if case .lcd(let labelFont) = AppTheme.shared.identity.readouts {
            // Afficheur LCD : indicateur système (suit Réduire les animations) + libellé court.
            HStack(spacing: 10) {
                ProgressView().tint(Color.appTextPrimary)
                Text("CHARGEMENT")
                    .font(labelFont.font(size: 11, weight: .regular, relativeTo: .caption2))
                    .foregroundColor(Color.appTextPrimary)
                    .fixedSize()
            }
            .padding(.horizontal, 6)
            .lcdScreen()
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Chargement")
        } else {
            ProgressView()
                .tint(color)
                .scaleEffect(scale)
        }
    }
}
