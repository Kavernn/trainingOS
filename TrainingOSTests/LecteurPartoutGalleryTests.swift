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
}
