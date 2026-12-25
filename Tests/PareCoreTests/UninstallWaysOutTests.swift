import XCTest
@testable import PareCore

/// Apps Pare can't move, apps already gone, suite folders, helper tools, quitting and Homebrew's record.
final class UninstallWaysOutTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var systemLibrary: URL { root.appendingPathComponent("system-library") }
    private var trash: URL { root.appendingPathComponent("trash") }
    private let bundleID = "com.example.paint"

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("WaysOut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? setWritable(true, home.appendingPathComponent("Applications/Paint.app"))
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    private struct StubRunningApps: RunningAppsProviding {
        let apps: [RunningApp]
        func runningApps() -> [RunningApp] { apps }
    }

    private struct StubCopies: AppCopyLocating {
        let urls: [URL]
        func appURLs(forBundleID bundleID: String) -> [URL] { urls }
    }

    private struct StubIdentities: AppIdentityListing {
        let apps: [AppIdentity]?
        func installedApps() -> [AppIdentity]? { apps }
    }

    private struct StubProcesses: ProcessSnapshotProviding {
        let records: @Sendable () -> [ProcessRecord]
        func listProcesses() throws -> [ProcessRecord] { records() }
        func arguments(of pid: Int32) -> [String]? { nil }
    }

    private func makeUninstaller(
        running: [RunningApp] = [], copies: [URL] = [], installed: [AppIdentity]? = []
    ) -> AppUninstaller {
        let trash = self.trash
        return AppUninstaller(
            home: home, systemLibrary: systemLibrary, runningApps: StubRunningApps(apps: running),
            openFiles: CountingSnapshotProvider(snapshot: .nothingOpen), appCopies: StubCopies(urls: copies),
            installedApps: StubIdentities(apps: installed), exclusions: { .empty },
            trashItem: { try FakeTrash.move($0, into: trash) },
            transactionStore: CleanupTransactionStore(directory: root.appendingPathComponent("transactions"))
        )
    }

    private func makeApp(_ relative: String = "Paint.app") throws -> InstalledApp {
        let url = home.appendingPathComponent("Applications/\(relative)")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        return InstalledApp(
            name: "Paint", bundleID: bundleID, version: "1", buildVersion: "1", path: url.path, sizeBytes: 1,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, bundleNames: ["Paint"]
        )
    }

    private func makeFile(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func setWritable(_ writable: Bool, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: url.path)
    }

    private func assertRefused(
        _ expected: AppUninstallError, _ work: () async throws -> AppUninstallResult, line: UInt = #line
    ) async {
        do {
            _ = try await work()
            XCTFail("Expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? AppUninstallError, expected, line: line)
        }
    }

    // MARK: - Administrator and gone

    func testAnAppTheUserMayNotMoveIsRefusedBeforeAnythingMoves() async throws {
        let app = try makeApp()
        let cache = home.appendingPathComponent("Library/Caches/\(bundleID)/a")
        try makeFile(cache)
        try setWritable(false, URL(fileURLWithPath: app.path))
        let uninstaller = makeUninstaller()

        XCTAssertEqual(uninstaller.bundleState(of: app), .needsAdministrator)
        let leftovers = uninstaller.findLeftovers(for: app)
        await assertRefused(.needsAdministrator) { try await uninstaller.uninstall(app: app, leftovers: leftovers) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }

    func testLeftoversGoOnceTheUserRemovedTheApp() async throws {
        let app = try makeApp()
        let cache = home.appendingPathComponent("Library/Caches/\(bundleID)")
        let named = home.appendingPathComponent("Library/Application Support/Paint")
        try makeFile(cache.appendingPathComponent("a"))
        try makeFile(named.appendingPathComponent("a"))
        let uninstaller = makeUninstaller()
        await assertRefused(.appStillThere("Paint")) { try await uninstaller.cleanLeftovers(ofRemoved: app, leftovers: []) }

        try FileManager.default.removeItem(atPath: app.path)
        XCTAssertEqual(uninstaller.bundleState(of: app), .gone)
        let leftovers = uninstaller.findLeftovers(for: app)
        await assertRefused(.appMissing("Paint")) { try await uninstaller.uninstall(app: app, leftovers: leftovers) }
        let result = try await uninstaller.cleanLeftovers(ofRemoved: app, leftovers: leftovers)

        XCTAssertTrue(result.bundleWasGone)
        XCTAssertEqual(Set(result.trashed), [cache.path, named.path])
        XCTAssertNotNil(result.transactionID)
    }

    func testAnAppMovedElsewhereOrStillRunningKeepsItsData() async throws {
        let app = try makeApp()
        let cache = home.appendingPathComponent("Library/Caches/\(bundleID)")
        try makeFile(cache.appendingPathComponent("a"))
        let leftovers = makeUninstaller().findLeftovers(for: app)
        try FileManager.default.removeItem(atPath: app.path)

        let moved = AppIdentity(path: root.appendingPathComponent("Desktop/Paint.app").path, bundleID: bundleID, names: ["Paint"])
        let result = try await makeUninstaller(installed: [moved]).cleanLeftovers(ofRemoved: app, leftovers: leftovers)
        XCTAssertEqual(result.trashed, [])
        XCTAssertNil(result.transactionID)

        let running = makeUninstaller(running: [RunningApp(bundleIdentifier: bundleID, name: "Paint")])
        await assertRefused(.appRunning("Paint")) { try await running.cleanLeftovers(ofRemoved: app, leftovers: leftovers) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }

    /// Spotlight is off or still indexing, so a moved app would look like a removed one.
    func testAnUnreadableAppListMovesNothing() async throws {
        let app = try makeApp()
        let cache = home.appendingPathComponent("Library/Caches/\(bundleID)")
        try makeFile(cache.appendingPathComponent("a"))
        let leftovers = makeUninstaller().findLeftovers(for: app)
        XCTAssertEqual(leftovers.map(\.path), [cache.path])
        try FileManager.default.removeItem(atPath: app.path)

        let blind = makeUninstaller(installed: nil)
        await assertRefused(.appListUnavailable("Paint")) { try await blind.cleanLeftovers(ofRemoved: app, leftovers: leftovers) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
    }

    func testAnAppBehindAMissingFolderIsNotCalledGone() throws {
        let link = home.appendingPathComponent("Applications/Games")
        _ = try makeApp()
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("unplugged"))
        let app = InstalledApp(
            name: "Far", bundleID: bundleID, version: "1", buildVersion: "1", path: link.path + "/Far.app", sizeBytes: 1,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
        XCTAssertNotEqual(makeUninstaller().bundleState(of: app), .gone)
    }

    // MARK: - Suite folders and helper tools

    func testASuiteFolderKeepsItsOtherAppsAndIsNamedOnlyWhenEmpty() async throws {
        let paint = try makeApp("Suite/Paint.app")
        let other = try makeApp("Suite/Other.app")

        let first = try await makeUninstaller().uninstall(app: paint, leftovers: [])
        XCTAssertEqual(first.trashed, [paint.path])
        XCTAssertNil(first.emptiedFolder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))

        let suite = home.appendingPathComponent("Applications/Suite")
        try makeFile(suite.appendingPathComponent(".DS_Store"))
        let last = try await makeUninstaller().uninstall(app: other, leftovers: [])
        XCTAssertEqual(last.emptiedFolder, suite.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: suite.path))
    }

    func testPrivilegedHelpersAreShownButNeverMoved() async throws {
        let app = try makeApp()
        let tools = systemLibrary.appendingPathComponent("PrivilegedHelperTools")
        for name in ["\(bundleID).helper", "com.example.painter", "org.declared.tool"] { try makeFile(tools.appendingPathComponent(name)) }
        try PropertyListSerialization.data(
            fromPropertyList: ["SMPrivilegedExecutables": ["org.declared.tool": "x"]], format: .xml, options: 0
        ).write(to: URL(fileURLWithPath: app.path + "/Contents/Info.plist"))

        let helpers = makeUninstaller().findLeftovers(for: app).filter { $0.category == .privilegedHelpers }
        XCTAssertEqual(helpers.map { ($0.path as NSString).lastPathComponent }, ["\(bundleID).helper", "org.declared.tool"])
        XCTAssertTrue(helpers.allSatisfy(\.isReportOnly))

        let result = try await makeUninstaller().uninstall(app: app, leftovers: helpers)
        XCTAssertEqual(result.trashed, [app.path])
    }

    // MARK: - Quit and continue

    private func record(_ pid: Int32, _ path: String, parent: Int32 = 1) -> ProcessRecord {
        ProcessRecord(
            id: ProcessID(pid: pid, startMicros: 1), parentPID: parent, kernelName: "p\(pid)", executablePath: path,
            footprintBytes: 0, residentBytes: 0, cpuTimeNanos: 0
        )
    }

    private func makeQuitter(_ records: [ProcessRecord], kernelPath: String? = nil, signaller: FakeSignaller) -> BundleProcessQuitter {
        let live = records.map {
            LiveProcessInfo(id: $0.id, parentPID: $0.parentPID, uid: 501, ruid: 501, isZombie: false, executablePath: kernelPath ?? $0.executablePath)
        }
        let inspector = FakeInspector(Dictionary(uniqueKeysWithValues: live.map { ($0.id.pid, $0) }))
        return BundleProcessQuitter(
            processes: StubProcesses(records: { records }),
            quitter: ProcessQuitter(inspector: inspector, signaller: signaller, userID: 501, sleep: { _ in }),
            makeContext: { ProcessQuitContext(pareProcessID: 500, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil }) }
        )
    }

    func testOnlyTheAppItselfIsAskedFirstAndNeverByForce() async {
        let app = "/Applications/Paint.app"
        let signaller = FakeSignaller()
        let quitter = makeQuitter([
            record(10, app + "/Contents/MacOS/Paint"),
            record(11, app + "/Contents/XPCServices/Save.xpc/Contents/MacOS/Save"),
            record(12, "/Applications/Paint.app-old/Contents/MacOS/Paint"),
            record(13, "/Applications/Other.app/Contents/MacOS/Other"),
        ], signaller: signaller)

        let result = await quitter.quit(appAt: app)

        XCTAssertEqual(result, .stillRunning(["p10"]))
        XCTAssertEqual(signaller.calls, [.init(pid: 10, force: false)])
    }

    /// Terminal → login (root, not listed) → zsh → a tool that lives in the bundle.
    func testAJobSomethingElseStartedStopsTheFlow() async {
        let app = "/Applications/Paint.app"
        let main = app + "/Contents/MacOS/Paint"
        let tool = app + "/Contents/Developer/Tool.framework/tool"
        let shell = record(300, "/bin/zsh", parent: 299)
        let cases: [(records: [ProcessRecord], named: [String])] = [
            ([record(10, main), shell, record(11, tool, parent: 300)], ["p11"]),
            // Its child belongs to the job as well.
            ([record(10, main), shell, record(11, tool, parent: 300), record(12, tool, parent: 11)], ["p11", "p12"]),
            // The app's own program, started from the shell.
            ([shell, record(10, main, parent: 300)], ["p10"]),
            // The direct parent can't be read, as with sudo.
            ([record(10, main), record(11, tool, parent: 77)], ["p11"]),
        ]
        for (records, named) in cases {
            let signaller = FakeSignaller()
            let result = await makeQuitter(records, signaller: signaller).quit(appAt: app)
            XCTAssertEqual(result, .usedByOthers(named))
            XCTAssertTrue(signaller.calls.isEmpty, "\(named)")
        }
    }

    func testPareOffersToQuitOnlyWhatBelongsToTheApp() {
        let app = "/Applications/Paint.app"
        let tool = app + "/Contents/Developer/Tool.framework/tool"
        let shell = record(300, "/bin/zsh", parent: 1)
        func canQuit(_ records: [ProcessRecord]) -> Bool { makeQuitter(records, signaller: FakeSignaller()).canQuit(appAt: app) }

        XCTAssertFalse(canQuit([shell, record(11, tool, parent: 300)]))
        XCTAssertTrue(canQuit([record(11, tool)]), "a background extension")
        XCTAssertTrue(canQuit([record(10, app + "/Contents/MacOS/Paint"), shell, record(11, tool, parent: 300)]))
    }

    /// The app's tools run through a shell it started; they still end at the app.
    func testDescendantsBelongToTheAppAndWaitForIt() async {
        let app = "/Applications/Paint.app"
        let signaller = FakeSignaller()
        let result = await makeQuitter([
            record(10, app + "/Contents/MacOS/Paint"),
            record(20, "/bin/sh", parent: 10),
            record(21, app + "/Contents/MacOS/convert", parent: 20),
        ], signaller: signaller).quit(appAt: app)

        XCTAssertEqual(result, .stillRunning(["p10"]))
        XCTAssertEqual(signaller.calls, [.init(pid: 10, force: false)])
    }

    /// The snapshot can be older than the signal, so the parents are read again right before it.
    func testTheParentsAreCheckedAgainRightBeforeTheSignal() async {
        let tool = record(11, "/Applications/Paint.app/Contents/MacOS/convert", parent: 300)
        let live = [record(300, "/bin/zsh"), tool].map {
            LiveProcessInfo(id: $0.id, parentPID: $0.parentPID, uid: 501, ruid: 501, isZombie: false, executablePath: $0.executablePath)
        }
        let signaller = FakeSignaller()
        let quitter = ProcessQuitter(
            inspector: FakeInspector(Dictionary(uniqueKeysWithValues: live.map { ($0.id.pid, $0) })),
            signaller: signaller, userID: 501, sleep: { _ in }
        )
        let context = ProcessQuitContext(pareProcessID: 500, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil })
        let outcomes = await quitter.quit([tool.id], context: context, inside: "/Applications/Paint.app")

        XCTAssertEqual(outcomes, [tool.id: .changed])
        XCTAssertTrue(signaller.calls.isEmpty)
    }

    func testAProcessNoLongerInsideTheBundleIsNotSignalled() async {
        let signaller = FakeSignaller()
        let quitter = makeQuitter(
            [record(10, "/Applications/Paint.app/Contents/MacOS/Paint")],
            kernelPath: "/Applications/Other.app/Contents/MacOS/Other", signaller: signaller
        )
        _ = await quitter.quit(appAt: "/Applications/Paint.app")
        XCTAssertTrue(signaller.calls.isEmpty)
    }

    // MARK: - Homebrew's record

    private func cask(
        orphaned: Bool = true, launchItems: Bool = false, closes: [String] = [], signals: Bool = false,
        leftovers: Set<String> = [], loginItem: Bool = false, path: String
    ) -> BrewCask {
        BrewCask(
            token: "paint", version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            isOrphaned: orphaned, installedAppPaths: [path], removesLaunchItems: launchItems,
            removesLoginItems: loginItem, closedAppIDs: closes, sendsSignals: signals, upgradeLeftovers: leftovers
        )
    }

    func testOnlyARecordWithNothingElseCanBeRemoved() async throws {
        let app = try makeApp()
        func state(_ cask: BrewCask) async throws -> CaskRecordState {
            try await CaskRecordCleaner(readCasks: { [cask] }).state(forRemovedApp: app.path)
        }
        let present = try await state(cask(path: app.path))
        XCTAssertEqual(present, .listed(token: "paint"), "A restored app must never be handed to Homebrew")

        try FileManager.default.removeItem(atPath: app.path)
        let gone = try await state(cask(path: app.path))
        let agents = try await state(cask(launchItems: true, path: app.path))
        let unproven = try await state(cask(orphaned: false, path: app.path))
        let unrelated = try await state(cask(path: "/Applications/Other.app"))
        XCTAssertEqual(gone, .removable(token: "paint"))
        XCTAssertEqual(agents, .listed(token: "paint"))
        let signals = try await state(cask(closes: ["com.example.paint"], signals: true, path: app.path))
        let unfinished = try await state(cask(leftovers: ["1.upgrading"], path: app.path))
        let quits = try await state(cask(closes: ["com.example.paint"], path: app.path))
        XCTAssertEqual(signals, .listed(token: "paint"))
        XCTAssertEqual(unfinished, .listed(token: "paint"), "Caskroom may hold the last copy")
        XCTAssertEqual(quits, .removable(token: "paint"), "nothing else goes while the app is not running")
        let loginItem = try await state(cask(loginItem: true, path: app.path))
        XCTAssertEqual(loginItem, .removable(token: "paint", removesLoginItem: true))
        XCTAssertEqual(unproven, .listed(token: "paint"))
        XCTAssertEqual(unrelated, .none)
    }

    private struct FixedRunningApps: RunningAppsProviding {
        let apps: [RunningApp]
        func runningApps() -> [RunningApp] { apps }
    }

    /// `brew uninstall` quits by bundle ID, so it reaches a copy of the app in any folder.
    func testARunningCopyStopsTheCleanUp() async throws {
        let app = try makeApp()
        try FileManager.default.removeItem(atPath: app.path)
        let open = FixedRunningApps(apps: [RunningApp(bundleIdentifier: "com.example.Paint", name: "Paint")])
        let cases: [([String], CaskRecordError?)] = [
            (["COM.example.paint"], .appRunning("Paint")), (["com.example.*"], .appRunning("Paint")), (["com.example.pain"], nil), ([], nil),
        ]
        for (closes, refusal) in cases {
            let row = cask(closes: closes, path: app.path)
            // No brew path: getting as far as the command throws `BrewError` instead.
            let cleaner = CaskRecordCleaner(runner: BrewRunner(brewPath: nil), runningApps: open, readCasks: { [row] })
            do {
                try await cleaner.removeRecord(token: "paint", forRemovedApp: app.path)
                XCTFail("Expected an error")
            } catch {
                XCTAssertEqual(error as? CaskRecordError, refusal, "\(closes)")
            }
        }
        XCTAssertEqual(CaskRecordError.appRunning("Paint").localizedDescription, "Quit Paint first.")
    }

    /// Registered before the first read, so neither a Restore nor another brew command can slip in.
    func testTheCleanUpCountsAsHomebrewWorkFromItsFirstReadOn() async throws {
        let app = try makeApp()
        try FileManager.default.removeItem(atPath: app.path)
        let row = cask(path: app.path)
        let activity = HomebrewActivity()
        let brew = ScriptedBrew { _ in
            XCTAssertTrue(activity.isChanging)
            return ScriptedBrew.ok("")
        }
        let cleaner = CaskRecordCleaner(
            runner: brew.runner, runningApps: FixedRunningApps(apps: []), activity: activity,
            readCasks: {
                XCTAssertTrue(activity.isChanging)
                return brew.commands.isEmpty ? [row] : []
            }
        )

        try await cleaner.removeRecord(token: "paint", forRemovedApp: app.path)

        XCTAssertEqual(brew.commands, [["uninstall", "--cask", "paint"]])
        XCTAssertFalse(activity.isChanging)
    }

    func testARestoredAppStopsTheCleanUp() async throws {
        let app = try makeApp()
        let row = cask(path: app.path)
        // No brew path: reaching the command would throw `BrewError` instead.
        let cleaner = CaskRecordCleaner(runner: BrewRunner(brewPath: nil), readCasks: { [row] })
        do {
            try await cleaner.removeRecord(token: "paint", forRemovedApp: app.path)
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error as? CaskRecordError, .changed)
        }
    }
}
