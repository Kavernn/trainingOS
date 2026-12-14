import SwiftUI

/// En-tête de section overline — signature unique pour structurer la lecture.
/// Texte uppercase tracké + trailing ViewBuilder libre (Badge count, action
/// button, chevron…).
///
/// Livré pour Lot D2+ (les tabs Aujourd'hui / Semaine / Structure introduisent
/// des sections nommées). Non-consommé en D1.
struct AppSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.cardWindowTitle) private var windowTitle

    init(title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        // Titre déjà porté par la barre de fenêtre de la carte (Lecteur) : seul l'accessoire reste.
        if windowTitle == title {
            if Trailing.self != EmptyView.self {
                HStack(spacing: 8) { Spacer(); trailing() }.padding(.bottom, 8)
            }
        } else {
            header
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.appCaption.weight(.bold))
                .tracking(1.5)
                .textCase(.uppercase)
                .foregroundColor(.appTextSecondary)
            Spacer()
            trailing()
        }
        .padding(.bottom, 8)
    }
}

extension AppSectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = { EmptyView() }
    }
}
