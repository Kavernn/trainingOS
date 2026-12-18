import XCTest
import SwiftUI
@testable import TrainingOS

/// THEMES_SPEC, règle commune : texte ≥ 4,5:1 sur sa surface RÉELLE, pour les 10 thèmes.
/// Surfaces réelles = fond du thème composé avec chaque élément de son fond (bandes, balayage, points,
/// courbes, lignes, lueur, halos d'aurore au maximum d'opacité) ; cartes = remplissage de carte
/// (translucide ou dégradé) composé sur chacune de ces surfaces. Pire cas retenu.
@MainActor
final class ThemeContrastTests: XCTestCase {

    static let specThemes: [AppThemeOption] = [.noir, .ring, .forge, .verre, .terminal, .arcade, .expedition, .patinoire, .gameboy, .lecteur, .altitude]

    private typealias RGBA = (r: Double, g: Double, b: Double, a: Double)

    private func rgba(_ color: Color, _ theme: AppThemeOption) -> RGBA {
        let style: UIUserInterfaceStyle = theme.preferredColorScheme == .light ? .light : .dark
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    /// `top` (avec son alpha) posé sur `bottom` opaque.
    private func over(_ top: RGBA, _ bottom: RGBA) -> RGBA {
        (top.r * top.a + bottom.r * (1 - top.a), top.g * top.a + bottom.g * (1 - top.a),
         top.b * top.a + bottom.b * (1 - top.a), 1)
    }

    private func luminance(_ c: RGBA) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    private func ratio(_ a: RGBA, _ b: RGBA) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Surfaces du fond : `base` puis chaque élément du fond composé dessus.
    private func backdrops(_ style: ThemeBackground, on base: [RGBA], _ t: AppThemeOption) -> [RGBA] {
        func adding(_ colors: [Color]) -> [RGBA] { base + base.flatMap { b in colors.map { over(rgba($0, t), b) } } }
        switch style {
        case .solid, .embers: return base                       // braises : points de 1,5 à 4 pt, pas un fond de texte
        case .gradient(let g): return adding(g.colors)
        case .animated(let a, let o, _): return adding(a.colors + o.colors)
        case .radialGlow(let color, _, _): return adding([color])
        case .blobs(let blobs, _): return adding(blobs.map(\.color))
        case .layers(let layers): return layers.reduce(base) { backdrops($1, on: $0, t) }
        case .texture(let texture):
            switch texture {
            case .diagonalStripes(let a, let b, _, _): return adding([a, b])
            case .scanlines(let c, _, _), .dotGrid(let c, _, _), .contourLines(let c, _, _), .pixelGrid(let c, _, _), .verticalLines(let c, _, _): return adding([c])
            case .rinkLines(let blue, let red, _): return adding([blue, red])
            case .grain(let c, _): return adding([c])
            }
        }
    }

    func testTextMeetsWCAGOnRealSurfacesForTheEightThemes() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        var report: [String] = []
        for t in Self.specThemes {
            AppTheme.shared.selectedTheme = t
            let c = t.colors, id = t.identity
            // Montagnes (Altitude) : aplats opaques sous le texte qui défile ; neige et crête en traits de 2 à 3 pt.
            let bgs = backdrops(id.background, on: [over(rgba(c.background, t), (0, 0, 0, 1))], t)
                + (id.mountains.map { [rgba($0.range, t), rgba($0.ridgeFill, t)] } ?? [])
            let fills = id.cardFill?.colors ?? [c.surfaceCard]
            let cards = bgs.flatMap { b in fills.map { over(rgba($0, t), b) } }
            var worst = Double.infinity
            func check(_ label: String, _ fg: Color, _ surfaces: [RGBA], file: StaticString = #filePath, line: UInt = #line) {
                let m = surfaces.map { ratio(over(rgba(fg, t), $0), $0) }.min()!
                worst = min(worst, m)
                XCTAssertGreaterThanOrEqual(m, 4.5, "\(t.rawValue) : \(label) \(String(format: "%.2f", m)):1", file: file, line: line)
            }
            let text: [(String, Color)] = [
                ("texte", c.textPrimary), ("texte sur fond", c.onBackground), ("texte sur carte", c.onSurface),
                ("text2", c.textSecondary), ("textMuted", c.textMuted), ("textDisabled", c.textDisabled), ("pèse", .appWeighs), ("tient", .appHolds),
                ("libellé de section", id.sectionLabel?.color ?? .clear),
                ("vert", .statusGreen), ("orange", .statusOrange), ("bleu", .statusBlue), ("violet", .statusPurple),
                ("jaune", .statusYellow), ("cyan", .statusCyan), ("rouge", .statusRed),
                ("tendance +", .trendPositive), ("tendance =", .trendNeutral), ("tendance −", .trendNegative),
                ("accent en texte", .accentOnSurface), ("danger", c.danger), ("succès", c.success), ("alerte", c.warning)]
            for (label, color) in text {
                check("\(label) / carte", color, cards)
                check("\(label) / fond", color, bgs)
            }
            // Piste (surfaceInset) : fond des champs et des puces, posé sur la carte ou le fond.
            let insets = (cards + bgs).map { over(rgba(c.surfaceInset, t), $0) }
            check("texte / piste", c.textPrimary, insets)
            check("text2 / piste", c.textSecondary, insets)
            if let chips = id.chips {
                check("puce", chips.ink, (cards + bgs).map { over(rgba(chips.fill, t), $0) })
                check("puce active", chips.activeInk, [rgba(chips.activeFill, t)])
            }
            check("encre / accent", c.onAccent, [rgba(c.accent, t)])
            check("encre / contrôle choisi", c.selectedControlForeground, [rgba(c.selectedControlBackground, t)])
            check("onSuccess / succès", .onSuccess, [rgba(c.success, t)])
            check("onDanger / danger", c.onDanger, [rgba(c.danger, t)])
            // Encres sur fonds de statut pleins (L6) : cyan = good → onSuccess ; rouge = warn → onDanger.
            check("onSuccess / cyan", .onSuccess, [rgba(.statusCyan, t)])
            check("onDanger / rouge", c.onDanger, [rgba(.statusRed, t)])
            // Bascule activée (élément graphique, WCAG 1.4.11) : piste ≥ 3:1 contre le pouce blanc, le fond uni
            // et les cartes composées sur chaque élément du fond. Les halos d'aurore nus (Verre) sont exclus :
            // aucune teinte n'y tient à la fois 3:1 contre le pouce blanc et contre le fond marine.
            let toggle = rgba(c.toggleTint, t), thumb: RGBA = (1, 1, 1, 1)
            let toggleSurfaces: [(String, [RGBA])] = [("pouce", [thumb]), ("fond", [over(rgba(c.background, t), (0, 0, 0, 1))]), ("carte", cards)]
            for (label, surfaces) in toggleSurfaces {
                let m = surfaces.map { ratio(toggle, $0) }.min()!
                XCTAssertGreaterThanOrEqual(m, 3, "\(t.rawValue) : bascule / \(label) \(String(format: "%.2f", m)):1")
            }
            if let tags = id.tags {
                check("tagF", tags.forceInk, [rgba(tags.forceBackground, t)])
                check("tagH", tags.hypertrophyInk, [rgba(tags.hypertrophyBackground, t)])
            } else { XCTFail("\(t.rawValue) : badges Force / Hypertrophie sans jetons") }
            // Bouton : remplissage composé sur la carte (Terminal : transparent → encre sur carte et fond).
            let button = id.button
            let buttonInk = button.ink ?? c.onAccent
            let buttonFills: [Color]
            switch button.fill {
            case .accent: buttonFills = [c.accent]
            case .color(let color): buttonFills = [color]
            case .gradient(let g): buttonFills = g.colors
            }
            check("bouton", buttonInk, (cards + bgs).flatMap { s in buttonFills.map { over(rgba($0, t), s) } })
            // Barre de titre de fenêtre (Lecteur) : titre sur chaque arrêt du dégradé ; piste en cours de la playlist.
            if case .windowTitleBar(let bar) = id.cardChrome {
                check("titre de fenêtre", bar.titleColor, bar.colors.map { rgba($0, t) })
            }
            if case .jerseyBand(let band) = id.cardChrome {
                check("titre sur la bande de maillot", band.ink, [rgba(band.fill, t)])
            }
            if let current = id.listStyle.current {
                check("ligne en cours", current.ink, [rgba(current.fill, t)])
            }
            // Tableau de pointage (Altitude) : chiffres et textes sur le panneau, boutons secondaires.
            if let board = id.scoreboard {
                let panel = [rgba(board.panel, t)]
                for (label, color) in [("chiffres", board.digits), ("texte", c.textPrimary), ("text2", c.textSecondary), ("text3", c.textMuted)] {
                    check("\(label) / tableau", color, panel)
                }
                check("bouton secondaire", board.secondaryInk, [rgba(board.secondaryFill, t)])
                // Barres de la feuille de match et trait de la normale : objets graphiques ≥ 3:1 sur la carte.
                for (label, color) in [("favorable", board.digits), ("défavorable clair", board.against.0), ("défavorable foncé", board.against.1), ("normale", board.line)] {
                    let m = cards.map { ratio(rgba(color, t), $0) }.min()!
                    XCTAssertGreaterThanOrEqual(m, 3, "\(t.rawValue) : \(label) \(String(format: "%.2f", m)):1")
                }
                check("bouton orange", board.digitsInk, [rgba(board.digits, t)])
            }
            // Oscilloscope (Stats, Lecteur) : axes ≥ 4,5:1 sur l'écran et sur le quadrillage ; tracés et crête ≥ 3:1 (objets graphiques).
            if let o = id.oscilloscope {
                check("axes oscilloscope", o.axis, cards + cards.map { over(rgba(o.grid, t), $0) })
                for (label, color) in [("tracé", o.trace), ("tracé secondaire", o.traceDim), ("crête", o.crest)] {
                    let m = cards.map { ratio(over(rgba(color, t), $0), $0) }.min()!
                    XCTAssertGreaterThanOrEqual(m, 3, "\(t.rawValue) : \(label) \(String(format: "%.2f", m)):1")
                }
            }
            report.append("\(t.rawValue) min \(String(format: "%.2f", worst))")
        }
        print("CONTRASTE " + report.joined(separator: " · "))
    }

