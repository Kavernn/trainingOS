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
    /// `dynamicType` : Lecteur seul (3 largeurs) à cette taille de texte, fichiers suffixés `-axl`.
    private func render(_ screens: [(String, () throws -> AnyView)], height: CGFloat = 874, settle: Int = 12,
                        dynamicType: DynamicTypeSize? = nil) async throws -> [String] {
        let dir = try galleryDir()
        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var overflow: [String] = []
        for theme in (dynamicType == nil ? AppThemeOption.allCases : [.lecteur, .altitude]) {
            AppTheme.shared.applyTheme(theme)
            for width in ([.lecteur, .altitude].contains(theme) ? [320.0, 375, 402] : [402.0]) {
                let size = CGSize(width: width, height: height)
                for (name, make) in screens {
                    let screen = try make().id(theme).transaction { $0.animation = nil; $0.disablesAnimations = true }
                    let host = UIHostingController(rootView: dynamicType.map { AnyView(screen.environment(\.dynamicTypeSize, $0)) }
                        ?? AnyView(screen))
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
                        overflow.append("\(theme.rawValue) \(name) \(Int(width))\(dynamicType == nil ? "" : " axl") : contenu \(Int(s.contentSize.width)) pt")
                    }
                    let ideal = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).width
                    if ideal > width + 0.5 { overflow.append("\(theme.rawValue) \(name) \(Int(width))\(dynamicType == nil ? "" : " axl") : page \(Int(ideal)) pt") }
                    let image = UIGraphicsImageRenderer(size: size).image { _ in
                        host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
                    }
                    window.isHidden = true
                    window.rootViewController = nil
                    try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(
                        "\(name)-\(theme.rawValue)-\(Int(width))\(dynamicType == nil ? "" : "-axl").png"))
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
    // MARK: L5 — Santé : Corrélations, Journal, Indicateur

    static let indicatorJSON = #"""
{"advice":{"data":{"empty_text":"Aucun conseil lié à cet indicateur aujourd'hui.","items":[]}},"chart":{"scale_max":71.46,"scale_min":23.81,"series":[{"date":"2026-12-01","high":67.49,"low":27.78,"mean":47.64,"status":"within","value":37.0},{"date":"2026-12-02","high":67.43,"low":29.26,"mean":48.34,"status":"within","value":35.56576642190344},{"date":"2026-12-03","high":67.26,"low":28.8,"mean":48.03,"status":"within","value":39.340723522482165},{"date":"2026-12-04","high":66.53,"low":28.15,"mean":47.34,"status":"within","value":46.205661792652705},{"date":"2026-12-05","high":66.5,"low":28.12,"mean":47.31,"status":"within","value":34.3982754047838},{"date":"2026-12-06","high":66.52,"low":28.27,"mean":47.4,"status":"within","value":63.0},{"date":"2026-12-07","high":63.14,"low":29.29,"mean":46.21,"status":"within","value":57.80092175951755}]},"date":"2026-12-07","days":7,"drivers":{"data":{"empty_text":"Aucune corrélation trouvée pour l'instant.","items":[{"class":"piste","domains":["sommeil","récupération"],"filter_domains":["sommeil","récupération"],"groups":{"diff":6.04,"diff_pct":13.0,"high":{"label":"6 h 30 et plus","mean":52.47,"n":96,"value_text":"52,5 ms"},"low":{"label":"moins de 6 h 30","mean":46.43,"n":69,"value_text":"46,4 ms"},"threshold":6.5,"threshold_source":"pair","unit":"ms"},"id":"sleep_hrv","indicators":["sleep_hours","hrv"],"lag":0,"magnitude":"faible","meta_text":"165 jours · corrélation faible","n":165,"outcome":{"key":"hrv","label":"HRV","unit":"ms"},"p":0.0105,"predictor":{"key":"sleep_hours","label":"Durée de sommeil","unit":"h"},"q":0.1316,"rho":0.199,"rho_first_half":0.147,"rho_second_half":0.269,"sentence":"Piste : quand tu dors moins de 6 h 30, ta HRV semble plus basse : 46,4 ms contre 52,5 ms. À confirmer.","stable":true}],"title":"Ce qui fait bouger ta HRV"}},"key":"hrv","name":"HRV","schema":1,"stats":[{"label":"Ta normale","value_text":"29–64 ms"},{"label":"Moyenne 7 j","value_text":"45 ms"},{"label":"Jours sous ta normale (7 j)","value_text":"0 sur 7"}],"today":{"band_text":"normale 29–64 ms","delta_text":null,"high":63.14,"key":"hrv","low":29.29,"name":"HRV","normal_text":"29–64 ms","scale_max":80.06,"scale_min":12.36,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"ms","value":57.80092175951755,"value_text":"58 ms"},"unit":"ms"}
"""#
    static let correlationsJSON = #"""
{"catalogue_size":27,"computed_at":"2026-12-07T22:42:01.320708+00:00","confirmed_count":0,"correlations":[{"class":"piste","domains":["récupération","entraînement"],"filter_domains":["récupération","entraînement"],"groups":{"diff":5137.09,"diff_pct":28.1,"high":{"label":"6/10 et plus","mean":23444.76,"n":69,"value_text":"23 445 lbs"},"low":{"label":"moins de 6/10","mean":18307.66,"n":44,"value_text":"18 308 lbs"},"threshold":6.0,"threshold_source":"median","unit":"lbs"},"id":"energy_morning_volume","indicators":["energy_morning","volume"],"lag":0,"magnitude":"faible","meta_text":"113 jours · corrélation faible","n":113,"outcome":{"key":"volume","label":"Volume de séance","unit":"lbs"},"p":0.0054,"predictor":{"key":"energy_morning","label":"Énergie du matin","unit":"/10"},"q":0.1316,"rho":0.26,"rho_first_half":0.276,"rho_second_half":0.122,"sentence":"Piste : quand ton énergie du matin est sous 6/10, ton volume de séance semble plus bas : 18 308 lbs contre 23 445 lbs. À confirmer.","stable":true},{"class":"piste","domains":["récupération","entraînement"],"filter_domains":["récupération","entraînement"],"groups":{"diff":-2950.06,"diff_pct":-12.9,"high":{"label":"80 bpm et plus","mean":19983.57,"n":66,"value_text":"19 984 lbs"},"low":{"label":"moins de 80 bpm","mean":22933.63,"n":50,"value_text":"22 934 lbs"},"threshold":80,"threshold_source":"median","unit":"lbs"},"id":"resting_hr_volume","indicators":["resting_hr","volume"],"lag":0,"magnitude":"faible","meta_text":"116 jours · corrélation faible","n":116,"outcome":{"key":"volume","label":"Volume de séance","unit":"lbs"},"p":0.0319,"predictor":{"key":"resting_hr","label":"FC repos","unit":"bpm"},"q":0.1543,"rho":-0.199,"rho_first_half":-0.394,"rho_second_half":0.023,"sentence":"Piste : quand ta FC repos est sous 80 bpm, ton volume de séance semble plus élevé : 22 934 lbs contre 19 984 lbs. À confirmer.","stable":false}],"date":"2026-12-07","evaluated_pairs":25,"filters":[{"count":3,"key":null,"label":"Toutes"},{"count":1,"key":"sommeil","label":"Sommeil"},{"count":3,"key":"récupération","label":"Récupération"},{"count":2,"key":"entraînement","label":"Entraînement"},{"count":0,"key":"nutrition","label":"Nutrition"}],"how_to_read":{"lines":["Confirmée : au moins 31 jours, un résultat stable sur les deux moitiés de la période et un écart assez grand pour compter.","Piste : un écart apparaît, mais tous les tests ne sont pas encore passés. Une piste ne sert jamais à un conseil.","Les barres comparent la moyenne du résultat dans les deux groupes de jours.","C'est un constat sur tes 180 derniers jours, pas une cause.","Les jours de nutrition estimés ne comptent pas."],"title":"Comment lire ces résultats"},"piste_count":3,"schema":3,"sections":[{"class":"confirmed","empty_text":"Aucune corrélation confirmée pour l'instant.","title":"Confirmées"},{"class":"piste","empty_text":"Aucune piste pour l'instant.","title":"Pistes à surveiller"}],"window_days":180}
"""#
    static let journalJSON = #"""
{"schema":1,"date":"2026-12-07",
"tiles":{"data":{"title":"30 derniers jours vs les 30 précédents","items":[
{"key":"sleep_hours","indicator_key":"sleep_hours","name":"Sommeil moyen","value_text":"6 h 37","delta_text":"−22 min","tone":"unfavorable","reason":null,"reason_text":null},
{"key":"hrv","indicator_key":"hrv","name":"HRV moyenne","value_text":null,"delta_text":null,"tone":"neutral","reason":"insufficient_data","reason_text":"Pas assez de mesures (10/14 jours)"}]}},
"days":{"data":{"items":[
{"date":"2026-12-06","date_text":"Dim. 6 déc.","summary_text":"8 h 06 · HRV 63 · FC 68 · 20 498 pas",
"badges":[{"key":"healthkit","text":"Apple Santé","tone":"neutral"},{"key":"nutrition_estimated","text":"Nutrition estimée","tone":"neutral"}],
"editable":true}]}},
"body":{"data":{"title":"Composition corporelle","items":[
{"key":"weight","name":"Poids","value_text":"175,9 lbs","date_text":"Mesuré le 10 nov.","delta_text":null,"reason":"insufficient_data","reason_text":"Pas assez de mesures sur 30 jours (1/2)"}]}},
"note":"Les jours incomplets de la dernière semaine se complètent seuls."}
"""#

    func testL5Sante() async throws {
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/insights/correlations": return (200, Data(Self.correlationsJSON.utf8))
            case "/api/health/journal": return (200, Data(Self.journalJSON.utf8))
            case "/api/health/indicator/hrv": return (200, Data(Self.indicatorJSON.utf8))
            default: return (503, Data("{}".utf8))
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        let overflow = try await render([
            ("l5-sante-correlations", { AnyView(HealthDashboardView(initialTab: 1)) }),
            ("l5-sante-journal", { AnyView(HealthDashboardView(initialTab: 2)) }),
            ("l5-sante-indicateur", { AnyView(NavigationStack { HealthIndicatorView(route: HealthIndicatorRoute(key: "hrv", name: "HRV")) }) }),
        ], height: 1600, settle: 25)
        print("PARTOUT-DEBORDEMENT L5 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: L6 — War Room

    func testL6WarRoom() async throws {
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        let hq = try WarRoomGalleryTests.hq()
        let moment = try WarRoomGalleryTests.moment()
        let overflow = try await render([
            ("l6-warroom-qg", {
                let vm = WarRoomViewModel()
                vm.hq = hq
                return AnyView(NavigationStack { WarRoomHQView(vm: vm) })
            }),
            ("l6-warroom-victoire", { AnyView(WarRoomMomentView(moment: moment, haptics: false) {}) }),
            ("l6-warroom-trophees", { AnyView(NavigationStack { WarRoomTrophiesView(hq: hq) }) }),
        ], height: 1800)
        print("PARTOUT-DEBORDEMENT L6 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: L7 — Manuel et ligne du temps

    func testL7Manuel() async throws {
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/manual": return (200, Data(ManualFixtures.manual.utf8))
            case "/api/manual/progress_upper": return (200, Data(ManualFixtures.detail.utf8))
            case "/api/life_events": return (200, Data(ManualFixtures.events.utf8))
            default: return (503, Data("{}".utf8))
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        var c = DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 41)
        c.timeZone = Calendar.mtl.timeZone
        DisplayClock.fixed = Calendar.mtl.date(from: c)
        defer { DisplayClock.fixed = nil }
        CacheInvalidation.lifeEventMutated.invalidate()
        let overflow = try await render([
            ("l7-manuel", { AnyView(NavigationStack { ManualView() }) }),
            ("l7-manuel-detail", { AnyView(NavigationStack { ManualDetailView(key: "progress_upper") }) }),
            ("l7-ligne-du-temps", { AnyView(NavigationStack { LifeTimelineView() }) }),
        ], height: 1800, settle: 20)
        print("PARTOUT-DEBORDEMENT L7 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: L8 — Plus, Paramètres, Nutrition

    func testL8Plus() async throws {
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        let overflow = try await render([
            ("l8-plus", { AnyView(MoreView()) }),
            ("l8-parametres", { AnyView(NavigationStack { SettingsView() }) }),
            ("l8-nutrition", { AnyView(NavigationStack { NutritionView() }) }),
        ], height: 1400, settle: 20)
        print("PARTOUT-DEBORDEMENT L8 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: L10 — États vides et chargement

    func testL10EtatsVides() async throws {
        let overflow = try await render([
            ("l10-etats", { AnyView(ZStack { Color.appBg.ignoresSafeArea()
                VStack(spacing: 16) {
                    EmptyStateView(icon: "moon.zzz.fill", title: "Comment tu te sens ce matin ?",
                                   subtitle: "30 secondes suffisent.", action: {}, actionLabel: "Logger ma récupération")
                        .glassCard()
                    EmptyStateView(icon: "books.vertical.fill", title: "Aucun exercice pour « Single-Arm Cross-Body »", compact: true)
                        .glassCard()
                    AppLoadingView()
                    Spacer()
                }.padding(16) }) }),
        ])
        print("PARTOUT-DEBORDEMENT L10 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: F1 — Cardio

    static let cardioJSON = """
    {"cardio_log":[
     {"date":"2026-12-14","type":"course","duration_min":42,"distance_km":7.8,"avg_pace":"5:23","avg_hr":152,"rpe":7,"pace_avg_seconds":323},
     {"date":"2026-12-10","type":"velo","duration_min":55,"distance_km":21.4,"avg_hr":138,"rpe":6},
     {"date":"2026-12-06","type":"course","duration_min":35,"distance_km":6.1,"avg_pace":"5:44","avg_hr":149,"rpe":6,"pace_avg_seconds":344},
     {"date":"2026-12-02","type":"marche","duration_min":60,"distance_km":5.2,"rpe":3}]}
    """
    static let hiitJSON = """
    {"hiit_log":[{"date":"2026-12-12","session_type":"Tabata","rounds":8,"work_time":20,"rest_time":10,"rpe":8.5,"notes":"Rameur"}]}
    """

    func testF1Cardio() async throws {
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/cardio_data": return (200, Data(Self.cardioJSON.utf8))
            case "/api/hiit_data": return (200, Data(Self.hiitJSON.utf8))
            case "/api/cardio/metrics": return (200, Data("{}".utf8))
            default: return (503, Data("{}".utf8))
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        let start = Date(timeIntervalSince1970: 1_765_800_000)
        let done = CompletedCardioSession(type: "course", startTime: start, endTime: start.addingTimeInterval(2520),
                                          durationSeconds: 2520, distanceKm: 7.82, paceAvgSeconds: 322,
                                          maxPaceSecondsPerKm: 290, gpsPoints: [])
        let overflow = try await render([
            ("f1-cardio", { AnyView(CardioView()) }),
            ("f1-cardio-resume", { AnyView(CardioSummaryView(session: done, onDismiss: {})) }),
        ], height: 1800, settle: 20)
        print("PARTOUT-DEBORDEMENT F1 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: F2 — Historique

    static let historiqueJSON = """
    {"has_more":true,"session_list":[
     {"date":"2026-12-14","session_type":"morning","rpe":8,"comment":"Bonne énergie, banc solide.","exos":[
       {"exercise":"Bench Press","weight":205,"reps":"5,5,4","sets":[{"weight":205,"reps":5},{"weight":205,"reps":5},{"weight":205,"reps":4}]},
       {"exercise":"Single-Arm Cross-Body Triceps Extension","weight":30,"reps":"15,12","sets":[{"weight":30,"reps":15},{"weight":30,"reps":12}]}]},
     {"date":"2026-12-12","session_type":"bonus","rpe":6.5,"comment":"","exos":[{"exercise":"Pull-Up","weight":0,"reps":"10,8"}]},
     {"date":"2026-12-10","session_type":"morning","rpe":7,"comment":"","exos":[{"exercise":"Back Squat","weight":275,"reps":"5,5,5"}]}],
     "hiit_list":[{"date":"2026-12-12","rpe":8.5}]}
    """

    func testF2Historique() async throws {
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/historique_data": return (200, Data(Self.historiqueJSON.utf8))
            case "/api/inventory": return (200, Data(#"{"Bench Press":{},"Pull-Up":{},"Back Squat":{}}"#.utf8))
            default: return (503, Data("{}".utf8))
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        let tabKey = "historique_selectedTab"
        let before = UserDefaults.standard.object(forKey: tabKey)
        defer { if let before { UserDefaults.standard.set(before, forKey: tabKey) } else { UserDefaults.standard.removeObject(forKey: tabKey) } }
        UserDefaults.standard.set(0, forKey: tabKey)
        let open = HistoriqueMuscu(date: "2026-12-14", sessionType: "morning", rpe: 8, comment: "Bonne énergie, banc solide.", exos: [
            HistoriqueExo(exercise: "Bench Press", weight: 205, reps: "5,5,4",
                          sets: [["weight": 205.0, "reps": 5], ["weight": 205.0, "reps": 5], ["weight": 205.0, "reps": 4]]),
            HistoriqueExo(exercise: "Single-Arm Cross-Body Triceps Extension", weight: 30, reps: "15,12", sets: nil)])
        let overflow = try await render([
            ("f2-historique", { AnyView(HistoriqueView()) }),
            ("f2-historique-seance", { AnyView(ZStack(alignment: .top) { Color.appBg.ignoresSafeArea()
                MuscuSessionCard(session: open, isExpanded: true, onToggle: {}, onDelete: {}, onEdit: {}).padding(16) }) }),
        ], height: 1400, settle: 20)
        print("PARTOUT-DEBORDEMENT F2 \(overflow)")
        XCTAssertEqual(overflow, [])
    }
    // MARK: F3–F9 — Timer, Récupération, Budget, Profil, XP, Notes, Accueil

    static let budgetJSON = """
    {"period_start":"2026-12-11","period_end":"2026-12-24","days_to_next_payday":7,"is_payday_today":false,
     "envelopes":[{"key":"epicerie","label":"Épicerie","limit_cents":40000,"spent_cents":31250,"remaining_cents":8750},
                  {"key":"sorties","label":"Sorties et restaurants du quartier","limit_cents":15000,"spent_cents":16200,"remaining_cents":-1200}],
     "debts":[{"key":"visa","label":"Visa","is_savings":false,"balance_cents":245000,"initial_cents":400000,"interest_rate":0.1999,"attack_order":1},
              {"key":"fonds_voyage","label":"Fonds voyage Japon","is_savings":true,"current_cents":180000,"target_cents":450000,"progress_pct":40.0,"deadline_date":"2027-06-01"}]}
    """

    /// Tableau de bord minimal : séances avec RPE, commentaire et exercices (Notes, XP).
    private func notesDashboard() throws -> DashboardData {
        try JSONDecoder().decode(DashboardData.self, from: Data("""
        {"today":"Push A","today_date":"2026-12-14","week":1,"schedule":{},"goals":{},"full_program":{},
         "nutrition_totals":{},"profile":{},"sessions":{
           "2026-12-14":{"rpe":8,"comment":"Banc solide, dernière série dure.","exos":["Bench Press","Incline DB Press","Cable Fly"],"session_count":1},
           "2026-12-12":{"rpe":6.5,"comment":"","exos":["Pull-Up","Seated Cable Row"],"session_count":1},
           "2026-12-10":{"rpe":7,"comment":"Genou un peu raide à l'échauffement.","exos":["Back Squat"],"session_count":1},
           "2026-12-08":{"rpe":7.5,"exos":["Overhead Press"],"session_count":1}}}
        """.utf8))
    }

    func testF3aOutils() async throws {
        UnitTestURLProtocol.handler = { request in
            request.url?.path == "/api/budget/status" ? (200, Data(Self.budgetJSON.utf8)) : (503, Data("{}".utf8))
        }
        defer { UnitTestURLProtocol.handler = nil }
        let overflow = try await render([
            ("f3-timer", { AnyView(NavigationStack { TimerView() }) }),
            ("f4-recuperation", { AnyView(LogRecoverySheet(onSaved: {})) }),
            ("f5-budget", { AnyView(NavigationStack { BudgetView() }) }),
        ], height: 1600, settle: 20)
        print("PARTOUT-DEBORDEMENT F3a \(overflow)")
        XCTAssertEqual(overflow, [])
    }

    func testF3bProfil() async throws {
        UnitTestURLProtocol.handler = { request in
            request.url?.path == "/api/hiit_data" ? (200, Data(Self.hiitJSON.utf8)) : (503, Data("{}".utf8))
        }
        defer { UnitTestURLProtocol.handler = nil }
        let api = APIService.shared
        let saved = api.dashboard
        defer { api.dashboard = saved; APILoadingState.shared.isLoading = false }
        let dash = try notesDashboard()
        // Remis avant chaque écran : le Profil recharge le tableau de bord (échec réseau → vidé).
        func fresh(_ make: @escaping () -> AnyView) -> () throws -> AnyView {
            { api.dashboard = dash; APILoadingState.shared.isLoading = false; return make() }
        }
        let overflow = try await render([
            ("f6-profil", fresh { AnyView(NavigationStack { ProfileView() }) }),
            ("f7-xp", fresh { AnyView(NavigationStack { XPView() }) }),
            ("f8-notes", fresh { AnyView(NotesView()) }),
        ], height: 1800, settle: 20)
        print("PARTOUT-DEBORDEMENT F3b \(overflow)")
        XCTAssertEqual(overflow, [])
    }

    func testF9Accueil() async throws {
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        let overflow = try await render([
            ("f9-accueil-objectif", { AnyView(OnboardingView(onComplete: {}, initialStep: 1)) }),
            ("f9-accueil-profil", { AnyView(OnboardingView(onComplete: {}, initialStep: 3)) }),
        ])
        print("PARTOUT-DEBORDEMENT F9 \(overflow)")
        XCTAssertEqual(overflow, [])
    }

    // MARK: Dynamic Type « Accessibilité L » (accessibility2) — Focus et Santé, Lecteur seul

    func testAXLFocusSante() async throws {
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/insights/correlations": return (200, Data(Self.correlationsJSON.utf8))
            case "/api/health/journal": return (200, Data(Self.journalJSON.utf8))
            case "/api/health/indicator/hrv": return (200, Data(Self.indicatorJSON.utf8))
            default: return ThemeGalleryNetwork.reply(request)
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        DisplayClock.fixed = ThemeGalleryNetwork.frozenNow
        defer { DisplayClock.fixed = nil }
        let data = try realSeance()
        var overflow: [String] = []
        try await withFocusFlag(true) {
            overflow = try await render([("axl-focus", {
                let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
                owner.seanceData = data
                owner.startSession()
                owner.currentPlanningLoader = { _, _ in ("stale", data) }
                return AnyView(NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) })
            })], height: 1400, dynamicType: .accessibility2)
        }
        overflow += try await render([
            ("axl-sante-aujourdhui", { AnyView(HealthDashboardView(initialTab: 0)) }),
            ("axl-sante-correlations", { AnyView(HealthDashboardView(initialTab: 1)) }),
            ("axl-sante-journal", { AnyView(HealthDashboardView(initialTab: 2)) }),
            ("axl-sante-indicateur", { AnyView(NavigationStack { HealthIndicatorView(route: HealthIndicatorRoute(key: "hrv", name: "HRV")) }) }),
        ], height: 2700, settle: 25, dynamicType: .accessibility2)
        print("PARTOUT-DEBORDEMENT AXL \(overflow)")
        XCTAssertEqual(overflow, [])
    }
}
