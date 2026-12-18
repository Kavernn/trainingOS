import SwiftUI
import Combine

// MARK: - Theme Option

/// Nom affiché du thème Altitude : seul endroit à changer (la valeur enregistrée reste « altitude »).
let AltitudeDisplayName = "Altitude"

enum AppThemeOption: String, CaseIterable {
    case noir = "noir"
    case ring = "ring"
    case forge = "forge"
    case verre = "verre"
    case terminal = "terminal"
    case arcade = "arcade"
    case expedition = "expedition"
    case patinoire = "patinoire"
    case gameboy = "gameboy"
    case lecteur = "lecteur"
    case altitude = "altitude"

    /// Thème enregistré avant la bascule 21 → 8 (8 déc. 2026) → nouveau thème (THEMES_SPEC, positions de galerie ;
    /// « aurora » nommée en L2C6 par la spec → verre, tokyo (L2C6 réel) → terminal). nil = valeur inconnue.
    static func migrated(fromLegacy rawValue: String) -> AppThemeOption? {
        let legacy: [String: AppThemeOption] = [
            "monochrome": .noir,
            "sinCity": .noir,
            "blood": .ring,
            "carbonFiber": .forge,
            "brutalist": .forge,
            "copperNoir": .forge,
            "goldNoir": .forge,
            "aurora": .verre,
            "cyberRose": .verre,
            "oledBlack": .terminal,
            "matrix": .terminal,
            "tokyo": .terminal,
            "electric": .arcade,
            "desert": .expedition,
            "electricLight": .expedition,
            "arctic": .patinoire,
            "pearl": .patinoire,
            "titanium": .patinoire,
            "obsidianIce": .patinoire,
            "holographic": .patinoire,
            "liquidGlass": .patinoire,
        ]
        return legacy[rawValue]
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .expedition, .patinoire, .gameboy: return .light
        case .noir, .ring, .forge, .verre, .terminal, .arcade, .lecteur, .altitude: return .dark
        }
    }

    var displayName: String {
        switch self {
        case .noir: return "Noir"
        case .ring: return "Ring"
        case .forge: return "Forge"
        case .verre: return "Verre"
        case .terminal: return "Terminal"
        case .arcade: return "Arcade"
        case .expedition: return "Expédition"
        case .patinoire: return "Patinoire"
        case .gameboy: return "Gameboy"
        case .lecteur: return "Lecteur"
        case .altitude: return AltitudeDisplayName
        }
    }

    var previewColor: Color {
        switch self {
        case .noir: return Color(hex: "FFFFFF")
        case .ring: return Color(hex: "E3141B")
        case .forge: return Color(hex: "FF7A1A")
        case .verre: return Color(hex: "6D4BFF")
        case .terminal: return Color(hex: "39FF88")
        case .arcade: return Color(hex: "C6FF00")
        case .expedition: return Color(hex: "2F5D3A")
        case .patinoire: return Color(hex: "1F4FA8")
        case .gameboy: return Color(hex: "0F380F")
        case .lecteur: return Color(hex: "3DFF6E")
        case .altitude: return Color(hex: "FB4F14")
        }
    }

    /// Palette canonique du thème, sans modifier AppTheme.shared.
    var colors: AppThemeColors {
        switch self {
        case .noir: return .noir
        case .ring: return .ring
        case .forge: return .forge
        case .verre: return .verre
        case .terminal: return .terminal
        case .arcade: return .arcade
        case .expedition: return .expedition
        case .patinoire: return .patinoire
        case .gameboy: return .gameboy
        case .lecteur: return .lecteur
        case .altitude: return .altitude
        }
    }

    // Runtime-facing preview roles, resolved without mutating the active theme.
    var resolvedPreviewAccent: Color { colors.accent }
    var resolvedPreviewAccentLight: Color { colors.accentLight }
    var resolvedPreviewOnAccent: Color { colors.onAccent }
    var resolvedPreviewSuccess: Color { colors.success }
    var resolvedPreviewWarning: Color { colors.warning }
    var resolvedPreviewInfo: Color { colors.info }
    var resolvedPreviewDanger: Color { colors.danger }
}

// MARK: - Card Style

enum CardStyle {
    case flat       // border only, no shadow, no glow  (Monochrome, Sin City)
    case outlined   // thick border, no shadow, no glow (Matrix)
    case floating   // border + glow + shadow           (Blood, Electric, Tokyo, Arctic)
    case raised     // border + shadow, no glow         (Gold Noir, Desert)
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
    /// Grille de pixels LCD : lignes de `lineWidth` pt tous les `spacing` pt, sur les deux axes (Gameboy : #0F380F 7 %, 3 pt).
    case pixelGrid(color: Color, spacing: CGFloat, lineWidth: CGFloat)
    /// Stries verticales de `lineWidth` pt tous les `spacing` pt (Lecteur : métal brossé, blanc 2,5 %, 3 pt).
    case verticalLines(color: Color, spacing: CGFloat, lineWidth: CGFloat)
    /// Grain : points de 1 pt pseudo-aléatoires fixes, `density` points pour 100 pt² (Expédition : grain papier).
    case grain(color: Color, density: Double)
}

/// Badges Force / Hypertrophie : fond et encre (THEMES_SPEC tagF / tagH).
struct ThemeTagColors {
    var forceBackground: Color
    var forceInk: Color
    var hypertrophyBackground: Color
    var hypertrophyInk: Color
}

/// Puces de filtre (ChipButton, menuChip du Catalogue) en couleurs pleines, rayon `chipRadius` (Gameboy).
struct ThemeChipColors {
    var fill: Color
    var ink: Color
    var border: Color
    var borderWidth: CGFloat
    var activeFill: Color
    var activeInk: Color
}

