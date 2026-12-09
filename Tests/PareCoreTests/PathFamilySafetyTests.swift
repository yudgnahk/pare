import XCTest
@testable import PareCore

/// rc.3 safety review: Chromium Service Worker / ScriptCache, `~/.cargo/registry/src`, project-local `.cache/go-build`.
final class PathFamilySafetyTests: XCTestCase {

    private var tmp: URL!

    override func setUpWithError() throws {
        // Directory listings report `/private/var/…`; keep paths canonical so the engine sees what the walk sees.
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Chromium Service Worker / ScriptCache

    func testRequiresReviewMatchesServiceWorkerComponentsOnly() {
        let cases: [(path: String, review: Bool)] = [
            ("/Users/u/Library/Application Support/Google/Chrome/Default/Service Worker", true),
            ("/Users/u/Library/Application Support/Google/Chrome/Profile 1/Service Worker/ScriptCache", true),
            ("/Users/u/Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage/ab", true),
            ("/Users/u/Library/Application Support/Slack/Service Worker/ScriptCache/index", true),
            ("/Users/u/Library/Application Support/Google/Chrome/Default/Code Cache/js", false),
            ("/Users/u/Library/Application Support/Google/Chrome/Default/GPUCache", false),
            ("/Users/u/Projects/service worker-docs", false),
            ("/Users/u/Projects/scriptcacheless", false),
        ]
        for testCase in cases {
            XCTAssertEqual(ScanPolicy.requiresReview(URL(fileURLWithPath: testCase.path)), testCase.review, testCase.path)
        }
    }

    /// Trap: a `.safe` label from a stale or mis-tagged finding must not let Quick Clean take site data.
    func testQuickCleanReportsServiceWorkerLabelledSafeAsSkipped() async throws {
        let serviceWorker = try makeServiceWorker()

        let quick = try await makeEngine().quickClean(
            findings: [finding(serviceWorker, category: .browserCaches, risk: .safe)], profileName: "test", dryRun: true
        )

        XCTAssertTrue(quick.succeeded.isEmpty, "Quick Clean took \(quick.succeeded.map(\.originalPath))")
        try assertReviewRequired(quick, path: serviceWorker.path)
    }

    /// Trap: Select All Safe → Clean Selected routes through `clean()`, which must not trust the label either.
    func testCleanSelectedRefusesServiceWorkerLabelledSafe() async throws {
        let serviceWorker = try makeServiceWorker()

        let result = try await makeEngine().clean(
            findings: [finding(serviceWorker, category: .browserCaches, risk: .safe)], profileName: "test", dryRun: true
        )

        XCTAssertTrue(result.succeeded.isEmpty, "Clean Selected took \(result.succeeded.map(\.originalPath))")
        try assertReviewRequired(result, path: serviceWorker.path)
    }

    func testDeepCleanRefusesServiceWorkerLabelledSafe() async throws {
        let serviceWorker = try makeServiceWorker()

        let deep = try await makeEngine().deepClean(
            findings: [finding(serviceWorker, category: .browserCaches, risk: .safe)],
            profileName: "test", dryRun: true, confirmed: true
        )

        XCTAssertTrue(deep.succeeded.isEmpty, "Deep Clean took \(deep.succeeded.map(\.originalPath))")
        try assertReviewRequired(deep, path: serviceWorker.path)
    }

    func testServiceWorkerLabelledReviewStillCleansThroughDeepCleanAndCleanSelected() async throws {
        let serviceWorker = try makeServiceWorker()
        let reviewFinding = finding(serviceWorker, category: .browserCaches, risk: .review)
        let engine = makeEngine()

        let deep = try await engine.deepClean(
            findings: [reviewFinding], profileName: "test", dryRun: true, confirmed: true
        )
        let selected = try await engine.clean(findings: [reviewFinding], profileName: "test", dryRun: true)

        XCTAssertEqual(deep.succeeded.map(\.originalPath), [serviceWorker.path], "\(deep.skipped)")
        XCTAssertEqual(selected.succeeded.map(\.originalPath), [serviceWorker.path], "\(selected.skipped)")
    }

    func testCodeCacheStaysQuickCleanable() async throws {
        let codeCache = try makeTree("Library/Application Support/Google/Chrome/Default/Code Cache", file: "js/index")

        let quick = try await makeEngine().quickClean(
            findings: [finding(codeCache, category: .browserCaches, risk: .safe)], profileName: "test", dryRun: true
        )

        XCTAssertEqual(quick.succeeded.map(\.originalPath), [codeCache.path], "\(quick.skipped)")
    }

    // MARK: - ~/.cargo/registry/src

    func testRustRuleReportsRegistrySrcAsSafeAndNeverIndexOrBin() async throws {
        let src = try makeTree(".cargo/registry/src", file: "index.crates.io-6f17d22bba15001f/serde-1.0.0/src/lib.rs")
        let index = try makeTree(".cargo/registry/index", file: "index.crates.io-6f17d22bba15001f/.cache/se/rd/serde")
        let bin = try makeTree(".cargo/bin", file: "cargo")

        let findings = await RustCachesRule().customScan(environment: ScanEnvironment(homeDirectory: tmp)) ?? []

        let srcFinding = try XCTUnwrap(findings.first { $0.path == src.path }, "\(findings.map(\.path))")
        XCTAssertEqual(srcFinding.riskLevel, .safe)
        XCTAssertEqual(srcFinding.category, .developerPackageCaches)
        XCTAssertFalse(findings.contains { ScanPolicy.isEqualToOrDescendant(candidate: URL(fileURLWithPath: $0.path), root: index) })
        XCTAssertFalse(findings.contains { ScanPolicy.isEqualToOrDescendant(candidate: URL(fileURLWithPath: $0.path), root: bin) })
    }

    func testQuickCleanTakesRegistrySrcButRefusesIndexAndBinLabelledSafe() async throws {
        let src = try makeTree(".cargo/registry/src", file: "index.crates.io-6f17d22bba15001f/serde-1.0.0/src/lib.rs")
        let index = try makeTree(".cargo/registry/index", file: "index.crates.io-6f17d22bba15001f/config.json")
        let bin = try makeTree(".cargo/bin", file: "cargo")
        let findings = [src, index, bin].map { finding($0, category: .developerPackageCaches, risk: .safe) }

        let result = try await makeEngine().quickClean(findings: findings, profileName: "test", dryRun: true)

        XCTAssertEqual(result.succeeded.map(\.originalPath), [src.path], "\(result.skipped)")
        XCTAssertEqual(Set(result.skipped.map(\.path)), [index.path, bin.path])
        for item in result.skipped {
            guard case .unsafePath = item.error else { return XCTFail("\(item.path): \(item.error)") }
        }
        XCTAssertTrue(ScanPolicy.isReconstructibleCachePath(src), "no multi-day age gate for extracted sources")
    }

    // MARK: - Project-local .cache/go-build

    func testProjectLocalGoBuildIsNeverCleanEvenLabelledSafe() async throws {
        let goBuild = try makeTree("Projects/goapp/.cache/go-build", file: "ab/abcdef-d")
        try Data("module goapp\n".utf8).write(to: tmp.appending(path: "Projects/goapp/go.mod"))
        let holder = goBuild.deletingLastPathComponent()

        let result = try await makeEngine().clean(
            findings: [
                finding(goBuild, category: .developerPackageCaches, risk: .safe),
                finding(holder, category: .projectArtifacts, risk: .safe),
            ],
            profileName: "test", dryRun: true
        )

        XCTAssertTrue(ScanPolicy.isNeverCleanPath(goBuild, customRoots: [], aiDataRoots: []))
        XCTAssertTrue(result.succeeded.isEmpty, "\(result.succeeded.map(\.originalPath))")
        let goBuildError = try XCTUnwrap(result.skipped.first { $0.path == goBuild.path }?.error)
        guard case .workingSetProtected = goBuildError else { return XCTFail("\(goBuildError)") }
    }

    /// Trap: `GOCACHE=$PWD/build/.cache/go-build` sits two levels down, beyond the direct-child `.cache` check.
    func testFolderHoldingNestedGoBuildIsProtectedContent() async throws {
        let build = try makeTree("Projects/goapp/build", file: ".cache/go-build/ab/abcdef-d")
        let job = try makeTree("work/tmp/job", file: ".cache/go-build/ab/abcdef-d")

        let result = try await makeEngine().clean(
            findings: [finding(job, category: .temporaryFiles, risk: .safe)], profileName: "test", dryRun: true
        )

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: build), .found)
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: tmp.appending(path: "Projects/goapp/build/.cache")), .found)
        XCTAssertTrue(result.succeeded.isEmpty, "\(result.succeeded.map(\.originalPath))")
        let error = try XCTUnwrap(result.skipped.first?.error)
        guard case .holdsProtectedContent = error else { return XCTFail("\(error)") }
    }

    func testFolderWithLookalikeGoBuildNameStaysClear() throws {
        let job = try makeTree("work/tmp/job", file: "go-build/ab")
        try FileManager.default.createDirectory(at: job.appending(path: "x/.cache/go-builder"), withIntermediateDirectories: true)

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: job), .clear, "only a .cache/go-build run is Go's cache")
    }

    // MARK: - Helpers

    private func makeServiceWorker() throws -> URL {
        try makeTree("Library/Application Support/Google/Chrome/Default/Service Worker", file: "ScriptCache/sw.bin")
    }

    private func assertReviewRequired(_ result: CleanupResult, path: String) throws {
        let skipped = try XCTUnwrap(result.skipped.first { $0.path == path }, "not reported in skipped: \(result.skipped)")
        guard case .reviewRequired = skipped.error else { return XCTFail("expected .reviewRequired, got \(skipped.error)") }
    }

    private func makeEngine() -> CleanupEngine {
        CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: tmp.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            goCacheLocations: GoCacheLocations(query: { nil }, environment: [:], home: tmp.appending(path: "nohome"))
        )
    }

    /// Creates `relative` holding `file`, every level back-dated past the 3-day cache gate.
    private func makeTree(_ relative: String, file: String) throws -> URL {
        let root = tmp.appending(path: relative)
        let fileURL = root.appending(path: file)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: fileURL)
        let old = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        var url = fileURL
        while url.path.count >= root.path.count {
            try FileManager.default.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: url.path)
            url = url.deletingLastPathComponent()
        }
        return root
    }

    private func finding(_ url: URL, category: ScanCategory, risk: RiskLevel) -> ScanFinding {
        ScanFinding(
            category: category,
            riskLevel: risk,
            reason: "fixture",
            path: url.path,
            sizeBytes: 2048,
            lastUsed: Date().addingTimeInterval(-30 * 24 * 60 * 60),
            confidence: 1.0
        )
    }
}
