//
//  APIModelsTests.swift
//  TrainingOSTests
//

import XCTest
import UIKit
import SwiftUI
import HealthKit
@testable import TrainingOS

final class APIModelsTests: XCTestCase {

    func testExerciseSaveConfirmsBackendAcknowledgment() async throws {
        let data = Data(#"{"success":true,"status":"ok","increase":0,"new_weight":80,"1rm":93.3,"is_pr":false,"baseline_count":3,"confidence":"high","achieved":[]}"#.utf8)
        var calls = 0
        let outcome = try await ExerciseSaveOutcome.fromOfflinePost { calls += 1; return data }
        guard case .confirmed(let response) = outcome else { return XCTFail("Expected confirmed") }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(response.success, true)
        XCTAssertEqual(response.newWeight, 80)
        XCTAssertEqual(response.isPR, false)
    }

    func testExerciseSaveRejectsEmptyAndInvalidServerAcknowledgments() async {
        for body in ["{}", #"{"success":false}"#, #"{"success":null}"#,
                     #"{"is_pr":true}"#, #"{"success":"true"}"#, "not JSON"] {
            do {
                _ = try await ExerciseSaveOutcome.fromOfflinePost { Data(body.utf8) }
                XCTFail("Unexpected accepted outcome for \(body)")
            } catch APIError.decodingFailed(let endpoint, _) {
                XCTAssertEqual(endpoint, "/api/log")
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }

    @MainActor
    func testExerciseSaveDistinguishesAcceptedOfflineQueue() async throws {
        let suite = "exercise-outcome-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let queue = UserDefaultsSyncQueue(defaults: defaults)
        // Stub offlinePost's existing transport-error → enqueue → nil contract.
        let outcome = try await ExerciseSaveOutcome.fromOfflinePost {
            queue.append(PendingMutation(endpoint: "/api/log", payload: ["exercise": "Squat"]))
            return nil
        }
        guard case .queuedOffline = outcome else { return XCTFail("Must not confirm an offline save") }
        XCTAssertEqual(queue.load().count, 1)
    }

    func testExerciseSavePropagatesHTTPFailure() async {
        do {
            _ = try await ExerciseSaveOutcome.fromOfflinePost {
                throw APIError.serverError(500, "Injected exercise failure")
            }
            XCTFail("HTTP failure must not produce an accepted outcome")
        } catch APIError.serverError(let code, let message) {
            XCTAssertEqual(code, 500)
            XCTAssertEqual(message, "Injected exercise failure")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testExerciseSavePropagatesLocalSerializationFailure() async {
        // ExerciseSaveOutcome must propagate a local writer error unchanged.
        // JSONSerialization with NaN raises NSException and kills the runner.
        let failure = NSError(domain: NSCocoaErrorDomain, code: CocoaError.propertyListWriteInvalid.rawValue,
                              userInfo: [NSLocalizedDescriptionKey: "Injected local serialization failure"])
        do {
            _ = try await ExerciseSaveOutcome.fromOfflinePost {
                throw failure
            }
            XCTFail("Invalid local JSON must throw before acceptance")
        } catch {
            XCTAssertTrue((error as NSError) === failure, "The exact local error must propagate without wrapping")
        }
    }

    // MARK: - Dashboard muscle metadata

    func testDashboardMuscleMetadataDecoding() throws {
        let json = dashboardJSON(extraFields: """
            "exercise_muscle_metadata": {
                "Bench Press": {
                    "muscle_group": "Pectoraux",
                    "muscle_specific": "Pectoral majeur — chef sternal",
                    "secondary_muscles": ["Triceps", "Deltoïde antérieur"],
                    "muscles": ["chest", "triceps", "front_delts"]
                }
            },
            """)

        let decoded = try JSONDecoder().decode(DashboardData.self, from: json)
        let metadata = try XCTUnwrap(decoded.exerciseMuscleMetadata["Bench Press"])

        XCTAssertEqual(metadata.muscleGroup, "Pectoraux")
        XCTAssertEqual(metadata.muscleSpecific, "Pectoral majeur — chef sternal")
        XCTAssertEqual(metadata.secondaryMuscles, ["Triceps", "Deltoïde antérieur"])
        XCTAssertEqual(metadata.legacyMuscles, ["chest", "triceps", "front_delts"])
        XCTAssertEqual(decoded.fullProgram["Push A"]?["Bench Press"]?.value, "4x5-7")
    }

    func testDashboardMuscleMetadataDefaultsWhenAbsent() throws {
        let decoded = try JSONDecoder().decode(DashboardData.self, from: dashboardJSON())
        XCTAssertTrue(decoded.exerciseMuscleMetadata.isEmpty)
    }

    func testExerciseMuscleMetadataDefaultsWhenInternalFieldsAreAbsent() throws {
        let decoded = try JSONDecoder().decode(
            ExerciseMuscleMetadata.self,
            from: Data(#"{"muscle_group":"Dos"}"#.utf8)
        )

        XCTAssertEqual(decoded.muscleGroup, "Dos")
        XCTAssertNil(decoded.muscleSpecific)
        XCTAssertTrue(decoded.secondaryMuscles.isEmpty)
        XCTAssertTrue(decoded.legacyMuscles.isEmpty)
    }

    // MARK: - Readiness optionnelle (build 1a)

    private static func readinessJSON(score: String, verdict: String) -> Data {
        let module = #"{"score":null,"label":"X","detail":"Données insuffisantes"}"#
        let modules = ["hrv", "rhr", "acwr", "sleep_quality", "sleep_duration", "subjective",
                       "muscle_rec", "nutrition", "pattern"].map { "\"\($0)\":\(module)" }.joined(separator: ",")
        return Data("""
        {"score":\(score),"verdict":\(verdict),"why":"Pas de HRV, FC repos, sommeil ni ressenti aujourd'hui.",
         "adjustment":null,"progression_modifier":null,"modules":{\(modules)},"muscle_recovery":{},
         "today_session":null,"hrv_status":null,"verdict_method":"absolute_cold_start","downgrade_reason":null}
        """.utf8)
    }

    func testReadinessWithoutDataDecodesWithNoScoreNoVerdict() throws {
        let r = try JSONDecoder().decode(ReadinessResponse.self, from: Self.readinessJSON(score: "null", verdict: "null"))
        XCTAssertNil(r.score)
        XCTAssertNil(r.verdict)
        XCTAssertEqual(r.verdictLabel, "—")
        XCTAssertEqual(r.verdictColor, "gray")
    }

    func testReadinessWithScoreStillDecodes() throws {
        let r = try JSONDecoder().decode(ReadinessResponse.self, from: Self.readinessJSON(score: "72", verdict: "\"go\""))
        XCTAssertEqual(r.score, 72)
        XCTAssertEqual(r.verdictLabel, "Prêt")
    }

    func testRestVerdictStaysRestButUnknownNeverBecomesRest() throws {
        let rest = try JSONDecoder().decode(ReadinessResponse.self, from: Self.readinessJSON(score: "30", verdict: "\"rest\""))
        XCTAssertEqual(rest.verdictLabel, "Repos")
        let unknown = try JSONDecoder().decode(ReadinessResponse.self, from: Self.readinessJSON(score: "50", verdict: "\"bizarre\""))
        XCTAssertEqual(unknown.verdictLabel, "—")
    }

    // MARK: - Brief du matin & badge « Parfait » (build 2a)

    @MainActor
    func testMorningRevealIsNeutralWithoutRealRecommendation() {
        for missing in [nil, "unknown", "bizarre", ""] as [String?] {
            XCTAssertEqual(MorningRevealView.reveal(kind: missing).icon, "sun.horizon.fill", "\(String(describing: missing))")
        }
        XCTAssertEqual(MorningRevealView.neutralTitle, "Ton matin")
        XCTAssertEqual(MorningRevealView.reveal(kind: "rest").icon, "moon.zzz.fill")
        XCTAssertEqual(MorningRevealView.reveal(kind: "go").icon, "bolt.fill")
        XCTAssertEqual(MorningRevealView.reveal(kind: "caution").icon, "tortoise.fill")
    }

    /// Lot 5g : âge des données de la bannière hors ligne en français, jamais « 16 hours ago ».
    func testOfflineBannerAgeInFrench() {
        let now = Date()
        XCTAssertEqual(ErrorBannerView.ageText(since: now.addingTimeInterval(-16 * 3600), now: now), "Données d'il y a 16\u{00A0}h")
        XCTAssertEqual(ErrorBannerView.ageText(since: now.addingTimeInterval(-5 * 60), now: now), "Données d'il y a 5\u{00A0}min")
    }

    /// Lot 5f C6 : récupération moyenne de la semaine sur 100, jamais « /10 ».
    func testWeeklyRecoveryIsOutOf100() {
        XCTAssertEqual(WeeklyReportView.recoveryText(78.6), "79/100")
        XCTAssertEqual(WeeklyReportView.recoveryText(82), "82/100")
    }

    /// Lot 5f C5 : la carte Bonsoir lit health_today ; toute mutation qui invalide la readiness l'invalide aussi.
    func testHealthTodayInvalidatedWithReadiness() {
        for c in [CacheInvalidation.recoveryLogged, .wearableSynced, .nutritionLogged, .profileUpdated] {
            XCTAssertTrue(c.keys.contains("readiness"))
            XCTAssertTrue(c.keys.contains("health_today"), "\(c)")
        }
    }

    /// Lot 5f C5 : titre, bouton et ton viennent du brief (réponse réelle d'un jour de repos).
    func testMorningBriefTitleAndButtonFromServer() throws {
        let json = #"""
        {"date":"2026-12-07","session_today":"Repos","session_intensity":"moderate","session_error":null,
         "recommendation":"go","message":"Prêt — récupération 79.","adjustments":[],"readiness_score":79,
         "readiness_verdict":"Prêt","readiness_weighs":[],"readiness_holds":[],
         "reveal_kind":"rest","title":"Jour de repos","cta":"Commencer ma journée"}
        """#
        let b = try JSONDecoder().decode(MorningBriefData.self, from: Data(json.utf8))
        XCTAssertEqual(b.revealKind, "rest")
        XCTAssertEqual(b.title, "Jour de repos")
        XCTAssertEqual(b.cta, "Commencer ma journée")
        XCTAssertNotEqual(b.cta, "Partir au combat")
    }

    @MainActor
    func testGreatDayBadgeNeedsRealGoAndLoadedDeloadAtZero() {
        XCTAssertTrue(DashboardView.showsGreatDayBadge(recommendation: "go", fatigueLevel: 0, sessionLoggedToday: true))
        // Deload pas chargé : plus compté comme « aucune fatigue ».
        XCTAssertFalse(DashboardView.showsGreatDayBadge(recommendation: "go", fatigueLevel: nil, sessionLoggedToday: true))
        XCTAssertFalse(DashboardView.showsGreatDayBadge(recommendation: "go", fatigueLevel: 1, sessionLoggedToday: true))
        XCTAssertFalse(DashboardView.showsGreatDayBadge(recommendation: "unknown", fatigueLevel: 0, sessionLoggedToday: true))
        XCTAssertFalse(DashboardView.showsGreatDayBadge(recommendation: nil, fatigueLevel: 0, sessionLoggedToday: true))
        XCTAssertFalse(DashboardView.showsGreatDayBadge(recommendation: "go", fatigueLevel: 0, sessionLoggedToday: false))
    }

    // MARK: - Stats : moyenne d'équilibre de vie sans données

    @MainActor
    func testBalanceAverageIsNilWithoutDataNeverZero() throws {
        func points(_ json: String) throws -> [MoodTrendPoint] {
            try JSONDecoder().decode([MoodTrendPoint].self, from: Data(json.utf8))
        }
        XCTAssertNil(MoodStressTrendView.averageBalance([]))
        XCTAssertNil(MoodStressTrendView.averageBalance(try points(#"[{"date":"2026-11-20","mood_score":6,"life_stress_score":null}]"#)))
        XCTAssertEqual(MoodStressTrendView.averageBalance(try points(#"[{"date":"2026-11-20","mood_score":null,"life_stress_score":60},{"date":"2026-11-21","mood_score":null,"life_stress_score":80}]"#)), 70)
    }

    // MARK: - Sommeil : union des intervalles (diagnostic 2026-11-23)

    @MainActor
    func testSleepUnionCountsOverlapsOnceAndClampsToWindow() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func at(_ h: Double) -> Date { t0.addingTimeInterval(h * 3600) }
        let window = (at(0), at(18))
        // Phases core/deep/rem (7 h) + « endormi sans phase » qui les recouvre (7 h) : 7 h, pas 14.
        let night: [(start: Date, end: Date)] = [(at(6), at(9)), (at(9), at(11)), (at(11), at(13)), (at(6), at(13))]
        XCTAssertEqual(HealthKitService.unionSeconds(night, within: window.0, window.1) / 3600, 7, accuracy: 0.001)
        // Doublon exact : compté une fois.
        XCTAssertEqual(HealthKitService.unionSeconds([(at(1), at(2)), (at(1), at(2))], within: window.0, window.1) / 3600, 1, accuracy: 0.001)
        // Trou réel (réveil) conservé ; débordement hors fenêtre coupé.
        XCTAssertEqual(HealthKitService.unionSeconds([(at(-2), at(1)), (at(3), at(4))], within: window.0, window.1) / 3600, 2, accuracy: 0.001)
        XCTAssertEqual(HealthKitService.unionSeconds([], within: window.0, window.1), 0)
    }

    // MARK: - Sommeil : épisodes, Apple Watch prioritaire, union interne (correctif v2)

    private static let mtl: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Toronto")!; return c
    }()

    /// "2026-11-23 05:39" → Date (heure de Montréal).
    private static func at(_ s: String) -> Date {
        let f = DateFormatter(); f.calendar = mtl; f.timeZone = mtl.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    private typealias S = HealthKitService.SleepSampleInput
    private static let watchID = "com.apple.health.watch", otherID = "com.example.sleepapp"

    private static func w(_ v: HKCategoryValueSleepAnalysis, _ from: String, _ to: String) -> S {
        S(value: v.rawValue, start: at(from), end: at(to), sourceID: watchID, isAppleWatch: true)
    }
    private static func app(_ v: HKCategoryValueSleepAnalysis, _ from: String, _ to: String, id: String = otherID) -> S {
        S(value: v.rawValue, start: at(from), end: at(to), sourceID: id, isAppleWatch: false)
    }

    @MainActor
    private func main(_ samples: [S], day: String) -> SleepWindow? {
        HealthKitService.daySleep(samples, day: Self.at("\(day) 12:00"), calendar: Self.mtl)
    }

    @MainActor
    private func assertNight(_ n: SleepWindow?, hours: Double, bed: String, wake: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        guard let n else { return XCTFail("aucun épisode", file: file, line: line) }
        XCTAssertEqual(n.hours, hours, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(n.bedtime, Self.at(bed), file: file, line: line)
        XCTAssertEqual(n.wakeTime, Self.at(wake), file: file, line: line)
    }

    /// Nuit du 22-23 nov (reconstituée d'après l'audit : montre 7,08 h, 22:10 → 05:39) + app tierce.
    @MainActor
    func testSleepNight23NovWatchOnly() {
        let samples = [
            Self.w(.asleepCore, "2026-11-22 22:10", "2026-11-22 23:40"),
            Self.w(.awake,      "2026-11-22 23:40", "2026-11-22 23:52"),
            Self.w(.asleepDeep, "2026-11-22 23:52", "2026-11-23 02:30"),
            Self.w(.awake,      "2026-11-23 02:30", "2026-11-23 02:42"),
            Self.w(.asleepREM,  "2026-11-23 02:42", "2026-11-23 05:39"),
            Self.app(.asleepUnspecified, "2026-11-22 21:50", "2026-11-23 06:00"),
        ]
        assertNight(main(samples, day: "2026-11-23"), hours: 7.08, bed: "2026-11-22 22:10", wake: "2026-11-23 05:39")
    }

    /// Nuit du 20-21 nov (reconstituée : montre 7,51 h, 01:51 → 10:54, réveil 02:19 → 03:42
    /// pendant que l'app tierce voit « endormi » — l'union le compterait à tort).
    @MainActor
    func testSleepNight21NovWatchOnlyKeepsWatchAwakePeriod() {
        let samples = [
            Self.w(.asleepCore, "2026-11-21 01:51", "2026-11-21 02:19"),
            Self.w(.awake,      "2026-11-21 02:19", "2026-11-21 03:42"),
            Self.w(.asleepDeep, "2026-11-21 03:42", "2026-11-21 06:00"),
            Self.w(.asleepREM,  "2026-11-21 06:09", "2026-11-21 10:54"),
            Self.app(.asleepUnspecified, "2026-11-21 01:30", "2026-11-21 10:54"),
        ]
        assertNight(main(samples, day: "2026-11-21"), hours: 7.51, bed: "2026-11-21 01:51", wake: "2026-11-21 10:54")
    }

    @MainActor
    func testSleepLateNightWakingAfterNoonIsNotTruncated() {
        let samples = [Self.w(.asleepCore, "2026-11-08 04:00", "2026-11-08 13:00")]
        assertNight(main(samples, day: "2026-11-08"), hours: 9, bed: "2026-11-08 04:00", wake: "2026-11-08 13:00")
    }

    @MainActor
    func testSleepTravelBedtimeBefore18hIsNotTruncated() {
        // Décalage horaire : couché à 16:00 la veille, levé à 00:30.
        let samples = [Self.w(.asleepCore, "2026-09-13 16:00", "2026-09-14 00:30")]
        assertNight(main(samples, day: "2026-09-14"), hours: 8.5, bed: "2026-09-13 16:00", wake: "2026-09-14 00:30")
    }

    /// 11 nov (reconstitué d'après l'audit) : fragment 22:54 → 23:24, réveil > 3 h, nuit
    /// 02:35 → 06:35 (3,75 h dormies). Somme des épisodes nocturnes : 4,25 h, coucher 22:54.
    @MainActor
    func testSleepNight11NovEveningFragmentIsAdded() {
        let samples = [
            Self.w(.asleepCore, "2026-11-10 22:54", "2026-11-10 23:24"),
            Self.w(.asleepCore, "2026-11-11 02:35", "2026-11-11 04:00"),
            Self.w(.awake,      "2026-11-11 04:00", "2026-11-11 04:15"),
            Self.w(.asleepREM,  "2026-11-11 04:15", "2026-11-11 06:35"),
        ]
        assertNight(main(samples, day: "2026-11-11"), hours: 4.25, bed: "2026-11-10 22:54", wake: "2026-11-11 06:35")
        XCTAssertEqual(HealthKitService.sleepEpisodes(samples).count, 2)
    }

    /// 9 nov (reconstitué) : fin de la nuit tardive du 8 (→ 13:46) dans la plage lue mais rattachée
    /// au 8 ; fragment 23:02 → 23:20 le 8 au soir + nuit 02:51 → 10:44 (7,22 h). Le 9 = 7,52 h.
    @MainActor
    func testSleepNight9NovKeepsFragmentAndExcludesPreviousLateMorning() {
        let samples = [
            Self.w(.asleepCore, "2026-11-08 02:41", "2026-11-08 13:46"),   // nuit du 8 (non comptée le 9)
            Self.w(.asleepCore, "2026-11-08 23:02", "2026-11-08 23:20"),   // fragment
            Self.w(.asleepCore, "2026-11-09 02:51", "2026-11-09 06:00"),
            Self.w(.awake,      "2026-11-09 06:00", "2026-11-09 06:40"),
            Self.w(.asleepREM,  "2026-11-09 06:40", "2026-11-09 10:44"),
        ]
        assertNight(main(samples, day: "2026-11-09"), hours: 7.52, bed: "2026-11-08 23:02", wake: "2026-11-09 10:44")
        assertNight(main(samples, day: "2026-11-08"), hours: 11.083, bed: "2026-11-08 02:41", wake: "2026-11-08 13:46")
    }

    /// Synchro pendant le sommeil puis plus tard : la règle est sans état, la relecture plus tard
    /// donne la nuit complète (le blocage éventuel est côté stockage, pas côté lecture).
    @MainActor
    func testSleepLaterReadGivesTheFullNight() {
        let full = [Self.w(.asleepCore, "2026-11-08 02:41", "2026-11-08 13:46")]
        let at1205 = [Self.w(.asleepCore, "2026-11-08 02:41", "2026-11-08 12:05")]   // vu à 12:05
        assertNight(main(at1205, day: "2026-11-08"), hours: 9.4, bed: "2026-11-08 02:41", wake: "2026-11-08 12:05")
        assertNight(main(full, day: "2026-11-08"), hours: 11.083, bed: "2026-11-08 02:41", wake: "2026-11-08 13:46")
    }

    @MainActor
    func testSleepAfternoonNapIsSeparateWhenGapExceeds3h() {
        let samples = [
            Self.w(.asleepCore, "2026-10-01 23:00", "2026-10-02 07:00"),
            Self.w(.asleepCore, "2026-10-02 14:00", "2026-10-02 15:00"),   // sieste, écart 7 h
        ]
        assertNight(main(samples, day: "2026-10-02"), hours: 8, bed: "2026-10-01 23:00", wake: "2026-10-02 07:00")
        XCTAssertEqual(HealthKitService.sleepEpisodes(samples).count, 2)
    }

    @MainActor
    func testSleepGapUnder3hStaysInTheSameEpisode() {
        let samples = [
            Self.w(.asleepCore, "2026-10-01 23:00", "2026-10-02 02:00"),
            Self.w(.asleepCore, "2026-10-02 03:30", "2026-10-02 07:00"),   // réveil 1 h 30
        ]
        assertNight(main(samples, day: "2026-10-02"), hours: 6.5, bed: "2026-10-01 23:00", wake: "2026-10-02 07:00")
    }

    @MainActor
    func testSleepUnionInsideTheRetainedSource() {
        // Phases + « endormi sans phase » qui les recouvre + doublon, même source : 7 h, pas 14.
        let samples = [
            Self.w(.asleepCore, "2026-10-17 00:00", "2026-10-17 03:00"),
            Self.w(.asleepDeep, "2026-10-17 03:00", "2026-10-17 05:00"),
            Self.w(.asleepREM,  "2026-10-17 05:00", "2026-10-17 07:00"),
            Self.w(.asleepUnspecified, "2026-10-17 00:00", "2026-10-17 07:00"),
            Self.w(.asleepREM,  "2026-10-17 05:00", "2026-10-17 07:00"),
            Self.w(.inBed,      "2026-10-16 23:30", "2026-10-17 07:30"),
        ]
        assertNight(main(samples, day: "2026-10-17"), hours: 7, bed: "2026-10-17 00:00", wake: "2026-10-17 07:00")
    }

    @MainActor
    func testSleepWithoutWatchPicksLongestSourceNeverAddsThem() {
        let samples = [
            Self.app(.asleepUnspecified, "2026-10-10 00:00", "2026-10-10 06:00", id: "app.a"),
            Self.app(.asleepUnspecified, "2026-10-10 00:30", "2026-10-10 07:30", id: "app.b"),
        ]
        assertNight(main(samples, day: "2026-10-10"), hours: 7, bed: "2026-10-10 00:30", wake: "2026-10-10 07:30")
    }

    @MainActor
    func testSleepEpisodeEndingPreviousDayIsNotCountedAndEmptyIsNil() {
        let previousNap = [Self.w(.asleepCore, "2026-10-09 13:00", "2026-10-09 14:00")]
        XCTAssertNil(main(previousNap, day: "2026-10-10"))
        XCTAssertNil(main([Self.w(.inBed, "2026-10-10 00:00", "2026-10-10 07:00")], day: "2026-10-10"))
        XCTAssertNil(main([], day: "2026-10-10"))
    }

    // MARK: - Onglet Journal (lot 7) : /api/health/journal (extrait de la réponse réelle du 2026-12-07)

    func testHealthJournalDecodesServerTexts() throws {
        let json = #"""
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
        let j = try APIService.decoder.decode(HealthJournal.self, from: Data(json.utf8))
        let tiles = try XCTUnwrap(j.tiles.value)
        XCTAssertEqual(tiles.items[0].valueText, "6 h 37")
        XCTAssertEqual(tiles.items[0].deltaText, "−22 min")
        XCTAssertEqual(tiles.items[0].indicatorKey, "sleep_hours")
        XCTAssertNil(tiles.items[1].valueText)
        XCTAssertEqual(tiles.items[1].reasonText, "Pas assez de mesures (10/14 jours)")
        let day = try XCTUnwrap(j.days.value?.items.first)
        XCTAssertEqual(day.summaryText, "8 h 06 · HRV 63 · FC 68 · 20 498 pas")
        XCTAssertEqual(day.badges.map(\.text), ["Apple Santé", "Nutrition estimée"])
        XCTAssertTrue(day.editable)
        XCTAssertEqual(j.body.value?.items.first?.reasonText, "Pas assez de mesures sur 30 jours (1/2)")
        XCTAssertEqual(j.note, "Les jours incomplets de la dernière semaine se complètent seuls.")
    }

    func testHealthJournalSectionFailureSparesOthers() throws {
        let json = #"""
        {"date":"2026-12-07","tiles":{"error":"tiles_unavailable","reason":"down"},
         "days":{"data":{"items":[]}},"body":{"error":"body_unavailable","reason":"down"}}
        """#
        let j = try APIService.decoder.decode(HealthJournal.self, from: Data(json.utf8))
        guard case .unavailable(let error, let reason) = j.tiles else { return XCTFail("tiles devrait être indisponible") }
        XCTAssertEqual(error, "tiles_unavailable")
        XCTAssertEqual(reason, "down")
        XCTAssertNotNil(j.days.value)
        XCTAssertNil(j.body.value)
        XCTAssertNil(j.note)
    }

    // MARK: - Fiche récupération ouverte depuis le Journal (lot 7) : relit le jour demandé

    @MainActor
    func testRecoverySheetEditsPastDayFromReloadedLog() throws {
        let log = try JSONDecoder().decode([RecoveryEntry].self, from: Data(#"""
        [{"date":"2026-12-07","hrv":40},{"date":"2026-12-05","hrv":37,"sleep_hours":6.0}]
        """#.utf8))
        // Jour passé avec ligne : c'est elle qui préremplit la feuille.
        let e = try XCTUnwrap(LogRecoverySheet.entry(for: "2026-12-05", in: log))
        XCTAssertEqual(e.hrv, 37)
        XCTAssertEqual(e.sleepHours, 6.0)
        // La feuille se place sur ce jour (jamais sur aujourd'hui par défaut).
        let day = try XCTUnwrap(LogRecoverySheet.day("2026-12-05"))
        XCTAssertEqual(Calendar.current.dateComponents([.year, .month, .day], from: day),
                       DateComponents(year: 2026, month: 12, day: 5))
    }

    @MainActor
    func testRecoverySheetDayWithoutRowIsEmpty() throws {
        let log = try JSONDecoder().decode([RecoveryEntry].self, from: Data(#"[{"date":"2026-12-07","hrv":40}]"#.utf8))
        // Aucune ligne ce jour-là : feuille vide (aucune autre journée ne la préremplit).
        XCTAssertNil(LogRecoverySheet.entry(for: "2026-12-06", in: log))
        XCTAssertNotNil(LogRecoverySheet.day("2026-12-06"))
        XCTAssertNil(LogRecoverySheet.day("06/12/2026"))
    }

    // MARK: - Fiche récupération : seuls les champs HealthKit modifiés sont déclarés (manual_fields)

    @MainActor
    func testRecoverySheetDeclaresOnlyEditedHealthKitFields() {
        let baseline = ["hrv": "26", "resting_hr": "77", "sleep_hours": "7.1", "steps": "416",
                        "bedtime": "22:10", "wake_time": "05:39", "hr_evening": ""]
        // Rien touché : aucun champ déclaré (la synchro garde la main, précision complète).
        XCTAssertEqual(LogRecoverySheet.editedHKFields(current: baseline, baseline: baseline), [])
        // HRV et coucher modifiés, FC soir saisie (vide au départ).
        var current = baseline
        current["hrv"] = "31"; current["bedtime"] = "22:30"; current["hr_evening"] = "58"
        XCTAssertEqual(LogRecoverySheet.editedHKFields(current: current, baseline: baseline), ["hrv", "bedtime", "hr_evening"])
        // Champ vidé : rien à déclarer (pas de valeur saisie).
        current = baseline; current["resting_hr"] = ""
        XCTAssertEqual(LogRecoverySheet.editedHKFields(current: current, baseline: baseline), [])
        // Pré-remplissage pas encore arrivé (baseline vide) : une valeur présente compte comme saisie.
        XCTAssertEqual(LogRecoverySheet.editedHKFields(current: ["hrv": "40"], baseline: [:]), ["hrv"])
    }

    @MainActor
    /// Payload réel de /api/insights/correlations (V3, prod 2026-12-07, tronqué à 2 corrélations).
    func testCorrelationsV3PayloadDecodes() throws {
        let data = try JSONDecoder().decode(CorrelationsData.self, from: Data(correlationsV3JSON.utf8))
        XCTAssertEqual(data.catalogueSize, 27)
        let c = try XCTUnwrap(data.correlations.first)
        XCTAssertFalse(c.isConfirmed)
        XCTAssertEqual(c.sentence, "Piste : quand ton énergie du matin est sous 6/10, ton volume de séance semble plus bas : 18 308 lbs contre 23 445 lbs. À confirmer.")
        XCTAssertEqual(c.groups.low.valueText, "18 308 lbs")
        XCTAssertEqual(c.metaText, "113 jours · corrélation faible")
        XCTAssertEqual(c.filterDomains, ["récupération", "entraînement"])
        XCTAssertEqual(data.filters.map(\.label), ["Toutes", "Sommeil", "Récupération", "Entraînement", "Nutrition"])
        XCTAssertNil(data.filters.first?.key)
        XCTAssertEqual(data.sections.map(\.title), ["Confirmées", "Pistes à surveiller"])
        XCTAssertEqual(data.howToRead.title, "Comment lire ces résultats")
        // Filtre : seulement les paires qui portent ce domaine ; nil = toutes.
        XCTAssertEqual(data.items(section: "piste", filter: nil).count, 2)
        XCTAssertEqual(data.items(section: "piste", filter: "nutrition").count, 0)
        XCTAssertEqual(data.items(section: "confirmed", filter: nil).count, 0)
    }

    /// Payload réel de /api/health/indicator/hrv?days=7 (prod 2026-12-07) ; sections en erreur isolées.
    func testHealthIndicatorPayloadDecodes() throws {
        let ind = try APIService.decoder.decode(HealthIndicator.self, from: Data(healthIndicatorJSON.utf8))
        XCTAssertEqual(ind.key, "hrv")
        XCTAssertEqual(ind.days, 7)
        XCTAssertEqual(ind.today.valueText, "58 ms")
        XCTAssertNil(ind.deltaText)                                    // dans la normale : pas d'écart
        XCTAssertEqual(ind.chart.series.count, 7)
        XCTAssertEqual(ind.stats.map(\.label), ["Ta normale", "Moyenne 7 j", "Jours sous ta normale (7 j)"])
        XCTAssertNotNil(ind.advice.value)
        XCTAssertEqual(ind.drivers?.value?.title, "Ce qui fait bouger ta HRV")

        var broken = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(healthIndicatorJSON.utf8)) as? [String: Any])
        broken["drivers"] = ["error": "drivers_unavailable", "reason": "down"]
        var today = try XCTUnwrap(broken["today"] as? [String: Any])
        today["delta_text"] = "14 ms sous ta normale"
        broken["today"] = today
        let b = try APIService.decoder.decode(HealthIndicator.self,
                                              from: JSONSerialization.data(withJSONObject: broken))
        XCTAssertEqual(b.deltaText, "14 ms sous ta normale")
        guard case .unavailable(let err, let reason)? = b.drivers else { return XCTFail("drivers attendu en erreur") }
        XCTAssertEqual(err, "drivers_unavailable"); XCTAssertEqual(reason, "down")
        XCTAssertNotNil(b.advice.value)                                // une panne n'efface pas le reste
    }

    /// Payload réel de /api/health/indicator/readiness?days=7 (prod 2026-12-07, lot 6i) : composants décodés ;
    /// un autre indicateur (sans clé components) → nil, pas une section en erreur.
    func testReadinessIndicatorComponentsDecode() throws {
        let ind = try APIService.decoder.decode(HealthIndicator.self, from: Data(readinessIndicatorJSON.utf8))
        XCTAssertEqual(ind.key, "readiness")
        XCTAssertEqual(ind.today.valueText, "79")
        let items = try XCTUnwrap(ind.components?.value?.items)
        XCTAssertEqual(items.count, 10)
        XCTAssertEqual(items.first?.side, "weighs")
        XCTAssertEqual(items.first?.text, "Ressenti 7/10, au-dessus de ta normale (2–5/10) : −4,8 pts")
        XCTAssertNotNil(ind.drivers)                                      // payload d'avant : drivers présent
        var noDrivers = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(readinessIndicatorJSON.utf8)) as? [String: Any])
        noDrivers.removeValue(forKey: "drivers")                          // serveur actuel (lot 6) : drivers absent
        let r = try APIService.decoder.decode(HealthIndicator.self, from: JSONSerialization.data(withJSONObject: noDrivers))
        XCTAssertNil(r.drivers)                                           // section masquée, pas « indisponible »
        XCTAssertNotNil(r.components)
        let hrv = try APIService.decoder.decode(HealthIndicator.self, from: Data(healthIndicatorJSON.utf8))
        XCTAssertNil(hrv.components)
    }

    /// Cache V2 (sans textes serveur) : ne se décode plus → jamais affiché comme V3.
    func testCorrelationsV2CacheRejected() {
        XCTAssertThrowsError(try JSONDecoder().decode(CorrelationsData.self, from: Data(correlationsV2JSON.utf8)))
    }

    func testRecoverySheetSendsHealthKitFilledFieldsWithoutDeclaringThem() {
        // « Remplir depuis Apple Santé » : la référence devient la valeur remplie.
        let filled = ["steps": "9876", "active_energy": "612", "hr_evening": "", "hrv": "41"]
        // Logger sans retouche : pas et énergie active ENVOYÉS, aucun champ déclaré manuel ;
        // FC soir vide (rien à envoyer) ; HRV non remplie par HealthKit → non envoyée.
        var r = LogRecoverySheet.hkFieldsToSend(current: filled, baseline: filled,
                                                filledFromHK: ["steps", "active_energy", "hr_evening"])
        XCTAssertEqual(r.send, ["steps", "active_energy"])
        XCTAssertEqual(r.manual, [])
        // Retouche des pas après le remplissage : envoyés ET déclarés manuels.
        var current = filled; current["steps"] = "10000"
        r = LogRecoverySheet.hkFieldsToSend(current: current, baseline: filled,
                                            filledFromHK: ["steps", "active_energy"])
        XCTAssertEqual(r.send, ["steps", "active_energy"])
        XCTAssertEqual(r.manual, ["steps"])
        // Sans remplissage : comportement inchangé (seuls les champs modifiés partent).
        r = LogRecoverySheet.hkFieldsToSend(current: current, baseline: filled, filledFromHK: [])
        XCTAssertEqual(r.send, ["steps"])
        XCTAssertEqual(r.manual, ["steps"])
    }

    // MARK: - Build 3a : readiness rechargée après check-in, séance, tirer-pour-rafraîchir

    @MainActor
    func testAnalyticsReloadWhenForcedEvenIfAlreadyLoadedToday() {
        XCTAssertFalse(DashboardViewModel.shouldLoadAnalytics(forced: false, loadedDate: "2026-11-23", today: "2026-11-23"))
        XCTAssertTrue(DashboardViewModel.shouldLoadAnalytics(forced: true, loadedDate: "2026-11-23", today: "2026-11-23"))
        XCTAssertTrue(DashboardViewModel.shouldLoadAnalytics(forced: false, loadedDate: "2026-11-22", today: "2026-11-23"))
        XCTAssertTrue(DashboardViewModel.shouldLoadAnalytics(forced: false, loadedDate: "", today: "2026-11-23"))
    }

    func testRecoveryLoggedNotificationName() {
        XCTAssertEqual(Notification.Name.recoveryLogged.rawValue, "trainingos.recoveryLogged")
    }

    // MARK: - Build 3c : invitation au check-in seulement sans score

    @MainActor
    func testHeroAsksForCheckInOnlyWhenReadinessHasNoScore() throws {
        let scored = try XCTUnwrap(try healthToday().recovery.value)               // score 86
        let none: [String: Any] = ["score": NSNull(), "verdict": NSNull(), "weighs": [Any](), "holds": [Any](),
                                   "reason": "no_core_signal", "text": "Pas de HRV… fais ton check-in."]
        let empty = try XCTUnwrap(try healthToday { $0["recovery"] = ["data": none] }.recovery.value)
        XCTAssertTrue(DashboardHeroState.needsCheckIn(empty))
        XCTAssertFalse(DashboardHeroState.needsCheckIn(scored))
        XCTAssertFalse(DashboardHeroState.needsCheckIn(nil))   // chargement / erreur : pas d'invitation
    }

    // MARK: - Build 8 : tuile Entraînement = règle de la streak ; build 5 : grille sans trou

    @MainActor
    func testTrainingTileFollowsStreakRule() throws {
        let json = #"{"weekly_target":5,"weekly_streak_current":3,"weekly_streak_best":13,"week_at_risk":false,"current_week":{"week_start":"2026-11-23","days_active":2,"success":null},"weeks":[]}"#
        let streak = try JSONDecoder().decode(StreakResponse.self, from: Data(json.utf8))
        XCTAssertEqual(DashboardDomainGrid.trainingValue(streak), "2 / 5 jours actifs")
        XCTAssertEqual(DashboardDomainGrid.trainingValue(nil), "—")
    }

    @MainActor
    func testCardioColumnOnlyWhenSomethingToShow() {
        XCTAssertFalse(DashboardView.showsCardioColumn(hasCardio: false, hasError: false))
        XCTAssertTrue(DashboardView.showsCardioColumn(hasCardio: true, hasError: false))
        XCTAssertTrue(DashboardView.showsCardioColumn(hasCardio: false, hasError: true))
    }

    // MARK: - Build 9 : chaque information une seule fois

    /// Lot 5g : case Récupération = textes serveur de la normale HRV, plus de « HRV 7 j » calculé.
    @MainActor
    func testRecoveryTileShowsServerHRVTexts() throws {
        let json = #"{"key":"hrv","name":"HRV","unit":"ms","status":"within","tone":"neutral","status_text":"Dans ta normale","value_text":"58 ms","normal_text":null,"band_text":"normale 29–64 ms","value":58,"low":29,"high":64,"scale_min":null,"scale_max":null}"#
        let hrv = try JSONDecoder().decode(HealthNormalItem.self, from: Data(json.utf8))
        XCTAssertEqual(DashboardDomainGrid.recoveryValue(hrv), "HRV 58 ms")
        XCTAssertEqual(DashboardDomainGrid.recoverySubtext(hrv), "Dans ta normale")
        XCTAssertEqual(DashboardDomainGrid.recoveryValue(nil), "HRV —")
        XCTAssertEqual(DashboardDomainGrid.recoverySubtext(nil), "—")
    }

    @MainActor
    func testDashboardAlertSkipsAlertsAlreadyShownByATile() {
        func alert(_ id: String) -> ProactiveAlert {
            ProactiveAlert(id: id, type: "nutrition", severity: "info", title: id, message: "", action: "open_nutrition")
        }
        let alerts = [alert("no_log_today"), alert("low_protein")]
        XCTAssertEqual(AlertService.dashboardAlert(from: alerts, dismissed: [], today: "2026-11-23")?.id, "low_protein")
        XCTAssertNil(AlertService.dashboardAlert(from: [alert("no_log_today")], dismissed: [], today: "2026-11-23"))
        XCTAssertNil(AlertService.dashboardAlert(from: alerts, dismissed: ["low_protein_2026-11-23"], today: "2026-11-23"))
    }

    // MARK: - Build 10 : finances masquées par défaut

    @MainActor
    func testFinanceAmountMaskedUntilRevealed() {
        XCTAssertEqual(DashboardDomainGrid.financeText(cents: 123_456, revealed: false), "•••• $")
        XCTAssertNotEqual(DashboardDomainGrid.financeText(cents: 123_456, revealed: true), "•••• $")
        XCTAssertTrue(DashboardDomainGrid.financeText(cents: 123_456, revealed: true).contains("234"))
        XCTAssertEqual(DashboardDomainGrid.financeText(cents: nil, revealed: true), "—")
        XCTAssertEqual(DashboardDomainGrid.financeText(cents: nil, revealed: false), "—")
    }

    // MARK: - Incohérence de planning ≠ panne réseau (incident 23 nov 2026)

    @MainActor
    private func context(schedule: String, date: String = "2026-11-23") throws -> DashboardContextRead {
        let json = """
        {"schema_version":1,"date":"\(date)","active_program_id":"p1","current_program_id":"p1",
         "schedule":\(schedule),"evening_schedule":{},
         "full_program":{"Lundi Push A":{"Bench Press":"4x6"}},
         "session_order":["Lundi Push A"],"exercise_order":{"Lundi Push A":["Bench Press"]},
         "effective_week":{"start":"2026-11-23","end":"2026-12-06","days":[]}}
        """
        return try JSONDecoder().decode(DashboardContextRead.self, from: Data(json.utf8))
    }

    @MainActor
    func testPlanningCitingSessionsOutsideActiveProgramIsPlanningMismatch() throws {
        // 23 nov : « Hiver 2027 » actif (1 séance), planning resté sur GymProgramme v4.
        let stale = try context(schedule: #"{"Lun":"Lundi AM — Push A","Mar":"Repos"}"#)
        XCTAssertThrowsError(try stale.validate(date: "2026-11-23")) { error in
            XCTAssertEqual(error as? DashboardContextError, .planningMismatch)
            XCTAssertNil(error as? URLError)                       // plus jamais -1017
        }
        XCTAssertNoThrow(try context(schedule: #"{"Lun":"Lundi Push A","Mar":"Repos"}"#).validate(date: "2026-11-23"))
        XCTAssertThrowsError(try context(schedule: "{}", date: "2026-11-22").validate(date: "2026-11-23")) { error in
            XCTAssertEqual(error as? DashboardContextError, .incompatible)
        }
    }

    @MainActor
    func testDashboardErrorMessagesAreReadableFrench() {
        XCTAssertEqual(APILoadingState.message(for: DashboardContextError.planningMismatch),
                       "Ton planning ne correspond pas au programme actif.")
        XCTAssertEqual(APILoadingState.message(for: URLError(.notConnectedToInternet)), "Pas de connexion internet.")
        XCTAssertEqual(APILoadingState.message(for: URLError(.cannotParseResponse)), "Réponse du serveur illisible — réessaie.")
        let generic = APILoadingState.message(for: URLError(.unknown))
        XCTAssertFalse(generic.contains("operation"))                 // jamais le texte système anglais
        XCTAssertEqual(generic, "Une erreur est survenue — réessaie.")
    }

    @MainActor
    func testNoActiveProgramIsAnExplicitStateNotAnOutage() {
        func body(_ s: String) -> Data { Data(s.utf8) }
        XCTAssertEqual(DashboardContextError.fromContextResponse(status: 409, body: body(#"{"error":"no_active_program"}"#)), .noActiveProgram)
        XCTAssertEqual(DashboardContextError.fromContextResponse(status: 404, body: body(#"{"error":"active_program_not_found"}"#)), .noActiveProgram)
        XCTAssertNil(DashboardContextError.fromContextResponse(status: 503, body: body(#"{"error":"dashboard_context_unavailable"}"#)))
        XCTAssertNil(DashboardContextError.fromContextResponse(status: 409, body: body("pas du json")))
        XCTAssertEqual(DashboardView.fullPageTitle(.noActiveProgram), "Aucun programme actif")
        XCTAssertEqual(DashboardView.fullPageTitle(.planningMismatch), "Planning à mettre à jour")
        XCTAssertEqual(DashboardView.fullPageTitle(nil), "Connexion impossible")
        XCTAssertEqual(APILoadingState.message(for: DashboardContextError.noActiveProgram), "Aucun programme actif.")
    }

    // MARK: - Photo de profil (build 6c)

    func testUserProfileReadsPhotoURLAndIgnoresLegacyBase64() throws {
        let json = Data(#"{"name":"Vince","photo_url":"https://x.co/profile-photos/user_1/a.jpg","photo_b64":"data:image/jpeg;base64,/9j/AAAA"}"#.utf8)
        let profile = try JSONDecoder().decode(UserProfile.self, from: json)
        XCTAssertEqual(profile.photoUrl, "https://x.co/profile-photos/user_1/a.jpg")
        let withoutPhoto = try JSONDecoder().decode(UserProfile.self, from: Data(#"{"name":"Vince","photo_b64":null}"#.utf8))
        XCTAssertNil(withoutPhoto.photoUrl)
    }

    @MainActor
    func testProfileAvatarCacheServesStoredImageWithoutNetwork() async {
        // Hôte .invalid : un accès réseau échouerait → load() rendrait nil.
        let url = URL(string: "https://avatar.invalid/user_1/\(UUID().uuidString).jpg")!
        XCTAssertNil(ProfileAvatarCache.cached(url))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }
        ProfileAvatarCache.store(image, for: url)
        XCTAssertTrue(ProfileAvatarCache.cached(url) === image)
        let loaded = await ProfileAvatarCache.load(url)
        XCTAssertTrue(loaded === image)
    }

    func testAvatarJPEGShrinks4000x3000ToAtMost512PixelsUnder150KB() throws {
        let data = try XCTUnwrap(Self.photoLike(width: 4000, height: 3000).avatarJPEG())
        let decoded = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(decoded.width, 512)
        XCTAssertEqual(decoded.height, 384)
        XCTAssertLessThan(data.count, 150 * 1024)
        // Format envoyé : sous la limite serveur de 800 000 caractères (routes/profile.py).
        XCTAssertLessThan(("data:image/jpeg;base64," + data.base64EncodedString()).count, 800_000)
    }

    func testAvatarJPEGAppliesEXIFOrientation() throws {
        let landscape = try XCTUnwrap(Self.photoLike(width: 4000, height: 3000).cgImage)
        let portrait = UIImage(cgImage: landscape, scale: 1, orientation: .right)  // photo prise en portrait
        let decoded = try XCTUnwrap(UIImage(data: XCTUnwrap(portrait.avatarJPEG()))?.cgImage)
        XCTAssertEqual(decoded.width, 384)
        XCTAssertEqual(decoded.height, 512)
    }

    func testAvatarJPEGNeverUpscalesSmallImages() throws {
        let decoded = try XCTUnwrap(UIImage(data: XCTUnwrap(Self.photoLike(width: 200, height: 100).avatarJPEG()))?.cgImage)
        XCTAssertEqual(decoded.width, 200)
        XCTAssertEqual(decoded.height, 100)
    }

    /// Image en pixels (scale 1) avec dégradés + motifs, plus réaliste qu'un aplat.
    private static func photoLike(width: Int, height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            let colors = [UIColor.systemOrange.cgColor, UIColor.systemIndigo.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
            for i in stride(from: 0, to: width, by: 97) {
                UIColor(white: CGFloat(i % 7) / 7, alpha: 0.5).setFill()
                ctx.fill(CGRect(x: i, y: (i * 13) % height, width: 60, height: 60))
            }
        }
    }

    @MainActor
    func testProfileAvatarCacheLoadFailureReturnsNil() async {
        let url = URL(string: "https://avatar.invalid/user_1/\(UUID().uuidString).jpg")!
        let loaded = await ProfileAvatarCache.load(url)
        XCTAssertNil(loaded)
        XCTAssertNil(ProfileAvatarCache.cached(url))
    }

    // MARK: - SeanceData

    func testSeanceDataDecoding() throws {
        let json = Fixtures.seanceDataJSON(
            today: "Push A",
            todayDate: "2026-03-15",
            exerciseName: "Bench Press"
        )
        let decoded = try JSONDecoder().decode(SeanceData.self, from: json)
        XCTAssertEqual(decoded.today, "Push A")
        XCTAssertEqual(decoded.todayDate, "2026-03-15")
        XCTAssertFalse(decoded.alreadyLogged)
        XCTAssertEqual(decoded.week, 1)
        XCTAssertNotNil(decoded.fullProgram["Push A"])
    }

    /// L6 : la séance lit SES prescriptions (prescriptions_by_session[today]) ; l'ancienne
    /// clé indexée par nom n'est jamais lue (un même exercice y prend la fourchette d'une autre séance).
    func testPrescriptionsComeFromTodaySessionNeverLegacyKey() throws {
        func payload(_ bySession: String) -> Data {
            Data(#"""
            {"today":"Lundi AM","today_date":"2026-11-24","already_logged":false,"schedule":{},
             "full_program":{"Lundi AM":{"Dips":"3x6-10"},"Vendredi AM":{"Dips":"3x8-12"}},
             "weights":{},"week":1,"inventory_types":{},"exercise_order":{},
             "prescriptions":{"Dips":{"sets":3,"rep_min":8,"rep_max":12}}\#(bySession)}
            """#.utf8)
        }
        let fresh = try JSONDecoder().decode(SeanceData.self, from: payload(#"""
            ,"prescriptions_by_session":{"Lundi AM":{"Dips":{"sets":3,"rep_min":6,"rep_max":10}},
             "Vendredi AM":{"Dips":{"sets":3,"rep_min":8,"rep_max":12}}}
            """#))
        XCTAssertEqual(fresh.prescriptions?["Dips"]?.repMin, 6)
        XCTAssertEqual(fresh.prescriptions?["Dips"]?.repMax, 10)
        let legacyOnly = try JSONDecoder().decode(SeanceData.self, from: payload(""))
        XCTAssertNil(legacyOnly.prescriptions, "Sans la nouvelle clé : pas de prescription, la carte utilise le schéma")
    }

    /// Build 3 : exercise_meta[today] (repos de séance, bonus) ; repos vide → bibliothèque ; 0 conservé.
    func testExerciseMetaOfTodayAndEffectiveRest() throws {
        let json = Data(#"""
        {"today":"Lundi Push A","today_date":"2026-11-24","already_logged":false,"schedule":{},
         "full_program":{"Lundi Push A":{"Bench Press":"3x5-8","Incline Cable Fly":"2x12-15"}},
         "weights":{},"week":1,"inventory_types":{},"exercise_order":{},
         "exercise_meta":{"Lundi Push A":{
            "Bench Press":{"rest_seconds":180,"target_rir_min":2,"target_rir_max":2,"is_optional":false},
            "Incline Cable Fly":{"rest_seconds":null,"target_rir_min":null,"target_rir_max":null,"is_optional":true}},
          "Jeudi Push B":{"Bench Press":{"rest_seconds":90,"is_optional":true}}}}
        """#.utf8)
        let d = try JSONDecoder().decode(SeanceData.self, from: json)
        XCTAssertEqual(d.exerciseMeta["Bench Press"]?.restSeconds, 180, "valeurs de LA séance du jour")
        XCTAssertEqual(d.exerciseMeta["Bench Press"]?.isOptional, false)
        XCTAssertEqual(d.exerciseMeta["Incline Cable Fly"]?.isOptional, true)
        XCTAssertEqual(ProgramExerciseMeta.effectiveRest(session: 180, library: 120), 180)
        XCTAssertEqual(ProgramExerciseMeta.effectiveRest(session: nil, library: 60), 60, "selon besoin → bibliothèque")
        XCTAssertEqual(ProgramExerciseMeta.effectiveRest(session: nil, library: 0), 0, "0 = pas de repos, conservé")
        XCTAssertEqual(d.exerciseMeta["Bench Press"]?.rirLabel, "RIR 2")
        XCTAssertEqual(ProgramExerciseMeta(targetRirMin: 1, targetRirMax: 2).rirLabel, "RIR 1–2")
        XCTAssertNil(d.exerciseMeta["Incline Cable Fly"]?.rirLabel, "pas de cible → rien")
    }

    /// Rampe de RIR (affichage) : S1 +1, S2 0, S3+ −1, décharge +2 ; plancher 1 composés, 0 isolation.
    func testRirRampByMesocycleWeek() {
        let bench = ProgramExerciseMeta(targetRirMin: 2, targetRirMax: 2)
        let pullUp = ProgramExerciseMeta(targetRirMin: 1, targetRirMax: 2)
        let raise = ProgramExerciseMeta(targetRirMin: 0, targetRirMax: 1)
        XCTAssertEqual(bench.rirLabel(exercise: "Bench Press", cycle: (1, false)), "S1 · RIR 3")
        XCTAssertEqual(bench.rirLabel(exercise: "Bench Press", cycle: (2, false)), "S2 · RIR 2")
        XCTAssertEqual(bench.rirLabel(exercise: "Bench Press", cycle: (3, false)), "S3 · RIR 1")
        XCTAssertEqual(pullUp.rirLabel(exercise: "Pull-Up", cycle: (4, false)), "S4 · RIR 1", "plancher composé 1")
        XCTAssertEqual(pullUp.rirLabel(exercise: "Barbell Good Morning", cycle: (7, false)), "S7 · RIR 1")
        XCTAssertEqual(pullUp.rirLabel(exercise: "Hack Squat", cycle: (3, false)), "S3 · RIR 0–1", "isolation/autre : plancher 0")
        XCTAssertEqual(raise.rirLabel(exercise: "Cable Lateral Raise", cycle: (3, false)), "S3 · RIR 0")
        XCTAssertEqual(raise.rirLabel(exercise: "Cable Lateral Raise", cycle: (6, true)), "Décharge · RIR 2–3")
        XCTAssertEqual(bench.rirLabel(exercise: "Bench Press", cycle: nil), "RIR 2", "sans mésocycle : prescrit")
        XCTAssertNil(ProgramExerciseMeta().rirLabel(exercise: "Bench Press", cycle: (3, false)), "pas de cible → rien")
    }

    /// Composés identifiés par exercises.id : un renommage garde le plancher ; l'id prime sur le nom.
    func testRirRampCompoundById() throws {
        let renamed = try JSONDecoder().decode(ProgramExerciseMeta.self, from: Data(#"""
        {"target_rir_min":1,"target_rir_max":2,"is_optional":false,
         "exercise_id":"78d5bcfc-2142-4dbd-a432-cf7921cf6c99"}
        """#.utf8))
        XCTAssertEqual(renamed.exerciseId, "78d5bcfc-2142-4dbd-a432-cf7921cf6c99")
        XCTAssertEqual(renamed.rirLabel(exercise: "Barbell Bench Press (renommé)", cycle: (3, false)), "S3 · RIR 1",
                       "Bench Press renommé : même id → plancher 1")
        let other = ProgramExerciseMeta(targetRirMin: 1, targetRirMax: 2, exerciseId: "autre-id")
        XCTAssertEqual(other.rirLabel(exercise: "Bench Press", cycle: (3, false)), "S3 · RIR 0–1",
                       "id présent et non composé : le nom ne compte pas")
        let row = try XCTUnwrap(ProgramRow(json: ["id": "r", "exercise": "Squat renommé", "scheme": "3x5",
                                                  "target_rir_min": 1, "target_rir_max": 1,
                                                  "exercise_id": "3b4b4a2f-4bf3-4526-bbaa-e4af98c0884a"]))
        XCTAssertEqual(row.summary(cycle: (4, false)), "3 × 5 · S4 · RIR 1")
    }

    /// Incident 2026-11-24 : Structure écrit le planning DU programme consulté, jamais l'actif.
    func testScheduleEndpointTargetsConsultedProgram() {
        XCTAssertEqual(APIService.scheduleEndpoint("/api/morning_schedule", programId: "7ddfa7a6-297b"),
                       "/api/morning_schedule?program_id=7ddfa7a6-297b")
        XCTAssertEqual(APIService.scheduleEndpoint("/api/evening_schedule", programId: "a b"),
                       "/api/evening_schedule?program_id=a%20b")
    }

    /// Décharge active : séries réduites de LA séance du jour ; inactive → rien.
    func testDeloadSetsBySessionOnlyWhenActive() throws {
        func report(active: Bool) throws -> DeloadReport {
            try JSONDecoder().decode(DeloadReport.self, from: Data("""
            {"deload_actif": \(active), "recommande": false, "poids_deload": {"Back Squat": 180},
             "deload_prescription": {"Back Squat": {"poids_deload": 180,
                "sets_by_session": {"Mercredi Legs A": {"sets_normaux": 3, "sets_deload": 2},
                                    "Samedi Legs B": {"sets_normaux": 3, "sets_deload": 1,
                                                      "annonce": "Décharge : 1 série au lieu de 3"}}}}}
            """.utf8))
        }
        let active = try report(active: true).activeDeloadSets(session: "Samedi Legs B")
        XCTAssertEqual(active.mapValues(\.sets_deload), ["Back Squat": 1])
        XCTAssertEqual(active["Back Squat"]?.annonce, "Décharge : 1 série au lieu de 3")
        XCTAssertEqual(try report(active: false).activeDeloadSets(session: "Samedi Legs B"), [:])
        let p = ExercisePrescription.deload(sets: 1, base: nil, scheme: "3x6-8", note: active["Back Squat"]?.annonce)
        XCTAssertEqual(p?.label, "1×6–8")
        XCTAssertEqual(p?.note, "Décharge : 1 série au lieu de 3", "la carte affiche l'annonce serveur")
        XCTAssertNil(ExercisePrescription.deload(sets: 1, base: nil, scheme: "1xmax"), "fourchette inconnue → rien")
    }

    /// Build 13 : ordre de la page selon le moment — l'état prime sur l'heure.
    func testDashboardLayoutByMoment() {
        func order(_ h: Int, am: Bool = true, amDone: Bool = false, pm: Bool = false, pmDone: Bool = false) -> [DashboardSection] {
            DashboardLayout.sections(hour: h, amPlanned: am, amDone: amDone, pmPlanned: pm, pmDone: pmDone)
        }
        // Matin avant séance : action avant commentaire.
        XCTAssertEqual(order(9), [.alert, .today, .coach, .moodPrompt, .grid, .actions, .extras, .budget])
        // 19 h, séance pas faite : reste « avant séance » jusqu'à 20 h.
        XCTAssertEqual(DashboardLayout.moment(hour: 19, amPlanned: true, amDone: false), .beforeSession)
        XCTAssertEqual(order(19).prefix(2), [.alert, .today])
        // Jour de repos : jamais « avant séance » ; le soir commence à 18 h.
        XCTAssertEqual(DashboardLayout.moment(hour: 10, amPlanned: false, amDone: false), .afterSession)
        XCTAssertEqual(DashboardLayout.moment(hour: 18, amPlanned: false, amDone: false), .evening)
        // Aucune PM planifiée, séance faite : récap juste sous le hero, avant l'alerte (après séance et soir).
        XCTAssertEqual(order(18, amDone: true), [.today, .alert, .grid, .actions, .coach, .extras, .budget])
        XCTAssertEqual(order(14, amDone: true).prefix(2), [.today, .alert])
        // Repos le soir : séance non supposée en tête.
        XCTAssertEqual(order(18, am: false), [.alert, .grid, .actions, .coach, .today, .extras, .budget])
        // PM planifiée (ou ajoutée en cours de journée) et non faite à 18 h 30 → 2e (juste sous le hero).
        XCTAssertEqual(order(18, amDone: true, pm: true).prefix(2), [.alert, .today])
        // PM faite → récap de la journée en tête.
        XCTAssertEqual(order(18, amDone: true, pm: true, pmDone: true).first, .today)
        // Veille : routine sommeil puis séance de demain ; PM non faite → en tête.
        XCTAssertEqual(Array(order(21, amDone: true).prefix(3)), [.alert, .sleep, .tomorrow])
        XCTAssertEqual(order(21, amDone: true, pm: true).prefix(2), [.alert, .today])
        XCTAssertFalse(order(21, amDone: true).contains(.today), "veille sans PM : la séance de demain seule")
        XCTAssertEqual(order(21, amDone: true).filter { $0 == .tomorrow }.count, 1)
    }

    /// Soir vide = aucune séance du soir (24 nov 2026) : ni séance 2 (Dashboard, Séance),
    /// ni hero « (suite) » (Programme). Seuls une PM planifiée ou des exos poussés en créent une.
    func testNoEveningSessionWhenEveningScheduleEmpty() {
        XCTAssertFalse(DashboardData.isSecondSessionPending(hasEveningSession: false, pushedCount: 0, completed: false))
        XCTAssertTrue(DashboardData.isSecondSessionPending(hasEveningSession: true, pushedCount: 0, completed: false))
        XCTAssertTrue(DashboardData.isSecondSessionPending(hasEveningSession: false, pushedCount: 2, completed: false))
        XCTAssertFalse(DashboardData.isSecondSessionPending(hasEveningSession: true, pushedCount: 2, completed: true))
    }

    /// Lien profond inconnu (ex. l'ancien « intelligence ») : avertissement nommant le lien,
    /// aucun onglet ; les liens connus routent sans avertir.
    func testUnknownDeepLinkWarnsAndDoesNotRoute() {
        var warned: [String] = []
        XCTAssertNil(DeepLinkRouter.tab(for: "intelligence", warn: { warned.append($0) }))
        XCTAssertEqual(warned, ["intelligence"])
        XCTAssertEqual(DeepLinkRouter.tab(for: "dashboard", warn: { warned.append($0) }), 0)
        XCTAssertEqual(DeepLinkRouter.tab(for: "more", warn: { warned.append($0) }), 4)
        XCTAssertEqual(warned.count, 1)
    }

    // MARK: - SafeString

    func testSafeStringFromString() throws {
        let json = Data("\"foo\"".utf8)
        let s = try JSONDecoder().decode(SafeString.self, from: json)
        XCTAssertEqual(s.value, "foo")
    }

    func testSafeStringFromNull() throws {
        let json = Data("null".utf8)
        let s = try JSONDecoder().decode(SafeString.self, from: json)
        XCTAssertEqual(s.value, "")
    }

    func testSafeStringFromArray() throws {
        let json = Data("[\"a\",\"b\"]".utf8)
        let s = try JSONDecoder().decode(SafeString.self, from: json)
        XCTAssertEqual(s.value, "a, b")
    }

    // MARK: - WeightData

    func testWeightDataDecoding() throws {
        let json = """
        {
            "current_weight": 80.0,
            "last_reps": "5",
            "last_logged": "2026-03-14",
            "history": [
                {"date": "2026-03-14", "weight": 80.0, "reps": "5x5", "1rm": 90.0}
            ]
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(WeightData.self, from: json)
        XCTAssertEqual(decoded.currentWeight, 80.0)
        XCTAssertEqual(decoded.history?.first?.date, "2026-03-14")
        XCTAssertEqual(decoded.history?.first?.oneRM, 90.0)
    }

    // MARK: - PagedResponse

    func testPagedResponseDecoding() throws {
        let json = """
        {
            "items": [],
            "offset": 0,
            "limit": 20,
            "total": 42,
            "has_more": true,
            "next_offset": 20
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PagedResponse<HIITEntry>.self, from: json)
        XCTAssertTrue(decoded.hasMore)
        XCTAssertEqual(decoded.nextOffset, 20)
        XCTAssertEqual(decoded.total, 42)
        XCTAssertTrue(decoded.items.isEmpty)
    }

    func testMoodRPEResponseDecoding() throws {
        let json = Data(#"{"rpe_by_date":{"2026-09-08":7.5,"2026-09-06":8.0}}"#.utf8)
        let decoded = try JSONDecoder().decode(MoodRPEResponse.self, from: json)

        XCTAssertEqual(decoded.rpeByDate["2026-09-08"], 7.5)
        XCTAssertEqual(decoded.rpeByDate["2026-09-06"], 8.0)
    }

    func testMoodRPEHTTPFailureThrows() async {
        // fetchMoodRPE alimente un chart affiché (corrélation Mood × RPE) :
        // un 500 DOIT lever pour que le Loadable surface l'erreur dans
        // SectionErrorView, pas la masquer en "aucune donnée".
        let session = makeMockURLSession(statusCode: 500, data: Data(#"{"error":"unavailable"}"#.utf8))

        do {
            _ = try await APIService.shared.fetchMoodRPE(session: session)
            XCTFail("fetchMoodRPE doit lever sur HTTP 500")
        } catch {
            // OK — erreur remontée au caller.
        }
    }

    // MARK: - Stats cockpit contract

    func testStatsCockpitDecodesCompleteContractAndPreservesCivilDatesAndZero() throws {
        let decoded = try JSONDecoder().decode(StatsCockpitResponse.self, from: statsCockpitJSON())

        XCTAssertEqual(decoded.asOf, "2026-09-30")
        XCTAssertEqual(decoded.progression.baselineWindow.start, "2026-08-02")
        XCTAssertEqual(decoded.progression.recentWindow.end, "2026-09-30")
        XCTAssertEqual(decoded.progression.statusCounts.insufficientData, 1)
        XCTAssertEqual(decoded.progression.comparisons.count, 1)
        XCTAssertEqual(decoded.progression.comparisons[0].status, .improving)
        XCTAssertEqual(decoded.progression.comparisons[0].relativeDelta, 0.1)
        XCTAssertEqual(decoded.progression.comparisons[0].insufficiencyReason, nil)
        XCTAssertEqual(decoded.trainingLoad.summary.tonnage.coverage, .complete)
        XCTAssertEqual(decoded.trainingLoad.summary.tonnage.value, 0.0)
        XCTAssertEqual(decoded.trainingLoad.weekly[0].weekStart, "2026-09-28")
        XCTAssertEqual(decoded.muscles.coverage.unmappedExposureCount, 1)
        XCTAssertEqual(decoded.muscles.workloads[0].lastExposureDate, "2026-09-30")
        XCTAssertEqual(decoded.dataQuality.adapter.knownDeloadExposureCount, 0)
    }

    func testStatsCockpitDecodesAllKnownStatusesReasonsAndCoverage() throws {
        let json = statsCockpitJSON(
            comparison: """
            {"exercise_name":"Squat","tracking_type":"reps","status":"insufficientData","baseline_window":{"start":"2026-08-02","end":"2026-08-31"},"recent_window":{"start":"2026-09-01","end":"2026-09-30"},"baseline_best_e1rm":null,"recent_best_e1rm":null,"absolute_delta":null,"relative_delta":null,"baseline_exposure_count":1,"recent_exposure_count":0,"baseline_used_legacy_fallback":false,"recent_used_legacy_fallback":false,"insufficiency_reason":"insufficientBothWindows"}
            """,
            tonnageCoverage: "unavailable",
            tonnageValue: "null",
            attention: """
            {"kind":"noRecentImprovement","exercise_name":"Squat","observation_window":{"start":"2026-09-01","end":"2026-09-30"},"last_exposure_date":"2026-09-10","days_since_last_exposure":20,"valid_exposure_count":3,"covered_days":21,"latest_best_e1rm":100.0}
            """
        )
        let decoded = try JSONDecoder().decode(StatsCockpitResponse.self, from: json)
        XCTAssertEqual(decoded.progression.comparisons[0].status, .insufficientData)
        XCTAssertEqual(decoded.progression.comparisons[0].insufficiencyReason, .insufficientBothWindows)
        XCTAssertEqual(decoded.progression.attention[0].kind, .noRecentImprovement)
        XCTAssertNil(decoded.trainingLoad.summary.tonnage.value)
        XCTAssertEqual(decoded.trainingLoad.summary.tonnage.coverage, .unavailable)
    }

    func testStatsCockpitPreservesUnknownEnumValues() throws {
        let json = statsCockpitJSON(
            comparison: """
            {"exercise_name":"Bench","tracking_type":"futureTracking","status":"rapidlyImproving","baseline_window":{"start":"2026-08-02","end":"2026-08-31"},"recent_window":{"start":"2026-09-01","end":"2026-09-30"},"baseline_best_e1rm":100.0,"recent_best_e1rm":110.0,"absolute_delta":10.0,"relative_delta":0.1,"baseline_exposure_count":2,"recent_exposure_count":2,"baseline_used_legacy_fallback":false,"recent_used_legacy_fallback":false,"insufficiency_reason":"futureReason"}
            """,
            tonnageCoverage: "futureCoverage"
        )
        let decoded = try JSONDecoder().decode(StatsCockpitResponse.self, from: json)
        XCTAssertEqual(decoded.progression.comparisons[0].status, .unknown("rapidlyImproving"))
        XCTAssertEqual(decoded.progression.comparisons[0].insufficiencyReason, .unknown("futureReason"))
        XCTAssertEqual(decoded.trainingLoad.summary.tonnage.coverage, .unknown("futureCoverage"))
    }

    func testStatsCockpitRejectsMissingRequiredKeyAndInvalidType() throws {
        let complete = String(decoding: statsCockpitJSON(), as: UTF8.self)
        let missing = complete.replacingOccurrences(of: "\"data_quality\":", with: "\"removed_data_quality\":")
        XCTAssertThrowsError(try JSONDecoder().decode(StatsCockpitResponse.self, from: Data(missing.utf8)))

        let invalid = complete.replacingOccurrences(of: "\"comparison_window_days\":30", with: "\"comparison_window_days\":\"30\"")
        XCTAssertThrowsError(try JSONDecoder().decode(StatsCockpitResponse.self, from: Data(invalid.utf8)))
    }

    private func statsCockpitJSON(
        comparison: String = """
        {"exercise_name":"Bench Press","tracking_type":"reps","status":"improving","baseline_window":{"start":"2026-08-02","end":"2026-08-31"},"recent_window":{"start":"2026-09-01","end":"2026-09-30"},"baseline_best_e1rm":100.0,"recent_best_e1rm":110.0,"absolute_delta":10.0,"relative_delta":0.1,"baseline_exposure_count":2,"recent_exposure_count":2,"baseline_used_legacy_fallback":false,"recent_used_legacy_fallback":false,"insufficiency_reason":null}
        """,
        tonnageCoverage: String = "complete",
        tonnageValue: String = "0.0",
        attention: String = ""
    ) -> Data {
        Data("""
        {"as_of":"2026-09-30","progression":{"comparison_window_days":30,"baseline_window":{"start":"2026-08-02","end":"2026-08-31"},"recent_window":{"start":"2026-09-01","end":"2026-09-30"},"status_counts":{"improving":1,"stable":0,"declining":0,"insufficient_data":1},"comparisons":[\(comparison)],"top_movers":[],"top_movers_series":{},"attention":[\(attention)]},"training_load":{"period":{"start":"2026-09-01","end":"2026-09-30"},"summary":{"period":{"start":"2026-09-01","end":"2026-09-30"},"exposure_count":1,"session_count":1,"active_day_count":1,"reps_exposure_count":1,"valid_reps_set_count":1,"tonnage":{"value":\(tonnageValue),"applicable_exposure_count":1,"calculable_exposure_count":1,"coverage":"\(tonnageCoverage)"}},"weekly":[{"week_start":"2026-09-28","week_end":"2026-10-04","covered_window":{"start":"2026-09-28","end":"2026-09-30"},"is_partial":true,"exposure_count":0,"session_count":0,"active_day_count":0,"reps_exposure_count":0,"valid_reps_set_count":0,"tonnage":{"value":null,"applicable_exposure_count":0,"calculable_exposure_count":0,"coverage":"unavailable"}}],"daily":[]},"muscles":{"period":{"start":"2026-09-01","end":"2026-09-30"},"coverage":{"total_exposure_count":1,"mapped_exposure_count":0,"unmapped_exposure_count":1,"reps_exposure_count":1,"mapped_reps_exposure_count":0},"workloads":[{"muscle":"Pectoraux","direct_set_count":0,"indirect_set_count":0,"direct_exposure_count":0,"indirect_exposure_count":0,"session_count":0,"active_day_count":0,"last_exposure_date":"2026-09-30","weekly_effective_sets":0.0}],"previous_period":{"start":"2026-08-02","end":"2026-08-31"},"previous_workloads":[],"current_deload_days_excluded":0,"previous_deload_days_excluded":0,"targets_by_muscle":{"Pectoraux":{"mev_week":8,"mav_week":16,"mrv_week":22}}},"data_quality":{"requested_raw_period":{"start":"2026-08-02","end":"2026-09-30"},"adapter":{"queried_exposure_count":1,"analytics_exposure_count":1,"invalid_row_count":0,"missing_tracking_type_count":0,"missing_muscle_mapping_count":1,"legacy_strength_fallback_count":0,"known_deload_exposure_count":0}}}
        """.utf8)
    }

    private func dashboardJSON(extraFields: String = "") -> Data {
        Data("""
        {
            "today": "Push A",
            "week": 1,
            "today_date": "2026-03-15",
            "schedule": {},
            "sessions": {},
            "goals": {},
            "full_program": {"Push A": {"Bench Press": "4x5-7"}},
            \(extraFields)
            "nutrition_totals": {},
            "profile": {}
        }
        """.utf8)
    }

    // MARK: - WorkoutDNA — fixture prod réelle (guards CodingKeys)

    /// Fixture capturée depuis /api/workout_dna?period=90 (prod authentifiée)
    /// post bascule DNA Fiabilité (lots a→f + iOS lot). Toute CodingKey DNA
    /// manquante (ex: nGaps sans mapping "n_gaps") CASSE ce test au lieu
    /// de l'écran DNA.
    func testWorkoutDNADecodingFromProdFixture() throws {
        let data = Data(dnaProd90dJSON.utf8)
        let dna = try JSONDecoder().decode(WorkoutDNAResponse.self, from: data)

        // Les sous-structs ajoutés par le lot DNA Fiabilité DOIVENT décoder
        // leurs champs requis. Faille historique : nGaps sans mapping
        // "n_gaps" → DecodingError.keyNotFound sur l'écran prod.
        let spacing = try XCTUnwrap(dna.sessionSpacing)
        XCTAssertEqual(spacing.nGaps, 56)
        XCTAssertEqual(spacing.nSessions, 57)
        XCTAssertEqual(spacing.medianDays, 1.0)
        XCTAssertEqual(spacing.excludedDeloadSessions, 5)
        XCTAssertEqual(spacing.insufficientData, false)

        // Autres sections lot DNA Fiabilité — garde contre régression
        // sur leurs CodingKeys snake_case.
        let meta = try XCTUnwrap(dna.muscleDominantsMeta)
        XCTAssertEqual(meta.nSessions, 105)
        XCTAssertFalse(meta.insufficientData)

        let lift = try XCTUnwrap(dna.signatureLifts.first)
        XCTAssertEqual(lift.sessionCount, 17)
        XCTAssertEqual(lift.prEIrmLbs, 203.5)
        XCTAssertEqual(lift.firstDate, "2026-07-31")
        XCTAssertEqual(lift.lastDate, "2026-10-19")

        let muscle = try XCTUnwrap(dna.muscleDominants?.first)
        XCTAssertEqual(muscle.muscle, "Dos")
        XCTAssertEqual(muscle.effectiveSets, 15.8)

        XCTAssertEqual(dna.archetype.available, true)
        XCTAssertEqual(dna.ppl.insufficientData, false)
        XCTAssertEqual(dna.intensity.insufficientData, false)
    }

    // MARK: - Nutrition history — fixture prod + synthétique variant null

    /// Fixture capturée depuis /api/stats/nutrition_history?days=10 (prod
    /// authentifiée). Couvre les 3 cas de source :
    ///   - estimated AVEC pct_declared + snapshot (post-migration 098, 2026-10-17 → 22)
    ///   - estimated SANS pct (historique pré-098, 2026-10-23 → 25)
    ///   - source null (jour sans log, aujourd'hui, 2026-10-26)
    /// Note : aucun jour "detailed" dans la fenêtre réelle — couvert par le
    /// test synthétique ci-dessous.
    func testNutritionHistoryDecodingFromProdFixture() throws {
        let data = Data(nutritionHistoryProd10dJSON.utf8)
        let rows = try JSONDecoder().decode([DayNutritionHistory].self, from: data)
        XCTAssertEqual(rows.count, 10)

        // Jour estimé avec pct déclaré (post-098)
        let withPct = rows[0]
        XCTAssertEqual(withPct.date, "2026-10-17")
        XCTAssertEqual(withPct.calories, 2865.0)
        XCTAssertEqual(withPct.targetCalories, 2865)
        XCTAssertEqual(withPct.source, "estimated")
        XCTAssertTrue(withPct.isEstimated)
        XCTAssertFalse(withPct.isDetailed)
        XCTAssertEqual(withPct.pctCaloriesDeclared, 1.0)
        XCTAssertNil(withPct.pctProteinesDeclared)
        XCTAssertEqual(withPct.targetCaloriesSnapshot, 2865)

        // Jour estimé historique sans pct (pré-098)
        let historical = rows[6]
        XCTAssertEqual(historical.date, "2026-10-23")
        XCTAssertEqual(historical.source, "estimated")
        XCTAssertNil(historical.pctCaloriesDeclared)
        XCTAssertNil(historical.pctProteinesDeclared)
        XCTAssertNil(historical.targetCaloriesSnapshot)

        // Jour vide (aujourd'hui, aucune entrée)
        let empty = rows[rows.count - 1]
        XCTAssertEqual(empty.date, "2026-10-26")
        XCTAssertNil(empty.calories)
        XCTAssertNil(empty.proteines)
        XCTAssertNil(empty.source)
        XCTAssertEqual(empty.targetCalories, 3111)
    }

    /// Fixture synthétique couvrant les variants que la prod n'a pas
    /// aujourd'hui : jour "detailed" + jour sans target_calories.
    func testNutritionHistoryDecodingSyntheticVariants() throws {
        let data = Data(nutritionHistorySyntheticJSON.utf8)
        let rows = try JSONDecoder().decode([DayNutritionHistory].self, from: data)
        XCTAssertEqual(rows.count, 4)

        // Jour détaillé pleinement loggé (glucides/lipides retirés du modèle)
        XCTAssertEqual(rows[0].source, "detailed")
        XCTAssertTrue(rows[0].isDetailed)
        XCTAssertEqual(rows[0].calories, 2500.0)
        XCTAssertEqual(rows[0].targetCalories, 2800)
        XCTAssertNil(rows[0].pctCaloriesDeclared)
        XCTAssertNil(rows[0].targetCaloriesSnapshot)

        // Jour estimé AVEC pct (ratio 0.9)
        XCTAssertEqual(rows[1].source, "estimated")
        XCTAssertEqual(rows[1].pctCaloriesDeclared, 0.9)
        XCTAssertEqual(rows[1].pctProteinesDeclared, 0.95)
        XCTAssertEqual(rows[1].targetCaloriesSnapshot, 2800)

        // Jour sans log, target présent
        XCTAssertNil(rows[2].calories)
        XCTAssertNil(rows[2].source)
        XCTAssertEqual(rows[2].targetCalories, 2810)

        // Jour sans log ET sans target (<7j TDEE antérieurs)
        XCTAssertNil(rows[3].calories)
        XCTAssertNil(rows[3].source)
        XCTAssertNil(rows[3].targetCalories)
    }

    // MARK: - Lot 5d : GET /api/health/today (sections indépendantes, textes serveur tels quels)

    private func healthToday(_ mutate: (inout [String: Any]) -> Void = { _ in }) throws -> HealthToday {
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(healthTodayProdJSON.utf8)) as? [String: Any])
        mutate(&obj)
        return try JSONDecoder().decode(HealthToday.self, from: JSONSerialization.data(withJSONObject: obj))
    }

    /// Payload réel de /api/health/today (déployé, 2026-12-06).
    func testHealthTodayRealPayloadDecodesEverySection() throws {
        let t = try healthToday()
        XCTAssertEqual(t.date, "2026-12-06")
        let rec = try XCTUnwrap(t.recovery.value)
        XCTAssertEqual(rec.score, 86)
        XCTAssertEqual(rec.verdictLabel, "Prêt")
        XCTAssertEqual(rec.normalText, "Ta normale : 65–91")
        XCTAssertEqual(rec.yesterdayText, "Hier : 66")
        XCTAssertEqual(rec.weighs, ["Charge d'entraînement : −2,8 pts", "Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"])
        XCTAssertEqual(rec.holds, ["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts", "FC repos 68 bpm, sous ta normale (72–82 bpm) : +3,2 pts", "Durée de sommeil 8 h 06, au-dessus de ta normale (5 h 22 – 7 h 43) : +2,2 pts"])
        let adv = try XCTUnwrap(t.advice.value)
        XCTAssertEqual(adv.advice.count, 0)
        XCTAssertEqual(adv.missingData, [])
        XCTAssertEqual(adv.trainingToday, true)
        let items = try XCTUnwrap(t.normals.value).items
        XCTAssertEqual(items.count, 14)
        let hrv = try XCTUnwrap(items.first { $0.key == "hrv" })
        XCTAssertEqual(hrv.name, "HRV")
        XCTAssertEqual(hrv.valueText, "63 ms")
        XCTAssertEqual(hrv.normalText, "28–67 ms")
        XCTAssertEqual(hrv.statusText, "Dans ta normale")
        XCTAssertEqual(try XCTUnwrap(items.first { $0.key == "sleep_quality" }).scaleMax, 10.0)
        let energy = try XCTUnwrap(t.energy.value)
        XCTAssertEqual(energy.state, "no_meals")
        XCTAssertEqual(energy.title, "Aucun repas saisi aujourd'hui")
        XCTAssertEqual(energy.detail, "Dépense estimée jusqu'ici : 2 120 kcal. Le bilan s'affiche dès ta première saisie.")
        XCTAssertNil(energy.balance)
    }

    func testHealthTodaySectionInErrorKeepsTheOthers() throws {
        let t = try healthToday { $0["recovery"] = ["error": "recovery_unavailable", "reason": "boom"] }
        guard case .unavailable(let error, let reason) = t.recovery else { return XCTFail("recovery devrait être indisponible") }
        XCTAssertEqual(error, "recovery_unavailable")
        XCTAssertEqual(reason, "boom")
        XCTAssertNotNil(t.advice.value)
        XCTAssertNotNil(t.normals.value)
        XCTAssertNotNil(t.energy.value)
    }

    func testHealthTodayMissingOrInvalidSectionKeepsTheOthers() throws {
        let t = try healthToday {
            $0.removeValue(forKey: "normals")
            $0["energy"] = ["data": ["state": 3]]          // data illisible
        }
        guard case .unavailable(let missing, _) = t.normals else { return XCTFail("normals absente") }
        XCTAssertEqual(missing, "missing_section")
        guard case .unavailable(let invalid, _) = t.energy else { return XCTFail("energy illisible") }
        XCTAssertEqual(invalid, "invalid_section")
        XCTAssertNotNil(t.recovery.value)
        XCTAssertNotNil(t.advice.value)
    }

    /// Conseil produit par le moteur serveur (health_advice.compute_advice), stocké tel quel.
    func testHealthAdviceItemFromEngineDecodes() throws {
        let item = try JSONDecoder().decode(HealthAdviceItem.self, from: Data(healthAdviceEngineJSON.utf8))
        XCTAssertEqual(item.ruleId, "recovery_streak_3")
        XCTAssertEqual(item.priority, 1)
        XCTAssertEqual(item.title, "Allège ton volume de 20 % aujourd'hui")
        XCTAssertEqual(item.why, "Ta HRV est sous ta normale depuis 3 jours (38 ms aujourd'hui ; normale 46–52 ms). Une décharge reste ta décision.")
        XCTAssertEqual(item.sources, ["normale"])
        XCTAssertNil(item.correlationIds)
    }

    // MARK: - Lot 5e : tone, bilan sans repas, zéro conseil, brief readiness

    func testHealthNormalToneDecodesAsSentByServer() throws {
        let items = try XCTUnwrap(try healthToday().normals.value).items
        XCTAssertEqual(items.first { $0.key == "resting_hr" }?.tone, "favorable")   // below
        XCTAssertEqual(items.first { $0.key == "hrv" }?.tone, "neutral")          // within
        XCTAssertTrue(items.allSatisfy { ["favorable", "unfavorable", "neutral"].contains($0.tone ?? "") })
        XCTAssertEqual(try XCTUnwrap(try healthToday().recovery.value).verdict, "go")
    }

    func testHealthTodayNoMealsHasNoScore() throws {
        let energy = try XCTUnwrap(try healthToday().energy.value)
        XCTAssertEqual(energy.state, "no_meals")
        XCTAssertNil(energy.balance)
        XCTAssertFalse(Mirror(reflecting: energy).children.contains { $0.label == "score" })
    }

    func testHealthTodayZeroAdviceIsAValidState() throws {
        let empty: [String: Any] = ["advice": [Any](), "missing_data": [Any](),
                                    "training_today": false, "correlations_available": false]
        let t = try healthToday { $0["advice"] = ["data": empty] }
        let a = try XCTUnwrap(t.advice.value)
        XCTAssertTrue(a.advice.isEmpty)
        XCTAssertFalse(a.trainingToday)
    }

    /// Réponse réelle déployée : texte « zéro conseil », lignes cible et libellé de bande servis.
    func testHealthTodayServedTextsDecode() throws {
        let t = try JSONDecoder().decode(HealthToday.self, from: Data(healthTodayTargetJSON.utf8))
        XCTAssertEqual(try XCTUnwrap(t.advice.value).adviceEmptyText, "Rien à signaler : aucun écart défavorable aujourd'hui.")
        let items = try XCTUnwrap(t.normals.value).items
        let prot = try XCTUnwrap(items.first { $0.key == "proteines" })
        XCTAssertEqual(prot.bandText, "cible 180 g")
        XCTAssertEqual(prot.statusText, "100 % de ta cible")
        XCTAssertEqual(prot.tone, "favorable")
        XCTAssertEqual(prot.low, 0.0)
        XCTAssertEqual(items.first { $0.key == "hrv" }?.bandText, "normale 28–67 ms")
    }

    /// Retour au premier plan → relecture ; sans succès depuis l'ouverture, l'en-tête le dit.
    func testHealthTodayReloadsOnForegroundAndFlagsNoRefresh() {
        XCTAssertTrue(HealthTodayFreshness.reloads(on: .active, visible: true))
        XCTAssertFalse(HealthTodayFreshness.reloads(on: .active, visible: false))   // autre onglet visible
        XCTAssertFalse(HealthTodayFreshness.reloads(on: .inactive, visible: true))
        XCTAssertFalse(HealthTodayFreshness.reloads(on: .background, visible: true))
        let today = DateFormatter.isoDate.string(from: .now)
        let opened = Date(), before = opened.addingTimeInterval(-840), after = opened.addingTimeInterval(1)
        let stale = HealthTodayFreshness.text(serverDate: today, savedAt: before, isRefreshing: false, openedAt: opened)
        XCTAssertEqual(stale.map { $0.hasSuffix(" · pas encore rafraîchi") }, true)   // échec ou annulation
        let fresh = HealthTodayFreshness.text(serverDate: today, savedAt: after, isRefreshing: false, openedAt: opened)
        XCTAssertEqual(fresh.map { $0.contains("·") }, false)                            // succès depuis l'ouverture
    }

    /// Lot 5f C2 : résultat d'un autre jour après échec → « Données d'hier — hors ligne », jamais « Mis à jour à ».
    func testHealthTodayOtherDayResultMarkedOffline() throws {
        let yesterday = try XCTUnwrap(Calendar.mtl.date(byAdding: .day, value: -1, to: .now))
        XCTAssertEqual(HealthTodayFreshness.text(serverDate: DateFormatter.isoDate.string(from: yesterday),
                                                 savedAt: yesterday, isRefreshing: false, openedAt: .now),
                       "Données d'hier — hors ligne")
        let during = HealthTodayFreshness.text(serverDate: DateFormatter.isoDate.string(from: yesterday),
                                               savedAt: yesterday, isRefreshing: true, openedAt: .now)
        XCTAssertEqual(during.map { $0.hasSuffix(" · mise à jour en cours") }, true)
    }

    /// Schema 3 : missing_data rédigé par le serveur {code, text, action}, action null = pas de bouton.
    func testHealthTodayMissingDataWrittenByServer() throws {
        let items: [[String: Any]] = [
            ["code": "meals_yesterday", "text": "Repas d'hier non saisis", "action": "meals"],
            ["code": "nutrition_target", "text": "Cible nutritionnelle non définie", "action": NSNull()],
        ]
        let data: [String: Any] = ["advice": [Any](), "missing_data": items,
                                   "training_today": true, "correlations_available": true]
        let a = try XCTUnwrap(try healthToday { $0["advice"] = ["data": data] }.advice.value)
        XCTAssertEqual(a.missingData, [
            HealthMissingItem(code: "meals_yesterday", text: "Repas d'hier non saisis", action: "meals"),
            HealthMissingItem(code: "nutrition_target", text: "Cible nutritionnelle non définie", action: nil),
        ])
        // Ancien format (codes bruts) : section illisible → indisponible, jamais un texte inventé.
        let old: [String: Any] = ["advice": [Any](), "missing_data": ["meals_yesterday"],
                                  "training_today": true, "correlations_available": true]
        XCTAssertNil(try healthToday { $0["advice"] = ["data": old] }.advice.value)
    }

    /// Lot 5f C3 : seed d'un autre jour jamais affiché avant le réseau ; gardé comme repli marqué.
    func testHealthTodaySeedOfOtherDayIsOnlyAFallback() throws {
        let at = Date()
        let t = try healthToday { $0["schema"] = HealthToday.expectedSchema }      // date 2026-12-06
        let sameDay = HealthToday.splitSeed((t, at), today: "2026-12-06")
        XCTAssertNotNil(sameDay.seed.0)
        XCTAssertNil(sameDay.fallback.0)
        let nextDay = HealthToday.splitSeed((t, at), today: "2026-12-07")
        XCTAssertNil(nextDay.seed.0)
        XCTAssertNil(nextDay.seed.1)
        XCTAssertNotNil(nextDay.fallback.0)
        XCTAssertEqual(nextDay.fallback.1, at)
        let old = try healthToday { $0["schema"] = 2 }                               // autre format : rien
        XCTAssertNil(HealthToday.splitSeed((old, at), today: "2026-12-07").fallback.0)
    }

    /// Cache d'un autre format (schema absent ou différent) : pas de seed.
    func testHealthTodaySeedRejectedOnOtherSchema() throws {
        let at = Date()
        let current = try healthToday { $0["schema"] = HealthToday.expectedSchema }
        XCTAssertNotNil(HealthToday.usableSeed((current, at)).0)
        XCTAssertEqual(HealthToday.usableSeed((current, at)).1, at)
        for old in [try healthToday { $0.removeValue(forKey: "schema") }, try healthToday { $0["schema"] = 1 },
                    try healthToday { $0["schema"] = 2 }, try healthToday { $0["schema"] = 3 }] {
            let seed = HealthToday.usableSeed((old, at))
            XCTAssertNil(seed.0)
            XCTAssertNil(seed.1)
        }
    }

    /// Carte sans ligne à afficher : masquée (zéro conseil sans texte serveur, normales vides, récup vide).
    func testHealthCardHiddenWithoutText() throws {
        let empty: [String: Any] = ["advice": [Any](), "missing_data": [Any](),
                                    "training_today": false, "correlations_available": false]
        XCTAssertFalse(try XCTUnwrap(try healthToday { $0["advice"] = ["data": empty] }.advice.value).hasContent)
        var withText = empty
        withText["advice_empty_text"] = "Rien à signaler : aucun écart défavorable aujourd'hui."
        XCTAssertTrue(try XCTUnwrap(try healthToday { $0["advice"] = ["data": withText] }.advice.value).hasContent)
        XCTAssertFalse(try XCTUnwrap(try healthToday { $0["normals"] = ["data": ["items": [Any]()]] }.normals.value).hasContent)
        let bare: [String: Any] = ["weighs": [Any](), "holds": [Any]()]
        XCTAssertFalse(try XCTUnwrap(try healthToday { $0["recovery"] = ["data": bare] }.recovery.value).hasContent)
        XCTAssertTrue(try XCTUnwrap(try healthToday().recovery.value).hasContent)
    }

    /// Planning illisible : brief 200 généré par morning_brief.get_morning_brief (day_kind en échec).
    func testMorningBriefWithoutPlanningDecodes() throws {
        let brief = try JSONDecoder().decode(MorningBriefData.self, from: Data(morningBriefNoPlanningJSON.utf8))
        XCTAssertNil(brief.sessionToday)
        XCTAssertNil(brief.sessionIntensity)
        XCTAssertEqual(brief.sessionError, "planning_changes unavailable")
        XCTAssertEqual(brief.recommendation, "go")
        XCTAssertEqual(brief.readinessScore, 86)
    }

    /// Brief généré par le moteur serveur (morning_brief._evaluate sur la section recovery réelle).
    func testMorningBriefReadinessFieldsDecode() throws {
        let brief = try JSONDecoder().decode(MorningBriefData.self, from: Data(morningBriefReadinessJSON.utf8))
        XCTAssertEqual(brief.recommendation, "go")
        XCTAssertEqual(brief.message, "Prêt — récupération 86. Pèse le plus : Charge d'entraînement : −2,8 pts. Tient le plus : HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts.")
        XCTAssertEqual(brief.readinessScore, 86)
        XCTAssertEqual(brief.readinessVerdict, "Prêt")
        XCTAssertEqual(brief.readinessWeighs, ["Charge d'entraînement : −2,8 pts", "Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"])
        XCTAssertEqual(brief.readinessHolds?.count, 3)
        XCTAssertNil(brief.flags)
        XCTAssertNil(brief.components)
    }

    /// Brief réel sans lss, flags, data_coverage ni components (préparation de 5b) : décode,
    /// et rien n'est inventé (pas de drapeau, pas de composants).
    func testMorningBriefDecodesWithoutLifeBalanceFields() throws {
        let brief = try JSONDecoder().decode(MorningBriefData.self, from: Data(morningBriefWithoutLSSJSON.utf8))
        XCTAssertEqual(brief.recommendation, "go")
        XCTAssertEqual(brief.message, "Équilibre de vie 80/100 — récupération optimale. Legs B au programme.")
        XCTAssertNil(brief.lss)
        XCTAssertNil(brief.flags)
        XCTAssertNil(brief.dataCoverage)
        XCTAssertNil(brief.components)
    }

    /// Lot 6c : real et replace toujours envoyés, explicitement (replace=true seulement après confirmation).
    /// /api/nutrition/add : l'instant de saisie part dans le payload (rejoué tel quel hors ligne).
    func testNutritionAddBodyCarriesLoggedAt() throws {
        let at = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-08T04:30:00Z"))   // 23 h 30 à Montréal
        let body = APIService.nutritionAddBody(name: "Pâtes", calories: 600, proteines: 20, glucides: 90,
                                               lipides: 10, mealType: nil, source: "manual", loggedAt: at)
        XCTAssertEqual(body["logged_at"] as? String, "2026-12-08T04:30:00Z")
        XCTAssertNil(body["date"])
        XCTAssertNil(body["meal_type"])
    }

    func testYesterdayEstimateBodyCarriesRealAndReplace() {
        let e = NutritionCatchupEstimate(date: "2026-12-06", calories: 2400, proteines: 170)
        let body = APIService.yesterdayEstimateBody(estimate: e, pctCalories: 90, pctProteines: 95,
                                                    real: true, replace: false)
        XCTAssertEqual(body["real"] as? Bool, true)
        XCTAssertEqual(body["replace"] as? Bool, false)
        XCTAssertEqual(body["date"] as? String, "2026-12-06")
        XCTAssertEqual(body["calories"] as? Int, 2400)
        XCTAssertEqual(body["pct_proteines"] as? Double, 95)
        let replaced = APIService.yesterdayEstimateBody(estimate: e, pctCalories: 90, pctProteines: 95,
                                                        real: false, replace: true)
        XCTAssertEqual(replaced["real"] as? Bool, false)
        XCTAssertEqual(replaced["replace"] as? Bool, true)
    }
}

private let nutritionHistoryProd10dJSON = #"""
[{"calories":2865.0,"date":"2026-10-17","glucides":0.0,"lipides":0.0,"pct_calories_declared":1,"pct_proteines_declared":null,"proteines":180.0,"source":"estimated","target_calories":2865,"target_calories_snapshot":2865},{"calories":2856.0,"date":"2026-10-18","glucides":0.0,"lipides":0.0,"pct_calories_declared":1,"pct_proteines_declared":null,"proteines":180.0,"source":"estimated","target_calories":2856,"target_calories_snapshot":2856},{"calories":2913.0,"date":"2026-10-19","glucides":0.0,"lipides":0.0,"pct_calories_declared":1,"pct_proteines_declared":null,"proteines":180.0,"source":"estimated","target_calories":2913,"target_calories_snapshot":2913},{"calories":2962.0,"date":"2026-10-20","glucides":0.0,"lipides":0.0,"pct_calories_declared":1,"pct_proteines_declared":null,"proteines":135.0,"source":"estimated","target_calories":2962,"target_calories_snapshot":2962},{"calories":2916.0,"date":"2026-10-21","glucides":0.0,"lipides":0.0,"pct_calories_declared":1,"pct_proteines_declared":null,"proteines":126.0,"source":"estimated","target_calories":2916,"target_calories_snapshot":2916},{"calories":2937.0,"date":"2026-10-22","glucides":0.0,"lipides":0.0,"pct_calories_declared":1,"pct_proteines_declared":null,"proteines":180.0,"source":"estimated","target_calories":2937,"target_calories_snapshot":2937},{"calories":2938.0,"date":"2026-10-23","glucides":0.0,"lipides":0.0,"pct_calories_declared":null,"pct_proteines_declared":null,"proteines":180.0,"source":"estimated","target_calories":2938,"target_calories_snapshot":null},{"calories":3572.0,"date":"2026-10-24","glucides":0.0,"lipides":0.0,"pct_calories_declared":null,"pct_proteines_declared":null,"proteines":198.0,"source":"estimated","target_calories":3106,"target_calories_snapshot":null},{"calories":3092.0,"date":"2026-10-25","glucides":0.0,"lipides":0.0,"pct_calories_declared":null,"pct_proteines_declared":null,"proteines":63.0,"source":"estimated","target_calories":3092,"target_calories_snapshot":null},{"calories":null,"date":"2026-10-26","glucides":null,"lipides":null,"pct_calories_declared":null,"pct_proteines_declared":null,"proteines":null,"source":null,"target_calories":3111,"target_calories_snapshot":null}]
"""#

private let nutritionHistorySyntheticJSON = #"""
[{"date":"2026-10-20","calories":2500.0,"proteines":180.0,"glucides":300.0,"lipides":80.0,"target_calories":2800,"source":"detailed","pct_calories_declared":null,"pct_proteines_declared":null,"target_calories_snapshot":null},{"date":"2026-10-21","calories":2520.0,"proteines":171.0,"glucides":0.0,"lipides":0.0,"target_calories":2810,"source":"estimated","pct_calories_declared":0.9,"pct_proteines_declared":0.95,"target_calories_snapshot":2800},{"date":"2026-10-22","calories":null,"proteines":null,"glucides":null,"lipides":null,"target_calories":2810,"source":null,"pct_calories_declared":null,"pct_proteines_declared":null,"target_calories_snapshot":null},{"date":"2026-10-23","calories":null,"proteines":null,"glucides":null,"lipides":null,"target_calories":null,"source":null,"pct_calories_declared":null,"pct_proteines_declared":null,"target_calories_snapshot":null}]
"""#

private let dnaProd90dJSON = #"""
{"archetype":{"available":true,"key":"grinder","label":"The Grinder","tagline":"Never misses. Never quits."},"computed_at":"2026-10-20T13:28:15.956360+00:00","consistency":{"active_weeks_pct":100,"archetype":"Warrior","cv":0.36,"score":88,"sessions_per_week":4.6,"weekly_counts":[5,7,4,5,5,4,6,4,2,7,5,5,1],"weekly_streak_best":13,"weekly_streak_current":3},"dna_seed":"f0ffdfb7","intensity":{"compound_pct":46,"endurance_pct":23,"excluded_no_load_profile":23,"force_pct":21,"hypertrophy_pct":56,"insufficient_data":false,"invalid_dates":0,"isolation_pct":54,"label":"Power Builder","n_sessions":56,"score":57},"intensity_timeline":[{"endurance_pct":12,"hypertrophy_pct":66,"month":"2026-05","strength_pct":22,"total_sets":213},{"endurance_pct":11,"hypertrophy_pct":62,"month":"2026-06","strength_pct":28,"total_sets":349},{"endurance_pct":18,"hypertrophy_pct":56,"month":"2026-07","strength_pct":26,"total_sets":416},{"endurance_pct":28,"hypertrophy_pct":50,"month":"2026-08","strength_pct":22,"total_sets":491},{"endurance_pct":29,"hypertrophy_pct":58,"month":"2026-09","strength_pct":13,"total_sets":249},{"endurance_pct":14,"hypertrophy_pct":66,"month":"2026-10","strength_pct":20,"total_sets":253}],"movement_patterns":{"diversity_score":118,"excluded_no_pattern":0,"has_data":true,"insufficient_data":false,"invalid_dates":0,"n_sessions":56,"patterns":[{"pattern":"Horizontal Push","pct":13,"sets":137},{"pattern":"Horizontal Pull","pct":12,"sets":126},{"pattern":"Elbow Flexion","pct":11,"sets":122},{"pattern":"Gainage","pct":9,"sets":102},{"pattern":"pull_vertical","pct":9,"sets":95},{"pattern":"Elbow Extension","pct":8,"sets":90},{"pattern":"Vertical Pull","pct":8,"sets":85},{"pattern":"Isolation","pct":8,"sets":81},{"pattern":"Vertical Push","pct":7,"sets":75},{"pattern":"pull_horizontal","pct":3,"sets":34},{"pattern":"Rotation","pct":3,"sets":33},{"pattern":"Hip Hinge","pct":2,"sets":21},{"pattern":"Squat","pct":2,"sets":21},{"pattern":"Plyometric","pct":2,"sets":18},{"pattern":"push_vertical","pct":1,"sets":12},{"pattern":"hinge","pct":1,"sets":9},{"pattern":"push_horizontal","pct":1,"sets":6},{"pattern":"rotation","pct":0,"sets":4},{"pattern":"Cardio","pct":0,"sets":2},{"pattern":"Carry","pct":0,"sets":1}],"ratios":{"push_horiz_vert":0.5},"total_sets":1074},"muscle_dominants":[{"effective_sets":15.8,"muscle":"Dos","pct":17,"sets":16},{"effective_sets":11.0,"muscle":"Pectoraux","pct":12,"sets":11},{"effective_sets":9.4,"muscle":"Triceps brachial","pct":10,"sets":9},{"effective_sets":7.6,"muscle":"Biceps brachial","pct":8,"sets":8},{"effective_sets":6.2,"muscle":"Épaules","pct":7,"sets":6},{"effective_sets":5.4,"muscle":"Arrière d'épaule","pct":6,"sets":5}],"muscle_dominants_meta":{"excluded_full_deload":0,"insufficient_data":false,"n_sessions":105},"period":{"from":"2026-07-22","to":"2026-10-20"},"ppl":{"balance_score":67,"core_pct":3,"insufficient_data":false,"invalid_dates":0,"legs_pct":9,"n_sessions":56,"other_pct":6,"pull_pct":52,"push_pct":39,"verdict":"Push-déficit"},"recovery":{"avg_rest_days":null,"optimal_rest_days":null,"ratio":null,"score":null,"verdict":null},"session_spacing":{"excluded_deload_sessions":5,"insufficient_data":false,"invalid_dates":0,"median_days":1.0,"n_gaps":56,"n_sessions":57,"p25_days":1.0,"p75_days":1.0},"signature_lifts":[{"first_date":"2026-07-31","last_date":"2026-10-19","name":"Triceps Pushdown","pr_date":"2026-08-17","pr_e1rm_lbs":203.5,"pr_lbs":130.0,"pr_reps":11,"progression_pct":-0.9,"session_count":17},{"first_date":"2026-07-27","last_date":"2026-10-19","name":"Bench Press","pr_date":"2026-08-06","pr_e1rm_lbs":234.3,"pr_lbs":185.0,"pr_reps":5,"progression_pct":0.0,"session_count":11},{"first_date":"2026-07-30","last_date":"2026-10-19","name":"Overhead Triceps Extension","pr_date":"2026-10-05","pr_e1rm_lbs":147.3,"pr_lbs":90.0,"pr_reps":15,"progression_pct":9.1,"session_count":11},{"first_date":"2026-07-24","last_date":"2026-10-18","name":"T-Bar Row","pr_date":"2026-07-17","pr_e1rm_lbs":120.0,"pr_lbs":90.0,"pr_reps":9,"progression_pct":-10.0,"session_count":11},{"first_date":"2026-07-24","last_date":"2026-10-13","name":"Face Pull","pr_date":"2026-08-05","pr_e1rm_lbs":229.1,"pr_lbs":140.0,"pr_reps":13,"progression_pct":8.3,"session_count":11}]}
"""#

private let readinessIndicatorJSON = #"""
{"advice":{"data":{"empty_text":"Aucun conseil lié à cet indicateur aujourd'hui.","items":[]}},"chart":{"scale_max":94.51,"scale_min":59.96,"series":[{"date":"2026-12-01","high":91.63,"low":62.84,"mean":77.23,"status":"within","value":78.0},{"date":"2026-12-02","high":91.38,"low":65.29,"mean":78.33,"status":"within","value":82.0},{"date":"2026-12-03","high":91.19,"low":65.21,"mean":78.2,"status":"within","value":82.0},{"date":"2026-12-04","high":91.23,"low":65.24,"mean":78.23,"status":"within","value":76.0},{"date":"2026-12-05","high":91.01,"low":65.05,"mean":78.03,"status":"within","value":66.0},{"date":"2026-12-06","high":90.88,"low":65.85,"mean":78.37,"status":"within","value":86.0},{"date":"2026-12-07","high":89.83,"low":65.97,"mean":77.9,"status":"within","value":79.0}]},"components":{"data":{"empty_text":"Pas de score aujourd'hui.","items":[{"key":"subjective","side":"weighs","text":"Ressenti 7/10, au-dessus de ta normale (2–5/10) : −4,8 pts"},{"key":"acwr","side":"weighs","text":"Charge d'entraînement : −2,7 pts"},{"key":"sleep_quality","side":"weighs","text":"Qualité de sommeil 7/10, dans ta normale (4–10/10) : −1,7 pt"},{"key":"hrv","side":"holds","text":"HRV 58 ms, dans ta normale (29–64 ms) : +4,4 pts"},{"key":"rhr","side":"holds","text":"FC repos 66 bpm, sous ta normale (72–82 bpm) : +3,3 pts"},{"key":"muscle_rec","side":"holds","text":"Récupération musculaire : +1,7 pt"},{"key":"nutrition","side":"holds","text":"Nutrition : +0,5 pt"},{"key":"sleep_duration","side":"holds","text":"Durée de sommeil 6 h 17, dans ta normale (5 h 24 – 7 h 48) : +0,1 pt"},{"key":"pattern","side":"holds","text":"Régularité : +0,1 pt"},{"key":"active_energy","side":"holds","text":"Énergie active d'hier (jour de repos) : +0,0 pt"}]}},"date":"2026-12-07","days":7,"drivers":{"data":{"empty_text":"Aucune corrélation trouvée pour l'instant.","items":[],"title":"Ce qui fait bouger : Readiness"}},"key":"readiness","name":"Readiness","schema":1,"stats":[{"label":"Ta normale","value_text":"65–90"},{"label":"Moyenne 7 j","value_text":"78"},{"label":"Jours sous ta normale (7 j)","value_text":"0 sur 7"}],"today":{"band_text":"normale 65–90","delta_text":null,"high":89.83,"key":"readiness","low":65.97,"name":"Readiness","normal_text":"65–90","scale_max":101.76,"scale_min":54.04,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"","value":79.0,"value_text":"79"},"unit":""}
"""#

private let healthIndicatorJSON = #"""
{"advice":{"data":{"empty_text":"Aucun conseil lié à cet indicateur aujourd'hui.","items":[]}},"chart":{"scale_max":71.46,"scale_min":23.81,"series":[{"date":"2026-12-01","high":67.49,"low":27.78,"mean":47.64,"status":"within","value":37.0},{"date":"2026-12-02","high":67.43,"low":29.26,"mean":48.34,"status":"within","value":35.56576642190344},{"date":"2026-12-03","high":67.26,"low":28.8,"mean":48.03,"status":"within","value":39.340723522482165},{"date":"2026-12-04","high":66.53,"low":28.15,"mean":47.34,"status":"within","value":46.205661792652705},{"date":"2026-12-05","high":66.5,"low":28.12,"mean":47.31,"status":"within","value":34.3982754047838},{"date":"2026-12-06","high":66.52,"low":28.27,"mean":47.4,"status":"within","value":63.0},{"date":"2026-12-07","high":63.14,"low":29.29,"mean":46.21,"status":"within","value":57.80092175951755}]},"date":"2026-12-07","days":7,"drivers":{"data":{"empty_text":"Aucune corrélation trouvée pour l'instant.","items":[{"class":"piste","domains":["sommeil","récupération"],"filter_domains":["sommeil","récupération"],"groups":{"diff":6.04,"diff_pct":13.0,"high":{"label":"6 h 30 et plus","mean":52.47,"n":96,"value_text":"52,5 ms"},"low":{"label":"moins de 6 h 30","mean":46.43,"n":69,"value_text":"46,4 ms"},"threshold":6.5,"threshold_source":"pair","unit":"ms"},"id":"sleep_hrv","indicators":["sleep_hours","hrv"],"lag":0,"magnitude":"faible","meta_text":"165 jours · corrélation faible","n":165,"outcome":{"key":"hrv","label":"HRV","unit":"ms"},"p":0.0105,"predictor":{"key":"sleep_hours","label":"Durée de sommeil","unit":"h"},"q":0.1316,"rho":0.199,"rho_first_half":0.147,"rho_second_half":0.269,"sentence":"Piste : quand tu dors moins de 6 h 30, ta HRV semble plus basse : 46,4 ms contre 52,5 ms. À confirmer.","stable":true}],"title":"Ce qui fait bouger ta HRV"}},"key":"hrv","name":"HRV","schema":1,"stats":[{"label":"Ta normale","value_text":"29–64 ms"},{"label":"Moyenne 7 j","value_text":"45 ms"},{"label":"Jours sous ta normale (7 j)","value_text":"0 sur 7"}],"today":{"band_text":"normale 29–64 ms","delta_text":null,"high":63.14,"key":"hrv","low":29.29,"name":"HRV","normal_text":"29–64 ms","scale_max":80.06,"scale_min":12.36,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"ms","value":57.80092175951755,"value_text":"58 ms"},"unit":"ms"}
"""#

private let correlationsV3JSON = #"""
{"catalogue_size":27,"computed_at":"2026-12-07T22:42:01.320708+00:00","confirmed_count":0,"correlations":[{"class":"piste","domains":["récupération","entraînement"],"filter_domains":["récupération","entraînement"],"groups":{"diff":5137.09,"diff_pct":28.1,"high":{"label":"6/10 et plus","mean":23444.76,"n":69,"value_text":"23 445 lbs"},"low":{"label":"moins de 6/10","mean":18307.66,"n":44,"value_text":"18 308 lbs"},"threshold":6.0,"threshold_source":"median","unit":"lbs"},"id":"energy_morning_volume","indicators":["energy_morning","volume"],"lag":0,"magnitude":"faible","meta_text":"113 jours · corrélation faible","n":113,"outcome":{"key":"volume","label":"Volume de séance","unit":"lbs"},"p":0.0054,"predictor":{"key":"energy_morning","label":"Énergie du matin","unit":"/10"},"q":0.1316,"rho":0.26,"rho_first_half":0.276,"rho_second_half":0.122,"sentence":"Piste : quand ton énergie du matin est sous 6/10, ton volume de séance semble plus bas : 18 308 lbs contre 23 445 lbs. À confirmer.","stable":true},{"class":"piste","domains":["récupération","entraînement"],"filter_domains":["récupération","entraînement"],"groups":{"diff":-2950.06,"diff_pct":-12.9,"high":{"label":"80 bpm et plus","mean":19983.57,"n":66,"value_text":"19 984 lbs"},"low":{"label":"moins de 80 bpm","mean":22933.63,"n":50,"value_text":"22 934 lbs"},"threshold":80,"threshold_source":"median","unit":"lbs"},"id":"resting_hr_volume","indicators":["resting_hr","volume"],"lag":0,"magnitude":"faible","meta_text":"116 jours · corrélation faible","n":116,"outcome":{"key":"volume","label":"Volume de séance","unit":"lbs"},"p":0.0319,"predictor":{"key":"resting_hr","label":"FC repos","unit":"bpm"},"q":0.1543,"rho":-0.199,"rho_first_half":-0.394,"rho_second_half":0.023,"sentence":"Piste : quand ta FC repos est sous 80 bpm, ton volume de séance semble plus élevé : 22 934 lbs contre 19 984 lbs. À confirmer.","stable":false}],"date":"2026-12-07","evaluated_pairs":25,"filters":[{"count":3,"key":null,"label":"Toutes"},{"count":1,"key":"sommeil","label":"Sommeil"},{"count":3,"key":"récupération","label":"Récupération"},{"count":2,"key":"entraînement","label":"Entraînement"},{"count":0,"key":"nutrition","label":"Nutrition"}],"how_to_read":{"lines":["Confirmée : au moins 31 jours, un résultat stable sur les deux moitiés de la période et un écart assez grand pour compter.","Piste : un écart apparaît, mais tous les tests ne sont pas encore passés. Une piste ne sert jamais à un conseil.","Les barres comparent la moyenne du résultat dans les deux groupes de jours.","C'est un constat sur tes 180 derniers jours, pas une cause.","Les jours de nutrition estimés ne comptent pas."],"title":"Comment lire ces résultats"},"piste_count":3,"schema":3,"sections":[{"class":"confirmed","empty_text":"Aucune corrélation confirmée pour l'instant.","title":"Confirmées"},{"class":"piste","empty_text":"Aucune piste pour l'instant.","title":"Pistes à surveiller"}],"window_days":180}
"""#

private let correlationsV2JSON = #"""
{"date":"2026-12-01","computed_at":"2026-12-01T12:00:00+00:00","window_days":180,"catalogue_size":24,"evaluated_pairs":1,"confirmed_count":1,"piste_count":0,"correlations":[{"id":"sleep_hours_rpe","domains":["sommeil","entraînement"],"indicators":["sleep_hours","rpe"],"predictor":{"key":"sleep_hours","label":"Durée de sommeil","unit":"h"},"outcome":{"key":"rpe","label":"RPE de séance","unit":"/10"},"lag":0,"sentence":"Quand tu dors moins de 6 h 30, ton RPE est plus élevé : 8,6 contre 7,2.","groups":{"threshold":6.5,"threshold_source":"pair","unit":"/10","low":{"label":"moins de 6 h 30","mean":8.56,"n":30},"high":{"label":"6 h 30 et plus","mean":7.16,"n":30},"diff":-1.4,"diff_pct":-16.3},"n":60,"rho":-0.936,"p":0.0,"q":0.0,"stable":true,"rho_first_half":-0.912,"rho_second_half":-0.928,"class":"confirmed","magnitude":"forte"}]}
"""#

private let healthTodayProdJSON = #"""
{"advice":{"data":{"advice":[],"correlations_available":true,"missing_data":[],"training_today":true}},"date":"2026-12-06","energy":{"data":{"balance":null,"detail":"Dépense estimée jusqu'ici : 2 120 kcal. Le bilan s'affiche dès ta première saisie.","reason":"no_meals","state":"no_meals","title":"Aucun repas saisi aujourd'hui"}},"normals":{"data":{"items":[{"high":7.73,"key":"sleep_hours","low":5.36,"name":"Durée de sommeil","normal_text":"5 h 22 – 7 h 43","scale_max":9.29,"scale_min":4.18,"status":"above","status_text":"Au-dessus de ta normale","unit":"h","value":8.1,"value_text":"8 h 06","tone":"favorable"},{"high":9.34,"key":"sleep_quality","low":4.36,"name":"Qualité de sommeil","normal_text":"4–10/10","scale_max":10.0,"scale_min":1.87,"status":"within","status_text":"Dans ta normale","unit":"/10","value":8.0,"value_text":"8/10","tone":"neutral"},{"high":66.52,"key":"hrv","low":28.27,"name":"HRV","normal_text":"28–67 ms","scale_max":85.64,"scale_min":9.14,"status":"within","status_text":"Dans ta normale","unit":"ms","value":63.0,"value_text":"63 ms","tone":"neutral"},{"high":82.82,"key":"resting_hr","low":71.78,"name":"FC repos","normal_text":"72–82 bpm","scale_max":88.34,"scale_min":62.48,"status":"below","status_text":"Sous ta normale","unit":"bpm","value":68.0,"value_text":"68 bpm","tone":"favorable"},{"high":92.1,"key":"hr_morning","low":68.35,"name":"FC matin","normal_text":"69–92 bpm","scale_max":103.97,"scale_min":53.12,"status":"below","status_text":"Sous ta normale","unit":"bpm","value":65.0,"value_text":"65 bpm","tone":"favorable"},{"high":108.33,"key":"hr_evening","low":77.4,"name":"FC soir","normal_text":"77–109 bpm","scale_max":123.79,"scale_min":61.94,"status":null,"status_text":"Pas de mesure","unit":"bpm","value":null,"value_text":null,"tone":"neutral"},{"high":12389.11,"key":"steps","low":5593.02,"name":"Pas (hier)","normal_text":"5 594–12 389 pas","scale_max":32385.04,"scale_min":2194.98,"status":"above","status_text":"Au-dessus de ta normale","unit":"pas","value":28987.0,"value_text":"28 987 pas","tone":"favorable"},{"high":736.66,"key":"active_energy","low":389.25,"name":"Énergie active (hier)","normal_text":"390–736 kcal","scale_max":1588.05,"scale_min":215.55,"status":"above","status_text":"Au-dessus de ta normale","unit":"kcal","value":1414.3410000000013,"value_text":"1 415 kcal","tone":"neutral"},{"high":7.27,"key":"energy_pre","low":3.84,"name":"Énergie du matin","normal_text":"3–8/10","scale_max":8.98,"scale_min":2.12,"status":"within","status_text":"Dans ta normale","unit":"/10","value":6.0,"value_text":"6/10","tone":"neutral"},{"high":5.87,"key":"fatigue_perceived","low":1.47,"name":"Fatigue perçue","normal_text":"1–6/10","scale_max":8.07,"scale_min":0.0,"status":"within","status_text":"Dans ta normale","unit":"/10","value":4.0,"value_text":"4/10","tone":"neutral"},{"high":null,"key":"spo2","low":null,"name":"SpO2","normal_text":null,"scale_max":null,"scale_min":null,"status":null,"status_text":"Pas encore de normale (6/14 jours)","unit":"%","value":97.4,"value_text":"97 %","tone":"neutral"},{"high":null,"key":"wrist_temp","low":null,"name":"Température poignet","normal_text":null,"scale_max":null,"scale_min":null,"status":null,"status_text":"Pas encore de normale (6/14 jours)","unit":"°C","value":36.17,"value_text":"36,2 °C","tone":"neutral"},{"high":2853.95,"key":"calories","low":2354.91,"name":"Calories (hier)","normal_text":"2 354–2 854 kcal","scale_max":3103.47,"scale_min":2105.39,"status":"within","status_text":"Dans ta normale","unit":"kcal","value":2733.0,"value_text":"2 733 kcal","tone":"neutral"},{"high":187.46,"key":"proteines","low":124.33,"name":"Protéines (hier)","normal_text":"124–188 g","scale_max":219.03,"scale_min":92.76,"status":"within","status_text":"Dans ta normale","unit":"g","value":180.0,"value_text":"180 g","tone":"neutral"}]}},"recovery":{"data":{"holds":["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts","FC repos 68 bpm, sous ta normale (72–82 bpm) : +3,2 pts","Durée de sommeil 8 h 06, au-dessus de ta normale (5 h 22 – 7 h 43) : +2,2 pts"],"normal_text":"Ta normale : 65–91","score":86,"verdict_label":"Prêt","weighs":["Charge d'entraînement : −2,8 pts","Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"],"yesterday":66.0,"yesterday_text":"Hier : 66","verdict":"go"}}}
"""#

private let healthAdviceEngineJSON = #"""
{"rule_id":"recovery_streak_3","priority":1,"indicator":"hrv","title":"Allège ton volume de 20 % aujourd'hui","why":"Ta HRV est sous ta normale depuis 3 jours (38 ms aujourd'hui ; normale 46–52 ms). Une décharge reste ta décision.","sources":["normale"],"value":38.0,"normal":{"mean":49.3,"sd":3.31,"low":45.99,"high":52.61},"streak_days":3}
"""#

private let healthTodayTargetJSON = #"""
{"advice":{"data":{"advice":[],"advice_empty_text":"Rien à signaler : aucun écart défavorable aujourd'hui.","correlations_available":true,"missing_data":[],"training_today":true}},"date":"2026-12-06","energy":{"data":{"balance":null,"detail":"Dépense estimée jusqu'ici : 2 708 kcal. Le bilan s'affiche dès ta première saisie.","reason":"no_meals","state":"no_meals","title":"Aucun repas saisi aujourd'hui"}},"normals":{"data":{"items":[{"band_text":"normale 5 h 22 – 7 h 43","high":7.73,"key":"sleep_hours","low":5.36,"name":"Durée de sommeil","normal_text":"5 h 22 – 7 h 43","scale_max":9.33,"scale_min":4.18,"status":"above","status_text":"Au-dessus de ta normale","tone":"favorable","unit":"h","value":8.144935264719857,"value_text":"8 h 09"},{"band_text":"normale 4–10/10","high":9.34,"key":"sleep_quality","low":4.36,"name":"Qualité de sommeil","normal_text":"4–10/10","scale_max":10.0,"scale_min":1.87,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"/10","value":8.0,"value_text":"8/10"},{"band_text":"normale 28–67 ms","high":66.52,"key":"hrv","low":28.27,"name":"HRV","normal_text":"28–67 ms","scale_max":85.64,"scale_min":9.14,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"ms","value":63.006958377624116,"value_text":"63 ms"},{"band_text":"normale 72–82 bpm","high":82.82,"key":"resting_hr","low":71.78,"name":"FC repos","normal_text":"72–82 bpm","scale_max":88.34,"scale_min":62.48,"status":"below","status_text":"Sous ta normale","tone":"favorable","unit":"bpm","value":68.0,"value_text":"68 bpm"},{"band_text":"normale 69–92 bpm","high":92.1,"key":"hr_morning","low":68.35,"name":"FC matin","normal_text":"69–92 bpm","scale_max":103.97,"scale_min":53.12,"status":"below","status_text":"Sous ta normale","tone":"favorable","unit":"bpm","value":65.0,"value_text":"65 bpm"},{"band_text":"normale 77–109 bpm","high":108.33,"key":"hr_evening","low":77.4,"name":"FC soir","normal_text":"77–109 bpm","scale_max":123.79,"scale_min":61.94,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"bpm","value":101.0,"value_text":"101 bpm"},{"band_text":"normale 5 594–12 389 pas","high":12389.11,"key":"steps","low":5593.02,"name":"Pas (hier)","normal_text":"5 594–12 389 pas","scale_max":32385.04,"scale_min":2194.98,"status":"above","status_text":"Au-dessus de ta normale","tone":"favorable","unit":"pas","value":28987.0,"value_text":"28 987 pas"},{"band_text":"normale 390–736 kcal","high":736.66,"key":"active_energy","low":389.25,"name":"Énergie active (hier)","normal_text":"390–736 kcal","scale_max":1588.05,"scale_min":215.55,"status":"above","status_text":"Au-dessus de ta normale","tone":"neutral","unit":"kcal","value":1414.3410000000013,"value_text":"1 415 kcal"},{"band_text":"normale 3–8/10","high":7.27,"key":"energy_pre","low":3.84,"name":"Énergie du matin","normal_text":"3–8/10","scale_max":8.98,"scale_min":2.12,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"/10","value":6.0,"value_text":"6/10"},{"band_text":"normale 1–6/10","high":5.87,"key":"fatigue_perceived","low":1.47,"name":"Fatigue perçue","normal_text":"1–6/10","scale_max":8.07,"scale_min":0.0,"status":"within","status_text":"Dans ta normale","tone":"neutral","unit":"/10","value":4.0,"value_text":"4/10"},{"band_text":null,"high":null,"key":"spo2","low":null,"name":"SpO2","normal_text":null,"scale_max":null,"scale_min":null,"status":null,"status_text":"Pas encore de normale (6/14 jours)","tone":"neutral","unit":"%","value":97.2,"value_text":"97 %"},{"band_text":null,"high":null,"key":"wrist_temp","low":null,"name":"Température poignet","normal_text":null,"scale_max":null,"scale_min":null,"status":null,"status_text":"Pas encore de normale (6/14 jours)","tone":"neutral","unit":"°C","value":36.17,"value_text":"36,2 °C"},{"band_text":"cible 2 733 kcal","high":2733.0,"key":"calories","low":0.0,"name":"Calories (hier)","normal_text":"cible 2 733 kcal","reference":"target","scale_max":3416.25,"scale_min":0.0,"status":"above","status_text":"100 % de ta cible","tone":"favorable","unit":"kcal","value":2733.0,"value_text":"2 733 kcal"},{"band_text":"cible 180 g","high":180.0,"key":"proteines","low":0.0,"name":"Protéines (hier)","normal_text":"cible 180 g","reference":"target","scale_max":225.0,"scale_min":0.0,"status":"above","status_text":"100 % de ta cible","tone":"favorable","unit":"g","value":180.0,"value_text":"180 g"}]}},"recovery":{"data":{"holds":["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts","FC repos 68 bpm, sous ta normale (72–82 bpm) : +3,2 pts","Durée de sommeil 8 h 09, au-dessus de ta normale (5 h 22 – 7 h 43) : +2,2 pts"],"normal_text":"Ta normale : 65–91","score":86,"verdict":"go","verdict_label":"Prêt","weighs":["Charge d'entraînement : −2,8 pts","Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"],"yesterday":66.0,"yesterday_text":"Hier : 66"}}}
"""#

private let morningBriefNoPlanningJSON = #"""
{"date":"2026-12-06","session_today":null,"session_intensity":null,"session_error":"planning_changes unavailable","recommendation":"go","message":"Prêt — récupération 86. Pèse le plus : Charge d'entraînement : −2,8 pts. Tient le plus : HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts.","adjustments":[],"readiness_score":86,"readiness_verdict":"Prêt","readiness_weighs":["Charge d'entraînement : −2,8 pts","Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"],"readiness_holds":["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts","FC repos 68 bpm, sous ta normale (72–82 bpm) : +3,2 pts","Durée de sommeil 8 h 09, au-dessus de ta normale (5 h 22 – 7 h 43) : +2,2 pts"],"breathwork_yesterday":false,"meditation_yesterday":false,"engagement_streak":0}
"""#

private let morningBriefReadinessJSON = #"""
{"adjustments":[],"breathwork_yesterday":false,"date":"2026-12-06","engagement_streak":0,"meditation_yesterday":false,"message":"Prêt — récupération 86. Pèse le plus : Charge d'entraînement : −2,8 pts. Tient le plus : HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts.","recommendation":"go","session_intensity":"moderate","session_today":"Legs B","readiness_score":86,"readiness_verdict":"Prêt","readiness_weighs":["Charge d'entraînement : −2,8 pts","Ressenti 4/10, dans ta normale (1–6/10) : −1,8 pt"],"readiness_holds":["HRV 63 ms, dans ta normale (28–67 ms) : +4,3 pts","FC repos 68 bpm, sous ta normale (72–82 bpm) : +3,2 pts","Durée de sommeil 8 h 06, au-dessus de ta normale (5 h 22 – 7 h 43) : +2,2 pts"]}
"""#

private let morningBriefWithoutLSSJSON = #"""
{"adjustments":[],"breathwork_yesterday":false,"date":"2026-12-06","engagement_streak":0,"meditation_yesterday":false,"message":"Équilibre de vie 80/100 — récupération optimale. Legs B au programme.","recommendation":"go","session_intensity":"moderate","session_today":"Legs B"}
"""#

// MARK: - Catalogue C0b : édition par id, variante par id de source

final class CatalogueIdentityTests: XCTestCase {
    private let row: [String: Any] = ["id": "5b2f6c1e-0000-4000-8000-000000000001", "type": "barbell",
                                      "weight_type": "barbell", "rest_seconds": 120]

    private func formValues(id: String?) throws -> ExerciseCardResponse.FormValues {
        let json = id.map { #"{"id":"\#($0)","weight_type":"barbell","rest_seconds":120}"# } ?? #"{"weight_type":"barbell"}"#
        return try JSONDecoder.snake.decode(ExerciseCardResponse.FormValues.self, from: Data(json.utf8))
    }

    func testEditSendsIdNeverOriginalName() throws {
        let v = ExerciseFormValues(name: "Barbell Bench Press", try formValues(id: "5b2f6c1e-0000-4000-8000-000000000001"))
        let body = try XCTUnwrap(v.saveBody(editing: true, barWeightEquipment: ["barbell"]))
        XCTAssertEqual(body["id"] as? String, "5b2f6c1e-0000-4000-8000-000000000001")
        XCTAssertEqual(body["name"] as? String, "Barbell Bench Press")
        XCTAssertEqual(body["rest_seconds"] as? Int, 120)
        XCTAssertNil(body["original_name"])
    }

    func testEditWithoutIdRefusedNoNameFallback() throws {
        XCTAssertNil(ExerciseFormValues(name: "Bench Press", try formValues(id: nil)).saveBody(editing: true, barWeightEquipment: []))
    }

    func testCreationSendsNoId() throws {
        var v = ExerciseFormValues(); v.name = "New"
        XCTAssertNil(try XCTUnwrap(v.saveBody(editing: false, barWeightEquipment: []))["id"])
    }

    /// C5 : l'app n'envoie que les choix ; groupe, catégorie, type, badge, pattern, muscles = serveur.
    func testSaveBodySendsOnlyChoicesAndIsJSON() throws {
        var v = ExerciseFormValues()
        v.name = " Curl "; v.movement = "isolation_arm"; v.muscle = "Biceps"; v.equipment = "dumbbell"
        v.unilateral = true; v.notes = "  "
        let body = try XCTUnwrap(v.saveBody(editing: false, barWeightEquipment: ["barbell", "landmine"]))
        for derived in ["muscle_group", "category", "type", "load_profile", "pattern", "muscles", "level", "equipment"] {
            XCTAssertNil(body[derived], derived)
        }
        XCTAssertNil(body["bar_weight"])                       // haltères : pas de poids de barre
        XCTAssertEqual(body["name"] as? String, "Curl")
        XCTAssertEqual(body["is_unilateral"] as? Bool, true)
        XCTAssertTrue(body["tips"] is NSNull)
        XCTAssertTrue(body["rest_seconds"] is NSNull)          // jamais un Optional dans le JSON
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
        v.equipment = "landmine"; v.barWeight = "35"
        XCTAssertEqual(v.saveBody(editing: false, barWeightEquipment: ["barbell", "landmine"])?["bar_weight"] as? Double, 35)
    }

    func testVariantNameTakenIgnoresCaseAndSpaces() {
        let names = ["Bench Press", "Back Squat"]
        XCTAssertTrue(CreateVariantSheet.isNameTaken("  bench PRESS ", in: names))
        XCTAssertFalse(CreateVariantSheet.isNameTaken("DB Bench Press", in: names))
    }
}

// MARK: - Catalogue C4 : liste sur GET /api/catalogue (textes serveur)

final class CatalogueListTests: XCTestCase {
    /// Forme réelle de /api/catalogue (extrait prod 2026-12-08).
    private let json = """
    {"active_program": {"id": "6aa52a55", "name": "Hiver 2027"},
     "filters": {"muscles": [{"key": "Ischios", "label": "Ischios"}, {"key": "Quadriceps", "label": "Quadriceps"}],
                 "equipment": [{"key": "barbell", "label": "Barre"}, {"key": "bodyweight", "label": "Poids du corps"}],
                 "movements": [{"key": "hinge", "label": "Charnière / Hanche", "family": "Polyarticulaire"},
                               {"key": "squat", "label": "Squat / Quad", "family": "Polyarticulaire"}]},
     "exercises": [
       {"id": "rdl-id", "name": "Romanian Deadlift", "aliases": ["Barbell Romanian Deadlift"],
        "muscle_group": "Ischios", "equipment": "barbell", "movement": "hinge",
        "subtitle": "Barre · Charnière / Hanche · 3×4-6", "profile": {"key": "compound_heavy", "label": "Lourd"},
        "active_sessions": ["Legs A"]},
       {"id": "bj-id", "name": "Box Jump", "aliases": [], "muscle_group": "Quadriceps", "equipment": "bodyweight",
        "movement": "squat", "subtitle": "Poids du corps · Squat / Quad · 3×5",
        "profile": {"key": "explosive", "label": "Explosif"}, "active_sessions": []},
       {"id": null, "name": "Sans profil", "aliases": ["Élévation latérale"], "muscle_group": null, "equipment": null,
        "movement": null, "subtitle": "", "profile": null, "active_sessions": []}
     ]}
    """.data(using: .utf8)!

    private func decode() throws -> CatalogueListResponse {
        try JSONDecoder().decode(CatalogueListResponse.self, from: json)
    }

    func testDecodesServerTexts() throws {
        let d = try decode()
        XCTAssertEqual(d.activeProgram?.name, "Hiver 2027")
        let rdl = d.exercises[0]
        XCTAssertEqual(rdl.catalogueId, "rdl-id")
        XCTAssertEqual(rdl.subtitle, "Barre · Charnière / Hanche · 3×4-6")
        XCTAssertEqual(rdl.profile?.label, "Lourd")
        XCTAssertEqual(rdl.activeSessions, ["Legs A"])
        XCTAssertEqual(d.filters.movements.first?.family, "Polyarticulaire")
        XCTAssertNil(d.exercises[2].profile)
    }

    func testSearchMatchesAliases() throws {
        let e = try decode().exercises
        let r = CatalogueListResponse.filter(e, search: "barbell romanian", muscle: nil, equipment: nil,
                                             movement: nil, inActiveProgram: false)
        XCTAssertEqual(r.map(\.name), ["Romanian Deadlift"])
    }

    func testSearchIgnoresCaseAndAccents() throws {
        let e = try decode().exercises
        func names(_ q: String) -> [String] {
            CatalogueListResponse.filter(e, search: q, muscle: nil, equipment: nil, movement: nil, inActiveProgram: false).map(\.name)
        }
        XCTAssertEqual(names("ÉLÉVATION"), ["Sans profil"])
        XCTAssertEqual(names("elevation"), ["Sans profil"])
        XCTAssertEqual(names("ROMANIAN deadlift"), ["Romanian Deadlift"])
        XCTAssertEqual(names("rdl"), [])                 // aucun alias « RDL » en base : normal
    }

    func testFiltersCombine() throws {
        let e = try decode().exercises
        func names(_ m: String?, _ eq: String?, _ mv: String?, _ prog: Bool) -> [String] {
            CatalogueListResponse.filter(e, search: "", muscle: m, equipment: eq, movement: mv, inActiveProgram: prog).map(\.name)
        }
        XCTAssertEqual(names("Quadriceps", nil, nil, false), ["Box Jump"])
        XCTAssertEqual(names(nil, "barbell", nil, false), ["Romanian Deadlift"])
        XCTAssertEqual(names(nil, nil, "squat", false), ["Box Jump"])
        XCTAssertEqual(names(nil, nil, nil, true), ["Romanian Deadlift"])
        XCTAssertEqual(names(nil, nil, nil, false).count, 3)          // ordre serveur conservé
        XCTAssertEqual(names("Ischios", "bodyweight", nil, false), [])
    }
}


// MARK: - Catalogue C5 : fiche, choix du formulaire, encadré déduit (formes réelles du serveur)

final class CatalogueCardTests: XCTestCase {
    func testCardDecodes() throws {
        let json = #"""
        {"id":"a1","name":"Weighted Crunch","attributes":[{"label":"Prescription","value":"3×10-15 · Legs B · repos 120 s"}],
         "programs":[{"name":"Hiver 2027","active":true,"sessions":[{"name":"Legs B","prescription":"3×10-15"},{"name":"Push A","prescription":"2×10-15"}]}],
         "merged":{"text":"Inclut l'historique de Old Crunch"},
         "performance":{"kind":"best_load","label":"Meilleure charge","unit":"lb","current":70.0,"best":82.5,"current_text":"70 lb","best_text":"82.5 lb"},
         "progression":[{"date":"2026-11-01","value":70.0}],
         "last_sessions":[{"date":"2026-12-01","date_text":"1 déc.","summary":"70 lb × 12","from_name":null},{"date":"2026-06-01","date_text":"1 juin","summary":"60 lb × 15","from_name":"Old Crunch"}],
         "alternatives":[{"id":"b2","name":"Cable Crunch","subtitle":"Câble · Core / Gainage · 3×12"}],"form_values":{"id":"a1"}}
        """#
        guard case .card(let c) = try ExerciseCardResponse.decode(Data(json.utf8)) else { return XCTFail("fiche attendue") }
        XCTAssertEqual(c.programs.first?.sessions.map(\.prescription), ["3×10-15", "2×10-15"])
        XCTAssertEqual(c.lastSessions.map(\.fromName), [nil, "Old Crunch"])
        XCTAssertEqual(c.performance.bestText, "82.5 lb")
        XCTAssertEqual(c.lastSessions.map(\.dateText), ["1 déc.", "1 juin"])
        XCTAssertEqual(ExerciseFormValues.plain(2.5), "2.5")
        XCTAssertEqual(ExerciseFormValues.plain(5), "5")
    }

    func testEmptyPerformanceAndRedirect() throws {
        let empty = #"{"id":"a","name":"X","attributes":[],"programs":[],"merged":null,"performance":{"kind":null,"label":null,"unit":null,"current":null,"best":null,"current_text":null,"best_text":null},"progression":[],"last_sessions":[],"alternatives":[],"form_values":{}}"#
        guard case .card(let c) = try ExerciseCardResponse.decode(Data(empty.utf8)) else { return XCTFail() }
        XCTAssertNil(c.performance.current)
        guard case .redirect(let id) = try ExerciseCardResponse.decode(Data(#"{"redirect_id":"b2"}"#.utf8)) else { return XCTFail() }
        XCTAssertEqual(id, "b2")
    }

    func testFormOptionsAndDeduction() throws {
        let opts = #"{"movements":[{"family":"Isolation","options":[{"key":"isolation_arm","label":"Isolation bras"}]}],"muscles":[{"group":"Dos","muscles":["Grand dorsal","Thoracique"]}],"equipment":[{"key":"barbell","label":"Barre"}],"tracking":[{"key":"reps","label":"Reps / charge"}],"bar_weight_equipment":["barbell","landmine"],"secondary_max":3,"rest":[{"seconds":120,"label":"2 min"}]}"#
        let o = try ExerciseFormOptions.decode(Data(opts.utf8))
        XCTAssertEqual(o.barWeightEquipment, ["barbell", "landmine"])
        XCTAssertEqual(o.secondaryMax, 3)
        let d = try ExerciseDeduction.decode(Data(#"{"items":[{"label":"Groupe","value":"Biceps"}],"errors":["Choisis le muscle principal"]}"#.utf8))
        XCTAssertEqual(d.items.first?.value, "Biceps")
        XCTAssertEqual(d.errors, ["Choisis le muscle principal"])
        XCTAssertEqual(o.rest.first?.label, "2 min")
    }

    /// Enregistrer grisé tant que l'encadré déduit affiche une erreur (ou n'est pas encore chargé).
    func testCanSaveRequiresDeductionWithoutError() {
        var v = ExerciseFormValues()
        v.name = "Curl"; v.movement = "isolation_arm"; v.equipment = "dumbbell"; v.rest = 60; v.scheme = "3x10"
        let ok = ExerciseDeduction(items: [.init(label: "Groupe", value: "Biceps")], errors: [])
        XCTAssertTrue(v.canSave(deduction: ok))
        XCTAssertFalse(v.canSave(deduction: nil))
        XCTAssertFalse(v.canSave(deduction: ExerciseDeduction(items: [], errors: ["Choisis le muscle principal"])))
        v.rest = nil
        XCTAssertFalse(v.canSave(deduction: ok))
    }
}


extension JSONDecoder {
    static var snake: JSONDecoder { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }
}

// MARK: - Catalogue C6 : sélecteur unique (GET /api/exercise_picker)

final class ExercisePickerTests: XCTestCase {
    private let json = #"""
    {"target":{"title":"Ajouter à Push A","muscles":["Pectoral moyen"]},
     "sections":[{"key":"suggested","title":"Suggestions","items":[{"id":"a","name":"Dips","subtitle":"Poids du corps · Poussée","reason":"Pectoral moyen · fait 3 fois","present":false,"scheme":"3x8-10","aliases":[]}]},
                 {"key":"recent","title":"Récents","items":[]},
                 {"key":"all","title":"Tout le catalogue","items":[
                    {"id":"a","name":"Dips","subtitle":"x","reason":null,"present":false,"scheme":"3x8-10","aliases":["Dips aux barres"]},
                    {"id":"b","name":"Élévations latérales","subtitle":"x","reason":null,"present":true,"scheme":null,"aliases":["Lateral Raise"]}]}]}
    """#

    func testDecodeSearchAndScheme() throws {
        let r = try ExercisePickerResponse.decode(Data(json.utf8))
        XCTAssertEqual(r.target.title, "Ajouter à Push A")
        XCTAssertEqual(r.search("elevations").map(\.name), ["Élévations latérales"])   // casse + accents
        XCTAssertEqual(r.scheme(for: "Dips"), "3x8-10")
        XCTAssertNil(r.scheme(for: "Élévations latérales"))
        XCTAssertTrue(r.sections[2].items[1].present)
        XCTAssertEqual(r.search("lateral raise").map(\.name), ["Élévations latérales"])   // alias, casse
        XCTAssertEqual(r.search("barres").map(\.name), ["Dips"])                          // alias
    }

    func testFormRequiresPrescriptionNoDefault() {
        var v = ExerciseFormValues()
        XCTAssertEqual("", v.scheme)                                     // plus de « 3x8-12 » pré-rempli
        v.name = "X"; v.movement = "hinge"; v.equipment = "barbell"; v.rest = 90
        let ok = ExerciseDeduction(items: [], errors: [])
        XCTAssertFalse(v.canSave(deduction: ok))
        v.scheme = "  "; XCTAssertFalse(v.canSave(deduction: ok))
        v.scheme = "3x6-10"; XCTAssertTrue(v.canSave(deduction: ok))
    }

    func testURLCarriesContextSessionAndReplace() throws {
        let url = try XCTUnwrap(ExercisePickerSheet.url(context: .active, sessionId: "s1", replaceId: "e 2"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.map(\.name), ["context", "session_id", "replace_id"])
        XCTAssertEqual(items.map(\.value), ["active", "s1", "e 2"])
        let bonus = try XCTUnwrap(ExercisePickerSheet.url(context: .bonus, sessionId: nil, replaceId: nil))
        XCTAssertEqual(URLComponents(url: bonus, resolvingAgainstBaseURL: false)?.queryItems?.count, 1)
    }

    func testCardFormValuesPrefillForm() throws {
        let fv = try JSONDecoder.snake.decode(ExerciseCardResponse.FormValues.self, from: Data(#"{"id":"x","alternate_name":"RDL","movement_pattern":"hinge","muscle_specific":"Ischio-jambiers","secondary_muscles":["Fessiers"],"weight_type":"barbell","tracking_type":"reps","default_scheme":"3x6-10","rest_seconds":180,"increment":5.0,"bar_weight":45.0,"is_unilateral":false,"tips":"Hanches en arrière"}"#.utf8))
        let v = ExerciseFormValues(name: "Romanian Deadlift", fv)
        XCTAssertEqual([v.alias, v.movement, v.muscle, v.equipment, v.scheme, v.increment, v.barWeight, v.notes],
                       ["RDL", "hinge", "Ischio-jambiers", "barbell", "3x6-10", "5", "45", "Hanches en arrière"])
        XCTAssertEqual(v.rest, 180)
    }
}