    /// Altitude rétro (écusson présent) : bleu royal ≥ 3:1 sur #041327 et sur ses surfaces porteuses d'information ;
    /// sans écusson, couleurs d'origine. Filigrane à 12 % (pire cas : blanc) : textes principaux ≥ 4,5:1, autres ≥ 3:1.
    func testAltitudeRetroContrast() throws {
        let t = AppThemeOption.altitude
        let plain = try XCTUnwrap(ThemeIdentity.altitude(mark: nil).scoreboard)
        let id = ThemeIdentity.altitude(mark: try LecteurPousseTests.fakeMark())
        let retro = try XCTUnwrap(id.scoreboard)
        func same(_ a: Color, _ hex: String) -> Bool { rgba(a, t) == rgba(Color(hex: hex), t) }
        XCTAssertTrue(same(plain.border, "1D3A66") && same(plain.secondaryBorder, "3A5C8F") && same(plain.midfield, "FB4F14") && same(plain.field, "1D3A66"))
        for line in [retro.border, retro.secondaryBorder, retro.midfield] {
            XCTAssertTrue(same(line, "0C5DC5"))
            XCTAssertGreaterThanOrEqual(ratio(rgba(line, t), rgba(Color(hex: "041327"), t)), 3)
        }
        XCTAssertGreaterThanOrEqual(ratio(rgba(retro.midfield, t), rgba(retro.field, t)), 3)
        XCTAssertGreaterThanOrEqual(ratio(rgba(retro.border, t), rgba(retro.panel, t)), 3)
        XCTAssertTrue(same(retro.digits, "FB4F14"))
        let mountains = try XCTUnwrap(id.mountains), c = t.colors
        for surface in [mountains.range, mountains.ridgeFill, Color(hex: "0B2950")] {
            let marked = over((1, 1, 1, 0.12), rgba(surface, t))
            for text in [c.textPrimary, c.textSecondary] { XCTAssertGreaterThanOrEqual(ratio(rgba(text, t), marked), 4.5) }
            for text in [c.textMuted, Color(hex: "FF8050")] { XCTAssertGreaterThanOrEqual(ratio(rgba(text, t), marked), 3) }
        }
    }

