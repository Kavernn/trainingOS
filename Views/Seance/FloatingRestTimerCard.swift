import SwiftUI

struct FloatingRestTimerCard: View {
    @ObservedObject private var timer = RestTimerManager.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isCompact = false
    var onExpand: () -> Void = {}

    var body: some View {
        TimelineView(.periodic(from: timer.startDate ?? .now, by: 1)) { ctx in
            let remaining = timer.remaining(at: ctx.date)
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
                                Text(Self.formatTime(remaining))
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
                    Text(Self.formatTime(remaining))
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
                            .foregroundColor(ringColor)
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
                            .foregroundColor(ringColor)
                            .frame(minWidth: 52, minHeight: 44)
                            .background(Color.appSurfaceInset)
                            .cornerRadius(14)
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appSeparator, lineWidth: .appHairline))
                    }
                    .accessibilityLabel("Ajouter 30 secondes de repos")

                    Button { timer.reset() } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.appBody.weight(.semibold))
                            .foregroundColor(Color.appTextSecondary)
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
                        .foregroundColor(Color.appOnSurface)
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

    static func formatTime(_ s: Int) -> String {
        "\(s / 60):\(String(format: "%02d", s % 60))"
    }

    private func restAccessibilityValue(_ seconds: Int) -> String {
        let state = seconds == 0 ? "Terminé" : (timer.isRunning ? "En cours" : "En pause")
        return "\(seconds / 60) minutes, \(seconds % 60) secondes, \(state)"
    }
}

// MARK: - Lecteur : afficheur LCD de la séance (ThemeIdentity.sessionDisplay .lcdPlayer)

/// Afficheur LCD + barre de transport, en haut de la séance en liste. N'affiche que des valeurs déjà connues de
/// l'écran (repos : RestTimerManager ; sinon durée de séance : chrono) ; chaque bouton appelle une action existante
/// de la séance, absente → bouton absent. Spectre animé seulement pendant le repos ; défilement, spectre et
/// clignotement de « PAUSE » coupés par Réduire les animations (et l'horloge figée de la galerie).
struct LecteurPlayerView: View {
    struct Transport: Identifiable {
        /// Libellé du lecteur d'écran (unique dans la barre).
        let id: String
        let systemImage: String
        /// Libellé affiché par le tableau de pointage (RECUL, TEMPS MORT, REPRISE ▶, FIN).
        var play = ""
        var accent = false
        var disabled = false
        let action: () -> Void
    }

    let title: String
    let marquee: String
    let done: Int
    let total: Int
    @ObservedObject var chrono: WorkoutChronoViewModel
    let transport: [Transport]
    @ObservedObject private var timer = RestTimerManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var still: Bool { reduceMotion || DisplayClock.isFrozen }
    private static func lcdFont(_ size: CGFloat) -> Font {
        AppTheme.shared.identity.numberFont?.font(size: size, weight: .regular) ?? .system(size: size, design: .monospaced)
    }

