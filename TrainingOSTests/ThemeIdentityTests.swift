import XCTest
import SwiftUI
@testable import TrainingOS

/// Lot A (thèmes, 2026-12-08) : les réglages ThemeIdentity reproduisent EXACTEMENT l'ancien rendu.
/// L'oracle ci-dessous est la copie de la logique d'avant le lot A (branches `.arctic`,
/// `.electricLight` et surgical d'AppTheme.swift / Extensions.swift / DashboardHeroState.swift
/// au commit 9f7d73c2). Comparaison des couleurs résolues (clair et sombre), pour les 21 thèmes.
@MainActor
final class ThemeIdentityTests: XCTestCase {

    private enum LegacyOracle {
        static func surgical(_ o: AppThemeOption) -> Bool { o.colors.accentDistribution == .surgical }
        static func accent(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.accent : (surgical(o) ? .white : o.colors.accent)
        }
        static func accentLight(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.accentLight : (surgical(o) ? .white.opacity(0.7) : o.colors.accentLight)
        }
        static func onAccent(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.onAccent : (surgical(o) ? .black : o.colors.onAccent)
        }
        static func danger(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.danger : (surgical(o) ? Color(white: 0.72) : o.colors.danger)
        }
        static func success(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.success : (surgical(o) ? Color(white: 0.68) : o.colors.success)
        }
        static func warning(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.warning : (surgical(o) ? Color(white: 0.55) : o.colors.warning)
        }
        static func info(_ o: AppThemeOption) -> Color {
            o == .arctic ? o.colors.info : (surgical(o) ? Color(white: 0.50) : o.colors.info)
        }
        static func trendPositive(_ o: AppThemeOption) -> Color {
            if o == .arctic { return success(o) }
            return surgical(o) ? Color(white: 0.68) : o == .electricLight ? Color(hex: "FFFF33") : Color(hex: "34C759")
        }
        static func trendNeutral(_ o: AppThemeOption) -> Color {
            if o == .arctic { return warning(o) }
            return surgical(o) ? Color(white: 0.50) : Color(hex: "FF9500")
        }
        static func trendNegative(_ o: AppThemeOption) -> Color {
            if o == .arctic { return danger(o) }
            return surgical(o) ? Color(white: 0.35) : Color(hex: "FF6B6B")
        }
        static func accentOnSurface(_ o: AppThemeOption) -> Color {
            o == .electricLight ? Color(hex: "FFFF33") : accent(o)
        }
        static func moonlight(_ o: AppThemeOption) -> Color { surgical(o) ? Color(white: 0.80) : Color(hex: "E8EDF5") }
        static func statusGreen(_ o: AppThemeOption) -> Color {
            if o == .arctic { return success(o) }
            return surgical(o) ? Color(white: 0.68) : .green
        }
        static func statusOrange(_ o: AppThemeOption) -> Color {
            if o == .arctic { return warning(o) }
            return surgical(o) ? Color(white: 0.55) : .orange
        }
        static func statusBlue(_ o: AppThemeOption) -> Color {
            if o == .arctic { return info(o) }
            return surgical(o) ? Color(white: 0.50) : o == .electricLight ? info(o) : .blue
        }
        static func statusPurple(_ o: AppThemeOption) -> Color { surgical(o) ? Color(white: 0.58) : .purple }
        static func statusYellow(_ o: AppThemeOption) -> Color { surgical(o) ? Color(white: 0.62) : .yellow }
        static func statusCyan(_ o: AppThemeOption) -> Color {
            surgical(o) ? Color(white: 0.52) : o == .electricLight ? o.colors.chartPalette[1] : .cyan
        }
        static func statusRed(_ o: AppThemeOption) -> Color {
            if o == .arctic { return danger(o) }
            return surgical(o) ? Color(white: 0.72) : .red
        }
        static func heroSurgical(_ o: AppThemeOption) -> Bool { o != .arctic && surgical(o) }
    }

