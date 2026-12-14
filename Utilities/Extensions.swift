import SwiftUI
import AVFoundation

#if os(iOS)
// MARK: - Écran maintenu allumé pendant une séance active (F2)
/// Seul point qui écrit isIdleTimerDisabled. Ensemble de détenteurs plutôt qu'un booléen :
/// lors d'une transition (soir sur matin, Ma journée → séance), B apparaît avant que A disparaisse.
@MainActor enum ScreenAwake {
    private(set) static var holders = Set<UUID>()
    static func set(_ on: Bool, for id: UUID) {
        if on { holders.insert(id) } else { holders.remove(id) }
        UIApplication.shared.isIdleTimerDisabled = !holders.isEmpty
    }
}

private struct KeepsScreenAwake: ViewModifier {
    let active: Bool
    @State private var id = UUID()
    @State private var visible = false
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onAppear { visible = true; update() }
            .onDisappear { visible = false; update() }      // fin, abandon, changement d'onglet
            .onChange(of: active) { update() }              // fin de séance, récap
            .onChange(of: phase) { update() }               // arrière-plan, puis retour
    }

    private func update() { ScreenAwake.set(active && visible && phase == .active, for: id) }
}

extension View {
    /// Écran allumé seulement si `active` ET vue affichée ET app au premier plan.
    func keepsScreenAwake(_ active: Bool) -> some View { modifier(KeepsScreenAwake(active: active)) }
}
#endif

// MARK: - Button Styles

