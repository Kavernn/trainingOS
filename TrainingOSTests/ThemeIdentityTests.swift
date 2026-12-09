import XCTest
import SwiftUI
@testable import TrainingOS

/// Lot A (thèmes, 2026-12-08) : les réglages ThemeIdentity reproduisent EXACTEMENT l'ancien rendu.
/// L'oracle ci-dessous est la copie de la logique d'avant le lot A (branches `.arctic`,
/// `.electricLight` et surgical d'AppTheme.swift / Extensions.swift / DashboardHeroState.swift
/// au commit 9f7d73c2). Comparaison des couleurs résolues (clair et sombre), pour les 21 thèmes.
@MainActor
final class ThemeIdentityTests: XCTestCase {

    /// Les 21 thèmes d'avant THEMES_SPEC (oracle du rendu d'avant le lot A) ; les 8 nouveaux suivent.
    static let legacy = Array(AppThemeOption.allCases.prefix(21))

    private enum LegacyOracle {
        static func surgical(_ o: AppThemeOption) -> Bool { o.colors.accentDistribution == .surgical }
        static func accent(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.accent : (surgical(o) ? .white : o.colors.accent)
        }
        static func accentLight(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.accentLight : (surgical(o) ? .white.opacity(0.7) : o.colors.accentLight)
        }
        static func onAccent(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.onAccent : (surgical(o) ? .black : o.colors.onAccent)
        }
        static func danger(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.danger : (surgical(o) ? Color(white: 0.72) : o.colors.danger)
        }
        static func success(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.success : (surgical(o) ? Color(white: 0.68) : o.colors.success)
        }
        static func warning(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.warning : (surgical(o) ? Color(white: 0.55) : o.colors.warning)
        }
        static func info(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.info : (surgical(o) ? Color(white: 0.50) : o.colors.info)
        }
        static func trendPositive(_ o: AppThemeOption) -> Color {
            if o == .arctic { return success(o) }
            return surgical(o) ? Color(white: 0.68) : o == .electricLight ? Color(hex: "FFFF33") : Color(hex: "34C759")
        }
        static func trendNeutral(_ o: AppThemeOption) -> Color {
            if o == .arctic { return warning(o) }
            return surgical(o) ? Color(white: 0.50) : Color(hex: "FF9500")
        }
        static func trendNegative(_ o: AppThemeOption) -> Color {
            if o == .arctic { return danger(o) }
            return surgical(o) ? Color(white: 0.35) : Color(hex: "FF6B6B")
        }
        static func accentOnSurface(_ o: AppThemeOption) -> Color {
            o == .electricLight ? Color(hex: "FFFF33") : accent(o)
        }
        static func moonlight(_ o: AppThemeOption) -> Color { surgical(o) ? Color(white: 0.80) : Color(hex: "E8EDF5") }
        static func statusGreen(_ o: AppThemeOption) -> Color {
            if o == .arctic { return success(o) }
            return surgical(o) ? Color(white: 0.68) : .green
        }
        static func statusOrange(_ o: AppThemeOption) -> Color {
            if o == .arctic { return warning(o) }
            return surgical(o) ? Color(white: 0.55) : .orange
        }
        static func statusBlue(_ o: AppThemeOption) -> Color {
            if o == .arctic { return info(o) }
            return surgical(o) ? Color(white: 0.50) : o == .electricLight ? info(o) : .blue
        }
        static func statusPurple(_ o: AppThemeOption) -> Color { surgical(o) ? Color(white: 0.58) : .purple }
        static func statusYellow(_ o: AppThemeOption) -> Color { surgical(o) ? Color(white: 0.62) : .yellow }
        static func statusCyan(_ o: AppThemeOption) -> Color {
            surgical(o) ? Color(white: 0.52) : o == .electricLight ? o.colors.chartPalette[1] : .cyan
        }
        static func statusRed(_ o: AppThemeOption) -> Color {
            if o == .arctic { return danger(o) }
            return surgical(o) ? Color(white: 0.72) : .red
        }
        static func heroSurgical(_ o: AppThemeOption) -> Bool { o != .arctic && surgical(o) }
    }

