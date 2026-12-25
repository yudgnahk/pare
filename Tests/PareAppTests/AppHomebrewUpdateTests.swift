import XCTest
import PareCore
@testable import PareApp

/// The Update button in Apps for an app Homebrew installed.
@MainActor
final class AppHomebrewUpdateTests: XCTestCase {
    private var root: URL!
    private var app: URL { root.appendingPathComponent("Paint.app") }
    private var plist: URL { app.appendingPathComponent("Contents/Info.plist") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AppUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1.0".utf8).write(to: plist)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    private var updates: UpdateTaskModel?

    /// Calls the cask outdated until `brew upgrade` ran; `upgrade` is what that does to the disk.
    private func makeModels(
        outdated: Bool = true, pinned: Bool = false, upgrade: @escaping @Sendable () throws -> Void = {}
    ) -> (apps: AppManagerViewModel, homebrew: HomebrewManagerViewModel, brew: ScriptedBrew) {
        let marker = root.appendingPathComponent("upgraded")
        let info = """
        {"formulae": [], "casks": [{"token": "paint", "version": "2.0", "installed": "1.0", "auto_updates": true,
          "artifacts": [{"app": ["Paint.app"], "target": "\(app.path)"}]}]}
        """
        let brew = ScriptedBrew { (arguments: [String]) -> ProcessResult? in
            switch arguments.first {
            case "info": return ScriptedBrew.ok(info)
            case "outdated":
                let isOutdated = outdated && !FileManager.default.fileExists(atPath: marker.path)
                guard isOutdated else { return ScriptedBrew.outdated(casks: []) }
                return ScriptedBrew.ok(ScriptedBrew.outdated(casks: ["paint"]).standardOutput
                    .replacingOccurrences(of: "\"pinned\": false", with: "\"pinned\": \(pinned)"))
            default:
                do { try upgrade() } catch { XCTFail("upgrade failed: \(error)") }
                XCTAssertTrue(FileManager.default.createFile(atPath: marker.path, contents: nil))
                return ScriptedBrew.ok("Warning: Not upgrading paint, the latest version is already installed")
            }
        }
        let model = HomebrewManagerViewModel(
            runner: brew.runner, activity: HomebrewActivity(),
            updater: BrewCatalogUpdater(runner: brew.runner, cacheDirectory: root)
        )
        // Held here: the Homebrew model points at the update task weakly.
        updates = UpdateTaskModel(homebrew: model)
        let apps = AppManagerViewModel()
        apps.homebrew = model
        apps.apps = [InstalledApp(
            name: "Paint", bundleID: "com.example.paint", version: "1.0", buildVersion: "1", path: app.path, sizeBytes: 1,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, isHomebrewManaged: true,
            updateInfo: UpdateInfo(bundleID: "com.example.paint", installedVersion: "1", availableVersion: "2", channel: .sparkle)
        )]
        return (apps, model, brew)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition())
    }

    private func upgradeCommands(_ brew: ScriptedBrew) -> [[String]] { brew.commands.filter { $0.first == "upgrade" } }

    // MARK: - Before anything runs

    func testNothingRunsWhenHomebrewHasNoNewerVersion() async throws {
        let (apps, homebrew, brew) = makeModels(outdated: false)

        apps.updateApp(apps.apps[0])
        try await waitUntil { apps.updateFeedback != nil }

        XCTAssertEqual(apps.updateFeedback, "Homebrew has no newer version of Paint yet.")
        XCTAssertNil(homebrew.pendingConfirmation)
        XCTAssertEqual(upgradeCommands(brew), [])
        XCTAssertEqual(apps.outdatedCount, 1, "the row keeps its update")
        XCTAssertTrue(apps.updatingAppIDs.isEmpty)
    }

    func testAPinnedAppStaysAsItIs() async throws {
        let (apps, homebrew, brew) = makeModels(pinned: true)
        apps.updateApp(apps.apps[0])
        try await waitUntil { apps.updateFeedback != nil }

        XCTAssertEqual(apps.updateFeedback, "Paint is pinned in Homebrew, so it stays as it is.")
        XCTAssertNil(homebrew.pendingConfirmation)
        XCTAssertEqual(upgradeCommands(brew), [])
    }

