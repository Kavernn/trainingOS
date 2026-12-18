import SwiftUI
import UIKit
import CoreText
import OSLog

// MARK: - Type Scale
// 7 niveaux — remplace 40 tailles ad-hoc
// Inventaire à jour : tasks/todo.md § Migration typographie (note 2026-11-16)

extension Font {
    /// 64pt black rounded — chiffre display plein écran (compteur reps, timer séance)
    static let appDisplay = Font.system(size: 64, weight: .black, design: .rounded)

    /// 96pt — chiffres de l'écran Focus Effort/Repos UNIQUEMENT (charge, reps, minuteur).
    /// Token validé 2026-11-16 : design hero du thème ; poids = max(displayWeight, .semibold) ;
    /// condensé sur les thèmes en police système (heroFontDesign .default) ; chiffres à chasse fixe.
    /// À l'usage : `.appFocusStyle()` (1 ligne, minimumScaleFactor 0.6, taille fixe hors Dynamic Type).
    static var appFocus: Font { appFocusFamily(size: 96) }

    /// Même famille que appFocus (design, graisse, largeur, chiffres à chasse fixe) à une autre taille :
    /// tous les chiffres de l'écran Focus partagent une seule famille. Focus uniquement.
    static func appFocusFamily(size: CGFloat) -> Font {
        let theme = AppTheme.shared
        let design = focusDesign(for: theme.heroFontDesign)
        let base = Font.system(size: size, weight: FontWeightOrder.atLeast(theme.displayWeight, .semibold),
                               design: design).monospacedDigit()
        return design == .default ? base.width(.condensed) : base
    }

    /// Focus (décision 2026-11-22, option A) : une police hero monospace devient la police système
    /// condensée (même règle que Sin City) — pas de 0 barré. Les autres designs du thème sont gardés ;
    /// hors Focus, le thème garde sa signature.
    static func focusDesign(for heroDesign: Font.Design) -> Font.Design {
        heroDesign == .monospaced ? .default : heroDesign
    }

    /// 42pt — métriques principales, design et poids lus depuis le thème actif
    static var appHero: Font {
        themeNumberFont(size: 42) ?? .system(size: 42, weight: AppTheme.shared.displayWeight, design: AppTheme.shared.heroFontDesign)
    }

    /// 22pt — titres de sections, design et poids lus depuis le thème actif
    static var appTitle: Font {
        let size = AppTheme.shared.identity.titleSize ?? 22
        return themeTitleFont(size: size) ?? .system(size: size, weight: AppTheme.shared.displayWeight, design: AppTheme.shared.titleFontDesign)
    }

    /// Métrique hero expanded — taille, poids et design lus depuis le thème actif
    static var appCardHero: Font {
        themeNumberFont(size: AppTheme.shared.heroNumberSize) ?? .system(size: AppTheme.shared.heroNumberSize, weight: AppTheme.shared.displayWeight, design: AppTheme.shared.heroFontDesign)
    }

    /// Métrique hero compact (preview) — heroNumberSize - 6, mêmes poids/design
    static var appCardMetric: Font { appCardMetric(scale: 1) }

    /// appCardMetric réduit (paliers d'ajustement d'une ligne qui ne doit jamais passer à la ligne).
    static func appCardMetric(scale: CGFloat) -> Font {
        themeNumberFont(size: (AppTheme.shared.heroNumberSize - 6) * scale) ?? .system(size: (AppTheme.shared.heroNumberSize - 6) * scale, weight: AppTheme.shared.displayWeight, design: AppTheme.shared.heroFontDesign)
    }

    /// 17pt semibold — noms d'exercices, titres de vues
    static var appHeadline: Font { bodyFont(size: 17, weight: .semibold) }

    /// 15pt regular — corps de texte, descriptions
    static var appBody: Font { bodyFont(size: 15, weight: .regular) }

    /// 13pt medium — labels de métriques, sous-titres
    static var appLabel: Font { bodyFont(size: 13, weight: .medium) }

    /// 11pt regular — timestamps, metadata, notes secondaires
    static var appCaption: Font { bodyFont(size: 11, weight: .regular) }
    /// appCaption réduit (mêmes usages que appCardMetric(scale:)).
    static func appCaption(scale: CGFloat) -> Font { bodyFont(size: 11 * scale, weight: .regular) }

    /// 9pt regular — badges, tags, indicateurs très discrets
    static var appMicro: Font { bodyFont(size: 9, weight: .regular) }

    /// Police du corps du thème actif (ThemeIdentity.bodyFont) : Headline, Body, Label, Caption, Micro.
    /// Tailles et graisses fixes ; seule la famille suit le thème.
    private static func bodyFont(size: CGFloat, weight: Font.Weight) -> Font {
        AppTheme.shared.identity.bodyFont.font(size: size, weight: weight)
    }

    /// Police des titres et chiffres (appTitle, appHero, appCardHero, appCardMetric) si le thème en
    /// fixe une (ThemeIdentity.titleFont) ; sinon nil → police système au design du thème (rendu d'avant).
    private static func themeTitleFont(size: CGFloat) -> Font? {
        AppTheme.shared.identity.titleFont?.font(size: size, weight: AppTheme.shared.displayWeight)
    }

    /// Titre à la taille d'appCardMetric (exercice en cours) : police des titres, jamais celle des chiffres.
    /// Identique à appCardMetric sans numberFont (9 thèmes) ; Lecteur : Chakra Petch au lieu de Share Tech Mono.
    static var appCardMetricTitle: Font {
        themeTitleFont(size: AppTheme.shared.heroNumberSize - 6) ?? .system(size: AppTheme.shared.heroNumberSize - 6, weight: AppTheme.shared.displayWeight, design: AppTheme.shared.heroFontDesign)
    }

    /// Police des chiffres (appHero, appCardHero, appCardMetric) : ThemeIdentity.numberFont, sinon celle des titres.
    private static func themeNumberFont(size: CGFloat) -> Font? {
        guard let number = AppTheme.shared.identity.numberFont else { return themeTitleFont(size: size) }
        return number.font(size: size, weight: AppTheme.shared.displayWeight)
    }
}

// MARK: - Polices de thème

/// Famille d'un rôle typographique du thème.
enum ThemeFont {
    /// Police système (San Francisco) dans le design donné.
    case system(Font.Design)
    /// Police embarquée (dossier TrainingOS/Fonts) : un fichier statique par graisse, nom PostScript
    /// `<family>-<Style>` (Inter-SemiBold). `weights` = graisses embarquées (OS/2 : 400, 500…) ;
    /// la graisse demandée prend la plus proche. Absente → police système `fallback`, journalisée une fois.
    case custom(family: String, weights: [Int], fallback: Font.Design)

    /// `relativeTo` nil : taille fixe, même comportement que .system(size:) (pas de Dynamic Type sur l'échelle
    /// actuelle). Sinon la police embarquée suit Dynamic Type (libellés pixel du Lecteur) ; repli système fixe.
    func font(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle? = nil) -> Font {
        switch self {
        case .system(let design):
            return .system(size: size, weight: weight, design: design)
        case .custom(let family, let weights, let fallback):
            if let name = Self.postScriptName(family: family, weights: weights, weight: weight),
               ThemeFontRegistry.isAvailable(name) {
                if let style { return .custom(name, size: size, relativeTo: style) }
                return .custom(name, fixedSize: size)
            }
            ThemeFontRegistry.reportMissing(family)
            return .system(size: size, weight: weight, design: fallback)
        }
    }

    /// Même police en UIFont (barres de navigation : ThemeNavigationBar).
    func uiFont(size: CGFloat, weight: Font.Weight) -> UIFont {
        let uiWeight = Self.uiWeights[Self.weightValues.firstIndex { $0.0 == weight } ?? 3]
        switch self {
        case .system(let design):
            return Self.systemUIFont(size: size, weight: uiWeight, design: design)
        case .custom(let family, let weights, let fallback):
            if let name = Self.postScriptName(family: family, weights: weights, weight: weight),
               ThemeFontRegistry.isAvailable(name), let font = UIFont(name: name, size: size) {
                return font
            }
            ThemeFontRegistry.reportMissing(family)
            return Self.systemUIFont(size: size, weight: uiWeight, design: fallback)
        }
    }

