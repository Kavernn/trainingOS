import SwiftUI

// MARK: - PrimaryButton
/// Bouton CTA réutilisable — remplace tous les patterns inline filled/destructive/outlined/ghost
struct PrimaryButton: View {

    let title: String
    var icon: String? = nil
    var style: Style = .filled
    var size: Size = .large
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Style {
        case filled      // Color.forge background, texte blanc
        case outlined    // border Color.forge, texte Color.forge
        case destructive // fond danger, texte onDanger
        case ghost       // texte seul, Color.forge
    }

    enum Size {
        case large   // hauteur ~56pt, padding vertical 16pt
        case medium  // hauteur ~44pt, padding vertical 12pt
        case small   // hauteur ~36pt, padding vertical 8pt
    }

    // MARK: - Body

    var body: some View {
        Button(role: style == .destructive ? .destructive : nil, action: handleTap) {
            buttonLabel
                .frame(maxWidth: size == .small ? nil : .infinity)
                .frame(minWidth: 44, minHeight: max(44, visualHeight))
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .background(backgroundFill)
                .foregroundColor(foregroundColor)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(borderOverlay)
                .modifier(FilledEffects(style: isDisabled ? .outlined : style, button: themeButton, cornerRadius: cornerRadius))
        }
        .buttonStyle(SpringButtonStyle(scale: isDisabled || isLoading ? 1.0 : 0.97,
                                       bevel: style == .filled && !isDisabled ? themeButton.bevel : nil, bevelRadius: cornerRadius))
        // Désactivé : contour text2, fond transparent, texte text2 — distingué par la forme, jamais par une opacité.
        .disabled(isDisabled || isLoading)
        .frame(minWidth: size == .small ? 44 : nil, minHeight: 44)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(isLoading ? "Chargement en cours" : "")
    }

    // MARK: - Label

    @ViewBuilder
    private var buttonLabel: some View {
        Group {
            if isLoading {
                ProgressView()
                    .tint(style == .ghost || style == .outlined ? Color.forge : AppTheme.shared.onAccent)
                    .scaleEffect(0.9)
            } else {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(buttonFont)
                    }
                    if !title.isEmpty {
                        titleText
                            .font(buttonFont)
                            .lineLimit(nil)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, size == .small ? 16 : 0)
    }

    /// Libellé du thème ; Gameboy : préfixe « ▶ » qui clignote (0,5 s), fixe sous Réduire les animations
    /// ou horloge figée (galerie).
    @ViewBuilder
    private var titleText: some View {
        let shown = themeButton.displayTitle(title)
        if themeButton.blinkingPrefix, !themeButton.labelPrefix.isEmpty, !reduceMotion, !DisplayClock.isFrozen {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let on = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
                Text(themeButton.labelPrefix).foregroundColor(on ? nil : .clear)
                    + Text(String(shown.dropFirst(themeButton.labelPrefix.count)))
            }
        } else {
            Text(shown)
        }
    }

    // MARK: - Styling

    @ViewBuilder
    private var backgroundFill: some View {
        if isDisabled {
            Color.clear
        } else {
        switch style {
        case .filled:
            switch themeButton.fill {
            case .accent:
                RoundedRectangle(cornerRadius: cornerRadius).fill(Color.forge)
            case .color(let color):
                RoundedRectangle(cornerRadius: cornerRadius).fill(color)
            case .gradient(let gradient):
                RoundedRectangle(cornerRadius: cornerRadius).fill(gradient.linear)
            }
        case .destructive:
            RoundedRectangle(cornerRadius: cornerRadius).fill(Color.appDanger)
        case .outlined, .ghost:
            Color.clear
        }
        }
    }

    @ViewBuilder
    private var borderOverlay: some View {
        if isDisabled {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(Color.appTextDisabled, lineWidth: 1.5)
        } else if style == .outlined {
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(Color.forge, lineWidth: 1.5)
        } else if style == .filled, let border = themeButton.border {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(border.color, lineWidth: border.width)
        }
    }

    private var foregroundColor: Color {
        if isDisabled { return .appTextDisabled }
        switch style {
        case .filled:      return themeButton.ink ?? AppTheme.shared.onAccent
        case .destructive: return .onDanger
        case .outlined, .ghost: return Color.forge
        }
    }

