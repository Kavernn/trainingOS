import XCTest
@testable import TrainingOS

/// Lot 3.5 : la phase « Build stamp » a écrit le commit compilé dans l'app hôte ; sans elle, « build inconnu ».
final class BuildStampTests: XCTestCase {
    func testHostAppCarriesCompiledCommit() {
        let label = BuildStamp.label()
        print("BUILD-STAMP \(label)")
        XCTAssertNotNil(label.range(of: #"^build [0-9a-f]{8,}\+? · \d{4}-\d{2}-\d{2} \d{2}:\d{2}$"#, options: .regularExpression), label)
        XCTAssertEqual(BuildStamp.label(Bundle(for: Self.self)), "build inconnu")
    }
}