    private static let uiWeights: [UIFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium,
                                                    .semibold, .bold, .heavy, .black]

    private static func systemUIFont(size: CGFloat, weight: UIFont.Weight, design: Font.Design) -> UIFont {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let uiDesign: UIFontDescriptor.SystemDesign
        switch design {
        case .rounded: uiDesign = .rounded
        case .serif: uiDesign = .serif
        case .monospaced: uiDesign = .monospaced
        default: return font
        }
        return font.fontDescriptor.withDesign(uiDesign).map { UIFont(descriptor: $0, size: size) } ?? font
    }

    private static let weightValues: [(Font.Weight, Int)] = [
        (.ultraLight, 100), (.thin, 200), (.light, 300), (.regular, 400), (.medium, 500),
        (.semibold, 600), (.bold, 700), (.heavy, 800), (.black, 900),
    ]
    private static let styleNames = [100: "Thin", 200: "ExtraLight", 300: "Light", 400: "Regular", 500: "Medium",
                                     600: "SemiBold", 700: "Bold", 800: "ExtraBold", 900: "Black"]

    /// Nom PostScript du fichier embarqué le plus proche de `weight` (égalité → la plus grasse).
    static func postScriptName(family: String, weights: [Int], weight: Font.Weight) -> String? {
        let wanted = weightValues.first { $0.0 == weight }?.1 ?? 400
        guard let nearest = weights.min(by: { (abs($0 - wanted), -$0) < (abs($1 - wanted), -$1) }),
              let style = styleNames[nearest] else { return nil }
        return "\(family)-\(style)"
    }
}

/// Polices embarquées : enregistrement (une fois, au premier besoin) des .ttf/.otf du bundle principal,
/// pour le process. Source : TrainingOS/Fonts (dossier synchronisé, copié à plat à la racine du bundle) ;
/// polices de docs/THEMES_SPEC.md, graisses listées seulement, licences OFL-<famille>.txt.
enum ThemeFontRegistry {
    private static let logger = Logger(subsystem: "TrainingOS", category: "fonts")

    /// URLs enregistrées (static let : exécuté une seule fois, sans risque entre threads).
    static let registered: [URL] = register(bundle: .main)

    static func register(bundle: Bundle) -> [URL] {
        let urls = ["ttf", "otf"].flatMap { bundle.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
        return urls.filter { url in
            var error: Unmanaged<CFError>?
            guard CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) else {
                logger.error("Police non enregistrée \(url.lastPathComponent, privacy: .public) : \(String(describing: error?.takeRetainedValue()), privacy: .public)")
                return false
            }
            return true
        }
    }

    static func isAvailable(_ postScriptName: String) -> Bool {
        _ = registered
        return UIFont(name: postScriptName, size: 12) != nil
    }

    /// Repli système journalisé une fois par police (appelé au rendu, sur le thread principal).
    nonisolated(unsafe) private static var reported: Set<String> = []
    static func reportMissing(_ postScriptName: String) {
        guard reported.insert(postScriptName).inserted else { return }
        logger.warning("Police de thème absente : \(postScriptName, privacy: .public) — repli police système")
    }
}

/// Font.Weight n'est pas Comparable : ordre explicite pour les planchers de graisse (appFocus).
enum FontWeightOrder {
    static let ascending: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium,
                                           .semibold, .bold, .heavy, .black]
    /// La plus lourde des deux graisses (graisse inconnue → plancher).
    static func atLeast(_ weight: Font.Weight, _ floor: Font.Weight) -> Font.Weight {
        let floorIndex = ascending.firstIndex(of: floor) ?? 0
        guard let index = ascending.firstIndex(of: weight) else { return floor }
        return ascending[max(index, floorIndex)]
    }
}

extension View {
    /// Usage unique de `Font.appFocus` : une ligne, rétrécit plutôt que couper, taille fixe
    /// (lisibilité téléphone posé au sol à 1,5–2 m — l'échelle Dynamic Type ne s'applique pas ici).
    func appFocusStyle() -> some View {
        font(.appFocus).lineLimit(1).minimumScaleFactor(0.6)
    }
}

// MARK: - Card Modifiers
struct GlassCard: ViewModifier {
    var color: Color = .white   // kept for call-site compatibility, unused
    var intensity: Double = 0.06
    var cornerRadius: CGFloat? = nil  // nil = use AppTheme.cardCornerRadius
    /// Titre de la barre de fenêtre (ThemeIdentity.cardChrome, Lecteur). nil = aucune barre : glassCard habille aussi
    /// des pastilles (chrono de séance) qu'une barre de 20 pt écraserait ; seules les cartes titrées sont des fenêtres.
    var windowTitle: String? = nil

    private var resolvedRadius: CGFloat {
        cornerRadius ?? AppTheme.shared.cardCornerRadius
    }

    /// Barre de titre posée au-dessus du contenu, dans le cadre de la carte ; .plain = contenu inchangé.
    @ViewBuilder private func chromed(_ content: Content) -> some View {
        if case .windowTitleBar(let bar) = AppTheme.shared.identity.cardChrome, let windowTitle {
            let inset = AppTheme.shared.identity.cardOuterFrame.reduce(0) { $0 + $1.width }
            // Barre empilée au-dessus du contenu (et non posée dessus) : elle grandit avec Dynamic Type.
            VStack(spacing: 0) {
                ThemeWindowTitleBar(bar: bar, title: windowTitle).padding([.top, .horizontal], inset)
                content.environment(\.cardWindowTitle, windowTitle)
            }
        } else if case .jerseyBand(let band) = AppTheme.shared.identity.cardChrome, let windowTitle {
            VStack(spacing: 0) {
                ThemeJerseyBandView(band: band, title: windowTitle)
                content.environment(\.cardWindowTitle, windowTitle)
            }
        } else {
            content
        }
    }

    func body(content: Content) -> some View {
        let theme      = AppTheme.shared
        let style      = theme.cardStyle
        let borderW    = style == .outlined ? theme.cardBorderWidth * 2.0 : theme.cardBorderWidth
        let glowColor  = style == .floating ? theme.cardGlowColor   : .clear
        let shadowColor = (style == .floating || style == .raised) ? theme.cardShadowColor : .clear
        let borderCol  = theme.cardBorderColor
        return chromed(content)
            .background {
                // Dégradé du thème, sinon matière (ThemeIdentity.material), sinon remplissage surfaceCard.
                // Verre : matière ET voile coloré (cardFill) superposés.
                ZStack {
                    if let material = theme.identity.material {
                        RoundedRectangle(cornerRadius: resolvedRadius).fill(material)
                    }
                    if let fill = theme.identity.cardFill {
                        RoundedRectangle(cornerRadius: resolvedRadius).fill(fill.linear)
                    } else if theme.identity.material == nil {
                        if let inner = theme.identity.cardInnerShadow {
                            // Ombre intérieure sur l'écran, à l'intérieur du cadre (cardOuterFrame).
                            let inset = theme.identity.cardOuterFrame.reduce(0) { $0 + $1.width }
                            RoundedRectangle(cornerRadius: resolvedRadius).fill(Color.appCard)
                            RoundedRectangle(cornerRadius: max(0, resolvedRadius - inset))
                                .fill(Color.appCard.shadow(.inner(color: inner.color, radius: inner.radius, x: inner.x, y: inner.y)))
                                .padding(inset)
                        } else {
                            RoundedRectangle(cornerRadius: resolvedRadius).fill(Color.appCard)
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: resolvedRadius).stroke(borderCol, lineWidth: borderW))
            .overlay { ThemeInnerLineView(line: theme.identity.cardInnerLine, cornerRadius: resolvedRadius) }
            .clipShape(RoundedRectangle(cornerRadius: resolvedRadius))
            .shadow(color: glowColor, radius: theme.cardGlowRadius, x: 0, y: 0)
            .shadow(color: shadowColor, radius: theme.cardShadowRadius,
                    x: theme.cardShadowOffset.width, y: theme.cardShadowOffset.height)
            .themeCardHardShadow(cornerRadius: resolvedRadius)
    }
}

/// Cadre d'une carte (ThemeIdentity.cardOuterFrame) : anneaux du bord vers l'intérieur, DANS le cadre de mise en
/// page (aucun débordement sur la carte voisine). Vide = rien.
struct ThemeOuterFrameView: View {
    let rings: [(color: Color, width: CGFloat)]
    let cornerRadius: CGFloat

    var body: some View {
        let insets = rings.indices.map { i in rings[..<i].reduce(0) { $0 + $1.width } }
        ZStack {
            ForEach(rings.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: max(0, cornerRadius - insets[i]))
                    .strokeBorder(rings[i].color, lineWidth: rings[i].width)
                    .padding(insets[i])
            }
        }
        .allowsHitTesting(false)
    }
}

/// Filet intérieur (ThemeInnerLine) ; nil = rien.
struct ThemeInnerLineView: View {
    let line: ThemeInnerLine?
    let cornerRadius: CGFloat

