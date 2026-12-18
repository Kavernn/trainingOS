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
    private func render(_ screens: () throws -> [(String, AnyView)], dir: URL,
                        themes: [AppThemeOption] = AppThemeOption.allCases, size: CGSize? = nil,
                        settle: Int = 12) async throws -> [String] {
        let size = size ?? self.size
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
                for _ in 0..<settle {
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

    /// Séance réelle du 14 déc. 2026 (GET /api/seance_data, Push A, poids réduits aux exercices du jour), date
    /// remplacée par aujourd'hui : vue liste et mode Focus, horloge réelle, 10 thèmes (bug Lecteur sur iPhone).
    static let realSeanceJSON = #"""
{"already_logged":false,"evening_session_name":null,"exercise_ids":{"Bench Press":"78d5bcfc-2142-4dbd-a432-cf7921cf6c99","Cable Fly / Pec Dec":"908921e6-83fe-4baf-87f3-361a678c47db","Dumbbell Lateral Raise":"de2c9e87-0a00-4d54-bc23-a4805413bcd3","Incline Cable Fly":"3eb47bc0-8e10-49f0-a4b8-2914db648503","Incline DB Press":"3dd16c0e-5082-4950-a645-1db789171655","Overhead Triceps Extension":"79bd63ce-e625-4e18-a7cd-aee68cc6f3fe","Single-Arm Cross-Body Triceps Extension":"ffa14b9d-df21-4d4c-af00-60cfccb34a06","Triceps Pushdown":"fc506d23-f991-490a-8e46-37dc38461943","Weighted Crunch":"e0eeb2d6-092f-4b87-836a-fb24093ddcf8"},"exercise_meta":{},"exercise_order":{"Legs A":["Back Squat","Barbell Good Morning","Leg Press","Seated Leg Curl","Leg Extension","Standing Calf Raise","Hanging Leg Raise"],"Legs B":["Deadlift","Walking Lunges","Nordic Hamstring Curl","Single-Leg DB Calf Raise","Weighted Crunch","Farmer's Carry","Hip Thrust","Dumbbell Shrug"],"Libre 2":["Dumbbell Arnold Press"],"Pull A":["Machine Chest Supported Row","Neutral-Grip Lat Pulldown","Seated Cable Row","Machine Rear Delt Flys","Barbell Curl","Incline DB Curl","Face Pull","Hammer Curl"],"Pull B":["Pull-Up","Single-Arm Lat Pulldown","Single-Arm Cable Row","Rear Delt Cable Fly","Reverse curls","Bayesian Biceps Curl","Rope Hammer Curl","Straight-Arm Cable Pulldown","Deadhang"],"Push A":["Bench Press","Incline DB Press","Cable Fly / Pec Dec","Dumbbell Lateral Raise","Overhead Triceps Extension","Triceps Pushdown","Weighted Crunch","Single-Arm Cross-Body Triceps Extension","Incline Cable Fly"],"Push B":["Incline Smith Machine Press","Chest press","Overhead Press","Cable Fly / Pec Dec","Dips","Overhead Triceps Extension","Standing Machine Lateral Raises","Single-Arm Cable Triceps Pushdown"]},"exercise_suggestions":{"Bench Press":{"current_scheme":"3x5-8","current_weight":195,"exercise_name":"Bench Press","fatigue_warning":false,"load_profile":"compound_heavy","reason":"Dernière fois : 3×6 à 195 lbs — objectif : 3×7 minimum","suggested_scheme":"3x5-8","suggested_weight":195,"suggestion_type":"rep_progress"},"Cable Fly / Pec Dec":{"current_scheme":"2x10-15","current_weight":110,"exercise_name":"Cable Fly / Pec Dec","fatigue_warning":false,"load_profile":"isolation","reason":"Dernière fois : 2×13 à 110 lbs — objectif : 2×14 minimum","suggested_scheme":"2x10-15","suggested_weight":110,"suggestion_type":"rep_progress"},"Dumbbell Lateral Raise":{"current_scheme":"3x8-12","current_weight":50,"exercise_name":"Dumbbell Lateral Raise","fatigue_warning":false,"load_profile":"isolation","reason":"Dernière fois : 2×8 à 50 lbs — objectif : 2×9 minimum","suggested_scheme":"3x8-12","suggested_weight":50,"suggestion_type":"rep_progress"},"Incline Cable Fly":{"current_scheme":"2x12-15","current_weight":50,"exercise_name":"Incline Cable Fly","fatigue_warning":false,"load_profile":"isolation","reason":"Dernière fois : 2×15 à 50 lbs — rep max atteint — monte à 52.5 lbs, objectif 12","suggested_scheme":"2x12-15","suggested_weight":52.5,"suggestion_type":"increase_weight"},"Incline DB Press":{"current_scheme":"3x8-10","current_weight":140,"exercise_name":"Incline DB Press","fatigue_warning":false,"load_profile":"compound_hypertrophy","reason":"Dernière fois : 3×7 à 140 lbs — objectif : 3×8 minimum","suggested_scheme":"3x8-10","suggested_weight":140,"suggestion_type":"rep_progress"},"Overhead Triceps Extension":{"current_scheme":"3x10-15","current_weight":130,"exercise_name":"Overhead Triceps Extension","fatigue_warning":false,"load_profile":"isolation","reason":"Bloqué 5× — décharge -10%","suggested_scheme":"3x10-15","suggested_weight":117.5,"suggestion_type":"deload"},"Single-Arm Cross-Body Triceps Extension":{"current_scheme":"2x10-15","current_weight":60,"exercise_name":"Single-Arm Cross-Body Triceps Extension","fatigue_warning":false,"load_profile":"isolation","reason":"↓ 1RM estimé 86 lbs vs 108 lbs (meilleur des 4 dernières séances, 60 jours). Garde 60 lbs, récupère avant d'augmenter.","suggested_scheme":null,"suggested_weight":60.0,"suggestion_type":"regression"},"Triceps Pushdown":{"current_scheme":"2x10-15","current_weight":175,"exercise_name":"Triceps Pushdown","fatigue_warning":false,"load_profile":"isolation","reason":"Dernière fois : 2×10 à 175 lbs — objectif : 2×11 minimum","suggested_scheme":"2x10-15","suggested_weight":175,"suggestion_type":"rep_progress"}},"exercise_supersets":{"Push A":{"SS1":{"A":"Cable Fly / Pec Dec","B":"Dumbbell Lateral Raise","rest":null}}},"full_program":{"Legs A":{"Back Squat":"3x5-8","Barbell Good Morning":"3x5-8","Hanging Leg Raise":"2x10-15","Leg Extension":"2x12-15","Leg Press":"2x10-15","Seated Leg Curl":"3x10-15","Standing Calf Raise":"3x10-15"},"Legs B":{"Deadlift":"2x3-5","Dumbbell Shrug":"2x10-15","Farmer's Carry":"2x30-40m","Hip Thrust":"2x8-12","Nordic Hamstring Curl":"2x5-8","Single-Leg DB Calf Raise":"3x12-20","Walking Lunges":"2x10-12","Weighted Crunch":"3x10-15"},"Libre 2":{"Dumbbell Arnold Press":"3x8-12"},"Pull A":{"Barbell Curl":"3x6-10","Face Pull":"2x12-20","Hammer Curl":"2x10-15","Incline DB Curl":"3x10-15","Machine Chest Supported Row":"3x6-10","Machine Rear Delt Flys":"3x12-20","Neutral-Grip Lat Pulldown":"3x8-12","Seated Cable Row":"2x10-12"},"Pull B":{"Bayesian Biceps Curl":"3x10-15","Deadhang":"2x30-60s","Pull-Up":"3x5-8","Rear Delt Cable Fly":"2x12-20","Reverse curls":"3x10-15","Rope Hammer Curl":"2x10-15","Single-Arm Cable Row":"3x8-12","Single-Arm Lat Pulldown":"2x8-12","Straight-Arm Cable Pulldown":"2x12-15"},"Push A":{"Bench Press":"3x5-8","Cable Fly / Pec Dec":"2x10-15","Dumbbell Lateral Raise":"3x8-12","Incline Cable Fly":"2x12-15","Incline DB Press":"3x8-10","Overhead Triceps Extension":"3x10-15","Single-Arm Cross-Body Triceps Extension":"2x10-15","Triceps Pushdown":"2x10-15","Weighted Crunch":"2x10-15"},"Push B":{"Cable Fly / Pec Dec":"2x12-15","Chest press":"3x8-12","Dips":"2x8-12","Incline Smith Machine Press":"3x6-10","Overhead Press":"2x6-10","Overhead Triceps Extension":"2x10-15","Single-Arm Cable Triceps Pushdown":"2x12-15","Standing Machine Lateral Raises":"2x15-20"}},"inventory_hints":{},"inventory_muscle_groups":{"Bench Press":"Pectoraux","Cable Fly / Pec Dec":"Pectoraux","Dumbbell Lateral Raise":"Épaules","Incline Cable Fly":"Pectoraux","Incline DB Press":"Pectoraux","Overhead Triceps Extension":"Triceps","Single-Arm Cross-Body Triceps Extension":"Triceps","Triceps Pushdown":"Triceps","Weighted Crunch":"Core"},"inventory_rest":{"Bench Press":120,"Cable Fly / Pec Dec":120,"Dumbbell Lateral Raise":120,"Incline Cable Fly":90,"Incline DB Press":120,"Overhead Triceps Extension":120,"Single-Arm Cross-Body Triceps Extension":90,"Triceps Pushdown":120,"Weighted Crunch":120},"inventory_schemes":{"Bench Press":"3x5-8","Cable Fly / Pec Dec":"2x10-15","Dumbbell Lateral Raise":"3x8-12","Incline Cable Fly":"2x10-15","Incline DB Press":"3x8-10","Overhead Triceps Extension":"3x10-15","Single-Arm Cross-Body Triceps Extension":"2x10-15","Triceps Pushdown":"2x10-15","Weighted Crunch":"3x8-12"},"inventory_tracking":{"Bench Press":"reps","Cable Fly / Pec Dec":"reps","Dumbbell Lateral Raise":"reps","Incline Cable Fly":"reps","Incline DB Press":"reps","Overhead Triceps Extension":"reps","Single-Arm Cross-Body Triceps Extension":"reps","Triceps Pushdown":"reps","Weighted Crunch":"reps"},"inventory_types":{"Bench Press":"barbell","Cable Fly / Pec Dec":"cable_double","Dumbbell Lateral Raise":"dumbbell","Incline Cable Fly":"cable_double","Incline DB Press":"dumbbell","Overhead Triceps Extension":"cable","Single-Arm Cross-Body Triceps Extension":"cable","Triceps Pushdown":"cable","Weighted Crunch":"cable"},"inventory_unilateral":{"Bench Press":false,"Cable Fly / Pec Dec":false,"Dumbbell Lateral Raise":false,"Incline Cable Fly":false,"Incline DB Press":false,"Overhead Triceps Extension":false,"Single-Arm Cross-Body Triceps Extension":true,"Triceps Pushdown":false,"Weighted Crunch":false},"logged_today_names":[],"mesocycle":{"is_deload_today":false,"note":"Adapter le système nerveux.","phase":"intensification","phase_label":"S3-S4","rpe_target":"8","week":3},"prescriptions_by_session":{"Legs A":{"Back Squat":{"note":null,"rep_max":8,"rep_min":5,"sets":3},"Barbell Good Morning":{"note":null,"rep_max":8,"rep_min":5,"sets":3},"Hanging Leg Raise":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Leg Extension":{"note":null,"rep_max":15,"rep_min":12,"sets":2},"Leg Press":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Seated Leg Curl":{"note":null,"rep_max":15,"rep_min":10,"sets":3},"Standing Calf Raise":{"note":null,"rep_max":15,"rep_min":10,"sets":3}},"Legs B":{"Deadlift":{"note":null,"rep_max":5,"rep_min":3,"sets":2},"Dumbbell Shrug":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Farmer's Carry":{"note":null,"rep_max":40,"rep_min":30,"sets":2},"Hip Thrust":{"note":null,"rep_max":12,"rep_min":8,"sets":2},"Nordic Hamstring Curl":{"note":null,"rep_max":8,"rep_min":5,"sets":2},"Single-Leg DB Calf Raise":{"note":null,"rep_max":20,"rep_min":12,"sets":3},"Walking Lunges":{"note":null,"rep_max":12,"rep_min":10,"sets":2},"Weighted Crunch":{"note":null,"rep_max":15,"rep_min":10,"sets":3}},"Libre 2":{"Dumbbell Arnold Press":{"note":null,"rep_max":12,"rep_min":8,"sets":3}},"Pull A":{"Barbell Curl":{"note":null,"rep_max":10,"rep_min":6,"sets":3},"Face Pull":{"note":null,"rep_max":20,"rep_min":12,"sets":2},"Hammer Curl":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Incline DB Curl":{"note":null,"rep_max":15,"rep_min":10,"sets":3},"Machine Chest Supported Row":{"note":null,"rep_max":10,"rep_min":6,"sets":3},"Machine Rear Delt Flys":{"note":null,"rep_max":20,"rep_min":12,"sets":3},"Neutral-Grip Lat Pulldown":{"note":null,"rep_max":12,"rep_min":8,"sets":3},"Seated Cable Row":{"note":null,"rep_max":12,"rep_min":10,"sets":2}},"Pull B":{"Bayesian Biceps Curl":{"note":null,"rep_max":15,"rep_min":10,"sets":3},"Deadhang":{"note":null,"rep_max":60,"rep_min":30,"sets":2},"Pull-Up":{"note":null,"rep_max":8,"rep_min":5,"sets":3},"Rear Delt Cable Fly":{"note":null,"rep_max":20,"rep_min":12,"sets":2},"Reverse curls":{"note":null,"rep_max":15,"rep_min":10,"sets":3},"Rope Hammer Curl":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Single-Arm Cable Row":{"note":null,"rep_max":12,"rep_min":8,"sets":3},"Single-Arm Lat Pulldown":{"note":null,"rep_max":12,"rep_min":8,"sets":2},"Straight-Arm Cable Pulldown":{"note":null,"rep_max":15,"rep_min":12,"sets":2}},"Push A":{"Bench Press":{"note":null,"rep_max":8,"rep_min":5,"sets":3},"Cable Fly / Pec Dec":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Dumbbell Lateral Raise":{"note":null,"rep_max":12,"rep_min":8,"sets":3},"Incline Cable Fly":{"note":null,"rep_max":15,"rep_min":12,"sets":2},"Incline DB Press":{"note":null,"rep_max":10,"rep_min":8,"sets":3},"Overhead Triceps Extension":{"note":null,"rep_max":15,"rep_min":10,"sets":3},"Single-Arm Cross-Body Triceps Extension":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Triceps Pushdown":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Weighted Crunch":{"note":null,"rep_max":15,"rep_min":10,"sets":2}},"Push B":{"Cable Fly / Pec Dec":{"note":null,"rep_max":15,"rep_min":12,"sets":2},"Chest press":{"note":null,"rep_max":12,"rep_min":8,"sets":3},"Dips":{"note":null,"rep_max":12,"rep_min":8,"sets":2},"Incline Smith Machine Press":{"note":null,"rep_max":10,"rep_min":6,"sets":3},"Overhead Press":{"note":null,"rep_max":10,"rep_min":6,"sets":2},"Overhead Triceps Extension":{"note":null,"rep_max":15,"rep_min":10,"sets":2},"Single-Arm Cable Triceps Pushdown":{"note":null,"rep_max":15,"rep_min":12,"sets":2},"Standing Machine Lateral Raises":{"note":null,"rep_max":20,"rep_min":15,"sets":2}}},"pushed_to_bonus":[],"pushed_to_evening":[],"schedule":{"Jeu":"Push B","Lun":"Push A","Mar":"Pull A","Mer":"Legs A","Sam":"Legs B","Ven":"Pull B"},"session_type":"morning","suggestions":[{"display":"192.5 lbs (référence)","exercise":"Bench Press"},{"display":"70.0 par haltere","exercise":"Incline DB Press"},{"display":"56.2 par haltere","exercise":"Cable Fly / Pec Dec"},{"display":"27.5 par haltere","exercise":"Dumbbell Lateral Raise"},{"display":"127.5 lbs (référence)","exercise":"Overhead Triceps Extension"},{"display":"172.5 lbs (référence)","exercise":"Triceps Pushdown"},{"display":"151.7 lbs total","exercise":"Weighted Crunch"},{"display":"65.0 lbs total","exercise":"Single-Arm Cross-Body Triceps Extension"},{"display":"27.5 par haltere","exercise":"Incline Cable Fly"}],"today":"Push A","today_date":"2026-12-14","today_session_type":"moderate","week":41,"weights":{"Bench Press":{"current_weight":192.5,"history":[{"1rm":240.5,"date":"2026-12-08","exercise_volume":3900.0,"reps":"7,7,6","sets":[{"reps":"7","rir":1,"rpe":9,"set_volume":1365.0,"total_weight":195.0,"weight":195},{"reps":"7","rir":0,"rpe":10,"set_volume":1365.0,"total_weight":195.0,"weight":195},{"reps":"6","rir":0,"rpe":10,"set_volume":1170.0,"total_weight":195.0,"weight":195}],"weight":195.0},{"1rm":240.5,"date":"2026-12-01","exercise_volume":3705.0,"reps":"7,6,6","sets":[{"reps":"7","rir":2,"rpe":8,"set_volume":1365.0,"total_weight":195.0,"weight":195},{"reps":"6","rir":1,"rpe":9,"set_volume":1170.0,"total_weight":195.0,"weight":195},{"reps":"6","rir":2,"rpe":8,"set_volume":1170.0,"total_weight":195.0,"weight":195}],"weight":195.0},{"1rm":234.0,"date":"2026-11-23","exercise_volume":3510.0,"reps":"6,6,6","sets":[{"reps":"6","set_volume":1170.0,"total_weight":195.0,"weight":195},{"reps":"6","set_volume":1170.0,"total_weight":195.0,"weight":195},{"reps":"6","set_volume":1170.0,"total_weight":195.0,"weight":195}],"weight":195.0}],"last_reps":"7,7,6","by_equipment":{"barbell":{"current_weight":192.5,"last_reps":"7,7,6","history":[{"1rm":240.5,"date":"2026-12-08","exercise_volume":3900.0,"reps":"7,7,6","sets":[{"reps":"7","rir":1,"rpe":9,"set_volume":1365.0,"total_weight":195.0,"weight":195},{"reps":"7","rir":0,"rpe":10,"set_volume":1365.0,"total_weight":195.0,"weight":195},{"reps":"6","rir":0,"rpe":10,"set_volume":1170.0,"total_weight":195.0,"weight":195}],"weight":195.0},{"1rm":240.5,"date":"2026-12-01","exercise_volume":3705.0,"reps":"7,6,6","sets":[{"reps":"7","rir":2,"rpe":8,"set_volume":1365.0,"total_weight":195.0,"weight":195},{"reps":"6","rir":1,"rpe":9,"set_volume":1170.0,"total_weight":195.0,"weight":195},{"reps":"6","rir":2,"rpe":8,"set_volume":1170.0,"total_weight":195.0,"weight":195}],"weight":195.0},{"1rm":234.0,"date":"2026-11-23","exercise_volume":3510.0,"reps":"6,6,6","sets":[{"reps":"6","set_volume":1170.0,"total_weight":195.0,"weight":195},{"reps":"6","set_volume":1170.0,"total_weight":195.0,"weight":195},{"reps":"6","set_volume":1170.0,"total_weight":195.0,"weight":195}],"weight":195.0}]}}},"Cable Fly / Pec Dec":{"current_weight":110.0,"history":[{"1rm":165.0,"date":"2026-12-11","exercise_volume":2860.0,"reps":"13,13","sets":[{"reps":"13","rir":4,"rpe":6,"set_volume":1430.0,"total_weight":110.0,"weight":110},{"reps":"13","rir":2,"rpe":8,"set_volume":1430.0,"total_weight":110.0,"weight":110}],"weight":110.0},{"1rm":158.4,"date":"2026-12-04","exercise_volume":3960.0,"reps":"12,12,12","sets":[{"reps":"12","rir":3,"rpe":7,"set_volume":1320.0,"total_weight":110.0,"weight":110},{"reps":"12","rir":0,"rpe":10,"set_volume":1320.0,"total_weight":110.0,"weight":110},{"reps":"12","rir":0,"rpe":10,"set_volume":1320.0,"total_weight":110.0,"weight":110}],"weight":110.0},{"1rm":171.8,"date":"2026-12-01","exercise_volume":3150.0,"reps":"15,15","sets":[{"reps":"15","rir":4,"rpe":6,"set_volume":1575.0,"total_weight":105.0,"weight":105},{"reps":"15","rir":1,"rpe":9,"set_volume":1575.0,"total_weight":105.0,"weight":105}],"weight":105.0}],"last_reps":"13,13","by_equipment":{"cable_double":{"current_weight":110.0,"last_reps":"13,13","history":[{"1rm":165.0,"date":"2026-12-11","exercise_volume":2860.0,"reps":"13,13","sets":[{"reps":"13","rir":4,"rpe":6,"set_volume":1430.0,"total_weight":110.0,"weight":110},{"reps":"13","rir":2,"rpe":8,"set_volume":1430.0,"total_weight":110.0,"weight":110}],"weight":110.0},{"1rm":158.4,"date":"2026-12-04","exercise_volume":3960.0,"reps":"12,12,12","sets":[{"reps":"12","rir":3,"rpe":7,"set_volume":1320.0,"total_weight":110.0,"weight":110},{"reps":"12","rir":0,"rpe":10,"set_volume":1320.0,"total_weight":110.0,"weight":110},{"reps":"12","rir":0,"rpe":10,"set_volume":1320.0,"total_weight":110.0,"weight":110}],"weight":110.0},{"1rm":171.8,"date":"2026-12-01","exercise_volume":3150.0,"reps":"15,15","sets":[{"reps":"15","rir":4,"rpe":6,"set_volume":1575.0,"total_weight":105.0,"weight":105},{"reps":"15","rir":1,"rpe":9,"set_volume":1575.0,"total_weight":105.0,"weight":105}],"weight":105.0}]}}},"Dumbbell Lateral Raise":{"current_weight":50.0,"history":[{"1rm":63.3,"date":"2026-12-08","exercise_volume":800.0,"reps":"8,8","sets":[{"reps":"8","rir":0,"rpe":10,"set_volume":400.0,"total_weight":50.0,"weight":50},{"reps":"8","rir":0,"rpe":10,"set_volume":400.0,"total_weight":50.0,"weight":50}],"weight":50.0},{"1rm":57.0,"date":"2026-12-01","exercise_volume":1080.0,"reps":"8,8,8","sets":[{"reps":"8","rir":4,"rpe":6,"set_volume":360.0,"total_weight":45.0,"weight":45},{"reps":"8","rir":4,"rpe":6,"set_volume":360.0,"total_weight":45.0,"weight":45},{"reps":"8","rir":2,"rpe":8,"set_volume":360.0,"total_weight":45.0,"weight":45}],"weight":45.0},{"1rm":53.3,"date":"2026-11-12","exercise_volume":720.0,"reps":"10,8","sets":[{"reps":"10","rir":3,"rpe":7,"set_volume":400.0,"total_weight":40.0,"weight":40},{"reps":"8","rir":3,"rpe":7,"set_volume":320.0,"total_weight":40.0,"weight":40}],"weight":40.0}],"last_reps":"8,8","by_equipment":{"dumbbell":{"current_weight":50.0,"last_reps":"8,8","history":[{"1rm":63.3,"date":"2026-12-08","exercise_volume":800.0,"reps":"8,8","sets":[{"reps":"8","rir":0,"rpe":10,"set_volume":400.0,"total_weight":50.0,"weight":50},{"reps":"8","rir":0,"rpe":10,"set_volume":400.0,"total_weight":50.0,"weight":50}],"weight":50.0},{"1rm":57.0,"date":"2026-12-01","exercise_volume":1080.0,"reps":"8,8,8","sets":[{"reps":"8","rir":4,"rpe":6,"set_volume":360.0,"total_weight":45.0,"weight":45},{"reps":"8","rir":4,"rpe":6,"set_volume":360.0,"total_weight":45.0,"weight":45},{"reps":"8","rir":2,"rpe":8,"set_volume":360.0,"total_weight":45.0,"weight":45}],"weight":45.0},{"1rm":53.3,"date":"2026-11-12","exercise_volume":720.0,"reps":"10,8","sets":[{"reps":"10","rir":3,"rpe":7,"set_volume":400.0,"total_weight":40.0,"weight":40},{"reps":"8","rir":3,"rpe":7,"set_volume":320.0,"total_weight":40.0,"weight":40}],"weight":40.0}]}}},"Incline Cable Fly":{"current_weight":52.5,"history":[{"1rm":81.8,"date":"2026-11-23","exercise_volume":2250.0,"reps":"15,15,15","sets":[{"reps":"15","rir":2,"rpe":8,"set_volume":750.0,"total_weight":50.0,"weight":50},{"reps":"15","rir":0,"rpe":10,"set_volume":750.0,"total_weight":50.0,"weight":50},{"reps":"15","rir":0,"rpe":10,"set_volume":750.0,"total_weight":50.0,"weight":50}],"weight":50.0},{"1rm":81.8,"date":"2026-11-16","exercise_volume":1850.0,"reps":"15,13,9","sets":[{"reps":"15","rir":3,"rpe":7,"set_volume":750.0,"total_weight":50.0,"weight":50},{"reps":"13","rir":3,"rpe":7,"set_volume":650.0,"total_weight":50.0,"weight":50},{"reps":"9","rir":3,"rpe":7,"set_volume":450.0,"total_weight":50.0,"weight":50}],"weight":50.0},{"1rm":62.3,"date":"2026-11-06","exercise_volume":1260.0,"reps":"11,9,8","sets":[{"reps":"11","rir":3,"rpe":7,"set_volume":495.0,"total_weight":45.0,"weight":45},{"reps":"9","rir":3,"rpe":7,"set_volume":405.0,"total_weight":45.0,"weight":45},{"reps":"8","rir":3,"rpe":7,"set_volume":360.0,"total_weight":45.0,"weight":45}],"weight":45.0}],"last_reps":"15,15,15","by_equipment":{"cable_double":{"current_weight":52.5,"last_reps":"15,15,15","history":[{"1rm":81.8,"date":"2026-11-23","exercise_volume":2250.0,"reps":"15,15,15","sets":[{"reps":"15","rir":2,"rpe":8,"set_volume":750.0,"total_weight":50.0,"weight":50},{"reps":"15","rir":0,"rpe":10,"set_volume":750.0,"total_weight":50.0,"weight":50},{"reps":"15","rir":0,"rpe":10,"set_volume":750.0,"total_weight":50.0,"weight":50}],"weight":50.0},{"1rm":81.8,"date":"2026-11-16","exercise_volume":1850.0,"reps":"15,13,9","sets":[{"reps":"15","rir":3,"rpe":7,"set_volume":750.0,"total_weight":50.0,"weight":50},{"reps":"13","rir":3,"rpe":7,"set_volume":650.0,"total_weight":50.0,"weight":50},{"reps":"9","rir":3,"rpe":7,"set_volume":450.0,"total_weight":50.0,"weight":50}],"weight":50.0},{"1rm":62.3,"date":"2026-11-06","exercise_volume":1260.0,"reps":"11,9,8","sets":[{"reps":"11","rir":3,"rpe":7,"set_volume":495.0,"total_weight":45.0,"weight":45},{"reps":"9","rir":3,"rpe":7,"set_volume":405.0,"total_weight":45.0,"weight":45},{"reps":"8","rir":3,"rpe":7,"set_volume":360.0,"total_weight":45.0,"weight":45}],"weight":45.0}]}}},"Incline DB Press":{"current_weight":140.0,"history":[{"1rm":177.3,"date":"2026-12-08","exercise_volume":2940.0,"reps":"8,7,6","sets":[{"reps":"8","rir":2,"rpe":8,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"7","rir":0,"rpe":10,"set_volume":980.0,"total_weight":140.0,"weight":140},{"reps":"6","rir":0,"rpe":10,"set_volume":840.0,"total_weight":140.0,"weight":140}],"weight":140.0},{"1rm":177.3,"date":"2026-12-01","exercise_volume":3080.0,"reps":"8,8,6","sets":[{"reps":"8","rir":2,"rpe":8,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"8","rir":1,"rpe":9,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"6","rir":0,"rpe":10,"set_volume":840.0,"total_weight":140.0,"weight":140}],"weight":140.0},{"1rm":177.3,"date":"2026-11-23","exercise_volume":2800.0,"reps":"8,7,5","sets":[{"reps":"8","rir":3,"rpe":7,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"7","rir":0,"rpe":10,"set_volume":980.0,"total_weight":140.0,"weight":140},{"reps":"5","rir":0,"rpe":10,"set_volume":700.0,"total_weight":140.0,"weight":140}],"weight":140.0}],"last_reps":"8,7,6","by_equipment":{"dumbbell":{"current_weight":140.0,"last_reps":"8,7,6","history":[{"1rm":177.3,"date":"2026-12-08","exercise_volume":2940.0,"reps":"8,7,6","sets":[{"reps":"8","rir":2,"rpe":8,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"7","rir":0,"rpe":10,"set_volume":980.0,"total_weight":140.0,"weight":140},{"reps":"6","rir":0,"rpe":10,"set_volume":840.0,"total_weight":140.0,"weight":140}],"weight":140.0},{"1rm":177.3,"date":"2026-12-01","exercise_volume":3080.0,"reps":"8,8,6","sets":[{"reps":"8","rir":2,"rpe":8,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"8","rir":1,"rpe":9,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"6","rir":0,"rpe":10,"set_volume":840.0,"total_weight":140.0,"weight":140}],"weight":140.0},{"1rm":177.3,"date":"2026-11-23","exercise_volume":2800.0,"reps":"8,7,5","sets":[{"reps":"8","rir":3,"rpe":7,"set_volume":1120.0,"total_weight":140.0,"weight":140},{"reps":"7","rir":0,"rpe":10,"set_volume":980.0,"total_weight":140.0,"weight":140},{"reps":"5","rir":0,"rpe":10,"set_volume":700.0,"total_weight":140.0,"weight":140}],"weight":140.0}]}}},"Overhead Triceps Extension":{"current_weight":127.5,"history":[{"1rm":212.7,"date":"2026-12-11","exercise_volume":3900.0,"reps":"15,15","sets":[{"reps":"15","rir":2,"rpe":8,"set_volume":1950.0,"total_weight":130.0,"weight":130},{"reps":"15","rir":0,"rpe":10,"set_volume":1950.0,"total_weight":130.0,"weight":130}],"weight":130.0},{"1rm":203.5,"date":"2026-12-08","exercise_volume":3510.0,"reps":"14,13","sets":[{"reps":"14","rir":1,"rpe":9,"set_volume":1820.0,"total_weight":130.0,"weight":130},{"reps":"13","set_volume":1690.0,"total_weight":130.0,"weight":130}],"weight":130.0},{"1rm":195.0,"date":"2026-12-04","exercise_volume":5070.0,"reps":"13,13,13","sets":[{"reps":"13","rir":4,"rpe":6,"set_volume":1690.0,"total_weight":130.0,"weight":130},{"reps":"13","rir":1,"rpe":9,"set_volume":1690.0,"total_weight":130.0,"weight":130},{"reps":"13","rir":0,"rpe":10,"set_volume":1690.0,"total_weight":130.0,"weight":130}],"weight":130.0}],"last_reps":"15,15","by_equipment":{"cable":{"current_weight":127.5,"last_reps":"15,15","history":[{"1rm":212.7,"date":"2026-12-11","exercise_volume":3900.0,"reps":"15,15","sets":[{"reps":"15","rir":2,"rpe":8,"set_volume":1950.0,"total_weight":130.0,"weight":130},{"reps":"15","rir":0,"rpe":10,"set_volume":1950.0,"total_weight":130.0,"weight":130}],"weight":130.0},{"1rm":203.5,"date":"2026-12-08","exercise_volume":3510.0,"reps":"14,13","sets":[{"reps":"14","rir":1,"rpe":9,"set_volume":1820.0,"total_weight":130.0,"weight":130},{"reps":"13","set_volume":1690.0,"total_weight":130.0,"weight":130}],"weight":130.0},{"1rm":195.0,"date":"2026-12-04","exercise_volume":5070.0,"reps":"13,13,13","sets":[{"reps":"13","rir":4,"rpe":6,"set_volume":1690.0,"total_weight":130.0,"weight":130},{"reps":"13","rir":1,"rpe":9,"set_volume":1690.0,"total_weight":130.0,"weight":130},{"reps":"13","rir":0,"rpe":10,"set_volume":1690.0,"total_weight":130.0,"weight":130}],"weight":130.0}]}}},"Single-Arm Cross-Body Triceps Extension":{"current_weight":60.0,"history":[{"1rm":86.4,"date":"2026-12-08","exercise_volume":1440.0,"reps":"12,12","sets":[{"reps":"12","rir":1,"rpe":9,"set_volume":720.0,"total_weight":60.0,"weight":60},{"reps":"12","rir":1,"rpe":9,"set_volume":720.0,"total_weight":60.0,"weight":60}],"weight":60.0},{"1rm":124.6,"date":"2026-12-01","exercise_volume":1310.0,"reps":"6,11","sets":[{"reps":"6","rir":0,"rpe":10,"set_volume":540.0,"total_weight":90.0,"weight":90},{"reps":"11","rir":2,"rpe":8,"set_volume":770.0,"total_weight":70.0,"weight":70}],"weight":90.0}],"last_reps":"12,12","by_equipment":{"cable":{"current_weight":60.0,"last_reps":"12,12","history":[{"1rm":86.4,"date":"2026-12-08","exercise_volume":1440.0,"reps":"12,12","sets":[{"reps":"12","rir":1,"rpe":9,"set_volume":720.0,"total_weight":60.0,"weight":60},{"reps":"12","rir":1,"rpe":9,"set_volume":720.0,"total_weight":60.0,"weight":60}],"weight":60.0},{"1rm":124.6,"date":"2026-12-01","exercise_volume":1310.0,"reps":"6,11","sets":[{"reps":"6","rir":0,"rpe":10,"set_volume":540.0,"total_weight":90.0,"weight":90},{"reps":"11","rir":2,"rpe":8,"set_volume":770.0,"total_weight":70.0,"weight":70}],"weight":90.0}]}}},"Triceps Pushdown":{"current_weight":172.5,"history":[{"1rm":242.3,"date":"2026-12-08","exercise_volume":3675.0,"reps":"11,10","sets":[{"reps":"11","rir":2,"rpe":8,"set_volume":1925.0,"total_weight":175.0,"weight":175},{"reps":"10","rir":0,"rpe":10,"set_volume":1750.0,"total_weight":175.0,"weight":175}],"weight":175.0},{"1rm":233.3,"date":"2026-12-01","exercise_volume":5075.0,"reps":"10,10,9","sets":[{"reps":"10","rir":4,"rpe":6,"set_volume":1750.0,"total_weight":175.0,"weight":175},{"reps":"10","rir":2,"rpe":8,"set_volume":1750.0,"total_weight":175.0,"weight":175},{"reps":"9","rir":0,"rpe":10,"set_volume":1575.0,"total_weight":175.0,"weight":175}],"weight":175.0},{"1rm":221.7,"date":"2026-11-23","exercise_volume":4025.0,"reps":"8,7,8","sets":[{"reps":"8","rir":2,"rpe":8,"set_volume":1400.0,"total_weight":175.0,"weight":175},{"reps":"7","rir":0,"rpe":10,"set_volume":1225.0,"total_weight":175.0,"weight":175},{"reps":"8","rir":0,"rpe":10,"set_volume":1400.0,"total_weight":175.0,"weight":175}],"weight":175.0}],"last_reps":"11,10","by_equipment":{"cable":{"current_weight":172.5,"last_reps":"11,10","history":[{"1rm":242.3,"date":"2026-12-08","exercise_volume":3675.0,"reps":"11,10","sets":[{"reps":"11","rir":2,"rpe":8,"set_volume":1925.0,"total_weight":175.0,"weight":175},{"reps":"10","rir":0,"rpe":10,"set_volume":1750.0,"total_weight":175.0,"weight":175}],"weight":175.0},{"1rm":233.3,"date":"2026-12-01","exercise_volume":5075.0,"reps":"10,10,9","sets":[{"reps":"10","rir":4,"rpe":6,"set_volume":1750.0,"total_weight":175.0,"weight":175},{"reps":"10","rir":2,"rpe":8,"set_volume":1750.0,"total_weight":175.0,"weight":175},{"reps":"9","rir":0,"rpe":10,"set_volume":1575.0,"total_weight":175.0,"weight":175}],"weight":175.0},{"1rm":221.7,"date":"2026-11-23","exercise_volume":4025.0,"reps":"8,7,8","sets":[{"reps":"8","rir":2,"rpe":8,"set_volume":1400.0,"total_weight":175.0,"weight":175},{"reps":"7","rir":0,"rpe":10,"set_volume":1225.0,"total_weight":175.0,"weight":175},{"reps":"8","rir":0,"rpe":10,"set_volume":1400.0,"total_weight":175.0,"weight":175}],"weight":175.0}]}}},"Weighted Crunch":{"current_weight":146.66666666666666,"history":[{"1rm":195.6,"date":"2026-04-22","exercise_volume":4400.0,"reps":"10,10,10","weight":146.66666666666666},{"1rm":124.7,"date":"2026-04-15","exercise_volume":2431.0,"reps":"8,10,8","weight":93.5},{"1rm":118.4,"date":"2026-04-08","exercise_volume":2487.33,"reps":"10,10,8","weight":88.83333333333333}],"last_reps":"10,10,10","by_equipment":{"cable":{"current_weight":146.66666666666666,"last_reps":"10,10,10","history":[{"1rm":195.6,"date":"2026-04-22","exercise_volume":4400.0,"reps":"10,10,10","weight":146.66666666666666},{"1rm":124.7,"date":"2026-04-15","exercise_volume":2431.0,"reps":"8,10,8","weight":93.5},{"1rm":118.4,"date":"2026-04-08","exercise_volume":2487.33,"reps":"10,10,8","weight":88.83333333333333}]}}}}}
"""#

    func testNoHorizontalOverflowWithRealSeanceListAndFocus() async throws {
        let dir = try galleryDir()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.realSeanceJSON.utf8)) as? [String: Any])
        json["today_date"] = DateFormatter.isoDate.string(from: Date())
        let data = try APIService.decoder.decode(SeanceData.self, from: JSONSerialization.data(withJSONObject: json))
        UnitTestURLProtocol.handler = { _ in (503, Data("{}".utf8)) }
        defer { UnitTestURLProtocol.handler = nil }
        let flagBefore = UserDefaults.standard.object(forKey: FocusModePreference.key)
        defer {
            if let flagBefore { UserDefaults.standard.set(flagBefore, forKey: FocusModePreference.key) }
            else { UserDefaults.standard.removeObject(forKey: FocusModePreference.key) }
        }
        var overflow: [String] = []
        for (focus, name) in [(false, "22-seance-reelle-liste"), (true, "23-seance-reelle-focus")] {
            UserDefaults.standard.set(focus, forKey: FocusModePreference.key)
            overflow += try await render({
                let owner = SeanceViewModel(draftSessionType: "morning", followsActivePlanning: true)
                owner.seanceData = data
                owner.startSession()
                owner.currentPlanningLoader = { _, _ in ("stale", data) }
                return [(name, AnyView(NavigationStack { WorkoutSeanceView(data: data, vm: owner, isOverride: true) }))]
            }, dir: dir)
        }
        print("SEANCE-REELLE-DEBORDEMENT \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal (séance réelle)")
    }

    /// Chaîne réelle de l'app (TabView → SeanceView, qui charge /api/seance_data servi avec la séance réelle),
    /// Lecteur, liste et Focus, largeurs d'iPhone 375 à 430 pt.
    func testNoHorizontalOverflowInAppContainerLecteurAcrossWidths() async throws {
        let dir = try galleryDir()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.realSeanceJSON.utf8)) as? [String: Any])
        json["today_date"] = DateFormatter.isoDate.string(from: Date())
        let body = try JSONSerialization.data(withJSONObject: json)
        // Programme actif minimal, cohérent avec la séance (fetchCurrentPlannedSeance le lit avant et après).
        let programme = try JSONSerialization.data(withJSONObject: [
            "active_program_id": "p-reel", "current_program_id": "p-reel",
            "schedule": json["schedule"] ?? [:], "full_program": json["full_program"] ?? [:]] as [String: Any])
        UnitTestURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/seance_data": return (200, body)
            case "/api/programme_data": return (200, programme)
            default: return (503, Data("{}".utf8))
            }
        }
        defer { UnitTestURLProtocol.handler = nil }
        let flagBefore = UserDefaults.standard.object(forKey: FocusModePreference.key)
        defer {
            if let flagBefore { UserDefaults.standard.set(flagBefore, forKey: FocusModePreference.key) }
            else { UserDefaults.standard.removeObject(forKey: FocusModePreference.key) }
        }
        var overflow: [String] = []
        for width in [375.0, 393, 402, 430] {
            for (focus, name) in [(false, "24-app-liste"), (true, "25-app-focus")] {
                UserDefaults.standard.set(focus, forKey: FocusModePreference.key)
                overflow += try await render({
                    [(name, AnyView(TabView { SeanceView().tabItem { Label("Séance", systemImage: "dumbbell.fill") } }))]
                }, dir: dir, themes: [.lecteur], size: CGSize(width: width, height: 874), settle: 30)
            }
        }
        print("SEANCE-APP-DEBORDEMENT \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal (chaîne réelle, Lecteur)")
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