/// Libellé de section : couleur, casse, encadrement (Terminal « > santé_ »), interlettrage en em.
struct ThemeSectionLabel {
    var color: Color
    var textCase: Text.Case? = .uppercase
    var prefix = ""
    var suffix = ""
    var trackingEm: CGFloat = 0
    /// Terminal : le libellé s'écrit à l'apparition, le suffixe (« _ ») clignote ensuite.
    /// Réduire les animations : libellé entier, suffixe fixe.
    var typewriter = false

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
    /// Pixelisée en blocs de `blockSize` pt à l'affichage, bichromie `color`.
    case pixelated(Color, blockSize: CGFloat)
    /// Tramage ordonné (Bayer 4 × 4) en blocs de `blockSize` pt, dans `palette` (du plus sombre au plus clair) — Gameboy.
    case dithered([Color], blockSize: CGFloat)
    /// Barres de spectre : photo en niveaux de gris × dégradé vertical `colors` (du bas vers le haut),
    /// vue à travers des barres verticales de `barWidth` pt espacées de `gap` pt — Lecteur.
    case spectrumBars([Color], barWidth: CGFloat, gap: CGFloat)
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
    /// Contour intérieur (`edge: nil`) en retrait du bord de la carte (Gameboy : double cadre, sous le bord de 3 pt).
    var inset: CGFloat = 0
}

/// Biseau d'un bouton (Lecteur) : reflet en haut à gauche, ombre en bas à droite ; enfoncé = inversé.
struct ThemeBevel {
    var light: Color
    var dark: Color
    var width: CGFloat
}

/// Ombre intérieure d'une carte (Lecteur : écran LCD encastré, 0 2 6 noir 80 %).
struct ThemeInnerShadow {
    var color: Color
    var radius: CGFloat
    var x: CGFloat
    var y: CGFloat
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
    /// Gameboy : le préfixe (« ▶ ») clignote, comme un curseur (fixe sous Réduire les animations).
    var blinkingPrefix = false
    /// Lecteur : biseau du style plein, inversé à l'appui. nil = aucun.
    var bevel: ThemeBevel? = nil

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
    /// Gameboy : transition en `steps` pas égaux sur `duration` s, sans interpolation entre les pas (aucun fondu continu).
    static func stepped(_ steps: Int, duration: TimeInterval) -> Animation {
        Animation(SteppedAnimation(steps: steps, duration: duration))
    }

    func pressAnimation(_ animation: Animation, reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation }
    func pressScale(_ scale: CGFloat, reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : scale }
    func appearAnimation(delay: Double, reduceMotion: Bool) -> Animation { reduceMotion ? Self.reducedFade : appear.delay(delay) }
    func appearOffset(reduceMotion: Bool) -> CGSize { reduceMotion ? .zero : appearOffset }
    func hotAppearAnimation(delay: Double, reduceMotion: Bool) -> Animation { reduceMotion ? Self.reducedFade : hotAppear.delay(delay) }
    func hotAppearScale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : hotAppearScale }
}

/// Valeur tenue sur chaque pas : 0, 1/steps, 2/steps… puis la valeur finale à `duration`.
struct SteppedAnimation: CustomAnimation {
    let steps: Int
    let duration: TimeInterval

    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        fraction(at: time).map { value.scaled(by: $0) }
    }

    /// Part de la valeur tenue à `time` ; nil = animation finie (valeur finale).
    func fraction(at time: TimeInterval) -> Double? {
        guard time < duration else { return nil }
        return (time / duration * Double(steps)).rounded(.down) / Double(steps)
    }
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

