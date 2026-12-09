import SwiftUI
import Combine

// MARK: - Theme Option

enum AppThemeOption: String, CaseIterable {
    case monochrome = "monochrome"
    case titanium   = "titanium"
    case oledBlack = "oledBlack"
    case sinCity    = "sinCity"
    case blood      = "blood"
    case carbonFiber = "carbonFiber"
    case copperNoir = "copperNoir"
    case goldNoir      = "goldNoir"
    case electric   = "electric"
    case matrix     = "matrix"
    case obsidianIce = "obsidianIce"
    case cyberRose  = "cyberRose"
    case tokyo      = "tokyo"
    case holographic = "holographic"
    case arctic     = "arctic"
    case pearl      = "pearl"
    case desert        = "desert"
    case electricLight = "electricLight"
    case aurora        = "aurora"
    case brutalist     = "brutalist"
    case liquidGlass   = "liquidGlass"
    case noir = "noir"
    case ring = "ring"
    case forge = "forge"
    case verre = "verre"
    case terminal = "terminal"
    case arcade = "arcade"
    case expedition = "expedition"
    case patinoire = "patinoire"

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .electricLight, .arctic, .pearl: return .light
        case .expedition, .patinoire: return .light
        case .noir, .ring, .forge, .verre, .terminal, .arcade: return .dark
        default:             return nil
        }
    }

    var displayName: String {
        switch self {
        case .monochrome:    return "Monochrome"
        case .titanium:      return "Titanium"
        case .oledBlack:     return "OLED Black"
        case .sinCity:       return "Sin City"
        case .blood:         return "Blood"
        case .carbonFiber:   return "Carbon Fiber"
        case .copperNoir:    return "Copper Noir"
        case .goldNoir:      return "Gold Noir"
        case .electric:      return "Electric"
        case .matrix:        return "Matrix"
        case .obsidianIce:   return "Obsidian Ice"
        case .cyberRose:     return "Cyber Rose"
        case .tokyo:         return "Tokyo"
        case .holographic:   return "Holographic"
        case .arctic:        return "Arctic Frost"
        case .pearl:         return "Pearl"
        case .desert:        return "Desert"
        case .electricLight: return "Electric Light"
        case .aurora:        return "Aurora"
        case .brutalist:     return "Brutalist"
        case .liquidGlass:   return "Liquid Glass"
        case .noir: return "Noir"
        case .ring: return "Ring"
        case .forge: return "Forge"
        case .verre: return "Verre"
        case .terminal: return "Terminal"
        case .arcade: return "Arcade"
        case .expedition: return "Expédition"
        case .patinoire: return "Patinoire"
        }
    }

    var previewColor: Color {
        switch self {
        case .monochrome:    return Color(hex: "1C1C1E")
        case .titanium:      return Color(hex: "8EB6D9")
        case .oledBlack:     return Color(hex: "7CFFB2")
        case .sinCity:       return Color(hex: "FF1E1E")
        case .blood:         return Color(hex: "C0392B")
        case .carbonFiber:   return Color(hex: "FF6B2C")
        case .copperNoir:    return Color(hex: "C47A44")
        case .goldNoir:      return Color(hex: "D4AF37")
        case .electric:      return Color(hex: "E8FF00")
        case .matrix:        return Color(hex: "00FF66")
        case .obsidianIce:   return Color(hex: "7FDBFF")
        case .cyberRose:     return Color(hex: "FF4FA3")
        case .tokyo:         return Color(hex: "FF6B9E")
        case .holographic:   return Color(hex: "7EE7FF")
        case .arctic:        return Color(hex: "7DD3FC")
        case .pearl:         return Color(hex: "7C8FA6")
        case .desert:        return Color(hex: "E9C46A")
        case .electricLight: return Color(hex: "CBEA16")
        case .aurora:        return Color(hex: "2EE6A6")
        case .brutalist:     return Color(hex: "FF4D00")
        case .liquidGlass:   return Color(hex: "5B9DFF")
        case .noir: return Color(hex: "FFFFFF")
        case .ring: return Color(hex: "E3141B")
        case .forge: return Color(hex: "FF7A1A")
        case .verre: return Color(hex: "6D4BFF")
        case .terminal: return Color(hex: "39FF88")
        case .arcade: return Color(hex: "C6FF00")
        case .expedition: return Color(hex: "2F5D3A")
        case .patinoire: return Color(hex: "1F4FA8")
        }
    }

    /// Palette canonique du thème, sans modifier AppTheme.shared.
    var colors: AppThemeColors {
        switch self {
        case .monochrome:    return .monochrome
        case .titanium:      return .titanium
        case .oledBlack:     return .oledBlack
        case .sinCity:       return .sinCity
        case .blood:         return .blood
        case .carbonFiber:   return .carbonFiber
        case .copperNoir:    return .copperNoir
        case .goldNoir:      return .goldNoir
        case .electric:      return .electric
        case .matrix:        return .matrix
        case .obsidianIce:   return .obsidianIce
        case .cyberRose:     return .cyberRose
        case .tokyo:         return .tokyo
        case .holographic:   return .holographic
        case .arctic:        return .arctic
        case .pearl:         return .pearl
        case .desert:        return .desert
        case .electricLight: return .electricLight
        case .aurora:        return .aurora
        case .brutalist:     return .brutalist
        case .liquidGlass:   return .liquidGlass
        case .noir: return .noir
        case .ring: return .ring
        case .forge: return .forge
        case .verre: return .verre
        case .terminal: return .terminal
        case .arcade: return .arcade
        case .expedition: return .expedition
        case .patinoire: return .patinoire
        }
    }

    // Runtime-facing preview roles, resolved without mutating the active theme.
    var resolvedPreviewAccent: Color {
        !desaturatesSemantics ? colors.accent : .white
    }
    var resolvedPreviewAccentLight: Color {
        !desaturatesSemantics ? colors.accentLight : .white.opacity(0.7)
    }
    var resolvedPreviewOnAccent: Color {
        !desaturatesSemantics ? colors.onAccent : .black
    }
    var resolvedPreviewSuccess: Color {
        !desaturatesSemantics ? colors.success : Color(white: 0.68)
    }
    var resolvedPreviewWarning: Color {
        !desaturatesSemantics ? colors.warning : Color(white: 0.55)
    }
    var resolvedPreviewInfo: Color {
        !desaturatesSemantics ? colors.info : Color(white: 0.50)
    }
    var resolvedPreviewDanger: Color {
        !desaturatesSemantics ? colors.danger : Color(white: 0.72)
    }
}

// MARK: - Card Style

enum CardStyle {
    case flat       // border only, no shadow, no glow  (Monochrome, Sin City)
    case outlined   // thick border, no shadow, no glow (Matrix)
    case floating   // border + glow + shadow           (Blood, Electric, Tokyo, Arctic)
    case raised     // border + shadow, no glow         (Gold Noir, Desert)
}

// MARK: - Accent Distribution

enum AccentDistribution {
    case pervasive  // accent sur toutes les surfaces structurelles
    case surgical   // accent réservé aux foregrounds explicites uniquement
}

// MARK: - Identity Layer Style

enum IdentityLayerStyle {
    case none
    case scanlines(opacity: Double)
    case neonHalo(color: Color, intensity: Double)
    case filmGrain(opacity: Double)
    case goldFiligree(opacity: Double)
    case cyberGrid(opacity: Double)
    case arcticFrost(opacity: Double)
    case bloodVein(opacity: Double)
}

// MARK: - Identité de thème (lot A, 2026-12-08)
//
// Leviers d'identité au-delà de la palette. Règle : aucune vue ne teste `selectedTheme == .x` ;
// une différence entre thèmes passe par un réglage ici. Valeurs initiales = rendu d'avant le
// lot A (preuve : ThemeIdentityTests + galerie ThemeGalleryTests avant/après).

/// Couleurs de statut et de tendance (Color.status*, trend*, accentOnSurface, moonlight, onSuccess).
struct ThemeStatusColors {
    let green, orange, blue, purple, yellow, cyan, red: Color
    let trendPositive, trendNeutral, trendNegative: Color
    /// nil = accent du thème (Color.forge).
    let accentOnSurface: Color?
    let moonlight: Color
    /// Texte sur fond plein appSuccess (≥ 4,5:1, ThemeIdentityTests). Aucun lecteur encore.
    let onSuccess: Color

    /// Couleurs système (thèmes pervasive).
    static let system = ThemeStatusColors(
        green: .green, orange: .orange, blue: .blue, purple: .purple, yellow: .yellow, cyan: .cyan, red: .red,
        trendPositive: Color(hex: "34C759"), trendNeutral: Color(hex: "FF9500"), trendNegative: Color(hex: "FF6B6B"),
        accentOnSurface: nil, moonlight: Color(hex: "E8EDF5"), onSuccess: .black)

    /// Gris (mode surgical : Monochrome, Sin City, Gold Noir).
    static let desaturated = ThemeStatusColors(
        green: Color(white: 0.68), orange: Color(white: 0.55), blue: Color(white: 0.50), purple: Color(white: 0.58),
        yellow: Color(white: 0.62), cyan: Color(white: 0.52), red: Color(white: 0.72),
        trendPositive: Color(white: 0.68), trendNeutral: Color(white: 0.50), trendNegative: Color(white: 0.35),
        accentOnSurface: nil, moonlight: Color(white: 0.80), onSuccess: .black)
}

/// Dégradé linéaire (fond de thème).
struct ThemeGradient {
    let colors: [Color]
    let start: UnitPoint
    let end: UnitPoint
    var linear: LinearGradient { LinearGradient(colors: colors, startPoint: start, endPoint: end) }
}

/// Motif statique dessiné sur `background` (docs/THEMES_SPEC.md). Couleurs avec leur opacité.
/// Les tailles non fixées par la spec sont des paramètres sans défaut : chaque thème les donne.
enum ThemeTexture {
    /// Bandes alternées `a` / `b` de `width` pt, inclinées de `angle` degrés (Ring : 135°, 22 px).
    case diagonalStripes(a: Color, b: Color, angle: Double, width: CGFloat)
    /// Lignes horizontales de `lineWidth` pt tous les `spacing` pt (Terminal : vert 4,5 %, 3 px).
    case scanlines(color: Color, spacing: CGFloat, lineWidth: CGFloat)
    /// Points de `diameter` pt sur une grille de `spacing` pt (Arcade : #2E1766, 18 px).
    case dotGrid(color: Color, spacing: CGFloat, diameter: CGFloat)
    /// Courbes de niveau en filigrane, écartées de `spacing` pt (Expédition : brun 9 %).
    case contourLines(color: Color, spacing: CGFloat, lineWidth: CGFloat)
    /// Patinoire : lignes bleues aux tiers, ligne rouge au centre (#1F4FA8 / #D0202E à 16 %).
    case rinkLines(blue: Color, red: Color, lineWidth: CGFloat)
}

/// Badges Force / Hypertrophie : fond et encre (THEMES_SPEC tagF / tagH).
struct ThemeTagColors {
    var forceBackground: Color
    var forceInk: Color
    var hypertrophyBackground: Color
    var hypertrophyInk: Color
}

/// Libellé de section : couleur, casse, encadrement (Terminal « > santé_ »), interlettrage en em.
struct ThemeSectionLabel {
    var color: Color
    var textCase: Text.Case? = .uppercase
    var prefix = ""
    var suffix = ""
    var trackingEm: CGFloat = 0

    func text(_ title: String) -> String {
        let locale = Locale(identifier: "fr_CA")
        switch textCase {
        case .uppercase?: return prefix + title.uppercased(with: locale) + suffix
        case .lowercase?: return prefix + title.lowercased(with: locale) + suffix
        default:          return prefix + title + suffix
        }
    }
}

/// Traitement de la photo d'ambiance du Dashboard (le dégradé vers la carte reste posé dessus).
enum ThemePhotoTreatment {
    case none
    /// Noir et blanc, contraste multiplié.
    case monochrome(contrast: Double)
    /// Bichromie : noir → `color` (Ring rouge, Terminal vert).
    case duotone(Color)
    /// Teinte : désaturation `amount` (0–1) puis multiplication par `color` (cuivre, sépia, bleu glace).
    case tint(Color, amount: Double)
    case blur(CGFloat)
    /// Pixelisée en `blocks` colonnes, bichromie `color`.
    case pixelated(Color, blocks: Int)
}

/// Halo radial qui dérive de `from` à `to` (fond animé de Verre). Rayon en fraction de la plus grande dimension.
struct ThemeBlob {
    var color: Color
    var from: UnitPoint
    var to: UnitPoint
    var radius: CGFloat
}

/// Formes du thème (lot A4).
enum ThemeShape {
    /// Rayon « pilule » : RoundedRectangle le ramène à la moitié de la hauteur (Verre, Patinoire).
    static let pill: CGFloat = 999
}

/// Filet intérieur d'une carte : bande en haut (`edge: .top`) ou contour intérieur (`edge: nil`).
struct ThemeInnerLine {
    var color: Color
    var width: CGFloat
    var edge: Edge? = .top
}

/// Ombre dure : décalée, sans flou.
struct ThemeHardShadow {
    var color: Color
    var x: CGFloat
    var y: CGFloat
}

/// Style du bouton principal (PrimaryButton). `.standard` = rendu d'avant le lot A4.
struct ThemeButton {
    enum Fill {
        case accent                  // Color.forge (avant A4)
        case color(Color)            // Verre : blanc 92 % ; Terminal : .clear + bordure
        case gradient(ThemeGradient) // Forge : #FF9A3D → #F06A10
    }
    var fill: Fill = .accent
    /// Encre du style plein. nil = onAccent.
    var ink: Color? = nil
    /// Bordure du style plein (Arcade 2 pt #0A0420 ; Terminal 1 pt #39FF88). nil = aucune.
    var border: (color: Color, width: CGFloat)? = nil
    /// Rayon, toutes tailles. nil = 14 / 12 / 10 (grand, moyen, petit) ; ThemeShape.pill = pilule.
    var radius: CGFloat? = nil
    /// Halo du style plein (Forge orange, Terminal vert). nil = aucun.
    var halo: (color: Color, radius: CGFloat)? = nil
    var hardShadow: ThemeHardShadow? = nil
    /// Casse du libellé (tous styles). nil = telle quelle.
    var textCase: Text.Case? = nil
    /// Libellé encadré (Terminal : « [ saisir ] »). Le libellé d'accessibilité reste le titre seul.
    var labelPrefix = ""
    var labelSuffix = ""

