import SwiftUI
import UIKit

// Hero State — salutation (locale) + anneau, verdict, HRV, sommeil et phrase, tous rédigés
// par le serveur (lot 5f C5) : section recovery et normales de /api/health/today, message du
// brief. Mêmes textes que l'écran Santé ; aucun calcul ni texte de valeur local.

struct DashboardHeroState: View {
    @AppStorage(HeroMoodPreference.storageKey) private var heroMoodRawValue = HeroMoodPreference.currentRawValue

    let recovery: HealthTodayRecovery?
    let hrv: HealthNormalItem?           // normale « hrv » : value_text + status_text
    let sleep: HealthNormalItem?         // normale « sleep_hours »
    let message: String?                 // brief.message
    let offlineLabel: String?            // « Données d'hier — hors ligne » (cache d'un autre jour)
    let weeklyStreak: Int
    let userName: String?
    var onRingTap: () -> Void = {}
    var onCheckIn: () -> Void = {}

    /// Récupération reçue mais sans score (aucun signal du jour) → invitation au check-in.
    static func needsCheckIn(_ recovery: HealthTodayRecovery?) -> Bool {
        recovery != nil && recovery?.score == nil
    }

    // MARK: Salutation
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: DisplayClock.now)
        let base = hour < 18 ? "Bonjour" : "Bonsoir"
        if let name = userName, !name.isEmpty {
            return "\(base) \(name)"
        }
        return base
    }

    // MARK: Ring readiness
    private var ringProgress: Double {
        guard let s = recovery?.score else { return 0 }
        return Double(s) / 100.0
    }
    private var ringColor: Color { Color.verdictAccent(recovery?.verdict) }

    private var moodImage: UIImage? {
        let normalizedRawValue = HeroMoodPreference.normalizedRawValue(heroMoodRawValue)
        guard let mood = HeroMood(rawValue: normalizedRawValue) else { return nil }
        return UIImage(named: mood.assetName)
    }

    var body: some View {
        let hasPhoto = moodImage != nil
        return VStack(alignment: .leading, spacing: 10) {
            // Altitude : statut de récupération dans la bande de maillot.
            if isScoreboard, case .jerseyBand(let band) = AppTheme.shared.identity.cardChrome {
                ThemeJerseyBandView(band: band, title: ["Récupération", recovery?.verdictLabel].compactMap { $0 }.joined(separator: " · "))
            }
            // Haut : photo libre, salutation posée dessus (ombre légère pour le contraste).
            Text(greeting)
                .themeTitle(size: 22).font(.appTitle.weight(.bold))
                .foregroundColor(.appTextPrimary)
                .shadow(color: hasPhoto ? Color.appCard.opacity(0.7) : .clear, radius: 6)
                .padding([.horizontal, .top], 14)
            if hasPhoto { Spacer(minLength: 56) }

            bottomBlock
                .padding([.horizontal, .bottom], 14)
                .padding(.top, hasPhoto ? 4 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Texte jamais sur la photo : zone unie du thème (fond + carte, opaque même en Verre / Terminal),
                // précédée d'un fondu photo → zone unie. Thèmes clairs : zone claire, texte foncé (jetons).
                .background {
                    if hasPhoto {
                        Self.scrim
                            .overlay(alignment: .top) {
                                Self.scrim
                                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
                                    .frame(height: 32)
                                    .offset(y: -32)
                            }
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if let moodImage {
                GeometryReader { geometry in
                    ZStack {
                        Color.appCard
                        ThemePhotoView(image: moodImage, treatment: AppTheme.shared.identity.photo, size: geometry.size)
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                        if let overlay = AppTheme.shared.identity.photoOverlay {
                            ThemeTextureView(texture: overlay)   // trame (Terminal), grain papier (Expédition)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .clipped()
                        }
                        // Haut (~20 %) : carte → transparent, pour le titre sur une photo chargée.
                        LinearGradient(
                            gradient: Gradient(stops: [
                                .init(color: Color.appCard.opacity(0.75), location: 0.00),
                                .init(color: Color.appCard.opacity(0.0), location: 0.20)
                            ]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            } else {
                Color.appCard
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: .appCardRadius)
                .stroke(Color.appSeparator, lineWidth: .appHairline)
        )
        .cornerRadius(.appCardRadius)
        .themeCardHardShadow()   // carte de premier niveau du Dashboard
    }

    /// Zone unie sous le texte : fond du thème puis carte (opaque même si la carte est translucide).
    private static var scrim: some View { ZStack { Color.appBg; Color.appCard } }

    /// Lecteur (readouts .lcd) : score, statut, HRV et sommeil dans un afficheur LCD ; mêmes textes du serveur.
    private var lcdReadout: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Button(action: onRingTap) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(recovery?.score.map(String.init) ?? "—")
                            .font(.themeNumber(44))
                            .foregroundColor(recovery?.score == nil ? .appTextSecondary : .appTextPrimary)
                        Text("/100")
                            .font(.themeNumber(13))
                            .foregroundColor(.appTextSecondary)
                    }
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .disabled(recovery == nil)
                .accessibilityLabel(recovery?.score.map { "Récupération \($0) sur 100, détails" } ?? "Récupération indisponible, détails")
                VStack(alignment: .leading, spacing: 2) {
                    Text(recovery?.verdictLabel ?? "—")
                        .font(.themeNumber(16))
                        .foregroundColor(recovery?.verdict == nil ? .appTextSecondary : ringColor)
                        .lineLimitUnlessAccessibility(1)
                        .themeMarquee()
                    if weeklyStreak > 0 {
                        Label(weeklyStreak == 1 ? "1 semaine" : "\(weeklyStreak) semaines", systemImage: "flame.fill")
                            .font(.themeNumber(12))
                            .foregroundColor(.appTextSecondary)
                    }
                }
            }
            lcdLine(icon: "waveform.path.ecg", item: hrv)
            lcdLine(icon: "moon.zzz.fill", item: sleep)
        }
        .lcdScreen()
    }

    private func lcdLine(icon: String, item: HealthNormalItem?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
            Text(item?.valueText ?? "—")
                .font(.themeNumber(15))
                .foregroundColor(.appTextPrimary)
                .fixedSize()
            if let status = item?.statusText {
                Text(status)
                    .font(.themeNumber(12))
                    .foregroundColor(.appTextSecondary)
                    .lineLimit(1)
                    .themeMarquee()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var isScoreboard: Bool { if case .scoreboard = AppTheme.shared.identity.readouts { true } else { false } }

    /// Altitude (readouts .scoreboard) : score en grand, HRV et sommeil dans un tableau ; mêmes textes du serveur.
    private var scoreboardReadout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Button(action: onRingTap) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(recovery?.score.map(String.init) ?? "—")
                            .font(.themeNumber(56))
                            .foregroundColor(.appTextPrimary)
                            .modifier(TextOutline(color: recovery?.score == nil ? .clear : AppTheme.shared.identity.scoreboard?.digits ?? .forge))
                        if recovery?.score != nil { Text("/100").font(.themeNumber(14)).foregroundColor(.appTextSecondary) }
                    }
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .disabled(recovery == nil)
                .accessibilityLabel(recovery?.score.map { "Récupération \($0) sur 100, détails" } ?? "Récupération indisponible, détails")
                Spacer(minLength: 0)
                if weeklyStreak > 0 {
                    Label(weeklyStreak == 1 ? "1 semaine" : "\(weeklyStreak) semaines", systemImage: "flame.fill")
                        .font(.appCaption)
                        .foregroundColor(.appTextSecondary)
                }
            }
            if let hrv { statCell(icon: "waveform.path.ecg", value: hrv.valueText ?? "—", label: hrv.statusText) }
            if let sleep { statCell(icon: "moon.zzz.fill", value: sleep.valueText ?? "—", label: sleep.statusText) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ScoreboardPanel())
    }

    /// Anneau, verdict, semaines, HRV / sommeil, check-in et résumé.
    private var bottomBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .lcd = AppTheme.shared.identity.readouts {
                lcdReadout
            } else if isScoreboard {
                scoreboardReadout
            } else {
                standardReadout
            }
            bottomFooter
        }
    }

    private var standardReadout: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button(action: onRingTap) {
                    ProgressRing(progress: ringProgress, color: ringColor, size: 64, lineWidth: 7,
                                 backgroundColor: Color.appTextPrimary.opacity(0.35)) {
                        Text(recovery?.score.map(String.init) ?? "—")
                            .font(.appHeadline.weight(.bold))
                            .foregroundColor(recovery?.score == nil ? .appTextSecondary : .appTextPrimary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(recovery == nil)
                .accessibilityLabel(recovery?.score.map { "Récupération \($0) sur 100, détails" } ?? "Récupération indisponible, détails")
                VStack(alignment: .leading, spacing: 2) {
                    Text(recovery?.verdictLabel ?? "—")
                        .font(.appHeadline.weight(.bold))
                        .foregroundColor(recovery?.verdict == nil ? .appTextSecondary
                                         : ringColor)
                    if weeklyStreak > 0 {
                        Label(weeklyStreak == 1 ? "1 semaine" : "\(weeklyStreak) semaines", systemImage: "flame.fill")
                            .font(.appCaption)
                            .foregroundColor(.appTextSecondary)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 16) {
                statCell(icon: "waveform.path.ecg", value: hrv?.valueText ?? "—", label: hrv?.statusText)
                statCell(icon: "moon.zzz.fill", value: sleep?.valueText ?? "—", label: sleep?.statusText)
                Spacer(minLength: 0)
            }
        }
    }

    /// Hors ligne, check-in et résumé du brief (communs aux deux lectures).
    @ViewBuilder private var bottomFooter: some View {

            if let offlineLabel {
                Label(offlineLabel, systemImage: "wifi.slash")
                    .font(.appCaption.weight(.semibold))
                    .foregroundColor(Color.statusYellow)
            }

            if Self.needsCheckIn(recovery) {
                PrimaryButton(title: "Fais ton check-in", icon: "checkmark.circle", size: .medium, action: onCheckIn)
            }

            if let message, !message.isEmpty {
                Text(message)
                    .font(.appBody)
                    .foregroundColor(.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
    }

    /// Une ligne : icône + valeur + libellé (≥ appCaption, sur la zone unie).
    private func statCell(icon: String, value: String, label: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.appCaption)
                .foregroundColor(.appTextSecondary)
            Text(value)
                .font(.appLabel.weight(.semibold))
                .foregroundColor(.appTextPrimary)
            if let label {
                Text(label)
                    .font(.appCaption)
                    .foregroundColor(.appTextSecondary)
                    .lineLimit(2)                 // jamais coupé : retour à la ligne, sinon réduction
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}


/// Contour de 1 pt autour d'un texte : copies décalées derrière lui (SwiftUI n'a pas de contour de texte).
private struct TextOutline: ViewModifier {
    let color: Color
    private static let offsets: [(CGFloat, CGFloat)] = [(-1, 0), (1, 0), (0, -1), (0, 1), (-0.7, -0.7), (0.7, -0.7), (-0.7, 0.7), (0.7, 0.7)]
    func body(content: Content) -> some View {
        content.background {
            ZStack {
                ForEach(Self.offsets.indices, id: \.self) { i in
                    color.mask(content).offset(x: Self.offsets[i].0, y: Self.offsets[i].1)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Photo d'ambiance traitée selon le thème (ThemePhotoTreatment). `.none` = Image redimensionnable d'avant.
struct ThemePhotoView: View {
    let image: UIImage
    let treatment: ThemePhotoTreatment
    /// Cadre d'affichage (photo en remplissage) : taille des blocs de la pixelisation en points.
    let size: CGSize

    var body: some View {
        switch treatment {
        case .none:
            Image(uiImage: image).resizable()
        case .monochrome(let contrast):
            Image(uiImage: image).resizable().grayscale(1).contrast(contrast)
        case .duotone(let color):
            Image(uiImage: image).resizable().grayscale(1).colorMultiply(color)
        case .tint(let color, let amount):
            Image(uiImage: image).resizable().grayscale(amount).colorMultiply(color)
        case .blur(let radius):
            Image(uiImage: image).resizable().blur(radius: radius)
        case .pixelated(let color, let blockSize):
            Image(uiImage: Self.downscaled(image, columns: Self.columns(image.size, filling: size, blockSize: blockSize)))
                .interpolation(.none).resizable()
                .grayscale(1).colorMultiply(color)
        case .dithered(let palette, let blockSize):
            Image(uiImage: Self.dithered(image, columns: Self.columns(image.size, filling: size, blockSize: blockSize), palette: palette))
                .interpolation(.none).resizable()
        case .spectrumBars(let colors, let barWidth, let gap):
            // Lecteur : photo en gris × dégradé vert → jaune → rouge (bas → haut), vue à travers des barres verticales.
            Image(uiImage: image).resizable().grayscale(1)
                .overlay(Rectangle().fill(LinearGradient(colors: colors, startPoint: .bottom, endPoint: .top)).blendMode(.multiply))
                .mask {
                    Canvas { ctx, size in
                        var x: CGFloat = 0
                        while x < size.width {
                            ctx.fill(Path(CGRect(x: x, y: 0, width: barWidth, height: size.height)), with: .color(.black))
                            x += barWidth + gap
                        }
                    }
                }
        }
    }

    /// Tramage ordonné Bayer 4 × 4 : image réduite à `columns` pixels, luminance → une des couleurs de `palette`
    /// (du plus sombre au plus clair). ponytail: recalculé à chaque rendu (≈ 130 × 90 px) ; cache si mesurable.
    static func dithered(_ image: UIImage, columns: Int, palette: [Color]) -> UIImage {
        let small = downscaled(image, columns: columns)
        guard palette.count > 1, let cg = small.cgImage else { return small }
        let w = cg.width, h = cg.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return small }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let levels: [[UInt8]] = palette.map { color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b].map { UInt8(($0 * 255).rounded()) }
        }
        let bayer: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
        let steps = Double(levels.count - 1)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let lum = (0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])) / 255
                let threshold = (bayer[(y % 4) * 4 + x % 4] + 0.5) / 16
                let level = levels[min(levels.count - 1, Int(lum * steps + threshold))]
                px[i] = level[0]; px[i + 1] = level[1]; px[i + 2] = level[2]; px[i + 3] = 255
            }
        }
        return ctx.makeImage().map { UIImage(cgImage: $0) } ?? small
    }

    /// Colonnes pour des blocs de `blockSize` pt : largeur affichée de l'image en remplissage de `frame`.
    static func columns(_ image: CGSize, filling frame: CGSize, blockSize: CGFloat) -> Int {
        let scale = max(frame.width / max(image.width, 1), frame.height / max(image.height, 1))
        return max(1, Int((image.width * scale / blockSize).rounded()))
    }

    /// Image réduite à `columns` pixels de large (ponytail: recalculée à chaque rendu ; cache si mesurable).
    static func downscaled(_ image: UIImage, columns: Int) -> UIImage {
        let ratio = image.size.height / max(image.size.width, 1)
        let size = CGSize(width: columns, height: max(1, Int((CGFloat(columns) * ratio).rounded())))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