    private var themeButton: ThemeButton { AppTheme.shared.identity.button }

    private var cornerRadius: CGFloat {
        if let radius = themeButton.radius { return radius }
        switch size {
        case .large:  return 14
        case .medium: return 12
        case .small:  return 10
        }
    }

    private var verticalPadding: CGFloat {
        switch size {
        case .large:  return 16
        case .medium: return 12
        case .small:  return 8
        }
    }

    private var visualHeight: CGFloat {
        switch size {
        case .large:  return 56
        case .medium: return 44
        case .small:  return 36
        }
    }

    private var buttonFont: Font {
        switch size {
        case .large:  return .body.weight(.semibold)
        case .medium: return .body.weight(.semibold)
        case .small:  return .subheadline.weight(.semibold)
        }
    }

    // MARK: - Helpers

    private var accessibilityTitle: String {
        title.isEmpty ? (icon ?? "Action") : title
    }

    private func handleTap() {
        guard !isDisabled, !isLoading else { return }
#if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
#endif
        action()
    }
}

/// Halo et ombre dure du style plein (ThemeButton) ; rien pour les autres styles ni sans réglage.
private struct FilledEffects: ViewModifier {
    let style: PrimaryButton.Style
    let button: ThemeButton
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if style == .filled, button.halo != nil || button.hardShadow != nil {
            content
                .background { ThemeHardShadowShape(shadow: button.hardShadow, cornerRadius: cornerRadius) }
                .shadow(color: button.halo?.color ?? .clear, radius: button.halo?.radius ?? 0)
        } else {
            content
        }
    }
}

// MARK: - Preview

#Preview("PrimaryButton — tous les états") {
    ScrollView {
        VStack(spacing: 20) {

            Group {
                Text("FILLED").font(.caption).foregroundColor(Color.appTextSecondary)

                PrimaryButton(title: "Logger la récupération", icon: "moon.fill", action: {})
                PrimaryButton(title: "Chargement…", isLoading: true, action: {})
                PrimaryButton(title: "Désactivé", isDisabled: true, action: {})
            }

            Divider().background(Color.white.opacity(0.1))

            Group {
                Text("DESTRUCTIVE").font(.caption).foregroundColor(Color.appTextSecondary)

                PrimaryButton(title: "Supprimer la séance", icon: "trash.fill",
                              style: .destructive, action: {})
                PrimaryButton(title: "Enregistrer HIIT", icon: "bolt.fill",
                              style: .destructive, isLoading: true, action: {})
                PrimaryButton(title: "Supprimer", style: .destructive,
                              isDisabled: true, action: {})
            }

            Divider().background(Color.white.opacity(0.1))

            Group {
                Text("OUTLINED").font(.caption).foregroundColor(Color.appTextSecondary)

                PrimaryButton(title: "Remplir depuis Apple Santé",
                              icon: "heart.text.square.fill",
                              style: .outlined, action: {})
                PrimaryButton(title: "Voir tout", style: .outlined,
                              size: .medium, action: {})
            }

            Divider().background(Color.white.opacity(0.1))

            Group {
                Text("GHOST").font(.caption).foregroundColor(Color.appTextSecondary)

                PrimaryButton(title: "Annuler", style: .ghost, size: .medium, action: {})
                PrimaryButton(title: "Plus de détails", icon: "plus.circle",
                              style: .ghost, size: .small, action: {})
            }

            Divider().background(Color.white.opacity(0.1))

            Group {
                Text("SIZES").font(.caption).foregroundColor(Color.appTextSecondary)

                PrimaryButton(title: "Large (56pt)", size: .large, action: {})
                PrimaryButton(title: "Medium (44pt)", size: .medium, action: {})

                HStack {
                    PrimaryButton(title: "Small", size: .small, action: {})
                    PrimaryButton(title: "Small icon", icon: "plus",
                                  size: .small, action: {})
                    PrimaryButton(title: "Disabled small", size: .small,
                                  isDisabled: true, action: {})
                }
            }
        }
        .padding(20)
    }
    .background(Color.appBg)
    .preferredColorScheme(.dark)
}
