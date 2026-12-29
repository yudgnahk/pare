import XCTest
@testable import PareCore

/// Big home dot folders idle for months are explained, never offered for cleanup.
final class StaleDotFoldersRuleTests: XCTestCase {

    private static let megabyte = 1024 * 1024
    // Files are created "now", so scanning 200 days ahead makes them idle without faking dates.
    private static let scanDate = Date().addingTimeInterval(200 * 86_400)
    private var tmp: URL!
    private var home: URL { tmp.appending(path: "home") }

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_dotfolders_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func write(_ relative: String, megabytes: Int = 3) throws {
        let url = home.appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: megabytes * Self.megabyte).write(to: url)
    }

    private func scan(at date: Date = scanDate) async throws -> [ScanFinding] {
        let rule = StaleDotFoldersRule(minimumBytes: 2 * Int64(Self.megabyte), now: { date })
        let findings = await rule.customScan(environment: ScanEnvironment(homeDirectory: home))
        return try XCTUnwrap(findings)
    }

    func testIdleDotFolderIsOneExplainOnlyFinding() async throws {
        try write(".oldtool/models/data.bin")

        let findings = try await scan()

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.path, home.appending(path: ".oldtool").path)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertTrue(finding.reason.hasPrefix("~/.oldtool untouched for "), finding.reason)
        XCTAssertEqual(finding.annotationsWithoutBrief, [
            .explainOnly(action: StaleDotFoldersRule.action(for: "~/.oldtool")), .noteAction(.revealInFinder(path: finding.path)),
        ])
        let brief = assertBrief(finding, kind: .staleDotFolders, namedTitle: true)
        XCTAssertEqual(brief?.title, "~/.oldtool")
        XCTAssertTrue(brief?.fact?.hasSuffix(" days") == true, brief?.fact ?? "nil")
    }

    func testRecentlyWrittenFolderIsNotReported() async throws {
        try write(".oldtool/models/data.bin")

        let findings = try await scan(at: Date())

        XCTAssertTrue(findings.isEmpty)
    }

    func testCredentialsSharedStoresAndNeverCleanHoldersAreNotReported() async throws {
        try write(".ssh/id_big")
        try write(".config/tool/blob")
        try write(".ollama/models/blobs/sha256-1")
        try write("visible/data.bin")

        let findings = try await scan()

        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testSmallAndSymlinkedFoldersAreNotReported() async throws {
        try write(".tiny/a", megabytes: 1)
        try write("real/data.bin")
        try FileManager.default.createSymbolicLink(at: home.appending(path: ".linked"), withDestinationURL: home.appending(path: "real"))

        let findings = try await scan()

        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testCleanupEngineRefusesTheFinding() async throws {
        try write(".oldtool/models/data.bin")
        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "transactions")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { url in
                XCTFail("a dot-folder diagnostic must never reach the Trash: \(url.path)")
                return nil
            }
        )

        let result = try await engine.clean(findings: [finding], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
    }
}
