import XCTest
import SwiftUI
@testable import TrainingOS

/// War Room (maquette validée) : QG, Moment de victoire, Trophées, Coup de main — 10 thèmes, PNG sur disque,
/// et débordement horizontal (375 et 320 pt). Fixtures = sortie réelle de api/war_room_hq.py (89 victoires).
/// Réseau : tout chemin → 503 (rendu des données seules), aucune écriture attendue.
/// Ne tourne que si THEME_GALLERY_DIR est défini (xcodebuild : TEST_RUNNER_THEME_GALLERY_DIR=…).
@MainActor
final class WarRoomGalleryTests: XCTestCase {
    static let hqJSON = #"""
{"level":{"number":5,"name":"Solidité","victories":89,"threshold":60,"next_threshold":100,"remaining":11,"fraction":0.725,"total_text":"89 journées de victoire","remaining_text":"Encore 11 victoires → Niveau 6"},"levels":[{"number":1,"name":"En mouvement","threshold":1,"state":"earned","title":"Niveau 1 · En mouvement","state_text":"obtenu"},{"number":2,"name":"Fondations","threshold":7,"state":"earned","title":"Niveau 2 · Fondations","state_text":"obtenu"},{"number":3,"name":"Bâtisseur","threshold":15,"state":"earned","title":"Niveau 3 · Bâtisseur","state_text":"obtenu"},{"number":4,"name":"Persévérance","threshold":30,"state":"earned","title":"Niveau 4 · Persévérance","state_text":"obtenu"},{"number":5,"name":"Solidité","threshold":60,"state":"current","title":"Niveau 5 · Solidité","state_text":"actuel"},{"number":6,"name":"Cent victoires","threshold":100,"state":"upcoming","title":"Niveau 6 · Cent victoires","state_text":"à 100 victoires"}],"today":{"date":"2026-12-14","date_text":"lundi 14 déc.","status":null,"question":"Cette journée est une victoire ?","status_text":null},"week":{"monday":"2026-12-14","quest":6,"victories":0,"reached":false,"quest_text":"Quête : 6 victoires","progress_text":"0 / 6 · encore 6 jours","last_week_text":"Sem. dernière : 5","days":[{"date":"2026-12-14","letter":"L","state":"today","is_today":true},{"date":"2026-12-15","letter":"M","state":"future","is_today":false},{"date":"2026-12-16","letter":"M","state":"future","is_today":false},{"date":"2026-12-17","letter":"J","state":"future","is_today":false},{"date":"2026-12-18","letter":"V","state":"future","is_today":false},{"date":"2026-12-19","letter":"S","state":"future","is_today":false},{"date":"2026-12-20","letter":"D","state":"future","is_today":false}]},"weeks":{"weeks":[{"monday":"2026-10-26","victories":6,"quest":6,"reached":true,"current":false,"label":"26 oct."},{"monday":"2026-11-02","victories":5,"quest":6,"reached":false,"current":false,"label":"2 nov."},{"monday":"2026-11-09","victories":5,"quest":6,"reached":false,"current":false,"label":"9 nov."},{"monday":"2026-11-16","victories":5,"quest":6,"reached":false,"current":false,"label":"16 nov."},{"monday":"2026-11-23","victories":5,"quest":6,"reached":false,"current":false,"label":"23 nov."},{"monday":"2026-11-30","victories":5,"quest":6,"reached":false,"current":false,"label":"30 nov."},{"monday":"2026-12-07","victories":5,"quest":6,"reached":false,"current":false,"label":"7 déc."},{"monday":"2026-12-14","victories":0,"quest":6,"reached":false,"current":true,"label":"14 déc."}],"legend":"En couleur : les semaines qui ont atteint la quête.","trend_text":"Ta moyenne recule : 5,0 sur les 4 dernières, contre 5,5 avant. Chaque journée compte."},"month":{"title":"DÉCEMBRE","victories":10,"victories_label":"victoires","previous_total":21,"previous_label":"en novembre","delta":0,"delta_text":"0","delta_label":"vs nov. au même jour"},"records":{"best_week":{"value":6,"label":"Meilleure semaine","detail":"sem. du 19 oct."},"best_month":{"value":24,"label":"Meilleur mois","detail":"octobre 2026"},"longest_day_streak":{"value":6,"label":"Plus longue série de jours","detail":"6 jours d’affilée"},"winning_weeks_streak":{"value":4,"label":"Semaines gagnantes d’affilée","detail":"quête atteinte"}},"badges":[{"id":"first","title":"Premier pas","symbol":"1","earned":true,"earned_date":"2026-08-15","current":1,"target":1,"requirement":"1 journée de victoire","progress_text":"obtenu"},{"id":"week","title":"Une semaine construite","symbol":"7","earned":true,"earned_date":"2026-08-23","current":7,"target":7,"requirement":"7 journées de victoire","progress_text":"obtenu"},{"id":"month","title":"Un mois de victoires","symbol":"30","earned":true,"earned_date":"2026-09-24","current":30,"target":30,"requirement":"30 journées de victoire","progress_text":"obtenu"},{"id":"centurion","title":"Centurion","symbol":"100","earned":false,"earned_date":null,"current":89,"target":100,"requirement":"100 journées de victoire","progress_text":"89/100"},{"id":"return","title":"Le retour","symbol":null,"earned":true,"earned_date":"2026-09-05","current":null,"target":null,"requirement":"Une victoire après une journée sans victoire","progress_text":"obtenu"},{"id":"weeks3","title":"3 semaines gagnantes","symbol":"3×","earned":true,"earned_date":null,"current":0,"target":3,"requirement":"Quête atteinte 3 semaines d’affilée","progress_text":"obtenu"}],"badges_text":"5 obtenus","next_trophy":{"id":"centurion","title":"Centurion · 100 journées de victoire","progress_text":"89 / 100 · encore 11 victoires","current":89,"target":100},"footer":"Une interruption ne retire jamais une victoire, un niveau ni un badge."}
"""#
    static let momentJSON = #"""
{"title":"Victoire","rank":90,"rank_text":"90e journée de victoire","quest":{"title":"Quête de la semaine","done":1,"target":6,"value_text":"1 / 6","fraction":0.1667},"level":{"title":"Niveau 6","value_text":"encore 10","fraction":0.75},"level_up_text":null,"record":{"title":"RECORD BATTU","text":"Plus longue série : 6 jours d’affilée"},"button":"Continuer"}
"""#

    static func hq() throws -> WarRoomHQ { try APIService.decoder.decode(WarRoomHQ.self, from: Data(hqJSON.utf8)) }
    static func moment() throws -> WarRoomMoment { try APIService.decoder.decode(WarRoomMoment.self, from: Data(momentJSON.utf8)) }

    func testFixturesDecode() throws {
        let hq = try Self.hq()
        XCTAssertEqual(hq.level.name, "Solidité")
        XCTAssertEqual(hq.week.days.map(\.letter), ["L", "M", "M", "J", "V", "S", "D"])
        XCTAssertEqual(hq.weeks.weeks.count, 8)
        XCTAssertEqual(try Self.moment().rankText, "90e journée de victoire")
    }

    func testArsenalSubtitleDecodes() throws {
        let json = #"[{"id":"a","label":"Gym","category":"physical","use_count":0,"sort_order":0,"subtitle":"Physique · déployée 0 fois"}]"#
        let items = try APIService.decoder.decode([WarRoomArsenalItem].self, from: Data(json.utf8))
        XCTAssertEqual(items.first?.subtitle, "Physique · déployée 0 fois")
    }

    private func viewModel(pending: Bool) throws -> WarRoomViewModel {
        let vm = WarRoomViewModel()
        vm.hq = try Self.hq()
        vm.arsenal = try APIService.decoder.decode([WarRoomArsenalItem].self, from: Data(#"""
[{"id":"a","label":"Pouvoir aller au gym","category":"physical","use_count":0,"sort_order":0,"subtitle":"Physique · déployée 0 fois"},
 {"id":"b","label":"Appeler quelqu’un de confiance avant de décider quoi que ce soit","category":"call","use_count":2,"sort_order":1,"subtitle":"Appel · déployée 2 fois"}]
"""#.utf8))
        vm.holdPending = pending ? .init(weaponLabel: "Pouvoir aller au gym", deployedAt: Date(), notificationId: "x") : nil
        return vm
    }

    private func screens() throws -> [(String, AnyView)] {
        let hq = try Self.hq()
        let qg = try viewModel(pending: false), help = try viewModel(pending: true)
        return [
            ("30-warroom-qg", AnyView(NavigationStack { WarRoomHQView(vm: qg) })),
            ("31-warroom-victoire", AnyView(WarRoomMomentView(moment: try Self.moment(), haptics: false) {})),
            ("32-warroom-trophees", AnyView(NavigationStack { WarRoomTrophiesView(hq: hq) })),
            ("33-warroom-coup-de-main", AnyView(NavigationStack { CoupDeMainView(vm: help, loads: false) })),
        ]
    }

    private func render(dir: URL, size: CGSize, themes: [AppThemeOption]) async throws -> [String] {
        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var overflow: [String] = []
        for theme in themes {
            AppTheme.shared.applyTheme(theme)
            for (name, view) in try screens() {
                let host = UIHostingController(rootView: view.id(theme).transaction { $0.animation = nil; $0.disablesAnimations = true })
                host.overrideUserInterfaceStyle = theme.preferredColorScheme == .light ? .light : .dark
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(origin: .zero, size: size)
                window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
                window.rootViewController = host
                window.makeKeyAndVisible()
                for _ in 0..<6 {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    host.view.layoutIfNeeded()
                }
                func scrolls(_ v: UIView) -> [UIScrollView] { (v as? UIScrollView).map { [$0] } ?? [] + v.subviews.flatMap(scrolls) }
                for s in scrolls(host.view) where s.contentSize.width > size.width + 0.5 && s.frame.width >= size.width - 1
                    && !s.isPagingEnabled && s.alwaysBounceHorizontal == false && s.contentSize.height > s.contentSize.width {
                    overflow.append("\(theme.rawValue) \(name) : contenu \(Int(s.contentSize.width)) pt > \(Int(size.width)) pt")
                }
                let ideal = host.sizeThatFits(in: CGSize(width: size.width, height: .greatestFiniteMagnitude)).width
                if ideal > size.width + 0.5 { overflow.append("\(theme.rawValue) \(name) : page \(Int(ideal)) pt > \(Int(size.width)) pt") }
                let image = UIGraphicsImageRenderer(size: size).image { _ in
                    host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                }
                window.isHidden = true
                window.rootViewController = nil
                let index = AppThemeOption.allCases.firstIndex(of: theme)!
                try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(
                    String(format: "%02d-%@-%@-%d.png", index + 1, theme.rawValue, name, Int(size.width))))
            }
        }
        return overflow
    }

    private func galleryDir() throws -> URL {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testRenderWarRoomGallery() async throws {
        let dir = try galleryDir()
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        let overflow = try await render(dir: dir, size: CGSize(width: 402, height: 874), themes: AppThemeOption.allCases)
        print("WARROOM-DEBORDEMENT-402 \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal")
    }

    func testNoHorizontalOverflowOnSmallScreens() async throws {
        let dir = try galleryDir()
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        var overflow: [String] = []
        for width in [320.0, 375.0] {
            overflow += try await render(dir: dir, size: CGSize(width: width, height: 874), themes: [.ring, .expedition, .gameboy])
        }
        print("WARROOM-DEBORDEMENT-PETITS \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal (320/375 pt)")
    }
}

/// Coup de main : la réponse « Tu as tenu ? » enregistre la tentation liée à l'arme et clôt la question.
@MainActor
final class WarRoomHoldTests: XCTestCase {
    private var suite = ""
    override func setUp() {
        suite = "WarRoomHold.\(UUID())"
        NotificationService.WarRoomHold.defaults = UserDefaults(suiteName: suite)!
    }
    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        NotificationService.WarRoomHold.defaults = .standard
    }

    func testDeployThenAnswerLogsLinkedTemptation() async throws {
        let p = NotificationService.WarRoomHold.deployed(weaponLabel: "Gym")
        XCTAssertEqual(NotificationService.WarRoomHold.pending, p)
        var logged: [(TriggerContext, Bool, String)] = []
        try await NotificationService.WarRoomHold.answer(held: true, context: .boredom, weaponLabel: "Gym") {
            logged.append(($0, $1, $2))
        }
        XCTAssertEqual(logged.count, 1)
        XCTAssertEqual(logged[0].0, .boredom)
        XCTAssertFalse(logged[0].1, "J'ai tenu → yielded = false")
        XCTAssertEqual(logged[0].2, "Gym")
        XCTAssertNil(NotificationService.WarRoomHold.pending)
    }

    func testNoTriggerChosenIsCustomAndOfflineClosesQuestion() async throws {
        NotificationService.WarRoomHold.deployed(weaponLabel: "Gym")
        var context: TriggerContext?
        try await NotificationService.WarRoomHold.answer(held: false, weaponLabel: "Gym") { c, yielded, _ in
            context = c
            XCTAssertTrue(yielded)
            throw APIError.queuedOffline
        }
        XCTAssertEqual(context, .custom)
        XCTAssertNil(NotificationService.WarRoomHold.pending, "mise en file hors ligne = réponse prise en compte")
    }

    func testFailureKeepsQuestion() async {
        NotificationService.WarRoomHold.deployed(weaponLabel: "Gym")
        do {
            try await NotificationService.WarRoomHold.answer(held: true, weaponLabel: "Gym") { _, _, _ in
                throw APIError.serverError(500, "x")
            }
            XCTFail("erreur attendue")
        } catch {}
        XCTAssertNotNil(NotificationService.WarRoomHold.pending)
    }
}