    static let standard = ThemeButton()

    /// Libellé affiché : casse (fr_CA) puis préfixe et suffixe.
    func displayTitle(_ title: String) -> String {
        let locale = Locale(identifier: "fr_CA")
        let cased: String
        switch textCase {
        case .uppercase?: cased = title.uppercased(with: locale)
        case .lowercase?: cased = title.lowercased(with: locale)
        default: cased = title
        }
        return labelPrefix + cased + labelSuffix
    }
}

/// Mouvement du thème (lot A5) : ressorts d'appui et animations d'apparition. `.standard` = avant A5.
/// « Réduire les animations » (règle commune de THEMES_SPEC) : aucun ressort ni effet d'appui,
/// apparitions = fondu court `reducedFade` sans déplacement ni zoom, fond animé figé (ThemeBackground.resolved).
struct ThemeMotion {
    /// Appui sur un bouton (SpringButtonStyle, échelle donnée par l'appelant, 0,97 par défaut).
    var press: Animation = .spring(response: 0.3, dampingFraction: 0.7)
    /// Appui rapide (ScaleButtonStyle, échelle 0,95).
    var pressQuick: Animation = .spring(response: 0.2, dampingFraction: 0.7)
    /// Apparition (appearAnimation) : fondu + montée de `appearOffset` pt.
    var appear: Animation = .spring(response: 0.42, dampingFraction: 0.82)
    var appearOffset = CGSize(width: 0, height: 10)   // Patinoire : glisse latérale (x)
    /// Apparition marquée (hotAppear) : fondu + zoom depuis `hotAppearScale`.
    var hotAppear: Animation = .spring(response: 0.55, dampingFraction: 0.60)
    var hotAppearScale: CGFloat = 0.88

    /// Fondu court qui remplace toute apparition quand Réduire les animations est actif.
    static let reducedFade: Animation = .easeOut(duration: 0.15)
    static let standard = ThemeMotion()

    func pressAnimation(_ animation: Animation, reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation }
    func pressScale(_ scale: CGFloat, reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : scale }
    func appearAnimation(delay: Double, reduceMotion: Bool) -> Animation { reduceMotion ? Self.reducedFade : appear.delay(delay) }
    func appearOffset(reduceMotion: Bool) -> CGSize { reduceMotion ? .zero : appearOffset }
    func hotAppearAnimation(delay: Double, reduceMotion: Bool) -> Animation { reduceMotion ? Self.reducedFade : hotAppear.delay(delay) }
    func hotAppearScale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : hotAppearScale }
}

/// Fond d'écran du thème, posé sur `background` par AmbientBackground.
enum ThemeBackground {
    case solid                                   // `background` seul
    case gradient(ThemeGradient)
    /// Lueur radiale (Forge : orange rgba(255,106,26,0.38) au bas de l'écran) ; `radius` en fraction
    /// de la plus grande dimension de l'écran.
    case radialGlow(color: Color, center: UnitPoint, radius: CGFloat)
    case texture(ThemeTexture)
    /// Halos qui dérivent (aller-retour en `period` s) ; period nil = figés sur `from`.
    case blobs([ThemeBlob], period: Double?)
    /// Braises qui montent (cycle `period` s) ; period nil = figées.
    case embers(Color, count: Int, period: Double?)
    /// Plusieurs fonds superposés (dans l'ordre).
    indirect case layers([ThemeBackground])

    var isAnimated: Bool {
        switch self {
        case .animated: return true
        case .blobs(_, let period), .embers(_, _, let period): return period != nil
        case .layers(let layers): return layers.contains { $0.isAnimated }
        default: return false
        }
    }

    /// Fond effectivement rendu : Réduire les animations fige tout fond animé.
    func resolved(reduceMotion: Bool) -> ThemeBackground {
        guard reduceMotion else { return self }
        switch self {
        case .animated(let base, _, _): return .gradient(base)
        case .blobs(let blobs, _): return .blobs(blobs, period: nil)
        case .embers(let color, let count, _): return .embers(color, count: count, period: nil)
        case .layers(let layers): return .layers(layers.map { $0.resolved(reduceMotion: true) })
        default: return self
        }
    }
    /// `base` fixe + `overlay` dont l'opacité va de 0 à 1 et revient, sur `period` secondes.
    /// Réduire les animations (iOS) : `base` seul, sans mouvement.
    case animated(base: ThemeGradient, overlay: ThemeGradient, period: Double)
}

struct ThemeIdentity {
    /// true : accent et couleurs sémantiques jamais remplacés par du gris, même si
    /// accentDistribution == .surgical (Arctic). Le mode surgical lui-même est inchangé.
    var keepsSemanticColors = false
    var status: ThemeStatusColors = .system
    var background: ThemeBackground = .solid
    /// Halos radiaux d'AmbientBackground (couleur d'écran en haut à droite, accent en bas).
    var ambientHalos = true
    /// Matière des cartes (glassCard). nil = remplissage `surfaceCard`.
    var material: Material? = nil
    /// Police du corps (Font.appHeadline, appBody, appLabel, appCaption, appMicro).
    var bodyFont: ThemeFont = .system(.default)
    /// Police des titres et chiffres (appTitle, appHero, appCardHero, appCardMetric ; pas Focus).
    /// nil = police système au design du thème (titleFontDesign / heroFontDesign).
    var titleFont: ThemeFont? = nil
    /// Formes (A4). Rayon et bordure des cartes : palette (cardCornerRadius, cardBorderWidth/Color).
    /// Remplissage dégradé des cartes (Forge). nil = matière ou `surfaceCard`.
    var cardFill: ThemeGradient? = nil
    /// Filet intérieur des cartes (Ring : rouge 3 pt en haut ; Forge : reflet 1 pt). nil = aucun.
    var cardInnerLine: ThemeInnerLine? = nil
    /// Ombre dure décalée des cartes (Arcade : 4 pt, 4 pt, #C6FF00). nil = aucune.
    var cardHardShadow: ThemeHardShadow? = nil
    /// Rayon des puces (CGFloat.appPillRadius : AppBadge et petits chips). `ThemeShape.pill` = pilule.
    var chipRadius: CGFloat = 6
    /// Rayon des champs de saisie (CGFloat.appFieldRadius).
    var fieldRadius: CGFloat = 12
    /// Bouton principal (PrimaryButton).
    var button: ThemeButton = .standard
    /// Ressorts et apparitions (A5). Réduire les animations : voir ThemeMotion.
    var motion: ThemeMotion = .standard
    /// Badges de profil du Catalogue (Force = compound_heavy, Hypertrophie = compound_hypertrophy).
    /// nil = couleur de statut du profil sur fond à 15 %.
    var tags: ThemeTagColors? = nil
    /// « Ce qui pèse » / « Ce qui tient » et tons défavorable / favorable (Santé, réveil du matin).
    /// nil = statusOrange / accent.
    var weighs: Color? = nil
    var holds: Color? = nil
    /// Libellés de section (SectionLabel). nil = onBackground à 40 %, police système 11 pt.
    var sectionLabel: ThemeSectionLabel? = nil
    /// Taille de Font.appTitle. nil = 22 pt.
    var titleSize: CGFloat? = nil
    /// Traitement de la photo d'ambiance du Dashboard.
    var photo: ThemePhotoTreatment = .none

    static let standard = ThemeIdentity()

    static let aurora = ThemeIdentity(background: .animated(
        base: ThemeGradient(colors: [Color(hex: "0B3D2E"), Color(hex: "0E4D5C"), Color(hex: "2A1B4D")],
                            start: .topLeading, end: .bottomTrailing),
        overlay: ThemeGradient(colors: [Color(hex: "0E4D5C"), Color(hex: "2A1B4D"), Color(hex: "0B3D2E")],
                               start: .bottomLeading, end: .topTrailing),
        period: 8))
    static let surgical = ThemeIdentity(status: .desaturated)

    static let arctic: ThemeIdentity = {
        let c = AppThemeColors.arctic
        return ThemeIdentity(keepsSemanticColors: true, status: ThemeStatusColors(
            green: c.success, orange: c.warning, blue: c.info,
            purple: Color(white: 0.58), yellow: Color(white: 0.62), cyan: Color(white: 0.52), red: c.danger,
            trendPositive: c.success, trendNeutral: c.warning, trendNegative: c.danger,
            accentOnSurface: nil, moonlight: Color(white: 0.80), onSuccess: .white))
    }()

    static let electricLight: ThemeIdentity = {
        let c = AppThemeColors.electricLight
        return ThemeIdentity(status: ThemeStatusColors(
            green: .green, orange: .orange, blue: c.info, purple: .purple, yellow: .yellow,
            cyan: c.chartPalette[1], red: .red,
            trendPositive: Color(hex: "FFFF33"), trendNeutral: Color(hex: "FF9500"), trendNegative: Color(hex: "FF6B6B"),
            accentOnSurface: Color(hex: "FFFF33"), moonlight: Color(hex: "E8EDF5"), onSuccess: .white),
            ambientHalos: false)
    }()

    static let pearl: ThemeIdentity = {
        let s = ThemeStatusColors.system
        return ThemeIdentity(status: ThemeStatusColors(
            green: s.green, orange: s.orange, blue: s.blue, purple: s.purple, yellow: s.yellow, cyan: s.cyan, red: s.red,
            trendPositive: s.trendPositive, trendNeutral: s.trendNeutral, trendNegative: s.trendNegative,
            accentOnSurface: nil, moonlight: s.moonlight, onSuccess: .white))
    }()
}

extension AppThemeOption {
    var identity: ThemeIdentity {
        switch self {
        case .arctic:                          return .arctic
        case .electricLight:                   return .electricLight
        case .pearl:                           return .pearl
        case .monochrome, .sinCity, .goldNoir: return .surgical
        case .aurora:                          return .aurora
        case .titanium, .oledBlack, .blood, .carbonFiber, .copperNoir, .electric, .matrix,
             .obsidianIce, .cyberRose, .tokyo, .holographic, .desert, .brutalist, .liquidGlass:
            return .standard
        case .noir: return .noir
        case .ring: return .ring
        case .forge: return .forge
        case .verre: return .verre
        case .terminal: return .terminal
        case .arcade: return .arcade
        case .expedition: return .expedition
        case .patinoire: return .patinoire
        }
    }

    /// Accent et couleurs sémantiques remplacés par du gris (mode surgical, sauf keepsSemanticColors).
    var desaturatesSemantics: Bool {
        colors.accentDistribution == .surgical && !identity.keepsSemanticColors
    }
}

// MARK: - Theme Colors

struct AppThemeColors {
    let accent:          Color
    let accentLight:     Color
    let accentMuted:     Color
    let onAccent:        Color
    let selectedControlBackground: Color
    let selectedControlForeground: Color
    let background:      Color
    let surfaceCard:     Color
    let surfaceElevated: Color
    let surfaceInset:    Color
    let textPrimary:     Color
    let onBackground:    Color   // texte sur le fond (diverge d'onSurface uniquement en Electric Light)
    let onSurface:       Color   // texte sur les cards
    let textSecondary:   Color
    let textMuted:       Color
    let separator:       Color
    let separatorSubtle: Color
    let separatorStrong: Color
    let danger:          Color
    let success:         Color
    let warning:         Color
    let info:            Color

    // Matière & Profondeur
    let cardCornerRadius: CGFloat
    let cardBorderWidth:  CGFloat
    let cardBorderColor:  Color
    let cardShadowColor:  Color
    let cardShadowRadius: CGFloat
    let cardShadowOffset: CGSize
    let cardGlowColor:    Color
    let cardGlowRadius:   CGFloat

    // Palette graphiques ordonnée (5 couleurs, index cyclé via chartColor(_:))
    let chartPalette: [Color]

    // Matière globale & identité — absorbés ici pour que chaque thème soit autocontenu
    let accentGradientColors: [Color]
    let identityLayer:        IdentityLayerStyle

    // Typographie par thème — appHero & appTitle lisent ces tokens au re-render
    let heroFontDesign:  Font.Design
    let titleFontDesign: Font.Design
    let displayWeight:   Font.Weight

    // ORPHAN depuis 8825fdf (suppression du modifier .glassCardAccent) —
    // conservé pour limiter le diff sur les 14 thèmes. À supprimer si aucun
    // usage n'émerge, ou à re-consommer sous un modifier au contrat de contraste explicite.
    let cardAccentFillOpacity: Double
    let cardAccentStrokeOpacity: Double

    // Style structurel des cards — levier visuel principal de différenciation entre thèmes
    let cardStyle: CardStyle
    let accentDistribution: AccentDistribution

    // Taille de base des métriques hero dans les cartes Dashboard
    // appCardHero = heroNumberSize, appCardMetric = heroNumberSize - 6
    let heroNumberSize: CGFloat

    // Typographie des titres de sections (SectionLabel)
    let sectionTitleTracking:   CGFloat
    let sectionTitleUppercased: Bool
}

// MARK: - Règle design : teintes de fond exclusives par thème (catalogue 9)
// Noir pur (Monochrome) · Micro rouge-chaud (Sin City) · Rouge-brun (Blood)
// Vert forêt (Electric) · Phosphore vert froid (Matrix) · Nuit violet (Tokyo)
// Océan teal-bleu (Arctic) · Micro doré (Gold Noir) · Sable brun (Desert)
// Tout nouveau thème revendique une teinte de fond non prise ou se distingue
// au test 1-seconde face à tous les thèmes existants, fond sur fond.
extension AppThemeColors {

