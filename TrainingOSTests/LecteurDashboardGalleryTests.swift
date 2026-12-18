import XCTest
import SwiftUI
@testable import TrainingOS

/// Galerie Dashboard (Lecteur étendu au Dashboard) : page réelle datée d'aujourd'hui (la galerie de thèmes tombe sur
/// la branche de repli : sa fixture est datée du 2026-09-28) + planche des cartes qui dépendent du view model
/// (coach, War Room, leçon, cardio, humeur, routine du soir, hero chiffré). 10 thèmes à 402 pt, Lecteur aussi à 320
/// et 375 pt, débordement horizontal vérifié. Ne tourne que si THEME_GALLERY_DIR est défini. Aucune écriture.
@MainActor
final class LecteurDashboardGalleryTests: XCTestCase {

    func testDashboardGallery() async throws {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ThemeGalleryNetwork.nonGET = []
        UnitTestURLProtocol.handler = ThemeGalleryNetwork.reply
        defer { UnitTestURLProtocol.handler = nil }

        // Page réelle : DashboardView compare la date du payload à Date() → fixture datée d'aujourd'hui, 9 h 41.
        let now = Date()
        let today = DateFormatter.isoDate.string(from: now)
        var c = Calendar.mtl.dateComponents([.year, .month, .day], from: now)
        c.hour = 9; c.minute = 41; c.timeZone = Calendar.mtl.timeZone
        DisplayClock.fixed = Calendar.mtl.date(from: c)!
        defer { DisplayClock.fixed = nil }
        let moodKey = HeroMoodPreference.storageKey
        let savedMood = UserDefaults.standard.string(forKey: moodKey)
        UserDefaults.standard.set(HeroMood.mountainDiscipline.rawValue, forKey: moodKey)
        defer { UserDefaults.standard.set(savedMood, forKey: moodKey) }

        let suite = "LecteurDashboardGallery.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let api = APIService(dashboardDefaults: defaults)
        let loaded = await api.fetchDashboard(now: { now }, transport: { Self.reply($0, date: today) })
        XCTAssertTrue(loaded)
        let dash = try XCTUnwrap(api.dashboard)
        let plan = try XCTUnwrap(api.dashboardPlan)

        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var overflow: [String] = []
        // Dernier passage : Lecteur en Dynamic Type « Accessibilité L » (accessibility2), fichiers suffixés -axl.
        // Altitude : sans écusson, puis avec (factice, fichiers -ecusson), que l'app contienne ou non le vrai.
        let passes: [(AppThemeOption, DynamicTypeSize?, UIImage?)] = AppThemeOption.allCases.map { ($0, nil, nil) }
            + [(.lecteur, .accessibility2, nil), (.altitude, .accessibility2, nil), (.altitude, nil, try LecteurPousseTests.fakeMark())]
        defer { AppTheme.shared.identityOverride = nil }
        for (theme, dynamicType, mark) in passes {
            AppTheme.shared.identityOverride = theme == .altitude ? .altitude(mark: mark) : nil
            AppTheme.shared.applyTheme(theme)
            let screens: [(String, AnyView)] = [
                ("page", AnyView(ZStack { AmbientBackground(color: .forge); ScrollView { DashboardView(api: api).pageContent } })),
                ("cartes", AnyView(ScrollView { Self.cards(dash: dash, plan: plan) }.background(Color.appBg))),
            ]
            for width in [.lecteur, .altitude].contains(theme) ? [320.0, 375.0, 402.0] : [402.0] {
                let size = CGSize(width: width, height: 2200)
                for (name, view) in screens {
                    let screen = view.id(theme).transaction { $0.animation = nil; $0.disablesAnimations = true }
                    let host = UIHostingController(rootView: dynamicType.map { AnyView(screen.environment(\.dynamicTypeSize, $0)) } ?? AnyView(screen))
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
                        overflow.append("\(theme.rawValue)-\(name)\(dynamicType == nil ? "" : "-axl") : contenu \(Int(s.contentSize.width)) pt > \(Int(width)) pt")
                    }
                    let image = UIGraphicsImageRenderer(size: size).image { _ in
                        host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                    }
                    window.isHidden = true
                    window.rootViewController = nil
                    let index = AppThemeOption.allCases.firstIndex(of: theme)!
                    let file = String(format: "%02d-%@-dash-%@-%d%@.png", index + 1, theme.rawValue, name, Int(width),
                                      dynamicType != nil ? "-axl" : mark != nil ? "-ecusson" : "")
                    try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(file))
                }
            }
        }
        print("DASHBOARD-DEBORDEMENT \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal")
        XCTAssertEqual(ThemeGalleryNetwork.nonGET, [], "aucune écriture attendue")
    }

    /// Cartes du Dashboard qui dépendent du view model, valeurs figées.
    private static func cards(dash: DashboardData, plan: DashboardPlan) -> some View {
        func decode<T: Decodable>(_ json: String) -> T { try! JSONDecoder().decode(T.self, from: Data(json.utf8)) }
        let recovery: HealthTodayRecovery = decode(#"{"score":82,"verdict":"go","verdict_label":"Prêt","weighs":[],"holds":[]}"#)
        let hrv: HealthNormalItem = decode(#"{"key":"hrv","name":"HRV","unit":"ms","value_text":"58 ms","status_text":"Au-dessus de ta normale"}"#)
        let sleep: HealthNormalItem = decode(#"{"key":"sleep_hours","name":"Sommeil","unit":"h","value_text":"7 h 40","status_text":"Dans ta normale"}"#)
        let brief: MorningBriefData = decode(#"{"date":"2026-12-08","recommendation":"go","message":"Bonne récupération : séance prévue maintenue.","adjustments":[]}"#)
        let capsule: EducationalCapsule = decode(#"{"id":1,"category":"force","title":"Pourquoi le RIR compte","body":"Garder une ou deux reps en réserve protège la qualité des séries suivantes."}"#)
        let cardio: CardioEntry = decode(#"{"id":"c1","date":"2026-12-08","type":"course","duration_min":32}"#)
        return VStack(alignment: .leading, spacing: 14) {
            DashboardHeroState(recovery: recovery, hrv: hrv, sleep: sleep,
                               message: "Bonne récupération : séance prévue maintenue.",
                               offlineLabel: nil, weeklyStreak: 6, userName: "Vince")
            DashboardHeroState(recovery: decode(#"{"score":41,"verdict":"defer","verdict_label":"Récupération insuffisante, séance allégée conseillée","weighs":[],"holds":[]}"#),
                               hrv: nil, sleep: nil, message: nil, offlineLabel: nil, weeklyStreak: 0, userName: nil)
            CoachInsightCard(brief: brief, sessionCompletedToday: false)
            HStack(alignment: .top, spacing: 10) {
                WarRoomStripView(hasResult: false, hasTemptation: false, onResultTap: {}, onTemptationTap: {})
                    .frame(maxWidth: .infinity)
                LessonOfDayCard(capsule: capsule, isRevision: true, refreshFailed: false, onTap: {}, onRetry: {})
                    .frame(maxWidth: .infinity)
            }
            HStack(alignment: .top, spacing: 10) {
                DashboardCardioCard(entry: cardio).frame(maxWidth: .infinity)
                QuoteCard().frame(maxWidth: .infinity)
            }
            LessonOfDayCard(capsule: nil, isRevision: false, refreshFailed: true, onTap: {}, onRetry: {})
            MorningMoodPromptCard(action: {})
            EveningSleepCard()
        }
        .padding(16)
    }

    /// Même forme que ThemeGalleryTests.dashboardReply, datée de `date`, une séance de 6 exercices chaque jour.
    nonisolated static func reply(_ request: URLRequest, date: String) -> (Data, URLResponse) {
        let full: [String: [String: String]] = ["Push A": [
            "Bench Press": "4 × 6-8", "Incline Dumbbell Press": "3 × 8-10", "Cable Fly": "3 × 12-15",
            "Lateral Raise": "4 × 12-15", "Triceps Pushdown": "3 × 12", "Overhead Triceps Extension": "3 × 10-12"]]
        let schedule = Dictionary(uniqueKeysWithValues: TrainingDoctrine.dayNames.map { ($0, "Push A") })
        var json: [String: Any]
        switch request.url!.path {
        case "/api/dashboard_context", "/api/programme_data":
            json = ["active_program_id": "fixture", "current_program_id": "fixture", "schedule": schedule, "full_program": full]
        case "/api/evening_schedule":
            json = [:]
        default:
            json = ["today": "Push A", "today_session_type": "heavy", "today_session_type_label": "Lourde",
                    "today_date": date, "week": 1, "schedule": [:] as [String: String],
                    "sessions": [:] as [String: Any], "goals": [:] as [String: Any], "full_program": [:] as [String: Any],
                    "nutrition_totals": ["calories": 1240], "target_calories": 2733, "profile": [:] as [String: Any]]
        }
        if request.url!.path == "/api/dashboard_context" {
            json["schema_version"] = 1
            json["date"] = date
            json["evening_schedule"] = [:] as [String: String]
            json["session_order"] = full.keys.sorted()
            json["exercise_order"] = full.mapValues { $0.keys.sorted() }
            json["effective_week"] = ["start": date, "end": date, "days": [] as [Any]] as [String: Any]
        }
        let bytes = try! JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
        return (bytes, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
