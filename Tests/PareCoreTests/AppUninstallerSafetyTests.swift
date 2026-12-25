import XCTest
@testable import PareCore

final class AppUninstallerSafetyTests: XCTestCase {

    // MARK: - Fixtures

    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var systemLibrary: URL { root.appendingPathComponent("system-library") }
    private var trashDir: URL { root.appendingPathComponent("trash") }
    private var library: URL { home.appendingPathComponent("Library") }

    private let chromeID = "com.google.Chrome"

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AppUninstallerSafety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private struct StubRunningApps: RunningAppsProviding {
        let apps: [RunningApp]
        func runningApps() -> [RunningApp] { apps }
    }

    /// Returns what LaunchServices does: every registered copy, including the one being removed.
    private struct StubAppCopies: AppCopyLocating {
        let urls: [URL]
        func appURLs(forBundleID bundleID: String) -> [URL] { urls }
    }

    private actor StubUnloader: LaunchAgentUnloading {
        let outcome: LaunchAgentUnloadOutcome
        private(set) var unloaded: [String] = []
        init(outcome: LaunchAgentUnloadOutcome) { self.outcome = outcome }
        func unload(plistAt url: URL) async -> LaunchAgentUnloadOutcome {
            unloaded.append(url.lastPathComponent)
            return outcome
        }
    }

    private actor CallLog {
        private(set) var calls: [[String]] = []
        func append(_ call: [String]) { calls.append(call) }
    }

    private var transactionsDir: URL { root.appendingPathComponent("transactions") }

    private func makeApp(
        bundleID: String? = "com.google.Chrome",
        name: String = "Google Chrome",
        folder: String = "Applications"
    ) throws -> InstalledApp {
        let appURL = root.appendingPathComponent("\(folder)/\(name).app")
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        return InstalledApp(
            name: name,
            bundleID: bundleID,
            version: "1.0",
            buildVersion: "1",
            path: appURL.path,
            sizeBytes: 10,
            installDate: nil,
            lastUsed: nil,
            isMAS: false,
            isSystemApp: false
        )
    }

