import XCTest
@testable import PareCore

/// A second scan with the same cache must see changes made below the root of a target directory.
final class ScanCacheStalenessTests: XCTestCase {

    private var root: URL!
    private var nested: URL!
    private var cacheURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("scan-cache-staleness-\(UUID().uuidString)")
        root = base.appendingPathComponent("root")
        nested = root.appendingPathComponent("Default/Cache/Cache_Data")
        cacheURL = base.appendingPathComponent("scan-cache.json")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 2048).write(to: nested.appendingPathComponent("old.bin"))
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root.deletingLastPathComponent())
        try super.tearDownWithError()
    }

    private struct EverythingRule: ScanRule {
        let id = "staleness-everything"
        let title = "Everything"
        let reason = "test"
        let category: ScanCategory = .userCaches
        let riskLevel: RiskLevel = .safe
        let confidence = 1.0
        let target: URL

        func targetDirectories(environment: ScanEnvironment) -> [URL] { [target] }
        func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { true }
    }

    private func scanFileNames(_ runner: ScanRunner) async -> Set<String> {
        let report = await runner.run(rules: [EverythingRule(target: root)])
        return Set(report.findings.map { URL(fileURLWithPath: $0.path).lastPathComponent })
    }

    private func rootMtime() throws -> Date? {
        try root.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    func testSecondScanSeesFileAddedInNestedDirectory() async throws {
        let runner = ScanRunner(
            traversal: FileSystemTraversal(),
            cache: ScanMetadataCache(persistURL: cacheURL)
        )
        let first = await scanFileNames(runner)
        XCTAssertEqual(first, ["old.bin"])

        let mtimeBefore = try rootMtime()
        try Data(repeating: 2, count: 4096).write(to: nested.appendingPathComponent("new.bin"))
        XCTAssertEqual(try rootMtime(), mtimeBefore, "precondition: nested writes leave the root mtime alone")

        let second = await scanFileNames(runner)
        XCTAssertEqual(second, ["old.bin", "new.bin"], "a file added deep in the tree must be found")
    }

    func testSecondScanDropsFileDeletedFromNestedDirectory() async throws {
        let runner = ScanRunner(
            traversal: FileSystemTraversal(),
            cache: ScanMetadataCache(persistURL: cacheURL)
        )
        let first = await scanFileNames(runner)
        XCTAssertEqual(first, ["old.bin"])

        let mtimeBefore = try rootMtime()
        try FileManager.default.removeItem(at: nested.appendingPathComponent("old.bin"))
        XCTAssertEqual(try rootMtime(), mtimeBefore, "precondition: nested deletes leave the root mtime alone")

        let second = await scanFileNames(runner)
        XCTAssertTrue(second.isEmpty, "a file deleted deep in the tree must not be reported")
    }
}
