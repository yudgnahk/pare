import XCTest
@testable import PareCore

/// npx and `pnpm dlx` run tools in place, and some save the user's data there: review only, and never for good.
final class InstalledToolCacheTests: XCTestCase {

    private var root: URL!
    private var home: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/InstalledToolCache-\(UUID().uuidString)")
        home = root.appending(path: "home")
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRuleLabelsInstalledToolsForReview() async throws {
        try makeFile(".npm/_npx/abc/node_modules/memory/dist/memory.jsonl")
        try makeFile(".npm/_cacache/content-v2/a")
        try makeFile("Library/Caches/pnpm/v11/index/a")
        try makeFile("Library/Caches/pnpm/dlx/abc/memory.jsonl")

        let risks = await scannedRisks()

        XCTAssertEqual(risks["/.npm/_npx/abc"], .review)
        XCTAssertEqual(risks["/Library/Caches/pnpm"], .review)
        XCTAssertEqual(risks["/.npm/_cacache"], .safe)
    }

    func testPnpmCacheWithoutDlxInstallsStaysSafe() async throws {
        try makeFile("Library/Caches/pnpm/v11/index/a")
        let missing = await scannedRisks()
        try FileManager.default.createDirectory(
            at: home.appending(path: "Library/Caches/pnpm/dlx"), withIntermediateDirectories: true
        )
        let empty = await scannedRisks()

        XCTAssertEqual(missing["/Library/Caches/pnpm"], .safe)
        XCTAssertEqual(empty["/Library/Caches/pnpm"], .safe)
    }

    func testEngineRefusesASafeLabelAndTrashesAReviewedOne() async throws {
        for path in [".npm/_npx/abc", "Library/Caches/pnpm"] {
            try makeFile(path + "/dlx/tool/memory.jsonl")
            let folder = home.appending(path: path)

            let safe = try await clean(folder, risk: .safe)
            guard case .some(.reviewRequired(_)) = safe.skipped.first?.error else {
                XCTFail("\(path): expected .reviewRequired, got \(safe.skipped)")
                continue
            }
            XCTAssertTrue(safe.skipped[0].reason.contains("installed tools"), safe.skipped[0].reason)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), path)

            let reviewed = try await clean(folder, risk: .review)
            XCTAssertEqual(reviewed.succeeded.map(\.route), [.trash], "\(path): \(reviewed.skipped.map(\.reason))")
        }
    }

    func testOnlyWholeComponentsCount() {
        let expected: [(path: String, holds: Bool)] = [
            ("/Users/u/.npm/_npx", true), ("/Users/u/.npm/_npx/abc/node_modules", true),
            ("/Users/u/Library/Caches/pnpm/dlx/abc", true), ("/Users/u/.npm/_npx-old", false),
            ("/Users/u/.npm/_cacache", false), ("/Users/u/Library/Caches/pnpm/v11", false),
        ]
        for testCase in expected {
            let url = URL(fileURLWithPath: testCase.path)
            XCTAssertEqual(ScanPolicy.holdsInstalledTools(url), testCase.holds, testCase.path)
            XCTAssertEqual(ScanPolicy.requiresReview(url), testCase.holds, testCase.path)
        }
    }

    // MARK: - Helpers

    private func makeFile(_ path: String) throws {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: url)
    }

    private func scannedRisks() async -> [String: RiskLevel] {
        let findings = await PackageManagerCachesRule().customScan(environment: ScanEnvironment(homeDirectory: home)) ?? []
        let pairs = findings.map { finding in
            (finding.path.components(separatedBy: "/home").last ?? finding.path, finding.riskLevel)
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    private func clean(_ url: URL, risk: RiskLevel) async throws -> CleanupResult {
        let trash = root.appending(path: "Trash")
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "transactions")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            now: { .distantFuture },
            trashItem: { item in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: item, to: destination)
                return destination
            },
            homeDirectory: home
        )
        let finding = ScanFinding(category: .developerPackageCaches, riskLevel: risk, reason: "Test", path: url.path,
                                  sizeBytes: 4096, lastUsed: nil, confidence: 1)
        return try await engine.clean(findings: [finding], profileName: "test", deletesCachesPermanently: true)
    }
}