    // Le Refus. Noir absolu, blanc chirurgical — les surfaces n'ont pas de couleur, seule l'info existe.
    // accentDistribution: .surgical — le blanc n'apparaît qu'en foreground explicite.
    // cardStyle: .flat sans shadow → la bordure white@0.12/0.5px est le seul délimiteur. Ne pas toucher.
    static let monochrome = AppThemeColors(
        accent:          .white,
        accentLight:     Color(hex: "AEAEB2"),
        accentMuted:     Color(hex: "F2F2F7"),
        onAccent:        .black,
        selectedControlBackground: .white,
        selectedControlForeground: .black,
        background:      .black,
        surfaceCard:     Color(hex: "2A2A2E"),
        surfaceElevated: Color(hex: "2C2C2E"),
        surfaceInset:    Color(hex: "0D0D0F"),
        textPrimary:     .white,
        onBackground:    .white,
        onSurface:       .white,
        textSecondary:   Color.white.opacity(0.6),
        textMuted:       Color.white.opacity(0.3),
        separator:       Color.white.opacity(0.07),
        separatorSubtle: Color.white.opacity(0.04),
        separatorStrong: Color.white.opacity(0.10),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "32D74B"),
        warning:         Color(hex: "FFD60A"),
        info:            Color(hex: "64D2FF"),
        cardCornerRadius: 4,
        cardBorderWidth:  0.5,
        cardBorderColor:  Color.white.opacity(0.12),
        cardShadowColor:  .clear,
        cardShadowRadius: 0,
        cardShadowOffset: CGSize(width: 0, height: 0),
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:          [.white, Color.white.opacity(0.65), Color.white.opacity(0.45),
                                Color.white.opacity(0.30), Color.white.opacity(0.18)],
        accentGradientColors:  [.white, Color(hex: "A0A0A0")],
        identityLayer:         .scanlines(opacity: 0.04),  // 0.02 imperceptible ; 0.04 = grain monacal
        heroFontDesign:        .default,
        titleFontDesign:       .default,
        displayWeight:         .thin,
        cardAccentFillOpacity:   0.0,   // surgical — surfaces sans couleur
        cardAccentStrokeOpacity: 0.0,   // surgical — stroke overlay supprimé
        cardStyle:               .flat,
        accentDistribution:      .surgical,
        heroNumberSize:        36,
        sectionTitleTracking:  2.0,
        sectionTitleUppercased: true
    )

    // Titane — métal premium, automobile et précision.
    static let titanium = AppThemeColors(
        accent:          Color(hex: "8EB6D9"),
        accentLight:     Color(hex: "D7DEE5"),
        accentMuted:     Color(hex: "455564"),
        onAccent:        Color(hex: "0B1117"),
        selectedControlBackground: Color(hex: "8EB6D9"),
        selectedControlForeground: Color(hex: "0B1117"),
        background:      Color(hex: "111418"),
        surfaceCard:     Color(hex: "1B2026"),
        surfaceElevated: Color(hex: "252C34"),
        surfaceInset:    Color(hex: "0D1014"),
        textPrimary:     Color(hex: "EDF2F5"),
        onBackground:    Color(hex: "EDF2F5"),
        onSurface:       Color(hex: "EDF2F5"),
        textSecondary:   Color(hex: "AAB8C2"),
        textMuted:       Color(hex: "66737D"),
        separator:       Color(hex: "8EB6D9").opacity(0.18),
        separatorSubtle: Color(hex: "8EB6D9").opacity(0.09),
        separatorStrong: Color(hex: "8EB6D9").opacity(0.30),
        danger:          Color(hex: "FF5C5C"),
        success:         Color(hex: "42D889"),
        warning:         Color(hex: "E8A83E"),
        info:            Color(hex: "78C9F5"),
        cardCornerRadius: 14,
        cardBorderWidth:  1,
        cardBorderColor:  Color(hex: "8EB6D9").opacity(0.25),
        cardShadowColor:  Color.black.opacity(0.55),
        cardShadowRadius: 12,
        cardShadowOffset: CGSize(width: 0, height: 4),
        cardGlowColor:    Color(hex: "8EB6D9").opacity(0.10),
        cardGlowRadius:   8,
        chartPalette:     [Color(hex: "8EB6D9"), Color(hex: "D7DEE5"), Color(hex: "42D889"), Color(hex: "E8A83E"), Color(hex: "78C9F5")],
        accentGradientColors: [Color(hex: "8EB6D9"), Color(hex: "455564")],
        identityLayer:    .none,
        heroFontDesign:   .rounded,
        titleFontDesign:  .rounded,
        displayWeight:    .semibold,
        cardAccentFillOpacity: 0.06,
        cardAccentStrokeOpacity: 0.20,
        cardStyle:        .raised,
        accentDistribution: .pervasive,
        heroNumberSize:   40,
        sectionTitleTracking: 1.4,
        sectionTitleUppercased: true
    )

    // Obsidienne glacée — verre noir et bleu froid haute technologie.
    static let obsidianIce = AppThemeColors(
        accent:          Color(hex: "7FDBFF"),
        accentLight:     Color(hex: "A9F0FF"),
        accentMuted:     Color(hex: "173A4A"),
        onAccent:        Color(hex: "041018"),
        selectedControlBackground: Color(hex: "7FDBFF"),
        selectedControlForeground: Color(hex: "041018"),
        background:      Color(hex: "05080C"),
        surfaceCard:     Color(hex: "0D131A"),
        surfaceElevated: Color(hex: "131E28"),
        surfaceInset:    Color(hex: "030609"),
        textPrimary:     Color(hex: "E8F7FF"),
        onBackground:    Color(hex: "E8F7FF"),
        onSurface:       Color(hex: "E8F7FF"),
        textSecondary:   Color(hex: "8EB6C8"),
        textMuted:       Color(hex: "496271"),
        separator:       Color(hex: "7FDBFF").opacity(0.18),
        separatorSubtle: Color(hex: "7FDBFF").opacity(0.08),
        separatorStrong: Color(hex: "7FDBFF").opacity(0.32),
        danger:          Color(hex: "FF5F56"),
        success:         Color(hex: "43D17A"),
        warning:         Color(hex: "F3B43F"),
        info:            Color(hex: "7FDBFF"),
        cardCornerRadius: 18,
        cardBorderWidth:  1,
        cardBorderColor:  Color(hex: "7FDBFF").opacity(0.28),
        cardShadowColor:  Color.black.opacity(0.65),
        cardShadowRadius: 18,
        cardShadowOffset: CGSize(width: 0, height: 5),
        cardGlowColor:    Color(hex: "7FDBFF").opacity(0.22),
        cardGlowRadius:   16,
        chartPalette:     [Color(hex: "7FDBFF"), Color(hex: "A9F0FF"), Color(hex: "43D17A"), Color(hex: "F3B43F"), Color(hex: "B18CFF")],
        accentGradientColors: [Color(hex: "7FDBFF"), Color(hex: "173A4A")],
        identityLayer:    .none,
        heroFontDesign:   .rounded,
        titleFontDesign:  .rounded,
        displayWeight:    .medium,
        cardAccentFillOpacity: 0.08,
        cardAccentStrokeOpacity: 0.24,
        cardStyle:        .floating,
        accentDistribution: .pervasive,
        heroNumberSize:   40,
        sectionTitleTracking: 1.1,
        sectionTitleUppercased: false
    )

    // OLED Black — minimalisme noir absolu, sans glow.
    static let oledBlack = AppThemeColors(
        accent:          Color(hex: "7CFFB2"),
        accentLight:     Color(hex: "B8FFD1"),
        accentMuted:     Color(hex: "16452B"),
        onAccent:        Color(hex: "001A0A"),
        selectedControlBackground: Color(hex: "7CFFB2"),
        selectedControlForeground: Color(hex: "001A0A"),
        background:      Color.black,
        surfaceCard:     Color(hex: "080808"),
        surfaceElevated: Color(hex: "101010"),
        surfaceInset:    Color(hex: "030303"),
        textPrimary:     Color(hex: "F2F2F2"),
        onBackground:    Color(hex: "F2F2F2"),
        onSurface:       Color(hex: "F2F2F2"),
        textSecondary:   Color(hex: "B8B8B8"),
        textMuted:       Color(hex: "707070"),
        separator:       Color.white.opacity(0.14),
        separatorSubtle: Color.white.opacity(0.07),
        separatorStrong: Color.white.opacity(0.24),
        danger:          Color(hex: "FF5A5F"),
        success:         Color(hex: "7CFFB2"),
        warning:         Color(hex: "F0C75E"),
        info:            Color(hex: "72CFFF"),
        cardCornerRadius: 6,
        cardBorderWidth:  1,
        cardBorderColor:  Color.white.opacity(0.14),
        cardShadowColor:  .clear,
        cardShadowRadius: 0,
        cardShadowOffset: .zero,
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:     [Color(hex: "7CFFB2"), Color(hex: "72CFFF"), Color(hex: "F0C75E"), Color(hex: "FF6A5E"), Color(hex: "C0C0C0")],
        accentGradientColors: [Color(hex: "7CFFB2"), Color(hex: "16452B")],
        identityLayer:    .none,
        heroFontDesign:   .monospaced,
        titleFontDesign:  .monospaced,
        displayWeight:    .medium,
        cardAccentFillOpacity: 0.02,
        cardAccentStrokeOpacity: 0.10,
        cardStyle:        .flat,
        accentDistribution: .pervasive,
        heroNumberSize:   38,
        sectionTitleTracking: 1.8,
        sectionTitleUppercased: true
    )

    // Film noir, détective. Tout est noir et blanc sauf le sang.
    // accentDistribution: .surgical — le rouge #FF1E1E ne touche AUCUNE surface structurelle.
    // Séparateurs/bordures/fills = blanc@opacity. Le rouge sort uniquement en foreground explicite.
    static let sinCity = AppThemeColors(
        accent:          Color(hex: "FF1E1E"),
        accentLight:     Color(hex: "FF5555"),
        accentMuted:     Color(hex: "1A0000"),
        onAccent:        Color(hex: "F0F0F0"),
        selectedControlBackground: .white,
        selectedControlForeground: .black,
        background:      Color(hex: "060403"),
        surfaceCard:     Color(hex: "1A1410"),
        surfaceElevated: Color(hex: "160C0A"),
        surfaceInset:    Color(hex: "040202"),
        textPrimary:     .white,
        onBackground:    .white,
        onSurface:       .white,
        textSecondary:   Color.white.opacity(0.45),
        textMuted:       Color.white.opacity(0.22),
        separator:       Color.white.opacity(0.06),
        separatorSubtle: Color.white.opacity(0.03),
        separatorStrong: Color.white.opacity(0.10),
        danger:          Color(hex: "FF5500"),
        success:         Color(hex: "32D74B"),
        warning:         Color(hex: "FFD60A"),
        info:            Color(hex: "64D2FF"),
        cardCornerRadius: 2,
        cardBorderWidth:  0.5,
        cardBorderColor:  Color.white.opacity(0.08),
        cardShadowColor:  .clear,
        cardShadowRadius: 0,
        cardShadowOffset: .zero,
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:          [.white, Color(white: 0.75), Color(white: 0.55),
                                Color(white: 0.38), Color(white: 0.22)],
        accentGradientColors:  [.white, Color(hex: "C0C0C0")],
        identityLayer:         .filmGrain(opacity: 0.05),
        heroFontDesign:        .default,
        titleFontDesign:       .serif,
        displayWeight:         .black,
        cardAccentFillOpacity:   0.0,
        cardAccentStrokeOpacity: 0.0,
        cardStyle:               .flat,
        accentDistribution:      .surgical,
        heroNumberSize:        42,
        sectionTitleTracking:  1.5,
        sectionTitleUppercased: true
    )

    // La Matière / La Blessure. Vous êtes à l'intérieur — immergé, pas spectateur.
    // textSecondary/Muted teinté dans le monde rouge (plus de gris neutres qui brisent l'immersion).
    // Glow drastiquement réduit — le sang séché ne pulse pas.
    static let blood = AppThemeColors(
        accent:          Color(hex: "C0392B"),
        accentLight:     Color(hex: "E74C3C"),
        accentMuted:     Color(hex: "4A1010"),
        onAccent:        .white,
        selectedControlBackground: Color(hex: "C0392B"),
        selectedControlForeground: .white,
        background:      Color(hex: "3D0C0C"),
        surfaceCard:     Color(hex: "5A1818"),
        surfaceElevated: Color(hex: "5A1616"),
        surfaceInset:    Color(hex: "300808"),
        textPrimary:     Color(hex: "FFF0E8"),
        onBackground:    Color(hex: "FFF0E8"),
        onSurface:       Color(hex: "FFF0E8"),
        textSecondary:   Color(hex: "D09090"),  // rose-rouge atténué — reste dans le monde
        textMuted:       Color(hex: "7A5252"),  // brun-rouge sombre — muet mais teinté
        separator:       Color(hex: "C0392B").opacity(0.20),
        separatorSubtle: Color(hex: "C0392B").opacity(0.10),
        separatorStrong: Color(hex: "C0392B").opacity(0.35),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "2ECC71"),
        warning:         Color(hex: "F39C12"),
        info:            Color(hex: "64D2FF"),
        cardCornerRadius: 12,                            // moins pill-shaped — dureté viscérale
        cardBorderWidth:  1.0,
        cardBorderColor:  Color(hex: "C0392B").opacity(0.30),
        cardShadowColor:  Color(hex: "1A0404").opacity(0.55),
        cardShadowRadius: 20,
        cardShadowOffset: CGSize(width: 0, height: 5),
        cardGlowColor:    Color(hex: "C0392B").opacity(0.08), // chaleur ambiante, pas halo pulsant
        cardGlowRadius:   12,
        chartPalette:          [Color(hex: "E74C3C"), Color(hex: "F39C12"), Color(hex: "27AE60"),
                                Color(hex: "2980B9"), Color(hex: "8E44AD")],
        accentGradientColors:  [Color(hex: "E74C3C"), Color(hex: "7B241C")],
        identityLayer:         .bloodVein(opacity: 0.07),
        heroFontDesign:        .default,                 // organique/lourd, pas chaleureux/sportif
        titleFontDesign:       .default,
        displayWeight:         .heavy,
        cardAccentFillOpacity:   0.14,
        cardAccentStrokeOpacity: 0.25,
        cardStyle:               .floating,
        accentDistribution:      .pervasive,
        heroNumberSize:          44,
        sectionTitleTracking:    0.8,
        sectionTitleUppercased: false
    )

    // Le Danger / Haute Tension. Signal d'alarme industriel — intensité maximale justifiée.
    // Pas de réduction des fills/glows — le jaune qui envahit EST la feature.
    static let electric = AppThemeColors(
        accent:          Color(hex: "D9FF2F"),
        accentLight:     Color(hex: "F0FF8A"),
        accentMuted:     Color(hex: "34420F"),
        onAccent:        Color(hex: "101500"),
        selectedControlBackground: Color(hex: "D9FF2F"),
        selectedControlForeground: Color(hex: "101500"),
        background:      Color(hex: "070B0D"),
        surfaceCard:     Color(hex: "121A1D"),
        surfaceElevated: Color(hex: "182328"),
        surfaceInset:    Color(hex: "05090B"),
        textPrimary:     Color(hex: "F3F7E8"),
        onBackground:    Color(hex: "F3F7E8"),
        onSurface:       Color(hex: "F3F7E8"),
        textSecondary:   Color(hex: "AAB89A"),
        textMuted:       Color(hex: "82907A"),
        separator:       Color(hex: "D9FF2F").opacity(0.16),
        separatorSubtle: Color(hex: "D9FF2F").opacity(0.08),
        separatorStrong: Color(hex: "D9FF2F").opacity(0.26),
        danger:          Color(hex: "FF5B5B"),
        success:         Color(hex: "4DDB9A"),
        warning:         Color(hex: "FFB547"),
        info:            Color(hex: "55D6FF"),
        cardCornerRadius: 10,
        cardBorderWidth:  1.0,
        cardBorderColor:  Color(hex: "D9FF2F").opacity(0.22),
        cardShadowColor:  Color.black.opacity(0.65),
        cardShadowRadius: 12,
        cardShadowOffset: CGSize(width: 0, height: 4),
        cardGlowColor:    Color(hex: "D9FF2F").opacity(0.18),
        cardGlowRadius:   14,
        chartPalette:          [Color(hex: "D9FF2F"), Color(hex: "55D6FF"), Color(hex: "FFB547"),
                                Color(hex: "C77DFF"), Color(hex: "FF5B5B")],
        accentGradientColors:  [Color(hex: "D9FF2F"), Color(hex: "86A800")],
        identityLayer:         .cyberGrid(opacity: 0.04),
        heroFontDesign:        .monospaced,
        titleFontDesign:       .default,
        displayWeight:         .semibold,
        cardAccentFillOpacity:   0.08,
        cardAccentStrokeOpacity: 0.18,
        cardStyle:               .floating,
        accentDistribution:      .pervasive,
        heroNumberSize:          40,
        sectionTitleTracking:    2.0,
        sectionTitleUppercased: true
    )

    // La Console / Code Froid. textPrimary == accent : lire les données = lire l'interface.
    // Pas d'ombres colorées sur un terminal CRT. Panneaux qui recèdent, données au premier plan.
    static let matrix = AppThemeColors(
        accent:          Color(hex: "00FF66"),
        accentLight:     Color(hex: "66FFB2"),
        accentMuted:     Color(hex: "003311"),
        onAccent:        Color(hex: "002000"),
        selectedControlBackground: Color(hex: "00FF66"),
        selectedControlForeground: Color(hex: "002000"),
        background:      Color(hex: "002000"),
        surfaceCard:     Color(hex: "103C10"),
        surfaceElevated: Color(hex: "143814"),
        surfaceInset:    Color(hex: "001800"),
        textPrimary:     Color(hex: "00FF66"),
        onBackground:    Color(hex: "00FF66"),
        onSurface:       Color(hex: "00FF66"),
        textSecondary:   Color(hex: "00994D"),
        textMuted:       Color(hex: "004422"),
        separator:       Color(hex: "00FF66").opacity(0.08),
        separatorSubtle: Color(hex: "00FF66").opacity(0.04),
        separatorStrong: Color(hex: "00FF66").opacity(0.16),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "00FF66"),
        warning:         Color(hex: "FFFF00"),
        info:            Color(hex: "00CFFF"),
        cardCornerRadius: 0,
        cardBorderWidth:  2.0,
        cardBorderColor:  Color(hex: "00FF66").opacity(0.30),
        cardShadowColor:  .clear,                        // terminaux ne projettent pas d'ombres colorées
        cardShadowRadius: 0,
        cardShadowOffset: CGSize(width: 0, height: 2),
        cardGlowColor:    Color(hex: "00FF66").opacity(0.12),
        cardGlowRadius:   16,
        chartPalette:          [Color(hex: "00FF66"), Color(hex: "00CFFF"), Color(hex: "FFFF00"),
                                Color(hex: "FF6B2B"), Color(hex: "CC00FF")],
        accentGradientColors:  [Color(hex: "00FF66"), Color(hex: "007733")],
        identityLayer:         .scanlines(opacity: 0.09), // grain CRT présent — le vieux moniteur a une texture
        heroFontDesign:        .monospaced,
        titleFontDesign:       .monospaced,
        displayWeight:         .medium,
        cardAccentFillOpacity:   0.08,                   // panneaux qui recèdent, données au premier plan
        cardAccentStrokeOpacity: 0.25,
        cardStyle:               .outlined,
        accentDistribution:      .pervasive,
        heroNumberSize:        38,
        sectionTitleTracking:  2.5,
        sectionTitleUppercased: true
    )

    // Cyber Rose — mode fashion néon, magenta et cyan sur fond noir.
    static let cyberRose = AppThemeColors(
        accent:          Color(hex: "FF4FA3"),
        accentLight:     Color(hex: "FF9BCB"),
        accentMuted:     Color(hex: "5A1745"),
        onAccent:        Color(hex: "180713"),
        selectedControlBackground: Color(hex: "FF4FA3"),
        selectedControlForeground: Color(hex: "180713"),
        background:      Color(hex: "120816"),
        surfaceCard:     Color(hex: "211029"),
        surfaceElevated: Color(hex: "2B1436"),
        surfaceInset:    Color(hex: "0B050F"),
        textPrimary:     Color(hex: "FFF0F8"),
        onBackground:    Color(hex: "FFF0F8"),
        onSurface:       Color(hex: "FFF0F8"),
        textSecondary:   Color(hex: "C59AB5"),
        textMuted:       Color(hex: "79536E"),
        separator:       Color(hex: "FF4FA3").opacity(0.18),
        separatorSubtle: Color(hex: "FF4FA3").opacity(0.08),
        separatorStrong: Color(hex: "FF4FA3").opacity(0.30),
        danger:          Color(hex: "FF5A67"),
        success:         Color(hex: "39D98A"),
        warning:         Color(hex: "FFB347"),
        info:            Color(hex: "55DFFF"),
        cardCornerRadius: 20,
        cardBorderWidth:  1,
        cardBorderColor:  Color(hex: "FF4FA3").opacity(0.28),
        cardShadowColor:  Color.black.opacity(0.60),
        cardShadowRadius: 18,
        cardShadowOffset: CGSize(width: 0, height: 5),
        cardGlowColor:    Color(hex: "FF4FA3").opacity(0.24),
        cardGlowRadius:   20,
        chartPalette:     [Color(hex: "FF4FA3"), Color(hex: "55DFFF"), Color(hex: "9D75FF"), Color(hex: "FFB347"), Color(hex: "39D98A")],
        accentGradientColors: [Color(hex: "FF4FA3"), Color(hex: "55DFFF")],
        identityLayer:    .none,
        heroFontDesign:   .rounded,
        titleFontDesign:  .rounded,
        displayWeight:    .bold,
        cardAccentFillOpacity: 0.10,
        cardAccentStrokeOpacity: 0.28,
        cardStyle:        .floating,
        accentDistribution: .pervasive,
        heroNumberSize:   42,
        sectionTitleTracking: 0.7,
        sectionTitleUppercased: false
    )

    // Le Néon / Pluie sur Neon. Rose = signal néon. Violet = nuit mouillée qui l'absorbe.
    // Fond et surfaces inchangés — le violet reste le ciel, le rose prend tout le reste.
    static let tokyo = AppThemeColors(
        accent:          Color(hex: "FF6B9E"),
        accentLight:     Color(hex: "FFB3D1"),
        accentMuted:     Color(hex: "4A1030"),
        onAccent:        .black,
        selectedControlBackground: Color(hex: "FF6B9E"),
        selectedControlForeground: Color(hex: "12063A"),
        background:      Color(hex: "1A0A48"),
        surfaceCard:     Color(hex: "2A1B7A"),
        surfaceElevated: Color(hex: "2A1972"),
        surfaceInset:    Color(hex: "12063A"),
        textPrimary:     Color(hex: "F0E8FF"),
        onBackground:    Color(hex: "F0E8FF"),
        onSurface:       Color(hex: "F0E8FF"),
        textSecondary:   Color(hex: "9B8FC0"),
        textMuted:       Color(hex: "554870"),
        separator:       Color(hex: "FF6B9E").opacity(0.08),
        separatorSubtle: Color(hex: "FF6B9E").opacity(0.04),
        separatorStrong: Color(hex: "FF6B9E").opacity(0.16),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "34C759"),
        warning:         Color(hex: "FFD60A"),
        info:            Color(hex: "00D4FF"),
        cardCornerRadius: 28,
        cardBorderWidth:  1.0,
        cardBorderColor:  Color(hex: "FF6B9E").opacity(0.22),
        cardShadowColor:  Color(hex: "FF6B9E").opacity(0.18),
        cardShadowRadius: 12,
        cardShadowOffset: CGSize(width: 0, height: 4),
        cardGlowColor:    Color(hex: "FF6B9E").opacity(0.25),
        cardGlowRadius:   25,
        chartPalette:          [Color(hex: "FF6B9E"), Color(hex: "8B5CF6"), Color(hex: "00D4FF"),
                                Color(hex: "F59E0B"), Color(hex: "34C759")],
        accentGradientColors:  [Color(hex: "FF6B9E"), Color(hex: "8B5CF6")],
        identityLayer:         .neonHalo(color: Color(hex: "FF6B9E"), intensity: 0.30),
        heroFontDesign:        .rounded,
        titleFontDesign:       .rounded,
        displayWeight:         .bold,
        cardAccentFillOpacity:   0.15,
        cardAccentStrokeOpacity: 0.25,
        cardStyle:               .floating,
        accentDistribution:      .pervasive,
        heroNumberSize:          44,
        sectionTitleTracking:    0.3,
        sectionTitleUppercased: false
    )

    // Holographique — spectre premium contenu dans des surfaces bleu nuit.
    static let holographic = AppThemeColors(
        accent:          Color(hex: "7EE7FF"),
        accentLight:     Color(hex: "C98CFF"),
        accentMuted:     Color(hex: "27355C"),
        onAccent:        Color(hex: "07111B"),
        selectedControlBackground: Color(hex: "7EE7FF"),
        selectedControlForeground: Color(hex: "07111B"),
        background:      Color(hex: "090B16"),
        surfaceCard:     Color(hex: "121629"),
        surfaceElevated: Color(hex: "1A2040"),
        surfaceInset:    Color(hex: "070914"),
        textPrimary:     Color(hex: "F2F0FF"),
        onBackground:    Color(hex: "F2F0FF"),
        onSurface:       Color(hex: "F2F0FF"),
        textSecondary:   Color(hex: "A9A7C8"),
        textMuted:       Color(hex: "666782"),
        separator:       Color(hex: "7EE7FF").opacity(0.18),
        separatorSubtle: Color(hex: "7EE7FF").opacity(0.08),
        separatorStrong: Color(hex: "C98CFF").opacity(0.26),
        danger:          Color(hex: "FF6685"),
        success:         Color(hex: "51D6A1"),
        warning:         Color(hex: "F5C15D"),
        info:            Color(hex: "7EE7FF"),
        cardCornerRadius: 22,
        cardBorderWidth:  1,
        cardBorderColor:  Color(hex: "C98CFF").opacity(0.28),
        cardShadowColor:  Color.black.opacity(0.60),
        cardShadowRadius: 18,
        cardShadowOffset: CGSize(width: 0, height: 5),
        cardGlowColor:    Color(hex: "7EE7FF").opacity(0.18),
        cardGlowRadius:   18,
        chartPalette:     [Color(hex: "7EE7FF"), Color(hex: "C98CFF"), Color(hex: "FF7DB7"), Color(hex: "F5C15D"), Color(hex: "51D6A1")],
        accentGradientColors: [Color(hex: "7EE7FF"), Color(hex: "C98CFF"), Color(hex: "FF7DB7")],
        identityLayer:    .none,
        heroFontDesign:   .rounded,
        titleFontDesign:  .rounded,
        displayWeight:    .medium,
        cardAccentFillOpacity: 0.08,
        cardAccentStrokeOpacity: 0.24,
        cardStyle:        .floating,
        accentDistribution: .pervasive,
        heroNumberSize:   42,
        sectionTitleTracking: 0.8,
        sectionTitleUppercased: false
    )

    // La Glace / Le Seul Thème Clair. Fond glace + cards blanches. Texte foncé partout — inversion complète.
    // Accent = ombre dans la glace (#1A5F8A). cardStyle: .raised — ombre froide délimite les cards. Zéro glow.
    static let arctic = AppThemeColors(
        accent:          Color(hex: "1A5F8A"),
        accentLight:     Color(hex: "4A8FB5"),
        accentMuted:     Color(hex: "C5E0F0"),      // tint léger chips/badges
        onAccent:        Color(hex: "FFFFFF"),       // blanc sur bleu foncé — 6.9:1
        selectedControlBackground: Color(hex: "1A5F8A"),
        selectedControlForeground: .white,
        background:      Color(hex: "EAF4FF"),       // glace bleue
        surfaceCard:     Color(hex: "FFFFFF"),       // cards blanches
        surfaceElevated: Color(hex: "F5FAFF"),
        surfaceInset:    Color(hex: "D8ECFA"),
        textPrimary:     Color(hex: "0D1F2D"),       // 15.1:1 sur fond glace
        onBackground:    Color(hex: "0D1F2D"),       // = textPrimary, pas de divergence
        onSurface:       Color(hex: "0D1F2D"),
        textSecondary:   Color(hex: "4A6A7A"),       // 5.2:1 ✓ AA
        textMuted:       Color(hex: "6A8A9A"),       // 3.3:1 — muted intentionnel
        separator:       Color(hex: "1A5F8A").opacity(0.15),
        separatorSubtle: Color(hex: "1A5F8A").opacity(0.08),
        separatorStrong: Color(hex: "1A5F8A").opacity(0.28),
        danger:          Color(hex: "C0392B"),       // rouge foncé lisible sur clair
        success:         Color(hex: "1A7A40"),       // vert foncé lisible sur clair
        warning:         Color(hex: "9A5C00"),       // ambre foncé lisible sur clair
        info:            Color(hex: "1A5F8A"),
        cardCornerRadius: 20,
        cardBorderWidth:  1.0,
        cardBorderColor:  Color(hex: "1A5F8A").opacity(0.10),
        cardShadowColor:  Color(hex: "0D1F2D").opacity(0.10), // ombre froide — délimiteur principal
        cardShadowRadius: 10,
        cardShadowOffset: CGSize(width: 0, height: 3),
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:          [Color(hex: "1A5F8A"), Color(hex: "E85D04"), Color(hex: "1A7A40"),
                                Color(hex: "8B5CF6"), Color(hex: "E53E3E")],
        accentGradientColors:  [Color(hex: "1A5F8A"), Color(hex: "4A8FB5")],
        identityLayer:         .arcticFrost(opacity: 0.06),
        heroFontDesign:        .rounded,
        titleFontDesign:       .rounded,
        displayWeight:         .semibold,
        cardAccentFillOpacity:   0.0,
        cardAccentStrokeOpacity: 0.10,
        cardStyle:               .raised,
        accentDistribution:      .surgical,
        heroNumberSize:          40,
        sectionTitleTracking:    1.2,
        sectionTitleUppercased: false
    )

    // Perle — luxe clair, doux et minéral.
    static let pearl = AppThemeColors(
        accent:          Color(hex: "7C8FA6"),
        accentLight:     Color(hex: "AAB6C5"),
        accentMuted:     Color(hex: "D7C9B5"),
        onAccent:        .black,
        selectedControlBackground: Color(hex: "61758F"),
        selectedControlForeground: .white,
        background:      Color(hex: "F6F5F2"),
        surfaceCard:     .white,
        surfaceElevated: Color(hex: "FBFAF8"),
        surfaceInset:    Color(hex: "ECE9E3"),
        textPrimary:     Color(hex: "20242A"),
        onBackground:    Color(hex: "20242A"),
        onSurface:       Color(hex: "20242A"),
        textSecondary:   Color(hex: "59636E"),
        textMuted:       Color(hex: "8C9298"),
        separator:       Color(hex: "7C8FA6").opacity(0.20),
        separatorSubtle: Color(hex: "7C8FA6").opacity(0.10),
        separatorStrong: Color(hex: "7C8FA6").opacity(0.32),
        danger:          Color(hex: "B83A3A"),
        success:         Color(hex: "287A4D"),
        warning:         Color(hex: "976000"),
        info:            Color(hex: "356B9A"),
        cardCornerRadius: 18,
        cardBorderWidth:  1,
        cardBorderColor:  Color(hex: "7C8FA6").opacity(0.18),
        cardShadowColor:  Color(hex: "59636E").opacity(0.16),
        cardShadowRadius: 10,
        cardShadowOffset: CGSize(width: 0, height: 3),
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:     [Color(hex: "7C8FA6"), Color(hex: "D7C9B5"), Color(hex: "287A4D"), Color(hex: "976000"), Color(hex: "356B9A")],
        accentGradientColors: [Color(hex: "7C8FA6"), Color(hex: "D7C9B5")],
        identityLayer:    .none,
        heroFontDesign:   .rounded,
        titleFontDesign:  .rounded,
        displayWeight:    .semibold,
        cardAccentFillOpacity: 0.04,
        cardAccentStrokeOpacity: 0.12,
        cardStyle:        .raised,
        accentDistribution: .pervasive,
        heroNumberSize:   40,
        sectionTitleTracking: 1.0,
        sectionTitleUppercased: false
    )

    // Fibre de carbone — performance industrielle et mécanique.
    static let carbonFiber = AppThemeColors(
        accent:          Color(hex: "FF6B2C"),
        accentLight:     Color(hex: "FF9A6A"),
        accentMuted:     Color(hex: "5A2616"),
        onAccent:        Color(hex: "160A04"),
        selectedControlBackground: Color(hex: "FF6B2C"),
        selectedControlForeground: Color(hex: "160A04"),
        background:      Color(hex: "0B0C0D"),
        surfaceCard:     Color(hex: "151719"),
        surfaceElevated: Color(hex: "1D2023"),
        surfaceInset:    Color(hex: "08090A"),
        textPrimary:     Color(hex: "F1F3F4"),
        onBackground:    Color(hex: "F1F3F4"),
        onSurface:       Color(hex: "F1F3F4"),
        textSecondary:   Color(hex: "A9B0B6"),
        textMuted:       Color(hex: "687078"),
        separator:       Color(hex: "A9B0B6").opacity(0.18),
        separatorSubtle: Color(hex: "A9B0B6").opacity(0.08),
        separatorStrong: Color(hex: "A9B0B6").opacity(0.32),
        danger:          Color(hex: "FF5147"),
        success:         Color(hex: "42D17A"),
        warning:         Color(hex: "F1B33F"),
        info:            Color(hex: "70CFFF"),
        cardCornerRadius: 8,
        cardBorderWidth:  1.5,
        cardBorderColor:  Color(hex: "A9B0B6").opacity(0.32),
        cardShadowColor:  Color.black.opacity(0.70),
        cardShadowRadius: 10,
        cardShadowOffset: CGSize(width: 0, height: 4),
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:     [Color(hex: "FF6B2C"), Color(hex: "A9B0B6"), Color(hex: "70CFFF"), Color(hex: "F1B33F"), Color(hex: "42D17A")],
        accentGradientColors: [Color(hex: "FF6B2C"), Color(hex: "A9B0B6")],
        identityLayer:    .none,
        heroFontDesign:   .monospaced,
        titleFontDesign:  .default,
        displayWeight:    .bold,
        cardAccentFillOpacity: 0.05,
        cardAccentStrokeOpacity: 0.18,
        cardStyle:        .raised,
        accentDistribution: .pervasive,
        heroNumberSize:   40,
        sectionTitleTracking: 1.6,
        sectionTitleUppercased: true
    )

    // Cuivre noir — luxe sombre, cuivre chaud et crème rosée.
    static let copperNoir = AppThemeColors(
        accent:          Color(hex: "C47A44"),
        accentLight:     Color(hex: "E8C3A4"),
        accentMuted:     Color(hex: "55301D"),
        onAccent:        Color(hex: "160B05"),
        selectedControlBackground: Color(hex: "C47A44"),
        selectedControlForeground: Color(hex: "160B05"),
        background:      Color(hex: "0C0908"),
        surfaceCard:     Color(hex: "18110E"),
        surfaceElevated: Color(hex: "241814"),
        surfaceInset:    Color(hex: "090605"),
        textPrimary:     Color(hex: "FFF1E7"),
        onBackground:    Color(hex: "FFF1E7"),
        onSurface:       Color(hex: "FFF1E7"),
        textSecondary:   Color(hex: "C9A895"),
        textMuted:       Color(hex: "7E6255"),
        separator:       Color(hex: "C47A44").opacity(0.18),
        separatorSubtle: Color(hex: "C47A44").opacity(0.08),
        separatorStrong: Color(hex: "C47A44").opacity(0.30),
        danger:          Color(hex: "D94B45"),
        success:         Color(hex: "48B878"),
        warning:         Color(hex: "D9A13B"),
        info:            Color(hex: "75C8E8"),
        cardCornerRadius: 14,
        cardBorderWidth:  1,
        cardBorderColor:  Color(hex: "C47A44").opacity(0.26),
        cardShadowColor:  Color.black.opacity(0.65),
        cardShadowRadius: 14,
        cardShadowOffset: CGSize(width: 0, height: 5),
        cardGlowColor:    Color(hex: "C47A44").opacity(0.08),
        cardGlowRadius:   8,
        chartPalette:     [Color(hex: "C47A44"), Color(hex: "E8C3A4"), Color(hex: "48B878"), Color(hex: "D9A13B"), Color(hex: "75C8E8")],
        accentGradientColors: [Color(hex: "C47A44"), Color(hex: "E8C3A4")],
        identityLayer:    .none,
        heroFontDesign:   .default,
        titleFontDesign:  .serif,
        displayWeight:    .semibold,
        cardAccentFillOpacity: 0.05,
        cardAccentStrokeOpacity: 0.18,
        cardStyle:        .raised,
        accentDistribution: .pervasive,
        heroNumberSize:   40,
        sectionTitleTracking: 1.2,
        sectionTitleUppercased: false
    )

    // Coffre suisse à minuit. L'or n'apparaît qu'une fois par écran — foreground uniquement.
    // accentDistribution: .surgical — zéro fill/stroke doré sur les surfaces structurelles.
    // La bordure crème @0.06 est un fantôme de bord ; la séparation principale vient du delta surface/fond.
    static let goldNoir = AppThemeColors(
        accent:          Color(hex: "D4AF37"),
        accentLight:     Color(hex: "FFF7D6"),
        accentMuted:     Color(hex: "2A1C05"),
        onAccent:        Color(hex: "201408"),
        selectedControlBackground: Color(hex: "D4AF37"),
        selectedControlForeground: Color(hex: "201408"),
        background:      Color(hex: "201408"),
        surfaceCard:     Color(hex: "3A2A18"),
        surfaceElevated: Color(hex: "322412"),
        surfaceInset:    Color(hex: "160C05"),
        textPrimary:     Color(hex: "FFF7D6"),
        onBackground:    Color(hex: "FFF7D6"),
        onSurface:       Color(hex: "FFF7D6"),
        textSecondary:   Color(hex: "B8A488"),           // crème chaude, moins saturé que l'or
        textMuted:       Color(hex: "7A6840"),
        separator:       Color(hex: "D4AF37").opacity(0.08),
        separatorSubtle: Color(hex: "D4AF37").opacity(0.04),
        separatorStrong: Color(hex: "D4AF37").opacity(0.14),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "32D74B"),
        warning:         Color(hex: "FF9F0A"),
        info:            Color(hex: "64D2FF"),
        cardCornerRadius: 12,
        cardBorderWidth:  1.0,                           // fine = raffinement
        cardBorderColor:  Color(hex: "FFF7D6").opacity(0.06), // fantôme de bord, paroi du coffre
        cardShadowColor:  Color(hex: "110800").opacity(0.65), // ombre sombre = profondeur, pas dorée
        cardShadowRadius: 8,
        cardShadowOffset: CGSize(width: 0, height: 2),
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:          [Color(hex: "D4AF37"), Color(hex: "FFF7D6"), Color(hex: "B8860B"),
                                Color(hex: "8B6914"), Color(hex: "C4A959")],
        accentGradientColors:  [Color(hex: "D4AF37"), Color(hex: "B8860B")],
        identityLayer:         .goldFiligree(opacity: 0.06),
        heroFontDesign:        .serif,
        titleFontDesign:       .serif,
        displayWeight:         .semibold,
        cardAccentFillOpacity:   0.0,                    // surgical — zéro fill doré
        cardAccentStrokeOpacity: 0.0,                    // surgical — zéro stroke overlay
        cardStyle:               .raised,
        accentDistribution:      .surgical,              // levier principal
        heroNumberSize:        36,
        sectionTitleTracking:  2.2,                      // espacement gravure formelle
        sectionTitleUppercased: true
    )

    // Instrument clair sous tension — fond minéral, surfaces lumineuses, accent acid-lime réservé.
    static let electricLight = AppThemeColors(
        accent:          Color(hex: "647800"),
        accentLight:     Color(hex: "CBEA16"),
        accentMuted:     Color(hex: "EEF5B8"),
        onAccent:        .white,
        selectedControlBackground: Color(hex: "CBEA16"),
        selectedControlForeground: Color(hex: "11140A"),
        background:      Color(hex: "F6F7EF"),
        surfaceCard:     Color(hex: "FCFCF7"),
        surfaceElevated: Color(hex: "EEF0E6"),
        surfaceInset:    Color(hex: "E5E8DC"),
        textPrimary:     Color(hex: "151811"),
        onBackground:    Color(hex: "151811"),
        onSurface:       Color(hex: "151811"),
        textSecondary:   Color(hex: "555B4D"),
        textMuted:       Color(hex: "777D6D"),
        separator:       Color(hex: "151811").opacity(0.12),
        separatorSubtle: Color(hex: "151811").opacity(0.07),
        separatorStrong: Color(hex: "151811").opacity(0.22),
        danger:          Color(hex: "B42318"),
        success:         Color(hex: "217A45"),
        warning:         Color(hex: "8A5A00"),
        info:            Color(hex: "1F6091"),
        cardCornerRadius: 16,
        cardBorderWidth:  1.0,
        cardBorderColor:  Color(hex: "151811").opacity(0.10),
        cardShadowColor:  Color(hex: "151811").opacity(0.16),
        cardShadowRadius: 12,
        cardShadowOffset: CGSize(width: 0, height: 3),
        cardGlowColor:    .clear,
        cardGlowRadius:   0,
        chartPalette:          [Color(hex: "647800"), Color(hex: "356B9A"), Color(hex: "2D7A4F"),
                                Color(hex: "B5473C"), Color(hex: "7564A8")],
        accentGradientColors:  [Color(hex: "A9C700"), Color(hex: "DDF53A")],
        identityLayer:         .none,
        heroFontDesign:        .monospaced,
        titleFontDesign:       .default,
        displayWeight:         .semibold,
        cardAccentFillOpacity:   0.06,
        cardAccentStrokeOpacity: 0.22,
        cardStyle:               .raised,
        accentDistribution:      .pervasive,
        heroNumberSize:          40,
        sectionTitleTracking:    2.0,
        sectionTitleUppercased: true
    )

    // Lumière du nord sur ciel noir. Fond sombre traversé d'un gradient émeraude→cyan→violet (animé).
    // accentDistribution: .pervasive — l'émeraude tinte les surfaces à 0.10, cardStyle .floating pour le halo.
    // identityLayer: .none — le gradient animé est l'identité, pas besoin de texture canvas.
    static let aurora = AppThemeColors(
        accent:          Color(hex: "2EE6A6"),
        accentLight:     Color(hex: "80F0CC"),
        accentMuted:     Color(hex: "051A12"),
        onAccent:        Color(hex: "030F0A"),
        selectedControlBackground: Color(hex: "2EE6A6"),
        selectedControlForeground: Color(hex: "030F0A"),
        background:      Color(hex: "060810"),
        surfaceCard:     Color(hex: "0F1320").opacity(0.72),
        surfaceElevated: Color(hex: "121828"),
        surfaceInset:    Color(hex: "030510"),
        textPrimary:     Color(hex: "EAF6F0"),
        onBackground:    Color(hex: "EAF6F0"),
        onSurface:       Color(hex: "EAF6F0"),
        textSecondary:   Color(hex: "8AA89E"),
        textMuted:       Color(hex: "3D5A54"),
        separator:       Color(hex: "1C3A3A").opacity(0.25),
        separatorSubtle: Color(hex: "1C3A3A").opacity(0.12),
        separatorStrong: Color(hex: "1C3A3A").opacity(0.40),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "32D74B"),
        warning:         Color(hex: "FFD60A"),
        info:            Color(hex: "64D2FF"),
        cardCornerRadius: 16,
        cardBorderWidth:  1.0,
        cardBorderColor:  Color(hex: "1C3A3A").opacity(0.35),
        cardShadowColor:  Color(hex: "030810").opacity(0.55),
        cardShadowRadius: 14,
        cardShadowOffset: CGSize(width: 0, height: 4),
        cardGlowColor:    Color(hex: "2EE6A6").opacity(0.06),
        cardGlowRadius:   14,
        chartPalette:          [Color(hex: "2EE6A6"), Color(hex: "64D2FF"), Color(hex: "8B5CF6"),
                                Color(hex: "F59E0B"), Color(hex: "FF6B9E")],
        accentGradientColors:  [Color(hex: "0B3D2E"), Color(hex: "0E4D5C"), Color(hex: "2A1B4D")],
        identityLayer:         .none,
        heroFontDesign:        .default,
        titleFontDesign:       .default,
        displayWeight:         .semibold,
        cardAccentFillOpacity:   0.10,
        cardAccentStrokeOpacity: 0.25,
        cardStyle:               .floating,
        accentDistribution:      .pervasive,
        heroNumberSize:        40,
        sectionTitleTracking:  1.0,
        sectionTitleUppercased: false
    )

    // Camp d'entraînement, 16h, chaleur crue. Terracotta = la terre, pas le luxe.
    // accentDistribution: .pervasive — le sable doré est une variation de la terre, pas un accent décoratif.
    // Pas de glow — lumière crue de plein jour, pas de néon.
    static let desert = AppThemeColors(
        accent:          Color(hex: "E9C46A"),
        accentLight:     Color(hex: "F4D08A"),
        accentMuted:     Color(hex: "4A2C08"),
        onAccent:        Color(hex: "2C1810"),
        selectedControlBackground: Color(hex: "E9C46A"),
        selectedControlForeground: Color(hex: "2C1810"),
        background:      Color(hex: "5C3D2E"),
        surfaceCard:     Color(hex: "7A5A48"),
        surfaceElevated: Color(hex: "7A5542"),
        surfaceInset:    Color(hex: "4A3020"),
        textPrimary:     Color(hex: "FFF0DC"),
        onBackground:    Color(hex: "FFF0DC"),
        onSurface:       Color(hex: "FFF0DC"),
        textSecondary:   Color(hex: "C49A6C"),
        textMuted:       Color(hex: "B08070"),
        separator:       Color(hex: "D4A373").opacity(0.18),
        separatorSubtle: Color(hex: "D4A373").opacity(0.10),
        separatorStrong: Color(hex: "D4A373").opacity(0.32),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "32D74B"),
        warning:         Color(hex: "FFD60A"),
        info:            Color(hex: "64D2FF"),
        cardCornerRadius: 16,
        cardBorderWidth:  0.5,
        cardBorderColor:  Color(hex: "D4A373").opacity(0.28),
        cardShadowColor:  Color(hex: "2A1208").opacity(0.55),
        cardShadowRadius: 14,
        cardShadowOffset: CGSize(width: 0, height: 5),
        cardGlowColor:    .clear,                        // pas de glow — lumière crue
        cardGlowRadius:   0,
        chartPalette:          [Color(hex: "E9C46A"), Color(hex: "D4A373"), Color(hex: "F4A261"),
                                Color(hex: "264653"), Color(hex: "2A9D8F")],
        accentGradientColors:  [Color(hex: "E9C46A"), Color(hex: "D4A373")],
        identityLayer:         .filmGrain(opacity: 0.06), // grain de terre craquelée
        heroFontDesign:        .default,                  // rustique, pas engravement serif
        titleFontDesign:       .default,
        displayWeight:         .bold,                     // les chiffres frappent
        cardAccentFillOpacity:   0.14,
        cardAccentStrokeOpacity: 0.10,                   // contour réduit — matière, pas dorure
        cardStyle:               .raised,
        accentDistribution:      .pervasive,
        heroNumberSize:        40,
        sectionTitleTracking:  1.2,                      // tension, pas décontraction
        sectionTitleUppercased: true
    )

    // La fonte, brute et sans excuse. Bordures noires épaisses, ombres dures décalées (pas de flou),
    // couleurs plates, typo black. Rupture assumée avec l'ADN sombre/premium des autres thèmes.
    // accentDistribution: .pervasive — obligatoire pour que cardBorderColor white@0.90 ne soit pas
    // écrasé par l'override surgical (white@0.08) dans GlassCard.
    // cardStyle: .raised — active l'ombre dure (cardShadowRadius: 0 + offset 4/4), désactive le glow.
    static let brutalist = AppThemeColors(
        accent:          Color(hex: "FF4D00"),       // orange brûlé plat
        accentLight:     Color(hex: "FF7A40"),
        accentMuted:     Color(hex: "2A0F00"),
        onAccent:        Color(hex: "0A0A0A"),       // noir sur orange — lisibilité maximum
        selectedControlBackground: Color(hex: "FF4D00"),
        selectedControlForeground: Color(hex: "0A0A0A"),
        background:      Color(hex: "0A0A0A"),       // fond plat, zéro gradient
        surfaceCard:     Color(hex: "141414"),       // surface plate opaque
        surfaceElevated: Color(hex: "1C1C1C"),
        surfaceInset:    Color(hex: "050505"),
        textPrimary:     .white,
        onBackground:    .white,
        onSurface:       .white,
        textSecondary:   Color(hex: "A0A0A0"),
        textMuted:       Color(hex: "606060"),
        separator:       Color.white.opacity(0.20),
        separatorSubtle: Color.white.opacity(0.10),
        separatorStrong: Color.white.opacity(0.40),
        danger:          Color(hex: "FF3030"),       // rouge plat
        success:         Color(hex: "00C040"),       // vert plat
        warning:         Color(hex: "FFD000"),       // jaune plat
        info:            Color(hex: "00B0FF"),       // bleu plat
        cardCornerRadius: 4,                         // presque carré
        cardBorderWidth:  2.5,                       // ÉPAISSES
        cardBorderColor:  Color.white.opacity(0.90), // stroke brutalist
        cardShadowColor:  .black,                    // noir opaque pur, pas de flou
        cardShadowRadius: 0,                         // SwiftUI radius 0 = ombre dure pixel-perfect
        cardShadowOffset: CGSize(width: 4, height: 4),
        cardGlowColor:    .clear,                    // zéro glow — brutalist nu
        cardGlowRadius:   0,
        chartPalette:          [Color(hex: "FF4D00"), .white, Color(hex: "FFD000"),
                                Color(hex: "00C040"), Color(hex: "00B0FF")],
        accentGradientColors:  [Color(hex: "FF4D00"), Color(hex: "CC3D00")],
        identityLayer:         .none,                // brutalist nu, aucune texture overlay
        heroFontDesign:        .default,
        titleFontDesign:       .default,
        displayWeight:         .black,               // typo black — spec
        cardAccentFillOpacity:   1.0,                // couleurs plates, accent solide
        cardAccentStrokeOpacity: 1.0,
        cardStyle:               .raised,            // active shadow, désactive glow
        accentDistribution:      .pervasive,         // REQUIS pour stroke white@0.90 (cf. audit)
        heroNumberSize:        48,                   // gros et lourd
        sectionTitleTracking:  2.0,
        sectionTitleUppercased: true                 // CAPS
    )

    // Le verre poussé au bout. Translucidité forte (card @0.45), reflets de bord, radial bleu ambient.
    // accentDistribution: .pervasive — bleu visible, glow naturel via AmbientBackground.forge.
    // cardStyle: .floating — glow bleu doux + shadow, signature glass.
    // Déviations Option A (vs spec idéale, pour éviter toute touche au partagé) :
    //   - Pas de vrai blur .ultraThinMaterial (GlassCard fait .fill(Color), pas .background(Material)).
    //     Translucidité réelle préservée — le fond sombre uniforme TrainingOS rend l'absence de flou peu visible.
    //   - Pas de highlight top #FFFFFF@0.30 spécifique (GlassCard a un stroke uniforme).
    //     Compensé par cardBorderColor white@0.22 (légèrement plus brillant que spec @0.18).
    //   - Radial #16203A non explicite — produit naturellement par AmbientBackground via accent .pervasive.
    // Lisibilité texte vérifiée : F0F4FF sur card translucide blendée ≈ #121620 → contraste WCAG ~13:1 ✓
    static let liquidGlass = AppThemeColors(
        accent:          Color(hex: "5B9DFF"),                  // bleu verre lumineux
        accentLight:     Color(hex: "8FBFFF"),
        accentMuted:     Color(hex: "0A1830"),
        onAccent:        Color(hex: "0A1020"),
        selectedControlBackground: Color(hex: "5B9DFF"),
        selectedControlForeground: Color(hex: "0A1020"),
        background:      Color(hex: "0C0E14"),
        surfaceCard:     Color(hex: "1A2030").opacity(0.45),    // très translucide
        surfaceElevated: Color(hex: "1F2638").opacity(0.55),
        surfaceInset:    Color(hex: "060810"),
        textPrimary:     Color(hex: "F0F4FF"),
        onBackground:    Color(hex: "F0F4FF"),
        onSurface:       Color(hex: "F0F4FF"),
        textSecondary:   Color(hex: "9BA8C4"),
        textMuted:       Color(hex: "5A6580"),
        separator:       Color.white.opacity(0.10),
        separatorSubtle: Color.white.opacity(0.05),
        separatorStrong: Color.white.opacity(0.20),
        danger:          Color(hex: "FF453A"),
        success:         Color(hex: "32D74B"),
        warning:         Color(hex: "FFD60A"),
        info:            Color(hex: "64D2FF"),
        cardCornerRadius: 22,                                    // arrondi glass
        cardBorderWidth:  1.0,
        cardBorderColor:  Color.white.opacity(0.22),             // brillant — compense l'absence de highlight top
        cardShadowColor:  Color(hex: "020408").opacity(0.50),
        cardShadowRadius: 18,
        cardShadowOffset: CGSize(width: 0, height: 8),
        cardGlowColor:    Color(hex: "5B9DFF").opacity(0.08),    // glow bleu doux — signature
        cardGlowRadius:   20,
        chartPalette:          [Color(hex: "5B9DFF"), Color(hex: "8FBFFF"), Color(hex: "B580FF"),
                                Color(hex: "FF80B5"), Color(hex: "80FFD4")],
        accentGradientColors:  [Color(hex: "5B9DFF"), Color(hex: "8FBFFF")],
        identityLayer:         .none,                            // la translucidité EST l'identité
        heroFontDesign:        .default,
        titleFontDesign:       .default,
        displayWeight:         .regular,                         // léger, éthéré — pas heavy
        cardAccentFillOpacity:   0.06,                           // spec
        cardAccentStrokeOpacity: 0.18,
        cardStyle:               .floating,                      // glow + shadow
        accentDistribution:      .pervasive,
        heroNumberSize:        44,
        sectionTitleTracking:  0.5,
        sectionTitleUppercased: false
    )
}

