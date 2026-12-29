import XCTest
@testable import PareCore

/// Browser caches are one item per cache folder, with the same age rule in the scan and the engine.
final class BrowserCacheFolderTests: XCTestCase {

    private static let chrome = RunningApp(bundleIdentifier: "com.google.Chrome", name: "Google Chrome")

    private var root: URL!
    private var home: URL { root.appending(path: "home") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/BrowserCacheFolder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - The rule

    func testOneFindingPerProfileAndCacheType() async throws {
        let expected = [
            "Library/Caches/Google/Chrome/Default/Cache", "Library/Caches/Google/Chrome/Default/Code Cache",
            "Library/Caches/Google/Chrome/Profile 1/Cache", "Library/Caches/com.apple.Safari",
            "Library/Caches/Firefox/Profiles/ab12.default-release/cache2",
            "Library/Caches/BraveSoftware/Brave-Browser/Default/Cache",
            "Library/Caches/BraveSoftware/Brave-Browser-Beta/Default/Cache",
            "Library/Caches/Microsoft Edge/Default/Cache",
            "Library/Caches/com.operasoftware.Opera/Cache", "Library/Caches/com.operasoftware.Opera/Default/Cache",
        ]
        for path in expected {
            for file in ["sub/f_000001", "sub/f_000002", ".hidden"] { try write("\(path)/\(file)") }
        }

        let report = await scan()

        XCTAssertEqual(Set(report.findings.map(\.path)), Set(expected.map { home.appending(path: $0).path }))
        XCTAssertEqual(report.findings.count, expected.count)
        XCTAssertTrue(report.findings.allSatisfy(\.isSizeComplete))
        let review = ["Library/Caches/com.apple.Safari", "Library/Caches/Firefox/Profiles/ab12.default-release/cache2"]
        for finding in report.findings {
            let isReview = review.contains { home.appending(path: $0).path == finding.path }
            XCTAssertEqual(finding.riskLevel, isReview ? .review : .safe, finding.path)
        }
        for finding in report.findings {
            XCTAssertEqual(finding.sizeBytes, FileSystemUtils.directorySize(url: URL(fileURLWithPath: finding.path)))
        }
        XCTAssertEqual(report.summaries.first?.fileCount, expected.count)
        XCTAssertTrue(report.incompleteRules.isEmpty)
    }

    func testReasonNamesBrowserProfileAndCache() async throws {
        try write("Library/Caches/Google/Chrome/Profile 1/Code Cache/js/index")
        try write("Library/Caches/com.operasoftware.Opera/Cache/index")
        try write("Library/Caches/com.apple.Safari/WebKitCache/index")

        let reasons = Set(await scan().findings.map(\.reason))

        XCTAssertEqual(reasons, ["Chrome Profile 1: Code Cache", "Opera: Cache", "Safari disk cache"])
    }

    func testFoldersTheEngineAlwaysRefusesAreNotOffered() async throws {
        // A name the path gate refuses, unknown root folders, loose files and a linked cache.
        try write("Library/Caches/Google/Chrome/Default/Session Cache/f")
        try write("Library/Caches/Google/Chrome/Somewhere/Cache/f")
        try write("Library/Caches/Google/Chrome/Default/loose")
        try write("Elsewhere/f")
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: "Library/Caches/Google/Chrome/Default/Cache"),
            withDestinationURL: home.appending(path: "Elsewhere"))

        let findings = await scan().findings

