import XCTest
@testable import PareCore

/// An exclusion list that exists but cannot be read must never count as "no exclusions".
final class UnreadableExclusionsTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/UnreadableExclusions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testUnreadableListStopsEveryCleanup() async throws {
        let list = root.appending(path: "exclusions.json")
        let contents = ["{ not json", #"{"entries":[{"matchType":"glob","path":"/a"}]}"#]
        for text in contents {
            try Data(text.utf8).write(to: list)
            for dryRun in [false, true] {
                let cache = try makeCache()
                do {
                    let result = try await clean(cache, listAt: list, dryRun: dryRun)
                    XCTFail("expected an error, got \(result)")
                } catch CleanupError.exclusionsUnreadable {
                    XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
                }
            }
        }
        XCTAssertEqual(try transactions.loadAll().count, 0)
        XCTAssertEqual(CleanupError.exclusionsUnreadable.localizedDescription,
                       "Pare couldn't read your exclusion list, so nothing was cleaned.")
    }

    func testMissingListMeansNoExclusions() async throws {
        let cache = try makeCache()

        let result = try await clean(cache, listAt: root.appending(path: "missing.json"), dryRun: false)

        XCTAssertEqual(result.succeeded.map(\.originalPath), [cache.path], "\(result.skipped.map(\.reason))")
    }

    func testScanWithAnUnreadableListLeavesNothingSafe() async throws {
        let home = root.appending(path: "home")
        let blob = home.appending(path: ".npm/_cacache/content-v2/a")
        try FileManager.default.createDirectory(at: blob.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: blob)
        let environment = ScanEnvironment(homeDirectory: home)

        let unreadable = await ScanRunner(environment: environment, exclusionList: nil)
            .run(rules: [PackageManagerCachesRule()])
        let readable = await ScanRunner(environment: environment).run(rules: [PackageManagerCachesRule()])

        XCTAssertEqual(unreadable.findings.map(\.riskLevel), [.review])
        XCTAssertTrue(unreadable.findings[0].reason.contains("exclusion list couldn't be read"))
        XCTAssertEqual(readable.findings.map(\.riskLevel), [.safe])
    }

    // MARK: - Helpers

    private var transactions: CleanupTransactionStore {
        CleanupTransactionStore(directory: root.appending(path: "transactions"))
    }

    private func makeCache() throws -> URL {
        let cache = URL(fileURLWithPath: root.appending(path: "home/Library/Caches/Yarn").path)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: cache.appending(path: "a.bin"))
        return cache
    }

    private func clean(_ url: URL, listAt list: URL, dryRun: Bool) async throws -> CleanupResult {
        let store = ExclusionStore(fileURL: list)
        let engine = CleanupEngineFixture.make(
            store: transactions,
            projectRootsProvider: { [] },
            exclusionsProvider: { try? store.load() },
            now: { .distantFuture },
            trashItem: { url in
                try FileManager.default.removeItem(at: url)
                return nil
            }
        )
        let finding = ScanFinding(category: .developerPackageCaches, riskLevel: .safe, reason: "Test", path: url.path,
                                  sizeBytes: 1, lastUsed: nil, confidence: 1)
        return try await engine.clean(findings: [finding], profileName: "test", dryRun: dryRun)
    }
}
