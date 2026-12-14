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

    /// Rend `screens` dans les 10 thèmes (horloge réelle) ; débordement = contenu d'une vue défilante plus large
    /// que la fenêtre, ou page dont la largeur idéale dépasse l'écran.
    private func render(_ screens: () throws -> [(String, AnyView)], dir: URL) async throws -> [String] {
        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var overflow: [String] = []
        for theme in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(theme)
            for (name, view) in try screens() {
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
                func scrolls(_ v: UIView) -> [UIScrollView] { (v as? UIScrollView).map { [$0] } ?? [] + v.subviews.flatMap(scrolls) }
                for s in scrolls(host.view) where s.contentSize.width > size.width + 0.5 && s.frame.width >= size.width - 1
                    && !s.isPagingEnabled && s.alwaysBounceHorizontal == false && s.contentSize.height > s.contentSize.width {
                    overflow.append("\(theme.rawValue) \(name) : contenu \(Int(s.contentSize.width)) pt > \(Int(size.width)) pt")
                }
                let ideal = host.sizeThatFits(in: CGSize(width: size.width, height: .greatestFiniteMagnitude)).width
                if ideal > size.width + 0.5 {
                    overflow.append("\(theme.rawValue) \(name) : page \(Int(ideal)) pt > \(Int(size.width)) pt")
                }
                let image = UIGraphicsImageRenderer(size: size).image { _ in
                    host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                }
                window.isHidden = true
                window.rootViewController = nil
                let index = AppThemeOption.allCases.firstIndex(of: theme)!
                try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(
                    String(format: "%02d-%@-%@.png", index + 1, theme.rawValue, name)))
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

    /// Mode Focus, récap de séance (verdict et détail), séance bonus : titre d'exercice long, 10 thèmes.
    func testNoHorizontalOverflowInFocusRecapAndBonus() async throws {
        let dir = try galleryDir()
        let today = DateFormatter.isoDate.string(from: Date())
        let data = try Self.data(today: today)
        let seanceJSON = try JSONSerialization.data(withJSONObject: XCTUnwrap(JSONSerialization.jsonObject(with:
            Fixtures.seanceDataJSON(today: "Push A — Intensification", todayDate: today, exerciseName: Self.exercise))))
        let bonusJSON = try JSONSerialization.data(withJSONObject: [
            "has_bonus_session": true, "today_date": today, "already_logged": false, "week": 3,
            "full_program": ["Bonus": [Self.exercise: "3x6-8"]], "pushed_to_bonus": [Self.exercise],
            "inventory_types": [Self.exercise: "barbell"], "inventory_tracking": [Self.exercise: "reps"]] as [String: Any])
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/seance_bonus_data": return (200, bonusJSON)
            case "/api/seance_data": return (200, seanceJSON)
            default: return (503, Data("{}".utf8))   // le reste indisponible : rendu des données seules
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        let flagBefore = UserDefaults.standard.object(forKey: FocusModePreference.key)
        defer {
            if let flagBefore { UserDefaults.standard.set(flagBefore, forKey: FocusModePreference.key) }
            else { UserDefaults.standard.removeObject(forKey: FocusModePreference.key) }
        }
        UserDefaults.standard.set(true, forKey: FocusModePreference.key)
        let longName = "\"\(Self.exercise)\""
        let recap = try JSONDecoder().decode(SessionRecap.self, from: Data(
            SessionRecap.previewJSON.replacingOccurrences(of: "\"Bench Press\"", with: longName).utf8))
        XCTAssertTrue(recap.exercises.contains { $0.name == Self.exercise }, "récap : titre long présent")

        let overflow = try await render({
            let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
            owner.seanceData = data
            owner.startSession()
            owner.currentPlanningLoader = { _, _ in ("stale", data) }
            return [
                ("18-focus-titre-long", AnyView(NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) })),
                ("19-recap-titre-long", AnyView(SessionRecapSheet(recap: recap, haptics: false))),
                ("20-recap-detail-titre-long", AnyView(NavigationStack { RecapDetailPage(recap: recap) })),
                ("21-bonus-titre-long", AnyView(BonusSeanceView())),
            ]
        }, dir: dir)
        print("SEANCE-DEBORDEMENT-2 \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal")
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
