import XCTest
import SwiftUI
@testable import TrainingOS

/// Lecteur poussé (planche 10b) : capacités de thème lues par les vues ; seul Lecteur les active.
@MainActor
final class LecteurPousseTests: XCTestCase {

    func testPushedCapabilitiesOnlyOnLecteur() {
        for t in AppThemeOption.allCases {
            let id = t.identity, on = t == .lecteur
            if case .windowTitleBar = id.cardChrome { XCTAssertTrue(on, t.rawValue) } else { XCTAssertFalse(on, t.rawValue) }
            XCTAssertEqual(id.sessionDisplay == .lcdPlayer, on, t.rawValue)
            if case .playlist = id.listStyle { XCTAssertTrue(on, t.rawValue) } else { XCTAssertFalse(on, t.rawValue) }
            XCTAssertEqual(id.listStyle.isPlaylist, on || t == .altitude, t.rawValue)
            XCTAssertEqual(id.healthIndicatorsStyle == .equalizer, on, t.rawValue)
            XCTAssertEqual(id.hasWindowBar, on || t == .altitude, t.rawValue)   // Altitude : bande de maillot
            if case .lcd = id.readouts { XCTAssertTrue(on, t.rawValue) } else { XCTAssertFalse(on, t.rawValue) }
            XCTAssertEqual(id.oscilloscope != nil, on, t.rawValue)
            XCTAssertEqual(id.tabBarStyle == .transport, on, t.rawValue)
        }
    }

    /// Saira 800 (Altitude) hors de la famille « Saira Condensed » : sinon iOS la prend pour `.weight(.black)` sur les
    /// titres de Patinoire (500 à 700), dont le rendu changeait.
    func testExtraBoldStaysOutOfPatinoireFamily() throws {
        _ = ThemeFontRegistry.isAvailable("AltusCondensed-ExtraBold")
        XCTAssertEqual(try XCTUnwrap(UIFont(name: "SairaCondensed-Bold", size: 20)).familyName, "Saira Condensed")
        XCTAssertEqual(UIFont.fontNames(forFamilyName: "Saira Condensed").count, 3)
        XCTAssertEqual(try XCTUnwrap(UIFont(name: "AltusCondensed-ExtraBold", size: 20)).familyName, "Altus Condensed")
    }

    /// Altitude (planches 11, 11b) : capacités propres, seul Altitude les active.
    func testAltitudeCapabilitiesOnlyOnAltitude() {
        for t in AppThemeOption.allCases {
            let id = t.identity, on = t == .altitude
            if case .jerseyBand(let band) = id.cardChrome {
                XCTAssertTrue(on, t.rawValue)
                XCTAssertEqual(band.height, 24); XCTAssertEqual(band.stripes.map(\.height), [2, 3, 2])
            } else { XCTAssertFalse(on, t.rawValue) }
            XCTAssertEqual(id.mountains != nil, on, t.rawValue)
            XCTAssertEqual(id.sessionDisplay == .scoreboard, on, t.rawValue)
            XCTAssertEqual(id.listStyle.isGamePlan, on, t.rawValue)
            XCTAssertEqual(id.scoreboard != nil, on, t.rawValue)
            XCTAssertEqual(id.healthIndicatorsStyle == .matchSheet, on, t.rawValue)
            XCTAssertEqual(id.heroStyle == .gameDay, on, t.rawValue)
            XCTAssertEqual(id.recapStyle == .finalScoreboard, on, t.rawValue)
            if case .scoreboard = id.readouts { XCTAssertTrue(on, t.rawValue) } else { XCTAssertFalse(on, t.rawValue) }
            XCTAssertEqual(id.headerTag, on ? "MILE HIGH · 5280 PI" : nil, t.rawValue)
        }
    }

