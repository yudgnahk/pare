import XCTest
import PareCore
@testable import PareApp

final class DiagnosticLinesTests: XCTestCase {

    private func finding(
        _ category: ScanCategory = .diagnostics, risk: RiskLevel = .advanced, reason: String = "r",
        path: String = "/p", bytes: Int64 = 1, annotations: [FindingAnnotation] = [.explainOnly(action: "Do it")]
    ) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: reason, path: path, sizeBytes: bytes,
            lastUsed: nil, confidence: 1, annotations: annotations
        )
    }

    func testNoDiagnosticsYieldsNoLines() {
        XCTAssertTrue(DiagnosticLine.lines(from: []).isEmpty)
        XCTAssertTrue(DiagnosticLine.lines(from: [finding(.userCaches, risk: .safe, annotations: [])]).isEmpty)
    }

    func testNonDiagnosticAndNonExplainOnlyFindingsAreIgnored() {
        let lines = DiagnosticLine.lines(from: [
            finding(.userCaches, risk: .safe, path: "/cache", annotations: [.explainOnly(action: "x")]),
            finding(.developerPackageCaches, risk: .advanced, path: "/go", annotations: [.workingSet(selfTrimDays: 5)]),
            finding(.diagnostics, path: "/bare", annotations: []),
        ])
        XCTAssertTrue(lines.isEmpty)
    }

    func testUsesExplainOnlyActionAndReasonHeadline() {
        let lines = DiagnosticLine.lines(from: [
            finding(reason: "4.1 GB of swap in use — close apps", path: "/swap", annotations: [.explainOnly(action: "Restart Chrome")]),
        ])
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].headline, "4.1 GB of swap in use")
        XCTAssertEqual(lines[0].action, "Restart Chrome")
    }

    func testHeadlineWithoutSeparatorKeepsReasonWithoutTrailingPeriod() {
        let lines = DiagnosticLine.lines(from: [finding(reason: "Memory ran short twice.")])
        XCTAssertEqual(lines[0].headline, "Memory ran short twice")
    }

    func testMemoryPressureHeadlineKeepsShortageCountAndSwapWarning() {
        let reason = "Ran out of memory on Dec 1, 2026 at 9:00; largest process was Xcode (2 GB)."
            + " Other large processes: Safari (1 GB). 3 memory shortages in the last 7 days."
            + " Low disk space coincides with high swap use; free disk so swap can grow."
        let headline = DiagnosticLine.lines(from: [finding(reason: reason)])[0].headline

        XCTAssertTrue(headline.contains("largest process was Xcode (2 GB)"), headline)
        XCTAssertTrue(headline.contains("Other large processes: Safari (1 GB)"), headline)
        XCTAssertTrue(headline.contains("3 memory shortages in the last 7 days"), headline)
        XCTAssertTrue(headline.hasSuffix("free disk so swap can grow"), headline)
    }

    func testLineCarriesTheRulesButton() {
        let lines = DiagnosticLine.lines(from: [
            finding(path: "/icloud", bytes: 2, annotations: [.explainOnly(action: "Free up iCloud storage"), .noteAction(.openICloudStorage)]),
            finding(path: "/plain", bytes: 1),
        ])
        XCTAssertEqual(lines.map(\.button), [.openICloudStorage, nil])
    }

    func testDeletedFilesHoldersFoldIntoOneLineSizedAsTheirSum() {
        func holder(_ name: String, bytes: Int64, pid: Int32, system: Bool) -> ScanFinding {
            let identity = DeletedFilesHolder(command: name, displayName: name, pids: [pid], isSystem: system)
            return finding(path: "/\(name)", bytes: bytes, annotations: [.explainOnly(action: "Restart \(name)"), .deletedFilesHolder(identity)])
        }
        let lines = DiagnosticLine.lines(from: [
            holder("node", bytes: 30_000_000, pid: 10, system: false),
            finding(path: "/swap", bytes: 40_000_000),
            holder("linkd", bytes: 20_000_000, pid: 20, system: true),
        ])
        XCTAssertEqual(lines.map(\.sizeBytes), [50_000_000, 40_000_000])
        XCTAssertEqual(lines[0].button, .showProcesses(pids: [10]))
    }

    func testLargestFirstThenPathForTies() {
        let lines = DiagnosticLine.lines(from: [
            finding(path: "/b", bytes: 5), finding(path: "/big", bytes: 50), finding(path: "/a", bytes: 5),
        ])
        XCTAssertEqual(lines.map(\.id), ["/big", "/a", "/b"])
    }
}