    var body: some View {
        if let line {
            if line.edge == .top {
                VStack(spacing: 0) {
                    Rectangle().fill(line.color).frame(height: line.width)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: max(0, cornerRadius - line.inset))
                    .strokeBorder(line.color, lineWidth: line.width)
                    .padding(line.inset)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Ombre dure décalée (ThemeHardShadow) : la forme seule, pleine, décalée derrière le composant
/// (pas `.shadow`, qui ombrerait aussi le texte). nil = rien.
struct ThemeHardShadowShape: View {
    let shadow: ThemeHardShadow?
    let cornerRadius: CGFloat

    var body: some View {
        if let shadow {
            RoundedRectangle(cornerRadius: cornerRadius).fill(shadow.color)
                .offset(x: shadow.x, y: shadow.y)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Ombre dure du thème (Arcade : 4 pt, 4 pt, lime) et cadre intérieur (Lecteur) — cartes de premier niveau seulement, jamais les éléments
    /// imbriqués ni les barres. glassCard la pose ; les cartes de premier niveau sans glassCard l'appellent.
    func themeCardHardShadow(cornerRadius: CGFloat = .appCardRadius) -> some View {
        background { ThemeHardShadowShape(shadow: AppTheme.shared.identity.cardHardShadow, cornerRadius: cornerRadius) }
            .overlay { ThemeOuterFrameView(rings: AppTheme.shared.identity.cardOuterFrame, cornerRadius: cornerRadius) }   // Lecteur
    }

    func glassCard(color: Color = .white, intensity: Double = 0.06, cornerRadius: CGFloat? = nil,
                   windowTitle: String? = nil) -> some View {
        modifier(GlassCard(color: color, intensity: intensity, cornerRadius: cornerRadius, windowTitle: windowTitle))
    }
}

// MARK: - Fonds de carte manuels et chiffres héros selon le thème

extension View {
    /// Fond de carte manuel (`appCard` + rayon, trait facultatif). cardChrome titré (Lecteur, Altitude) : carte du
    /// thème (glassCard ; fenêtre titrée si `windowTitle`). Sinon fond d'origine, dans le même ordre de modificateurs.
    @ViewBuilder func themedCard(radius: CGFloat, stroke: Color? = nil, lineWidth: CGFloat = 1,
                                 windowTitle: String? = nil) -> some View {
        if AppTheme.shared.identity.hasWindowBar {
            glassCard(windowTitle: windowTitle)
        } else if let stroke {
            background(Color.appCard).cornerRadius(radius)
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(stroke, lineWidth: lineWidth))
        } else {
            background(Color.appCard).cornerRadius(radius)
        }
    }

    /// Chiffre héros dans un afficheur LCD encastré (readouts .lcd, Lecteur) ; sinon inchangé.
    @ViewBuilder func lcdReadout() -> some View {
        if ThemeLCD.isOn { lcdScreen() } else { self }
    }
}

/// readouts .lcd (Lecteur) : chiffres héros en afficheurs.
enum ThemeLCD {
    static var isOn: Bool {
        if case .lcd = AppTheme.shared.identity.readouts { return true }
        return false
    }

    /// Libellé d'afficheur : police pixel du thème, 11 pt minimum avec Dynamic Type (règle Lecteur) ; sinon `standard`.
    static func label(standard: Font) -> Font {
        if case .lcd(let font) = AppTheme.shared.identity.readouts {
            return font.font(size: 11, weight: .regular, relativeTo: .caption2)
        }
        return standard
    }
}

extension Font {
    /// Chiffre héros : police des afficheurs (readouts .lcd), sinon `standard`.
    static func themeHero(_ size: CGFloat, standard: Font) -> Font { ThemeLCD.isOn ? .themeNumber(size) : standard }
}

extension View {
    /// Limite de lignes levée en tailles d'accessibilité (Dynamic Type AX1 et plus) : texte complet plutôt que
    /// tronqué. Inchangé aux tailles ordinaires.
    func lineLimitUnlessAccessibility(_ lines: Int) -> some View { modifier(AccessibilityLineLimit(lines: lines)) }

    /// Police pixel décorative (Silkscreen) : plafonnée à xxxLarge ; au-delà un mot ne tient plus dans sa colonne
    /// et se coupe (« EN HAU SSE »). Elle grandit encore d'environ moitié avant le plafond.
    func pixelTypeCap() -> some View { dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
}

/// Rangée d'origine (HStack) ; en tailles d'accessibilité, les mêmes éléments en colonne : un libellé large ne
/// tient plus dans une colonne au tiers ou à la moitié de l'écran.
struct AccessibilityStack<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: spacing) { content }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

private struct AccessibilityLineLimit: ViewModifier {
    let lines: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    func body(content: Content) -> some View { content.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : lines) }
}

extension EnvironmentValues {
    /// Titre porté par la barre de fenêtre de la carte englobante (Lecteur) : l'AppSectionHeader de même titre
    /// s'efface pour ne pas le répéter. nil hors barre de fenêtre.
    @Entry var cardWindowTitle: String? = nil
}

/// Barre de titre de fenêtre (ThemeWindowBar) : titre à gauche, 3 mini-boutons décoratifs à droite.
struct ThemeWindowTitleBar: View {
    let bar: ThemeWindowBar
    let title: String?

    var body: some View {
        // Fenêtre étroite (demi-largeur à 320 pt) : les mini-boutons décoratifs cèdent la place au titre entier.
        ViewThatFits(in: .horizontal) {
            row(buttons: true)
            row(buttons: false)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, minHeight: bar.height)
        .background(LinearGradient(colors: bar.colors, startPoint: .leading, endPoint: .trailing))
    }

    private func row(buttons: Bool) -> some View {
        HStack(spacing: 6) {
            if let title {
                Text(title)
                    .font(bar.titleFont.font(size: bar.titleSize, weight: .regular, relativeTo: .caption2))
                    .textCase(.uppercase)
                    .tracking(bar.titleSize * 0.08)
                    .foregroundColor(bar.titleColor)
                    // Sans mini-boutons (fenêtre étroite) : retour à la ligne, jamais tronqué.
                    .lineLimit(buttons ? 1 : nil)
                    .fixedSize(horizontal: false, vertical: !buttons)
                    .pixelTypeCap()
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if buttons {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        Rectangle().fill(bar.buttonFill)
                            .frame(width: 10, height: 9)
                            .overlay(Rectangle().strokeBorder(bar.buttonBorder, lineWidth: 1))
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }
}

/// Bande de maillot (ThemeJerseyBand) : titre à gauche sur la bande, rayures dessous. Grandit avec Dynamic Type ;
/// titre long : retour à la ligne, jamais tronqué.
struct ThemeJerseyBandView: View {
    let band: ThemeJerseyBand
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(band.titleFont.font(size: 14, weight: .heavy, relativeTo: .caption))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundColor(band.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: band.height, alignment: .leading)
                .background(band.fill)
            ForEach(band.stripes.indices, id: \.self) { i in
                Rectangle().fill(band.stripes[i].color).frame(height: band.stripes[i].height)
            }
        }
    }
}

// MARK: - Spring Button Style
struct SpringButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    /// Biseau (PrimaryButton plein, Lecteur) : inversé à l'appui, bouton enfoncé de 1 pt. nil = rien.
    var bevel: ThemeBevel? = nil
    var bevelRadius: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: ThemeMotion { AppTheme.shared.identity.motion }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay { ThemeBevelView(bevel: bevel, pressed: configuration.isPressed, cornerRadius: bevelRadius) }
            .offset(y: bevel != nil && configuration.isPressed && !reduceMotion ? 1 : 0)
            .scaleEffect(configuration.isPressed ? motion.pressScale(scale, reduceMotion: reduceMotion) : 1.0)
            .animation(motion.pressAnimation(motion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// Biseau : reflet en haut à gauche, ombre en bas à droite (inversés si `pressed`), coupure nette en diagonale.
struct ThemeBevelView: View {
    let bevel: ThemeBevel?
    let pressed: Bool
    let cornerRadius: CGFloat

    var body: some View {
        if let bevel {
            let (a, b) = pressed ? (bevel.dark, bevel.light) : (bevel.light, bevel.dark)
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(LinearGradient(stops: [.init(color: a, location: 0), .init(color: a, location: 0.5),
                                                     .init(color: b, location: 0.5), .init(color: b, location: 1)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: bevel.width)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Lecteur : défilement et analyseur

/// Texte d'une ligne qui défile en boucle s'il ne tient pas (ThemeIdentity.marqueeTitles, Lecteur).
/// Il tient, ou levier absent, Réduire les animations, horloge figée (galerie) : contenu inchangé.
struct MarqueeModifier: ViewModifier {
    var enabled = true
    /// Défile même sans ThemeIdentity.marqueeTitles (ligne du tableau de pointage).
    var always = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if enabled, always || AppTheme.shared.identity.marqueeTitles, !reduceMotion, !DisplayClock.isFrozen {
            ViewThatFits(in: .horizontal) {
                content.fixedSize(horizontal: true, vertical: false)
                MarqueeTrack(content: content)
            }
        } else {
            content
        }
    }
}

private struct MarqueeTrack<Content: View>: View {
    let content: Content
    @State private var width: CGFloat = 0
    static var speed: Double { 30 }   // pt/s
    static var gap: CGFloat { 32 }

    var body: some View {
        TimelineView(.animation) { ctx in
            let cycle = Double(width + Self.gap)
            let x = cycle > Self.gap ? -(ctx.date.timeIntervalSinceReferenceDate * Self.speed).truncatingRemainder(dividingBy: cycle) : 0
            HStack(spacing: Self.gap) {
                content.fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                content.fixedSize(horizontal: true, vertical: false).accessibilityHidden(true)
            }
            .offset(x: CGFloat(x))
        }
        // minWidth 0 : sans lui, le cadre prend la largeur du titre entier (fixedSize ×2) et pousse toute la page
        // Séance hors de l'écran (contenu décalé à gauche, titres coupés).
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

extension View {
    /// Défilement du titre (Lecteur) ; voir MarqueeModifier.
    func themeMarquee(_ enabled: Bool = true, always: Bool = false) -> some View { modifier(MarqueeModifier(enabled: enabled, always: always)) }
}

/// Lecteur : mini-analyseur de spectre (ThemeIdentity.restSpectrum). Décoratif ; `animated` seulement pendant le
/// repos, jamais sous Réduire les animations (décidé par l'appelant) ; sinon barres immobiles.
struct RestSpectrumView: View {
    let colors: [Color]
    var animated = true
    static let bars = 16

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !animated)) { ctx in
            let t = animated ? ctx.date.timeIntervalSinceReferenceDate : 0
            Canvas { g, size in
                let w = size.width / CGFloat(Self.bars)
                let fill = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: size.height),
                                                                   endPoint: .zero)
                for i in 0..<Self.bars {
                    let level = Self.level(bar: i, time: t)
                    let h = size.height * CGFloat(level)
                    g.fill(Path(CGRect(x: CGFloat(i) * w + 1, y: size.height - h, width: w - 2, height: h)), with: fill)
                }
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }

    /// Hauteur d'une barre (0,15 à 1) : sinus croisés, sans aléa.
    static func level(bar i: Int, time t: Double) -> Double {
        let d = Double(i)
        return 0.15 + 0.85 * abs(sin(t * (2.1 + d * 0.37) + d * 1.7) * sin(t * 1.3 + d))
    }
}

// MARK: - Appear Animation
struct AppearModifier: ViewModifier {
    let delay: Double
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let motion = AppTheme.shared.identity.motion
        return content
            .opacity(appeared ? 1 : 0)
            .offset(appeared ? .zero : motion.appearOffset(reduceMotion: reduceMotion))
            .onAppear {
                // Réduire les animations : fondu court, sans montée ni délai.
                withAnimation(motion.appearAnimation(delay: delay, reduceMotion: reduceMotion)) {
                    appeared = true
                }
            }
    }
}

extension View {
    func appearAnimation(delay: Double = 0) -> some View {
        modifier(AppearModifier(delay: delay))
    }
}

// MARK: - Hot Appear Animation (intensity level 4-5)
struct HotAppearModifier: ViewModifier {
    let delay: Double
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let motion = AppTheme.shared.identity.motion
        return content
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : motion.hotAppearScale(reduceMotion: reduceMotion))
            .onAppear {
                // Réduire les animations : fondu court, sans zoom ni délai.
                withAnimation(motion.hotAppearAnimation(delay: delay, reduceMotion: reduceMotion)) {
                    appeared = true
                }
            }
    }
}

extension View {
    func appearAnimationHot(delay: Double = 0) -> some View {
        modifier(HotAppearModifier(delay: delay))
    }
}

// MARK: - Floating Action Button
struct FAB: View {
    let icon: String
    let action: () -> Void
    @State private var isPressed = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        AppTheme.shared.accentGradient(startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 58, height: 58)
                    .shadow(color: Color.forge.opacity(0.30), radius: 12, x: 0, y: 6)
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.onAccent)
            }
        }
        .buttonStyle(SpringButtonStyle(scale: 0.93))
    }
}

// MARK: - Section Header
struct SectionLabel: View {
    let title: String
    var icon: String? = nil
    var action: (() -> Void)? = nil
    var actionLabel: String = "Voir tout"

    var body: some View {
        let theme = AppTheme.shared
        // Libellé du thème (ThemeSectionLabel) ; nil = rendu d'avant (système 11 pt, onBackground 40 %).
        let style = theme.identity.sectionLabel
        let label = style?.text(title) ?? (theme.sectionTitleUppercased ? title.uppercased() : title)
        let font = style == nil ? Font.system(size: 11, weight: .semibold)
                                : theme.identity.bodyFont.font(size: 11, weight: .semibold)
        let color = style?.color ?? .appOnBackground.opacity(0.4)
        HStack {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(color)
            }
            if let style, style.typewriter {
                TypewriterLabel(text: style.text(title), suffix: style.suffix)
                    .font(font)
                    .tracking(style.trackingEm * 11)
                    .foregroundColor(color)
            } else {
                Text(label)
                    .font(font)
                    .tracking(style.map { $0.trackingEm * 11 } ?? theme.sectionTitleTracking)
                    .foregroundColor(color)
            }
            Spacer()
            if let action = action {
                Button(actionLabel, action: action)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.forge)
            }
        }
    }
}

/// En-tête de section de List au libellé du thème (police, couleur, casse) au lieu du gris système.
/// `.textCase(nil)` : la List imposerait sinon la majuscule (Terminal écrit ses titres en minuscules).
extension Section where Parent == AnyView, Footer == EmptyView, Content: View {
    init(themed title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { AnyView(SectionLabel(title: title).textCase(nil)) })
    }
}

// MARK: - Glow Text (no-op — removed flashy shadow effect)
struct GlowText: ViewModifier {
    let color: Color
    func body(content: Content) -> some View { content }
}

extension View {
    func glow(_ color: Color) -> some View {
        modifier(GlowText(color: color))
    }
}

// MARK: - Pulsing Dot
struct PulsingDot: View {
    let color: Color
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Réduire les animations : point fixe, aucune pulsation.
    static func pulses(reduceMotion: Bool) -> Bool { !reduceMotion }

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.3))
                .frame(width: 12, height: 12)
                .scaleEffect(pulse ? 1.6 : 1.0)
                .opacity(pulse ? 0 : 0.8)
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
        }
        .onAppear {
            guard Self.pulses(reduceMotion: reduceMotion) else { return }
            withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }
}