    var body: some View {
        VStack(spacing: 8) {
            readout
            progressBar
            if !transport.isEmpty { transportBar }
        }
        .padding(8)
        .glassCard(windowTitle: title)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var readout: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let resting = timer.isVisible
            let time = resting ? FloatingRestTimerCard.formatTime(timer.remaining(at: ctx.date)) : chrono.formattedElapsed
            let paused = resting && !timer.isRunning && !timer.isFinished
            let label = resting ? (paused ? "PAUSE" : "REPOS") : "SÉANCE"
            let blinkOff = paused && !still && Int(ctx.date.timeIntervalSinceReferenceDate) % 2 == 0
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .lastTextBaseline) {
                    Text(time)
                        .font(Self.lcdFont(40))
                        .foregroundColor(.appTextPrimary)
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(label)
                        .font(Self.lcdFont(12))
                        .foregroundColor(.accentOnSurface)
                        .opacity(blinkOff ? 0.2 : 1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(resting ? (paused ? "Repos en pause" : "Repos") : "Durée de la séance")
                .accessibilityValue(time)
                Text(marquee)
                    .font(Self.lcdFont(13))
                    .foregroundColor(.appTextSecondary)
                    .lineLimit(1)
                    .themeMarquee()
                if let colors = AppTheme.shared.identity.restSpectrum {
                    RestSpectrumView(colors: colors, animated: timer.isRunning && !still)
                }
            }
        }
    }

    private var progressBar: some View {
        let fraction = total > 0 ? CGFloat(min(done, total)) / CGFloat(total) : 0
        return Rectangle()
            .fill(Color.appSurfaceInset)
            .frame(height: 8)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.appTextPrimary)
                    .scaleEffect(x: fraction, y: 1, anchor: .leading)
            }
            .accessibilityElement()
            .accessibilityLabel("Progression de la séance")
            .accessibilityValue("\(done) exercice\(done > 1 ? "s" : "") sur \(total)")
    }

    private var transportBar: some View {
        let button = AppTheme.shared.identity.button
        return HStack(spacing: 6) {
            ForEach(transport) { t in
                Button(action: t.action) {
                    Image(systemName: t.systemImage)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(t.accent ? Color.onAccent : (button.ink ?? Color.onAccent))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { Self.fill(accent: t.accent) }
                        .clipShape(RoundedRectangle(cornerRadius: button.radius ?? 3))
                        .contentShape(Rectangle())
                }
                .buttonStyle(SpringButtonStyle(bevel: button.bevel, bevelRadius: button.radius ?? 3))
                .disabled(t.disabled)
                .opacity(t.disabled ? 0.45 : 1)
                .accessibilityLabel(t.id)
            }
        }
    }

    /// Remplissage du bouton du thème (dégradé, couleur ou accent) ; le bouton du repos prend l'accent.
    @ViewBuilder private static func fill(accent: Bool) -> some View {
        if accent {
            Color.forge
        } else {
            switch AppTheme.shared.identity.button.fill {
            case .accent: Color.forge
            case .color(let c): c
            case .gradient(let g): g.linear
            }
        }
    }
}


// MARK: - Altitude : tableau de pointage de la séance (ThemeIdentity.sessionDisplay .scoreboard)

/// Panneau du tableau (ThemeScoreboard) : fond sombre, bord 2 pt.
struct ScoreboardPanel: ViewModifier {
    var border: Color? = nil
    var borderWidth: CGFloat = 2
    func body(content: Content) -> some View {
        if let board = AppTheme.shared.identity.scoreboard {
            content
                .background(board.panel)
                .overlay(RoundedRectangle(cornerRadius: .appFieldRadius).strokeBorder(border ?? board.border, lineWidth: borderWidth))
                .clipShape(RoundedRectangle(cornerRadius: .appFieldRadius))
        } else {
            content
        }
    }
}

/// Séance en tableau de pointage : mêmes valeurs et mêmes actions que LecteurPlayerView. Deux-points, « TEMPS MORT »
/// et ligne défilante immobiles sous Réduire les animations (ou horloge figée de la galerie).
struct ScoreboardSessionView: View {
    let title: String
    /// Numéro de la série en cours ; nil = colonne masquée.
    let setNumber: Int?
    let ticker: String
    let done: Int
    let total: Int
    @ObservedObject var chrono: WorkoutChronoViewModel
    let transport: [LecteurPlayerView.Transport]
    let board: ThemeScoreboard
    @ObservedObject private var timer = RestTimerManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var still: Bool { reduceMotion || DisplayClock.isFrozen }