struct ScaleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: ThemeMotion { AppTheme.shared.identity.motion }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? motion.pressScale(0.95, reduceMotion: reduceMotion) : 1.0)
            .opacity(isEnabled ? 1.0 : 0.4)
            .animation(motion.pressAnimation(motion.pressQuick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

// MARK: - App environment

enum AppEnvironment {
    /// Vrai quand l'app sert d'hôte aux tests unitaires (XCTest injecte cette variable
    /// dans le process hôte). Faux en usage normal et pour les UI tests (process séparé,
    /// pilotés par UITEST_MODE). Source unique : ne pas redétecter ailleurs.
    static let isRunningUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}

// MARK: - API Config (single source of truth for base URL and auth)
enum APIConfig {
    /// Sous XCTest : hôte non résolvable (RFC 2606) et clé vide — un appel non mocké
    /// échoue au lieu d'atteindre la prod avec la vraie clé.
    static let base = AppEnvironment.isRunningUnitTests
        ? "https://tests.invalid"
        : "https://training-os-rho.vercel.app"
    /// Seule lectrice de rawAPIKey (Utilities/APIConfig.swift, gitignored — ne jamais commiter).
    static var apiKey: String { AppEnvironment.isRunningUnitTests ? "" : rawAPIKey }
}

// MARK: - Design tokens (spacing / radius)
//
// Système visuel unique — remplace les magic numbers de spacing et radius
// éparpillés dans les vues. Deux échelles radius : appCardRadius pour les
// cartes et poids "conteneur", appPillRadius pour badges et chips.
extension CGFloat {
    static let appPagePadding:    CGFloat = 16   // padding horizontal des pages
    static let appSectionSpacing: CGFloat = 24   // entre grandes sections
    static let appCardSpacing:    CGFloat = 12   // entre cartes d'une même section
    static var appCardRadius:     CGFloat { AppTheme.shared.cardCornerRadius }  // cartes racine (thème : Terminal/Ring 0, Noir 4…)
    static let appCardInsetH:     CGFloat = 16   // padding H interne carte
    static let appCardInsetV:     CGFloat = 14   // padding V interne carte
    static let appHairline:       CGFloat = 0.5  // dividers subtils
    static var appPillRadius:     CGFloat { AppTheme.shared.identity.chipRadius }  // badges et petits chips (thème)
    static var appFieldRadius:    CGFloat { AppTheme.shared.identity.fieldRadius } // champs de saisie (thème)
}

// MARK: - Safe Calendar Operations
extension Calendar {
    func safeDateByAdding(_ component: Calendar.Component, value: Int, to date: Date) -> Date {
        return self.date(byAdding: component, value: value, to: date) ?? date
    }
    func safeDate(bySettingHour hour: Int, minute: Int, second: Int, of date: Date) -> Date {
        return self.date(bySettingHour: hour, minute: minute, second: second, of: date) ?? date
    }
}

// MARK: - Keyboard dismiss

extension View {
    func hideKeyboard() {
#if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
#endif
    }

    /// Dismisses the keyboard when the user taps on any non-interactive background area.
    /// Buttons and text fields in the foreground still consume their own taps normally.
    func dismissKeyboardOnTap() -> some View {
        background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { hideKeyboard() }
        )
    }
}

extension Color {
    static var appBg:              Color { AppTheme.shared.background }
    static var appCard:            Color { AppTheme.shared.surfaceCard }
    static var appBgSecondary:     Color { AppTheme.shared.surfaceElevated }
    static var appSurfaceInset:    Color { AppTheme.shared.surfaceInset }
    /// Piste des anneaux de progression (ThemeIdentity.ringTrack, défaut surfaceInset).
    static var appRingTrack:       Color { AppTheme.shared.identity.ringTrack ?? AppTheme.shared.surfaceInset }
    static var forge:     Color { AppTheme.shared.accent }
    static var forgeDeep: Color { AppTheme.shared.accentLight }
    /// Piste d'une bascule activée (AppThemeColors.toggleTint) : toutes les Toggle de l'app.
    static var appToggle: Color { AppTheme.shared.colors.toggleTint }
    static var appAccentUltraLight:Color { AppTheme.shared.accentMuted }
    static var appDanger:          Color { AppTheme.shared.danger }
    static var appSuccess:         Color { AppTheme.shared.success }
    static var appWarning:         Color { AppTheme.shared.warning }
    static var appInfo:            Color { AppTheme.shared.info }
    static var appTextPrimary:     Color { AppTheme.shared.textPrimary }
    static var appOnBackground:    Color { AppTheme.shared.onBackground }
    static var appOnSurface:       Color { AppTheme.shared.onSurface }
    static var appTextSecondary:   Color { AppTheme.shared.textSecondary }
    static var appTextTertiary:    Color { AppTheme.shared.textMuted }
    static var appTextMuted:       Color { AppTheme.shared.textMuted }
    static var appTextDisabled:    Color { AppTheme.shared.textDisabled }
    static var onAccent:           Color { AppTheme.shared.onAccent }
    static var onDanger:           Color { AppTheme.shared.onDanger }
    static var selectedControlBackground: Color { AppTheme.shared.selectedControlBackground }
    static var selectedControlForeground: Color { AppTheme.shared.selectedControlForeground }
    static var appSeparator:       Color { AppTheme.shared.separator }
    static var appSeparatorSubtle: Color { AppTheme.shared.separatorSubtle }
    static var appSeparatorStrong: Color { AppTheme.shared.separatorStrong }
    // Couleurs de statut et de tendance : réglage du thème (ThemeIdentity.status, AppTheme.swift).
    private static var status: ThemeStatusColors { AppTheme.shared.identity.status }
    static var trendPositive: Color { status.trendPositive }
    static var trendNeutral:  Color { status.trendNeutral }
    static var trendNegative: Color { status.trendNegative }
    static var accentOnSurface: Color { status.accentOnSurface ?? AppTheme.shared.accent }
    static var moonlight:     Color { status.moonlight }
    static let voidBg          = Color(red: 0.020, green: 0.031, blue: 0.063)  // Fond de mood fixe — NE suit pas le thème, intentionnel
static let pssBg           = Color(hex: "0C0C18")  // Fond de mood fixe — NE suit pas le thème, intentionnel (cf .voidBg)
    static let ritualEveningBg = Color(hex: "0D0906")  // Fond de mood fixe — NE suit pas le thème, intentionnel (cf .voidBg)
    /// Texte secondaire sur les fonds de mood fixes (voidBg, pssBg, ritualEveningBg) : fixe, ≥ 4,5:1 (ThemeContrastTests).
    static let moodTextSecondary = Color(hex: "A8A8B8")
    static let moodTextPrimary   = Color(hex: "E8EDF5")
    /// Statuts en texte ou icône sur les fonds de mood fixes : fixes (les statuts des thèmes clairs y tombent
    /// à 1,5–3:1), ≥ 4,5:1 sur voidBg, pssBg et ritualEveningBg (ThemeContrastTests).
    static let moodPurple  = Color(hex: "B9A4FF")
    static let moodGreen   = Color(hex: "5BE08A")
    static let moodWarning = Color(hex: "FFB347")
    static let moodDanger  = Color(hex: "FF7A7A")

    // Couleurs sémantiques : jetons du thème, voir ThemeStatusColors
    static var statusGreen: Color { status.green }
    /// Texte sur fond plein statusGreen. Noir fixe : passait 3:1 (grand texte) sur les 21 anciens thèmes —
    /// Arctic 3,90 (vert 1A7A40), surgical 9,36 (gris 0,68), vert système 9,46 (34C759) / 10,39 (30D158).
    /// onAccent échouait (blanc sur vert : Blood, Tokyo, Pearl 2,2). Calcul WCAG, 2026-11-17.
    static var onStatusGreen: Color { .black }
    /// Texte sur fond plein appSuccess (≥ 4,5:1 sur les 8 thèmes, ThemeIdentityTests). Aucun lecteur encore.
    static var onSuccess:    Color { status.onSuccess }
    /// « Ce qui pèse » / ton défavorable ; « Ce qui tient » / ton favorable (ThemeIdentity.weighs / holds).
    static var appWeighs: Color { AppTheme.shared.identity.weighs ?? .statusOrange }
    static var appHolds: Color { AppTheme.shared.identity.holds ?? .forge }
    static var statusOrange: Color { status.orange }
    static var statusBlue:   Color { status.blue }
    static var statusPurple: Color { status.purple }
    static var statusYellow: Color { status.yellow }
    static var statusCyan:   Color { status.cyan }
    static var statusRed:    Color { status.red }

    // Couleur canonique d'un type de séance — unique source de vérité
    static func sessionTypeColor(_ type: String) -> Color {
        let low = type.lowercased()
        if low.contains("repos") || low.contains("recovery") || low.contains("rest") { return .statusGreen }
        if low.contains("pull")   { return .statusCyan }
        if low.contains("push") || low.contains("upper") { return .statusOrange }
        if low.contains("legs") || low.contains("lower") { return .statusYellow }
        if low.contains("yoga")   { return .statusPurple }
        if low.contains("full body") { return .statusCyan }
        return .statusBlue
    }

    // Domaine principal du dashboard — un accent status* par domaine.
    // Source unique consommée par DashboardDomainGrid, jamais dupliquée.
    enum Domain { case training, nutrition, recovery, finance }

    static func domainAccent(_ domain: Domain) -> Color {
        switch domain {
        case .training:  return .statusOrange
        case .nutrition: return .statusGreen
        case .recovery:  return .statusCyan
        case .finance:   return .statusBlue
        }
    }

    // Verdict readiness — source unique de mapping verdict → couleur.
    // Consommé par le ring du Hero State. Autres sites (ReadinessView,
    // MorningRevealView, DashboardTodayCards, DashboardWeeklyCards) dupliquent
    // encore ce switch en local — dette de migration hors scope Diff 3.
    static func verdictAccent(_ verdict: String?) -> Color {
        switch verdict {
        case "go":       return .statusGreen
        case "moderate": return .statusYellow
        case "rest":     return .statusOrange
        default:         return .gray
        }
    }

    // Composition corporelle — deux séries stables, indépendantes du thème (lisibilité graphe)
    enum BodyCompSeries { case lean, fat }
    static func bodyComp(_ series: BodyCompSeries) -> Color {
        switch series {
        case .lean: return Color(hex: "F5A623")  // ambre — masse maigre
        case .fat:  return Color(hex: "E74C3C")  // rouge sémantique universel — masse grasse
        }
    }

    // Mood viz palette — violet→teal→green, non-moralistic gradient (intentional fixed)
    static func moodColor(for score: Int) -> Color {
        if score >= 8 { return Color.trendPositive }
        if score >= 5 { return .statusCyan }
        return Color(hex: "8B5CF6")  // indigo — introspective, not alarming
    }

    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB,
                  red:   Double(r) / 255,
                  green: Double(g) / 255,
                  blue:  Double(b) / 255,
                  opacity: Double(a) / 255)
    }
}

