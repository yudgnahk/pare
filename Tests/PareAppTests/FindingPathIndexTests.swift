import PareCore
import XCTest
@testable import PareApp

final class FindingPathIndexTests: XCTestCase {
    private let path = "/nonexistent/pare-fixture/shop/node_modules"

    private func finding(_ category: ScanCategory, _ risk: RiskLevel, bytes: Int64 = 1) -> ScanFinding {
        ScanFinding(category: category, riskLevel: risk, reason: "Test", path: path, sizeBytes: bytes, lastUsed: nil, confidence: 1)
    }

    func testANoteOnTheSamePathNeverHidesTheRow() {
        let row = finding(.projectArtifacts, .review)
        let note = finding(.diagnostics, .advanced)
        for findings in [[row, note], [note, row]] {
            XCTAssertEqual(FindingPathIndex.make(findings)[path]?.riskLevel, .review)
        }
    }

    func testTheLaterOfTwoRowsAndANoteAloneStay() {
        let rows = [finding(.projectArtifacts, .safe, bytes: 1), finding(.projectArtifacts, .safe, bytes: 2)]
        XCTAssertEqual(FindingPathIndex.make(rows)[path]?.sizeBytes, 2)
        XCTAssertEqual(FindingPathIndex.make([finding(.diagnostics, .advanced)])[path]?.category, .diagnostics)
    }
}