// MARK: - Streak Badge
struct StreakBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: 5) {
            Text("🔥")
                .font(.system(size: 14))
            Text("\(count) jours")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.forge)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.forge.opacity(0.12))
        .overlay(Capsule().stroke(Color.forge.opacity(0.3), lineWidth: 1))
        .clipShape(Capsule())
    }
}

// MARK: - Fond de thème (ThemeBackground, AppTheme.swift)

struct ThemeBackgroundView: View {
    let style: ThemeBackground
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Double = 0

    var body: some View {
        switch style.resolved(reduceMotion: reduceMotion) {   // Réduire les animations : fond animé figé sur sa base
        case .solid:
            EmptyView()
        case .gradient(let gradient):
            gradient.linear.ignoresSafeArea()
        case .radialGlow(let color, let center, let radius):
            GeometryReader { geo in
                RadialGradient(colors: [color, color.opacity(0)], center: center, startRadius: 0,
                               endRadius: max(geo.size.width, geo.size.height) * radius)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        case .texture(let texture):
            ThemeTextureView(texture: texture)
        case .layers(let layers):
            ZStack {
                ForEach(Array(layers.enumerated()), id: \.offset) { _, layer in ThemeBackgroundView(style: layer) }
            }
        case .blobs(let blobs, let period):
            BlobField(blobs: blobs, phase: phase)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .onAppear {
                    guard let period else { return }
                    withAnimation(.easeInOut(duration: period / 2).repeatForever(autoreverses: true)) { phase = 1 }
                }
        case .embers(let color, let count, let period):
            EmberField(color: color, count: count, phase: phase)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .onAppear {
                    guard let period else { return }
                    withAnimation(.linear(duration: period).repeatForever(autoreverses: false)) { phase = 1 }
                }
        case .animated(let base, let overlay, let period):
            ZStack {
                base.linear
                overlay.linear.opacity(phase)
            }
            .ignoresSafeArea()
            .onAppear {
                withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: true)) {
                    phase = 1
                }
            }
        }
    }
}