extension DateFormatter {
    static let isoDate: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/Montreal") ?? .current
        return f
    }()

    static let isoYearMonth: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/Montreal") ?? .current
        return f
    }()

    static let shortDateFR: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        f.locale = Locale(identifier: "fr_FR")
        return f
    }()

    static let longDateFR: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        f.locale = Locale(identifier: "fr_FR")
        return f
    }()

    static let monthYearFR: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        f.locale = Locale(identifier: "fr_FR")
        return f
    }()

    static let shortDateFRCA: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        f.locale = Locale(identifier: "fr_CA")
        return f
    }()
}

extension NumberFormatter {
    static let spaceGrouped: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = " "
        f.maximumFractionDigits = 0
        return f
    }()
}

// MARK: - Beep generator (WAV en mémoire, joue par-dessus la musique)
/// Génère un bip sinusoïdal à la fréquence `hz` et le retourne prêt à jouer.
/// Par défaut, configure AVAudioSession .playback + .mixWithOthers : audible même en mode
/// silencieux, sans couper la musique. `configuresSession: false` : l'appelant gère sa session
/// (bip de repos, RestTimerManager.playBeep).
func makeBeep(hz: Double, duration: Double, configuresSession: Bool = true) -> AVAudioPlayer? {
    let rate  = 44100
    let count = Int(Double(rate) * duration)
    var wav   = Data()

    func w16(_ v: Int16) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
    func w32(_ v: Int32) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }

    wav.append(contentsOf: "RIFF".utf8); w32(Int32(36 + count * 2))
    wav.append(contentsOf: "WAVE".utf8)
    wav.append(contentsOf: "fmt ".utf8); w32(16); w16(1); w16(1)
    w32(Int32(rate)); w32(Int32(rate * 2)); w16(2); w16(16)
    wav.append(contentsOf: "data".utf8); w32(Int32(count * 2))
    for i in 0..<count {
        let t   = Double(i) / Double(rate)
        let env = min(1.0, min(t / 0.005, (duration - t) / 0.005))
        w16(Int16(env * 28000 * sin(2 * .pi * hz * t)))
    }

