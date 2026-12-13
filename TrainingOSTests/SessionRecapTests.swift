import XCTest
@testable import TrainingOS

/// Récap de séance : décodage de GET /api/session_recap, formatage et muscles (le jugement — e1RM,
/// titres, records, verdict — est testé côté serveur : tests/test_session_recap.py).
final class SessionRecapTests: XCTestCase {
    private let today = "2026-11-29"
    private let f: (Double) -> String = { String(Int($0)) }
    private func s(_ w: Double, _ r: Int) -> RecapSet { RecapSet(weight: w, reps: r, rir: nil) }

    private func meta(_ specific: String?, group: String? = nil) throws -> ExerciseMuscleMetadata {
        let json: [String: Any] = ["muscle_specific": specific as Any, "muscle_group": group as Any,
                                   "secondary_muscles": [String](), "muscles": [String]()]
        return try JSONDecoder().decode(ExerciseMuscleMetadata.self,
                                        from: JSONSerialization.data(withJSONObject: json.compactMapValues { $0 is NSNull ? nil : $0 }))
    }

    private func recap(_ exercises: [(String, Int)]) throws -> SessionRecap {
        let lines = exercises.map { name, n in
            """
            {"name": "\(name)", "tracking": "reps", "is_bonus": false, "set_count": \(n), "sets": [],
             "last_sets": null, "title": null, "subtitle": null, "trend": null, "curve": []}
            """
        }.joined(separator: ",")
        let json = """
        {"date": "\(today)", "session_name": "Push A", "volume": null, "volume_delta_pct": null,
         "volume_delta_on_common_exercises": false, "duration_min": null, "rpe": null, "set_count": 0,
         "exercise_count": \(exercises.count), "bonus_count": 0, "effort": null, "records": [],
         "exercises": [\(lines)], "comparison": null, "verdict": null}
        """
        return try APIService.decoder.decode(SessionRecap.self, from: Data(json.utf8))
    }

    // MARK: Décodage du payload serveur

    func testDecodesServerPayloadAsIs() {
        let r = SessionRecap.preview
        XCTAssertEqual(r.sessionName, "Push A")
        XCTAssertEqual(r.verdictTitle, "Ta meilleure Push A")
        XCTAssertEqual(r.verdictSubtitle, "1 record · volume +4 % à exercices égaux")
        XCTAssertEqual(r.effort, .rir(2))
        XCTAssertEqual(r.records.first?.gainLbs, 5)
        let bench = r.exercises[0]
        XCTAssertEqual(bench.title, "+10 lb")
        XCTAssertEqual(bench.trend, .up)
        XCTAssertEqual(bench.todaySets.count, 3)
        XCTAssertEqual(bench.curve, [240, 245, 239])
        XCTAssertEqual(r.exercises[3].trend, .down)
        XCTAssertTrue(r.exercises[4].isNew)
        XCTAssertEqual(r.comparison?.rows.map(\.kind), [.volume, .sets])
    }

    func testDecodesUnilateralSides() throws {
        let json = #"[{"weight": 0, "reps": 40, "rir": null, "left": 20, "right": 20}, {"weight": 0, "reps": 30, "rir": null}]"#
        let sets = try APIService.decoder.decode([RecapSet].self, from: Data(json.utf8))
        XCTAssertEqual(sets[0].left, 20); XCTAssertEqual(sets[0].right, 20)
        XCTAssertNil(sets[1].left, "ancienne séance : pas de côté inventé")
    }

    func testMissingVerdictAndComparisonAreHiddenNotInvented() throws {
        let r = try recap([("Bench", 3)])
        XCTAssertNil(r.verdictTitle)
        XCTAssertEqual(r.verdictSubtitle, "")
        XCTAssertNil(r.comparison)
        XCTAssertNil(r.exercises[0].title)
    }

    @MainActor
    func testLoaderFailureIsExplicitNoFallbackRecap() async {
        let loader = SessionRecapLoader()
        loader.fetch = { _, _ in throw URLError(.badServerResponse) }
        await loader.load(date: today, sessionType: "morning", muscles: [:])
        XCTAssertEqual(loader.state, .unavailable)
        XCTAssertNil(loader.recap)
        var asked: (String, String?)?
        loader.fetch = { d, t in asked = (d, t); return .preview }
        await loader.load(date: today, sessionType: nil, muscles: [:])
        XCTAssertEqual(loader.recap?.sessionName, "Push A")
        XCTAssertEqual(asked?.0, today)
        XCTAssertNil(asked?.1, "onglet Séance : toutes les séances du jour")
    }

