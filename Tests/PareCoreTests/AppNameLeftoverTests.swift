import XCTest
@testable import PareCore

/// Leftovers matched by name, updater caches and `/Library` entries: weaker evidence, so each "never" has a test.
final class AppNameLeftoverTests: XCTestCase {

    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var library: URL { home.appendingPathComponent("Library") }
    private var systemLibrary: URL { root.appendingPathComponent("system-library") }
    private let appID = "com.example.sketchpad"

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appendingPathComponent("AppNameLeftovers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("trash"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Offered, never ticked

    func testEachBundleNameAndUpdaterCacheIsListedUntickedWithAReason() throws {
        let app = try makeApp(bundleName: "Sketch Pad", displayName: "Sketch Pad Pro", fileName: "SketchPad")
        let expected = try [
            "Application Support/Sketch Pad", "Caches/Sketch Pad Pro", "Logs/SketchPad",
            "Caches/sketch-pad-updater", "Caches/\(appID).ShipIt",
        ].map { try makeFolder($0) }

        let leftovers = uninstaller().findLeftovers(for: app)

        XCTAssertEqual(Set(leftovers.map(\.path)), Set(expected.map(\.path)))
        XCTAssertTrue(leftovers.allSatisfy { !$0.isSelectedByDefault && !$0.isReportOnly && $0.matchReason != nil })
    }

    func testOtherSpellingsAndFilesAreNotOffered() throws {
        try makeFolder("Application Support/sketch pad")
        try makeFolder("Caches/Sketch Pad 2")
        try makeFolder("Logs")
        try Data("x".utf8).write(to: library.appendingPathComponent("Logs/Sketch Pad"))

        XCTAssertTrue(uninstaller().findLeftovers(for: try makeApp()).isEmpty)
    }

    func testSystemLibraryEntriesAreReportOnlyAndNeverMoved() async throws {
        let app = try makeApp()
        let folder = systemLibrary.appendingPathComponent("Application Support/\(appID)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: systemLibrary.appendingPathComponent("Caches/\(appID).other"), withIntermediateDirectories: true
        )

        let leftovers = uninstaller().findLeftovers(for: app)
        XCTAssertEqual(leftovers.map(\.path), [folder.path])
        XCTAssertEqual(leftovers.first?.reportOnlyReason, AppUninstaller.adminReason)

        // Even without the report-only mark, the path itself is refused.
        let result = try await uninstaller().uninstall(
            app: app, leftovers: [AppLeftover(path: folder.path, sizeBytes: 1, category: .support)]
        )
        XCTAssertEqual(result.trashed, [app.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: - Never offered

    func testNameClaimedByAnotherAppIsNotOffered() throws {
        let app = try makeApp()
        try makeFolder("Application Support/Sketch Pad")
        let claims: [(String, AppIdentity)] = [
            ("same name", identity(id: "org.other.tool", names: ["Sketch Pad"])),
            ("same name, other spelling", identity(id: "org.other.tool", names: ["sketchpad"])),
            ("vendor folder", identity(id: "com.sketchpad.viewer", names: ["Viewer"])),
            ("product part", identity(id: "org.other.sketch-pad", names: ["Viewer"])),
            ("name starting with the same words", identity(id: "org.other.SketchPadBeta", names: ["Sketch Pad Beta"])),
        ]
        for (label, other) in claims {
            XCTAssertTrue(uninstaller(others: [other]).findLeftovers(for: app).isEmpty, label)
        }
        XCTAssertTrue(uninstaller().findLeftovers(for: app, otherBundleIDs: ["com.sketchpad.viewer"]).isEmpty)
        XCTAssertEqual(uninstaller(others: [identity(id: "org.other.tool", names: ["Viewer"])]).findLeftovers(for: app).count, 1)
    }

    func testNothingIsMatchedByNameWhenAppsCannotBeListed() throws {
        try makeFolder("Application Support/Sketch Pad")
        XCTAssertTrue(uninstaller(others: nil).findLeftovers(for: try makeApp()).isEmpty)
    }

    func testGenericSuiteAndSystemNamesAreNotUsable() {
        let cases: [(name: String, id: String, usable: Bool)] = [
            ("Sketch Pad", appID, true),
            ("Code", "com.example.code", false),
            ("Helper", appID, false),
            ("CrashReporter", appID, false),
            ("Google", appID, false),
            ("Adobe Painter", appID, false),
            ("Painter", "com.adobe.painter", false),
            ("Ab", appID, false),
            ("..", appID, false),
            ("../Documents", appID, false),
            (".hidden", appID, false),
        ]
        for entry in cases {
            XCTAssertEqual(ScanPolicy.isUsableLeftoverName(entry.name, bundleID: entry.id), entry.usable, entry.name)
        }
    }

    func testLongerInstalledIDClaimsTheUpdaterCache() throws {
        try makeFolder("Caches/\(appID).ShipIt")
        let leftovers = uninstaller().findLeftovers(for: try makeApp(), otherBundleIDs: ["\(appID).ShipIt"])
        XCTAssertTrue(leftovers.isEmpty)
    }

    // MARK: - Existing checks, at listing time

    func testLinkIsNotOfferedAndExcludedCopiedOrVMFoldersAreReportOnly() throws {
        let app = try makeApp()
        let folder = try makeFolder("Application Support/Sketch Pad")
        let target = try makeFolder("elsewhere")
        try FileManager.default.createDirectory(at: library.appendingPathComponent("Logs"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: library.appendingPathComponent("Logs/Sketch Pad"), withDestinationURL: target
        )
        let copy = root.appendingPathComponent("Other/Sketch Pad.app")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)

        let excluded = ExclusionList(entries: [ExclusionEntry(path: folder.path, matchType: .prefix)])
        XCTAssertEqual(
            uninstaller(exclusions: excluded).findLeftovers(for: app).map(\.reportOnlyReason), [AppUninstaller.excludedReason]
        )
        XCTAssertEqual(uninstaller(copies: [copy]).findLeftovers(for: app).map(\.isReportOnly), [true])

        try FileManager.default.createDirectory(at: folder.appendingPathComponent("vm/Win.pvm"), withIntermediateDirectories: true)
        XCTAssertEqual(uninstaller().findLeftovers(for: app).map(\.reportOnlyReason), [AppUninstaller.vmDataReason])
    }

    // MARK: - Checked again at uninstall time

    func testUninstallTakesATickedNameFolderOnlyWhileTheProofHolds() async throws {
        let claimed = identity(id: "org.other.tool", names: ["Sketch Pad"])
        let cases: [(label: String, others: [AppIdentity]?, trashed: Bool)] = [
            ("claimed since listing", [claimed], false), ("apps unreadable", nil, false), ("still unclaimed", [], true),
        ]
        for entry in cases {
            let app = try makeApp()
            let folder = try makeFolder("Application Support/Sketch Pad")
            let result = try await uninstaller(others: entry.others).uninstall(
                app: app, leftovers: [AppLeftover(path: folder.path, sizeBytes: 1, category: .support)]
            )
            XCTAssertEqual(result.trashed.contains(folder.path), entry.trashed, entry.label)
            XCTAssertEqual(FileManager.default.fileExists(atPath: folder.path), !entry.trashed, entry.label)
        }
    }

    func testUninstallRefusesAFolderThatIsNotThisAppsNameAndOneInUse() async throws {
        let app = try makeApp()
        let stranger = try makeFolder("Application Support/Viewer")
        let open = try makeFolder("Application Support/Sketch Pad")
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p42\nctool\nn\(open.path)/data.bin\n")

        let result = try await uninstaller(openFiles: snapshot).uninstall(app: app, leftovers: [
            AppLeftover(path: stranger.path, sizeBytes: 1, category: .support),
            AppLeftover(path: open.path, sizeBytes: 1, category: .support),
        ])

        XCTAssertEqual(result.trashed, [app.path])
        XCTAssertEqual(result.skipped.map(\.reason), [AppUninstaller.nameUnprovenReason, "In use by tool (pid 42)"])
    }

    func testAppListIsUnknownWithoutSpotlight() {
        let empty = SystemAppIdentities(home: home, systemRoots: [], indexedAppPaths: { [] })
        let failed = SystemAppIdentities(home: home, systemRoots: [], indexedAppPaths: { nil })
        XCTAssertNil(empty.installedApps())
        XCTAssertNil(failed.installedApps())
    }

    func testAppListIsUnknownWhenSpotlightMissesAnInstalledApp() throws {
        let app = try makeApp()
        let roots = [root.appendingPathComponent("Applications")]
        let partial = SystemAppIdentities(home: home, systemRoots: roots, indexedAppPaths: { ["/elsewhere/Other.app"] })
        let complete = SystemAppIdentities(home: home, systemRoots: roots, indexedAppPaths: { [app.path] })
        XCTAssertNil(partial.installedApps())
        let hidden = root.appendingPathComponent("Applications/.Helper.app")
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        XCTAssertEqual(complete.installedApps()?.contains { $0.path == app.path }, true, "Spotlight never lists hidden apps")
        try FileManager.default.removeItem(at: hidden)
        XCTAssertEqual(complete.installedApps()?.map(\.path), [app.path])
    }

    // MARK: - Fixtures

    private struct StubApps: AppIdentityListing {
        let apps: [AppIdentity]?
        func installedApps() -> [AppIdentity]? { apps }
    }

    private struct StubCopies: AppCopyLocating {
        let urls: [URL]
        func appURLs(forBundleID bundleID: String) -> [URL] { urls }
    }

    private struct IdleUnloader: LaunchAgentUnloading {
        func unload(plistAt url: URL) async -> LaunchAgentUnloadOutcome { .notLoaded }
    }

    private func identity(id: String, names: [String]) -> AppIdentity {
        AppIdentity(path: "/Applications/\(names[0]).app", bundleID: id, names: names)
    }

    @discardableResult
    private func makeFolder(_ relative: String) throws -> URL {
        let url = library.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url.appendingPathComponent("data.bin"))
        return url
    }

    private func makeApp(
        bundleName: String = "Sketch Pad", displayName: String = "Sketch Pad", fileName: String = "Sketch Pad"
    ) throws -> InstalledApp {
        let url = root.appendingPathComponent("Applications/\(fileName).app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": appID, "CFBundleName": bundleName, "CFBundleDisplayName": displayName]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return InstalledApp(
            name: displayName, bundleID: appID, version: "1.0", buildVersion: "1", path: url.path, sizeBytes: 10,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
    }

    private func uninstaller(
        others: [AppIdentity]? = [], copies: [URL] = [], exclusions: ExclusionList = .empty,
        openFiles: OpenFileSnapshot = .nothingOpen
    ) -> AppUninstaller {
        let trash = root.appendingPathComponent("trash")
        return AppUninstaller(
            home: home, systemLibrary: systemLibrary, launchAgents: IdleUnloader(),
            runningApps: FixedRunningAppsList(apps: []), openFiles: CountingSnapshotProvider(snapshot: openFiles),
            appCopies: StubCopies(urls: copies), installedApps: StubApps(apps: others), exclusions: { exclusions },
            trashItem: { url in
                let destination = trash.appendingPathComponent(UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            transactionStore: CleanupTransactionStore(directory: root.appendingPathComponent("transactions"))
        )
    }
}