// MARK: - AppTheme

final class AppTheme: ObservableObject {
    static let shared = AppTheme()

    private static let storageKey = "app_theme"

    @Published var selectedTheme: AppThemeOption {
        didSet { UserDefaults.standard.set(selectedTheme.rawValue, forKey: Self.storageKey) }
    }

    @Published var refreshToken: UUID = UUID()

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        selectedTheme = AppThemeOption(rawValue: stored) ?? .blood
    }

    func applyTheme(_ option: AppThemeOption) {
        selectedTheme = option
        refreshToken  = UUID()
    }

    var colors: AppThemeColors {
        switch selectedTheme {
        case .monochrome: return .monochrome
        case .titanium:   return .titanium
        case .oledBlack:  return .oledBlack
        case .sinCity:    return .sinCity
        case .blood:      return .blood
        case .carbonFiber: return .carbonFiber
        case .copperNoir: return .copperNoir
        case .goldNoir:   return .goldNoir
        case .electric:   return .electric
        case .matrix:     return .matrix
        case .obsidianIce: return .obsidianIce
        case .cyberRose:  return .cyberRose
        case .tokyo:      return .tokyo
        case .holographic: return .holographic
        case .arctic:     return .arctic
        case .pearl:      return .pearl
        case .desert:        return .desert
        case .electricLight: return .electricLight
        case .aurora:        return .aurora
        case .brutalist:     return .brutalist
        case .liquidGlass:   return .liquidGlass
        case .noir: return .noir
        case .ring: return .ring
        case .forge: return .forge
        case .verre: return .verre
        case .terminal: return .terminal
        case .arcade: return .arcade
        case .expedition: return .expedition
        case .patinoire: return .patinoire
        }
    }

    #if DEBUG
    /// Tests seulement : rend les composants réels avec une identité d'échantillon (valeurs de THEMES_SPEC).
    var identityOverride: ThemeIdentity?
    var identity: ThemeIdentity { identityOverride ?? selectedTheme.identity }
    #else
    var identity: ThemeIdentity { selectedTheme.identity }
    #endif
    var desaturatesSemantics: Bool { selectedTheme.desaturatesSemantics }

    // Raccourcis directs
    var accent: Color {
        return desaturatesSemantics ? .white : colors.accent
    }
    var accentLight: Color {
        return desaturatesSemantics ? .white.opacity(0.7) : colors.accentLight
    }
    var accentMuted:     Color { colors.accentMuted }
    var onAccent: Color {
        return desaturatesSemantics ? .black : colors.onAccent
    }
    var selectedControlBackground: Color { colors.selectedControlBackground }
    var selectedControlForeground: Color { colors.selectedControlForeground }

    var background:      Color { colors.background }
    var surfaceCard:     Color { colors.surfaceCard }
    var surfaceElevated: Color { colors.surfaceElevated }
    var surfaceInset:    Color { colors.surfaceInset }

    var textPrimary:     Color { colors.textPrimary }
    var onBackground:    Color { colors.onBackground }
    var onSurface:       Color { colors.onSurface }
    var textSecondary:   Color { colors.textSecondary }
    var textMuted:       Color { colors.textMuted }
    var separator:       Color { colors.separator }
    var separatorSubtle: Color { colors.separatorSubtle }
    var separatorStrong: Color { colors.separatorStrong }
    var danger: Color {
        return desaturatesSemantics ? Color(white: 0.72) : colors.danger
    }
    var success: Color {
        return desaturatesSemantics ? Color(white: 0.68) : colors.success
    }
    var warning: Color {
        return desaturatesSemantics ? Color(white: 0.55) : colors.warning
    }
    var info: Color {
        return desaturatesSemantics ? Color(white: 0.50) : colors.info
    }

    var cardCornerRadius: CGFloat { colors.cardCornerRadius }
    var cardBorderWidth:  CGFloat { colors.cardBorderWidth }
    var cardBorderColor:  Color   { colors.cardBorderColor }
    var cardShadowColor:  Color   { colors.cardShadowColor }
    var cardShadowRadius: CGFloat { colors.cardShadowRadius }
    var cardShadowOffset: CGSize  { colors.cardShadowOffset }
    var cardGlowColor:    Color   { colors.cardGlowColor }
    var cardGlowRadius:   CGFloat { colors.cardGlowRadius }

    var identityLayer:   IdentityLayerStyle { colors.identityLayer }
    var cardStyle:       CardStyle          { colors.cardStyle }
    var heroNumberSize:          CGFloat { colors.heroNumberSize }
    var sectionTitleTracking:   CGFloat { colors.sectionTitleTracking }
    var sectionTitleUppercased: Bool    { colors.sectionTitleUppercased }
    var heroFontDesign:          Font.Design { colors.heroFontDesign }
    var titleFontDesign:         Font.Design { colors.titleFontDesign }
    var displayWeight:           Font.Weight { colors.displayWeight }
    var cardAccentFillOpacity:   Double      { colors.cardAccentFillOpacity }

    // Palette graphiques — accès par index cyclé
    var chartPalette: [Color] { colors.chartPalette }
    func chartColor(_ index: Int) -> Color { chartPalette[index % chartPalette.count] }

    func accentGradient(startPoint: UnitPoint = .leading, endPoint: UnitPoint = .trailing) -> LinearGradient {
        LinearGradient(colors: colors.accentGradientColors, startPoint: startPoint, endPoint: endPoint)
    }
}