    private func rgba(_ color: Color, _ style: UIUserInterfaceStyle) -> [Int] {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 1000).rounded()) }
    }

    private func assertSame(_ new: Color, _ old: Color, _ label: String, _ theme: AppThemeOption,
                            file: StaticString = #filePath, line: UInt = #line) {
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertEqual(rgba(new, style), rgba(old, style), "\(theme.rawValue).\(label) [\(style == .light ? "clair" : "sombre")]",
                           file: file, line: line)
        }
    }

    func testIdentityReproducesLegacyColorsForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        typealias O = LegacyOracle
        for t in AppThemeOption.allCases {
            AppTheme.shared.selectedTheme = t
            let checks: [(String, Color, Color)] = [
                ("accent", Color.forge, O.accent(t)),
                ("accentLight", Color.forgeDeep, O.accentLight(t)),
                ("onAccent", Color.onAccent, O.onAccent(t)),
                ("danger", Color.appDanger, O.danger(t)),
                ("success", Color.appSuccess, O.success(t)),
                ("warning", Color.appWarning, O.warning(t)),
                ("info", Color.appInfo, O.info(t)),
                ("trendPositive", Color.trendPositive, O.trendPositive(t)),
                ("trendNeutral", Color.trendNeutral, O.trendNeutral(t)),
                ("trendNegative", Color.trendNegative, O.trendNegative(t)),
                ("accentOnSurface", Color.accentOnSurface, O.accentOnSurface(t)),
                ("moonlight", Color.moonlight, O.moonlight(t)),
                ("statusGreen", Color.statusGreen, O.statusGreen(t)),
                ("statusOrange", Color.statusOrange, O.statusOrange(t)),
                ("statusBlue", Color.statusBlue, O.statusBlue(t)),
                ("statusPurple", Color.statusPurple, O.statusPurple(t)),
                ("statusYellow", Color.statusYellow, O.statusYellow(t)),
                ("statusCyan", Color.statusCyan, O.statusCyan(t)),
                ("statusRed", Color.statusRed, O.statusRed(t)),
                ("previewAccent", t.resolvedPreviewAccent, O.accent(t)),
                ("previewAccentLight", t.resolvedPreviewAccentLight, O.accentLight(t)),
                ("previewOnAccent", t.resolvedPreviewOnAccent, O.onAccent(t)),
                ("previewSuccess", t.resolvedPreviewSuccess, O.success(t)),
                ("previewWarning", t.resolvedPreviewWarning, O.warning(t)),
                ("previewInfo", t.resolvedPreviewInfo, O.info(t)),
                ("previewDanger", t.resolvedPreviewDanger, O.danger(t)),
            ]
            for (label, new, old) in checks { assertSame(new, old, label, t) }
            XCTAssertEqual(DashboardHeroState.isSurgicalTheme, O.heroSurgical(t), "\(t.rawValue).heroSurgical")
        }
    }

    /// A2 : fond, halos, matière = rendu d'avant le lot A (AuroraGradientLayer, `!= .electricLight`, fill surfaceCard).
    func testBackgroundHalosAndMaterialMatchLegacyRendering() {
        for t in AppThemeOption.allCases {
            let id = t.identity
            XCTAssertEqual(id.ambientHalos, t != .electricLight, "\(t.rawValue).ambientHalos")
            XCTAssertNil(id.material, "\(t.rawValue).material")
            switch id.background {
            case .solid:
                XCTAssertNotEqual(t, .aurora, "aurora doit garder son fond animé")
            case .gradient:
                XCTFail("\(t.rawValue) : aucun thème n'avait de dégradé fixe")
            case .animated(let base, let overlay, let period):
                XCTAssertEqual(t, .aurora, "\(t.rawValue) : seul Aurora était animé")
                XCTAssertEqual(base.colors, [Color(hex: "0B3D2E"), Color(hex: "0E4D5C"), Color(hex: "2A1B4D")])
                XCTAssertEqual(base.start, .topLeading); XCTAssertEqual(base.end, .bottomTrailing)
                XCTAssertEqual(overlay.colors, [Color(hex: "0E4D5C"), Color(hex: "2A1B4D"), Color(hex: "0B3D2E")])
                XCTAssertEqual(overlay.start, .bottomLeading); XCTAssertEqual(overlay.end, .topTrailing)
                XCTAssertEqual(period, 8)
            }
        }
    }

    /// A3 : police du corps = police système d'avant le lot A (mêmes tailles, graisses, design .default).
    func testBodyFontsMatchLegacySystemFontsForEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        for t in AppThemeOption.allCases {
            AppTheme.shared.selectedTheme = t
            XCTAssertEqual(Font.appHeadline, Font.system(size: 17, weight: .semibold, design: .default), t.rawValue)
            XCTAssertEqual(Font.appBody, Font.system(size: 15, weight: .regular, design: .default), t.rawValue)
            XCTAssertEqual(Font.appLabel, Font.system(size: 13, weight: .medium, design: .default), t.rawValue)
            XCTAssertEqual(Font.appCaption, Font.system(size: 11, weight: .regular, design: .default), t.rawValue)
            XCTAssertEqual(Font.appCaption(scale: 0.9), Font.system(size: 11 * 0.9, weight: .regular, design: .default), t.rawValue)
            XCTAssertEqual(Font.appMicro, Font.system(size: 9, weight: .regular, design: .default), t.rawValue)
        }
    }

    /// A3 : police embarquée absente → police système de repli ; présente → police nommée.
    func testCustomFontFallsBackToSystemWhenMissing() {
        XCTAssertEqual(ThemeFontRegistry.registered, [], "aucune police embarquée à ce jour")
        let missing = ThemeFont.custom(postScriptName: "TrainingOS-PoliceAbsente", fallback: .rounded)
        XCTAssertEqual(missing.font(size: 15, weight: .bold), Font.system(size: 15, weight: .bold, design: .rounded))
        let installed = ThemeFont.custom(postScriptName: "Georgia", fallback: .serif)   // police iOS
        XCTAssertTrue(ThemeFontRegistry.isAvailable("Georgia"))
        XCTAssertEqual(installed.font(size: 15, weight: .bold), Font.custom("Georgia", fixedSize: 15).weight(.bold))
    }

    /// onSuccess (nouveau, aucun lecteur encore) : texte sur fond plein appSuccess ≥ 4,5:1 dans les 21 thèmes.
    func testOnSuccessMeetsWCAGOnEveryTheme() {
        let saved = AppTheme.shared.selectedTheme
        defer { AppTheme.shared.selectedTheme = saved }
        func luminance(_ c: [Int]) -> Double {
            func lin(_ v: Int) -> Double { let x = Double(v) / 1000; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2])
        }
        for t in AppThemeOption.allCases {
            AppTheme.shared.selectedTheme = t
            let style: UIUserInterfaceStyle = t.preferredColorScheme == .light ? .light : .dark
            let a = luminance(rgba(.onSuccess, style)), b = luminance(rgba(.appSuccess, style))
            let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(t.rawValue) onSuccess/success = \(ratio)")
        }
    }
}