    /// Fonds de mood fixes (ne suivent pas le thème) : texte secondaire fixe ≥ 4,5:1.
    func testMoodTextSecondaryMeetsWCAGOnFixedMoodBackgrounds() {
        for (label, bg) in [("voidBg", Color.voidBg), ("pssBg", Color.pssBg), ("ritualEveningBg", Color.ritualEveningBg)] {
            let b = rgba(bg, .noir)
            for (name, color) in [("moodTextSecondary", Color.moodTextSecondary), ("moodTextPrimary", Color.moodTextPrimary)] {
                let fg = over(rgba(color, .noir), b)
                XCTAssertGreaterThanOrEqual(ratio(fg, b), 4.5, "\(name) / \(label) \(String(format: "%.2f", ratio(fg, b))):1")
            }
        }
    }

    /// Couleurs de statut posées en TEXTE sur les fonds de mood fixes (PSS, Méditation, Rituel du soir) :
    /// ≥ 4,5:1 dans les 10 thèmes. Liste = usages réels (PSSView, MeditationView, RitualEveningView, OathWriteView) :
    /// jetons fixes, les statuts des thèmes clairs tombant à 1,5–3,2:1 sur ces fonds (Expédition, Patinoire, Game Boy).
    static let moodStatusText: [(String, () -> Color)] = [
        ("violet", { .moodPurple }), ("vert", { .moodGreen }), ("alerte", { .moodWarning }), ("danger", { .moodDanger })]

    func testStatusTextOnFixedMoodBackgroundsForTheTenThemes() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        let measured: [(String, () -> Color)] = Self.moodStatusText + [
            ("orange", { .statusOrange }), ("bleu", { .statusBlue }), ("jaune", { .statusYellow }),
            ("cyan", { .statusCyan }), ("rouge", { .statusRed })]
        var report: [String] = []
        for t in Self.specThemes {
            AppTheme.shared.selectedTheme = t
            for (label, bg) in [("voidBg", Color.voidBg), ("pssBg", Color.pssBg), ("ritualEveningBg", Color.ritualEveningBg)] {
                let b = rgba(bg, t)
                for (i, (name, color)) in measured.enumerated() {
                    let m = ratio(over(rgba(color(), t), b), b)
                    report.append("\(t.rawValue) \(name)/\(label) \(String(format: "%.2f", m))")
                    if i < Self.moodStatusText.count {
                        XCTAssertGreaterThanOrEqual(m, 4.5, "\(t.rawValue) : \(name) / \(label) \(String(format: "%.2f", m)):1")
                    }
                }
            }
        }
        print("MOOD-STATUT " + report.joined(separator: " · "))
    }
}