/// Barre de titre de fenêtre (ThemeCardChrome.windowTitleBar) : dégradé de gauche à droite, titre, 3 mini-boutons
/// décoratifs (non interactifs, masqués au lecteur d'écran).
struct ThemeWindowBar {
    var colors: [Color]
    var titleColor: Color
    var titleFont: ThemeFont
    /// Police pixel : 11 pt minimum, suit Dynamic Type (caption2).
    var titleSize: CGFloat = 11
    var buttonFill: Color
    var buttonBorder: Color
    var height: CGFloat = 20
}
/// Bande de maillot (ThemeCardChrome.jerseyBand) : bande pleine portant le titre, puis rayures horizontales
/// (de haut en bas). Cartes titrées de premier niveau seulement, comme la barre de fenêtre.
struct ThemeJerseyBand {
    var fill: Color
    var ink: Color
    var titleFont: ThemeFont
    var height: CGFloat = 24
    var stripes: [(color: Color, height: CGFloat)]
}
enum ThemeCardChrome { case plain, windowTitleBar(ThemeWindowBar), jerseyBand(ThemeJerseyBand) }
/// Silhouette de montagnes (ThemeBackgroundDecor.mountains) : massif, neige des sommets, crête au premier plan.
struct ThemeMountains {
    var range: Color
    var snow: Color
    var ridge: Color
    /// Remplissage de la crête du premier plan, sous son trait `ridge`.
    var ridgeFill: Color
}
/// Décor posé au bas de l'écran, au-dessus du fond et sous le contenu ; masqué au lecteur d'écran.
enum ThemeBackgroundDecor { case none, mountains(ThemeMountains) }
/// Tableau de pointage (Altitude) : panneau, chiffres, terrain de progression, boutons secondaires.
/// Couleurs communes à la séance, aux tuiles du Dashboard et au récap.
struct ThemeScoreboard {
    var panel: Color
    var border: Color
    var digits: Color
    var digitsInk: Color        // encre sur un aplat `digits`
    var line: Color             // lignes de verges, trait de la normale
    var against: (Color, Color) // rayures d'un écart défavorable (claire, foncée)
    var secondaryFill: Color
    var secondaryBorder: Color
    var secondaryInk: Color
    var field: Color            // terrain de progression
    var midfield: Color         // ligne de 50
}
enum ThemeSessionDisplay { case standard, lcdPlayer, scoreboard }
/// Playlist : piste en cours sur `highlight`, encre `highlightInk`.
/// Plan de match (Altitude) : numéros en dossard (01, 02…), jeu en cours sur `highlight`, faits en textMuted avec ✓.
enum ThemeListStyle { case standard, playlist(highlight: Color, highlightInk: Color), gamePlan(highlight: Color, highlightInk: Color) }
extension ThemeListStyle {
    /// Liste numérotée (playlist ou plan de match).
    var isPlaylist: Bool { current != nil }
    var isGamePlan: Bool { if case .gamePlan = self { return true }; return false }
    /// Ligne en cours : fond et encre. nil = liste standard.
    var current: (fill: Color, ink: Color)? {
        switch self {
        case .standard: return nil
        case .playlist(let fill, let ink), .gamePlan(let fill, let ink): return (fill, ink)
        }
    }
}
enum ThemeHealthIndicatorsStyle { case standard, equalizer, matchSheet }
/// Lectures chiffrées du Dashboard (hero, tuiles Ma journée). .lcd : mini-écrans LCD, libellés en `label`.
/// .scoreboard (Altitude) : mini-tableaux de pointage, couleurs de ThemeIdentity.scoreboard.
enum ThemeReadoutStyle { case standard, lcd(label: ThemeFont), scoreboard }
/// Carte « Maintenant » du Dashboard. .gameDay (Altitude) : en-tête plein en accent les jours de séance à faire,
/// montagnes derrière le bouton « COUP D'ENVOI ▶ ».
enum ThemeHeroStyle { case standard, gameDay }
/// Récap de séance, page 1. .finalScoreboard (Altitude) : tableau « FINAL », joueur du match, confettis.
enum ThemeRecapStyle { case standard, finalScoreboard }
/// Graphiques en oscilloscope (Stats, Lecteur) : fond quadrillé, tracé principal / de comparaison, crête des barres,
/// libellés d'axes en chiffres du thème. Couleurs pleines (ThemeContrastTests). Les couleurs porteuses de sens
/// (statut, zone, couverture partielle) restent les leurs.
struct ThemeOscilloscope {
    var trace: Color
    var traceDim: Color
    var crest: Color
    var grid: Color
    var axis: Color
}
enum ThemeChartStyle { case standard, oscilloscope(ThemeOscilloscope) }
/// Sélecteur d'onglets de Stats. .transport : boutons de lecteur en relief (ThemeIdentity.button), l'actif enfoncé.
enum ThemeTabBarStyle { case standard, transport }

struct ThemeIdentity {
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
    /// Motif posé sur la photo (Terminal : trame ; Expédition : grain papier). nil = aucun.
    var photoOverlay: ThemeTexture? = nil
    /// Titres (polices appTitle, appHero, appCardHero, appCardMetric ; View.themeTitle) : casse et interlettrage en em.
    var titleCase: Text.Case? = nil
    var titleTrackingEm: CGFloat = 0
    /// Symbole devant « Ce qui pèse » / « Ce qui tient » quand les deux couleurs se confondent (Gameboy : ▼ / ▲).
    var weighsMark: String? = nil
    var holdsMark: String? = nil
    /// Puces de filtre. nil = teinte de la puce à 20 % (active) / surfaceInset (inactive), capsule.
    var chips: ThemeChipColors? = nil
    /// Piste des anneaux de progression. nil = surfaceInset (Gameboy : #306230, surfaceInset restant un fond de texte).
    var ringTrack: Color? = nil
    /// Police des chiffres (appHero, appCardHero, appCardMetric) si elle diffère des titres (Lecteur : Share Tech Mono).
    /// nil = titleFont.
    var numberFont: ThemeFont? = nil
    /// Cadre des cartes de premier niveau (themeCardHardShadow, glassCard compris) : anneaux du bord vers l'INTÉRIEUR,
    /// sans débordement (Lecteur : 1 pt #15161C, 3 pt #5A5F70, puis le bord 2 pt #15161C de l'écran).
    var cardOuterFrame: [(color: Color, width: CGFloat)] = []
    /// Ombre intérieure des cartes glassCard (Lecteur). nil = aucune.
    var cardInnerShadow: ThemeInnerShadow? = nil
    /// Lecteur : titre d'exercice trop long qui défile (MarqueeModifier) au lieu de rétrécir.
    var marqueeTitles = false
    /// Lecteur : mini-analyseur de spectre pendant la minuterie de repos (FloatingRestTimerCard), couleurs du bas
    /// vers le haut. nil = aucun.
    var restSpectrum: [Color]? = nil
    /// Habillage des cartes glassCard (Lecteur : barre de titre de fenêtre). .plain = rien.
    var cardChrome: ThemeCardChrome = .plain
    /// Haut de la séance active en liste (Lecteur : afficheur LCD + transport). .standard = en-tête collant + puces.
    var sessionDisplay: ThemeSessionDisplay = .standard
    /// Liste des exercices de la séance (Lecteur : playlist numérotée, piste en cours surlignée).
    var listStyle: ThemeListStyle = .standard
    /// Santé › Comparé à ta normale (Lecteur : égaliseur, curseurs verticaux).
    var healthIndicatorsStyle: ThemeHealthIndicatorsStyle = .standard
    /// Dashboard : bloc récupération du hero et tuiles Ma journée (Lecteur : afficheurs LCD).
    var readouts: ThemeReadoutStyle = .standard
    /// Graphiques de Stats (Lecteur : oscilloscope).
    var chartStyle: ThemeChartStyle = .standard
    /// Sélecteur d'onglets de Stats (Lecteur : boutons de transport).
    var tabBarStyle: ThemeTabBarStyle = .standard

    /// Décor de bas d'écran des onglets (Altitude : montagnes). .none = rien.
    var backgroundDecor: ThemeBackgroundDecor = .none
    /// Mention en en-tête des onglets (Altitude : « MILE HIGH · 5280 PI »). nil = rien.
    var headerTag: String? = nil

