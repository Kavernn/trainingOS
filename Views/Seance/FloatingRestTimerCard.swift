import SwiftUI

struct FloatingRestTimerCard: View {
    @ObservedObject private var timer = RestTimerManager.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isCompact = false
    var onExpand: () -> Void = {}

    var body: some View {
        TimelineView(.periodic(from: timer.startDate ?? .now, by: 1)) { ctx in
            let elapsed = timer.isRunning ? max(0, ctx.date.timeIntervalSince(timer.startDate ?? .now)) : Double(timer.totalSeconds - timer.remaining)
            let remaining = max(0, timer.totalSeconds - Int(elapsed))
            let progress = timer.totalSeconds > 0 ? Double(remaining) / Double(timer.totalSeconds) : 0
            let ringColor: Color = progress > 0.6 ? .statusGreen : (progress > 0.3 ? .statusOrange : .statusRed)

            Group {
                if timer.isFinished {
                    // Fin de repos : GO lisible à 2 m, prioritaire sur le mode compact ; toucher = fermer.
                    Button(action: dismissAnimated) {
                        Text("GO")
                            .font(.appDisplay)
                            .foregroundColor(Color.onStatusGreen)
                            .frame(maxWidth: .infinity, minHeight: 120)
                            .background(Color.statusGreen)
                            .cornerRadius(16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Repos terminé, fermer")
                } else if isCompact {
                    Button(action: onExpand) {
                        (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))) {
                            HStack(spacing: 8) {
                                Image(systemName: "timer")
                                    .accessibilityHidden(true)
                                Text(remaining == 0 ? "Repos terminé" : (timer.isRunning ? "Repos" : "Repos en pause"))
                                    .font(dynamicTypeSize.isAccessibilitySize ? .body : .appLabel)
                            }
                            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                            HStack(spacing: 12) {
                                Text(formatTime(remaining))
                                    .font(dynamicTypeSize.isAccessibilitySize ? .title2.weight(.bold) : .appHeadline.weight(.bold))
                                    .monospacedDigit()
                                    .fixedSize()
                                Image(systemName: "chevron.up")
                                    .accessibilityHidden(true)
                            }
                        }
                        .foregroundColor(Color.appTextPrimary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Afficher les contrôles du repos")
                    .accessibilityValue(restAccessibilityValue(remaining))
                } else {
                VStack(spacing: 8) {
                // Ligne 1 : chrono + barre de progression horizontale
                VStack(spacing: 4) {
                    Text(formatTime(remaining))
                        .font(dynamicTypeSize.isAccessibilitySize ? .largeTitle.weight(.black) : .system(size: 36, weight: .black, design: .rounded))
                        .foregroundColor(ringColor)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Temps de repos restant")
                        .accessibilityValue(restAccessibilityValue(remaining))

                    if let spectrum = AppTheme.shared.identity.restSpectrum, timer.isRunning, !reduceMotion {
                        RestSpectrumView(colors: spectrum)   // Lecteur
                    }

                    // ponytail: barre horizontale remplace le cercle 160pt d'avant.
                    // Même progress + même ringColor → feedback visuel préservé.
                    // scaleEffect(x: progress, anchor: .leading) évite un GeometryReader
                    // greedy qui bypassait le padding parent.
                    Capsule()
                        .fill(Color.appSurfaceInset)
                        .frame(height: 4)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(ringColor)
                                .frame(height: 4)
                                .scaleEffect(x: max(0, progress), y: 1, anchor: .leading)
                                .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)
                        }
                        .accessibilityHidden(true)
                }

                // Ligne 2 : contrôles alignés — ±10s toujours visibles (évite
                // le layout jump entre running / pausé).
                LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                          ? [GridItem(.adaptive(minimum: 90), spacing: 8)]
                          : Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                    Button {
                        timer.adjust(by: -10)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text("−10s")
                            .font(dynamicTypeSize.isAccessibilitySize ? .caption.weight(.semibold) : .appLabel.weight(.semibold))
                            .foregroundColor(ringColor.opacity(0.85))
                            .frame(minWidth: 52, minHeight: 44)
                            .background(Color.appSurfaceInset)
                            .cornerRadius(14)
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appSeparator, lineWidth: .appHairline))
                    }
                    .accessibilityLabel("Retirer 10 secondes de repos")

                    Button {
                        timer.adjust(by: 30)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text("+30s")
                            .font(dynamicTypeSize.isAccessibilitySize ? .caption.weight(.semibold) : .appLabel.weight(.semibold))
                            .foregroundColor(ringColor.opacity(0.85))
                            .frame(minWidth: 52, minHeight: 44)
                            .background(Color.appSurfaceInset)
                            .cornerRadius(14)
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appSeparator, lineWidth: .appHairline))
                    }
                    .accessibilityLabel("Ajouter 30 secondes de repos")

                    Button { timer.reset() } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.appBody.weight(.semibold))
                            .foregroundColor(Color.appOnSurface.opacity(0.55))
                            .frame(width: 44, height: 44)
                            .background(Color.appSurfaceInset)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Réinitialiser le repos")

                    Button {
                        if timer.isRunning { timer.stop() } else { timer.resume() }
                    } label: {
                        Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(Color.onAccent)
                            .frame(width: 48, height: 48)
                            .background(ringColor)
                            .clipShape(Circle())
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: timer.isRunning)
                    .accessibilityLabel(timer.isRunning ? "Mettre le repos en pause" : "Reprendre le repos")

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82)) {
                            timer.dismiss()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "forward.end.fill")
                                .font(.appCaption.weight(.bold))
                            Text("Passer")
                                .font(dynamicTypeSize.isAccessibilitySize ? .caption.weight(.semibold) : .appLabel.weight(.semibold))
                                .lineLimit(1).minimumScaleFactor(0.6)   // jamais « Pass / er » sur deux lignes
                        }
                        .foregroundColor(Color.appOnSurface.opacity(0.7))
                        .frame(minWidth: 52, minHeight: 44)
                        .padding(.horizontal, 8)
                        .background(Color.appSurfaceInset)
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appSeparator, lineWidth: .appHairline))
                    }
                    .accessibilityLabel("Passer le repos")
                }
                // ponytail: override .tint(theme.accent) racine (ContentView L80)
                // qui projetait un halo orange sur chaque bouton via le style auto iOS 26.
                .buttonStyle(.plain)
                }
                }
            }
            // Fermeture auto 5 s après la fin. Annulée si une nouvelle série relance le repos (isFinished repasse à false).
            .task(id: timer.isFinished) {
                guard timer.isFinished else { return }
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, timer.isFinished else { return }
                dismissAnimated()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            // ponytail: containerRelativeFrame lit la largeur du container ambiant
            // (ScrollView bornée à l'écran) au lieu de proposer ∞ au safeAreaInset,
            // ce qui étirait la ScrollView (cf. régression chantier B).
            .containerRelativeFrame(.horizontal) { length, _ in length - 32 }
            .background(Color.appCard)
            .cornerRadius(20)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.appSeparatorStrong, lineWidth: .appHairline)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
        }
    }

    private func dismissAnimated() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82)) {
            timer.dismiss()
        }
    }

    private func formatTime(_ s: Int) -> String {
        "\(s / 60):\(String(format: "%02d", s % 60))"
    }

    private func restAccessibilityValue(_ seconds: Int) -> String {
        let state = seconds == 0 ? "Terminé" : (timer.isRunning ? "En cours" : "En pause")
        return "\(seconds / 60) minutes, \(seconds % 60) secondes, \(state)"
    }
}