// MARK: - Les 8 thèmes (docs/THEMES_SPEC.md, validée le 8 déc. 2026)
// Jetons de la spec → champs : card → surfaceCard ; text → textPrimary / onBackground / onSurface ;
// text2 → textSecondary ET textMuted (≥ 4,5:1, ThemeContrastTests) ; piste → surfaceInset ;
// segment → surfaceElevated ; icône → accentMuted ; warn → danger / warning / « ce qui pèse » ;
// good → success / « ce qui tient » ; accent → info. Ajustements de contraste : commentaires « contraste ».

extension AppThemeColors {
    static func spec(bg: Color, card: Color, border: Color, borderWidth: CGFloat = 1, radius: CGFloat,
                     text: Color, text2: Color, accent: Color, ink: Color, warn: Color, good: Color,
                     track: Color, segment: Color, icon: Color, separator: Color,
                     shadow: (color: Color, radius: CGFloat, offset: CGSize)? = nil,
                     heroSize: CGFloat = 36) -> AppThemeColors {
        AppThemeColors(
            accent: accent, accentLight: accent, accentMuted: icon, onAccent: ink,
            selectedControlBackground: accent, selectedControlForeground: ink,
            background: bg, surfaceCard: card, surfaceElevated: segment, surfaceInset: track,
            textPrimary: text, onBackground: text, onSurface: text, textSecondary: text2, textMuted: text2,
            separator: separator, separatorSubtle: separator, separatorStrong: separator,
            danger: warn, success: good, warning: warn, info: accent,
            cardCornerRadius: radius, cardBorderWidth: borderWidth, cardBorderColor: border,
            cardShadowColor: shadow?.color ?? .clear, cardShadowRadius: shadow?.radius ?? 0,
            cardShadowOffset: shadow?.offset ?? .zero, cardGlowColor: .clear, cardGlowRadius: 0,
            chartPalette: [accent, good, warn, text2, track],
            accentGradientColors: [accent, accent], identityLayer: .none,
            heroFontDesign: .default, titleFontDesign: .default, displayWeight: .bold,
            cardAccentFillOpacity: 0, cardAccentStrokeOpacity: 0,
            cardStyle: shadow == nil ? .flat : .raised, accentDistribution: .pervasive,
            heroNumberSize: heroSize, sectionTitleTracking: 0, sectionTitleUppercased: true)
    }
}