    /// Carte « Maintenant » du Dashboard (Altitude : jour de match).
    var heroStyle: ThemeHeroStyle = .standard
    /// Récap de séance (Altitude : tableau final).
    var recapStyle: ThemeRecapStyle = .standard
    /// Tableau de pointage (Altitude). nil = aucun.
    var scoreboard: ThemeScoreboard? = nil
    /// Écusson (Altitude : image « AltitudeMark » de l'Asset Catalog, ajoutée par Vince). nil = rien d'affiché,
    /// aucune place réservée (ThemeTeamMark).
    var teamMark: UIImage? = nil

    static let standard = ThemeIdentity()

    var mountains: ThemeMountains? { if case .mountains(let m) = backgroundDecor { m } else { nil } }
    /// Cartes titrées habillées (cardChrome .windowTitleBar, .jerseyBand) : leur titre interne s'efface, porté par la barre.
    var hasWindowBar: Bool { if case .plain = cardChrome { false } else { true } }
    var oscilloscope: ThemeOscilloscope? { if case .oscilloscope(let o) = chartStyle { o } else { nil } }




}

extension AppThemeOption {
    var identity: ThemeIdentity {
        switch self {
        case .noir: return .noir
        case .ring: return .ring
        case .forge: return .forge
        case .verre: return .verre
        case .terminal: return .terminal
        case .arcade: return .arcade
        case .expedition: return .expedition
        case .patinoire: return .patinoire
        case .gameboy: return .gameboy
        case .lecteur: return .lecteur
        case .altitude: return .altitude
        }
    }

}

// MARK: - Theme Colors

struct AppThemeColors {
    let accent:          Color
    let accentLight:     Color
    let accentMuted:     Color
    let onAccent:        Color
    /// Texte sur fond plein danger (≥ 4,5:1, ThemeContrastTests) : le fond du thème dans les 10 thèmes.
    let onDanger:        Color
    let selectedControlBackground: Color
    let selectedControlForeground: Color
    /// Piste d'une bascule activée : ≥ 3:1 contre le pouce blanc, le fond et les cartes (ThemeContrastTests).
    /// Distinct de l'accent : un accent très clair (blanc, néon) rend la bascule illisible.
    let toggleTint:      Color
    let background:      Color
    let surfaceCard:     Color
    let surfaceElevated: Color
    let surfaceInset:    Color
    let textPrimary:     Color
    let onBackground:    Color   // texte sur le fond (diverge d'onSurface uniquement en Electric Light)
    let onSurface:       Color   // texte sur les cards
    let textSecondary:   Color
    let textMuted:       Color
    /// Texte d'un élément désactivé = text2 (≥ 4,5:1). Le désactivé se distingue par la forme, jamais par une couleur plus pâle.
    let textDisabled:    Color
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

    // Taille de base des métriques hero dans les cartes Dashboard
    // appCardHero = heroNumberSize, appCardMetric = heroNumberSize - 6
    let heroNumberSize: CGFloat

    // Typographie des titres de sections (SectionLabel)
    let sectionTitleTracking:   CGFloat
    let sectionTitleUppercased: Bool
}

// MARK: - AppTheme

/// @Observable : toute vue qui lit le thème pendant son body (Font.appTitle, Color.appTextPrimary… via
/// AppTheme.shared) est suivie et se redessine au changement de thème, sans l'observer explicitement.
@Observable
final class AppTheme {
    static let shared = AppTheme()

    private static let storageKey = "app_theme"

    var selectedTheme: AppThemeOption {
        didSet { UserDefaults.standard.set(selectedTheme.rawValue, forKey: Self.storageKey) }
    }

    var refreshToken: UUID = UUID()

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        if let theme = AppThemeOption(rawValue: stored) {
            selectedTheme = theme
        } else {
            // Ancien thème (bascule 21 → 8) migré et réenregistré ; nouvelle installation : ring.
            selectedTheme = AppThemeOption.migrated(fromLegacy: stored) ?? .ring
            UserDefaults.standard.set(selectedTheme.rawValue, forKey: Self.storageKey)
        }
    }

    func applyTheme(_ option: AppThemeOption) {
        selectedTheme = option
        refreshToken  = UUID()
        ThemeNavigationBar.apply()
    }

    var colors: AppThemeColors { selectedTheme.colors }

    #if DEBUG
    /// Tests seulement : rend les composants réels avec une identité d'échantillon (valeurs de THEMES_SPEC).
    var identityOverride: ThemeIdentity?
    var identity: ThemeIdentity { identityOverride ?? selectedTheme.identity }
    #else
    var identity: ThemeIdentity { selectedTheme.identity }
    #endif

    // Raccourcis directs
    var accent: Color { colors.accent }
    var accentLight: Color { colors.accentLight }
    var accentMuted:     Color { colors.accentMuted }
    var onAccent: Color { colors.onAccent }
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
    var onDanger:        Color { colors.onDanger }
    var textDisabled:    Color { colors.textDisabled }
    var separator:       Color { colors.separator }
    var separatorSubtle: Color { colors.separatorSubtle }
    var separatorStrong: Color { colors.separatorStrong }
    var danger: Color { colors.danger }
    var success: Color { colors.success }
    var warning: Color { colors.warning }
    var info: Color { colors.info }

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

// MARK: - Les 11 thèmes (docs/THEMES_SPEC.md, validée le 8 déc. 2026)
// Jetons de la spec → champs : card → surfaceCard ; text → textPrimary / onBackground / onSurface ;
// text2 → textSecondary ET textMuted (≥ 4,5:1, ThemeContrastTests) ; piste → surfaceInset ;
// segment → surfaceElevated ; icône → accentMuted ; warn → danger / warning / « ce qui pèse » ;
// good → success / « ce qui tient » ; accent → info. Ajustements de contraste : commentaires « contraste ».

