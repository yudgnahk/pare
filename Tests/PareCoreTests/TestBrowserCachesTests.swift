import XCTest
@testable import PareCore

/// Playwright, Cypress and Selenium browser downloads in `~/Library/Caches` are slow to re-fetch: review, never Quick Clean.
final class TestBrowserCachesTests: XCTestCase {

    private static let names = ["ms-playwright", "ms-playwright-go", "Cypress", "selenium", "cypress", "MS-Playwright"]

    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - ScanPolicy

    func testRequiresReviewMatchesTestBrowserFoldersUnderLibraryCachesOnly() {
        let cases: [(path: String, review: Bool)] = [
            ("/Users/u/Library/Caches/ms-playwright", true),
            ("/Users/u/Library/Caches/ms-playwright-go", true),
            ("/Users/u/Library/Caches/Cypress", true),
            ("/Users/u/Library/Caches/cypress", true),
            ("/Users/u/Library/Caches/selenium", true),
            ("/Users/u/library/caches/MS-PLAYWRIGHT", true),
            ("/Users/u/Library/Caches/ms-playwright/chromium-1140", true),
            ("/Users/u/Library/Caches/com.foo", false),
            ("/Users/u/Library/Caches/ms-playwright-old", false),
            ("/Users/u/Library/Caches/com.foo/Cypress", false),
            ("/Users/u/Projects/web/cypress", false),
            ("/Users/u/Projects/web/cypress/screenshots", false),
            ("/Users/u/Projects/Caches/selenium", false),
        ]
        for testCase in cases {
            XCTAssertEqual(ScanPolicy.requiresReview(URL(fileURLWithPath: testCase.path)), testCase.review, testCase.path)
        }
    }

    // MARK: - UserCachesRule

    func testUserCachesRuleMarksTestBrowserFoldersReview() async throws {
        for (index, name) in (Self.names + ["com.foo"]).enumerated() {
            let home = tmp.appending(path: "home\(index)")
            let folder = try makeCache(home: home, name: name)

            let findings = await UserCachesRule().customScan(environment: ScanEnvironment(homeDirectory: home)) ?? []

            let found = try XCTUnwrap(findings.first { $0.path == folder.path }, "\(name): \(findings.map(\.path))")
            XCTAssertEqual(found.riskLevel, name == "com.foo" ? .safe : .review, name)
            if name != "com.foo" {
                XCTAssertTrue(found.reason.contains("Test browsers"), found.reason)
            }
        }
    }

    // MARK: - CleanupEngine

    func testSafeLabelIsRefusedByCleanAndQuickClean() async throws {
        for (index, name) in Self.names.enumerated() {
            let folder = try makeCache(home: tmp.appending(path: "home\(index)"), name: name)
            let safe = finding(folder, risk: .safe)
            let engine = makeEngine()

            let selected = try await engine.clean(findings: [safe], profileName: "test", dryRun: true)
            let quick = try await engine.quickClean(findings: [safe], profileName: "test", dryRun: true)

            for result in [selected, quick] {
                XCTAssertTrue(result.succeeded.isEmpty, "\(name) took \(result.succeeded.map(\.originalPath))")
                let skipped = try XCTUnwrap(result.skipped.first { $0.path == folder.path }, "\(name): \(result.skipped)")
                guard case .reviewRequired = skipped.error else {
                    return XCTFail("\(name): expected .reviewRequired, got \(skipped.error)")
                }
            }
        }
    }

    func testReviewLabelStillCleansThroughDeepClean() async throws {
        for (index, name) in Self.names.enumerated() {
            let folder = try makeCache(home: tmp.appending(path: "home\(index)"), name: name)

            let deep = try await makeEngine().deepClean(
                findings: [finding(folder, risk: .review)], profileName: "test", dryRun: true, confirmed: true
            )

            XCTAssertEqual(deep.succeeded.map(\.originalPath), [folder.path], "\(name): \(deep.skipped)")
        }
    }

    func testOrdinaryUserCacheStaysQuickCleanable() async throws {
        let folder = try makeCache(home: tmp.appending(path: "home"), name: "com.foo")

        let quick = try await makeEngine().quickClean(
            findings: [finding(folder, risk: .safe)], profileName: "test", dryRun: true
        )

        XCTAssertEqual(quick.succeeded.map(\.originalPath), [folder.path], "\(quick.skipped)")
    }

    // MARK: - Helpers

    /// Creates `<home>/Library/Caches/<name>` holding one file, back-dated past the cache age gate.
    private func makeCache(home: URL, name: String) throws -> URL {
        let folder = home.appending(path: "Library/Caches/\(name)")
        let file = folder.appending(path: "chromium-1140/chrome")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: file)
        let old = Date().addingTimeInterval(-30 * 86400)
        for url in [file, file.deletingLastPathComponent(), folder] {
            try FileManager.default.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: url.path)
        }
        return URL(fileURLWithPath: folder.path)
    }

    private func makeEngine() -> CleanupEngine {
        CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            goCacheLocations: GoCacheLocations(query: { nil }, environment: [:], home: tmp.appending(path: "nohome"))
        )
    }

    private func finding(_ url: URL, risk: RiskLevel) -> ScanFinding {
        ScanFinding(
            category: .userCaches,
            riskLevel: risk,
            reason: "fixture",
            path: url.path,
            sizeBytes: 2048,
            lastUsed: Date().addingTimeInterval(-30 * 86400),
            confidence: 1.0
        )
    }
}