#if os(iOS)
    if configuresSession {
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
    }
#endif
    let player = try? AVAudioPlayer(data: wav, fileTypeHint: "wav")
    player?.prepareToPlay()
    return player
}

// MARK: - Montreal timezone calendar (shared helper — _today_mtl() equivalent for iOS)
extension Calendar {
    static let mtl: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "America/Montreal") ?? .current
        return c
    }()
}

// MARK: - Données d'un autre jour (lot 5f C2)
/// Libellé d'un résultat servi faute de réseau alors qu'il date d'un autre jour (heure de Montréal).
/// nil = même jour : rien à marquer.
enum OfflineDayLabel {
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_CA")
        f.timeZone = Calendar.mtl.timeZone
        f.dateFormat = "d MMM"
        return f
    }()

    static func text(savedAt: Date, now: Date = DisplayClock.now) -> String? {
        let cal = Calendar.mtl
        if cal.isDate(savedAt, inSameDayAs: now) { return nil }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(savedAt, inSameDayAs: yesterday) {
            return "Données d'hier — hors ligne"
        }
        return "Données du \(day.string(from: savedAt)) — hors ligne"
    }
}

// MARK: - ISO Week helpers
extension Date {
    // "YYYY-Www" — ISO 8601 week key, Monday-based
    var isoWeekKey: String {
        let cal = Calendar(identifier: .iso8601)
        let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: self)
        guard let yr = c.yearForWeekOfYear, let wk = c.weekOfYear else { return "" }
        return String(format: "%d-W%02d", yr, wk)
    }

    // Returns (monday, sunday) as "YYYY-MM-DD", weeksAgo weeks back
    func isoWeekBounds(weeksAgo: Int = 0) -> (String, String) {
        let cal = Calendar(identifier: .iso8601)
        let target = cal.safeDateByAdding(.weekOfYear, value: -weeksAgo, to: self)
        var comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: target)
        comps.weekday = 2
        let monday = cal.date(from: comps) ?? self
        let sunday = cal.safeDateByAdding(.day, value: 6, to: monday)
        return (DateFormatter.isoDate.string(from: monday), DateFormatter.isoDate.string(from: sunday))
    }
}