extension AppThemeColors {
    static func spec(bg: Color, card: Color, border: Color, borderWidth: CGFloat = 1, radius: CGFloat,
                     text: Color, text2: Color, text3: Color? = nil, accent: Color, ink: Color, warn: Color, good: Color,
                     track: Color, segment: Color, icon: Color, separator: Color, toggle: Color,
                     shadow: (color: Color, radius: CGFloat, offset: CGSize)? = nil,
                     heroSize: CGFloat = 36, cardStyle: CardStyle? = nil, chart: [Color]? = nil) -> AppThemeColors {
        AppThemeColors(
            accent: accent, accentLight: accent, accentMuted: icon, onAccent: ink, onDanger: bg,
            selectedControlBackground: accent, selectedControlForeground: ink, toggleTint: toggle,
            background: bg, surfaceCard: card, surfaceElevated: segment, surfaceInset: track,
            textPrimary: text, onBackground: text, onSurface: text, textSecondary: text2, textMuted: text3 ?? text2, textDisabled: text2,
            separator: separator, separatorSubtle: separator, separatorStrong: separator,
            danger: warn, success: good, warning: warn, info: accent,
            cardCornerRadius: radius, cardBorderWidth: borderWidth, cardBorderColor: border,
            cardShadowColor: shadow?.color ?? .clear, cardShadowRadius: shadow?.radius ?? 0,
            cardShadowOffset: shadow?.offset ?? .zero, cardGlowColor: .clear, cardGlowRadius: 0,
            chartPalette: chart ?? [accent, good, warn, text2, track],
            accentGradientColors: [accent, accent], identityLayer: .none,
            heroFontDesign: .default, titleFontDesign: .default, displayWeight: .bold,
            cardAccentFillOpacity: 0, cardAccentStrokeOpacity: 0,
            cardStyle: cardStyle ?? (shadow == nil ? .flat : .raised),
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
        track: Color(hex: "262626"), segment: Color(hex: "161616"), icon: Color(hex: "1E1E1E"), separator: Color(hex: "222222"), toggle: Color(hex: "787878"))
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
        photo: .monochrome(contrast: 1.4),
        titleTrackingEm: -0.02)
}

// 02 Ring
extension AppThemeColors {
    static let ring: AppThemeColors = .spec(bg: Color(hex: "0B0B0B"), card: Color(hex: "151515"), border: Color(hex: "262626"), radius: 0,
        text: .white, text2: Color(hex: "BDBDBD"), accent: Color(hex: "E3141B"), ink: .white, warn: Color(hex: "FF5A5F"), good: .white,
        track: Color(hex: "2A2A2A"), segment: Color(hex: "1A1A1A"), icon: Color(hex: "2A0B0C"), separator: Color(hex: "262626"), toggle: Color(hex: "E3141B"))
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
        photo: .duotone(Color(hex: "E3141B")),
        titleCase: .uppercase)
}

// 03 Forge
extension AppThemeColors {
    static let forge: AppThemeColors = .spec(bg: Color(hex: "16100C"), card: Color(hex: "241B15"), border: Color(hex: "3A2C22"), radius: 6,
        text: Color(hex: "F6EDE4"), text2: Color(hex: "C9B39F"), accent: Color(hex: "FF7A1A"), ink: Color(hex: "1A0E05"), warn: Color(hex: "FF974A"),
        good: Color(hex: "E8C27A"), track: Color(hex: "3A2C22"), segment: Color(hex: "211812"), icon: Color(hex: "2E1E12"), separator: Color(hex: "33261C"), toggle: Color(hex: "D15800"))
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
        photo: .tint(Color(hex: "D08A55"), amount: 1),
        titleCase: .uppercase)
}

// 04 Verre
extension AppThemeColors {
    static let verre: AppThemeColors = .spec(bg: Color(hex: "120E2E"), card: Color(hex: "140E32").opacity(0.42), border: Color.white.opacity(0.22), radius: 22,
        // contraste : sur la piste (fond des champs et puces) posée sur l'aurore cyan, texte 4,45:1 et text2 3,47:1
        // → piste blanc 18 % → 12 % (texte 5,08:1) et text2 blanc 80 % → 92 % (4,58:1).
        text: .white, text2: Color.white.opacity(0.92), accent: .white, ink: Color(hex: "1B1440"), warn: Color(hex: "FFC5E2"),
        good: Color(hex: "A8F0FF"), track: Color.white.opacity(0.12), segment: Color.white.opacity(0.12),
        icon: Color.white.opacity(0.14), separator: Color.white.opacity(0.14), toggle: Color(hex: "937AFF"),
        shadow: (Color.black.opacity(0.25), 20, CGSize(width: 0, height: 8)))
}
extension ThemeIdentity {
    static let verre = ThemeIdentity(
        status: .spec(text: .white, text2: Color.white.opacity(0.92), accent: .white, warn: Color(hex: "FFC5E2"),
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
        photo: .blur(6))   // flou léger : la photo reste reconnaissable
}

// 05 Terminal
extension AppThemeColors {
    static let terminal: AppThemeColors = .spec(bg: Color(hex: "030A05"), card: Color(hex: "030A05").opacity(0.9), border: Color(hex: "1E5C36"), radius: 0,
        text: Color(hex: "39FF88"), text2: Color(hex: "8FD9AA"), accent: Color(hex: "39FF88"), ink: Color(hex: "021006"), warn: Color(hex: "FFD23F"),
        good: Color(hex: "39FF88"), track: Color(hex: "0F2A19"), segment: Color(hex: "06150B"), icon: Color(hex: "0A2414"), separator: Color(hex: "123B22"), toggle: Color(hex: "008A37"))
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
        sectionLabel: ThemeSectionLabel(color: Color(hex: "8FD9AA"), textCase: .lowercase, prefix: "> ", suffix: "_",
                                        typewriter: true),
        photo: .duotone(Color(hex: "39FF88")),
        photoOverlay: .scanlines(color: Color.black.opacity(0.45), spacing: 3, lineWidth: 1))
}

