import XCTest
import SwiftUI
@testable import TrainingOS

/// Leviers d'identité des thèmes (THEMES_SPEC) : polices, textures, formes, mouvement, migration 21 → 8.
@MainActor
final class ThemeIdentityTests: XCTestCase {


    private func rgba(_ color: Color, _ style: UIUserInterfaceStyle) -> [Int] {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 1000).rounded()) }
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
            ("grille-gameboy", .texture(.pixelGrid(color: Color(hex: "0F380F").opacity(0.07), spacing: 3, lineWidth: 1))),
            ("stries-lecteur", .texture(.verticalLines(color: Color.white.opacity(0.025), spacing: 3, lineWidth: 1))),
            ("lueur-forge", .radialGlow(color: Color(red: 1, green: 106 / 255, blue: 26 / 255).opacity(0.38), center: .bottom, radius: 0.6)),
        ]
        let bases: [String: Color] = ["balayage-terminal": Color(hex: "030A05"), "points-arcade": Color(hex: "170A33"),
                                      "courbes-expedition": Color(hex: "F1E9D8"), "patinoire": Color(hex: "F3F7FB"),
                                      "lueur-forge": Color(hex: "16100C"), "rayures-ring": .black,
                                      "grille-gameboy": Color(hex: "9BBC0F"), "stries-lecteur": Color(hex: "3A3D4B")]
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

    /// A3b : les polices de THEMES_SPEC (graisses listées seulement) sont embarquées et enregistrées ;
    /// graisse la plus proche ; famille absente → police système de repli.
    func testSpecFontsAreEmbeddedAndResolve() {
        let spec: [String: [Int]] = [
            "InterTight": [800], "Inter": [400, 500, 600, 700], "Anton": [400], "BarlowCondensed": [500, 600, 700],
            "BigShouldersDisplay": [700, 800], "IBMPlexSans": [400, 500, 600, 700], "Sora": [500, 600, 700],
            "Manrope": [400, 500, 600, 700], "JetBrainsMono": [400, 500, 700], "PressStart2P": [400],
            "Rubik": [400, 500, 600, 700], "Fraunces72pt": [500, 600, 700], "WorkSans": [400, 500, 600, 700],
            "SairaCondensed": [500, 600, 700], "AltusCondensed": [800], "Graduate": [400], "Barlow": [400, 500, 600, 700],
            "Silkscreen": [400, 700], "PixelifySans": [400, 500, 600, 700],
            "ChakraPetch": [400, 500, 600, 700], "ShareTechMono": [400],
        ]
        XCTAssertEqual(ThemeFontRegistry.registered.count, 57)
        // Police modifiée et renommée : sa licence OFL doit être livrée avec elle.
        XCTAssertNotNil(Bundle.main.url(forResource: "OFL-altuscondensed", withExtension: "txt"))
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

        let reference = try render("0-standard", .standard)
        XCTAssertEqual(try render("0-theme", nil), try render("0-theme-explicite", AppTheme.shared.selectedTheme.identity),
                       "identité du thème ≠ rendu sans override")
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
        // Effets de la spec : seul Terminal écrit ses libellés ; trame (Terminal) et grain (Expédition) sur la photo.
        XCTAssertEqual(AppThemeOption.allCases.filter { $0.identity.sectionLabel?.typewriter == true }, [.terminal])
        XCTAssertEqual(AppThemeOption.allCases.filter { $0.identity.photoOverlay != nil }, [.terminal, .expedition])
        // Titres : MAJUSCULES en Ring, Forge, Patinoire, Lecteur ; −0,02 em en Noir, +0,04 em en Lecteur (THEMES_SPEC).
        XCTAssertEqual(AppThemeOption.allCases.filter { $0.identity.titleCase == .uppercase }, [.ring, .forge, .patinoire, .lecteur, .altitude])
        XCTAssertEqual(AppThemeOption.allCases.filter { $0.identity.titleTrackingEm != 0 }, [.noir, .lecteur])
        XCTAssertEqual(AppThemeOption.lecteur.identity.titleTrackingEm, 0.04)
        XCTAssertEqual(AppThemeOption.noir.identity.titleTrackingEm, -0.02)
        // Photo hero : pixels Arcade ~8 pt à l'affichage (image 1000 × 1000 en remplissage 370 × 240 → 46 colonnes).
        XCTAssertEqual(ThemePhotoView.columns(CGSize(width: 1000, height: 1000), filling: CGSize(width: 370, height: 240), blockSize: 8), 46)
        XCTAssertEqual(ThemePhotoView.columns(CGSize(width: 3000, height: 1000), filling: CGSize(width: 370, height: 240), blockSize: 8), 90)
    }

    /// Changement de thème à chaud : une vue déjà affichée qui n'observe pas AppTheme (en-tête du Dashboard,
    /// entrées inchangées) se redessine avec la police et les couleurs du nouveau thème, sans relance.
    @MainActor
    func testThemeChangeRedrawsViewsAlreadyOnScreen() async throws {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(saved) }
        AppTheme.shared.applyTheme(.ring)
        let host = UIHostingController(rootView: DashboardBrandingBar(profile: nil, dash: nil, plannedSession: "Repos"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 120))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func snapshot() async throws -> Data {
            try await Task.sleep(nanoseconds: 200_000_000)
            host.view.layoutIfNeeded()
            return try XCTUnwrap(UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }.pngData())
        }
        let ring = try await snapshot()
        AppTheme.shared.applyTheme(.terminal)
        let terminal = try await snapshot()
        XCTAssertNotEqual(ring, terminal, "l'en-tête garde le thème précédent")
        AppTheme.shared.applyTheme(.ring)
        let back = try await snapshot()
        XCTAssertEqual(back, ring, "retour au thème de départ : même rendu")
    }

    /// Formes : jetons de rayon au thème (cartes, blocs imbriqués, puces) — Terminal et Ring à 0, Noir 4, Forge 6.
    func testRadiusTokensFollowTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(saved) }
        let expected: [AppThemeOption: CGFloat] = [.noir: 4, .ring: 0, .forge: 6, .verre: 22, .terminal: 0,
                                                   .arcade: 14, .expedition: 10, .patinoire: 18, .gameboy: 4, .lecteur: 3, .altitude: 4]
        for t in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(t)
            XCTAssertEqual(CGFloat.appCardRadius, expected[t], t.rawValue)
            XCTAssertEqual(CGFloat.appFieldRadius, t.identity.fieldRadius, t.rawValue)
        }
        XCTAssertEqual(ThemeButton.standard.displayTitle("Ouvrir ma séance"), "Ouvrir ma séance")
        XCTAssertEqual(AppThemeOption.terminal.identity.button.displayTitle("Ouvrir ma séance"), "[ ouvrir ma séance ]")
    }

    /// Barres de navigation : police des titres du thème (embarquée), interlettrage Noir, casse par la chaîne.
    func testNavigationBarTitlesFollowTheme() throws {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(saved) }
        for t in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(t)
            let large = ThemeNavigationBar.attributes(size: 34, style: .largeTitle)
            let font = try XCTUnwrap(large[.font] as? UIFont)
            if case .custom(let family, _, _)? = t.identity.titleFont {
                XCTAssertTrue(font.fontName.hasPrefix(family + "-"), "\(t.rawValue) : \(font.fontName)")
            }
            XCTAssertEqual(large[.kern] as? CGFloat, t.identity.titleTrackingEm * font.pointSize, t.rawValue)
            XCTAssertEqual(UINavigationBar.appearance().largeTitleTextAttributes?[.font] as? UIFont, font, t.rawValue)
        }
        XCTAssertEqual(ThemeNavigationBar.cased("Séance", .uppercase), "SÉANCE")
        XCTAssertEqual(ThemeNavigationBar.cased("Séance", nil), "Séance")
    }

    /// Libellé de section encadré et fonds figés par Réduire les animations.
    func testSectionLabelAndAnimatedBackgrounds() {
        var terminal = ThemeSectionLabel(color: .green, textCase: .lowercase, prefix: "> ", suffix: "_")
        XCTAssertEqual(terminal.text("Santé"), "> santé_")
        terminal.textCase = .uppercase
        XCTAssertEqual(terminal.text("Santé"), "> SANTÉ_")
        XCTAssertTrue(ThemeBackground.layers([.solid, .embers(.orange, count: 3, period: 4)]).isAnimated)
        XCTAssertFalse(ThemeBackground.layers([.solid, .embers(.orange, count: 3, period: 4)]).resolved(reduceMotion: true).isAnimated)
        XCTAssertFalse(ThemeBackground.blobs([], period: 30).resolved(reduceMotion: true).isAnimated)
    }

    /// onSuccess (nouveau, aucun lecteur encore) : texte sur fond plein appSuccess ≥ 4,5:1 dans les 8 thèmes.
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

    // Bascule 21 → 8 : un test par ancien rawValue (THEMES_SPEC, positions de galerie).
    func testMigrationCoversExactlyTheTwentyOneLegacyThemes() {
        XCTAssertEqual(AppThemeOption.allCases.map(\.rawValue),
                       ["noir", "ring", "forge", "verre", "terminal", "arcade", "expedition", "patinoire", "gameboy", "lecteur", "altitude"])
        XCTAssertNil(AppThemeOption.migrated(fromLegacy: ""), "nouvelle installation → défaut ring dans AppTheme.init")
        XCTAssertNil(AppThemeOption.migrated(fromLegacy: "ring"), "valeur déjà nouvelle : pas de migration")
    }
    func testMigration_monochrome() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "monochrome"), .noir) }
    func testMigration_titanium() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "titanium"), .patinoire) }
    func testMigration_oledBlack() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "oledBlack"), .terminal) }
    func testMigration_sinCity() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "sinCity"), .noir) }
    func testMigration_blood() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "blood"), .ring) }
    func testMigration_carbonFiber() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "carbonFiber"), .forge) }
    func testMigration_copperNoir() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "copperNoir"), .forge) }
    func testMigration_goldNoir() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "goldNoir"), .forge) }
    func testMigration_electric() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "electric"), .arcade) }
    func testMigration_matrix() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "matrix"), .terminal) }
    func testMigration_obsidianIce() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "obsidianIce"), .patinoire) }
    func testMigration_cyberRose() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "cyberRose"), .verre) }
    func testMigration_tokyo() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "tokyo"), .terminal) }
    func testMigration_holographic() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "holographic"), .patinoire) }
    func testMigration_arctic() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "arctic"), .patinoire) }
    func testMigration_pearl() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "pearl"), .patinoire) }
    func testMigration_desert() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "desert"), .expedition) }
    func testMigration_electricLight() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "electricLight"), .expedition) }
    func testMigration_aurora() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "aurora"), .verre) }
    func testMigration_brutalist() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "brutalist"), .forge) }
    func testMigration_liquidGlass() { XCTAssertEqual(AppThemeOption.migrated(fromLegacy: "liquidGlass"), .patinoire) }

    /// Gameboy : bouton « ▶ SAISIR », transitions en 4 pas, photo tramée dans les 4 verts seulement,
    /// ▼ / ▲ devant « pèse » / « tient » (même couleur), double cadre, 4 teintes en tout.
    func testGameboyLevers() throws {
        let id = AppThemeOption.gameboy.identity
        XCTAssertEqual(id.button.displayTitle("Saisir"), "▶ SAISIR")
        XCTAssertTrue(id.button.blinkingPrefix)
        XCTAssertEqual(AppThemeOption.allCases.filter { $0.identity.button.blinkingPrefix }, [.gameboy])
        XCTAssertEqual(id.weighsMark, "▼"); XCTAssertEqual(id.holdsMark, "▲")
        XCTAssertEqual(AppThemeOption.allCases.filter { $0.identity.weighsMark != nil }, [.gameboy])
        XCTAssertEqual(AppThemeOption.gameboy.colors.cardStyle, .outlined)
        XCTAssertEqual(id.cardInnerLine?.inset, 3)
        XCTAssertEqual(AppThemeOption.gameboy.preferredColorScheme, .light)
        // #306230 réservé au non-textuel : piste d'anneau, séparateurs, ombre du bouton, graphiques — jamais un fond de texte.
        let mid = Color(hex: "306230"), gb = AppThemeOption.gameboy.colors
        XCTAssertEqual(id.ringTrack, mid)
        XCTAssertEqual(id.button.hardShadow?.color, mid)
        XCTAssertEqual(gb.separator, mid)
        XCTAssertEqual(gb.surfaceInset, Color(hex: "8BAC0F"))
        let textSurfaces = [gb.background, gb.surfaceCard, gb.surfaceInset, gb.surfaceElevated, gb.accentMuted, gb.accent,
                            id.chips!.fill, id.chips!.activeFill, id.tags!.forceBackground, id.tags!.hypertrophyBackground]
        XCTAssertFalse(textSurfaces.contains(mid))
        XCTAssertEqual(AppThemeOption.allCases.filter { $0.identity.chips != nil || $0.identity.ringTrack != nil }, [.gameboy, .altitude])

        // 4 pas : valeur tenue 0, ¼, ½, ¾ puis fin (nil = valeur finale).
        let step = SteppedAnimation(steps: 4, duration: 0.24)
        XCTAssertEqual([0.0, 0.05, 0.07, 0.13, 0.19, 0.23].map { step.fraction(at: $0) }, [0, 0, 0.25, 0.5, 0.75, 0.75])
        XCTAssertNil(step.fraction(at: 0.24))

        // Tramage : dégradé noir → blanc, chaque pixel dans la palette, les 4 verts présents.
        guard case .dithered(let palette, let blockSize) = id.photo else { return XCTFail("photo non tramée") }
        XCTAssertEqual(blockSize, 3)
        let ramp = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 16)).image { ctx in
            for x in 0..<64 { UIColor(white: CGFloat(x) / 63, alpha: 1).setFill(); ctx.fill(CGRect(x: x, y: 0, width: 1, height: 16)) }
        }
        let out = try XCTUnwrap(ThemePhotoView.dithered(ramp, columns: 64, palette: palette).cgImage)
        let data = try XCTUnwrap(out.dataProvider?.data as Data?)
        let bpp = out.bitsPerPixel / 8
        var seen = Set<[UInt8]>()
        for y in 0..<out.height { for x in 0..<out.width {
            let o = y * out.bytesPerRow + x * bpp
            seen.insert(Array(data[o..<o + 3]))
        } }
        let expected = Set(["0F380F", "306230", "8BAC0F", "9BBC0F"].map { hex in
            stride(from: 0, to: 6, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! } })
        XCTAssertEqual(seen, expected)
    }

    /// Lecteur : bouton « ▶ SAISIR » biseauté (inversé à l'appui), chiffres en Share Tech Mono, cadre extérieur
    /// 3 pt + 1 pt, ombre intérieure, défilement et analyseur — leviers propres au Lecteur, sans effet ailleurs.
    func testLecteurLevers() throws {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(saved) }
        let id = AppThemeOption.lecteur.identity
        XCTAssertEqual(id.button.displayTitle("Saisir"), "▶ SAISIR")
        XCTAssertFalse(id.button.blinkingPrefix)
        XCTAssertEqual(AppThemeOption.lecteur.preferredColorScheme, .dark)
        XCTAssertEqual(AppThemeOption.lecteur.colors.cardStyle, .outlined)
        XCTAssertEqual(id.cardOuterFrame.map(\.width), [1, 3, 2])
        XCTAssertEqual(id.cardInnerShadow?.radius, 6); XCTAssertEqual(id.cardInnerShadow?.y, 2)
        for t in AppThemeOption.allCases where t != .lecteur {
            AppTheme.shared.applyTheme(t)
            if t != .altitude { XCTAssertEqual(Font.appCardMetricTitle, Font.appCardMetric, "\(t.rawValue) : titre d'exercice inchangé") }
            let other = t.identity
            XCTAssertNil(other.button.bevel, t.rawValue); XCTAssertTrue(other.cardOuterFrame.isEmpty, t.rawValue)
            XCTAssertNil(other.cardInnerShadow, t.rawValue); XCTAssertFalse(other.marqueeTitles, t.rawValue)
            XCTAssertNil(other.restSpectrum, t.rawValue)
            if t != .altitude { XCTAssertNil(other.numberFont, t.rawValue) }
        }

        // Chiffres : Share Tech Mono ; titres : Chakra Petch.
        AppTheme.shared.applyTheme(.lecteur)
        XCTAssertEqual(Font.appHero, Font.custom("ShareTechMono-Regular", fixedSize: 42))
        XCTAssertEqual(Font.appTitle, Font.custom("ChakraPetch-Bold", fixedSize: 22))
        let metric = AppTheme.shared.heroNumberSize - 6
        XCTAssertEqual(Font.appCardMetric, Font.custom("ShareTechMono-Regular", fixedSize: metric))
        XCTAssertEqual(Font.appCardMetricTitle, Font.custom("ChakraPetch-Bold", fixedSize: metric), "titre d'exercice en cours")

        // Cadre dessiné vers l'intérieur : la carte rendue garde sa taille ; bord 1 pt #15161C, puis 3 pt #5A5F70.
        let card = ImageRenderer(content: Color.clear.frame(width: 80, height: 60).glassCard())
        card.scale = 1
        let cg = try XCTUnwrap(card.cgImage)
        XCTAssertEqual([cg.width, cg.height], [80, 60], "aucun débordement (carte sans titre : pas de barre de fenêtre)")
        // Carte titrée : barre de titre (20 pt) sous le cadre (1 + 3 + 2 pt) ; largeur inchangée.
        let titled = ImageRenderer(content: Color.clear.frame(width: 80, height: 60).glassCard(windowTitle: "Titre"))
        titled.scale = 1
        XCTAssertEqual(try XCTUnwrap(titled.cgImage).height, 60 + 20 + 6)
        let px = try XCTUnwrap(cg.dataProvider?.data as Data?)
        func rgb(_ x: Int, _ y: Int) -> String {
            let o = y * cg.bytesPerRow + x * cg.bitsPerPixel / 8
            return px[o..<o + 3].map { String(format: "%02X", $0) }.joined()
        }
        XCTAssertEqual(rgb(40, 0), "15161C"); XCTAssertEqual(rgb(40, 2), "5A5F70"); XCTAssertEqual(rgb(0, 30), "15161C")

        // Biseau : l'appui inverse le reflet (rendus différents) ; sans biseau, rien.
        func render(_ view: some View) throws -> Data {
            let r = ImageRenderer(content: view.frame(width: 120, height: 44).background(Color(hex: "4A4F61")))
            r.scale = 1
            return try XCTUnwrap(r.cgImage?.dataProvider?.data as Data?)
        }
        let bevel = try XCTUnwrap(id.button.bevel)
        let up = try render(ThemeBevelView(bevel: bevel, pressed: false, cornerRadius: 3))
        let down = try render(ThemeBevelView(bevel: bevel, pressed: true, cornerRadius: 3))
        XCTAssertNotEqual(up, down)
        XCTAssertEqual(try render(ThemeBevelView(bevel: nil, pressed: false, cornerRadius: 3)), try render(Color.clear))

        // Analyseur : hauteurs dans [0,15 ; 1] et qui bougent.
        let levels = (0..<RestSpectrumView.bars).flatMap { i in stride(from: 0.0, to: 5, by: 0.25).map { RestSpectrumView.level(bar: i, time: $0) } }
        XCTAssertTrue(levels.allSatisfy { $0 >= 0.15 && $0 <= 1 })
        XCTAssertGreaterThan(Set(levels.map { ($0 * 100).rounded() }).count, 20)
    }
}
