import XCTest
import SwiftUI
@testable import TrainingOS

/// Galerie « Lecteur partout » : chaque zone rendue en Lecteur à 320, 375 et 402 pt (débordement horizontal vérifié),
/// et dans les 9 autres thèmes à 402 pt (diff au pixel contre l'état d'avant le lot, hors test).
/// Ne tourne que si THEME_GALLERY_DIR est défini. Fichiers : `<zone>-<écran>-<thème>-<largeur>.png`.
@MainActor
final class LecteurPartoutGalleryTests: XCTestCase {
    private func galleryDir() throws -> URL {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Lecteur à trois largeurs, les autres thèmes à 402 pt. Hauteur ≤ 2700 pt (au-delà, × 3 > 8192 px : rendu blanc).
    private func render(_ screens: [(String, () throws -> AnyView)], height: CGFloat = 874, settle: Int = 12) async throws -> [String] {
        let dir = try galleryDir()
        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var overflow: [String] = []
        for theme in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(theme)
            for width in (theme == .lecteur ? [320.0, 375, 402] : [402.0]) {
                let size = CGSize(width: width, height: height)
                for (name, make) in screens {
                    let host = UIHostingController(rootView: try make().id(theme)
                        .transaction { $0.animation = nil; $0.disablesAnimations = true })
                    host.overrideUserInterfaceStyle = theme.preferredColorScheme == .light ? .light : .dark
                    let window = UIWindow(windowScene: scene)
                    window.frame = CGRect(origin: .zero, size: size)
                    window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    for _ in 0..<settle {
                        try await Task.sleep(nanoseconds: 100_000_000)
                        host.view.layoutIfNeeded()
                    }
                    func scrolls(_ v: UIView) -> [UIScrollView] { (v as? UIScrollView).map { [$0] } ?? [] + v.subviews.flatMap(scrolls) }
                    for s in scrolls(host.view) where s.contentSize.width > width + 0.5 && s.frame.width >= width - 1
                        && !s.isPagingEnabled && s.alwaysBounceHorizontal == false && s.contentSize.height > s.contentSize.width {
                        overflow.append("\(theme.rawValue) \(name) \(Int(width)) : contenu \(Int(s.contentSize.width)) pt")
                    }
                    let ideal = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).width
                    if ideal > width + 0.5 { overflow.append("\(theme.rawValue) \(name) \(Int(width)) : page \(Int(ideal)) pt") }
                    let image = UIGraphicsImageRenderer(size: size).image { _ in
                        host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                    }
                    window.isHidden = true
                    window.rootViewController = nil
                    try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(
                        "\(name)-\(theme.rawValue)-\(Int(width)).png"))
                }
            }
        }
        return overflow
    }

    private func withFocusFlag(_ on: Bool, _ body: () async throws -> Void) async rethrows {
        let before = UserDefaults.standard.object(forKey: FocusModePreference.key)
        defer {
            if let before { UserDefaults.standard.set(before, forKey: FocusModePreference.key) }
            else { UserDefaults.standard.removeObject(forKey: FocusModePreference.key) }
        }
        UserDefaults.standard.set(on, forKey: FocusModePreference.key)
        try await body()
    }

    private func realSeance() throws -> SeanceData {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(SeanceLongTitleGalleryTests.realSeanceJSON.utf8)) as? [String: Any])
        json["today_date"] = DateFormatter.isoDate.string(from: Date())
        return try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
    }

    // MARK: L1 — Mode Focus

    func testL1Focus() async throws {
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        let data = try realSeance()
        var overflow: [String] = []
        try await withFocusFlag(true) {
            overflow = try await render([("l1-focus", {
                let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
                owner.seanceData = data
                owner.startSession()
                owner.currentPlanningLoader = { _, _ in ("stale", data) }
                return AnyView(NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) })
            })])
        }
        print("PARTOUT-DEBORDEMENT L1 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: L2 — Récap de séance

    func testL2Recap() async throws {
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        let recap = try JSONDecoder().decode(SessionRecap.self, from: Data(SessionRecap.previewJSON.utf8))
        let overflow = try await render([
            ("l2-recap-verdict", { AnyView(SessionRecapSheet(recap: recap, haptics: false)) }),
            ("l2-recap-detail", { AnyView(NavigationStack { RecapDetailPage(recap: recap) }) }),
        ], height: 1400)
        print("PARTOUT-DEBORDEMENT L2 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: L3 — Programme

    func testL3Programme() async throws {
        let program: [String: [String: String]] = [
            "Push A": ["Bench Press": "3x5-8", "Incline DB Press": "3x8-10", "Cable Fly / Pec Dec": "2x10-15",
                       "Single-Arm Cross-Body Triceps Extension": "2x10-15"],
            "Pull A": ["Machine Chest Supported Row": "3x6-10", "Barbell Curl": "3x6-10"]]
        let order = ["Push A": ["Bench Press", "Incline DB Press", "Cable Fly / Pec Dec", "Single-Arm Cross-Body Triceps Extension"],
                     "Pull A": ["Machine Chest Supported Row", "Barbell Curl"]]
        let rows = order.mapValues { names -> [String: Any] in
            ["session_id": "s-\(names.count)", "rows": names.map { name in ["id": "r-\(name)", "exercise": name, "scheme": program.values.compactMap { $0[name] }.first ?? "3x8"] }]
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "active_program_id": "p1", "current_program_id": "p1", "full_program": program,
            "schedule": ["Lun": "Push A", "Mar": "Pull A"], "exercise_order": order, "session_rows": rows] as [String: Any])
        let vm = ProgrammeViewModel(transport: { request in
            let path = request.url?.path
            let ok = path == "/api/programme_data" || path == "/api/evening_schedule"
            return (path == "/api/programme_data" ? body : Data("{}".utf8),
                    HTTPURLResponse(url: request.url!, statusCode: ok ? 200 : 503, httpVersion: nil, headerFields: nil)!)
        })
        await vm.loadData()
        let pushId = try XCTUnwrap(vm.sessionRows["Push A"]?.sessionId)
        let overflow = try await render([
            ("l3-programme-seances", { AnyView(ZStack { Color.appBg.ignoresSafeArea()
                VStack(spacing: 12) {
                    SessionListCard(name: "Push A", dayLabel: "Lundi", muscles: "Pectoraux · Triceps · Épaules",
                                    summary: "4 exercices · 10 séries · ~55 min")
                    SessionListCard(name: "Single-Arm Accessory Day", dayLabel: "Non planifiée", muscles: "Dos · Biceps",
                                    summary: "2 exercices · 6 séries")
                    Spacer()
                }.padding(16) }) }),
            ("l3-programme-seance", { AnyView(NavigationStack { SessionEditView(vm: vm, sessionId: pushId) }) }),
        ])
        print("PARTOUT-DEBORDEMENT L3 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: L4 — Catalogue et fiche exercice

    static let card = #"""
    {"id":"a1","name":"Single-Arm Cross-Body Triceps Extension","attributes":[{"label":"Prescription","value":"2×10-15 · Push A · repos 90 s"},{"label":"Équipement","value":"Câble"}],
     "programs":[{"name":"Hiver 2027","active":true,"sessions":[{"name":"Push A","prescription":"2×10-15"}]}],
     "merged":null,
     "performance":{"kind":"best_load","label":"Meilleure charge","unit":"lb","current":60.0,"best":90.0,"current_text":"60 lb","best_text":"90 lb"},
     "progression":[{"date":"2026-10-01","value":50.0},{"date":"2026-10-15","value":55.0},{"date":"2026-11-01","value":70.0},{"date":"2026-11-15","value":90.0},{"date":"2026-12-01","value":70.0},{"date":"2026-12-08","value":60.0}],
     "last_sessions":[{"date":"2026-12-08","date_text":"8 déc.","summary":"60 lb × 12 · 60 lb × 12","from_name":null},{"date":"2026-12-01","date_text":"1 déc.","summary":"90 lb × 6 · 70 lb × 11","from_name":null}],
     "alternatives":[{"id":"b2","name":"Overhead Triceps Extension","subtitle":"Câble · Triceps · 3×10-15"}],"form_values":{"id":"a1"}}
    """#

    func testL4Catalogue() async throws {
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/catalogue": return (200, Data(ThemeGalleryFixtures.catalogue.utf8))
            case "/api/exercises/a1": return (200, Data(Self.card.utf8))
            default: return (503, Data("{}".utf8))
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        let actions = CatalogueCardActions(edit: { _ in }, addToSession: { _ in }, createVariant: { _ in }, archive: { _ in })
        let overflow = try await render([
            ("l4-catalogue", { AnyView(NavigationStack { CatalogueView() }) }),
            ("l4-fiche", { AnyView(CatalogueCardSheet(route: CatalogueCardRoute(id: "a1"), actions: actions)) }),
        ], height: 1400, settle: 20)
        print("PARTOUT-DEBORDEMENT L4 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
}
