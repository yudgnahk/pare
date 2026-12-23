import XCTest
@testable import PareCore

/// Cleanup allow-lists match whole path components, so a lookalike folder never inherits a cache's clearance.
final class ComponentPathMarkerTests: XCTestCase {

    private static let home = "/Users/alice"
    private static let appSupport = home + "/Library/Application Support"

    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Low-impact allow-list

    func testLowImpactTemporaryLocationsNeedASystemTempRoot() {
        let home = Self.home
        assertLowImpact([
            ("/private/tmp/job/scratch.bin", true),
            ("/tmp/job/scratch.bin", true),
            ("/private/var/tmp/x.tmp", true),
            ("/private/var/folders/ab/cd1234/T/tmp/x", true),
            ("/private/var/folders/ab/cd1234/T/temp/x", true),
            ("/var/folders/ab/cd1234/T/TemporaryItems/NSIRD_x/y", true),
            (home + "/Library/Caches/TemporaryItems/x", true),
            ("/private/tmp", false),
            ("/private/var/folders/ab/cd1234/T/scratch.bin", false),
            (home + "/Projects/app/tmp/x", false),
            (home + "/Projects/app/temp/x", false),
            (home + "/work/TEMP/x", false),
            (home + "/Documents/temp/x", false),
            (home + "/Projects/app/TemporaryItems/x", false),
        ])
    }

    func testLowImpactXcodeAndNpmMarkersMatchTheToolLayout() {
        let home = Self.home
        assertLowImpact([
            (home + "/Library/Developer/Xcode/DerivedData", true),
            (home + "/Library/Developer/Xcode/DerivedData/App-abc/Build/x.o", true),
            (home + "/Library/Developer/Xcode/Archives/2026-01-01/App.xcarchive", true),
            (home + "/Library/Developer/CoreSimulator/Caches/dyld/x", true),
            (home + "/.npm/_cacache/index-v5/aa", true),
            (home + "/Projects/my-deriveddata-notes/x", false),
            (home + "/Projects/app/DerivedData/x", false),
            (home + "/Library/Developer/Xcode/DerivedData-old/x", false),
            (home + "/Library/Developer/Xcode/Archives-backup/x", false),
            (home + "/Projects/coresimulator/caches/x", false),
            (home + "/Projects/pkg/_cacache/x", false),
            (home + "/.npm/_cacache-old/x", false),
        ])
    }

    func testLowImpactNeverClearsChromiumCacheNamesOrLookalikeToolFolders() {
        let home = Self.home
        assertLowImpact([
            (home + "/Library/Caches/Google/Chrome/Default/Code Cache/js", true),
            (home + "/.cache/opencode/models/x", true),
            (home + "/Projects/app/GPUCache/x", false),
            (home + "/Projects/app/Code Cache/js", false),
            (home + "/.cache/opencode-backup/x", false),
        ])
    }

    // MARK: - Cleanup persona gate

    func testCleanupPersonaGateMatchesPackageAndAIMarkersAsWholeComponents() {
        let home = Self.home
        assertCleanupPersona([
            (home + "/Library/pnpm/store/v3/files/00", true),
            (home + "/.local/share/pnpm/store/v3", true),
            (home + "/.cache/opencode/x", true),
            (home + "/.local/share/opencode/log/x.log", true),
            (home + "/.npm/_npx/abc123/node_modules", true),
            (home + "/.cargo/registry/src/index/serde", true),
            (Self.appSupport + "/Claude/Code Cache/js", true),
            (home + "/Library/pnpm-old/store/v3", false),
            (home + "/.cache/opencode-backup/x", false),
            (home + "/.local/share/opencode/logbook/x", false),
            (home + "/.npm/_npx-old/abc", false),
            (Self.appSupport + "/Claude/Code Cache Backup/js", false),
        ])
    }

    func testCleanupPersonaGateKeepsPrefixMarkersForVersionedFolders() {
        assertCleanupPersona([
            (Self.appSupport + "/JetBrains/GoLand2024.1/caches", true),
            (Self.home + "/Library/Logs/JetBrains/GoLand2024.1/idea.log", true),
        ])
    }

    func testChromiumCacheNamesPassOnlyInsideAKnownBrowserProfile() {
        let home = Self.home
        let support = Self.appSupport
        assertCleanupPersona([
            (support + "/Google/Chrome/Default/GPUCache", true),
            (support + "/Google/Chrome/Profile 2/Code Cache/js/x", true),
            (support + "/Google/Chrome/ShaderCache", true),
            (support + "/Google/Chrome/GraphiteDawnCache/x", true),
            (support + "/BraveSoftware/Brave-Browser/Default/DawnWebGPUCache", true),
            (support + "/Arc/User Data/Guest Profile/DawnGraphiteCache", true),
            (support + "/com.operasoftware.Opera/Default/gpucache/x", true),
            (support + "/Microsoft Edge/Default/Service Worker/ScriptCache", true),
            (support + "/Google/Chrome/Default/Extensions/abc/GPUCache", false),
            (support + "/Google/Chrome/Default/GPUCache-old", false),
            (support + "/SomeApp/GPUCache", false),
            (support + "/SomeApp/Default/Service Worker", false),
            (home + "/Documents/x/ShaderCache/y", false),
            (home + "/Documents/Library/Application Support/Google/Chrome/Default/GPUCache", false),
            (home + "/Desktop/GPUCache/x", false),
            (home + "/Downloads/Service Worker/x", false),
            (home + "/Projects/app/GPUCache/x", false),
            (home + "/Projects/app/Code Cache/js", false),
        ])
    }

