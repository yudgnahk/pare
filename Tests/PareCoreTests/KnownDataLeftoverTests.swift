import XCTest
@testable import PareCore

/// Data folders from the known-app table are shown so nobody thinks they are gone, and can never be ticked.
final class KnownDataLeftoverTests: XCTestCase {

    private var root: URL!
    private var library: URL { root.appendingPathComponent("home/Library") }

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appendingPathComponent("KnownData-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testKnownFoldersAreListedAndNeverTickable() throws {
        let chrome = try makeFolder("Application Support/Google/Chrome")
        let studio = try makeFolder("Application Support/Google/AndroidStudio2026.1")
        for (app, folder) in [(makeApp("Google Chrome", "com.google.Chrome"), chrome),
                              (makeApp("Android Studio", "com.google.android.studio"), studio)] {
            let leftovers = uninstaller().findLeftovers(for: app)
            XCTAssertEqual(leftovers.map(\.path), [folder.path])
            XCTAssertEqual(leftovers.map(\.isReportOnly), [true])

            let empty = UninstallBatch(apps: [app])
            let batch = empty.receiving(leftovers, forApp: app.id, batchID: empty.id)
            for candidate in [batch, batch.applyingToAll(.removeFoundData),
                              batch.settingLeftover(folder.path, ticked: true, forApp: app.id)] {
                XCTAssertTrue(candidate.items[0].tickedLeftovers.isEmpty, app.name)
            }
        }
    }

    func testALongerBundleIDIsAnotherAppUnlessTheTableNamesAVendor() throws {
        try makeFolder("Application Support/Google/Chrome")
        let adobe = try makeFolder("Application Support/Adobe")

        XCTAssertTrue(uninstaller().findLeftovers(for: makeApp("Google Chrome Canary", "com.google.Chrome.canary")).isEmpty)
        XCTAssertEqual(
            uninstaller().findLeftovers(for: makeApp("Photoshop", "com.adobe.Photoshop")).map(\.path), [adobe.path]
        )
    }

    func testAFolderAlreadyListedIsNotRepeated() throws {
        let slack = try makeFolder("Application Support/Slack")
        let app = makeApp("Slack", "com.tinyspeck.slackmacgap")
        let listed = AppLeftover(path: slack.path, sizeBytes: 1, category: .support, isSelectedByDefault: false)
        let bundleID = try XCTUnwrap(app.bundleID)

        XCTAssertEqual(uninstaller().knownDataLeftovers(
            for: app, bundleID: bundleID, listed: [], excluded: .empty, shared: nil
        ).map(\.path), [slack.path])
        XCTAssertTrue(uninstaller().knownDataLeftovers(
            for: app, bundleID: bundleID, listed: [listed], excluded: .empty, shared: nil
        ).isEmpty)
    }

    // MARK: - Fixtures

    private struct NoCopies: AppCopyLocating {
        func appURLs(forBundleID bundleID: String) -> [URL] { [] }
    }

    /// Spotlight has no answer, so nothing is matched by name and only the table can list these folders.
    private struct UnknownApps: AppIdentityListing {
        func installedApps() -> [AppIdentity]? { nil }
    }

    @discardableResult
    private func makeFolder(_ relative: String) throws -> URL {
        let url = library.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeApp(_ name: String, _ bundleID: String) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: bundleID, version: "1", buildVersion: "1",
            path: root.appendingPathComponent("Applications/\(name).app").path, sizeBytes: 10,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
    }

    private func uninstaller() -> AppUninstaller {
        AppUninstaller(
            home: root.appendingPathComponent("home"), systemLibrary: root.appendingPathComponent("system-library"),
            runningApps: FixedRunningAppsList(apps: []), openFiles: CountingSnapshotProvider(snapshot: .nothingOpen),
            appCopies: NoCopies(), installedApps: UnknownApps(), exclusions: { .empty },
            transactionStore: CleanupTransactionStore(directory: root.appendingPathComponent("transactions"))
        )
    }
}