    @discardableResult
    private func makeFile(_ url: URL, contents: String = "x") throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @discardableResult
    private func makeDirectory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try makeFile(url.appendingPathComponent("data.bin"))
        return url
    }

    private func makeUninstaller(
        unloader: any LaunchAgentUnloading = StubUnloader(outcome: .notLoaded),
        running: [RunningApp] = [],
        exclusions: ExclusionList? = .empty,
        openFiles: any OpenFileSnapshotProviding = CountingSnapshotProvider(snapshot: .nothingOpen),
        appCopies: [URL] = [],
        beforeMove: (@Sendable (URL) -> Void)? = nil,
        store: CleanupTransactionStore? = nil,
        vmWalkMaxEntries: Int = ScanPolicy.vmBundleWalkMaxEntries
    ) -> AppUninstaller {
        let trashDir = self.trashDir
        return AppUninstaller(
            home: home,
            systemLibrary: systemLibrary,
            launchAgents: unloader,
            runningApps: StubRunningApps(apps: running),
            openFiles: openFiles,
            appCopies: StubAppCopies(urls: appCopies),
            exclusions: { exclusions },
            trashItem: { url in
                beforeMove?(url)
                return try FakeTrash.move(url, into: trashDir)
            },
            transactionStore: store ?? CleanupTransactionStore(directory: transactionsDir),
            vmWalkMaxEntries: vmWalkMaxEntries
        )
    }

    /// Turns the transactions folder into a plain file so every later save throws.
    private static func breakStore(at directory: URL) {
        try? FileManager.default.removeItem(at: directory)
        try? Data("x".utf8).write(to: directory)
    }

    private func names(_ leftovers: [AppLeftover]) -> Set<String> {
        Set(leftovers.map { URL(fileURLWithPath: $0.path).lastPathComponent })
    }

    // MARK: - Name matching

    func testBundleIDNameMatchRespectsDotBoundaries() {
        let cases: [(String, BundleIDNameMatch)] = [
            ("com.google.Chrome.plist", .exact),
            ("com.google.Chrome", .exact),
            ("COM.GOOGLE.CHROME.PLIST", .exact),
            ("com.google.Chrome.canary.plist", .derived),
            ("com.google.Chromebook.plist", .none),
            ("com.google.Chrome-helper.plist", .none),
            ("org.com.google.Chrome.plist", .none),
        ]
        for (name, expected) in cases {
            XCTAssertEqual(ScanPolicy.bundleIDNameMatch(name, bundleID: chromeID), expected, name)
        }
    }

    func testGroupContainerMatchesWholeComponentsOnly() {
        let cases: [(String, Bool)] = [
            ("ABCDE12345.com.foo", true),
            ("group.com.foo.shared", true),
            ("com.foo", true),
            ("ABCDE12345.com.foobar", false),
            ("ABCDE12345.xcom.foo", false),
            ("com", false),
        ]
        for (name, expected) in cases {
            XCTAssertEqual(ScanPolicy.groupContainerNameMatches(name, bundleID: "com.foo"), expected, name)
        }
    }

    func testMoreSpecificInstalledAppClaimsItsOwnFiles() {
        let canary = "com.google.Chrome.canary.plist"
        XCTAssertTrue(ScanPolicy.isLeftoverClaimedByOtherApp(
            canary, bundleID: chromeID, otherBundleIDs: ["com.google.Chrome.canary"], isGroupContainer: false
        ))
        XCTAssertFalse(ScanPolicy.isLeftoverClaimedByOtherApp(
            canary, bundleID: chromeID, otherBundleIDs: ["com.google"], isGroupContainer: false
        ))
        XCTAssertFalse(ScanPolicy.isLeftoverClaimedByOtherApp(
            canary, bundleID: chromeID, otherBundleIDs: [], isGroupContainer: false
        ))
        XCTAssertTrue(ScanPolicy.isLeftoverClaimedByOtherApp(
            "ABCDE12345.com.foo.pro", bundleID: "com.foo", otherBundleIDs: ["com.foo.pro"], isGroupContainer: true
        ))
    }

    func testBundleIDsThatCouldEscapeLibraryAreRejected() {
        XCTAssertTrue(ScanPolicy.isUsableLeftoverBundleID("com.foo-bar.app_1"))
        XCTAssertFalse(ScanPolicy.isUsableLeftoverBundleID(""))
        XCTAssertFalse(ScanPolicy.isUsableLeftoverBundleID(".."))
        XCTAssertFalse(ScanPolicy.isUsableLeftoverBundleID("com.foo/../../Documents"))
        XCTAssertFalse(ScanPolicy.isUsableLeftoverBundleID("../Documents"))
    }

    func testLeftoverLocationIsDirectChildOfKnownLibraryFolder() {
        XCTAssertTrue(ScanPolicy.isAppLeftoverLocation(library.appendingPathComponent("Preferences/a.plist").path, home: home))
        XCTAssertTrue(ScanPolicy.isAppLeftoverLocation(library.appendingPathComponent("Group Containers/T.com.foo").path, home: home))
        XCTAssertFalse(ScanPolicy.isAppLeftoverLocation(library.appendingPathComponent("Preferences/sub/a.plist").path, home: home))
        XCTAssertFalse(ScanPolicy.isAppLeftoverLocation(home.appendingPathComponent("Documents/a").path, home: home))
        XCTAssertFalse(ScanPolicy.isAppLeftoverLocation(library.appendingPathComponent("Caches/../../Documents").path, home: home))
        XCTAssertFalse(ScanPolicy.isAppLeftoverLocation(systemLibrary.appendingPathComponent("LaunchDaemons/a.plist").path, home: home))
    }

    // MARK: - Discovery

    func testChromeUninstallDoesNotOfferCanaryOrLookalikes() throws {
        let prefs = library.appendingPathComponent("Preferences")
        try makeFile(prefs.appendingPathComponent("com.google.Chrome.plist"))
        try makeFile(prefs.appendingPathComponent("com.google.Chrome.canary.plist"))
        try makeFile(prefs.appendingPathComponent("com.google.Chromebook.plist"))
        try makeFile(library.appendingPathComponent("LaunchAgents/com.google.Chrome.canary.agent.plist"))
        let app = try makeApp()

        let withCanaryInstalled = makeUninstaller().findLeftovers(for: app, otherBundleIDs: ["com.google.Chrome.canary"])
        XCTAssertEqual(names(withCanaryInstalled), ["com.google.Chrome.plist"])

        let withoutCanary = makeUninstaller().findLeftovers(for: app)
        let canary = try XCTUnwrap(withoutCanary.first { $0.path.hasSuffix("com.google.Chrome.canary.plist") })
        XCTAssertFalse(canary.isSelectedByDefault, "a derived name may be another app's own bundle ID")
        XCTAssertFalse(names(withoutCanary).contains("com.google.Chromebook.plist"))
        let exact = try XCTUnwrap(withoutCanary.first { $0.path.hasSuffix("com.google.Chrome.plist") })
        XCTAssertTrue(exact.isSelectedByDefault)
    }

    func testLaunchItemsAreUnselectedAndSystemOnesReportOnly() throws {
        try makeFile(library.appendingPathComponent("LaunchAgents/com.google.Chrome.plist"))
        try makeFile(systemLibrary.appendingPathComponent("LaunchDaemons/com.google.Chrome.helper.plist"))
        try makeFile(systemLibrary.appendingPathComponent("LaunchAgents/com.google.Chrome.plist"))

        let leftovers = makeUninstaller().findLeftovers(for: try makeApp())

        XCTAssertEqual(leftovers.count, 3)
        XCTAssertTrue(leftovers.allSatisfy { !$0.isSelectedByDefault })
        let system = leftovers.filter { $0.path.hasPrefix(systemLibrary.path) }
        XCTAssertEqual(system.count, 2)
        XCTAssertTrue(system.allSatisfy(\.isReportOnly))
        XCTAssertEqual(leftovers.filter { !$0.isReportOnly }.map(\.category), [.launchAgents])
    }

    func testGroupContainersMatchOnBoundaryAndStartUnselected() throws {
        let groups = library.appendingPathComponent("Group Containers")
        try makeDirectory(groups.appendingPathComponent("ABCDE12345.com.foo.app"))
        try makeDirectory(groups.appendingPathComponent("ABCDE12345.com.foo.appbar"))

        let leftovers = makeUninstaller().findLeftovers(for: try makeApp(bundleID: "com.foo.app", name: "Foo"))

        XCTAssertEqual(names(leftovers), ["ABCDE12345.com.foo.app"])
        XCTAssertTrue(leftovers[0].isGroupContainer)
        XCTAssertFalse(leftovers[0].isSelectedByDefault)
    }

    func testSymlinkedLeftoversAreNeverOffered() throws {
        let target = try makeDirectory(home.appendingPathComponent("Documents/Precious"))
        let support = library.appendingPathComponent("Application Support")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: support.appendingPathComponent(chromeID), withDestinationURL: target
        )
        try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))

        let leftovers = makeUninstaller().findLeftovers(for: try makeApp())

        XCTAssertEqual(leftovers.map(\.category), [.caches])
    }

    func testExcludedLeftoversAreReportOnly() throws {
        let caches = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let exclusions = ExclusionList(entries: [ExclusionEntry(path: caches.path, matchType: .prefix)])

        let leftovers = makeUninstaller(exclusions: exclusions).findLeftovers(for: try makeApp())

        let cache = try XCTUnwrap(leftovers.first)
        XCTAssertTrue(cache.isReportOnly)
        XCTAssertFalse(cache.isSelectedByDefault)
    }

    func testVMHoldingContainersAreReportOnly() throws {
        let cases: [(id: String, name: String, payload: String)] = [
            ("com.utmapp.UTM", "UTM", "Data/Documents/Linux.utm/config.plist"),
            ("com.docker.docker", "Docker", "Data/vms/0/data/Docker.raw"),
        ]
        for entry in cases {
            let container = library.appendingPathComponent("Containers/\(entry.id)")
            try makeFile(container.appendingPathComponent(entry.payload))

            let leftovers = makeUninstaller().findLeftovers(for: try makeApp(bundleID: entry.id, name: entry.name))

            let offered = try XCTUnwrap(leftovers.first { $0.path == container.path }, entry.id)
            XCTAssertTrue(offered.isReportOnly, entry.id)
            XCTAssertFalse(offered.isSelectedByDefault, entry.id)
            XCTAssertEqual(offered.reportOnlyReason, AppUninstaller.vmDataReason, entry.id)
        }
    }

    func testContainerHoldingNestedVMBundleIsReportOnly() throws {
        let container = library.appendingPathComponent("Containers/\(chromeID)")
        try makeFile(container.appendingPathComponent("Data/Library/vm/Win.pvm/config.pvs"))

        let leftovers = makeUninstaller().findLeftovers(for: try makeApp())

        let offered = try XCTUnwrap(leftovers.first { $0.path == container.path })
        XCTAssertTrue(offered.isReportOnly)
        XCTAssertFalse(offered.isSelectedByDefault)
        XCTAssertEqual(offered.reportOnlyReason, AppUninstaller.vmDataReason)
    }

    func testOrdinaryContainerWithFilesStaysSelectable() throws {
        let container = library.appendingPathComponent("Containers/\(chromeID)")
        try makeFile(container.appendingPathComponent("Data/Library/Preferences/settings.plist"))

        let leftovers = makeUninstaller().findLeftovers(for: try makeApp())

        let offered = try XCTUnwrap(leftovers.first { $0.path == container.path })
        XCTAssertFalse(offered.isReportOnly)
        XCTAssertTrue(offered.isSelectedByDefault)
    }

    func testScanForVMBundleIsUnknownOnlyPastTheBudget() throws {
        let folder = library.appendingPathComponent("Containers/\(chromeID)")
        try makeFile(folder.appendingPathComponent("a.txt"))
        try makeFile(folder.appendingPathComponent("b.txt"))

        XCTAssertEqual(ScanPolicy.scanForVMBundle(at: folder, maxEntries: 1), .unknown)
        XCTAssertEqual(ScanPolicy.scanForVMBundle(at: folder, maxEntries: 2), .clear)
        XCTAssertEqual(ScanPolicy.scanForVMBundle(at: folder), .clear)
    }

    func testScanForVMBundleFindsNestedBundle() throws {
        let folder = library.appendingPathComponent("Containers/\(chromeID)")
        try makeFile(folder.appendingPathComponent("Data/vm/Win.pvm/config.pvs"))

        XCTAssertEqual(ScanPolicy.scanForVMBundle(at: folder), .found)
    }

    func testOversizedContainerGetsUncheckedReason() throws {
        let container = library.appendingPathComponent("Containers/\(chromeID)")
        try makeFile(container.appendingPathComponent("a.txt"))
        try makeFile(container.appendingPathComponent("b.txt"))

        let leftovers = makeUninstaller(vmWalkMaxEntries: 1).findLeftovers(for: try makeApp())

        let offered = try XCTUnwrap(leftovers.first { $0.path == container.path })
        XCTAssertTrue(offered.isReportOnly)
        XCTAssertEqual(offered.reportOnlyReason, AppUninstaller.vmUncheckedReason)
    }

    func testOversizedCacheIsNotWalkedForVMBundles() throws {
        let cache = library.appendingPathComponent("Caches/\(chromeID)")
        try makeFile(cache.appendingPathComponent("a.txt"))
        try makeFile(cache.appendingPathComponent("b.txt"))

        let leftovers = makeUninstaller(vmWalkMaxEntries: 1).findLeftovers(for: try makeApp())

        let offered = try XCTUnwrap(leftovers.first { $0.path == cache.path })
        XCTAssertFalse(offered.isReportOnly)
        XCTAssertNil(offered.reportOnlyReason)
    }

    func testUninstallRefusesOversizedContainerWithUncheckedReason() async throws {
        let app = try makeApp()
        let container = library.appendingPathComponent("Containers/\(chromeID)")
        try makeFile(container.appendingPathComponent("a.txt"))
        try makeFile(container.appendingPathComponent("b.txt"))

        let result = try await makeUninstaller(vmWalkMaxEntries: 1).uninstall(app: app, leftovers: [
            AppLeftover(path: container.path, sizeBytes: 1, category: .containers),
        ])

        XCTAssertEqual(result.skipped.map(\.path), [container.path])
        XCTAssertEqual(result.skipped.first?.reason, AppUninstaller.vmUncheckedReason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.path))
    }

    func testUninstallRefusesContainerHoldingNestedVMBundle() async throws {
        let app = try makeApp()
        let container = library.appendingPathComponent("Containers/\(chromeID)")
        try makeFile(container.appendingPathComponent("Data/Library/vm/Win.pvm/config.pvs"))

        let result = try await makeUninstaller().uninstall(app: app, leftovers: [
            AppLeftover(path: container.path, sizeBytes: 1, category: .containers),
        ])

        XCTAssertEqual(result.trashed, [app.path])
        XCTAssertEqual(result.skipped.map(\.path), [container.path])
        XCTAssertEqual(result.skipped.first?.reason, AppUninstaller.vmDataReason)
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.path))
    }

    func testOrdinaryContainerStaysSelectable() throws {
        let container = try makeDirectory(library.appendingPathComponent("Containers/\(chromeID)"))

        let leftovers = makeUninstaller().findLeftovers(for: try makeApp())

        let offered = try XCTUnwrap(leftovers.first { $0.path == container.path })
        XCTAssertFalse(offered.isReportOnly)
        XCTAssertTrue(offered.isSelectedByDefault)
    }

    func testUninstallRefusesVMContainerEvenWithoutReportOnlyFlag() async throws {
        let app = try makeApp(bundleID: "com.utmapp.UTM", name: "UTM")
        let container = library.appendingPathComponent("Containers/com.utmapp.UTM")
        try makeFile(container.appendingPathComponent("Data/Documents/Linux.utm/config.plist"))

        let result = try await makeUninstaller().uninstall(app: app, leftovers: [
            AppLeftover(path: container.path, sizeBytes: 1, category: .containers),
        ])

        XCTAssertEqual(result.trashed, [app.path])
        XCTAssertEqual(result.skipped.map(\.path), [container.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.path))
    }

    // MARK: - Uninstall

    func testUninstallTrashesOnlyVerifiedLeftoversAndRecordsUndo() async throws {
        let app = try makeApp()
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let excluded = try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let outside = try makeFile(home.appendingPathComponent("Documents/\(chromeID)"))
        let linkTarget = try makeDirectory(home.appendingPathComponent("Documents/Target"))
        let link = library.appendingPathComponent("Application Support/\(chromeID)")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: linkTarget)
        let daemon = try makeFile(systemLibrary.appendingPathComponent("LaunchDaemons/\(chromeID).plist"))

        let uninstaller = makeUninstaller(
            exclusions: ExclusionList(entries: [ExclusionEntry(path: excluded.path, matchType: .exact)])
        )
        let result = try await uninstaller.uninstall(app: app, leftovers: [
            AppLeftover(path: cache.path, sizeBytes: 1, category: .caches),
            AppLeftover(path: excluded.path, sizeBytes: 1, category: .preferences),
            AppLeftover(path: outside.path, sizeBytes: 1, category: .support),
            AppLeftover(path: link.path, sizeBytes: 1, category: .support),
            AppLeftover(path: daemon.path, sizeBytes: 1, category: .launchDaemons, reportOnlyReason: "system"),
        ])

        XCTAssertEqual(result.trashed, [app.path, cache.path])
        XCTAssertEqual(Set(result.skipped.map(\.path)), [excluded.path, outside.path, link.path, daemon.path])
        for kept in [excluded, outside, daemon, linkTarget] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path), kept.path)
        }
        XCTAssertTrue(ScanPolicy.isSymbolicLink(atPath: link.path))

        let store = CleanupTransactionStore(directory: root.appendingPathComponent("transactions"))
        let transaction = try XCTUnwrap(try store.load(id: XCTUnwrap(result.transactionID)))
        XCTAssertEqual(transaction.items.map(\.originalPath), [app.path, cache.path])
        XCTAssertTrue(transaction.items.allSatisfy { $0.trashedPath != nil })
    }

    /// A leftover whose leaf is a real directory but whose parent folder is a symlink must still be refused.
    func testUninstallRefusesLeftoverUnderSymlinkedParent() async throws {
        let app = try makeApp()
        let realCaches = try makeDirectory(home.appendingPathComponent("RealCaches"))
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let cachesLink = library.appendingPathComponent("Caches")
        try FileManager.default.createSymbolicLink(at: cachesLink, withDestinationURL: realCaches)
        let leftover = try makeDirectory(cachesLink.appendingPathComponent(chromeID))

        XCTAssertFalse(ScanPolicy.isSymbolicLink(atPath: leftover.path), "leaf itself is a real directory")
        XCTAssertTrue(ScanPolicy.hasSymbolicLinkComponent(atPath: leftover.path))

        let result = try await makeUninstaller().uninstall(
            app: app,
            leftovers: [AppLeftover(path: leftover.path, sizeBytes: 1, category: .caches)]
        )

        XCTAssertEqual(result.trashed, [app.path])
        XCTAssertEqual(result.skipped.map(\.path), [leftover.path])
        XCTAssertEqual(result.skipped.first?.reason, "Symbolic link")
        XCTAssertTrue(FileManager.default.fileExists(atPath: leftover.path))
    }

    func testUninstallRefusesWhileAppRuns() async throws {
        let app = try makeApp()
        let uninstaller = makeUninstaller(running: [RunningApp(bundleIdentifier: "COM.GOOGLE.CHROME", name: "Chrome")])

        do {
            _ = try await uninstaller.uninstall(app: app, leftovers: [])
            XCTFail("expected appRunning")
        } catch let error as AppUninstallError {
            XCTAssertEqual(error, .appRunning("Google Chrome"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }

    func testUninstallRefusesWhenExclusionsUnreadable() async throws {
        let app = try makeApp()
        do {
            _ = try await makeUninstaller(exclusions: nil).uninstall(app: app, leftovers: [])
            XCTFail("expected exclusionsUnreadable")
        } catch let error as AppUninstallError {
            XCTAssertEqual(error, .exclusionsUnreadable)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }

    func testUserLaunchAgentIsKeptWhenBootoutFails() async throws {
        let agent = try makeFile(library.appendingPathComponent("LaunchAgents/\(chromeID).plist"))
        let unloader = StubUnloader(outcome: .failed("launchctl did not respond"))

        let result = try await makeUninstaller(unloader: unloader).uninstall(
            app: try makeApp(),
            leftovers: [AppLeftover(path: agent.path, sizeBytes: 1, category: .launchAgents)]
        )

        XCTAssertFalse(result.trashed.contains(agent.path))
        XCTAssertEqual(result.skipped.map(\.path), [agent.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: agent.path))
        let unloaded = await unloader.unloaded
        XCTAssertEqual(unloaded, ["\(chromeID).plist"])
    }

    func testUserLaunchAgentIsTrashedAfterBootout() async throws {
        let agent = try makeFile(library.appendingPathComponent("LaunchAgents/\(chromeID).plist"))
        let unloader = StubUnloader(outcome: .unloaded)

        let result = try await makeUninstaller(unloader: unloader).uninstall(
            app: try makeApp(),
            leftovers: [AppLeftover(path: agent.path, sizeBytes: 1, category: .launchAgents)]
        )

        XCTAssertTrue(result.trashed.contains(agent.path))
        let unloaded = await unloader.unloaded
        XCTAssertEqual(unloaded, ["\(chromeID).plist"])
    }

    func testOpenLeftoverIsSkippedWhileOthersAreTrashed() async throws {
        let app = try makeApp()
        let support = try makeDirectory(library.appendingPathComponent("Application Support/\(chromeID)"))
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let openDB = support.appendingPathComponent("db/History.sqlite").path
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p42\ncchrome_helper\nn\(openDB)\n")

        let result = try await makeUninstaller(openFiles: CountingSnapshotProvider(snapshot: snapshot)).uninstall(
            app: app,
            leftovers: [
                AppLeftover(path: support.path, sizeBytes: 1, category: .support),
                AppLeftover(path: cache.path, sizeBytes: 1, category: .caches),
            ]
        )

        XCTAssertEqual(result.trashed, [app.path, cache.path])
        XCTAssertEqual(result.skipped, [AppUninstallSkip(path: support.path, reason: "In use by chrome_helper (pid 42)")])
        XCTAssertTrue(FileManager.default.fileExists(atPath: support.path))
    }

    func testUninstallRefusesWhenOpenFileSnapshotUnavailable() async throws {
        let app = try makeApp()
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let agent = try makeFile(library.appendingPathComponent("LaunchAgents/\(chromeID).plist"))
        let unloader = StubUnloader(outcome: .unloaded)

        do {
            _ = try await makeUninstaller(unloader: unloader, openFiles: CountingSnapshotProvider(snapshot: nil)).uninstall(
                app: app,
                leftovers: [
                    AppLeftover(path: cache.path, sizeBytes: 1, category: .caches),
                    AppLeftover(path: agent.path, sizeBytes: 1, category: .launchAgents),
                ]
            )
            XCTFail("expected openFileCheckUnavailable")
        } catch let error as AppUninstallError {
            XCTAssertEqual(error, .openFileCheckUnavailable)
        }
        for kept in [app.path, cache.path, agent.path] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: kept), kept)
        }
        let unloaded = await unloader.unloaded
        XCTAssertTrue(unloaded.isEmpty, "nothing may be booted out when the uninstall is refused")
    }

    func testNothingOpenTrashesEveryLeftoverWithOneSnapshot() async throws {
        let app = try makeApp()
        let support = try makeDirectory(library.appendingPathComponent("Application Support/\(chromeID)"))
        let prefs = try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let provider = CountingSnapshotProvider(snapshot: .nothingOpen)

        let result = try await makeUninstaller(openFiles: provider).uninstall(app: app, leftovers: [
            AppLeftover(path: support.path, sizeBytes: 1, category: .support),
            AppLeftover(path: prefs.path, sizeBytes: 1, category: .preferences),
        ])

        XCTAssertEqual(result.trashed, [app.path, support.path, prefs.path])
        XCTAssertTrue(result.skipped.isEmpty)
        XCTAssertEqual(provider.calls, 1, "one listing per uninstall, never one per item")
    }

    func testListingIsRetakenAfterAgentBootout() async throws {
        let support = try makeDirectory(library.appendingPathComponent("Application Support/\(chromeID)"))
        let agent = try makeFile(library.appendingPathComponent("LaunchAgents/\(chromeID).plist"))
        let provider = CountingSnapshotProvider(snapshot: .nothingOpen)

        let result = try await makeUninstaller(unloader: StubUnloader(outcome: .unloaded), openFiles: provider).uninstall(
            app: try makeApp(),
            leftovers: [
                AppLeftover(path: support.path, sizeBytes: 1, category: .support),
                AppLeftover(path: agent.path, sizeBytes: 1, category: .launchAgents),
            ]
        )

        XCTAssertTrue(result.trashed.contains(support.path))
        XCTAssertTrue(result.trashed.contains(agent.path))
        XCTAssertEqual(provider.calls, 2, "a stopped agent may have held files in the first listing")
    }

    // MARK: - Other copies, bundle in use, generic IDs

    func testOtherCopiesMatchBundleIDCaseInsensitivelyAndSkipSelf() throws {
        let app = try makeApp()
        let copy = try makeApp(bundleID: "COM.GOOGLE.CHROME", folder: "Downloads")
        let canary = try makeApp(bundleID: "com.google.Chrome.canary", name: "Canary")
        let orphan = try makeApp(bundleID: nil, name: "Orphan")

        XCTAssertEqual(AppUninstaller.otherCopies(of: app, in: [app, copy, canary, orphan]), [copy.path])
        XCTAssertEqual(AppUninstaller.otherCopies(of: orphan, in: [app, orphan]), [])
    }

    func testAnotherInstalledCopyMakesEveryLeftoverReportOnly() throws {
        try makeDirectory(library.appendingPathComponent("Application Support/\(chromeID)"))
        try makeDirectory(library.appendingPathComponent("Containers/\(chromeID)"))
        try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let kept = try makeApp()
        let copy = try makeApp(folder: "Downloads")

        let leftovers = makeUninstaller().findLeftovers(for: copy, otherCopyPaths: [kept.path])

        XCTAssertEqual(leftovers.count, 3)
        XCTAssertTrue(leftovers.allSatisfy { $0.isReportOnly && !$0.isSelectedByDefault })
        XCTAssertEqual(leftovers.first?.reportOnlyReason, "Shared with the copy of Google Chrome at \(kept.path)")
    }

    func testUninstallWithAnotherCopyTrashesOnlyTheBundle() async throws {
        let kept = try makeApp()
        let copy = try makeApp(folder: "Downloads")
        let support = try makeDirectory(library.appendingPathComponent("Application Support/\(chromeID)"))
        let prefs = try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))

        // Built without report-only reasons, as if discovery had not known about the other copy.
        let result = try await makeUninstaller().uninstall(app: copy, leftovers: [
            AppLeftover(path: support.path, sizeBytes: 1, category: .support),
            AppLeftover(path: prefs.path, sizeBytes: 1, category: .preferences),
        ], otherCopyPaths: [kept.path])

        XCTAssertEqual(result.trashed, [copy.path])
        XCTAssertEqual(Set(result.skipped.map(\.path)), [support.path, prefs.path])
        for path in [kept.path, support.path, prefs.path] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), path)
        }
    }

    func testCopyOnlyLaunchServicesKnowsMakesLeftoversReportOnly() throws {
        try makeDirectory(library.appendingPathComponent("Containers/\(chromeID)"))
        try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let app = try makeApp()
        let nested = try makeApp(folder: "Applications/Old")

        let leftovers = makeUninstaller(appCopies: [URL(fileURLWithPath: app.path), URL(fileURLWithPath: nested.path)])
            .findLeftovers(for: app)

        XCTAssertEqual(leftovers.count, 2)
        XCTAssertTrue(leftovers.allSatisfy { $0.isReportOnly && !$0.isSelectedByDefault })
        XCTAssertEqual(leftovers.first?.reportOnlyReason, "Shared with the copy of Google Chrome at \(nested.path)")
    }

    func testLaunchServicesSelfTrashedAndMissingCopiesDoNotBlock() throws {
        let prefs = try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let app = try makeApp()
        let link = root.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("Applications"))
        let trashed = try makeApp(folder: "home/.Trash")
        let volumeTrash = try makeApp(folder: "Volume/.Trashes/501")

        let leftovers = makeUninstaller(appCopies: [
            link.appendingPathComponent("Google Chrome.app"),
            URL(fileURLWithPath: trashed.path),
            URL(fileURLWithPath: volumeTrash.path),
            root.appendingPathComponent("Gone/Google Chrome.app"),
        ]).findLeftovers(for: app)

        XCTAssertEqual(leftovers.map(\.path), [prefs.path])
        XCTAssertEqual(leftovers.first?.isReportOnly, false)
        XCTAssertEqual(leftovers.first?.isSelectedByDefault, true)
    }

    func testUninstallRechecksLaunchServicesCopiesAtTrashTime() async throws {
        let app = try makeApp()
        let nested = try makeApp(folder: "Applications/Old")
        let support = try makeDirectory(library.appendingPathComponent("Application Support/\(chromeID)"))

        // Discovery saw no other copy; one is registered by the time the user confirms.
        let result = try await makeUninstaller(appCopies: [URL(fileURLWithPath: app.path), URL(fileURLWithPath: nested.path)])
            .uninstall(app: app, leftovers: [AppLeftover(path: support.path, sizeBytes: 1, category: .support)])

        XCTAssertEqual(result.trashed, [app.path])
        XCTAssertEqual(result.skipped.map(\.path), [support.path])
        XCTAssertEqual(result.skipped.first?.reason, "Shared with the copy of Google Chrome at \(nested.path)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: support.path))
    }

    func testUninstallRefusesWhileSomethingRunsFromTheBundle() async throws {
        let app = try makeApp(bundleID: nil, name: "Foo")
        let helper = URL(fileURLWithPath: app.path)
            .appendingPathComponent("Contents/Library/LoginItems/FooHelper.app/Contents/MacOS/FooHelper").path
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p7\ncFooHelper\nn\(helper)\n")

        do {
            _ = try await makeUninstaller(openFiles: CountingSnapshotProvider(snapshot: snapshot)).uninstall(app: app, leftovers: [])
            XCTFail("expected appInUse")
        } catch let error as AppUninstallError {
            XCTAssertEqual(error, .appInUse(app: "Foo", holder: "FooHelper (pid 7)"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
        XCTAssertTrue(try CleanupTransactionStore(directory: transactionsDir).loadAll().isEmpty)
    }

    // MARK: - Symlinked rows

    /// The spelling `lsof` prints: `/private/var/…`, every link resolved.
    private func kernelPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func appRow(_ app: InstalledApp, at path: URL) -> InstalledApp {
        InstalledApp(
            name: app.name,
            bundleID: app.bundleID,
            version: app.version,
            buildVersion: app.buildVersion,
            path: path.path,
            sizeBytes: app.sizeBytes,
            installDate: nil,
            lastUsed: nil,
            isMAS: false,
            isSystemApp: false
        )
    }

    /// `Foo.app -> Foo/Foo.app`: the inventory lists the link, LaunchServices only the real bundle.
    private func makeLinkedRow() throws -> (row: InstalledApp, real: URL) {
        let bundle = try makeApp(folder: "Applications/Google Chrome")
        let real = URL(fileURLWithPath: bundle.path)
        let link = root.appendingPathComponent("Applications/Google Chrome.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        return (appRow(bundle, at: link), real)
    }

    /// The row sits under a linked folder, so its path is not the one `lsof` prints.
    private func makeRowInLinkedFolder(bundleID: String? = "com.google.Chrome") throws -> (row: InstalledApp, real: URL) {
        let bundle = try makeApp(bundleID: bundleID, folder: "RealApps")
        let folder = root.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: root.appendingPathComponent("RealApps"))
        return (appRow(bundle, at: folder.appendingPathComponent("Google Chrome.app")), URL(fileURLWithPath: bundle.path))
    }

    func testLinkedBundleIsReportedOnlyWhenTheRowItselfIsALink() throws {
        let linked = try makeLinkedRow()
        let inFolder = try makeRowInLinkedFolder()
        let target = kernelPath(linked.real.path)

        XCTAssertEqual(ScanPolicy.linkedAppBundle(forRow: linked.row.path), target)
        XCTAssertEqual(ScanPolicy.linkedAppBundle(forRow: linked.row.path + "/"), target)
        XCTAssertNil(ScanPolicy.linkedAppBundle(forRow: linked.real.path))
        XCTAssertNil(ScanPolicy.linkedAppBundle(forRow: inFolder.row.path))
        XCTAssertNil(ScanPolicy.linkedAppBundle(forRow: root.appendingPathComponent("Gone.app").path))
        XCTAssertEqual(ScanPolicy.physicalAppPath(inFolder.row.path), kernelPath(inFolder.real.path))
    }

    func testLinkedRowMakesEveryLeftoverReportOnly() throws {
        let (row, real) = try makeLinkedRow()
        let prefs = try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let reason = "Google Chrome stays installed at \(kernelPath(real.path))"

        for copies in [[real], []] {
            let leftovers = makeUninstaller(appCopies: copies).findLeftovers(for: row)
            XCTAssertEqual(leftovers.map(\.path), [prefs.path])
            XCTAssertEqual(leftovers.first?.reportOnlyReason, reason)
            XCTAssertEqual(leftovers.first?.isSelectedByDefault, false)
        }
    }

    func testUninstallThroughLinkedRowRefusesAndMovesNothing() async throws {
        let (row, real) = try makeLinkedRow()
        let prefs = try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let ticked = AppLeftover(path: prefs.path, sizeBytes: 1, category: .preferences)

        do {
            _ = try await makeUninstaller(appCopies: [real]).uninstall(app: row, leftovers: [ticked])
            XCTFail("expected appIsLink")
        } catch let error as AppUninstallError {
            XCTAssertEqual(error, .appIsLink(app: "Google Chrome", target: kernelPath(real.path)))
        }
        XCTAssertTrue(ScanPolicy.isSymbolicLink(atPath: row.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: real.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: prefs.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trashDir.path), [])
        XCTAssertTrue(try CleanupTransactionStore(directory: transactionsDir).loadAll().isEmpty)
    }

    func testOpenFileCheckSeesTheRealBundleBehindALinkedFolder() async throws {
        let (row, real) = try makeRowInLinkedFolder(bundleID: nil)
        let helper = kernelPath(real.path) + "/Contents/MacOS/Helper"
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p7\ncHelper\nn\(helper)\n")

        do {
            _ = try await makeUninstaller(openFiles: CountingSnapshotProvider(snapshot: snapshot)).uninstall(app: row, leftovers: [])
            XCTFail("expected appInUse")
        } catch let error as AppUninstallError {
            XCTAssertEqual(error, .appInUse(app: "Google Chrome", holder: "Helper (pid 7)"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: real.path))
    }

    func testBundleBehindALinkedFolderIsStillUninstalled() async throws {
        let (row, real) = try makeRowInLinkedFolder()
        let prefs = try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let uninstaller = makeUninstaller(appCopies: [real])

        let leftovers = uninstaller.findLeftovers(for: row)
        XCTAssertEqual(leftovers.first?.isSelectedByDefault, true)

        let result = try await uninstaller.uninstall(app: row, leftovers: leftovers)
        XCTAssertEqual(result.trashed, [row.path, prefs.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: real.path))
    }

    func testRealRowDoesNotTreatItsOwnLinkAsAnotherCopy() throws {
        let (row, real) = try makeLinkedRow()
        try makeFile(library.appendingPathComponent("Preferences/\(chromeID).plist"))
        let realRow = appRow(row, at: real)

        let leftovers = makeUninstaller(appCopies: [real]).findLeftovers(for: realRow, otherCopyPaths: [row.path])

        XCTAssertEqual(leftovers.first?.isReportOnly, false)
        XCTAssertEqual(leftovers.first?.isSelectedByDefault, true)
    }

    func testGenericBundleIDsOnlyGetExactLeftovers() throws {
        let cases: [(id: String, path: String, expected: Bool)] = [
            ("com", "/Applications/Foo.app", false),
            ("com.foo", "/Applications/Foo.app", false),
            ("com.foo.app", "/Applications/Foo.app", true),
            ("com.apple.dt.Xcode", "/Applications/Xcode.app", false),
            ("com.apple.Notes", "/System/Applications/Notes.app", true),
        ]
        for (id, path, expected) in cases {
            XCTAssertEqual(ScanPolicy.allowsDerivedLeftovers(bundleID: id, appPath: path), expected, id)
        }

        let prefs = library.appendingPathComponent("Preferences")
        try makeFile(prefs.appendingPathComponent("com.foo.plist"))
        try makeFile(prefs.appendingPathComponent("com.foo.helper.plist"))
        try makeFile(library.appendingPathComponent("LaunchAgents/com.foo.agent.plist"))
        try makeDirectory(library.appendingPathComponent("Group Containers/ABCDE12345.com.foo"))

        let leftovers = makeUninstaller().findLeftovers(for: try makeApp(bundleID: "com.foo", name: "Foo"))

        XCTAssertEqual(names(leftovers), ["com.foo.plist"])
    }

    // MARK: - Undo record

    private final class StoreProbe: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [Int?] = []
        private var reasons: [RestoreFailure.Reason] = []
        func note(_ count: Int?) { lock.withLock { counts.append(count) } }
        func note(reasons new: [RestoreFailure.Reason]) { lock.withLock { reasons += new } }
        var seen: [Int?] { lock.withLock { counts } }
        var seenReasons: [RestoreFailure.Reason] { lock.withLock { reasons } }
    }

    func testUndoRecordIsOnDiskBeforeEachMove() async throws {
        let app = try makeApp()
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let directory = transactionsDir
        let probe = StoreProbe()
        let uninstaller = makeUninstaller(beforeMove: { _ in
            probe.note((try? CleanupTransactionStore(directory: directory).loadAll())?.first?.items.count)
        })

        let result = try await uninstaller.uninstall(app: app, leftovers: [
            AppLeftover(path: cache.path, sizeBytes: 1, category: .caches),
        ])

        XCTAssertEqual(probe.seen, [0, 1], "written before the bundle moves, and holding it before the next move")
        XCTAssertNil(result.undoSaveError)
        let saved = try XCTUnwrap(try CleanupTransactionStore(directory: directory).load(id: XCTUnwrap(result.transactionID)))
        XCTAssertEqual(saved.items.map(\.originalPath), [app.path, cache.path])
    }

    func testRestoringTheWholeRecordBringsBackTheAppAndItsLeftovers() async throws {
        let app = try makeApp()
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let result = try await makeUninstaller().uninstall(app: app, leftovers: [
            AppLeftover(path: cache.path, sizeBytes: 1, category: .caches),
        ])
        let store = CleanupTransactionStore(directory: transactionsDir)
        let id = try XCTUnwrap(result.transactionID)
        let record = try XCTUnwrap(try store.load(id: id))

        let outcome = await CleanupEngineFixture.make(store: store).restore(transaction: record)

        XCTAssertEqual(Set(outcome.restored), [app.path, cache.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        let saved = try XCTUnwrap(try store.load(id: id))
        XCTAssertEqual(saved.profileName, record.profileName)
        XCTAssertTrue(saved.items.allSatisfy { $0.restoredAt != nil })
    }

    func testARestoreWaitsUntilTheUninstallIsDone() async throws {
        let app = try makeApp()
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let store = CleanupTransactionStore(directory: transactionsDir)
        let probe = StoreProbe()
        let uninstaller = makeUninstaller(beforeMove: { _ in
            guard let record = (try? store.loadAll())?.first else { return }
            probe.note(reasons: TrashRestorer(store: store).restore(record).failed.map(\.reason))
        }, store: store)

        let result = try await uninstaller.uninstall(app: app, leftovers: [
            AppLeftover(path: cache.path, sizeBytes: 1, category: .caches),
        ])

        XCTAssertEqual(probe.seenReasons, [.stillRunning], "the app, while its cache is about to move")
        let record = try XCTUnwrap(try store.load(id: XCTUnwrap(result.transactionID)))
        let outcome = await CleanupEngineFixture.make(store: store).restore(transaction: record)
        XCTAssertEqual(Set(outcome.restored), [app.path, cache.path])
    }

    /// `brew uninstall` deletes for good an app that comes back after it was found missing.
    func testAnAppIsNotRestoredWhileHomebrewWorks() async throws {
        let app = try makeApp()
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let result = try await makeUninstaller().uninstall(app: app, leftovers: [
            AppLeftover(path: cache.path, sizeBytes: 1, category: .caches),
        ])
        let store = CleanupTransactionStore(directory: transactionsDir)
        let id = try XCTUnwrap(result.transactionID)
        let activity = HomebrewActivity()
        let command = activity.beginCommand(arguments: ["uninstall", "--cask", "foo"]) {}
        let restorer = TrashRestorer(store: store, homebrewIsBusy: { activity.isChanging })

        let busy = restorer.restore(try XCTUnwrap(try store.load(id: id)))
        XCTAssertEqual(busy.failed, [RestoreFailure(path: app.path, reason: .homebrewBusy)])
        XCTAssertEqual(busy.failed.map(\.canRetry), [true])
        XCTAssertEqual(busy.restored, [cache.path], "only the app has to wait")
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.path))

        activity.end(command)
        let quiet = restorer.restore(try XCTUnwrap(try store.load(id: id)))
        XCTAssertEqual(Set(quiet.restored), [app.path, cache.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }

    func testRestoringAnUninstallNeverTakesALaterAppWithTheSameNameFromTheTrash() async throws {
        let app = try makeApp()
        let result = try await makeUninstaller().uninstall(app: app, leftovers: [])
        let store = CleanupTransactionStore(directory: transactionsDir)
        let record = try XCTUnwrap(try store.load(id: XCTUnwrap(result.transactionID)))
        let trashed = try XCTUnwrap(record.items.first?.trashedPath)
        try FileManager.default.removeItem(atPath: trashed)
        try makeDirectory(URL(fileURLWithPath: trashed))

        let outcome = await CleanupEngineFixture.make(store: store).restore(transaction: record)

        XCTAssertEqual(outcome.failed, [RestoreFailure(path: app.path, reason: .notInTrash)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed))
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.path))
    }

    func testUnsavableUndoRecordRefusesBeforeAnythingMoves() async throws {
        let app = try makeApp()
        Self.breakStore(at: transactionsDir)

        do {
            _ = try await makeUninstaller().uninstall(app: app, leftovers: [])
            XCTFail("expected undoRecordUnavailable")
        } catch let error as AppUninstallError {
            XCTAssertEqual(error, .undoRecordUnavailable)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }

    func testHistoryFailureAfterMovesIsReportedOnTheResult() async throws {
        let app = try makeApp()
        let cache = try makeDirectory(library.appendingPathComponent("Caches/\(chromeID)"))
        let directory = transactionsDir

        let result = try await makeUninstaller(beforeMove: { _ in Self.breakStore(at: directory) }).uninstall(
            app: app,
            leftovers: [AppLeftover(path: cache.path, sizeBytes: 1, category: .caches)]
        )

        XCTAssertEqual(result.trashed, [app.path, cache.path])
        XCTAssertNotNil(result.undoSaveError)
    }

    // MARK: - launchctl

    private func makeAgentPlist(label: String?) throws -> URL {
        let url = library.appendingPathComponent("LaunchAgents/agent.plist")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var plist: [String: Any] = ["ProgramArguments": ["/bin/true"]]
        if let label { plist["Label"] = label }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
        return url
    }

    private func unloader(log: CallLog, print: Int32?, bootout: Int32?) -> LaunchctlAgentUnloader {
        LaunchctlAgentUnloader(uid: 501) { arguments in
            await log.append(arguments)
            return arguments.first == "print" ? print : bootout
        }
    }

    func testLaunchctlBootsOutLoadedAgent() async throws {
        let log = CallLog()
        let outcome = await unloader(log: log, print: 0, bootout: 0).unload(plistAt: try makeAgentPlist(label: "com.foo.agent"))

        XCTAssertEqual(outcome, .unloaded)
        let calls = await log.calls
        XCTAssertEqual(calls, [["print", "gui/501/com.foo.agent"], ["bootout", "gui/501/com.foo.agent"]])
    }

    func testLaunchctlSkipsBootoutForUnloadedAgent() async throws {
        let log = CallLog()
        let outcome = await unloader(log: log, print: 113, bootout: 0).unload(plistAt: try makeAgentPlist(label: "com.foo.agent"))

        XCTAssertEqual(outcome, .notLoaded)
        let calls = await log.calls
        XCTAssertEqual(calls.count, 1)
    }

    func testLaunchctlFailuresBlockTrash() async throws {
        let plist = try makeAgentPlist(label: "com.foo.agent")
        let cases: [(print: Int32?, bootout: Int32?)] = [(nil, 0), (5, 0), (0, nil), (0, 5)]
        for (print, bootout) in cases {
            let outcome = await unloader(log: CallLog(), print: print, bootout: bootout).unload(plistAt: plist)
            guard case .failed = outcome else {
                return XCTFail("print \(String(describing: print)) bootout \(String(describing: bootout)) gave \(outcome)")
            }
        }
    }

    func testLaunchctlRefusesPlistWithoutLabel() async throws {
        let log = CallLog()
        let outcome = await unloader(log: log, print: 0, bootout: 0).unload(plistAt: try makeAgentPlist(label: nil))

        guard case .failed = outcome else { return XCTFail("expected failure, got \(outcome)") }
        let calls = await log.calls
        XCTAssertTrue(calls.isEmpty)
    }
}
