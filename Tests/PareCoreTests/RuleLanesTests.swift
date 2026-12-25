import XCTest
@testable import PareCore

/// Rules run side by side; the report must read as if they had run one after another.
final class RuleLanesTests: XCTestCase {

    private let environment = ScanEnvironment(homeDirectory: URL(fileURLWithPath: "/Users/test"), systemApplicationDirectories: [])

    /// Regression guard: an earlier parallel version lost results when traversal rules opened their own task group.
    func testMixedRulesKeepEveryFindingInRuleOrder() async {
        let rules: [any ScanRule] = (0..<40).map { index in
            index.isMultiple(of: 2) ? StubRule(id: "\(index)", kind: .custom) : StubRule(id: "\(index)", kind: .traversal)
        }
        let persistURL = FileManager.default.temporaryDirectory.appendingPathComponent("pare_lanes_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: persistURL) }

        for _ in 0..<5 {
            let runner = ScanRunner(
                environment: environment, traversal: OneFileTraversal(), cache: ScanMetadataCache(persistURL: persistURL)
            )
            let report = await runner.run(rules: rules)

            XCTAssertEqual(report.findings.map(\.path), (0..<40).map { "/Users/test/\($0)/file" })
        }
    }

    func testProgressCountsEveryRuleOnce() async {
        let log = Log()
        let rules = (0..<12).map { StubRule(id: "\($0)", kind: .custom) }

        _ = await ScanRunner(environment: environment).run(rules: rules) { completed, total, title in
            log.add("\(completed)/\(total)")
            log.add(title)
        }

        XCTAssertEqual(log.all.filter { $0.contains("/") }, (1...12).map { "\($0)/12" })
        XCTAssertEqual(Set(log.all.filter { !$0.contains("/") }), Set(rules.map(\.title)))
    }

    func testEveryRuleIsPreparedBeforeAnyScans() async {
        let log = Log()
        let rules = (0..<8).map { StubRule(id: "\($0)", kind: .custom, log: log) }

        _ = await ScanRunner(environment: environment).run(rules: rules)

        XCTAssertEqual(Array(log.all.prefix(8)), (0..<8).map { "prepare \($0)" })
        XCTAssertEqual(log.all.count, 16)
    }

    func testSlowRulesStartFirst() async {
        let log = Log()
        let rules = [
            StubRule(id: "a", kind: .custom, log: log), StubRule(id: "b", kind: .custom, startsEarly: true, log: log),
            StubRule(id: "c", kind: .custom, log: log), StubRule(id: "d", kind: .custom, startsEarly: true, log: log),
        ]

        let lanes = RuleLanes(rules: rules, environment: environment, count: 1)
        var landed: [Int] = []
        for await (index, _) in lanes.outcomes { landed.append(index) }

        XCTAssertEqual(landed, [1, 3, 0, 2])
        XCTAssertEqual(log.all, ["scan b", "scan d", "scan a", "scan c"])
    }

    func testFailedRuleDoesNotStopTheOthers() async {
        let rules = [StubRule(id: "bad", kind: .failing), StubRule(id: "good", kind: .custom)]

        let report = await ScanRunner(environment: environment).run(rules: rules)

        XCTAssertEqual(report.ruleFailures.map(\.ruleID), ["bad"])
        XCTAssertEqual(report.findings.map(\.path), ["/Users/test/good/file"])
    }

    func testCancelledScanStartsNoFurtherRules() async {
        let log = Log()
        let rules = (0..<50).map { StubRule(id: "\($0)", kind: .waitsForCancel, log: log) }
        let runner = ScanRunner(environment: environment)

        let scan = Task { await runner.run(rules: rules) }
        while !log.all.contains(where: { $0.hasPrefix("scan") }) { await Task.yield() }
        scan.cancel()
        let report = await scan.value

        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertLessThanOrEqual(log.all.filter { $0.hasPrefix("scan") }.count, RuleLanes.defaultCount)
    }
}

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    var all: [String] { lock.withLock { lines } }
    func add(_ line: String) { lock.withLock { lines.append(line) } }
}

private struct OneFileTraversal: FileTraversing {
    func collectFiles(in directories: [URL]) async -> [ScannedFile] {
        directories.map { ScannedFile(url: $0.appendingPathComponent("file"), sizeBytes: 1, lastModified: nil) }
    }
}

private struct StubRule: ScanRule {
    enum Kind { case custom, traversal, failing, waitsForCancel }

    let id: String
    let kind: Kind
    var startsEarly = false
    var log: Log?

    var title: String { "Rule \(id)" }
    var reason: String { "stub" }
    var category: ScanCategory { .userCaches }
    var riskLevel: RiskLevel { .safe }
    var confidence: Double { 1 }

    func prepare(environment: ScanEnvironment) async { log?.add("prepare \(id)") }

    func targetDirectories(environment: ScanEnvironment) -> [URL] { [environment.homeDirectory.appendingPathComponent(id)] }
    func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { true }

    func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        log?.add("scan \(id)")
        switch kind {
        case .traversal: return nil
        case .failing: throw CocoaError(.fileReadUnknown)
        case .waitsForCancel:
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            return ScanRuleResult(findings: [])
        case .custom:
            return ScanRuleResult(findings: [ScanFinding(
                category: category, riskLevel: riskLevel, reason: reason,
                path: environment.homeDirectory.appendingPathComponent(id).path + "/file",
                sizeBytes: 1, lastUsed: nil, confidence: confidence
            )])
        }
    }
}