    private func rgba(_ color: Color, _ style: UIUserInterfaceStyle) -> [Int] {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 1000).rounded()) }
    }

    private func assertSame(_ new: Color, _ old: Color, _ label: String, _ theme: AppThemeOption,
                            file: StaticString = #filePath, line: UInt = #line) {
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertEqual(rgba(new, style), rgba(old, style), "\(theme.rawValue).\(label) [\(style == .light ? "clair" : "sombre")]",
                           file: file, line: line)
        }
    }

    func testIdentityReproducesLegacyColorsForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        typealias O = LegacyOracle
        for t in Self.legacy {
            AppTheme.shared.selectedTheme = t
            let checks: [(String, Color, Color)] = [
                ("accent", Color.forge, O.accent(t)),
                ("accentLight", Color.forgeDeep, O.accentLight(t)),
                ("onAccent", Color.onAccent, O.onAccent(t)),
                ("danger", Color.appDanger, O.danger(t)),
                ("success", Color.appSuccess, O.success(t)),
                ("warning", Color.appWarning, O.warning(t)),
                ("info", Color.appInfo, O.info(t)),
                ("trendPositive", Color.trendPositive, O.trendPositive(t)),
                ("trendNeutral", Color.trendNeutral, O.trendNeutral(t)),
                ("trendNegative", Color.trendNegative, O.trendNegative(t)),
                ("accentOnSurface", Color.accentOnSurface, O.accentOnSurface(t)),
                ("moonlight", Color.moonlight, O.moonlight(t)),
                ("statusGreen", Color.statusGreen, O.statusGreen(t)),
                ("statusOrange", Color.statusOrange, O.statusOrange(t)),
                ("statusBlue", Color.statusBlue, O.statusBlue(t)),
                ("statusPurple", Color.statusPurple, O.statusPurple(t)),
                ("statusYellow", Color.statusYellow, O.statusYellow(t)),
                ("statusCyan", Color.statusCyan, O.statusCyan(t)),
                ("statusRed", Color.statusRed, O.statusRed(t)),
                ("previewAccent", t.resolvedPreviewAccent, O.accent(t)),
                ("previewAccentLight", t.resolvedPreviewAccentLight, O.accentLight(t)),
                ("previewOnAccent", t.resolvedPreviewOnAccent, O.onAccent(t)),
                ("previewSuccess", t.resolvedPreviewSuccess, O.success(t)),
                ("previewWarning", t.resolvedPreviewWarning, O.warning(t)),
                ("previewInfo", t.resolvedPreviewInfo, O.info(t)),
                ("previewDanger", t.resolvedPreviewDanger, O.danger(t)),
            ]
            for (label, new, old) in checks { assertSame(new, old, label, t) }
            XCTAssertEqual(DashboardHeroState.isSurgicalTheme, O.heroSurgical(t), "\(t.rawValue).heroSurgical")
        }
    }

    /// A2 : fond, halos, matière = rendu d'avant le lot A (AuroraGradientLayer, `!= .electricLight`, fill surfaceCard).
    func testBackgroundHalosAndMaterialMatchLegacyRendering() {
        for t in Self.legacy {
            let id = t.identity
            XCTAssertEqual(id.ambientHalos, t != .electricLight, "\(t.rawValue).ambientHalos")
            XCTAssertNil(id.material, "\(t.rawValue).material")
            switch id.background {
            case .solid:
                XCTAssertNotEqual(t, .aurora, "aurora doit garder son fond animé")
            case .gradient, .radialGlow, .texture, .blobs, .embers, .layers:
                XCTFail("\(t.rawValue) : aucun thème n'avait de dégradé, de lueur ni de texture")
            case .animated(let base, let overlay, let period):
                XCTAssertEqual(t, .aurora, "\(t.rawValue) : seul Aurora était animé")
                XCTAssertEqual(base.colors, [Color(hex: "0B3D2E"), Color(hex: "0E4D5C"), Color(hex: "2A1B4D")])
                XCTAssertEqual(base.start, .topLeading); XCTAssertEqual(base.end, .bottomTrailing)
                XCTAssertEqual(overlay.colors, [Color(hex: "0E4D5C"), Color(hex: "2A1B4D"), Color(hex: "0B3D2E")])
                XCTAssertEqual(overlay.start, .bottomLeading); XCTAssertEqual(overlay.end, .topTrailing)
                XCTAssertEqual(period, 8)
            }
        }
    }

    /// A2b : chaque texture et la lueur radiale dessinent quelque chose (≥ 2 couleurs) ; PNG dans
    /// THEME_GALLERY_DIR/textures si défini. Valeurs d'échantillon tirées de THEMES_SPEC quand elle les donne.
    func testTexturesAndRadialGlowRender() throws {
        let samples: [(String, ThemeBackground)] = [
            ("rayures-ring", .texture(.diagonalStripes(a: Color(hex: "0B0B0B"), b: Color(hex: "101010"), angle: 135, width: 22))),
            ("balayage-terminal", .texture(.scanlines(color: Color(hex: "39FF88").opacity(0.045), spacing: 3, lineWidth: 1))),
            ("points-arcade", .texture(.dotGrid(color: Color(hex: "2E1766"), spacing: 18, diameter: 3))),
            ("courbes-expedition", .texture(.contourLines(color: Color(hex: "5E513B").opacity(0.09), spacing: 26, lineWidth: 1))),
            ("patinoire", .texture(.rinkLines(blue: Color(hex: "1F4FA8").opacity(0.16), red: Color(hex: "D0202E").opacity(0.16), lineWidth: 6))),
            ("lueur-forge", .radialGlow(color: Color(red: 1, green: 106 / 255, blue: 26 / 255).opacity(0.38), center: .bottom, radius: 0.6)),
        ]
        let bases: [String: Color] = ["balayage-terminal": Color(hex: "030A05"), "points-arcade": Color(hex: "170A33"),
                                      "courbes-expedition": Color(hex: "F1E9D8"), "patinoire": Color(hex: "F3F7FB"),
                                      "lueur-forge": Color(hex: "16100C"), "rayures-ring": .black]
        let dir = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"].map { URL(fileURLWithPath: $0).appendingPathComponent("textures") }
        if let dir { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        for (name, style) in samples {
            let renderer = ImageRenderer(content: ZStack { bases[name]!; ThemeBackgroundView(style: style) }
                .frame(width: 402, height: 874))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage, name)
            let data = try XCTUnwrap(image.dataProvider?.data as Data?, name)
            let bpp = image.bitsPerPixel / 8
            var colors = Set<[UInt8]>()
            for offset in stride(from: 0, to: data.count - bpp, by: bpp * 97) {
                colors.insert(Array(data[offset..<offset + min(3, bpp)]))
                if colors.count > 1 { break }
            }
            XCTAssertGreaterThan(colors.count, 1, "\(name) : rendu uni")
            if let dir { try XCTUnwrap(UIImage(cgImage: image).pngData()).write(to: dir.appendingPathComponent("\(name).png")) }
        }
    }

    /// A3 : police du corps = police système d'avant le lot A (mêmes tailles, graisses, design .default).
    func testBodyFontsMatchLegacySystemFontsForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        for t in Self.legacy {
            AppTheme.shared.selectedTheme = t
            XCTAssertEqual(Font.appHeadline, Font.system(size: 17, weight: .semibold, design: .default), t.rawValue)
            XCTAssertEqual(Font.appBody, Font.system(size: 15, weight: .regular, design: .default), t.rawValue)
            XCTAssertEqual(Font.appLabel, Font.system(size: 13, weight: .medium, design: .default), t.rawValue)
            XCTAssertEqual(Font.appCaption, Font.system(size: 11, weight: .regular, design: .default), t.rawValue)
            XCTAssertEqual(Font.appCaption(scale: 0.9), Font.system(size: 11 * 0.9, weight: .regular, design: .default), t.rawValue)
            XCTAssertEqual(Font.appMicro, Font.system(size: 9, weight: .regular, design: .default), t.rawValue)
        }
    }

    /// A3b : les polices de THEMES_SPEC (graisses listées seulement) sont embarquées et enregistrées ;
    /// graisse la plus proche ; famille absente → police système de repli.
    func testSpecFontsAreEmbeddedAndResolve() {
        let spec: [String: [Int]] = [
            "InterTight": [800], "Inter": [400, 500, 600, 700], "Anton": [400], "BarlowCondensed": [500, 600, 700],
            "BigShouldersDisplay": [700, 800], "IBMPlexSans": [400, 500, 600, 700], "Sora": [500, 600, 700],
            "Manrope": [400, 500, 600, 700], "JetBrainsMono": [400, 500, 700], "PressStart2P": [400],
            "Rubik": [400, 500, 600, 700], "Fraunces72pt": [500, 600, 700], "WorkSans": [400, 500, 600, 700],
            "SairaCondensed": [500, 600, 700], "Barlow": [400, 500, 600, 700],
        ]
        XCTAssertEqual(ThemeFontRegistry.registered.count, 44)
        for (family, weights) in spec {
            for w in weights {
                let weight: Font.Weight = [400: .regular, 500: .medium, 600: .semibold, 700: .bold, 800: .heavy][w]!
                let name = ThemeFont.postScriptName(family: family, weights: weights, weight: weight)!
                XCTAssertTrue(ThemeFontRegistry.isAvailable(name), name)
                XCTAssertEqual(ThemeFont.custom(family: family, weights: weights, fallback: .default).font(size: 15, weight: weight),
                               Font.custom(name, fixedSize: 15), name)
            }
        }
        // Graisse la plus proche : Anton n'a que 400 ; Inter Tight n'a que 800 ; Sora 500…700 → .regular = Medium.
        XCTAssertEqual(ThemeFont.postScriptName(family: "Anton", weights: [400], weight: .black), "Anton-Regular")
        XCTAssertEqual(ThemeFont.postScriptName(family: "InterTight", weights: [800], weight: .regular), "InterTight-ExtraBold")
        XCTAssertEqual(ThemeFont.postScriptName(family: "Sora", weights: [500, 600, 700], weight: .regular), "Sora-Medium")
        let missing = ThemeFont.custom(family: "TrainingOS-PoliceAbsente", weights: [400], fallback: .rounded)
        XCTAssertEqual(missing.font(size: 15, weight: .bold), Font.system(size: 15, weight: .bold, design: .rounded))
    }

    /// A3b : aucun thème ne fixe de police des titres → titres et chiffres = police système d'avant.
    func testTitleFontsMatchLegacyForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        for t in Self.legacy {
            AppTheme.shared.selectedTheme = t
            let th = AppTheme.shared
            XCTAssertNil(th.identity.titleFont, t.rawValue)
            XCTAssertEqual(Font.appTitle, Font.system(size: 22, weight: th.displayWeight, design: th.titleFontDesign), t.rawValue)
            XCTAssertEqual(Font.appHero, Font.system(size: 42, weight: th.displayWeight, design: th.heroFontDesign), t.rawValue)
            XCTAssertEqual(Font.appCardHero, Font.system(size: th.heroNumberSize, weight: th.displayWeight, design: th.heroFontDesign), t.rawValue)
            XCTAssertEqual(Font.appCardMetric, Font.system(size: th.heroNumberSize - 6, weight: th.displayWeight, design: th.heroFontDesign), t.rawValue)
        }
    }

    /// A4 : aucun thème ne fixe de forme nouvelle → cartes, boutons, puces et champs d'avant.
    func testShapesAndButtonMatchLegacyForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        for t in Self.legacy {
            AppTheme.shared.selectedTheme = t
            let id = AppTheme.shared.identity
            XCTAssertNil(id.cardFill, t.rawValue)
            XCTAssertNil(id.cardInnerLine, t.rawValue)
            XCTAssertNil(id.cardHardShadow, t.rawValue)
            XCTAssertEqual(CGFloat.appPillRadius, 6, t.rawValue)
            XCTAssertEqual(CGFloat.appFieldRadius, 12, t.rawValue)
            let b = id.button
            guard case .accent = b.fill else { return XCTFail("\(t.rawValue) : remplissage du bouton") }
            XCTAssertNil(b.ink, t.rawValue); XCTAssertNil(b.border?.width, t.rawValue)
            XCTAssertNil(b.radius, t.rawValue); XCTAssertNil(b.halo?.radius, t.rawValue)
            XCTAssertNil(b.hardShadow, t.rawValue); XCTAssertNil(b.textCase, t.rawValue)
            XCTAssertEqual(b.displayTitle("Saisir la séance"), "Saisir la séance", t.rawValue)
        }
    }

    /// A4 : casse et libellé encadré (Terminal « [ saisir ] », Ring/Forge/Arcade/Patinoire en majuscules).
    func testButtonDisplayTitle() {
        var terminal = ThemeButton(); terminal.textCase = .lowercase; terminal.labelPrefix = "[ "; terminal.labelSuffix = " ]"
        XCTAssertEqual(terminal.displayTitle("Saisir"), "[ saisir ]")
        var ring = ThemeButton(); ring.textCase = .uppercase
        XCTAssertEqual(ring.displayTitle("Écart prévu"), "ÉCART PRÉVU")
    }

    /// A4 : chaque réglage de forme change le rendu réel de GlassCard / PrimaryButton (valeurs de THEMES_SPEC),
    /// et l'identité standard rend exactement comme avant (aucun override). PNG dans THEME_GALLERY_DIR/formes.
    func testShapeLeversRenderOnRealComponents() throws {
        defer { AppTheme.shared.identityOverride = nil }
        let dir = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"].map { URL(fileURLWithPath: $0).appendingPathComponent("formes") }
        if let dir { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

        func render(_ name: String, _ identity: ThemeIdentity?) throws -> Data {
            AppTheme.shared.identityOverride = identity
            let view = VStack(spacing: 24) {
                Text("Carte").padding(24).frame(maxWidth: .infinity).glassCard()
                PrimaryButton(title: "Saisir", action: {})
                AppBadge("Force", role: .info)
            }
            .padding(24).frame(width: 300, height: 320).background(Color(hex: "170A33"))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.uiImage, name)
            let png = try XCTUnwrap(image.pngData(), name)
            if let dir { try png.write(to: dir.appendingPathComponent("\(name).png")) }
            return try XCTUnwrap(renderer.cgImage?.dataProvider?.data as Data?, name)
        }

        let reference = try render("0-standard", nil)
        XCTAssertEqual(try render("0-standard-explicite", .standard), reference, "identité standard ≠ rendu sans override")
        var samples: [(String, ThemeIdentity)] = []
        var forge = ThemeIdentity()
        forge.cardFill = ThemeGradient(colors: [Color(hex: "241B15"), Color(hex: "1B140F")], start: .top, end: .bottom)
        forge.cardInnerLine = ThemeInnerLine(color: .white.opacity(0.08), width: 1, edge: nil)
        forge.button.fill = .gradient(ThemeGradient(colors: [Color(hex: "FF9A3D"), Color(hex: "F06A10")], start: .top, end: .bottom))
        forge.button.ink = Color(hex: "1A0E05"); forge.button.radius = 6; forge.button.textCase = .uppercase
        forge.button.halo = (Color(hex: "FF7A1A").opacity(0.5), 12); forge.chipRadius = 4
        samples.append(("forge", forge))
        var ring = ThemeIdentity()
        ring.cardInnerLine = ThemeInnerLine(color: Color(hex: "E3141B"), width: 3, edge: .top)
        ring.button.radius = 0; ring.button.textCase = .uppercase; ring.chipRadius = 0
        samples.append(("ring", ring))
        var arcade = ThemeIdentity()
        arcade.cardHardShadow = ThemeHardShadow(color: Color(hex: "C6FF00"), x: 4, y: 4)
        arcade.button.fill = .color(Color(hex: "C6FF00")); arcade.button.ink = Color(hex: "170A33")
        arcade.button.border = (Color(hex: "0A0420"), 2); arcade.button.radius = 12
        arcade.button.hardShadow = ThemeHardShadow(color: Color(hex: "FF2E88"), x: 4, y: 4)
        arcade.button.textCase = .uppercase; arcade.chipRadius = 10
        samples.append(("arcade", arcade))
        var terminal = ThemeIdentity()
        terminal.button.fill = .color(.clear); terminal.button.ink = Color(hex: "39FF88")
        terminal.button.border = (Color(hex: "39FF88"), 1); terminal.button.radius = 0
        terminal.button.halo = (Color(hex: "39FF88").opacity(0.5), 8); terminal.button.textCase = .lowercase
        terminal.button.labelPrefix = "[ "; terminal.button.labelSuffix = " ]"; terminal.chipRadius = 0
        samples.append(("terminal", terminal))
        var verre = ThemeIdentity()
        verre.button.fill = .color(.white.opacity(0.92)); verre.button.ink = Color(hex: "1B1440")
        verre.button.radius = ThemeShape.pill; verre.chipRadius = ThemeShape.pill
        samples.append(("verre", verre))
        for (index, (name, identity)) in samples.enumerated() {
            XCTAssertNotEqual(try render("\(index + 1)-\(name)", identity), reference, name)
        }
    }

    /// A5 : sans Réduire les animations, ressorts et apparitions d'avant pour les 21 thèmes.
    func testMotionMatchesLegacyForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        for t in Self.legacy {
            AppTheme.shared.selectedTheme = t
            let m = AppTheme.shared.identity.motion
            XCTAssertEqual(m.pressAnimation(m.press, reduceMotion: false), .spring(response: 0.3, dampingFraction: 0.7), t.rawValue)
            XCTAssertEqual(m.pressAnimation(m.pressQuick, reduceMotion: false), .spring(response: 0.2, dampingFraction: 0.7), t.rawValue)
            XCTAssertEqual(m.pressScale(0.97, reduceMotion: false), 0.97, t.rawValue)
            XCTAssertEqual(m.appearAnimation(delay: 0.1, reduceMotion: false), .spring(response: 0.42, dampingFraction: 0.82).delay(0.1), t.rawValue)
            XCTAssertEqual(m.appearOffset(reduceMotion: false), CGSize(width: 0, height: 10), t.rawValue)
            XCTAssertEqual(m.hotAppearAnimation(delay: 0.1, reduceMotion: false), .spring(response: 0.55, dampingFraction: 0.60).delay(0.1), t.rawValue)
            XCTAssertEqual(m.hotAppearScale(reduceMotion: false), 0.88, t.rawValue)
            XCTAssertEqual(AppTheme.shared.identity.background.resolved(reduceMotion: false).isAnimated, t == .aurora, t.rawValue)
        }
        XCTAssertTrue(PulsingDot.pulses(reduceMotion: false))
    }

    /// A5 : Réduire les animations, pour chaque thème : aucun fond animé, aucun effet d'appui ni pulsation,
    /// apparitions = fondu court (ThemeMotion.reducedFade, 0,15 s, sans délai, sans montée ni zoom).
    func testReduceMotionStopsEffectsAndFadesForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        XCTAssertEqual(ThemeMotion.reducedFade, .easeOut(duration: 0.15))
        for t in AppThemeOption.allCases {
            AppTheme.shared.selectedTheme = t
            let id = AppTheme.shared.identity
            let m = id.motion
            XCTAssertFalse(id.background.resolved(reduceMotion: true).isAnimated, "\(t.rawValue) : fond animé")
            XCTAssertNil(m.pressAnimation(m.press, reduceMotion: true), t.rawValue)
            XCTAssertNil(m.pressAnimation(m.pressQuick, reduceMotion: true), t.rawValue)
            XCTAssertEqual(m.pressScale(0.97, reduceMotion: true), 1, t.rawValue)
            XCTAssertEqual(m.pressScale(0.95, reduceMotion: true), 1, t.rawValue)
            XCTAssertEqual(m.appearAnimation(delay: 0.3, reduceMotion: true), ThemeMotion.reducedFade, t.rawValue)
            XCTAssertEqual(m.appearOffset(reduceMotion: true), .zero, t.rawValue)
            XCTAssertEqual(m.hotAppearAnimation(delay: 0.3, reduceMotion: true), ThemeMotion.reducedFade, t.rawValue)
            XCTAssertEqual(m.hotAppearScale(reduceMotion: true), 1, t.rawValue)
        }
        XCTAssertFalse(PulsingDot.pulses(reduceMotion: true))
        // Aurora figé = sa base exacte.
        guard case .gradient(let still) = ThemeIdentity.aurora.background.resolved(reduceMotion: true),
              case .animated(let base, _, _) = ThemeIdentity.aurora.background else { return XCTFail("Aurora") }
        XCTAssertEqual(still.colors, base.colors)
    }

    /// Jetons de la spec (tags, pèse / tient, libellés, taille de titre, photo) : défauts = rendu d'avant.
    func testSpecTokensDefaultToLegacy() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        for t in Self.legacy {
            AppTheme.shared.selectedTheme = t
            let id = AppTheme.shared.identity
            XCTAssertNil(id.tags, t.rawValue); XCTAssertNil(id.weighs, t.rawValue); XCTAssertNil(id.holds, t.rawValue)
            XCTAssertNil(id.sectionLabel, t.rawValue); XCTAssertNil(id.titleSize, t.rawValue)
            guard case .none = id.photo else { return XCTFail("\(t.rawValue) : photo") }
            assertSame(.appWeighs, .statusOrange, "appWeighs", t)
            assertSame(.appHolds, .forge, "appHolds", t)
            let heavy = CatalogueRow.profileStyle("compound_heavy")
            assertSame(heavy.ink, CatalogueRow.profileColor("compound_heavy"), "tagF", t)
            XCTAssertEqual(heavy.radius, 4, t.rawValue)
        }
        var terminal = ThemeSectionLabel(color: .green, textCase: .lowercase, prefix: "> ", suffix: "_")
        XCTAssertEqual(terminal.text("Santé"), "> santé_")
        terminal.textCase = .uppercase
        XCTAssertEqual(terminal.text("Santé"), "> SANTÉ_")
        XCTAssertTrue(ThemeBackground.layers([.solid, .embers(.orange, count: 3, period: 4)]).isAnimated)
        XCTAssertFalse(ThemeBackground.layers([.solid, .embers(.orange, count: 3, period: 4)]).resolved(reduceMotion: true).isAnimated)
        XCTAssertFalse(ThemeBackground.blobs([], period: 30).resolved(reduceMotion: true).isAnimated)
    }

    /// onSuccess (nouveau, aucun lecteur encore) : texte sur fond plein appSuccess ≥ 4,5:1 dans les 21 thèmes.
    func testOnSuccessMeetsWCAGOnEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        func luminance(_ c: [Int]) -> Double {
            func lin(_ v: Int) -> Double { let x = Double(v) / 1000; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2])
        }
        for t in AppThemeOption.allCases {
            AppTheme.shared.selectedTheme = t
            let style: UIUserInterfaceStyle = t.preferredColorScheme == .light ? .light : .dark
            let a = luminance(rgba(.onSuccess, style)), b = luminance(rgba(.appSuccess, style))
            let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(t.rawValue) onSuccess/success = \(ratio)")
        }
    }
}
