import XCTest
import SwiftUI
@testable import TrainingOS

/// Galerie Stats (Lecteur étendu à Stats) : planche par onglet (Vue d'ensemble, Force, Charge), mêmes composants et
/// même ordre que StatsView, données et horloge figées (DisplayClock = ThemeGalleryNetwork.frozenNow) : rendu identique d'un jour à l'autre.
/// 10 thèmes à 402 pt, Lecteur aussi à 320 et 375 pt, débordement horizontal vérifié.
/// Ne tourne que si THEME_GALLERY_DIR est défini. Aucun réseau, aucune écriture.
@MainActor
final class LecteurStatsGalleryTests: XCTestCase {

    func testStatsGallery() async throws {
        let dirPath = ProcessInfo.processInfo.environment["THEME_GALLERY_DIR"]
        try XCTSkipIf(dirPath == nil, "THEME_GALLERY_DIR absent : galerie non demandée")
        let dir = URL(fileURLWithPath: dirPath!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ThemeGalleryNetwork.nonGET = []
        UnitTestURLProtocol.handler = ThemeGalleryNetwork.reply
        defer { UnitTestURLProtocol.handler = nil }

        DisplayClock.fixed = ThemeGalleryNetwork.frozenNow
        defer { DisplayClock.fixed = nil }
        let f = try Fixture()
        let oldTheme = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(oldTheme) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var overflow: [String] = []
        // Dernier passage : Lecteur en Dynamic Type « Accessibilité L » (accessibility2), fichiers suffixés -axl.
        let passes: [(AppThemeOption, DynamicTypeSize?)] = AppThemeOption.allCases.map { ($0, nil) } + [(.lecteur, .accessibility2), (.altitude, .accessibility2)]
        for (theme, dynamicType) in passes {
            AppTheme.shared.applyTheme(theme)
            let screens: [(String, AnyView)] = [
                ("vue", AnyView(Self.page { f.overview })),
                ("force", AnyView(Self.page { f.force })),
                ("charge", AnyView(Self.page { f.charge })),
            ]
            for width in [.lecteur, .altitude].contains(theme) ? [320.0, 375.0, 402.0] : [402.0] {
                // Fenêtre ≤ 2700 pt : au-delà (× 3 > 8192 px), le rendu sort blanc.
                let size = CGSize(width: width, height: 2700)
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
                    let file = String(format: "%02d-%@-stats-%@-%d%@.png", index + 1, theme.rawValue, name, Int(width),
                                      dynamicType == nil ? "" : "-axl")
                    try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(file))
                }
            }
        }
        print("STATS-DEBORDEMENT \(overflow)")
        XCTAssertEqual(overflow, [], "débordement horizontal")
        XCTAssertEqual(ThemeGalleryNetwork.nonGET, [], "aucune écriture attendue")
    }

    private static func page<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ZStack {
            AmbientBackground(color: .forge)
            ScrollView { VStack(spacing: 16) { content() }.padding(.top, 8) }
        }
    }

    /// Données figées, datées par rapport à l'horloge figée de la galerie.
    struct Fixture {
        let cockpit: StatsCockpitResponse
        let prs: [RecentPR]
        let acwr: ACWRData
        let deload: DeloadStatus
        let exercises: [(String, WeightData)]

        init() throws {
            let cal = Calendar.mtl
            let now = ThemeGalleryNetwork.frozenNow
            func day(_ offset: Int) -> String { DateFormatter.isoDate.string(from: cal.date(byAdding: .day, value: offset, to: now)!) }
            var iso = Calendar(identifier: .iso8601); iso.timeZone = cal.timeZone
            let monday = iso.date(from: iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now))!
            func week(_ back: Int) -> Date { iso.date(byAdding: .day, value: -7 * back, to: monday)! }
            func s(_ d: Date) -> String { DateFormatter.isoDate.string(from: d) }
            let window: [String: String] = ["start": day(-29), "end": day(0)]
            let baseWindow: [String: String] = ["start": day(-59), "end": day(-30)]
            func tonnage(_ v: Double?, _ cov: String = "complete") -> [String: Any] {
                ["value": v as Any? ?? NSNull(), "applicable_exposure_count": 10, "calculable_exposure_count": 10, "coverage": cov]
            }
            let tons: [Double?] = [41_200, 44_800, 39_500, nil, 47_100, 45_300, 30_200, 48_900, 50_400, 46_700, 52_300, 21_800]
            let weekly: [[String: Any]] = tons.enumerated().map { i, t in
                let start = week(11 - i)
                let partial = i == 11
                return ["week_start": s(start), "week_end": s(iso.date(byAdding: .day, value: 6, to: start)!),
                        "covered_window": ["start": s(start), "end": partial ? day(0) : s(iso.date(byAdding: .day, value: 6, to: start)!)],
                        "is_partial": partial, "exposure_count": 20, "session_count": 5, "active_day_count": 5,
                        "reps_exposure_count": 20, "valid_reps_set_count": 60 + i,
                        "tonnage": tonnage(t, i == 6 ? "partial" : (t == nil ? "unavailable" : "complete"))]
            }
            let dailyTons: [Double] = [9_800, 0, 11_200, 8_400, 0, 12_600, 0, 10_400, 7_900, 0, 12_100, 0, 9_300, 0]
            let daily: [[String: Any]] = (0..<14).map { i in
                ["date": s(iso.date(byAdding: .day, value: i - 7, to: monday)!), "tonnage": tonnage(dailyTons[i]), "is_deload": false]
            }
            func cmp(_ name: String, _ status: String, _ b: Double?, _ r: Double?, reason: String? = nil) -> [String: Any] {
                let delta = (b != nil && r != nil) ? (r! - b!) / b! : nil
                return ["exercise_name": name, "tracking_type": "reps", "status": status,
                        "baseline_window": baseWindow, "recent_window": window,
                        "baseline_best_e1rm": b as Any? ?? NSNull(), "recent_best_e1rm": r as Any? ?? NSNull(),
                        "absolute_delta": (b != nil && r != nil ? r! - b! : nil) as Any? ?? NSNull(),
                        "relative_delta": delta as Any? ?? NSNull(),
                        "baseline_exposure_count": 4, "recent_exposure_count": 3,
                        "baseline_used_legacy_fallback": false, "recent_used_legacy_fallback": false,
                        "insufficiency_reason": reason as Any? ?? NSNull()]
            }
            let movers = [cmp("Bench Press", "improving", 205, 221), cmp("Romanian Deadlift", "improving", 265, 281),
                          cmp("Incline Dumbbell Press", "improving", 92, 96)]
            let comparisons = movers + [cmp("Lat Pulldown", "improving", 170, 176), cmp("Back Squat", "stable", 275, 277),
                                        cmp("Overhead Press", "declining", 128, 121),
                                        cmp("Cable Fly", "insufficient_data", nil, 64, reason: "insufficient_baseline_exposures")]
            let series: [String: [[String: Any]]] = Dictionary(uniqueKeysWithValues: zip(["Bench Press", "Romanian Deadlift", "Incline Dumbbell Press"],
                [[200, 203, 205, 204, 209, 212, 215, 221], [255, 260, 262, 265, 270, 272, 278, 281], [88, 90, 90, 92, 93, 94, 95, 96]])
                .map { name, values in (name, values.enumerated().map { i, v in ["date": day(-77 + i * 11), "best_e1rm": Double(v)] }) })
            func workload(_ m: String, _ d: Int, _ ind: Int, _ eff: Double?) -> [String: Any] {
                ["muscle": m, "direct_set_count": d, "indirect_set_count": ind, "direct_exposure_count": d > 0 ? 6 : 0,
                 "indirect_exposure_count": ind > 0 ? 4 : 0, "session_count": 6, "active_day_count": 6,
                 "last_exposure_date": day(-1), "weekly_effective_sets": eff as Any? ?? NSNull()]
            }
            let workloads = [workload("Pectoraux", 48, 12, 12.6), workload("Dos", 52, 8, 13.1), workload("Quadriceps", 30, 6, 7.7),
                             workload("Épaules", 18, 30, 7.7), workload("Ischio-jambiers", 22, 10, 6.3),
                             workload("Biceps", 12, 24, 5.6), workload("Triceps", 14, 26, 6.3), workload("Mollets", 9, 0, 2.1)]
            let previous = [workload("Pectoraux", 44, 10, 11.4), workload("Dos", 46, 8, 11.6), workload("Quadriceps", 34, 6, 8.6)]
            let targets: [String: Any] = ["Pectoraux": ["mev_week": 8, "mav_week": 16, "mrv_week": 22],
                                          "Dos": ["mev_week": 10, "mav_week": 18, "mrv_week": 25],
                                          "Quadriceps": ["mev_week": 8, "mav_week": 15, "mrv_week": 20],
                                          "Mollets": ["mev_week": 6, "mav_week": 12, "mrv_week": 18]]
            let json: [String: Any] = [
                "as_of": day(0),
                "progression": ["comparison_window_days": 30, "baseline_window": baseWindow, "recent_window": window,
                                "status_counts": ["improving": 4, "stable": 1, "declining": 1, "insufficient_data": 1],
                                "comparisons": comparisons, "top_movers": movers, "top_movers_series": series, "attention": [] as [Any]],
                "training_load": ["period": ["start": s(week(11)), "end": day(0)],
                                  "summary": ["period": ["start": s(week(11)), "end": day(0)], "exposure_count": 240, "session_count": 58,
                                              "active_day_count": 55, "reps_exposure_count": 240, "valid_reps_set_count": 742,
                                              "tonnage": tonnage(468_200)],
                                  "weekly": weekly, "daily": daily],
                "muscles": ["period": window,
                            "coverage": ["total_exposure_count": 120, "mapped_exposure_count": 120, "unmapped_exposure_count": 0,
                                         "reps_exposure_count": 120, "mapped_reps_exposure_count": 120],
                            "workloads": workloads, "previous_period": baseWindow, "previous_workloads": previous,
                            "current_deload_days_excluded": 0, "previous_deload_days_excluded": 0, "targets_by_muscle": targets],
                "data_quality": ["requested_raw_period": ["start": s(week(11)), "end": day(0)],
                                 "adapter": ["queried_exposure_count": 240, "analytics_exposure_count": 240, "invalid_row_count": 0,
                                             "missing_tracking_type_count": 0, "missing_muscle_mapping_count": 0,
                                             "legacy_strength_fallback_count": 0, "known_deload_exposure_count": 0]],
            ]
            func decode<T: Decodable>(_ any: Any) throws -> T {
                try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: any))
            }
            cockpit = try decode(json)
            prs = try decode([["name": "Bench Press", "est_1rm": 221.0, "date": day(-2), "prev_best": 215.0],
                              ["name": "Romanian Deadlift", "est_1rm": 281.0, "date": day(-6), "prev_best": 278.0],
                              ["name": "Lat Pulldown", "est_1rm": 176.0, "date": day(-13), "prev_best": 172.0],
                              ["name": "Incline Dumbbell Press", "est_1rm": 96.0, "date": day(-24), "prev_best": 95.0]])
            acwr = try decode(["ratio": 1.12, "acute_load": 5_600.0, "chronic_load": 5_000.0, "confidence": "high", "days_of_data": 84,
                               "zone": ["code": "optimal", "label": "Optimal", "color": "green", "recommendation": ""],
                               "trend": [0.92, 1.01, 1.18, 1.36, 1.05, 0.84, 1.07, 1.12].enumerated().map { i, r in
                                   ["week": "S\(i + 1)", "ratio": r, "acute": 5_000 * r, "chronic": 5_000.0] }])
            deload = try decode(["active": true, "started_at": day(-2), "ends_at": day(5), "reason": "Fatigue accumulée",
                                 "days_remaining": 5, "duration_days": 7])
            func weights(_ current: Double, _ reps: String, _ values: [Double]) throws -> WeightData {
                try decode(["current_weight": current, "last_reps": reps, "last_logged": day(-1),
                            "history": values.enumerated().map { i, v in ["date": day(-50 + i * 7), "1rm": v, "weight": current, "reps": reps] }])
            }
            exercises = [("Back Squat", try weights(225, "5,5,5,5", [262, 266, 270, 268, 272, 275, 277, 277])),
                         ("Bench Press", try weights(185, "8,8,7", [205, 207, 209, 212, 214, 216, 219, 221])),
                         ("Overhead Press", try weights(95, "6,6,5", [128, 129, 127, 126, 124, 123, 122, 121])),
                         ("Barbell Row With A Very Long Exercise Name", try weights(155, "10,10,10", [180, 182, 181, 184, 186, 187, 188, 190]))]
        }

        @ViewBuilder var overview: some View {
            StatsTabBar(selectedTab: .constant(.overview)).padding(.horizontal, .appPagePadding)
            StatsMySevenDaysCard(trainingLoad: cockpit.trainingLoad, sessions: [:], plan: nil)
            StatsForceSummaryRow(counts: cockpit.progression.statusCounts) {}
            StatsChargeSummaryRow(muscles: cockpit.muscles) {}
            StatsRegularitySummaryRow(daysActive: 4, target: 6) {}
            StatsRecordsSummaryRow(recentPRs: prs)
            ActiveDeloadOverviewCard(status: deload) { _ in }.padding(.horizontal, .appPagePadding)
            StatsOverviewExplorerSection(showsDeloadActivation: false) { _ in }
        }

        @ViewBuilder var force: some View {
            StatsTabBar(selectedTab: .constant(.strength)).padding(.horizontal, .appPagePadding)
            StatsForceProgressionHero(progression: cockpit.progression)
            StatsMoversView(movers: cockpit.progression.topMovers, series: cockpit.progression.topMoversSeries)
                .padding(.horizontal, 16)
            StatsStrengthProgressionSection(comparisons: cockpit.progression.comparisons,
                                            comparisonWindowDays: cockpit.progression.comparisonWindowDays,
                                            moverExerciseNames: Set(cockpit.progression.topMovers.map { $0.exerciseName }))
            StatsPRTimelineView(prs: prs, lastPR: nil, compact: false).padding(.horizontal, 16)
            StatsAllExercisesSection(searchText: .constant(""), exercises: exercises) { _ in }
        }

        @ViewBuilder var charge: some View {
            StatsTabBar(selectedTab: .constant(.load)).padding(.horizontal, .appPagePadding)
            StatsChargeHeroCard(trainingLoad: cockpit.trainingLoad, weeklyTarget: 6)
            StatsExternalLoadSection(trainingLoad: cockpit.trainingLoad)
            StatsMuscleWorkloadComparisonChart(muscles: cockpit.muscles)
            StatsMuscleWorkloadSection(muscles: cockpit.muscles)
            ACWRCardView(data: acwr).padding(.horizontal, 16)
        }
    }
}