    func testChromiumProfileFolderPredicate() {
        let cases: [(path: String, expected: Bool)] = [
            (Self.appSupport + "/Google/Chrome/Default/Code Cache", true),
            (Self.appSupport + "/google/chrome/profile 1/code cache/js", true),
            (Self.appSupport + "/Google/Chrome/Default/ShaderCache", false),
            (Self.appSupport + "/Google/Chrome/GPUCache", false),
            (Self.appSupport + "/Google/Chrome/Default", false),
            ("/Users/alice/Documents/Library/Application Support/Google/Chrome/Default/GPUCache", false),
        ]
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.isChromiumProfileFolderPath(URL(fileURLWithPath: testCase.path)),
                testCase.expected, testCase.path
            )
        }
    }

    // MARK: - Reconstructible age floor

    func testReconstructibleCacheMarkersMatchWholeComponents() {
        let cases: [(path: String, expected: Bool)] = [
            (Self.home + "/.cache/opencode/x", true),
            (Self.home + "/.npm/_npx/abc", true),
            (Self.home + "/.cache/opencode-backup/x", false),
            (Self.home + "/.npm/_npx-old/abc", false),
            (Self.home + "/.local/share/opencode/logbook/x", false),
        ]
        for testCase in cases {
            let url = URL(fileURLWithPath: testCase.path)
            XCTAssertEqual(ScanPolicy.isReconstructibleCachePath(url), testCase.expected, testCase.path)
            XCTAssertEqual(
                ScanPolicy.minimumAgeSeconds(forCleanupPath: url, category: .aiToolCaches)
                    == ScanPolicy.reconstructibleCacheMinAgeSeconds,
                testCase.expected, testCase.path
            )
        }
    }

    // MARK: - Marker search

    func testWholeComponentMarkerSearch() {
        let cases: [(path: String, marker: String, expected: Bool)] = [
            ("/users/a/library/pnpm", "/library/pnpm", true),
            ("/users/a/library/pnpm/store", "/library/pnpm", true),
            ("/users/a/library/pnpm-old/store", "/library/pnpm", false),
            ("/users/a/library/pnpm-old/library/pnpm/x", "/library/pnpm", true),
            ("/users/a/library/caches/x", "/library/caches/", true),
            ("/users/a/caf\u{E9}/library/pnpm/x", "/library/pnpm", true),
            ("/users/a/caf\u{E9}/library/pnpm\u{301}/x", "/library/pnpm", false),
            ("/users/a/library/pnpmx", "/library/pnpm", false),
        ]
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.containsAnyMarker(testCase.path, [testCase.marker], wholeComponents: true),
                testCase.expected, "\(testCase.marker) in \(testCase.path.debugDescription)"
            )
        }
    }

    // MARK: - CleanupEngine

    func testEngineRefusesChromiumCacheNamesOutsideABrowserProfile() async throws {
        let documents = try makeTree("Documents/x/ShaderCache", file: "y")
        let project = try makeTree("Projects/app/GPUCache", file: "data_0")
        XCTAssertFalse(ScanPolicy.isLowImpactPath(project), "precondition: fixture root is not a temp folder")

        let result = try await makeEngine().clean(
            findings: [documents, project].map { finding($0, category: .browserCaches, risk: .safe) },
            profileName: "test", dryRun: true
        )

        XCTAssertTrue(result.succeeded.isEmpty, "\(result.succeeded.map(\.originalPath))")
        XCTAssertEqual(Set(result.skipped.map(\.path)), [documents.path, project.path])
        for item in result.skipped {
            guard case .unsafePath = item.error else { return XCTFail("\(item.path): \(item.error)") }
        }
    }

    func testEngineStillCleansBrowserProfileAndRootCaches() async throws {
        let gpu = try makeTree("Library/Application Support/Google/Chrome/Default/GPUCache", file: "data_0")
        let shader = try makeTree("Library/Application Support/Google/Chrome/ShaderCache", file: "data_0")

        let result = try await makeEngine().quickClean(
            findings: [gpu, shader].map { finding($0, category: .browserCaches, risk: .safe) },
            profileName: "test", dryRun: true
        )

        XCTAssertEqual(Set(result.succeeded.map(\.originalPath)), [gpu.path, shader.path], "\(result.skipped)")
    }

    func testEngineRefusesLookalikePackageCacheFolders() async throws {
        let pnpmOld = try makeTree("Library/pnpm-old/cache", file: "index")
        let opencodeBackup = try makeTree(".cache/opencode-backup", file: "index")
        XCTAssertFalse(ScanPolicy.isLowImpactPath(pnpmOld), "precondition: fixture root is not a temp folder")

        let result = try await makeEngine().clean(
            findings: [pnpmOld, opencodeBackup].map { finding($0, category: .developerPackageCaches, risk: .safe) },
            profileName: "test", dryRun: true
        )

        XCTAssertTrue(result.succeeded.isEmpty, "\(result.succeeded.map(\.originalPath))")
        XCTAssertEqual(Set(result.skipped.map(\.path)), [pnpmOld.path, opencodeBackup.path])
        for item in result.skipped {
            guard case .unsafePath = item.error else { return XCTFail("\(item.path): \(item.error)") }
        }
    }

    // MARK: - Helpers

    private func assertLowImpact(_ cases: [(path: String, allowed: Bool)], line: UInt = #line) {
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.isLowImpactPath(URL(fileURLWithPath: testCase.path)), testCase.allowed,
                testCase.path, line: line
            )
        }
    }

    private func assertCleanupPersona(_ cases: [(path: String, allowed: Bool)], line: UInt = #line) {
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.isCleanupPersonaPath(URL(fileURLWithPath: testCase.path)), testCase.allowed,
                testCase.path, line: line
            )
        }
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
