import XCTest
@testable import PareCore

/// The one place that cuts an explain-only list to its largest rows and counts the rest.
final class ExplainOnlyFindingsTests: XCTestCase {

    private let rule = LargeFilesRule()

    private func candidate(
        _ name: String, bytes: Int64, lastUsed: Date? = nil, isSizeComplete: Bool = true
    ) -> ExplainOnlyCandidate {
        ExplainOnlyCandidate(
            url: URL(fileURLWithPath: "/x/\(name)"), bytes: bytes, lastUsed: lastUsed,
            headline: "Row \(name)", action: "Do \(name)", isSizeComplete: isSizeComplete
        )
    }

    func testLargestComeFirstAndTheLastRowCountsTheRest() {
        let candidates = [
            candidate("small", bytes: 1), candidate("b", bytes: 5), candidate("a", bytes: 5), candidate("big", bytes: 9),
        ]

        let findings = ExplainOnlyFindings.largest(candidates, limit: 2, rule: rule)

        XCTAssertEqual(findings.map(\.path), ["/x/big", "/x/a"], "equal sizes go by path")
        XCTAssertEqual(findings.map(\.reason), ["Row big — Do big", "Row a (+2 more) — Do a"])
    }

    func testNothingIsCountedWhenEveryRowFits() {
        let findings = ExplainOnlyFindings.largest([candidate("a", bytes: 1), candidate("b", bytes: 2)], limit: 2, rule: rule)

        XCTAssertEqual(findings.map(\.reason), ["Row b — Do b", "Row a — Do a"])
        XCTAssertTrue(ExplainOnlyFindings.largest([], limit: 2, rule: rule).isEmpty)
    }

    func testRuleAndCandidateFieldsReachTheFinding() throws {
        let date = Date(timeIntervalSince1970: 1_000)
        let cut = candidate("cut", bytes: 7, lastUsed: date, isSizeComplete: false)

        let finding = try XCTUnwrap(ExplainOnlyFindings.largest([cut], limit: 5, rule: rule).first)

        XCTAssertEqual(finding.category, rule.category)
        XCTAssertEqual(finding.riskLevel, rule.riskLevel)
        XCTAssertEqual(finding.confidence, rule.confidence)
        XCTAssertEqual(finding.sizeBytes, 7)
        XCTAssertEqual(finding.lastUsed, date)
        XCTAssertEqual(finding.annotations, [.explainOnly(action: "Do cut")])
        XCTAssertFalse(finding.isSizeComplete)
    }
}
