import XCTest
import SwiftUI
@testable import TrainingOS

/// Galerie de thèmes (diagnostic thèmes, 2026-12-08) — PAS un test de non-régression.
/// Rend Dashboard, Santé › Aujourd'hui et Catalogue (liste) dans chaque thème, PNG sur disque.
/// Réseau : URLSession.authed passe par UnitTestURLProtocol (APIService.swift, DEBUG + XCTest) ;
/// fixtures locales, autre chemin → 503. Dashboard : transport injecté (fetchDashboard).
/// Aucune écriture : toute requête non-GET fait échouer le test.
/// Ne tourne que si THEME_GALLERY_DIR est défini (xcodebuild : TEST_RUNNER_THEME_GALLERY_DIR=…).
private enum ThemeGalleryNetwork {
    /// Instant affiché par la galerie (DisplayClock) et date des fixtures Santé.
    nonisolated static let frozenNow: Date = {
        var c = DateComponents(year: 2026, month: 12, day: 8, hour: 9, minute: 41)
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
        case "/api/health/today":
            let today = DateFormatter.isoDate.string(from: ThemeGalleryNetwork.frozenNow)
            body = ThemeGalleryFixtures.health.replacingOccurrences(of: "\"date\":\"2026-12-06\"", with: "\"date\":\"\(today)\"")
        case "/api/recovery_data": body = #"{"recovery_log":[]}"#
        case "/api/catalogue": body = ThemeGalleryFixtures.catalogue
        case "/api/exercises/classification_gaps": body = #"{"total":0}"#
        default: return (503, Data("{}".utf8))
        }
        served.insert(path)
        return (200, Data(body.utf8))
    }
}

@MainActor
final class ThemeGalleryTests: XCTestCase {
    private let size = CGSize(width: 402, height: 874)   // iPhone 16 Pro

    func testRenderThemeGallery() async throws {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        ThemeGalleryNetwork.nonGET = []
        ThemeGalleryNetwork.served = []
        UnitTestURLProtocol.handler = ThemeGalleryNetwork.reply
        defer { UnitTestURLProtocol.handler = nil }

        // Dashboard : même fixture et même injection que testProductionDashboardFixtureRendering.
        let suite = "ThemeGallery.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let api = APIService(dashboardDefaults: defaults)
        let date = DateFormatter.isoDate.date(from: "2026-09-28")!
        let loaded = await api.fetchDashboard(now: { date }, transport: { Self.dashboardReply($0) })
        XCTAssertTrue(loaded)

        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)

        // Galerie déterministe : date et heure affichées figées (mardi 8 déc. 2026, 9 h 41, Montréal), quel que
        // soit le jour réel du lancement ; animations coupées par transaction (fond animé à sa phase finale).
        DisplayClock.fixed = ThemeGalleryNetwork.frozenNow
        defer { DisplayClock.fixed = nil }
        let moodKey = HeroMoodPreference.storageKey
        let savedMood = UserDefaults.standard.string(forKey: moodKey)
        UserDefaults.standard.set(HeroMood.mountainDiscipline.rawValue, forKey: moodKey)
        defer { UserDefaults.standard.set(savedMood, forKey: moodKey) }