    var body: some View {
        VStack(spacing: 8) {
            readout
            if total > 0 { ScoreboardField(done: done, total: total, board: board) }
            if !transport.isEmpty { transportBar }
        }
        .padding(8)
        .glassCard(windowTitle: title)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var readout: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let resting = timer.isVisible
            let time = resting ? FloatingRestTimerCard.formatTime(timer.remaining(at: ctx.date)) : chrono.formattedElapsed
            let paused = resting && !timer.isRunning && !timer.isFinished
            let dark = !still && Int(ctx.date.timeIntervalSinceReferenceDate * 2) % 2 == 1
            let label = resting ? (paused ? "TEMPS MORT · PAUSE" : "TEMPS MORT") : "SÉANCE"
            VStack(spacing: 4) {
                ThemeTeamMark(size: 28)
                HStack(alignment: .center, spacing: 8) {
                    side("SÉRIE", setNumber)
                    Spacer(minLength: 0)
                    Self.clock(time, colonHidden: dark && resting && timer.isRunning)
                        .font(.themeNumber(44))
                        .foregroundColor(board.digits)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .accessibilityLabel(resting ? (paused ? "Repos en pause" : "Repos") : "Durée de la séance")
                        .accessibilityValue(time)
                    Spacer(minLength: 0)
                    side("À FAIRE", total > 0 ? max(0, total - done) : nil)
                }
                Text(label)
                    .font(Self.labelFont(14, .heavy))
                    .tracking(1)
                    .foregroundColor(board.digits)
                    .opacity(dark && resting && timer.isRunning ? 0 : 1)
                    .accessibilityHidden(true)
                Text(ticker)
                    .font(Self.labelFont(14, .semibold))
                    .foregroundColor(.appTextSecondary)
                    .lineLimit(1)
                    .themeMarquee(always: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .modifier(ScoreboardPanel())
        }
    }

    /// Même largeur deux-points allumés ou éteints : caractère transparent, jamais retiré.
    static func clock(_ time: String, colonHidden: Bool) -> Text {
        var text = AttributedString(time)
        if colonHidden {
            for range in text.characters.indices where text.characters[range] == ":" {
                text[range..<text.characters.index(after: range)].foregroundColor = .clear
            }
        }
        return Text(text)
    }

    /// Libellé du tableau : police des titres ; 800 = celle de la bande de maillot.
    static func labelFont(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        if weight == .heavy, case .jerseyBand(let band) = AppTheme.shared.identity.cardChrome {
            return band.titleFont.font(size: size, weight: weight, relativeTo: .caption)
        }
        return (AppTheme.shared.identity.titleFont ?? .system(.default)).font(size: size, weight: weight, relativeTo: .caption)
    }

    @ViewBuilder private func side(_ label: String, _ value: Int?) -> some View {
        VStack(spacing: 2) {
            if let value {
                Text(label).font(Self.labelFont(12, .bold)).foregroundColor(.appTextSecondary).lineLimit(1)
                Text("\(value)").font(.themeNumber(22)).foregroundColor(.appTextPrimary)
            }
        }
        .frame(minWidth: 48)
        .pixelTypeCap()
        .accessibilityElement(children: .combine)
    }

    private var transportBar: some View {
        AccessibilityStack(spacing: 6) {
            ForEach(transport) { t in
                Button(action: t.action) {
                    Text(t.play)
                        .font(Self.labelFont(16, .bold))
                        .multilineTextAlignment(.center)
                        .foregroundColor(t.accent ? board.digitsInk : board.secondaryInk)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(t.accent ? board.digits : board.secondaryFill)
                        .overlay(RoundedRectangle(cornerRadius: .appFieldRadius)
                            .strokeBorder(t.accent ? board.digits : board.secondaryBorder, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: .appFieldRadius))
                        .contentShape(Rectangle())
                }
                .buttonStyle(SpringButtonStyle())
                .disabled(t.disabled)
                .opacity(t.disabled ? 0.45 : 1)
                .accessibilityLabel(t.id)
            }
        }
    }
}

/// Progression de la séance en terrain : zone orange au départ, ligne tous les 10 %, ligne de 50 (`midfield`), ballon à la
/// position, zone des buts rayée au bout. Dessiné seulement si `total` > 0.
struct ScoreboardField: View {
    let done: Int
    let total: Int
    let board: ThemeScoreboard