    // MARK: Cache hors ligne (daté, invalidé à tout log)

    @MainActor
    func testOfflineServesCachedRecapWithTimeAndAnyLogInvalidatesIt() async throws {
        let date = "2098-01-\(Int.random(in: 10...28))"
        let key = APIService.sessionRecapCacheKey(date: date, sessionType: "morning")
        defer { CacheService.shared.clear(for: key) }
        var offline = false
        let api = APIService(cacheTransport: { req in
            if offline { throw URLError(.notConnectedToInternet) }
            return (Data(SessionRecap.previewJSON.utf8),
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        let fresh = try await api.fetchSessionRecap(date: date, sessionType: "morning")
        XCTAssertNil(fresh.cachedAt, "réponse fraîche : aucune mention hors ligne")
        offline = true
        let cached = try await api.fetchSessionRecap(date: date, sessionType: "morning")
        XCTAssertNotNil(cached.cachedAt)
        XCTAssertEqual(cached.verdictTitle, fresh.verdictTitle)
        XCTAssertTrue(RecapFormat.freshness(cached.cachedAt)?.hasPrefix("Mis à jour à ") ?? false)
        // Une reprise / un log (même mis en file hors ligne) rend le cache périmé : plus de récap ancien.
        CacheInvalidation.exerciseQueued.invalidate()
        do { _ = try await api.fetchSessionRecap(date: date, sessionType: "morning"); XCTFail("cache non invalidé") }
        catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
        offline = false
        _ = try await api.fetchSessionRecap(date: date, sessionType: "morning")
        CacheInvalidation.exerciseLogged(isSecond: false, isBonus: false).invalidate()
        XCTAssertNil(CacheService.shared.loadIncludingStale(for: key).data)
    }

    func testFreshnessNeverPresentsOldRecapAsToday() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(RecapFormat.freshness(nil, now: now))
        XCTAssertTrue(RecapFormat.freshness(now.addingTimeInterval(-600), now: now)?.contains("hors ligne") ?? false)
        XCTAssertEqual(RecapFormat.freshness(now.addingTimeInterval(-86_400), now: now), "Données d'hier — hors ligne")
    }

    // MARK: Formatage (aucun calcul)

    func testSetsText() {
        XCTAssertEqual(RecapFormat.setsText([s(195, 8), s(195, 8), s(195, 6)], weight: f), "195 × 8 · 8 · 6")
        XCTAssertEqual(RecapFormat.setsText([s(195, 8), s(185, 6)], weight: f), "195 × 8 · 185 × 6")
        XCTAssertEqual(RecapFormat.setsText([s(110, 10), s(120, 12), s(120, 12)], weight: f), "110 × 10 · 120 × 12 · 12")
        XCTAssertEqual(RecapFormat.setsText([s(0, 12), s(0, 10)], weight: f), "12 · 10", "jamais « 0 × »")
        XCTAssertEqual(RecapFormat.setsText([s(0, 30), s(0, 30)], tracking: "time", weight: f), "30 s · 30 s")
        XCTAssertEqual(RecapFormat.setsText([RecapSet(weight: 0, reps: 40, rir: nil, left: 20, right: 20)],
                                            tracking: "time", weight: f), "G 20 s · D 20 s")
        XCTAssertEqual(RecapFormat.setsText([RecapSet(weight: 100, reps: 0, rir: nil, distance: 40)],
                                            tracking: "carry", weight: f), "40 m")
        XCTAssertEqual(RecapFormat.setsText([], weight: f), "Fait")
    }

    func testSetsGroupsBreakOnlyBetweenLoads() {
        XCTAssertEqual(RecapFormat.setsGroups([s(110, 10), s(120, 12), s(120, 12)], weight: f), ["110 × 10", "120 × 12 · 12"])
        XCTAssertEqual(RecapFormat.setsGroups([s(195, 8), s(195, 8), s(195, 6)], weight: f), ["195 × 8 · 8 · 6"])
        let groups = RecapFormat.setsGroups([s(100, 10), s(110, 8), s(110, 8), s(120, 6)], weight: f)
        XCTAssertFalse(groups.contains { $0.hasPrefix("·") || $0.hasPrefix(" ") })
        XCTAssertEqual(groups.joined(separator: " · "),
                       RecapFormat.setsText([s(100, 10), s(110, 8), s(110, 8), s(120, 6)], weight: f))
    }

    // MARK: Muscles (barres + silhouette) : séries faites par muscle principal

    func testMusclesAndZonesFromServerSetCounts() throws {
        let r = try recap([("Lat Pulldown", 2), ("Cable Row", 3), ("Wrist Curl", 1), ("Mystère", 2)]).withMuscles([
            "Lat Pulldown": try meta("Grand dorsal"), "Cable Row": try meta("Grand dorsal"),
            "Wrist Curl": try meta("Fléchisseurs du poignet")])
        XCTAssertEqual(r.muscles.first, RecapMuscleLine(muscle: CatalogueTaxonomy.muscle("Grand dorsal"), sets: 5))
        XCTAssertEqual(r.zoneSets.values.reduce(0, +), 5)
        XCTAssertEqual(r.musclesWithoutZone, [CatalogueTaxonomy.muscle("Fléchisseurs du poignet")],
                       "barre conservée sans zone, listée")
        XCTAssertFalse(r.muscles.contains { $0.muscle == "Mystère" }, "sans métadonnée → aucune barre")
    }

    /// 6. Nom : préfixe du jour retiré (verdict, en-tête, comparatif lisent recap.sessionName).
    func testFieldSessionNameWithoutWeekday() throws {
        XCTAssertEqual(SessionNameFormat.display("Vendredi Pull B"), "Pull B")
        XCTAssertEqual(SessionNameFormat.display("Pull B"), "Pull B")
        XCTAssertEqual(SessionNameFormat.display("Lundi"), "Lundi")
        // Lot 2 : mêmes cas que le serveur (utils.canonical_session_name), fixture partagée.
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/session_name_canonical.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
        let cases = try XCTUnwrap(json["cases"] as? [[String]])
        XCTAssertFalse(cases.isEmpty)
        for pair in cases { XCTAssertEqual(SessionNameFormat.display(pair[0]), pair[1], pair[0]) }
    }

    func testTomorrowFollowsMovedSession() throws {
        let program: [String: [String: SafeString]] = [
            "Legs": ["Squat": SafeString("5x5"), "RDL": SafeString("3x8")],
            "Push A": ["Bench": SafeString("5x5")]]
        func plan(_ schedule: [String: String], _ week: EffectiveWeek? = nil) -> DashboardPlan {
            DashboardPlan(programme: .init(active_program_id: "p", current_program_id: "p", schedule: schedule,
                                           full_program: program, effective_week: week), eveningSchedule: [:])
        }
        // 29 nov. 2026 = dimanche → demain lundi 30. Legs déplacée du mardi au lundi dans le planning.
        let moved = TomorrowPlan.resolve(todayDate: today, plan: plan(["Lun": "Legs", "Mar": "Push A"]))
        XCTAssertEqual(moved, TomorrowPlan(kind: .session(name: "Legs", exerciseCount: 2), weekday: "LUN", day: 30))
        // Calculé depuis la date du payload, pas l'heure de l'appareil.
        XCTAssertEqual(TomorrowPlan.resolve(todayDate: "2026-11-30", plan: plan(["Mar": "Push A"]))?.kind,
                       .session(name: "Push A", exerciseCount: 1))
        // Séance hors programme actif → repos (même règle que sessions_for_date).
        XCTAssertEqual(TomorrowPlan.resolve(todayDate: today, plan: plan(["Lun": "Ancienne"]))?.kind, .rest)
        XCTAssertNil(TomorrowPlan.resolve(todayDate: today, plan: nil), "planning inconnu → carte masquée")
        // Lot 1 : un changement daté de demain gagne sur le planning hebdomadaire.
        let week = EffectiveWeek(start: "2026-11-23", end: "2026-12-06", days: [
            EffectiveDay(date: "2026-11-30", day: "Lun",
                         morning: EffectiveSlot(session: "Push A", planned: "Legs", modified: true),
                         evening: EffectiveSlot(session: nil, planned: nil, modified: false))])
        XCTAssertEqual(TomorrowPlan.resolve(todayDate: today, plan: plan(["Lun": "Legs"], week))?.kind,
                       .session(name: "Push A", exerciseCount: 1))
    }

}
