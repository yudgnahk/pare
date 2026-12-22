import XCTest
@testable import PareCore

/// Package and build caches hold other people's source: names like `keychain.rs` and large trees must not keep them,
/// while real user stores, VM disks and Go caches inside them still do.
final class SourceNamedCacheTests: XCTestCase {

    private var root: URL!
    private var home: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/SourceNamedCache-\(UUID().uuidString)")
        home = root.appending(path: "home")
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Which paths get the exception

    func testOnlyListedCachesAndTheirContentsAreSourceNamed() {
        let home = URL(fileURLWithPath: "/Users/u")
        for path in ScanPolicy.sourceNamedCachePaths {
            XCTAssertTrue(ScanPolicy.isSourceNamedCache(home.appending(path: path), home: home), path)
            XCTAssertTrue(ScanPolicy.isSourceNamedCache(home.appending(path: path + "/a/b"), home: home), path)
        }
        let others = [
            "/Users/u", "/Users/u/.cargo", "/Users/u/.cargo/registry", "/Users/u/.cargo/registry-old",
            "/Users/u/.cargo/registry/src-old", "/Users/u/.cargo/registry/src/../../credentials", "/Users/u/.npm",
            "/Users/u/Library/Caches", "/Users/u/Library/Caches/pnpm-old", "/Users/u/Library/Developer/Xcode",
            "/Users/u/Library/Application Support/Claude/Cache", "/Users/u/.cache/opencode", "/Users/u/.m2/repository",
            "/Users/u/.npm/_npx/0a1b", "/Users/u/Library/Caches/pnpm", "/Users/u/.continue/cache",
            "/Users/u/Documents/.cargo/registry/src", "/Users/other/.cargo/registry/src", "/Users/u2/.npm/_cacache",
        ]
        for path in others {
            XCTAssertFalse(ScanPolicy.isSourceNamedCache(URL(fileURLWithPath: path), home: home), path)
        }
    }

    // MARK: - Cleaning

    func testLargeCacheWithSourceNamesIsCleanedOnBothRoutes() async throws {
        let cases: [(path: String, category: ScanCategory, permanently: Bool, route: DeletionRoute)] = [
            (".cargo/registry/src", .developerPackageCaches, true, .permanent),
            (".cargo/registry/src", .developerPackageCaches, false, .trash),
            ("Library/Developer/Xcode/DerivedData", .developerBuildArtifacts, true, .trash),
        ]
        for testCase in cases {
            let cache = try makeLargeTree(testCase.path)

            let result = try await clean(cache, category: testCase.category, permanently: testCase.permanently)

            XCTAssertEqual(result.succeeded.map(\.route), [testCase.route],
                           "\(testCase.path): \(result.skipped.map(\.reason))")
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        }
    }

    func testTheSameTreeOutsideTheListIsKept() async throws {
        let cache = try makeLargeTree("Library/Caches/com.example.unknown")
        try await assertKept(cache, category: .userCaches)
    }

    func testEachOldLimitStillAppliesOutsideTheList() throws {
        let named = try makeFolder("Library/Caches/com.example.named", files: ["pkg/keychain.rs"])
        let large = try makeFolder("Library/Caches/com.example.large", files: [])
        try addFiles(ScanPolicy.directorySensitiveWalkEntryBudget + 1, to: large)

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: named, home: home), .found)
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: large, home: home, timeBudget: 60), .budgetExhausted)
    }

    /// Cleanup policy admits all of `.cargo/git/`, so this sibling reaches the walk and must meet the full check.
    func testSiblingWithASimilarNameGetsNoException() async throws {
        let sibling = try makeFolder(".cargo/git/db-old", files: ["pkg/keychain.rs"])
        let registry = try makeFolder(".cargo/registry-old", files: ["pkg/keychain.rs"])

        try await assertKept(sibling)
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: registry, home: home), .found)
    }

    func testProtectedContentInsideAListedCacheIsKept() async throws {
        let readme = ScanPolicy.goBuildCacheReadmeFirstLine + "\n"
        let cases: [(name: String, file: String, text: String)] = [
            ("VM bundle", "a/b/c/dev.utm/config.plist", "x"),
            ("VM bundle inside an app", "a/Tool.app/Contents/dev.pvm/disk", "x"),
            ("Go build cache", "a/b/c/d/README", readme),
            ("Go module cache", "a/b/c/d/cache/download/x", "x"),
            ("go-build folder", "a/b/.cache/go-build/00/x", "x"),
            ("keychain", "a/b/login.keychain-db", "x"),
            ("browser cookies", "a/b/Cookies", "x"),
            ("browser logins", "a/b/Login Data", "x"),
            ("SSH key", "a/b/.ssh/id_ed25519", "x"),
        ]
        for testCase in cases {
            let cache = try makeFolder(".cargo/registry/src", files: [testCase.file], text: testCase.text)
            for permanently in [true, false] {
                try await assertKept(cache, permanently: permanently, testCase.name)
            }
            try FileManager.default.removeItem(at: cache)
        }
    }

    func testPackageFoldersNamedLikeStoresAreNotStores() throws {
        let cache = try makeFolder(".bun/install/cache", files: [
            "node_modules/history/index.js", "node_modules/cookies/index.js", "node_modules/x/login.keychain/a.js",
        ])

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: cache, home: home), .clear)
    }

    func testOverTheLargerLimitIsStillRefused() throws {
        let cache = try makeFolder(".cargo/registry/src", files: ["a", "b", "c"])

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: cache, home: home, entryBudget: 2), .budgetExhausted)
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: cache, home: home, timeBudget: 0), .budgetExhausted)
    }

    func testUnreadableFolderInsideAListedCacheIsRefused() throws {
        let cache = try makeFolder(".cargo/registry/src", files: ["locked/a"])
        let locked = cache.appending(path: "locked").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: cache, home: home), .budgetExhausted)
    }

    // MARK: - Helpers

    private func makeFolder(_ path: String, files: [String], text: String = "x") throws -> URL {
        let folder = URL(fileURLWithPath: home.appending(path: path).path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files {
            let url = folder.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return folder
    }

    private func makeLargeTree(_ path: String) throws -> URL {
        let folder = try makeFolder(path, files: ["index/security-1.0/src/keychain.rs", "index/security-1.0/src/session.rs"])
        try addFiles(ScanPolicy.directorySensitiveWalkEntryBudget + 1, to: folder)
        return folder
    }

    private func addFiles(_ count: Int, to folder: URL) throws {
        for index in 0..<count where !FileManager.default.createFile(atPath: folder.path + "/f\(index)", contents: nil) {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func clean(
        _ url: URL, category: ScanCategory = .developerPackageCaches, permanently: Bool
    ) async throws -> CleanupResult {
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
            permanentDeletion: PermanentCacheDeletion(
                removeItem: { try FileManager.default.removeItem(at: $0) }, mountPoints: { [] }
            ),
            homeDirectory: home
        )
        let finding = ScanFinding(category: category, riskLevel: .safe, reason: "Test", path: url.path,
                                  sizeBytes: 4096, lastUsed: nil, confidence: 1)
        return try await engine.clean(findings: [finding], profileName: "test", deletesCachesPermanently: permanently)
    }

    private func assertKept(
        _ url: URL, category: ScanCategory = .developerPackageCaches, permanently: Bool = true, _ name: String = ""
    ) async throws {
        let result = try await clean(url, category: category, permanently: permanently)
        if case .some(.holdsProtectedContent(_)) = result.skipped.first?.error {} else {
            XCTFail("\(name): expected .holdsProtectedContent, got \(result.skipped)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), name)
    }
}