extension ThemeStatusColors {
    /// Statuts d'un thème de la spec : vert / cyan = good ; orange / jaune / rouge = warn ; bleu = accent
    /// (lisible sur carte) ; violet = text2. Tendances : + good, = text2, − warn.
    static func spec(text: Color, text2: Color, accent: Color, warn: Color, good: Color, onGood: Color,
                     accentOnSurface: Color? = nil) -> ThemeStatusColors {
        ThemeStatusColors(green: good, orange: warn, blue: accentOnSurface ?? accent, purple: text2, yellow: warn,
                          cyan: good, red: warn, trendPositive: good, trendNeutral: text2, trendNegative: warn,
                          accentOnSurface: accentOnSurface, moonlight: text, onSuccess: onGood)
    }
}

// 01 Noir
extension AppThemeColors {
    static let noir: AppThemeColors = .spec(bg: Color(hex: "000000"), card: Color(hex: "0E0E0E"), border: Color(hex: "2A2A2A"), radius: 4,
        text: .white, text2: Color(hex: "A3A3A3"), accent: .white, ink: .black, warn: Color(hex: "D4D4D4"), good: .white,
        track: Color(hex: "262626"), segment: Color(hex: "161616"), icon: Color(hex: "1E1E1E"), separator: Color(hex: "222222"))
}
extension ThemeIdentity {
    static let noir = ThemeIdentity(
        status: .spec(text: .white, text2: Color(hex: "A3A3A3"), accent: .white, warn: Color(hex: "D4D4D4"), good: .white, onGood: .black),
        background: .solid, ambientHalos: false,
        bodyFont: .custom(family: "Inter", weights: [400, 500, 600, 700], fallback: .default),
        titleFont: .custom(family: "InterTight", weights: [800], fallback: .default),
        chipRadius: 3, fieldRadius: 4,
        button: ThemeButton(radius: 4),
        motion: ThemeMotion(press: .easeOut(duration: 0.12), pressQuick: .easeOut(duration: 0.12),
                            appear: .easeOut(duration: 0.12), appearOffset: .zero,
                            hotAppear: .easeOut(duration: 0.12), hotAppearScale: 1),
        tags: ThemeTagColors(forceBackground: .white, forceInk: .black,
                             hypertrophyBackground: Color(hex: "3A3A3A"), hypertrophyInk: .white),
        weighs: Color(hex: "D4D4D4"), holds: .white,
        sectionLabel: ThemeSectionLabel(color: Color(hex: "A3A3A3"), trackingEm: 0.12),
        photo: .monochrome(contrast: 1.4))
}