    func testTheUserIsAskedAndWarnedFirst() async throws {
        let (apps, homebrew, brew) = makeModels()

        apps.updateApp(apps.apps[0])
        try await waitUntil { updates?.review != nil }

        let review = try XCTUnwrap(updates?.review)
        let text = UpdateReviewText(review)
        XCTAssertEqual(review.destination, .apps, "The Review covers the page that asked")
        XCTAssertEqual(text.title, "Upgrade Paint")
        XCTAssertEqual(text.warnings, ["Homebrew may quit open apps. Save your work first."])
        XCTAssertEqual(text.commandLines, ["brew upgrade --cask paint"])
        XCTAssertEqual(review.runAppPaths, ["paint": app.path], "Homebrew names no path for some casks")
        XCTAssertNil(homebrew.pendingConfirmation, "An upgrade never waits in the Homebrew flow")
        XCTAssertEqual(upgradeCommands(brew), [])

        updates?.leaveTask()
        XCTAssertNil(updates?.review)
        XCTAssertEqual(apps.outdatedCount, 1)
    }

    func testAnAnswerNeverReplacesAReviewThatWaits() async throws {
        let (apps, homebrew, _) = makeModels()
        let wget = BrewOutdatedPackage(
            name: "wget", installedVersions: ["1"], currentVersion: "2", pinned: false, isAutoUpdate: false, isFormula: true
        )
        homebrew.outdated = [wget]
        homebrew.upgrade(package: wget)
        XCTAssertEqual(updates?.review?.plan.items.map(\.name), ["wget"])
        var said: [String] = []
        homebrew.onRefusedRequest = { said.append($0) }

        apps.updateApp(apps.apps[0])
        try await waitUntil { !said.isEmpty }

        XCTAssertEqual(said, ["Finish “Upgrade wget” first."])
        XCTAssertNil(apps.updateFeedback, "The shell has said why")
        XCTAssertEqual(updates?.review?.plan.items.map(\.name), ["wget"], "The waiting Review is never replaced")
    }

    // MARK: - The result

    private func runUpgrade(_ apps: AppManagerViewModel, _ homebrew: HomebrewManagerViewModel) async throws {
        apps.updateApp(apps.apps[0])
        try await waitUntil { updates?.review != nil }
        updates?.confirm()
        XCTAssertNil(updates?.review, "The run started")
        XCTAssertEqual(homebrew.taskRun?.destination, .apps)
        try await waitUntil { !homebrew.isOperationRunning && !homebrew.operationSummary.isEmpty }
    }

    /// brew exits 0 and no longer calls the cask outdated, but the app is the same file as before.
    func testAnUntouchedAppIsNeverCalledUpgraded() async throws {
        let (apps, homebrew, _) = makeModels()
        try await runUpgrade(apps, homebrew)

        XCTAssertEqual(homebrew.operationSummary, ["Nothing was upgraded.", "Homebrew has no newer version of paint yet."])
        XCTAssertEqual(apps.outdatedCount, 1, "the row keeps its update")
        XCTAssertTrue(homebrew.repairs.isEmpty)
    }

    func testAReplacedAppIsCalledUpgraded() async throws {
        let plist = self.plist
        let (apps, homebrew, _) = makeModels {
            try FileManager.default.removeItem(at: plist)
            try Data("2.0".utf8).write(to: plist)
        }
        try await runUpgrade(apps, homebrew)

        XCTAssertEqual(homebrew.operationSummary, ["Upgraded paint."])
    }

    func testALostAppIsNamedWithItsRepair() async throws {
        let app = self.app
        let (apps, homebrew, _) = makeModels { try FileManager.default.removeItem(at: app) }
        try await runUpgrade(apps, homebrew)

        XCTAssertEqual(homebrew.operationSummary, ["Nothing was upgraded."])
        XCTAssertEqual(homebrew.repairs.map(\.text), ["Paint.app is missing."])
        XCTAssertEqual(CaskRepair.command(for: homebrew.repairs.map(\.token)), "brew reinstall --cask --force paint")
    }
}