        XCTAssertEqual(findings.map(\.path), [])
    }

    func testAnUnreadableProfileIsReportedAndTheRestIsKept() async throws {
        try write("Library/Caches/Google/Chrome/Default/Cache/f")
        try write("Library/Caches/Google/Chrome/Profile 1/Cache/f")
        let locked = home.appending(path: "Library/Caches/Google/Chrome/Profile 1").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }

        let report = await scan()

        XCTAssertEqual(report.findings.map(\.path), [home.appending(path: "Library/Caches/Google/Chrome/Default/Cache").path])
        XCTAssertEqual(report.unreadableLocations, [locked], "a refused folder is named with the other unread places")
        XCTAssertEqual(report.incompleteRules.map(\.message), [])
    }

    func testAnExcludedCacheFolderIsNotOffered() async throws {
        let cache = try write("Library/Caches/Google/Chrome/Default/Cache/f").deletingLastPathComponent()
        let code = try write("Library/Caches/Google/Chrome/Default/Code Cache/f").deletingLastPathComponent()

        let report = await scan(exclusions: ExclusionList(entries: [ExclusionEntry(path: cache.path)]))

        XCTAssertEqual(report.findings.map(\.path), [code.path])
    }

    // MARK: - Risk

    func testEachChromiumBrowserOffersItsKnownCachesWithTheirRisk() async throws {
        let names = ["Cache", "Code Cache", "GPUCache", "Media Cache", "image_cache"]
        XCTAssertEqual(Set(names.map { $0.lowercased() }), ScanPolicy.chromiumDiskCacheNames)
        let stores = ScanPolicy.browserStores.filter { $0.layout == .chromium && $0.cacheRoot != nil }
        XCTAssertEqual(stores.map(\.name), ["Chrome", "Brave", "Brave Beta", "Brave Nightly", "Microsoft Edge", "Opera"])
        for store in stores {
            let cacheRoot = try XCTUnwrap(store.cacheRoot)
            for name in names {
                try write("\(cacheRoot)/\(name)/f")
                try write("\(cacheRoot)/Profile 2/\(name)/f")
            }
        }

        let findings = await scan().findings

        XCTAssertEqual(findings.count, stores.count * names.count * 2)
        for finding in findings {
            let name = URL(fileURLWithPath: finding.path).lastPathComponent
            XCTAssertEqual(finding.riskLevel, ["image_cache", "Media Cache"].contains(name) ? .review : .safe, finding.path)
            XCTAssertEqual(ScanPolicy.deletionRoute(for: finding, home: home), .trash, finding.path)
        }
    }

    func testOnlyAKnownCacheFolderAtItsExactPlaceIsSafe() {
        XCTAssertTrue(ScanPolicy.safeChromiumDiskCacheNames.isSubset(of: ScanPolicy.chromiumDiskCacheNames))
        let cases: [(path: String, isSafe: Bool)] = [
            ("Library/Caches/Google/Chrome/Default/Cache", true),
            ("library/caches/google/chrome/PROFILE 1/code cache", true),
            ("Library/Caches/Microsoft Edge/Guest Profile/GPUCache", true),
            ("Library/Caches/BraveSoftware/Brave-Browser-Beta/Default/Code Cache", true),
            ("Library/Caches/com.operasoftware.Opera/Cache", true),
            // Not confirmed to hold only what the browser fetches again.
            ("Library/Caches/com.operasoftware.Opera/Media Cache", false),
            ("Library/Caches/Google/Chrome/Default/image_cache", false),
            // Inside a cache, a profile, a root: never the item itself.
            ("Library/Caches/Google/Chrome/Default/Cache/Cache_Data", false),
            ("Library/Caches/Google/Chrome/Default", false),
            ("Library/Caches/Google/Chrome", false),
            // Look-alikes.
            ("Library/Caches/Google/Chrome/Default/Cache2", false),
            ("Library/Caches/Google/Chrome/Default/Cache Storage", false),
            ("Library/Caches/Google/Chrome/Default/Code", false),
            ("Library/Caches/Google/Chrome/Default/Local Storage", false),
            ("Library/Caches/Google/Chrome/Other/Cache", false),
            ("Library/Caches/Google/Chrome/Default/Default/Cache", false),
            ("Library/Caches/Google/Chrome-headless/Default/Cache", false),
            ("Library/Caches/Google/Default/Cache", false),
            // Other layouts and places.
            ("Library/Caches/com.apple.Safari", false),
            ("Library/Caches/com.apple.Safari/Cache", false),
            ("Library/Caches/Firefox/Profiles/x/cache2", false),
            ("Library/Caches/Firefox/Default/Cache", false),
            ("Library/Caches/Arc/Default/Cache", false),
            ("Library/Application Support/Google/Chrome/Default/Cache", false),
            ("Documents/Library/Caches/Google/Chrome/Default/Cache", false),
        ]
        for testCase in cases {
            let url = home.appending(path: testCase.path)
            XCTAssertEqual(ScanPolicy.isSafeChromiumDiskCache(url, home: home), testCase.isSafe, testCase.path)
            XCTAssertFalse(ScanPolicy.isSafeChromiumDiskCache(url, home: root.appending(path: "other")), testCase.path)
            if testCase.isSafe { XCTAssertTrue(ScanPolicy.isBrowserDiskCache(url, home: home), testCase.path) }
        }
    }

    func testAReviewOnlyNameAnywhereInThePathKeepsACacheOnReview() {
        let reviewHome = root.appending(path: "Service Worker/home")
        let cache = reviewHome.appending(path: "Library/Caches/Google/Chrome/Default/Cache")

        XCTAssertTrue(ScanPolicy.isBrowserDiskCache(cache, home: reviewHome))
        XCTAssertFalse(ScanPolicy.isSafeChromiumDiskCache(cache, home: reviewHome))
    }

    func testQuickCleanTakesSafeCachesOnlyAndStillRefusesARunningBrowser() async throws {
        let chrome = try write("Library/Caches/Google/Chrome/Default/Cache/f").deletingLastPathComponent()
        let edge = try write("Library/Caches/Microsoft Edge/Default/Cache/f").deletingLastPathComponent()
        let safari = try write("Library/Caches/com.apple.Safari/WebKitCache/index")
        let findings = await scan().findings

        let result = try await makeEngine(running: [Self.chrome]).quickClean(findings: findings, profileName: "test")

        XCTAssertEqual(result.succeeded.map(\.originalPath), [edge.path])
        XCTAssertEqual(result.skipped.map(\.path), [chrome.path])
        XCTAssertTrue(result.skipped.first?.reason.contains("quit Chrome first") == true, "\(result.skipped)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: safari.path))
    }

    /// A large cache never finishes its walk, and the time can run out before a small one is reached.
    func testASafeCacheWithoutAFullWalkIsJudgedByItsTopFolders() throws {
        let now = Date()
        let old = [FileAttributeKey.modificationDate: now.addingTimeInterval(-40 * 86_400)]
        let used = try write("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/f")
        let unused = try write("Library/Caches/Microsoft Edge/Default/Cache/Cache_Data/f")
        // Deepest first; only `Cache_Data` of the used cache keeps today's date.
        for url in [unused, unused.deletingLastPathComponent(), unused.deletingLastPathComponent().deletingLastPathComponent(),
                    used, used.deletingLastPathComponent().deletingLastPathComponent()] {
            try FileManager.default.setAttributes(old, ofItemAtPath: url.path)
        }
        let usedCache = used.deletingLastPathComponent().deletingLastPathComponent().path
        let unusedCache = unused.deletingLastPathComponent().deletingLastPathComponent().path
        let gone = home.appending(path: "Library/Caches/Google/Chrome/Profile 1/Cache").path
        let findings = [usedCache, unusedCache, gone].map {
            ScanFinding(category: .browserCaches, riskLevel: .safe, reason: "test", path: $0, sizeBytes: 1, lastUsed: nil, confidence: 1)
        }

        let outOfTime = CacheActivityLabeler.labels(for: findings, home: home, now: now, budgetSeconds: 0)
        let cutShort = CacheActivityLabeler.labels(for: findings, home: home, now: now, maxEntries: 0)

        for labels in [outOfTime, cutShort] {
            XCTAssertEqual(labels[usedCache]?.activity, .hot)
            XCTAssertEqual(labels[unusedCache]?.activity, .cold)
            XCTAssertEqual(labels[gone], CacheActivityLabel(activity: .hot, newestEntryDate: nil, isComplete: false))
        }
    }

    // MARK: - Site data

    func testOnlyRowsTheEnginePathGateAcceptsAreOffered() async throws {
        let support = "Library/Application Support/"
        let kept = [
            "Google/Chrome/Default/IndexedDB", "Google/Chrome/Default/databases", "Google/Chrome/Default/Local Storage",
            "Google/Chrome/Default/Service Worker", "Google/Chrome/Profile 1/Service Worker",
        ].map { support + $0 }
        let refused = [
            "Google/Chrome/Default/Sessions", "Google/Chrome/Profile 1/IndexedDB", "Google/Chrome/Profile 1/databases",
            "Google/Chrome/Profile 1/Local Storage", "Firefox/Profiles/ab.default/indexedDB",
        ].map { support + $0 }
        for folder in kept + refused { try write("\(folder)/data", ageDays: 40) }
        let files = ["Google/Chrome/Default/History", "Google/Chrome/Default/Cookies",
                     "Firefox/Profiles/ab.default/places.sqlite", "Firefox/Profiles/ab.default/cookies.sqlite"].map { support + $0 }
        for file in files + ["Library/Safari/History.db", "Library/Safari/Cookies.binarycookies"] {
            try write(file, ageDays: 40)
        }
        let webData = try write(support + "Google/Chrome/Default/Web Data", ageDays: 40)

        let findings = await scan([BrowserExtendedArtifactsRule(), BrowserReviewDataRule()]).findings

        XCTAssertEqual(Set(findings.map(\.path)), Set(kept.map { home.appending(path: $0).path } + [webData.path]))
        XCTAssertTrue(findings.allSatisfy { ScanPolicy.isCleanupPersonaPath(URL(fileURLWithPath: $0.path)) })
        XCTAssertTrue(findings.allSatisfy { $0.riskLevel == .review })
    }

    // MARK: - Locations

    func testDiskCacheMatchesOnlyFoldersInsideAKnownStoreInThisHome() {
        let cases: [(path: String, isCache: Bool)] = [
            ("Library/Caches/Google/Chrome/Default/Cache", true),
            ("library/caches/google/chrome/DEFAULT/cache/Cache_Data/f", true),
            ("Library/Caches/Firefox/Profiles/x/cache2", true),
            ("Library/Caches/com.apple.Safari", true),
            ("Library/Caches/com.operasoftware.Opera/Cache", true),
            ("Library/Caches/Google/Chrome", false),
            ("Library/Caches/Google/Chrome/Default", false),
            ("Library/Caches/Google/Chrome-headless/Default/Cache", false),
            ("Library/Caches/Google/Chrome/Other/Cache", false),
            // A profile kept in the cache folder has site data beside its caches.
            ("Library/Caches/Google/Chrome/Default/Local Storage", false),
            ("Library/Caches/Google/Chrome/Default/image_cache", true),
            ("Library/Caches/Firefox/Profiles/x", false),
            ("Library/Caches/com.apple.Safari.SafeBrowsing", false),
            ("Library/Application Support/Google/Chrome/Default/Cache", false),
            ("Documents/Library/Caches/Google/Chrome/Default/Cache", false),
        ]
        for testCase in cases {
            let url = home.appending(path: testCase.path)
            XCTAssertEqual(ScanPolicy.isBrowserDiskCache(url, home: home), testCase.isCache, testCase.path)
            XCTAssertFalse(ScanPolicy.isBrowserDiskCache(url, home: root.appending(path: "other")), testCase.path)
        }
    }

    func testAgeGateIsLiftedForRebuildableCachesOnly() {
        let cases: [(path: String, category: ScanCategory, isLifted: Bool)] = [
            ("Library/Caches/Google/Chrome/Default/Cache", .browserCaches, true),
            ("Library/Application Support/Google/Chrome/Default/GPUCache", .browserCaches, true),
            ("Library/Application Support/Google/Chrome/GrShaderCache", .browserCaches, true),
            ("Library/Application Support/Google/Chrome/Default/Service Worker", .browserCaches, false),
            ("Library/Application Support/Google/Chrome/Default/IndexedDB", .browserCaches, false),
            ("Library/Application Support/Google/Chrome/Default/Web Data", .browserCaches, false),
            ("Library/Caches/com.example.app", .browserCaches, false),
            ("Library/Caches/Google/Chrome/Default/Cache", .userCaches, false),
        ]
        for testCase in cases {
            let age = ScanPolicy.minimumAgeSeconds(
                forCleanupPath: home.appending(path: testCase.path), category: testCase.category, home: home)
            XCTAssertEqual(age, testCase.isLifted ? nil : ScanPolicy.defaultCacheMinAgeSeconds, testCase.path)
        }
    }

    // MARK: - The engine

    func testAFreshlyWrittenCacheIsOfferedAndCleanedAsOneTrashItem() async throws {
        for index in 0..<50 { try write("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/f_\(index)") }
        let findings = await scan().findings

        let result = try await makeEngine().clean(findings: findings, profileName: "test", deletesCachesPermanently: true)

        XCTAssertEqual(result.succeeded.map(\.originalPath), findings.map(\.path), "\(result.skipped)")
        XCTAssertEqual(result.succeeded.map(\.route), [.trash])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Trash").path).count, 1)
    }

    func testARunningBrowserKeepsItsCacheAndTheReasonSaysWhatToQuit() async throws {
        let chrome = try write("Library/Caches/Google/Chrome/Default/Code Cache/js/index")
        let edge = try write("Library/Caches/Microsoft Edge/Default/Cache/f").deletingLastPathComponent()

        // No file is open: the running app alone must hold the folder back.
        let result = try await makeEngine(running: [Self.chrome]).clean(findings: await scan().findings, profileName: "test")

        XCTAssertEqual(result.succeeded.map(\.originalPath), [edge.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: chrome.path))
        let skip = try XCTUnwrap(result.skipped.first)
        guard case .inUse = skip.error else { return XCTFail("\(skip.error)") }
        XCTAssertTrue(skip.reason.contains("in use by Chrome; quit Chrome first"), skip.reason)
        XCTAssertEqual(RunningAppSkipSummary.message(for: result.skipped), "1 item skipped: quit Chrome first.")
    }

    func testARunningBrowserKeepsItsShaderCachesAndSiteData() async throws {
        let support = "Library/Application Support/Google/Chrome/Default/"
        let gpu = try write(support + "GPUCache/data_0", ageDays: 40).deletingLastPathComponent()
        let storage = try write(support + "Local Storage/1.ldb", ageDays: 40).deletingLastPathComponent()
        let findings = [finding(gpu, risk: .safe), finding(storage, risk: .review)]

        let held = try await makeEngine(running: [Self.chrome]).clean(findings: findings, profileName: "test", dryRun: true)
        let idle = try await makeEngine().clean(findings: findings, profileName: "test", dryRun: true)

        XCTAssertEqual(held.succeeded.map(\.originalPath), [])
        XCTAssertEqual(idle.succeeded.map(\.originalPath), findings.map(\.path), "\(idle.skipped)")
    }

    func testAnOpenFileKeepsTheFolderWithoutARunningBrowser() async throws {
        let file = try write("Library/Caches/Google/Chrome/Default/Cache/f")
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p9\ncbackupd\nn\(file.path)\n")

        let result = try await makeEngine(snapshot: snapshot).clean(findings: await scan().findings, profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertTrue(result.skipped.first?.reason.contains("backupd (pid 9)") == true)
        XCTAssertNil(RunningAppSkipSummary.message(for: result.skipped))
    }

    func testAnExcludedPathInsideACacheFolderKeepsTheWholeFolder() async throws {
        let file = try write("Library/Caches/Google/Chrome/Default/Cache/Cache_Data/f")
        let other = try write("Library/Caches/Google/Chrome/Default/Code Cache/f").deletingLastPathComponent()
        let exclusions = ExclusionList(entries: [ExclusionEntry(path: file.path, matchType: .exact)])
        let offered = await scan(exclusions: exclusions).findings
        XCTAssertEqual(offered.map(\.path), [other.path], "a row that can never be cleaned is not offered")

        // Excluded after the scan.
        let stale = finding(file.deletingLastPathComponent().deletingLastPathComponent(), risk: .review)
        let result = try await makeEngine(exclusions: exclusions).clean(findings: [stale], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        guard case .excludedByUser = try XCTUnwrap(result.skipped.first).error else { return XCTFail("\(result.skipped)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAPerFileRecordFromAnOlderVersionStillRestores() async throws {
        let trashed = root.appending(path: "Trash/f_1")
        try Data("x".utf8).write(to: trashed)
        let file = home.appending(path: "Library/Caches/Google/Chrome/Default/Cache/f_1")
        let item = CleanupItem(finding: finding(file, risk: .review), trashedPath: trashed.path, route: .trash)

        let record = CleanupTransaction(profileName: "test", isDryRun: false, items: [item])
        _ = await makeEngine().restore(transaction: record)

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: - The content walk

    func testWalkFitsARealCacheOnlyAtTheExactLocation() throws {
        let count = ScanPolicy.directorySensitiveWalkEntryBudget + 10
        let cache = home.appending(path: "Library/Caches/Google/Chrome/Default/Cache")
        let other = home.appending(path: "Library/Caches/com.example.app")
        for folder in [cache, other] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<count {
                XCTAssertTrue(FileManager.default.createFile(atPath: folder.path + "/\(index)", contents: nil))
            }
        }

        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: cache, home: home, timeBudget: 60), .clear)
        XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: other, home: home, timeBudget: 60), .budgetExhausted)
    }

    func testWalkStillRefusesSignInDataAnywhereInABrowserCache() throws {
        for name in ["Cookies", "deep/Login Data", "old session/x", "Tool.app/Contents/Cookies", "x/login.keychain-db"] {
            let cache = home.appending(path: "Library/Caches/Google/Chrome/Default/Cache")
            try? FileManager.default.removeItem(at: cache)
            try write("Library/Caches/Google/Chrome/Default/Cache/\(name)")

            XCTAssertEqual(ScanPolicy.directorySensitiveContent(under: cache, home: home), .found, name)
        }
    }

    // MARK: - The result card's line

    func testSkipSummaryCountsOnlyBrowserSkips() {
        let held = ["Chrome", "Safari", "Chrome"].map { name in
            let store = ScanPolicy.browserStores.first { $0.name == name }!
            return CleanupSkippedItem(path: "/x/\(name)", error: .inUse("/x/\(name)", holder: store.openHolder))
        }
        let other = CleanupSkippedItem(path: "/y", error: .tooNew("/y"))

        XCTAssertEqual(RunningAppSkipSummary.message(for: held), "3 items skipped: quit Chrome and Safari first.")
        XCTAssertEqual(RunningAppSkipSummary.message(for: held + [other]), "3 of 4 items skipped: quit Chrome and Safari first.")
        XCTAssertNil(RunningAppSkipSummary.message(for: [other]))
    }

    // MARK: - Helpers

    @discardableResult
    private func write(_ relative: String, ageDays: Double = 0) throws -> URL {
        let file = home.appending(path: relative)
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: file)
        guard ageDays > 0 else { return file }
        let date = Date().addingTimeInterval(-ageDays * 86_400)
        for path in [file.path, folder.path] {
            try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: path)
        }
        return file
    }

    private func scan(
        _ rules: [any ScanRule] = [BrowserCachesRule()], exclusions: ExclusionList = .empty
    ) async -> ScanReport {
        await ScanRunner(environment: ScanEnvironment(homeDirectory: home), exclusionList: exclusions).run(rules: rules)
    }

    private func finding(_ url: URL, risk: RiskLevel) -> ScanFinding {
        ScanFinding(category: .browserCaches, riskLevel: risk, reason: "test", path: url.path, sizeBytes: 2048,
                    lastUsed: nil, confidence: 1)
    }

    private func makeEngine(
        snapshot: OpenFileSnapshot = .nothingOpen, running: [RunningApp] = [], exclusions: ExclusionList = .empty
    ) -> CleanupEngine {
        let trash = root.appending(path: "Trash")
        return CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { exclusions },
            trashItem: { url in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            openFiles: CountingSnapshotProvider(snapshot: snapshot),
            runningApps: FixedRunningAppsList(apps: running),
            homeDirectory: home
        )
    }
}