// 06 Arcade
extension AppThemeColors {
    static let arcade: AppThemeColors = .spec(bg: Color(hex: "170A33"), card: Color(hex: "24104D"), border: Color(hex: "0A0420"), borderWidth: 2, radius: 14,
        text: .white, text2: Color(hex: "D2C4F5"), accent: Color(hex: "C6FF00"), ink: Color(hex: "170A33"), warn: Color(hex: "FF5FA2"),
        good: Color(hex: "3DF5FF"), track: Color(hex: "3A2275"), segment: Color(hex: "2B1559"), icon: Color(hex: "331A6B"), separator: Color(hex: "3A2275"), toggle: Color(hex: "DB2875"),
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
        photo: .pixelated(Color(hex: "9A7BFF"), blockSize: 8))
}

// 07 Expédition
extension AppThemeColors {
    static let expedition: AppThemeColors = .spec(bg: Color(hex: "F1E9D8"), card: Color(hex: "FBF7EE"), border: Color(hex: "D9CCB2"), radius: 10,
        text: Color(hex: "2A2418"), text2: Color(hex: "5E513B"), accent: Color(hex: "2F5D3A"), ink: Color(hex: "FBF7EE"), warn: Color(hex: "9F451E"),
        good: Color(hex: "2F5D3A"), track: Color(hex: "E3D8C1"), segment: Color(hex: "E6DCC6"), icon: Color(hex: "E4EBDD"), separator: Color(hex: "E6DCC6"), toggle: Color(hex: "2F5D3A"),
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
        photo: .tint(Color(hex: "D9B88A"), amount: 1),
        photoOverlay: .grain(color: Color(hex: "3A2C1A").opacity(0.35), density: 6))
}

// 08 Patinoire
extension AppThemeColors {
    static let patinoire: AppThemeColors = .spec(bg: Color(hex: "F3F7FB"), card: .white, border: Color(hex: "D6E2EE"), radius: 18,
        text: Color(hex: "0E1B2C"), text2: Color(hex: "43566C"), accent: Color(hex: "1F4FA8"), ink: .white, warn: Color(hex: "BB1A27"),
        good: Color(hex: "1F4FA8"), track: Color(hex: "DCE6F1"), segment: Color(hex: "E7EEF6"), icon: Color(hex: "E3ECF8"), separator: Color(hex: "E7EEF6"), toggle: Color(hex: "1F4FA8"),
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
        photo: .tint(Color(hex: "BFD4EA"), amount: 0.85),
        titleCase: .uppercase)
}

// 09 Gameboy — écran LCD (CLAIR), 4 teintes uniquement
private enum GB {
    static let ink = Color(hex: "0F380F")     // texte, accent, statuts
    static let mid = Color(hex: "306230")     // piste d'anneau, séparateurs, ombre de bouton
    static let card = Color(hex: "8BAC0F")    // cartes, segments
    static let light = Color(hex: "9BBC0F")   // fond, encre sur accent
}
extension AppThemeColors {
    // Bord 3 pt : style .outlined (trait centré doublé à 6 pt, rogné par la carte → 3 pt visibles).
    // icône (non fixée par la spec) = #9BBC0F : pastille claire lisible sur la carte.
    // contraste : #306230 réservé au non-textuel (aucun texte n'y atteint 4,5:1) → surfaceInset, fond des champs et
    // puces, = #8BAC0F ; la piste d'anneau #306230 passe par ThemeIdentity.ringTrack, les graphiques gardent #306230.
    static let gameboy: AppThemeColors = .spec(bg: GB.light, card: GB.card, border: GB.ink, borderWidth: 3, radius: 4,
        text: GB.ink, text2: GB.ink, accent: GB.ink, ink: GB.light, warn: GB.ink, good: GB.ink,
        track: GB.card, segment: GB.card, icon: GB.light, separator: GB.mid, toggle: GB.ink, cardStyle: .outlined,
        chart: [GB.ink, GB.ink, GB.ink, GB.ink, GB.mid])
}
extension ThemeIdentity {
    static let gameboy = ThemeIdentity(
        status: .spec(text: GB.ink, text2: GB.ink, accent: GB.ink, warn: GB.ink, good: GB.ink, onGood: GB.light),
        background: .texture(.pixelGrid(color: GB.ink.opacity(0.07), spacing: 3, lineWidth: 1)),
        ambientHalos: false,
        bodyFont: .custom(family: "PixelifySans", weights: [400, 500, 600, 700], fallback: .monospaced),
        titleFont: .custom(family: "Silkscreen", weights: [400, 700], fallback: .monospaced),
        cardInnerLine: ThemeInnerLine(color: GB.light, width: 2, edge: nil, inset: 3),   // double cadre
        chipRadius: 2, fieldRadius: 4,
        button: ThemeButton(ink: GB.light, radius: 4, hardShadow: ThemeHardShadow(color: GB.mid, x: 0, y: 4),
                            textCase: .uppercase, labelPrefix: "▶ ", blinkingPrefix: true),
        motion: ThemeMotion(press: ThemeMotion.stepped(4, duration: 0.12), pressQuick: ThemeMotion.stepped(4, duration: 0.1),
                            appear: ThemeMotion.stepped(4, duration: 0.24), appearOffset: .zero,
                            hotAppear: ThemeMotion.stepped(4, duration: 0.24), hotAppearScale: 1),
        tags: ThemeTagColors(forceBackground: GB.ink, forceInk: GB.light, hypertrophyBackground: GB.light, hypertrophyInk: GB.ink),
        weighs: GB.ink, holds: GB.ink,
        sectionLabel: ThemeSectionLabel(color: GB.ink, trackingEm: 0.08),
        photo: .dithered([GB.ink, GB.mid, GB.card, GB.light], blockSize: 3),
        weighsMark: "▼", holdsMark: "▲",
        chips: ThemeChipColors(fill: GB.card, ink: GB.ink, border: GB.ink, borderWidth: 2, activeFill: GB.ink, activeInk: GB.light),
        ringTrack: GB.mid)
}

