import XCTest
import SwiftUI
@testable import TrainingOS

/// Galerie Séance, vue liste (hors Focus), exercice au titre long + phase + suggestion « Dernière fois » :
/// garde-fou visuel du décalage horizontal (contenu poussé hors de l'écran, titres coupés à gauche).
/// Vérifie aussi, sans image, que la page ne déborde pas de la fenêtre (horloge réelle : défilement actif). Ne tourne que si THEME_GALLERY_DIR est défini.
@MainActor
final class SeanceLongTitleGalleryTests: XCTestCase {
    private let size = CGSize(width: 402, height: 874)   // iPhone 16 Pro
    static let exercise = "Barbell Bench Press (Incline, Pause)"

    static func data(today: String) throws -> SeanceData {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Fixtures.seanceDataJSON(today: "Push A — Intensification", todayDate: today, exerciseName: exercise,
                                    historyDate: "2026-09-21", historyWeight: 195, historyReps: "6,6,6")) as? [String: Any])
        json["full_program"] = ["Push A — Intensification": [exercise: "3x6-8", "Dips lestés": "3x8-10"]]
        json["week"] = 3
        json["mesocycle"] = ["week": 3, "phase": "intensification", "phase_label": "S3-S4", "rpe_target": "8",
                             "note": "Charges hautes, volume réduit"] as [String: Any]
        json["exercise_suggestions"] = [exercise: [
            "exercise_name": exercise, "suggestion_type": "increase_weight", "current_weight": 195,
            "suggested_weight": 200, "reason": "Dernière fois : 3×6 à 195 lbs", "fatigue_warning": false] as [String: Any]]
        return try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testRenderSeanceLongTitle() async throws {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }   // réseau indisponible : rendu des données seules
        defer { UnitTestURLProtocol.handler = nil }
        // Horloge NON figée : une horloge figée coupe le défilement du titre (Lecteur), cause du décalage.
        let data = try Self.data(today: DateFormatter.isoDate.string(from: Date()))

        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var overflow: [String] = []
        for theme in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(theme)
            let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
            owner.seanceData = data
            owner.startSession()
            owner.currentPlanningLoader = { _, _ in ("stale", data) }
            let view = NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) }
            let host = UIHostingController(rootView: view.id(theme).transaction { $0.animation = nil; $0.disablesAnimations = true })
            host.overrideUserInterfaceStyle = theme.preferredColorScheme == .light ? .light : .dark
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
            window.rootViewController = host
            window.makeKeyAndVisible()
            for _ in 0..<12 {
                try await Task.sleep(nanoseconds: 100_000_000)
                host.view.layoutIfNeeded()
            }
            // Contenu de défilement plus large que la fenêtre = décalage horizontal.
            func scrolls(_ v: UIView) -> [UIScrollView] { (v as? UIScrollView).map { [$0] } ?? [] + v.subviews.flatMap(scrolls) }
            for s in scrolls(host.view) where s.contentSize.width > size.width + 0.5 && s.frame.width >= size.width - 1
                && !s.isPagingEnabled && s.alwaysBounceHorizontal == false && s.contentSize.height > s.contentSize.width {
                overflow.append("\(theme.rawValue) : contenu \(Int(s.contentSize.width)) pt > \(Int(size.width)) pt")
            }
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            window.isHidden = true
            window.rootViewController = nil
            let index = AppThemeOption.allCases.firstIndex(of: theme)!
            try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(
                String(format: "%02d-%@-17-seance-titre-long.png", index + 1, theme.rawValue)))
        }
        print("SEANCE-DEBORDEMENT \(overflow)")
        XCTAssertEqual(overflow, [], "la page Séance déborde horizontalement")
    }
}
