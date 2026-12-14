import XCTest
import SwiftUI
@testable import TrainingOS

/// Galerie du Manuel (M3) : 4 écrans × chaque thème, PNG sur disque — fichier à part de ThemeGalleryTests
/// (les images existantes ne changent pas). Vraies vues, réseau servi par UnitTestURLProtocol (fixtures
/// au format exact des routes). Aucune écriture : toute requête non-GET fait échouer le test.
/// Ne tourne que si THEME_GALLERY_DIR est défini (xcodebuild : TEST_RUNNER_THEME_GALLERY_DIR=…).
private enum ManualGalleryNetwork {
    nonisolated static let frozenNow: Date = {
        var c = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 41)
        c.timeZone = Calendar.mtl.timeZone
        return Calendar.mtl.date(from: c)!
    }()
    nonisolated(unsafe) static var nonGET: [String] = []
    nonisolated(unsafe) static var served: Set<String> = []
    static func reply(_ request: URLRequest) -> (status: Int, body: Data) {
        let path = request.url?.path ?? ""
        if (request.httpMethod ?? "GET") != "GET" { nonGET.append("\(request.httpMethod ?? "?") \(path)") }
        let body: String
        switch path {
        case "/api/manual": body = ManualFixtures.manual
        case "/api/manual/progress_upper": body = ManualFixtures.detail
        case "/api/life_events": body = ManualFixtures.events
        default: return (503, Data("{}".utf8))
        }
        served.insert(path)
        return (200, Data(body.utf8))
    }
}

@MainActor
final class ManualGalleryTests: XCTestCase {
    private let size = CGSize(width: 402, height: 874)   // iPhone 16 Pro

    func testRenderManualGallery() async throws {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ManualGalleryNetwork.nonGET = []
        ManualGalleryNetwork.served = []
        UnitTestURLProtocol.handler = ManualGalleryNetwork.reply
        defer { UnitTestURLProtocol.handler = nil }
        DisplayClock.fixed = ManualGalleryNetwork.frozenNow
        defer { DisplayClock.fixed = nil }
        // Pas de seed disque d'une autre exécution : l'écran montre la fixture du jour.
        CacheInvalidation.lifeEventMutated.invalidate()

        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var draft = LifeEventDraft(start: ManualGalleryNetwork.frozenNow)
        draft.note = "Rhume"
        draft.kind = .illness
        let detected = try APIService.decoder.decode(LifeEventsPayload.self, from: Data(ManualFixtures.events.utf8)).events.last!

        var written = 0
        for theme in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(theme)
            let screens: [(String, AnyView)] = [
                ("9-manuel", AnyView(NavigationStack { ManualView() })),
                ("10-manuel-detail", AnyView(NavigationStack { ManualDetailView(key: "progress_upper") })),
                ("11-ligne-du-temps", AnyView(NavigationStack { LifeTimelineView() })),
                ("12-noter-evenement", AnyView(NavigationStack {
                    LifeEventForm(draft: .constant(draft))
                        .themeNavigationTitle("Noter un événement")
                        .navigationBarTitleDisplayMode(.inline)
                })),
                ("17-raison-evenement-detecte", AnyView(NavigationStack {
                    LifeEventForm(draft: .constant(LifeEventDraft(event: detected)))
                        .themeNavigationTitle("Ajouter une raison")
                        .navigationBarTitleDisplayMode(.inline)
                })),
            ] + [("13-titre-parametres", "Paramètres"), ("14-titre-catalogue", "Catalogue"),
                 ("15-titre-correlations", "Corrélations"), ("16-titre-recuperation", "Récupération & Sommeil")].map { name, title in
                // Grands titres longs : réduits à la largeur de la barre, jamais tronqués.
                (name, AnyView(NavigationStack {
                    ScrollView { Text("Grand titre long").padding() }
                        .themeNavigationTitle(title)
                        .navigationBarTitleDisplayMode(.large)
                }))
            }
            for (name, view) in screens {
                let host = UIHostingController(rootView: view.id(theme).transaction { $0.animation = nil; $0.disablesAnimations = true })
                host.overrideUserInterfaceStyle = theme.preferredColorScheme == .light ? .light : .dark
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(origin: .zero, size: size)
                window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
                window.rootViewController = host
                window.makeKeyAndVisible()
                for _ in 0..<12 {           // laisse les .task finir (fixtures locales)
                    try await Task.sleep(nanoseconds: 100_000_000)
                    host.view.layoutIfNeeded()
                }
                let image = UIGraphicsImageRenderer(size: size).image { _ in
                    host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                }
                window.isHidden = true
                window.rootViewController = nil
                let index = AppThemeOption.allCases.firstIndex(of: theme)!
                let file = dir.appendingPathComponent(String(format: "%02d-%@-%@.png", index + 1, theme.rawValue, name))
                try XCTUnwrap(image.pngData()).write(to: file)
                written += 1
            }
        }
        XCTAssertEqual(written, AppThemeOption.allCases.count * 9)
        XCTAssertEqual(ManualGalleryNetwork.nonGET, [], "aucune écriture attendue")
        XCTAssertTrue(ManualGalleryNetwork.served.isSuperset(of: ["/api/manual", "/api/manual/progress_upper", "/api/life_events"]),
                      "servis : \(ManualGalleryNetwork.served.sorted())")
    }
}