// 10 Lecteur — façade hi-fi, écran LCD vert (SOMBRE)
private enum LC {
    static let lcd = Color(hex: "0B0F0C")
    static let edge = Color(hex: "15161C")
    static let text = Color(hex: "3DFF6E")
    static let text2 = Color(hex: "8FB89A")
    static let accent = Color(hex: "FFC21A")
    static let ink = Color(hex: "14110A")
    // contraste : warn #FF4D3D sur le fond gris = 3,04:1 → #FF8F85 (4,53:1 ; 5,87:1 déjà sur la carte LCD).
    static let warn = Color(hex: "FF8F85")
    /// Spectre (photo, analyseur) : vert → jaune → rouge, du bas vers le haut ; décoratif, pas du texte.
    static let spectrum = [Color(hex: "3DFF6E"), Color(hex: "FFC21A"), Color(hex: "FF4D3D")]
    /// Barre de titre des fenêtres (dégradé) ; barStart = surlignage de la piste en cours.
    static let barStart = Color(hex: "1C2A6B")
    static let barEnd = Color(hex: "5B6FB8")
    /// Police pixel des barres de fenêtre et des libellés LCD.
    static let pixel = ThemeFont.custom(family: "Silkscreen", weights: [400, 700], fallback: .monospaced)
}
extension AppThemeColors {
    // Cadre + bord dessinés vers l'intérieur par ThemeIdentity.cardOuterFrame ; bord de palette 1 pt #15161C (.outlined)
    // = premier anneau du cadre, pour les composants qui lisent cardBorder*.
    static let lecteur: AppThemeColors = .spec(bg: Color(hex: "3A3D4B"), card: LC.lcd, border: LC.edge, borderWidth: 1, radius: 3,
        text: LC.text, text2: LC.text2, accent: LC.accent, ink: LC.ink, warn: LC.warn, good: LC.text,
        track: Color(hex: "1F2A22"), segment: Color(hex: "121813"), icon: Color(hex: "1A2220"), separator: Color(hex: "2C3A30"), toggle: Color(hex: "B88700"),
        cardStyle: .outlined)
}
extension ThemeIdentity {
    static let lecteur = ThemeIdentity(
        status: .spec(text: LC.text, text2: LC.text2, accent: LC.accent, warn: LC.warn, good: LC.text, onGood: Color(hex: "06140A")),
        background: .layers([
            .gradient(ThemeGradient(colors: [Color(hex: "3A3D4B"), Color(hex: "22242D")], start: .top, end: .bottom)),
            .texture(.verticalLines(color: Color.white.opacity(0.025), spacing: 3, lineWidth: 1))]),
        ambientHalos: false,
        bodyFont: .custom(family: "ChakraPetch", weights: [400, 500, 600, 700], fallback: .default),
        titleFont: .custom(family: "ChakraPetch", weights: [400, 500, 600, 700], fallback: .default),
        chipRadius: 2, fieldRadius: 3,
        // contraste : blanc sur #7C8296 = 3,82:1 → haut du dégradé #717688 (4,52:1).
        button: ThemeButton(fill: .gradient(ThemeGradient(colors: [Color(hex: "717688"), Color(hex: "4A4F61")], start: .top, end: .bottom)),
                            ink: .white, border: (LC.edge, 1), radius: 3, textCase: .uppercase, labelPrefix: "▶ ",
                            bevel: ThemeBevel(light: Color.white.opacity(0.45), dark: Color.black.opacity(0.55), width: 2)),
        tags: ThemeTagColors(forceBackground: LC.accent, forceInk: LC.ink, hypertrophyBackground: LC.text, hypertrophyInk: Color(hex: "06140A")),
        weighs: LC.warn, holds: LC.text,
        sectionLabel: ThemeSectionLabel(color: LC.text2, trackingEm: 0.08),
        photo: .spectrumBars(LC.spectrum, barWidth: 6, gap: 2),
        titleCase: .uppercase, titleTrackingEm: 0.04,
        numberFont: .custom(family: "ShareTechMono", weights: [400], fallback: .monospaced),
        cardOuterFrame: [(LC.edge, 1), (Color(hex: "5A5F70"), 3), (LC.edge, 2)],
        cardInnerShadow: ThemeInnerShadow(color: Color.black.opacity(0.8), radius: 6, x: 0, y: 2),
        marqueeTitles: true, restSpectrum: LC.spectrum,
        // contraste : blanc sur #1C2A6B 13,4:1, sur #5B6FB8 4,77:1 (ThemeContrastTests).
        cardChrome: .windowTitleBar(ThemeWindowBar(colors: [LC.barStart, LC.barEnd], titleColor: .white,
            titleFont: LC.pixel,
            buttonFill: Color(hex: "9AA0B4"), buttonBorder: LC.edge)),
        sessionDisplay: .lcdPlayer,
        listStyle: .playlist(highlight: LC.barStart, highlightInk: .white),
        healthIndicatorsStyle: .equalizer,
        readouts: .lcd(label: LC.pixel),
        // contraste sur l’écran #0B0F0C : tracé 14,46:1, tracé secondaire #1E8C3C 4,48:1, crête 17,22:1, axes text2 8,72:1 (5,66:1 sur le quadrillage #1B3A24).
        chartStyle: .oscilloscope(ThemeOscilloscope(trace: LC.text, traceDim: Color(hex: "1E8C3C"), crest: Color(hex: "C8FFD6"),
                                                    grid: Color(hex: "1B3A24"), axis: LC.text2)),
        tabBarStyle: .transport)
}