extension View {
    /// Casse et interlettrage des titres du thème (ThemeIdentity.titleCase / titleTrackingEm), `size` en pt.
    /// Ring, Forge, Patinoire : MAJUSCULES ; Noir : −0,02 em. Autres thèmes : sans effet.
    /// `enabled` false : sans effet (police de titre choisie par condition : saisie pas à pas, verdict Santé).
    func themeTitle(size: CGFloat, enabled: Bool = true) -> some View {
        let id = AppTheme.shared.identity
        return textCase(enabled ? id.titleCase : nil).tracking(enabled ? id.titleTrackingEm * size : 0)
    }

    /// Titre de barre de navigation dans la casse du thème. UIKit n'a pas d'attribut de casse : elle passe
    /// par la chaîne. Police, graisse et interlettrage : ThemeNavigationBar.
    func themeNavigationTitle(_ title: String) -> some View {
        navigationTitle(ThemeNavigationBar.cased(title, AppTheme.shared.identity.titleCase))
    }
}

/// Titres des barres de navigation (grands et réduits) : police, graisse et interlettrage des titres du thème,
/// à l'échelle de Font.appTitle (titleSize / 22) et suivant Dynamic Type. Posés sur le proxy d'apparence
/// (barres à venir) et sur les barres déjà affichées. Attributs hérités (pas UINavigationBarAppearance) :
/// le fond Liquid Glass d'iOS 26 n'est pas touché. Terminal : pas de « > … _ » (même chaîne pour le grand
/// titre et le titre réduit ; l'ajouter au seul grand titre demanderait de réécrire la barre).
enum ThemeNavigationBar {
    static func apply() {
        MainActor.assumeIsolated {
            let large = attributes(size: 34, style: .largeTitle)
            let inline = attributes(size: 17, style: .headline)
            UINavigationBar.appearance().largeTitleTextAttributes = large
            UINavigationBar.appearance().titleTextAttributes = inline
            // Titre long dans une police large (Arcade, Gameboy) : réduit à la largeur de la barre au lieu d'être
            // tronqué (« Ligne du te… »). UIKit n'offre pas le retour à la ligne des grands titres.
            let barLabel = UILabel.appearance(whenContainedInInstancesOf: [UINavigationBar.self])
            barLabel.adjustsFontSizeToFitWidth = true
            barLabel.minimumScaleFactor = 0.5
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows { update(window, large: large, inline: inline) }
            }
        }
    }

    static func cased(_ title: String, _ textCase: Text.Case?) -> String {
        switch textCase {
        case .uppercase: return title.uppercased(with: Locale(identifier: "fr_CA"))
        case .lowercase: return title.lowercased(with: Locale(identifier: "fr_CA"))
        default: return title
        }
    }

    /// `size` : taille système du titre (34 grand, 17 réduit), mise à l'échelle du titre du thème.
    static func attributes(size: CGFloat, style: UIFont.TextStyle) -> [NSAttributedString.Key: Any] {
        let theme = AppTheme.shared
        let id = theme.identity
        let pt = size * (id.titleSize ?? 22) / 22
        let base = (id.titleFont ?? .system(theme.titleFontDesign)).uiFont(size: pt, weight: theme.displayWeight)
        let font = UIFontMetrics(forTextStyle: style).scaledFont(for: base)
        return [.font: font, .kern: id.titleTrackingEm * font.pointSize,
                .foregroundColor: UIColor(theme.onBackground)]   // titre sur le fond : jeton du thème, jamais noir/blanc système
    }

    private static func update(_ view: UIView, large: [NSAttributedString.Key: Any], inline: [NSAttributedString.Key: Any]) {
        if let bar = view as? UINavigationBar {
            bar.largeTitleTextAttributes = large
            bar.titleTextAttributes = inline
        }
        for sub in view.subviews { update(sub, large: large, inline: inline) }
    }
}

/// Terminal : libellé qui s'écrit (35 ms par caractère) puis suffixe clignotant (0,5 s).
/// Réduire les animations ou horloge figée (galerie) : libellé entier, suffixe fixe. Lecteur d'écran : libellé entier.
struct TypewriterLabel: View {
    let text: String
    let suffix: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Int? = nil

    private var animated: Bool { !reduceMotion && !DisplayClock.isFrozen }

    var body: some View {
        let head = suffix.isEmpty ? text : String(text.dropLast(suffix.count))
        let count = shown ?? head.count
        Group {
            if animated && count >= head.count && !suffix.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    let on = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
                    Text(head) + Text(suffix).foregroundColor(on ? nil : .clear)
                }
            } else {
                Text(String(head.prefix(count))) + Text(count >= head.count ? suffix : "")
            }
        }
        .accessibilityLabel(text)
        .task(id: text) {
            guard animated else { shown = nil; return }
            let total = (suffix.isEmpty ? text : String(text.dropLast(suffix.count))).count
            for i in 0...total {
                shown = i
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
    }
}

/// Halos radiaux interpolés de `from` (phase 0) à `to` (phase 1).
struct BlobField: View, Animatable {
    let blobs: [ThemeBlob]
    var phase: Double
    var animatableData: Double { get { phase } set { phase = newValue } }

    var body: some View {
        Canvas { ctx, size in
            let extent = max(size.width, size.height)
            for blob in blobs {
                let p = CGPoint(x: (blob.from.x + (blob.to.x - blob.from.x) * phase) * size.width,
                                y: (blob.from.y + (blob.to.y - blob.from.y) * phase) * size.height)
                let r = blob.radius * extent
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                         with: .radialGradient(Gradient(colors: [blob.color, blob.color.opacity(0)]),
                                               center: p, startRadius: 0, endRadius: r))
            }
        }
    }
}

/// Braises : points qui montent et s'éteignent, positions pseudo-aléatoires fixes (aucun aléa).
struct EmberField: View, Animatable {
    let color: Color
    let count: Int
    var phase: Double
    var animatableData: Double { get { phase } set { phase = newValue } }

    var body: some View {
        Canvas { ctx, size in
            func frac(_ v: Double) -> Double { v - v.rounded(.down) }
            for i in 0..<count {
                let s = Double(i) + 1
                let x = frac(sin(s * 12.9898) * 43758.5453)
                let start = frac(sin(s * 78.233) * 12345.678)
                let speed = 0.5 + frac(sin(s * 3.7) * 999.1) * 0.5
                let t = frac(start + phase * speed)                   // 0 = bas, 1 = haut
                let y = (1 - t) * size.height
                let d = 1.5 + 2.5 * frac(sin(s * 5.1) * 777.7)
                ctx.fill(Path(ellipseIn: CGRect(x: x * size.width, y: y, width: d, height: d)),
                         with: .color(color.opacity((1 - t) * 0.9)))
            }
        }
    }
}

