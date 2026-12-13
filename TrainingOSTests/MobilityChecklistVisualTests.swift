import XCTest
import SwiftUI
import UIKit
@testable import TrainingOS

@MainActor
final class MobilityChecklistVisualTests: XCTestCase {
    /// Payload serveur d'une séance mobilité / mixte : exercices de mobilité sans séries lisibles (« Fait »).
    private static func mobilityRecap(_ names: [String], onlyMobility: Bool) throws -> SessionRecap {
        let lines = names.map { n in
            let mobility = n.hasPrefix("M")
            return """
            {"name": "\(n)", "tracking": "\(mobility ? "mobility" : "reps")", "is_bonus": false, "set_count": \(mobility ? 1 : 3),
             "sets": \(mobility ? "[]" : #"[{"weight": 100, "reps": 8, "rir": 2}, {"weight": 100, "reps": 8, "rir": 2}, {"weight": 100, "reps": 8, "rir": 2}]"#),
             "last_sets": null, "title": \(mobility ? "null" : "\"Nouveau\""), "subtitle": null,
             "trend": \(mobility ? "null" : "\"up\""), "curve": []}
            """
        }.joined(separator: ",")
        let json = """
        {"date": "2098-10-08", "session_name": "\(onlyMobility ? "Mobilité" : "Séance mixte")", "volume": \(onlyMobility ? "null" : "4800"),
         "volume_delta_pct": null, "volume_delta_on_common_exercises": false, "duration_min": 12, "rpe": \(onlyMobility ? "null" : "7"),
         "set_count": \(onlyMobility ? 2 : 8), "exercise_count": \(names.count), "bonus_count": 0,
         "effort": \(onlyMobility ? "null" : #"{"kind": "rpe", "value": 7}"#), "records": [], "exercises": [\(lines)],
         "comparison": null, "verdict": null}
        """
        return try APIService.decoder.decode(SessionRecap.self, from: Data(json.utf8))
    }

    func testMixedAndChecklistOnlyFinishAndRecapElectricAndLight() async throws {
        let old = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.applyTheme(old) }
        for theme in [AppThemeOption.arcade, .expedition] {
            AppTheme.shared.applyTheme(theme)
            for onlyMobility in [false, true] {
                let names = onlyMobility ? ["M1", "M2"] : ["Strength A", "Strength B", "M1", "M2"]
                let tracked = WorkoutCompletion.trackedNames(names, tracking: ["M1": "mobility", "M2": "mobility"])
                let logs = Dictionary(uniqueKeysWithValues: tracked.map { ($0, DayComposerFinishRig.log($0, source: .morning)) })
                let screens: [(String, AnyView)] = [
                    ("checklist", AnyView(VStack(spacing: 16) {
                        ExerciseCard(name: "M1", scheme: "Mobilité douce", weightData: nil,
                            trackingType: "mobility", logResult: .constant(nil),
                            isChecked: true, onCheckToggle: {}, sessionDate: "mobility-visual-fixture")
                        ExerciseCard(name: "M2", scheme: "Mobilité douce", weightData: nil,
                            trackingType: "mobility", logResult: .constant(nil),
                            isChecked: false, onCheckToggle: {}, sessionDate: "mobility-visual-fixture")
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.appBg))),
                    ("finish", AnyView(FinishSessionSheet(exercises: tracked, logResults: logs, elapsedMin: 12,
                        rpe: .constant(7), comment: .constant(""), onSubmit: { _ in }))),
                    ("recap", AnyView(SessionRecapSheet(recap: try Self.mobilityRecap(tracked, onlyMobility: onlyMobility))))
                ]
                for (name, screen) in screens {
                    let host = UIHostingController(rootView: screen.environment(\.colorScheme, theme == .expedition ? .light : .dark))
                    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 1100))
                    window.rootViewController = host; window.makeKeyAndVisible()
                    defer { window.isHidden = true; window.rootViewController = nil }
                    host.view.layoutIfNeeded()
                    try await Task.sleep(nanoseconds: 700_000_000)
                    let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                        host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("mobility-\(theme.rawValue)-\(onlyMobility)-\(name).png")
                    try XCTUnwrap(image.pngData()).write(to: file)
                    print("MOBILITY_VISUAL \(file.path)")
                }
            }
        }
    }
}