    /// Part de la séance faite (0 à 1).
    static func fraction(done: Int, total: Int) -> CGFloat {
        total > 0 ? CGFloat(min(max(done, 0), total)) / CGFloat(total) : 0
    }

    var body: some View {
        Canvas { ctx, size in
            let zone = size.width * 0.08
            let play = size.width - zone * 2
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(board.field))
            ctx.fill(Path(CGRect(x: 0, y: 0, width: zone, height: size.height)), with: .color(board.digits))
            for i in 0...10 {
                let mid = i == 5
                let width: CGFloat = mid ? 3 : 1
                ctx.fill(Path(CGRect(x: zone + play * CGFloat(i) / 10 - width / 2, y: 0, width: width, height: size.height)),
                         with: .color(mid ? board.midfield : board.line))
            }
            // Zone des buts : rayures obliques orange et marine.
            var goal = ctx
            goal.clip(to: Path(CGRect(x: size.width - zone, y: 0, width: zone, height: size.height)))
            goal.fill(Path(CGRect(x: size.width - zone, y: 0, width: zone, height: size.height)), with: .color(board.digitsInk))
            var x = size.width - zone - size.height
            while x < size.width {
                goal.fill(Path { $0.addLines([CGPoint(x: x, y: size.height), CGPoint(x: x + size.height, y: 0),
                                              CGPoint(x: x + size.height + 5, y: 0), CGPoint(x: x + 5, y: size.height)]) }, with: .color(board.digits))
                x += 10
            }
            // Ballon : ovale orange cerné de marine (visible aussi sur la ligne de 50 et les zones), couture blanche.
            let center = CGPoint(x: zone + play * Self.fraction(done: done, total: total), y: size.height / 2)
            let ball = CGRect(x: center.x - 11, y: center.y - 7, width: 22, height: 14)
            ctx.fill(Path(ellipseIn: ball.insetBy(dx: -2, dy: -2)), with: .color(board.digitsInk))
            ctx.fill(Path(ellipseIn: ball), with: .color(board.digits))
            ctx.fill(Path(CGRect(x: center.x - 5, y: center.y - 0.75, width: 10, height: 1.5)), with: .color(board.line))
        }
        .frame(height: 24)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .accessibilityElement()
        .accessibilityLabel("Progression de la séance")
        .accessibilityValue("\(done) exercice\(done > 1 ? "s" : "") sur \(total)")
    }
}

/// Playlist (ThemeIdentity.listStyle .playlist) : exercices de la séance numérotés, piste en cours surlignée,
/// prescription du programme à droite. Toucher une piste = même action que les puces de navigation.
struct SessionPlaylistView: View {
    struct Track: Identifiable {
        let id: String          // nom de l'exercice
        let number: Int
        let prescription: String
        let isCurrent: Bool
        let isDone: Bool
        let isSkipped: Bool
    }

    let tracks: [Track]
    let highlight: Color
    let highlightInk: Color
    /// nil = pistes non interactives (aperçu du Dashboard).
    let onSelect: ((String) -> Void)?
    /// Intégrée dans une carte (Dashboard › Maintenant) : ni fenêtre propre ni marge extérieure.
    var embedded = false
    /// Nombre total de pistes annoncé au lecteur d'écran quand `tracks` n'en montre qu'une partie.
    var total: Int? = nil

    private static func font(_ size: CGFloat) -> Font {
        AppTheme.shared.identity.numberFont?.font(size: size, weight: .regular) ?? .system(size: size, design: .monospaced)
    }

    private var gamePlan: Bool { AppTheme.shared.identity.listStyle.isGamePlan }