// 02 Ring
extension AppThemeColors {
    static let ring: AppThemeColors = .spec(bg: Color(hex: "0B0B0B"), card: Color(hex: "151515"), border: Color(hex: "262626"), radius: 0,
        text: .white, text2: Color(hex: "BDBDBD"), accent: Color(hex: "E3141B"), ink: .white, warn: Color(hex: "FF5A5F"), good: .white,
        track: Color(hex: "2A2A2A"), segment: Color(hex: "1A1A1A"), icon: Color(hex: "2A0B0C"), separator: Color(hex: "262626"))
}
extension ThemeIdentity {
    static let ring = ThemeIdentity(
        // contraste : accent #E3141B en texte sur carte #151515 = 3,81:1 → texte d'accent #E83E44 (4,53:1).
        status: .spec(text: .white, text2: Color(hex: "BDBDBD"), accent: Color(hex: "E3141B"), warn: Color(hex: "FF5A5F"), good: .white,
                      onGood: Color(hex: "0B0B0B"), accentOnSurface: Color(hex: "E83E44")),
        background: .texture(.diagonalStripes(a: Color(hex: "0B0B0B"), b: Color(hex: "101010"), angle: 135, width: 22)),
        ambientHalos: false,
        bodyFont: .custom(family: "BarlowCondensed", weights: [500, 600, 700], fallback: .default),
        titleFont: .custom(family: "Anton", weights: [400], fallback: .default),
        cardInnerLine: ThemeInnerLine(color: Color(hex: "E3141B"), width: 3),
        chipRadius: 0, fieldRadius: 0,
        button: ThemeButton(ink: .white, radius: 0, textCase: .uppercase),
        motion: ThemeMotion(press: .spring(response: 0.16, dampingFraction: 0.9),
                            pressQuick: .spring(response: 0.14, dampingFraction: 0.9),
                            appear: .spring(response: 0.28, dampingFraction: 0.9),
                            hotAppear: .spring(response: 0.3, dampingFraction: 0.7)),
        tags: ThemeTagColors(forceBackground: Color(hex: "E3141B"), forceInk: .white,
                             hypertrophyBackground: .white, hypertrophyInk: Color(hex: "0B0B0B")),
        weighs: Color(hex: "FF5A5F"), holds: .white,
        sectionLabel: ThemeSectionLabel(color: Color(hex: "BDBDBD"), trackingEm: 0.08),
        photo: .duotone(Color(hex: "E3141B")))
}

// 03 Forge
extension AppThemeColors {
    static let forge: AppThemeColors = .spec(bg: Color(hex: "16100C"), card: Color(hex: "241B15"), border: Color(hex: "3A2C22"), radius: 6,
        text: Color(hex: "F6EDE4"), text2: Color(hex: "C9B39F"), accent: Color(hex: "FF7A1A"), ink: Color(hex: "1A0E05"), warn: Color(hex: "FF974A"),
        good: Color(hex: "E8C27A"), track: Color(hex: "3A2C22"), segment: Color(hex: "211812"), icon: Color(hex: "2E1E12"), separator: Color(hex: "33261C"))
}
extension ThemeIdentity {
    static let forge = ThemeIdentity(
        // contraste : accent #FF7A1A en texte sur la lueur du fond = 3,77:1 → texte d'accent #FF974B (≥ 4,5:1).
        status: .spec(text: Color(hex: "F6EDE4"), text2: Color(hex: "C9B39F"), accent: Color(hex: "FF7A1A"), warn: Color(hex: "FF974A"),
                      good: Color(hex: "E8C27A"), onGood: Color(hex: "1A0E05"), accentOnSurface: Color(hex: "FF974B")),
        background: .layers([
            .radialGlow(color: Color(red: 1, green: 106 / 255, blue: 26 / 255).opacity(0.38), center: .bottom, radius: 0.7),
            .embers(Color(hex: "FF8A33"), count: 28, period: 16)]),
        ambientHalos: false,
        bodyFont: .custom(family: "IBMPlexSans", weights: [400, 500, 600, 700], fallback: .default),
        titleFont: .custom(family: "BigShouldersDisplay", weights: [700, 800], fallback: .default),
        cardFill: ThemeGradient(colors: [Color(hex: "241B15"), Color(hex: "1B140F")], start: .top, end: .bottom),
        cardInnerLine: ThemeInnerLine(color: Color.white.opacity(0.06), width: 1, edge: nil),
        chipRadius: 4, fieldRadius: 6,
        button: ThemeButton(fill: .gradient(ThemeGradient(colors: [Color(hex: "FF9A3D"), Color(hex: "F06A10")], start: .top, end: .bottom)),
                            ink: Color(hex: "1A0E05"), radius: 6, halo: (Color(hex: "FF7A1A").opacity(0.5), 12), textCase: .uppercase),
        tags: ThemeTagColors(forceBackground: Color(hex: "FF7A1A"), forceInk: Color(hex: "1A0E05"),
                             hypertrophyBackground: Color(hex: "E8C27A"), hypertrophyInk: Color(hex: "1A0E05")),
        // contraste : warn #FF8A33 sur la lueur du fond = 4,18:1 → #FF974A (≥ 4,5:1).
        weighs: Color(hex: "FF974A"), holds: Color(hex: "E8C27A"),
        sectionLabel: ThemeSectionLabel(color: Color(hex: "C9B39F"), trackingEm: 0.08),
        photo: .tint(Color(hex: "D08A55"), amount: 1))
}