// 11 Altitude — maillot orange et marine, tableau de pointage (SOMBRE)
private enum AL {
    static let top = Color(hex: "0B2950")
    static let ink = Color(hex: "041327")     // bas du fond ; encre sur orange (jamais blanc : 3,4:1)
    static let card = Color(hex: "0E2C55")
    static let panel = Color(hex: "030B17")
    static let navy = Color(hex: "1D3A66")    // boutons secondaires, bord des tableaux
    static let edge = Color(hex: "3A5C8F")
    /// Variante rétro (écusson présent). Bleu royal demandé #0A4DA2 : 2,30:1 sur #041327 → éclairci à 3,00:1 (même teinte).
    static let royal = Color(hex: "0C5DC5")
    static let text = Color(hex: "F4F6FA")
    static let text2 = Color(hex: "C3CEDF")
    static let text3 = Color(hex: "9DB0CC")
    static let accent = Color(hex: "FB4F14")
    // contraste : #FB4F14 en TEXTE = 4,13:1 sur la carte, 3,83:1 sur le fond → #FF8050 (≥ 4,5:1 partout, montagnes
    // comprises). L'orange exact reste pour les aplats, et pour le texte sur le panneau #030B17 (5,85:1).
    static let orangeText = Color(hex: "FF8050")
    static let saira = ThemeFont.custom(family: "SairaCondensed", weights: [500, 600, 700], fallback: .default)
    /// Saira Condensed 800, embarquée sous un autre nom : dans la même famille, iOS la prenait pour `.weight(.black)`
    /// sur les titres de Patinoire (500 à 700), dont le rendu changeait.
    static let saira800 = ThemeFont.custom(family: "AltusCondensed", weights: [800], fallback: .default)
}
extension AppThemeColors {
    // piste (non fixée par la spec) = #041327 ; carte sans bord.
    static let altitude: AppThemeColors = .spec(bg: AL.top, card: AL.card, border: .clear, borderWidth: 0, radius: 4,
        text: AL.text, text2: AL.text2, text3: AL.text3, accent: AL.accent, ink: AL.ink, warn: AL.text2, good: AL.orangeText,
        track: AL.ink, segment: AL.navy, icon: AL.navy, separator: AL.navy, toggle: AL.accent,
        shadow: (Color.black.opacity(0.45), 16, CGSize(width: 0, height: 6)),
        chart: [AL.accent, AL.text2, AL.text3, AL.text, AL.edge])
}
extension ThemeIdentity {
    static let altitude = altitude(mark: UIImage(named: "AltitudeMark"))

    /// `mark` : écusson ; nil (asset absent) = sans écusson. Présent = variante rétro : bords et ligne de 50 en bleu
    /// royal, terrain #041327 (sur le marine #1D3A66, la ligne de 50 ne ferait que 1,8:1).
    static func altitude(mark: UIImage?) -> ThemeIdentity { let retro = mark != nil; return ThemeIdentity(
        status: .spec(text: AL.text, text2: AL.text2, accent: AL.accent, warn: AL.text2, good: AL.orangeText, onGood: AL.ink,
                      accentOnSurface: AL.orangeText),
        background: .layers([
            .gradient(ThemeGradient(colors: [AL.top, AL.ink], start: .top, end: .bottom)),
            .texture(.scanlines(color: Color.white.opacity(0.04), spacing: 48, lineWidth: 1))]),
        ambientHalos: false,
        bodyFont: .custom(family: "Barlow", weights: [400, 500, 600, 700], fallback: .default),
        titleFont: AL.saira,
        chipRadius: 4, fieldRadius: 4,
        button: ThemeButton(ink: AL.ink, radius: 4, textCase: .uppercase),
        tags: ThemeTagColors(forceBackground: AL.accent, forceInk: AL.ink, hypertrophyBackground: AL.text2, hypertrophyInk: AL.ink),
        weighs: AL.text2, holds: AL.orangeText,
        sectionLabel: ThemeSectionLabel(color: AL.text2, trackingEm: 0.08),
        photo: .tint(Color(hex: "9DB0CC"), amount: 1),
        titleCase: .uppercase,
        chips: ThemeChipColors(fill: AL.navy, ink: AL.text, border: AL.edge, borderWidth: 1, activeFill: AL.accent, activeInk: AL.ink),
        numberFont: .custom(family: "Graduate", weights: [400], fallback: .serif),
        cardChrome: .jerseyBand(ThemeJerseyBand(fill: AL.accent, ink: AL.ink, titleFont: AL.saira800,
                                                stripes: [(.white, 2), (AL.ink, 3), (.white, 2)])),
        sessionDisplay: .scoreboard,
        listStyle: .gamePlan(highlight: AL.accent, highlightInk: AL.ink),
        healthIndicatorsStyle: .matchSheet,
        readouts: .scoreboard,
        // contraste sur #14396B : text 10,6:1, text2 7,2:1, text3 5,2:1, orange en texte 4,6:1.
        backgroundDecor: .mountains(ThemeMountains(range: Color(hex: "14396B"), snow: Color(hex: "E9EEF6"),
                                                   ridge: AL.accent, ridgeFill: AL.ink)),
        headerTag: "MILE HIGH · 5280 PI",
        heroStyle: .gameDay,
        recapStyle: .finalScoreboard,
        scoreboard: ThemeScoreboard(panel: AL.panel, border: retro ? AL.royal : AL.navy, digits: AL.accent, digitsInk: AL.ink, line: .white,
                                    against: (AL.text2, Color(hex: "6F84A6")),
                                    secondaryFill: AL.navy, secondaryBorder: retro ? AL.royal : AL.edge, secondaryInk: AL.text,
                                    field: retro ? AL.ink : AL.navy, midfield: retro ? AL.royal : AL.accent),
        teamMark: mark) }
}