    var body: some View {
        if embedded {
            list
        } else {
            list
                .padding(8)
                .glassCard(windowTitle: gamePlan ? "Plan de match · \(tracks.count) exercice\(tracks.count > 1 ? "s" : "")"
                           : "Playlist · \(tracks.count) piste\(tracks.count > 1 ? "s" : "")")
                .padding(.horizontal, 16)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(tracks) { t in
                Group {
                    if let onSelect {
                        Button { onSelect(t.id) } label: { row(t) }.buttonStyle(.plain)
                    } else {
                        row(t).accessibilityElement(children: .ignore)
                    }
                }
                .accessibilityLabel("\(gamePlan ? "Exercice" : "Piste") \(t.number) sur \(total ?? tracks.count), \(t.id), \(t.prescription)")
                .accessibilityValue(t.isDone ? "Terminé" : t.isSkipped ? "Sauté" : (t.isCurrent ? "En cours" : "À faire"))
                .accessibilityAddTraits(t.isCurrent ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func row(_ t: Track) -> some View {
        if gamePlan { playRow(t) } else { trackRow(t) }
    }

    /// Plan de match (.gamePlan) : dossard, nom, prescription ; ✓ devant un exercice fait.
    private func playRow(_ t: Track) -> some View {
        let over = t.isDone || t.isSkipped
        return HStack(spacing: 10) {
            Text(String(format: "%02d", t.number))
                .font(Self.font(17))
                .frame(minWidth: 30, alignment: .leading)
            Text("\(t.isDone ? "✓ " : "")\(t.id)")
                .font(.appLabel.weight(t.isCurrent ? .bold : .medium))
                .fixedSize(horizontal: false, vertical: true)
                .strikethrough(t.isSkipped)
            Spacer(minLength: 8)
            Text(t.prescription).font(Self.font(13)).fixedSize()
        }
        .foregroundColor(t.isCurrent ? highlightInk : (over ? Color.appTextMuted : Color.appTextPrimary))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(t.isCurrent ? highlight : Color.clear)
        .contentShape(Rectangle())
    }

    private func trackRow(_ t: Track) -> some View {
        HStack(spacing: 8) {
            Text("\(t.number). \(t.id)\(t.isCurrent ? " ▶" : "")")
                .lineLimitUnlessAccessibility(1)
                .truncationMode(.tail)
                .strikethrough(t.isSkipped)
            Spacer(minLength: 8)
            Text(t.prescription).fixedSize()
        }
        .font(Self.font(13))
        .foregroundColor(t.isCurrent ? highlightInk : (t.isDone || t.isSkipped ? Color.appTextSecondary : Color.appTextPrimary))
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(t.isCurrent ? highlight : Color.clear)
        .contentShape(Rectangle())
    }
}

/// Lecteur : écran LCD encastré (fond de carte, biseau du bouton du thème inversé). Thème sans biseau : fond seul.
struct LCDScreenModifier: ViewModifier {
    func body(content: Content) -> some View {
        let radius = AppTheme.shared.identity.fieldRadius
        content
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appCard, in: RoundedRectangle(cornerRadius: radius))
            .overlay { ThemeBevelView(bevel: AppTheme.shared.identity.button.bevel, pressed: true, cornerRadius: radius) }
    }
}

extension View {
    func lcdScreen() -> some View { modifier(LCDScreenModifier()) }
}

extension Font {
    /// Nom dans une liste numérotée : afficheur du thème (Lecteur) ; plan de match : police de texte, les chiffres seuls
    /// étant en numberFont.
    static func themeListText(_ size: CGFloat) -> Font {
        AppTheme.shared.identity.listStyle.isGamePlan
            ? AppTheme.shared.identity.bodyFont.font(size: size + 1, weight: .medium) : .themeNumber(size)
    }

    /// Chiffres et afficheurs du thème (Lecteur : Share Tech Mono) ; sinon monospace système.
    static func themeNumber(_ size: CGFloat) -> Font {
        AppTheme.shared.identity.numberFont?.font(size: size, weight: .regular) ?? .system(size: size, design: .monospaced)
    }
}