// 04 Verre
extension AppThemeColors {
    static let verre: AppThemeColors = .spec(bg: Color(hex: "120E2E"), card: Color(hex: "140E32").opacity(0.42), border: Color.white.opacity(0.22), radius: 22,
        text: .white, text2: Color.white.opacity(0.8), accent: .white, ink: Color(hex: "1B1440"), warn: Color(hex: "FFC5E2"),
        good: Color(hex: "A8F0FF"), track: Color.white.opacity(0.18), segment: Color.white.opacity(0.12),
        icon: Color.white.opacity(0.14), separator: Color.white.opacity(0.14),
        shadow: (Color.black.opacity(0.25), 20, CGSize(width: 0, height: 8)))
}
extension ThemeIdentity {
    static let verre = ThemeIdentity(
        status: .spec(text: .white, text2: Color.white.opacity(0.8), accent: .white, warn: Color(hex: "FFC5E2"),
                      good: Color(hex: "A8F0FF"), onGood: Color(hex: "0B2530")),
        // contraste : aurore à 45 % au plus (text2 blanc 80 % ≥ 4,5:1 sur la zone la plus claire, cyan).
        background: .blobs([
            ThemeBlob(color: Color(hex: "6D4BFF").opacity(0.45), from: UnitPoint(x: 0.1, y: 0.08), to: UnitPoint(x: 0.3, y: 0.2), radius: 0.55),
            ThemeBlob(color: Color(hex: "FF4FA3").opacity(0.45), from: UnitPoint(x: 0.95, y: 0.5), to: UnitPoint(x: 0.75, y: 0.4), radius: 0.5),
            ThemeBlob(color: Color(hex: "1EC8FF").opacity(0.45), from: UnitPoint(x: 0.4, y: 0.98), to: UnitPoint(x: 0.6, y: 0.85), radius: 0.55)],
            period: 30),
        ambientHalos: false, material: .ultraThinMaterial,
        bodyFont: .custom(family: "Manrope", weights: [400, 500, 600, 700], fallback: .rounded),
        titleFont: .custom(family: "Sora", weights: [500, 600, 700], fallback: .rounded),
        cardFill: ThemeGradient(colors: [Color(hex: "140E32").opacity(0.42)], start: .top, end: .bottom),
        chipRadius: ThemeShape.pill, fieldRadius: 16,
        button: ThemeButton(fill: .color(Color.white.opacity(0.92)), ink: Color(hex: "1B1440"), radius: ThemeShape.pill),
        motion: ThemeMotion(press: .spring(response: 0.45, dampingFraction: 0.6),
                            pressQuick: .spring(response: 0.35, dampingFraction: 0.6),
                            appear: .spring(response: 0.6, dampingFraction: 0.75),
                            hotAppear: .spring(response: 0.7, dampingFraction: 0.55)),
        tags: ThemeTagColors(forceBackground: Color(hex: "FFB4D9"), forceInk: Color(hex: "2A0F22"),
                             hypertrophyBackground: Color(hex: "A8F0FF"), hypertrophyInk: Color(hex: "0B2530")),
        // contraste : warn #FFB4D9 = 4,06:1 sur l'aurore → #FFC5E2 (≥ 4,5:1).
        weighs: Color(hex: "FFC5E2"), holds: Color(hex: "A8F0FF"),
        sectionLabel: ThemeSectionLabel(color: Color.white.opacity(0.8), trackingEm: 0.06),
        photo: .blur(18))
}

// 05 Terminal
extension AppThemeColors {
    static let terminal: AppThemeColors = .spec(bg: Color(hex: "030A05"), card: Color(hex: "030A05").opacity(0.9), border: Color(hex: "1E5C36"), radius: 0,
        text: Color(hex: "39FF88"), text2: Color(hex: "8FD9AA"), accent: Color(hex: "39FF88"), ink: Color(hex: "021006"), warn: Color(hex: "FFD23F"),
        good: Color(hex: "39FF88"), track: Color(hex: "0F2A19"), segment: Color(hex: "06150B"), icon: Color(hex: "0A2414"), separator: Color(hex: "123B22"))
}
extension ThemeIdentity {
    static let terminal = ThemeIdentity(
        status: .spec(text: Color(hex: "39FF88"), text2: Color(hex: "8FD9AA"), accent: Color(hex: "39FF88"), warn: Color(hex: "FFD23F"),
                      good: Color(hex: "39FF88"), onGood: Color(hex: "021006")),
        background: .texture(.scanlines(color: Color(hex: "39FF88").opacity(0.045), spacing: 3, lineWidth: 1)),
        ambientHalos: false,
        bodyFont: .custom(family: "JetBrainsMono", weights: [400, 500, 700], fallback: .monospaced),
        titleFont: .custom(family: "JetBrainsMono", weights: [400, 500, 700], fallback: .monospaced),
        chipRadius: 0, fieldRadius: 0,
        button: ThemeButton(fill: .color(.clear), ink: Color(hex: "39FF88"), border: (Color(hex: "39FF88"), 1), radius: 0,
                            halo: (Color(hex: "39FF88").opacity(0.45), 8), textCase: .lowercase,
                            labelPrefix: "[ ", labelSuffix: " ]"),
        motion: ThemeMotion(press: .easeOut(duration: 0.1), pressQuick: .easeOut(duration: 0.1),
                            appear: .easeOut(duration: 0.18), appearOffset: .zero,
                            hotAppear: .easeOut(duration: 0.18), hotAppearScale: 1),
        tags: ThemeTagColors(forceBackground: Color(hex: "39FF88"), forceInk: Color(hex: "021006"),
                             hypertrophyBackground: Color(hex: "FFD23F"), hypertrophyInk: Color(hex: "1A1400")),
        weighs: Color(hex: "FFD23F"), holds: Color(hex: "39FF88"),
        sectionLabel: ThemeSectionLabel(color: Color(hex: "8FD9AA"), textCase: .lowercase, prefix: "> ", suffix: "_"),
        photo: .duotone(Color(hex: "39FF88")))
}

// 06 Arcade
extension AppThemeColors {
    static let arcade: AppThemeColors = .spec(bg: Color(hex: "170A33"), card: Color(hex: "24104D"), border: Color(hex: "0A0420"), borderWidth: 2, radius: 14,
        text: .white, text2: Color(hex: "D2C4F5"), accent: Color(hex: "C6FF00"), ink: Color(hex: "170A33"), warn: Color(hex: "FF5FA2"),
        good: Color(hex: "3DF5FF"), track: Color(hex: "3A2275"), segment: Color(hex: "2B1559"), icon: Color(hex: "331A6B"), separator: Color(hex: "3A2275"),
        heroSize: 28)
}
extension ThemeIdentity {
    static let arcade = ThemeIdentity(
        status: .spec(text: .white, text2: Color(hex: "D2C4F5"), accent: Color(hex: "C6FF00"), warn: Color(hex: "FF5FA2"),
                      good: Color(hex: "3DF5FF"), onGood: Color(hex: "0A1A2A")),
        background: .texture(.dotGrid(color: Color(hex: "2E1766"), spacing: 18, diameter: 3)),
        ambientHalos: false,
        bodyFont: .custom(family: "Rubik", weights: [400, 500, 600, 700], fallback: .rounded),
        titleFont: .custom(family: "PressStart2P", weights: [400], fallback: .monospaced),
        cardHardShadow: ThemeHardShadow(color: Color(hex: "C6FF00"), x: 4, y: 4),
        chipRadius: 10, fieldRadius: 12,
        button: ThemeButton(ink: Color(hex: "170A33"), border: (Color(hex: "0A0420"), 2), radius: 12,
                            hardShadow: ThemeHardShadow(color: Color(hex: "FF2E88"), x: 4, y: 4), textCase: .uppercase),
        motion: ThemeMotion(press: .spring(response: 0.3, dampingFraction: 0.45),
                            pressQuick: .spring(response: 0.22, dampingFraction: 0.45),
                            appear: .spring(response: 0.45, dampingFraction: 0.55),
                            hotAppear: .spring(response: 0.5, dampingFraction: 0.4)),
        // contraste : tagF #FF2E88 / blanc = 3,50:1 → fond #DB2875 (4,59:1).
        tags: ThemeTagColors(forceBackground: Color(hex: "DB2875"), forceInk: .white,
                             hypertrophyBackground: Color(hex: "3DF5FF"), hypertrophyInk: Color(hex: "0A1A2A")),
        weighs: Color(hex: "FF5FA2"), holds: Color(hex: "3DF5FF"),
        sectionLabel: ThemeSectionLabel(color: Color(hex: "D2C4F5"), trackingEm: 0.08),
        titleSize: 20,
        photo: .pixelated(Color(hex: "9A7BFF"), blocks: 48))
}

// 07 Expédition
extension AppThemeColors {
    static let expedition: AppThemeColors = .spec(bg: Color(hex: "F1E9D8"), card: Color(hex: "FBF7EE"), border: Color(hex: "D9CCB2"), radius: 10,
        text: Color(hex: "2A2418"), text2: Color(hex: "5E513B"), accent: Color(hex: "2F5D3A"), ink: Color(hex: "FBF7EE"), warn: Color(hex: "9F451E"),
        good: Color(hex: "2F5D3A"), track: Color(hex: "E3D8C1"), segment: Color(hex: "E6DCC6"), icon: Color(hex: "E4EBDD"), separator: Color(hex: "E6DCC6"),
        shadow: (Color(hex: "CDBF9F"), 0, CGSize(width: 0, height: 1)))
}
extension ThemeIdentity {
    static let expedition = ThemeIdentity(
        status: .spec(text: Color(hex: "2A2418"), text2: Color(hex: "5E513B"), accent: Color(hex: "2F5D3A"), warn: Color(hex: "9F451E"),
                      good: Color(hex: "2F5D3A"), onGood: Color(hex: "FBF7EE")),
        background: .texture(.contourLines(color: Color(hex: "6B4F2A").opacity(0.09), spacing: 26, lineWidth: 1)),
        ambientHalos: false,
        bodyFont: .custom(family: "WorkSans", weights: [400, 500, 600, 700], fallback: .default),
        titleFont: .custom(family: "Fraunces72pt", weights: [500, 600, 700], fallback: .serif),
        chipRadius: 8, fieldRadius: 10,
        button: ThemeButton(ink: Color(hex: "FBF7EE"), radius: 10, hardShadow: ThemeHardShadow(color: Color(hex: "1E3D26"), x: 0, y: 2)),
        motion: ThemeMotion(press: .easeOut(duration: 0.15), pressQuick: .easeOut(duration: 0.15),
                            appear: .easeInOut(duration: 0.3), appearOffset: .zero,
                            hotAppear: .easeInOut(duration: 0.3), hotAppearScale: 1),
        tags: ThemeTagColors(forceBackground: Color(hex: "A4471F"), forceInk: Color(hex: "FBF7EE"),
                             hypertrophyBackground: Color(hex: "2F5D3A"), hypertrophyInk: Color(hex: "FBF7EE")),
        // contraste : warn #A4471F = 4,38:1 sur les courbes de niveau → #9F451E (≥ 4,5:1).
        weighs: Color(hex: "9F451E"), holds: Color(hex: "2F5D3A"),
        sectionLabel: ThemeSectionLabel(color: Color(hex: "5E513B"), trackingEm: 0.08),
        photo: .tint(Color(hex: "D9B88A"), amount: 1))
}

// 08 Patinoire
extension AppThemeColors {
    static let patinoire: AppThemeColors = .spec(bg: Color(hex: "F3F7FB"), card: .white, border: Color(hex: "D6E2EE"), radius: 18,
        text: Color(hex: "0E1B2C"), text2: Color(hex: "43566C"), accent: Color(hex: "1F4FA8"), ink: .white, warn: Color(hex: "BB1A27"),
        good: Color(hex: "1F4FA8"), track: Color(hex: "DCE6F1"), segment: Color(hex: "E7EEF6"), icon: Color(hex: "E3ECF8"), separator: Color(hex: "E7EEF6"),
        shadow: (Color(red: 20 / 255, green: 50 / 255, blue: 90 / 255).opacity(0.08), 16, CGSize(width: 0, height: 6)))
}
extension ThemeIdentity {
    static let patinoire = ThemeIdentity(
        status: .spec(text: Color(hex: "0E1B2C"), text2: Color(hex: "43566C"), accent: Color(hex: "1F4FA8"), warn: Color(hex: "BB1A27"),
                      good: Color(hex: "1F4FA8"), onGood: .white),
        background: .texture(.rinkLines(blue: Color(hex: "1F4FA8").opacity(0.16), red: Color(hex: "D0202E").opacity(0.16), lineWidth: 3)),
        ambientHalos: false,
        bodyFont: .custom(family: "Barlow", weights: [400, 500, 600, 700], fallback: .default),
        titleFont: .custom(family: "SairaCondensed", weights: [500, 600, 700], fallback: .default),
        chipRadius: ThemeShape.pill, fieldRadius: 14,
        button: ThemeButton(ink: .white, radius: 14, textCase: .uppercase),
        motion: ThemeMotion(press: .easeOut(duration: 0.15), pressQuick: .easeOut(duration: 0.12),
                            appear: .easeOut(duration: 0.35), appearOffset: CGSize(width: 24, height: 0),
                            hotAppear: .easeOut(duration: 0.35), hotAppearScale: 1),
        tags: ThemeTagColors(forceBackground: Color(hex: "C21B28"), forceInk: .white,
                             hypertrophyBackground: Color(hex: "1F4FA8"), hypertrophyInk: .white),
        // contraste : warn #C21B28 = 4,34:1 sur la ligne rouge → #BB1A27 (≥ 4,5:1).
        weighs: Color(hex: "BB1A27"), holds: Color(hex: "1F4FA8"),
        sectionLabel: ThemeSectionLabel(color: Color(hex: "43566C"), trackingEm: 0.08),
        photo: .tint(Color(hex: "BFD4EA"), amount: 0.85))
}