// MARK: - Model UI extensions (color helpers that need SwiftUI but must not live in Models/)
extension PSSRecord {
    var categoryColor: Color {
        switch category {
        case "low":      return .statusGreen
        case "moderate": return .statusOrange
        default:         return .statusRed
        }
    }
}

// MARK: - Muscle group localization
extension String {
    var localizedMuscleGroup: String {
        switch self.lowercased() {
        case "glutes", "fessiers":                      return "Fessiers"
        case "chest", "pectorals", "pectoral":          return "Pectoraux"
        case "back":                                    return "Dos"
        case "lats", "lat":                             return "Dorsaux"
        case "shoulders", "deltoids":                   return "Épaules"
        case "rear delt", "rear delts",
             "posterior deltoid":                       return "Post. Épaule"
        case "biceps", "bicep":                         return "Biceps"
        case "triceps", "tricep":                       return "Triceps"
        case "legs", "quads", "quadriceps":             return "Quadriceps"
        case "hamstrings":                              return "Ischio-jambiers"
        case "calves":                                  return "Mollets"
        case "core", "abs":                             return "Core"
        case "obliques":                                return "Obliques"
        case "forearms":                                return "Avant-bras"
        case "traps", "trapezius":                      return "Trapèzes"
        case "rhomboids", "rhomboid":                   return "Rhomboïdes"
        case "lower back":                              return "Lombaires"
        case "rotators":                                return "Rotateurs"
        case "abductors":                               return "Abducteurs"
        case "neck":                                    return "Cou"
        default:                                        return self.capitalized
        }
    }
}

// MARK: - sets_json decode (tolérant int/str/double)
//
// sets_json.reps arrive tantôt en String (ancien logger api_log), tantôt en Int
// (rebuild backend via _rebuild_sets_json/parse_reps qui retourne list[int]).
// Sans ce helper, `as? String` échoue silencieusement sur un int → "—" à l'affichage,
// volume à 0, sets droppés en draft.
extension Dictionary where Key == String, Value == Any {
    func repsString(_ key: String = "reps") -> String? {
        if let s = self[key] as? String { return s }
        if let n = self[key] as? Int    { return String(n) }
        if let d = self[key] as? Double { return String(Int(d)) }
        return nil
    }
}

extension Text {
    /// Intitulé précédé du symbole du thème (Gameboy : « ▼ Ce qui pèse » / « ▲ Ce qui tient »,
    /// ThemeIdentity.weighsMark / holdsMark). Lecteur d'écran : intitulé seul. nil = Text(title) tel quel.
    static func marked(_ title: String, _ mark: String?) -> Text {
        guard let mark else { return Text(title) }
        return (Text(mark + " ") + Text(title)).accessibilityLabel(title)
    }
}