/// Motifs statiques des fonds de thème (ThemeTexture). Déterministes : aucun aléa, aucune animation.
struct ThemeTextureView: View {
    let texture: ThemeTexture

    var body: some View {
        Canvas { ctx, size in
            switch texture {
            case .diagonalStripes(let a, let b, let angle, let width):
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(a))
                let diagonal = (size.width * size.width + size.height * size.height).squareRoot()
                var rotated = ctx
                rotated.translateBy(x: size.width / 2, y: size.height / 2)
                rotated.rotate(by: .degrees(angle))
                var x = -diagonal / 2
                while x < diagonal / 2 {
                    rotated.fill(Path(CGRect(x: x + width, y: -diagonal / 2, width: width, height: diagonal)),
                                 with: .color(b))
                    x += width * 2
                }
            case .scanlines(let color, let spacing, let lineWidth):
                var y: CGFloat = 0
                while y < size.height {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: lineWidth)), with: .color(color))
                    y += spacing
                }
            case .dotGrid(let color, let spacing, let diameter):
                var y = spacing / 2
                while y < size.height {
                    var x = spacing / 2
                    while x < size.width {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - diameter / 2, y: y - diameter / 2,
                                                        width: diameter, height: diameter)), with: .color(color))
                        x += spacing
                    }
                    y += spacing
                }
            case .contourLines(let color, let spacing, let lineWidth):
                // Isolignes d'un relief fixe à trois sommets, ondulées par des sinus (aucun aléa).
                let peaks: [(CGFloat, CGFloat)] = [(0.22, 0.18), (0.78, 0.46), (0.35, 0.82)]
                let maxR = max(size.width, size.height) * 0.6
                for (index, peak) in peaks.enumerated() {
                    let center = CGPoint(x: size.width * peak.0, y: size.height * peak.1)
                    var r = spacing
                    while r < maxR {
                        var path = Path()
                        for step in 0...72 {
                            let t = Double(step) / 72 * 2 * .pi
                            let wobble = 1 + 0.10 * sin(3 * t + Double(index)) + 0.05 * sin(5 * t + Double(r) / 40)
                            let p = CGPoint(x: center.x + CGFloat(cos(t) * wobble) * r,
                                            y: center.y + CGFloat(sin(t) * wobble) * r * 0.8)
                            if step == 0 { path.move(to: p) } else { path.addLine(to: p) }
                        }
                        path.closeSubpath()
                        ctx.stroke(path, with: .color(color), lineWidth: lineWidth)
                        r += spacing
                    }
                }
            case .rinkLines(let blue, let red, let lineWidth):
                for fraction in [1.0 / 3.0, 2.0 / 3.0] {
                    ctx.fill(Path(CGRect(x: 0, y: size.height * fraction - lineWidth / 2,
                                         width: size.width, height: lineWidth)), with: .color(blue))
                }
                ctx.fill(Path(CGRect(x: 0, y: size.height / 2 - lineWidth / 2, width: size.width, height: lineWidth)),
                         with: .color(red))
            case .pixelGrid(let color, let spacing, let lineWidth):
                var y: CGFloat = 0
                while y < size.height {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: lineWidth)), with: .color(color))
                    y += spacing
                }
                var x: CGFloat = 0
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: 0, width: lineWidth, height: size.height)), with: .color(color))
                    x += spacing
                }
            case .verticalLines(let color, let spacing, let lineWidth):
                var x: CGFloat = 0
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: 0, width: lineWidth, height: size.height)), with: .color(color))
                    x += spacing
                }
            case .grain(let color, let density):
                func frac(_ v: Double) -> Double { v - v.rounded(.down) }
                let count = Int(Double(size.width * size.height) / 100 * density)
                for i in 0..<count {
                    let s = Double(i) + 1
                    ctx.fill(Path(CGRect(x: frac(sin(s * 12.9898) * 43758.5453) * size.width,
                                         y: frac(sin(s * 78.233) * 12345.678) * size.height, width: 1, height: 1)),
                             with: .color(color))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

// MARK: - Ambient Background
struct AmbientBackground: View {
    let color: Color

    var body: some View {
        ZStack {
            Color.appBg
            ThemeBackgroundView(style: AppTheme.shared.identity.background)
            IdentityLayerView(style: AppTheme.shared.identityLayer)
            if AppTheme.shared.identity.ambientHalos {
                RadialGradient(
                    colors: [color.opacity(0.15), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: 300
                )
                // Forge warmth — chaleur de fond constante, indépendante de la couleur d'accent
                RadialGradient(
                    colors: [Color.forge.opacity(0.08), .clear],
                    center: .bottom,
                    startRadius: 0,
                    endRadius: 220
                )
            }
            if let mountains = AppTheme.shared.identity.mountains {
                // Du texte défile par-dessus : neige en trait fin, jamais en aplat clair (illisible dessous).
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ThemeMountainsView(style: mountains, snowFilled: false).frame(height: 190)
                        // Filigrane centré sous le plus haut sommet (81 % de la largeur), au-dessus de la barre d'onglets.
                        .overlay {
                            GeometryReader { geo in
                                ThemeTeamMark(size: 72).opacity(0.12)
                                    .position(x: geo.size.width * 0.81, y: 64)
                            }
                        }
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Fond des onglets qui n'ont que `background` (Séance, Programme) : avec un décor de thème, le fond complet ;
/// sinon la couleur unie d'origine.
struct ThemeScreenBackground: View {
    var body: some View {
        if AppTheme.shared.identity.mountains != nil {
            AmbientBackground(color: .forge)
        } else {
            Color.appBg.ignoresSafeArea()
        }
    }
}

/// Montagnes (ThemeMountains) : massif, neige des sommets, crête devant. Tracé fixe, décoratif, sans animation.
/// `snowFilled` : calottes pleines (aucun texte dessus) ; sinon trait de 2 pt le long des sommets.
struct ThemeMountainsView: View {
    let style: ThemeMountains
    var snowFilled = true

    /// Contours normalisés (x, hauteur) de gauche à droite.
    static let range: [(CGFloat, CGFloat)] = [(0, 0.42), (0.10, 0.66), (0.19, 0.48), (0.33, 0.92), (0.45, 0.56), (0.56, 0.76),
                                              (0.66, 0.50), (0.81, 1.0), (0.93, 0.58), (1, 0.70)]
    static let ridge: [(CGFloat, CGFloat)] = [(0, 0.20), (0.14, 0.34), (0.30, 0.16), (0.50, 0.36), (0.70, 0.15), (0.86, 0.30), (1, 0.14)]

    var body: some View {
        Canvas { ctx, size in
            func point(_ p: (CGFloat, CGFloat)) -> CGPoint { CGPoint(x: p.0 * size.width, y: size.height * (1 - p.1)) }
            func crest(_ points: [(CGFloat, CGFloat)]) -> Path { Path { $0.addLines(points.map(point)) } }
            func silhouette(_ points: [(CGFloat, CGFloat)]) -> Path {
                var path = crest(points)
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.addLine(to: CGPoint(x: 0, y: size.height))
                path.closeSubpath()
                return path
            }
            ctx.fill(silhouette(Self.range), with: .color(style.range))
            for i in Self.range.indices.dropFirst().dropLast() where Self.range[i].1 > Self.range[i - 1].1 && Self.range[i].1 > Self.range[i + 1].1 {
                let (l, p, r) = (Self.range[i - 1], Self.range[i], Self.range[i + 1])
                func down(_ side: (CGFloat, CGFloat), _ t: CGFloat) -> (CGFloat, CGFloat) {
                    (p.0 + (side.0 - p.0) * t, p.1 + (side.1 - p.1) * t)
                }
                let a = down(l, 0.42), b = down(r, 0.42)
                var cap = crest([a, p, b])
                if snowFilled {
                    let low = min(a.1, b.1), w = b.0 - a.0
                    cap.addLines([b, (a.0 + w * 0.70, low + 0.07), (a.0 + w * 0.52, low - 0.03), (a.0 + w * 0.30, low + 0.06), a].map(point))
                    ctx.fill(cap, with: .color(style.snow))
                } else {
                    ctx.stroke(cap, with: .color(style.snow), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }
            ctx.fill(silhouette(Self.ridge), with: .color(style.ridgeFill))
            ctx.stroke(crest(Self.ridge), with: .color(style.ridge), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Écusson du thème (ThemeIdentity.teamMark), décoratif : masqué au lecteur d'écran. Rien, sans place réservée, sans image.
struct ThemeTeamMark: View {
    let size: CGFloat
    var body: some View {
        if let mark = AppTheme.shared.identity.teamMark {
            Image(uiImage: mark)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Mention d'en-tête d'onglet (ThemeIdentity.headerTag). Rien sans mention.
struct ThemeHeaderTag: View {
    var body: some View {
        if let tag = AppTheme.shared.identity.headerTag {
            Text(tag)
                .font((AppTheme.shared.identity.titleFont ?? .system(.default)).font(size: 12, weight: .bold, relativeTo: .caption))
                .tracking(0.6)
                .foregroundColor(.accentOnSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .pixelTypeCap()
        }
    }
}

extension View {
    /// Mention du thème dans la barre de navigation d'un onglet, à gauche, sans capsule de verre. Rien sans mention.
    func themeTabHeaderTag() -> some View {
        toolbar {
            if AppTheme.shared.identity.headerTag != nil {
                ToolbarItem(placement: .topBarLeading) { ThemeHeaderTag().fixedSize() }
                    .sharedBackgroundVisibility(.hidden)
            }
        }
    }
}

// MARK: - Identity Layer View

struct IdentityLayerView: View {
    let style: IdentityLayerStyle

    var body: some View {
        Canvas { ctx, size in
            switch style {
            case .none:
                break
            case .scanlines(let opacity):
                Self.drawScanlines(ctx: &ctx, size: size, opacity: opacity)
            case .neonHalo(let color, let intensity):
                Self.drawNeonHalo(ctx: &ctx, size: size, color: color, intensity: intensity)
            case .filmGrain(let opacity):
                Self.drawFilmGrain(ctx: &ctx, size: size, opacity: opacity)
            case .goldFiligree(let opacity):
                Self.drawGoldFiligree(ctx: &ctx, size: size, opacity: opacity)
            case .cyberGrid(let opacity):
                Self.drawCyberGrid(ctx: &ctx, size: size, opacity: opacity)
            case .arcticFrost(let opacity):
                Self.drawArcticFrost(ctx: &ctx, size: size, opacity: opacity)
            case .bloodVein(let opacity):
                Self.drawBloodVein(ctx: &ctx, size: size, opacity: opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    // Scanlines horizontales — Matrix
    private static func drawScanlines(ctx: inout GraphicsContext, size: CGSize, opacity: Double) {
        let step: CGFloat = 5
        var y: CGFloat = 1
        while y < size.height {
            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                     with: .color(.white.opacity(opacity)))
            y += step
        }
    }

    // Halo néon en haut d'écran — Tokyo
    private static func drawNeonHalo(ctx: inout GraphicsContext, size: CGSize, color: Color, intensity: Double) {
        let cx = size.width / 2
        let ellipses: [(CGFloat, CGFloat, Double)] = [
            (size.width * 0.90, 110, intensity * 0.40),
            (size.width * 0.60, 70,  intensity * 0.28),
            (size.width * 0.30, 40,  intensity * 0.16)
        ]
        for (w, h, alpha) in ellipses {
            ctx.fill(Path(ellipseIn: CGRect(x: cx - w / 2, y: -h * 0.55, width: w, height: h)),
                     with: .color(color.opacity(alpha)))
        }
        // Fine ligne lumineuse au bord supérieur
        ctx.fill(Path(CGRect(x: cx - size.width * 0.25, y: 0, width: size.width * 0.50, height: 1.5)),
                 with: .color(color.opacity(intensity * 0.75)))
    }

    // Grain de film statique — Sin City
    private static func drawFilmGrain(ctx: inout GraphicsContext, size: CGSize, opacity: Double) {
        var rng = Xorshift(seed: 9876)
        let count = Int(size.width * size.height / 250)
        for _ in 0..<count {
            let x = rng.nextFloat() * size.width
            let y = rng.nextFloat() * size.height
            let r = rng.nextFloat() * 1.0 + 0.3
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                     with: .color(.white.opacity(opacity)))
        }
    }

    // Filigrane doré aux 4 coins — Gold Noir
    private static func drawGoldFiligree(ctx: inout GraphicsContext, size: CGSize, opacity: Double) {
        let c = Color(hex: "D4AF37").opacity(opacity)
        let len: CGFloat = 38
        let m: CGFloat = 18
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: m, y: m + len), CGPoint(x: m, y: m), CGPoint(x: m + len, y: m)),
            (CGPoint(x: size.width - m - len, y: m), CGPoint(x: size.width - m, y: m), CGPoint(x: size.width - m, y: m + len)),
            (CGPoint(x: m, y: size.height - m - len), CGPoint(x: m, y: size.height - m), CGPoint(x: m + len, y: size.height - m)),
            (CGPoint(x: size.width - m - len, y: size.height - m), CGPoint(x: size.width - m, y: size.height - m), CGPoint(x: size.width - m, y: size.height - m - len))
        ]
        for (a, corner, d) in corners {
            var path = Path()
            path.move(to: a)
            path.addLine(to: corner)
            path.addLine(to: d)
            ctx.stroke(path, with: .color(c), lineWidth: 1.0)
            ctx.fill(Path(ellipseIn: CGRect(x: corner.x - 2, y: corner.y - 2, width: 4, height: 4)),
                     with: .color(c))
        }
    }

    // Grille cyber — Electric
    private static func drawCyberGrid(ctx: inout GraphicsContext, size: CGSize, opacity: Double) {
        let c = Color.appOnBackground.opacity(opacity)
        let step: CGFloat = 40
        var x: CGFloat = 0
        while x <= size.width {
            var p = Path()
            p.move(to: CGPoint(x: x, y: 0))
            p.addLine(to: CGPoint(x: x, y: size.height))
            ctx.stroke(p, with: .color(c), lineWidth: 0.5)
            x += step
        }
        var y: CGFloat = 0
        while y <= size.height {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: y))
            p.addLine(to: CGPoint(x: size.width, y: y))
            ctx.stroke(p, with: .color(c), lineWidth: 0.5)
            y += step
        }
    }

    // Cristaux hexagonaux dans les coins supérieurs — Arctic
    private static func drawArcticFrost(ctx: inout GraphicsContext, size: CGSize, opacity: Double) {
        let c = Color.white.opacity(opacity)
        func hexPath(center: CGPoint, radius: CGFloat) -> Path {
            var p = Path()
            for i in 0..<6 {
                let angle = CGFloat(i) * .pi / 3 - .pi / 6
                let pt = CGPoint(x: center.x + cos(angle) * radius,
                                 y: center.y + sin(angle) * radius)
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
            p.closeSubpath()
            return p
        }
        let crystals: [(CGPoint, CGFloat)] = [
            (CGPoint(x: 28, y: 70), 20), (CGPoint(x: 60, y: 42), 13), (CGPoint(x: 52, y: 95), 8),
            (CGPoint(x: size.width - 28, y: 70), 20), (CGPoint(x: size.width - 60, y: 42), 13),
            (CGPoint(x: size.width - 52, y: 95), 8)
        ]
        for (center, r) in crystals {
            ctx.stroke(hexPath(center: center, radius: r), with: .color(c), lineWidth: 0.75)
        }
    }

    // Nervures organiques dans le coin inférieur gauche — Blood
    private static func drawBloodVein(ctx: inout GraphicsContext, size: CGSize, opacity: Double) {
        let c = Color(hex: "C0392B").opacity(opacity)
        let h = size.height
        var main = Path()
        main.move(to: CGPoint(x: 0, y: h))
        main.addCurve(to: CGPoint(x: 80, y: h - 150),
                      control1: CGPoint(x: 8, y: h - 60), control2: CGPoint(x: 45, y: h - 110))
        main.addCurve(to: CGPoint(x: 140, y: h - 240),
                      control1: CGPoint(x: 108, y: h - 170), control2: CGPoint(x: 128, y: h - 205))
        ctx.stroke(main, with: .color(c), lineWidth: 1.2)
        var b1 = Path()
        b1.move(to: CGPoint(x: 80, y: h - 150))
        b1.addCurve(to: CGPoint(x: 28, y: h - 210),
                    control1: CGPoint(x: 58, y: h - 162), control2: CGPoint(x: 38, y: h - 185))
        ctx.stroke(b1, with: .color(c), lineWidth: 0.7)
        var b2 = Path()
        b2.move(to: CGPoint(x: 80, y: h - 150))
        b2.addCurve(to: CGPoint(x: 118, y: h - 185),
                    control1: CGPoint(x: 88, y: h - 158), control2: CGPoint(x: 108, y: h - 170))
        ctx.stroke(b2, with: .color(c), lineWidth: 0.6)
    }
}

// MARK: - Xorshift RNG (film grain determinism)

private struct Xorshift: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 1 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    mutating func nextFloat() -> CGFloat {
        CGFloat(next() >> 40) / CGFloat(1 << 24)
    }
}

// MARK: - Tab Bar Clearance
/// Bottom padding to clear the custom tab bar (tab content ~60pt + safe area inset)
var fabBottomPadding: CGFloat {
#if targetEnvironment(macCatalyst)
    return 0
#elseif os(iOS)
    let safeBottom = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first?.windows.first?.safeAreaInsets.bottom ?? 0
    return safeBottom + 60
#else
    return 60
#endif
}

/// Bottom content padding for scroll views — 0 on Mac (no tab bar), 80 on iOS
var contentBottomPadding: CGFloat {
#if targetEnvironment(macCatalyst)
    return 0
#else
    return 80
#endif
}

// MARK: - Empty Chart Placeholder
struct EmptyChartPlaceholder: View {
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 28, weight: .light))
                .foregroundColor(.gray.opacity(0.4))
            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .glassCard(color: .white, intensity: 0.03)
    }
}

// MARK: - Stat Pill
struct StatPill: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .black))
                .foregroundColor(color)
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glassCard(color: color, intensity: 0.05)
    }
}

// MARK: - StatCard
/// KPI card — superset of KPICard + HealthKPICard. Use for all new stat cards.
struct StatCard: View {
    let value: String
    let label: String
    let color: Color
    var subtitle: String? = nil       // secondary period label (below label)
    var delta: (String, Color)? = nil // day-over-day delta (between value and label)

    private var isNull: Bool { value == "—" }

    var body: some View {
        VStack(spacing: 6) {
            Text(value)
                .font(.system(size: 22, weight: .black))
                .foregroundColor(isNull ? .gray.opacity(0.35) : color)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let (str, col) = delta {
                Text(str)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(col)
            }
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.3)
                .foregroundColor(.gray.opacity(0.65))
                .textCase(.uppercase)
                .lineLimit(1)
            if let sub = subtitle {
                Text(sub)
                    .font(.system(size: 8))
                    .foregroundColor(.gray.opacity(0.45))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .glassCard(color: isNull ? .gray : color, intensity: isNull ? 0.02 : 0.05)
    }
}

// MARK: - ProgressRing
/// Circular progress ring with optional center content.
/// Covers full-circle rings (0–100%); for 270° gauge arcs use inline trim(0, 0.75*pct)+rotation.
struct ProgressRing<Center: View>: View {

    let progress: Double
    let color: Color
    var size: CGFloat = 80
    var lineWidth: CGFloat = 10
    var backgroundColor: Color = Color.appSurfaceInset
    var animation: Animation = .easeOut(duration: 0.6)
    @ViewBuilder let centerContent: () -> Center

    var body: some View {
        ZStack {
            Circle()
                .stroke(backgroundColor, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(progress, 1))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(animation, value: progress)
            centerContent()
        }
        .frame(width: size, height: size)
    }
}

extension ProgressRing where Center == EmptyView {
    init(
        progress: Double,
        color: Color,
        size: CGFloat = 80,
        lineWidth: CGFloat = 10,
        backgroundColor: Color = Color.appSurfaceInset,
        animation: Animation = .easeOut(duration: 0.6)
    ) {
        self.init(progress: progress, color: color, size: size, lineWidth: lineWidth,
                  backgroundColor: backgroundColor, animation: animation) { EmptyView() }
    }
}

// MARK: - ChipButton
/// Pill-shaped toggle chip — selected/unselected states with color tinting
struct ChipButton: View {

    let label: String
    let isSelected: Bool
    var color: Color = Color.forge
    var size: Size = .medium
    let action: () -> Void

    enum Size {
        case small   // 12pt semibold, h:12 v:6  (dense filter rows)
        case medium  // 13pt semibold, h:14 v:7  (tab-level navigation)
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: fontSize, weight: .semibold))
                .padding(.horizontal, hPadding)
                .padding(.vertical, vPadding)
                .modifier(ThemeChipStyle(isSelected: isSelected, tint: color))
        }
    }

    private var fontSize: CGFloat  { size == .small ? 12 : 13 }
    private var hPadding: CGFloat  { size == .small ? 12 : 14 }
    private var vPadding: CGFloat  { size == .small ? 6  : 7  }
}

/// Fond, encre et contour d'une puce (ChipButton, menuChip du Catalogue). Thème sans `chips` : rendu d'avant
/// (teinte à 20 % / surfaceInset, capsule) ; Gameboy : couleurs pleines, bord, rayon `chipRadius`.
struct ThemeChipStyle: ViewModifier {
    let isSelected: Bool
    let tint: Color

    func body(content: Content) -> some View {
        if let chips = AppTheme.shared.identity.chips {
            let shape = RoundedRectangle(cornerRadius: .appPillRadius)
            content
                .background(isSelected ? chips.activeFill : chips.fill)
                .foregroundColor(isSelected ? chips.activeInk : chips.ink)
                .clipShape(shape)
                .overlay(shape.strokeBorder(isSelected ? chips.activeFill : chips.border, lineWidth: chips.borderWidth))
        } else {
            content
                .background(isSelected ? tint.opacity(0.2) : Color.appSurfaceInset)
                .foregroundColor(isSelected ? tint : Color.appTextSecondary)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(isSelected ? tint.opacity(0.5) : Color.clear, lineWidth: 1))
        }
    }
}

// MARK: - LoadingSkeleton
/// Prebuilt skeleton placeholders — compose SkeletonBar directly for custom layouts
struct LoadingSkeleton: View {

    enum Style {
        case metric                 // value bar + label bar (MetricCell shape)
        case row                    // circle + 2 text lines (list row)
        case card                   // full card block placeholder
        case text(lines: Int)       // N stacked text bars, varying widths
        case circle(size: CGFloat)  // circular avatar or badge
    }

    var style: Style = .metric

    var body: some View {
        switch style {
        case .metric:
            metricBody
        case .row:
            rowBody
        case .card:
            cardBody
        case .text(let lines):
            textBody(lines: lines)
        case .circle(let size):
            circleBody(size: size)
        }
    }

    private var metricBody: some View {
        VStack(alignment: .center, spacing: 4) {
            SkeletonBar(width: 44, height: 15)
            SkeletonBar(width: 36, height: 10)
        }
    }

    private var rowBody: some View {
        HStack(spacing: 12) {
            SkeletonBar(width: 36, height: 36, radius: 18)
            VStack(alignment: .leading, spacing: 6) {
                SkeletonBar(width: 120, height: 13)
                SkeletonBar(width: 80, height: 10)
            }
            Spacer()
        }
        .padding(.vertical, 8)
    }

    private var cardBody: some View {
        SkeletonBar(height: 80, radius: 14)
    }

    @ViewBuilder
    private func textBody(lines: Int) -> some View {
        let widths: [CGFloat] = [200, 160, 180, 140, 170, 120]
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<lines, id: \.self) { i in
                SkeletonBar(width: widths[i % widths.count], height: 13)
            }
        }
    }

    private func circleBody(size: CGFloat) -> some View {
        SkeletonBar(width: size, height: size, radius: size / 2)
    }
}