    /// Bande de maillot : 24 pt + 7 pt de rayures au-dessus du contenu d'une carte titrée ; rien sans titre.
    func testJerseyBandOnlyOnTitledCards() throws {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(saved) }
        AppTheme.shared.applyTheme(.altitude)
        func height(_ title: String?) throws -> Int {
            let r = ImageRenderer(content: Color.clear.frame(width: 160, height: 60).glassCard(windowTitle: title))
            r.scale = 1
            return try XCTUnwrap(r.cgImage).height
        }
        XCTAssertEqual(try height(nil), 60)
        XCTAssertEqual(try height("Titre"), 60 + 24 + 7)
    }

    /// Terrain : ballon au départ, à mi-terrain, à la zone des buts ; jamais hors du terrain, rien d'inventé sans total.
    func testFieldPosition() {
        XCTAssertEqual(ScoreboardField.fraction(done: 0, total: 6), 0)
        XCTAssertEqual(ScoreboardField.fraction(done: 3, total: 6), 0.5)
        XCTAssertEqual(ScoreboardField.fraction(done: 9, total: 6), 1)
        XCTAssertEqual(ScoreboardField.fraction(done: 2, total: 0), 0)
    }

    /// Deux-points éteints : même texte (même largeur, même lecture), seul le caractère devient transparent.
    func testClockKeepsItsText() {
        XCTAssertNotEqual(ScoreboardSessionView.clock("1:05", colonHidden: true), ScoreboardSessionView.clock("1:05", colonHidden: false))
        XCTAssertEqual(ScoreboardSessionView.clock("—", colonHidden: true), ScoreboardSessionView.clock("—", colonHidden: false))
    }

    /// Feuille de match : côté = ton du serveur (pas le signe de l'écart), longueur sur l'échelle du serveur ;
    /// sans normale ou sans mesure : aucune barre.
    func testMatchSheetGap() throws {
        func gap(_ extra: String) throws -> CGFloat? {
            HealthMatchGap.signed(try JSONDecoder().decode(HealthNormalItem.self, from: Data(#"{"key":"resting_hr","name":"FC repos","unit":"bpm"\#(extra)}"#.utf8)))
        }
        let band = #","low":50,"high":60,"scale_min":45,"scale_max":65"#
        XCTAssertEqual(try gap(#","value":50,"tone":"favorable"\#(band)"#), 0.5)     // FC basse = favorable → à droite
        XCTAssertEqual(try gap(#","value":65,"tone":"unfavorable"\#(band)"#), -1)
        XCTAssertEqual(try gap(#","value":57,"tone":"neutral"\#(band)"#), 0)
        XCTAssertNil(try gap(#","value":57,"tone":"neutral""#))
        XCTAssertNil(try gap(band))
    }

    /// Type de la séance du jour : libellé écrit par le serveur, absent → nil (aucun libellé inventé).
    func testDashboardDecodesSessionTypeLabel() throws {
        func decode(_ extra: String) throws -> DashboardData {
            try JSONDecoder().decode(DashboardData.self, from: Data(("""
            {"today":"Push A","today_date":"2026-12-14","week":1,"schedule":{},"sessions":{},"goals":{},
             "full_program":{},"nutrition_totals":{},"profile":{}\(extra)}
            """).utf8))
        }
        XCTAssertEqual(try decode(#","today_session_type":"heavy","today_session_type_label":"Lourde""#).todaySessionTypeLabel, "Lourde")
        XCTAssertNil(try decode("").todaySessionTypeLabel)
    }

    /// Barre de fenêtre : titre en Silkscreen embarqué, 3 mini-boutons masqués au lecteur d'écran.
    func testWindowBarUsesEmbeddedPixelFont() throws {
        guard case .windowTitleBar(let bar) = AppThemeOption.lecteur.identity.cardChrome else { return XCTFail("Lecteur sans barre") }
        // Police pixel : 11 pt minimum et Dynamic Type (relativeTo), titre de fenêtre comme libellés de tuiles.
        XCTAssertGreaterThanOrEqual(bar.titleSize, 11)
        XCTAssertEqual(bar.titleFont.font(size: bar.titleSize, weight: .regular, relativeTo: .caption2),
                       Font.custom("Silkscreen-Regular", size: 11, relativeTo: .caption2))
        XCTAssertEqual(bar.colors.count, 2)
    }

    /// Afficheur et carte de repos lisent le même calcul : en cours depuis startDate, figé en pause.
    func testRestRemainingIsSharedByCardAndLCD() {
        var clock = Date(timeIntervalSinceReferenceDate: 1_000)
        let timer = RestTimerManager(defaults: UserDefaults(suiteName: "LecteurRest.\(UUID())")!, now: { clock }, effects: { _ in })
        timer.start(seconds: 90)
        clock += 25
        XCTAssertEqual(timer.remaining(at: clock), 65)
        timer.stop()
        XCTAssertEqual(timer.remaining(at: clock + 100), timer.remaining(at: clock), "en pause : figé")
        XCTAssertEqual(FloatingRestTimerCard.formatTime(65), "1:05")
    }

    /// Écusson factice du bundle de test (celui de l'app, facultatif, est ajouté par Vince).
    static func fakeMark() throws -> UIImage {
        try XCTUnwrap(UIImage(named: "AltitudeMark", in: Bundle(for: LecteurPousseTests.self), compatibleWith: nil))
    }

    /// Écusson : présent = affiché à sa taille ; absent = aucune place prise ; jamais hors d'Altitude.
    func testTeamMarkTakesNoSpaceWithoutAsset() throws {
        defer { AppTheme.shared.identityOverride = nil }
        func height(_ mark: UIImage?) throws -> Int {
            AppTheme.shared.identityOverride = .altitude(mark: mark)
            let r = ImageRenderer(content: VStack(spacing: 4) { ThemeTeamMark(size: 28); Color.clear.frame(width: 60, height: 40) })
            r.scale = 1
            return try XCTUnwrap(r.cgImage).height
        }
        XCTAssertEqual(try height(nil), 40)
        XCTAssertEqual(try height(Self.fakeMark()), 72)
        for t in AppThemeOption.allCases where t != .altitude { XCTAssertNil(t.identity.teamMark, t.rawValue) }
    }

    func testChronoWithoutStartShowsDash() {
        XCTAssertEqual(WorkoutChronoViewModel().formattedElapsed, "—")
    }
}

/// Galerie Lecteur et Altitude (Dashboard, Santé, Séance en liste, Séance repos en pause) à 320, 375 et 402 pt + débordement
/// horizontal. Ne tourne que si THEME_GALLERY_DIR est défini. Fixtures et réseau : ceux de ThemeGalleryTests.
@MainActor
final class LecteurGalleryTests: XCTestCase {

    func testLecteurGalleryHasNoHorizontalOverflow() async throws {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ThemeGalleryNetwork.nonGET = []
        UnitTestURLProtocol.handler = ThemeGalleryNetwork.reply
        defer { UnitTestURLProtocol.handler = nil }
        DisplayClock.fixed = ThemeGalleryNetwork.frozenNow
        defer { DisplayClock.fixed = nil }

        let suite = "LecteurGallery.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let api = APIService(dashboardDefaults: defaults)
        let loaded = await api.fetchDashboard(now: { DateFormatter.isoDate.date(from: "2026-09-28")! },
                                              transport: { ThemeGalleryTests.dashboardReply($0) })
        XCTAssertTrue(loaded)

        let today = DateFormatter.isoDate.string(from: ThemeGalleryNetwork.frozenNow)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Fixtures.seanceDataJSON(today: "Pull B", todayDate: today, exerciseName: "T-Bar Row")) as? [String: Any])
        json["full_program"] = ["Pull B": ["T-Bar Row": "3x6-10", "Deadhang": "3x8-12",
                                           "Chest Supported Dumbbell Row (Incline Bench)": "3x10-12", "Face Pull": "3x12-15"]]
        let data = try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))

        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme); RestTimerManager.shared.isVisible = false }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)

        func seance() -> AnyView {
            let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
            owner.seanceData = data
            owner.startSession()
            owner.logResults["T-Bar Row"] = ExerciseLogResult(name: "T-Bar Row", weight: 85, reps: "10,10,10")
            owner.currentPlanningLoader = { _, _ in ("stale", data) }
            return AnyView(NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) })
        }
        var overflow: [String] = []
        defer { AppTheme.shared.identityOverride = nil }
        // Altitude sans puis avec écusson (factice), que l'app contienne ou non le vrai.
        let passes: [(AppThemeOption, String, ThemeIdentity?)] = [
            (.lecteur, "10-lecteur", nil), (.altitude, "11-altitude", .altitude(mark: nil)),
            (.altitude, "12-altitude-ecusson", .altitude(mark: try LecteurPousseTests.fakeMark()))]
        for (theme, prefix, identity) in passes {
        AppTheme.shared.identityOverride = identity
        AppTheme.shared.applyTheme(theme)
        for width in [320.0, 375.0, 402.0] {
            let size = CGSize(width: width, height: 874)
            // Hauteur 2 600 pt pour « 44-sante-complet » : l'égaliseur (Comparé à ta normale) est sous la ligne de flottaison.
            let screens: [(String, () -> AnyView, Bool)] = [
                ("40-dashboard", { AnyView(ZStack { AmbientBackground(color: .forge); ScrollView { DashboardView(api: api).pageContent } }) }, false),
                ("41-sante", { AnyView(HealthDashboardView()) }, false),
                ("42-seance", seance, false),
                // Repos affiché mais en pause (aucun minuteur lancé, aucune notification) : « PAUSE », bouton ⏯.
                ("43-seance-repos", seance, true),
                ("44-sante-complet", { AnyView(HealthDashboardView()) }, false),
                ("46-recap", { AnyView(NavigationStack { RecapVerdictPage(recap: .preview, close: {}, haptics: false) }) }, false),
                ("45-plus", { AnyView(MoreView()) }, false),
            ]
            for (name, make, resting) in screens {
                let size = name == "44-sante-complet" ? CGSize(width: width, height: 2600) : size
                RestTimerManager.shared.isVisible = resting
                let host = UIHostingController(rootView: make().id(theme).transaction { $0.animation = nil; $0.disablesAnimations = true })
                host.overrideUserInterfaceStyle = .dark
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(origin: .zero, size: size)
                window.overrideUserInterfaceStyle = .dark
                window.rootViewController = host
                window.makeKeyAndVisible()
                for _ in 0..<12 {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    host.view.layoutIfNeeded()
                }
                func scrolls(_ v: UIView) -> [UIScrollView] { (v as? UIScrollView).map { [$0] } ?? [] + v.subviews.flatMap(scrolls) }
                for s in scrolls(host.view) where s.contentSize.width > size.width + 0.5 && s.frame.width >= size.width - 1
                    && !s.isPagingEnabled && s.alwaysBounceHorizontal == false && s.contentSize.height > s.contentSize.width {
                    overflow.append("\(prefix)-\(name) : contenu \(Int(s.contentSize.width)) pt > \(Int(width)) pt")
                }
                let image = UIGraphicsImageRenderer(size: size).image { _ in
                    host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                }
                window.isHidden = true
                window.rootViewController = nil
                try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(prefix)-\(name)-\(Int(width)).png"))
            }
        }
        }
        print("LECTEUR-DEBORDEMENT \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal")
        XCTAssertEqual(ThemeGalleryNetwork.nonGET, [], "aucune écriture attendue")
    }
}
