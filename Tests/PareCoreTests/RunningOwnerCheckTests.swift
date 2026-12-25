import XCTest
@testable import PareCore

/// A browser or Xcode can start while the open files are listed, or run without showing in the app list.
final class RunningOwnerCheckTests: XCTestCase {

    private static let chromeCache = "Library/Caches/Google/Chrome/Default/Cache"

    private var root: URL!
    private var home: URL { root.appending(path: "home") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/RunningOwner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Trash"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAnAppThatStartsDuringTheListingKeepsItsFolder() async throws {
        let cases: [(folder: String, category: ScanCategory, bundleIdentifier: String, reason: String)] = [
            (Self.chromeCache, .browserCaches, "com.google.Chrome", "quit Chrome first"),
            ("Library/Developer/Xcode/DerivedData/Shop-abcdefghijklmnopqrstuvwxyzab", .developerBuildArtifacts,
             "com.apple.dt.Xcode", "quit Xcode first"),
        ]
        for testCase in cases {
            let folder = try makeFolder(testCase.folder)
            let apps = StartableApps()
            let openFiles = HookedSnapshotProvider { apps.start(testCase.bundleIdentifier) }

            let result = try await clean(folder, testCase.category, openFiles: openFiles, apps: apps)

            assertInUse(result, folder, testCase.reason)
        }
    }

    /// Automation and headless browsers are not in the app list, and keep few files of the cache itself open.
    func testAnOpenProfileKeepsTheCacheOfABrowserTheAppListDoesNotShow() async throws {
        let cases: [(cache: String, profile: String, openFile: String, isKept: Bool)] = [
            (Self.chromeCache, "Google/Chrome/Default", "Google/Chrome/Default/History", true),
            (Self.chromeCache, "Google/Chrome/Profile 1", "Google/Chrome/Profile 1/Local Storage/LOCK", true),
            ("Library/Caches/Arc", "Arc/User Data/Default", "Arc/User Data/Default/History", true),
            ("Library/Caches/Firefox/Profiles/a/cache2", "Firefox/Profiles/a", "Firefox/Profiles/a/places.sqlite", true),
            // Helpers that may outlive the browser.
            (Self.chromeCache, "Google/Chrome/Default", "Google/Chrome/Crashpad/settings.dat", false),
            (Self.chromeCache, "Google/Chrome/Default", "Google/Chrome/NativeMessagingHosts/helper", false),
        ]
        for testCase in cases {
            try? FileManager.default.removeItem(at: home)
            let cache = try makeFolder(testCase.cache)
            try makeFolder("Library/Application Support/" + testCase.profile)
            let open = home.appending(path: "Library/Application Support/" + testCase.openFile).path
            let snapshot = OpenFileSnapshot(lsofFieldOutput: "p9\ncheadless\nn\(open)\n")

            let result = try await clean(cache, .browserCaches, openFiles: CountingSnapshotProvider(snapshot: snapshot))

            if testCase.isKept {
                assertInUse(result, cache, "headless (pid 9), which has a")
            } else {
                XCTAssertEqual(result.succeeded.map(\.originalPath), [cache.path], "\(testCase.openFile): \(result.skipped)")
            }
        }
    }

    /// Safari's sync agents keep its history open all the time.
    func testSafarisOwnAgentsDoNotKeepItsCache() async throws {
        let cache = try makeFolder("Library/Caches/com.apple.Safari")
        let history = home.appending(path: "Library/Safari/History.db").path
        let snapshot = OpenFileSnapshot(lsofFieldOutput: "p9\nccom.apple.Safari.History\nn\(history)\n")

        let result = try await clean(cache, .browserCaches, openFiles: CountingSnapshotProvider(snapshot: snapshot))

        XCTAssertEqual(result.succeeded.map(\.originalPath), [cache.path], "\(result.skipped)")
    }

    func testCachesReportedAsPlainAppCachesAreKeptWhileTheirBrowserRuns() async throws {
        let cases: [(folder: String, bundleIdentifier: String)] = [
            ("Arc", "company.thebrowser.Browser"), ("company.thebrowser.Browser", "company.thebrowser.Browser"),
            ("Vivaldi", "com.vivaldi.Vivaldi"), ("Chromium", "org.chromium.Chromium"),
            ("com.operasoftware.OperaGX", "com.operasoftware.OperaGX"),
        ]
        for testCase in cases {
            let folder = try makeFolder("Library/Caches/" + testCase.folder)
            let apps = StartableApps()
            apps.start(testCase.bundleIdentifier)

            assertInUse(try await clean(folder, .userCaches, apps: apps), folder, "first")
            XCTAssertFalse(ScanPolicy.isBrowserDiskCache(folder, home: home), "only the running check knows it")
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func makeFolder(_ relative: String) throws -> URL {
        let folder = URL(fileURLWithPath: home.appending(path: relative).path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 2048).write(to: folder.appending(path: "f"))
        return folder
    }

    /// Runs a year from now, so every fixture is past the age gates.
    private func clean(
        _ folder: URL, _ category: ScanCategory,
        openFiles: any OpenFileSnapshotProviding = CountingSnapshotProvider(snapshot: .nothingOpen),
        apps: StartableApps = StartableApps()
    ) async throws -> CleanupResult {
        let trash = root.appending(path: "Trash")
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            now: { Date().addingTimeInterval(400 * 24 * 60 * 60) },
            trashItem: { url in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            openFiles: openFiles,
            runningApps: apps,
            homeDirectory: home
        )
        let finding = ScanFinding(category: category, riskLevel: .review, reason: "test", path: folder.path,
                                  sizeBytes: 2048, lastUsed: nil, confidence: 1)
        return try await engine.clean(findings: [finding], profileName: "test")
    }

    private func assertInUse(
        _ result: CleanupResult, _ folder: URL, _ reason: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        guard result.succeeded.isEmpty, case .some(.inUse(_, let holder)) = result.skipped.first?.error else {
            return XCTFail("expected .inUse, got \(result.skipped)", file: file, line: line)
        }
        XCTAssertTrue(holder.contains(reason), holder, file: file, line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), file: file, line: line)
    }
}

/// An app list that changes when a test starts an app.
private final class StartableApps: RunningAppsProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var running: [RunningApp] = []

    func start(_ bundleIdentifier: String) {
        lock.withLock { running.append(RunningApp(bundleIdentifier: bundleIdentifier, name: bundleIdentifier)) }
    }

    func runningApps() -> [RunningApp] { lock.withLock { running } }
}