        var written = 0
        for theme in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(theme)
            let screens: [(String, AnyView)] = [
                ("1-dashboard", AnyView(ZStack { AmbientBackground(color: .forge); ScrollView { DashboardView(api: api).pageContent } })),
                ("2-sante-aujourdhui", AnyView(HealthDashboardView())),
                ("3-catalogue", AnyView(CatalogueView())),
                // Photo d'ambiance du hero traitée par le thème (la fixture Dashboard n'a pas de photo).
                ("4-photo", AnyView(Self.heroPhoto(theme))),
                // Carte hero réelle avec photo : texte sur zone unie, statut HRV long (retour à la ligne).
                ("5-hero", AnyView(Self.heroCard())),
                ("6-parametres", AnyView(NavigationStack { SettingsView() })),
            ]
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
        XCTAssertEqual(written, AppThemeOption.allCases.count * 6)
        XCTAssertEqual(ThemeGalleryNetwork.nonGET, [], "aucune écriture attendue")
        // Preuve que les fixtures ont bien servi Santé et Catalogue (sinon : écrans d'erreur).
        XCTAssertTrue(ThemeGalleryNetwork.served.isSuperset(of: ["/api/health/today", "/api/catalogue"]),
                      "servis : \(ThemeGalleryNetwork.served.sorted())")
    }

    /// Séance active et feuille d'ajout cardio, 10 thèmes (7-seance, 8-ajout-cardio). Méthode à part : la séance
    /// démarrée ne doit pas déteindre sur les 60 images de testRenderThemeGallery (lancé avant, ordre alphabétique).
    func testRenderThemeGallerySeance() async throws {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ThemeGalleryNetwork.nonGET = []
        UnitTestURLProtocol.handler = ThemeGalleryNetwork.reply
        defer { UnitTestURLProtocol.handler = nil }
        DisplayClock.fixed = ThemeGalleryNetwork.frozenNow
        defer { DisplayClock.fixed = nil }

        // Même fixture que FocusRenderSnapshotTests : Pull B, une série déjà loggée.
        let today = DateFormatter.isoDate.string(from: ThemeGalleryNetwork.frozenNow)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Fixtures.seanceDataJSON(today: "Pull B", todayDate: today, exerciseName: "T-Bar Row")) as? [String: Any])
        json["full_program"] = ["Pull B": ["T-Bar Row": "3x6-10", "Deadhang": "3x8-12"]]
        let data = try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))

        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var written = 0
        for theme in AppThemeOption.allCases {
            AppTheme.shared.applyTheme(theme)
            let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
            owner.seanceData = data
            owner.startSession()
            owner.logResults["T-Bar Row"] = ExerciseLogResult(name: "T-Bar Row", weight: 85, reps: "10,10,10")
            owner.currentPlanningLoader = { _, _ in ("stale", data) }
            let screens: [(String, AnyView)] = [
                ("7-seance", AnyView(NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) })),
                ("8-ajout-cardio", AnyView(AddCardioSheet(onDone: {}))),
                // Libellés de réponse PSS (11 pt, Dynamic Type) et déclencheurs, sur le fond de mood fixe.
                ("9-pss-reponses", AnyView(ScrollView {
                    VStack(spacing: 16) {
                        PSSQuestionCard(index: 3, question: PSSQuestion(id: 3, text: "À quelle fréquence t'es-tu senti(e) nerveux(se) et stressé(e) ?", positive: false),
                                        selected: 3, labels: ["Jamais", "Presque\njamais", "Parfois", "Assez\nsouvent", "Très\nsouvent"], onSelect: { _ in })
                        TriggerRatingSection(triggers: ["Travail"], ratings: .constant(["Travail": 4]))
                    }
                    .padding(16)
                }.background(Color.pssBg.ignoresSafeArea()))),
            ]
            for (name, view) in screens {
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
        XCTAssertEqual(written, AppThemeOption.allCases.count * 3)
        XCTAssertEqual(ThemeGalleryNetwork.nonGET, [], "aucune écriture attendue")
    }

    /// Carte photo 370 × 240 (taille du hero), photo « mountainDiscipline » traitée par le thème.
    private static func heroPhoto(_ theme: AppThemeOption) -> some View {
        let size = CGSize(width: 370, height: 240)
        return ThemePhotoView(image: UIImage(named: HeroMood.mountainDiscipline.assetName)!, treatment: theme.identity.photo, size: size)
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appBg)
    }

    /// DashboardHeroState avec photo (préférence posée par le test), valeurs du serveur figées.
    private static func heroCard() -> some View {
        func decode<T: Decodable>(_ json: String) -> T { try! JSONDecoder().decode(T.self, from: Data(json.utf8)) }
        let recovery: HealthTodayRecovery = decode(#"{"score":82,"verdict":"go","verdict_label":"Prêt","weighs":[],"holds":[]}"#)
        let hrv: HealthNormalItem = decode(#"{"key":"hrv","name":"HRV","unit":"ms","value_text":"58 ms","status_text":"Au-dessus de ta normale"}"#)
        let sleep: HealthNormalItem = decode(#"{"key":"sleep_hours","name":"Sommeil","unit":"h","value_text":"7 h 40","status_text":"Dans ta normale"}"#)
        return ScrollView {
            DashboardHeroState(recovery: recovery, hrv: hrv, sleep: sleep,
                               message: "Bonne récupération : séance prévue maintenue.",
                               offlineLabel: nil, weeklyStreak: 6, userName: "Vince")
                .padding(16)
        }
        .background(Color.appBg)
    }

    private nonisolated static func dashboardReply(_ request: URLRequest) -> (Data, URLResponse) {
        let payload: String
        switch request.url!.path {
        case "/api/dashboard_context", "/api/programme_data":
            payload = """
            {"active_program_id":"fixture","current_program_id":"fixture",
             "schedule":{"Lun":"Lundi — Force"},
             "full_program":{"Lundi — Force":{"Squat":"3 × 8","Row":"3 × 10"}}}
            """
        case "/api/evening_schedule": payload = "{}"
        default:
            payload = """
            {"today":"Override inutilisé","today_date":"2026-09-28","week":1,
             "schedule":{},"sessions":{},"goals":{},"full_program":{},"nutrition_totals":{},"profile":{}}
            """
        }
        var bytes = Data(payload.utf8)
        if request.url!.path == "/api/dashboard_context" {
            var json = try! JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            let full = json["full_program"] as! [String: [String: String]]
            json["schema_version"] = 1
            json["date"] = "2026-09-28"
            json["evening_schedule"] = [:] as [String: String]
            json["session_order"] = full.keys.sorted()
            json["exercise_order"] = full.mapValues { $0.keys.sorted() }
            json["effective_week"] = ["start": "2026-09-28", "end": "2026-10-11", "days": [] as [Any]] as [String: Any]
            bytes = try! JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
        }
        return (bytes, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

private enum ThemeGalleryFixtures {
    /// Payload réel /api/health/today (healthTodayTargetJSON d'APIModelsTests, 2026-12-06) + schema 4.
    static let health = #"""
{"advice":{"data":{"advice":[],"advice_empty_text":"Rien à signaler : aucun écart défavorable aujourd'hui.","correlations_available":true,"missing_data":[],"training_today":true}},"date":"2026-12-06","energy":{"data":{"balance":null,"detail":"Dépense estimée jusqu'ici : 2 708 kcal. Le bilan s'affiche dès ta première saisie.","reason":"no_meals","state":"no_meals","title":"Aucun repas saisi aujourd'hui"}},"normals":{"data":{"items":[{"band_text":"normale 5 h 22 – 7 h 43","high":7.73,"key":"sleep_hours","low":5.36,"name":"Durée de sommeil","normal_text":"5 h 22 – 7 h 43","scale_max":9.33,"scale_min":4.18,"status":"above","status_text":"Au-dessus de ta normale","tone":"favorable","unit":"h","value":8.144935264719857,"value_text":"8 h 09"},{"band_text":"normale 4–10/10","high":9.34,"key":"sleep_quality","low":4.36,"name":"Qualité de sommeil","normal_text":"4–10/10","scale_max":10.0,"scale_min":1.87,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"/10","value":8.0,"value_text":"8/10"},{"band_text":"normale 28–67 ms","high":66.52,"key":"hrv","low":28.27,"name":"HRV","normal_text":"28–67 ms","scale_max":85.64,"scale_min":9.14,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"ms","value":63.006958377624116,"value_text":"63 ms"},{"band_text":"normale 72–82 bpm","high":82.82,"key":"resting_hr","low":71.78,"name":"FC repos","normal_text":"72–82 bpm","scale_max":88.34,"scale_min":62.48,"status":"below","status_text":"Sous ta normale","tone":"favorable","unit":"bpm","value":68.0,"value_text":"68 bpm"},{"band_text":"normale 69–92 bpm","high":92.1,"key":"hr_morning","low":68.35,"name":"FC matin","normal_text":"69–92 bpm","scale_max":103.97,"scale_min":53.12,"status":"below","status_text":"Sous ta normale","tone":"favorable","unit":"bpm","value":65.0,"value_text":"65 bpm"},{"band_text":"normale 77–109 bpm","high":108.33,"key":"hr_evening","low":77.4,"name":"FC soir","normal_text":"77–109 bpm","scale_max":123.79,"scale_min":61.94,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"bpm","value":101.0,"value_text":"101 bpm"},{"band_text":"normale 5 594–12 389 pas","high":12389.11,"key":"steps","low":5593.02,"name":"Pas (hier)","normal_text":"5 594–12 389 pas","scale_max":32385.04,"scale_min":2194.98,"status":"above","status_text":"Au-dessus de ta normale","tone":"favorable","unit":"pas","value":28987.0,"value_text":"28 987 pas"},{"band_text":"normale 390–736 kcal","high":736.66,"key":"active_energy","low":389.25,"name":"Énergie active (hier)","normal_text":"390–736 kcal","scale_max":1588.05,"scale_min":215.55,"status":"above","status_text":"Au-dessus de ta normale","tone":"neutral","unit":"kcal","value":1414.3410000000013,"value_text":"1 415 kcal"},{"band_text":"normale 3–8/10","high":7.27,"key":"energy_pre","low":3.84,"name":"Énergie du matin","normal_text":"3–8/10","scale_max":8.98,"scale_min":2.12,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"/10","value":6.0,"value_text":"6/10"},{"band_text":"normale 1–6/10","high":5.87,"key":"fatigue_perceived","low":1.47,"name":"Fatigue perçue","normal_text":"1–6/10","scale_max":8.07,"scale_min":0.0,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"/10","value":4.0,"value_text":"4/10"},{"band_text":null,"high":null,"key":"spo2","low":null,"name":"SpO2","normal_text":null,"scale_max":null,"scale_min":null,"status":null,"status_text":"Pas encore de normale (6/14 jours)","tone":"neutral","unit":"%","value":97.2,"value_text":"97 %"},{"band_text":null,"high":null,"key":"wrist_temp","low":null,"name":"Température poignet","normal_text":null,"scale_max":null,"scale_min":null,"status":null,"status_text":"Pas encore de normale (6/14 jours)","tone":"neutral","unit":"°C","value":36.17,"value_text":"36,2 °C"},{"band_text":"cible 2 733 kcal","high":2733.0,"key":"calories","low":0.0,"name":"Calories (hier)","normal_text":"cible 2 733 kcal","reference":"target","scale_max":3416.25,"scale_min":0.0,"status":"above","status_text":"100 % de ta cible","tone":"favorable","unit":"kcal","value":2733.0,"value_text":"2 733 kcal"},{"band_text":"cible 180 g","high":180.0,"key":"proteines","low":0.0,"name":"Protéines (hier)","normal_text":"cible 180 g","reference":"target","scale_max":225.0,"scale_min":0.0,"status":"above","status_text":"100 % de ta cible","tone":"favorable","unit":"g","value":180.0,"value_text":"180 g"}]}},"recovery":{"data":{"holds":["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts","FC repos 68 bpm, sous ta normale (72–82 bpm) : +3,2 pts","Durée de sommeil 8 h 09, au-dessus de ta normale (5 h 22 – 7 h 43) : +2,2 pts"],"normal_text":"Ta normale : 65–91","score":86,"verdict":"go","verdict_label":"Prêt","weighs":["Charge d'entraînement : −2,8 pts","Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"],"yesterday":66.0,"yesterday_text":"Hier : 66"}},"schema":4}
"""#
    static let catalogue = #"""
{"active_program":{"id":"p1","name":"Programme fixture"},"filters":{"muscles":[{"key":"chest","label":"Pectoraux","family":null},{"key":"back","label":"Dos","family":null},{"key":"legs","label":"Jambes","family":null},{"key":"shoulders","label":"Épaules","family":null},{"key":"arms","label":"Bras","family":null}],"equipment":[{"key":"barbell","label":"Barre","family":null},{"key":"dumbbell","label":"Haltères","family":null},{"key":"cable","label":"Poulie","family":null}],"movements":[{"key":"push_h","label":"Poussée horizontale","family":"Poussée"},{"key":"pull_v","label":"Tirage vertical","family":"Tirage"}]},"exercises":[{"id":"c1","name":"Bench Press","aliases":["Développé couché"],"muscle_group":"chest","equipment":"barbell","movement":"push_h","subtitle":"Pectoraux · Barre · 4 × 6–8","profile":{"key":"strength","label":"Force"},"active_sessions":["Lundi — Force"]},{"id":"c2","name":"Incline Dumbbell Press","aliases":[],"muscle_group":"chest","equipment":"dumbbell","movement":"push_h","subtitle":"Pectoraux · Haltères · 3 × 8–10","profile":{"key":"hyper","label":"Hypertrophie"},"active_sessions":["Jeudi — Upper"]},{"id":"c3","name":"Pull-Up","aliases":[],"muscle_group":"back","equipment":"bodyweight","movement":"pull_v","subtitle":"Dos · Poids du corps · 4 × max","profile":{"key":"strength","label":"Force"},"active_sessions":["Mardi — Pull"]},{"id":"c4","name":"Seated Cable Row","aliases":[],"muscle_group":"back","equipment":"cable","movement":"pull_h","subtitle":"Dos · Poulie · 3 × 10–12","profile":null,"active_sessions":[]},{"id":"c5","name":"Back Squat","aliases":[],"muscle_group":"legs","equipment":"barbell","movement":"squat","subtitle":"Jambes · Barre · 5 × 5","profile":{"key":"strength","label":"Force"},"active_sessions":["Mercredi — Legs"]},{"id":"c6","name":"Romanian Deadlift","aliases":[],"muscle_group":"legs","equipment":"barbell","movement":"hinge","subtitle":"Ischios · Barre · 3 × 8","profile":{"key":"hyper","label":"Hypertrophie"},"active_sessions":["Mercredi — Legs"]},{"id":"c7","name":"Lateral Raise","aliases":[],"muscle_group":"shoulders","equipment":"dumbbell","movement":"raise","subtitle":"Épaules · Haltères · 4 × 12–15","profile":null,"active_sessions":[]},{"id":"c8","name":"EZ Bar Curl","aliases":[],"muscle_group":"arms","equipment":"barbell","movement":"curl","subtitle":"Biceps · Barre EZ · 3 × 10","profile":null,"active_sessions":["Mardi — Pull"]},{"id":"c9","name":"Triceps Pushdown","aliases":[],"muscle_group":"arms","equipment":"cable","movement":"extension","subtitle":"Triceps · Poulie · 3 × 12","profile":null,"active_sessions":[]}]}
"""#
}
