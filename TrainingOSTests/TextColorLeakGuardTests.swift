import XCTest

/// Garde-fou lisibilité (scan du code source de Views/) : premier plan en gris/couleur système,
/// `.secondary`/`.tertiary` ou `….opacity(x)` = fuite hors des jetons du thème.
/// Cliquet : le plafond ne fait que baisser (abaissé à la valeur réelle à chaque lot), 0 à la fin du chantier.
final class TextColorLeakGuardTests: XCTestCase {

    static let ceiling = 493

    /// Couleur système en tête d'argument ou dans une branche de ternaire (`c ? .black : x`), opacité, ou couleur codée en dur (Color(white:), Color(red:), Color(hex:)).
    static let pattern = #"\.foreground(Color|Style)\(([^()]*[?:] *)?(Color)?\.(gray|secondary|tertiary|white|black|red|orange|yellow|green|blue|purple|pink|cyan|mint|teal|indigo|brown)\b|\.foreground(Color|Style)\([^)]*\.opacity\(|\.foreground(Color|Style)\([^)]*Color\((white|red|hex)"#

    func testNoNewForegroundColorLeakInViews() throws {
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Views")
        let regex = try NSRegularExpression(pattern: Self.pattern)
        let files = FileManager.default.enumerator(at: views, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty, "Views/ introuvable depuis \(views.path)")
        var count = 0
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
            where regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                count += 1
            }
        }
        XCTAssertLessThanOrEqual(count, Self.ceiling, "Nouvelle fuite de couleur de texte dans Views/ : utiliser les jetons du thème")
        print("FUITES TEXTE \(count) / plafond \(Self.ceiling)")
    }
}
