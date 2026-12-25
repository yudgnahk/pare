import XCTest
@testable import PareCore

/// Lock-guarded recorder for values written from `@Sendable` injection closures.
/// Capturing a local `var` in those closures is a strict-concurrency error on the
/// Swift toolchains used by the macOS 13/14 CI legs.
private final class Recorder<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        storage = initial
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func mutate(_ body: (inout Value) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&storage)
    }
}

final class HomebrewTests: XCTestCase {

    // MARK: - BrewRunner

    func testBrewRunnerDetectsInstallation() {
        let runner = BrewRunner()
        // On a machine without brew, isInstalled == false; on a machine with brew, it's true.
        // Either way the property should exist and not crash.
        let _ = runner.isInstalled
        let _ = runner.brewPath
    }

    func testBrewErrorNotInstalledDescription() {
        let error = BrewError.notInstalled
        XCTAssertFalse(error.localizedDescription.isEmpty)
        XCTAssertTrue(error.localizedDescription.contains("Homebrew"))
    }

    func testBrewErrorFailedDescription() {
        let error = BrewError.failed(exitCode: 1, stderr: "some error")
        XCTAssertTrue(error.localizedDescription.contains("1"))
        XCTAssertTrue(error.localizedDescription.contains("some error"))
    }

    // MARK: - BrewFormula

    func testBrewFormulaID() {
        let formula = BrewFormula(
            name: "git",
            desc: "Distributed version control",
            version: "2.45.0",
            installedOnRequest: true,
            pinned: false,
            installDate: nil,
            dependencies: ["gettext"],
            sizeBytes: 12_345_678
        )
        XCTAssertEqual(formula.id, "git")
        XCTAssertEqual(formula.name, "git")
        XCTAssertEqual(formula.version, "2.45.0")
        XCTAssertTrue(formula.installedOnRequest)
        XCTAssertFalse(formula.pinned)
        XCTAssertEqual(formula.dependencies, ["gettext"])
        XCTAssertEqual(formula.sizeBytes, 12_345_678)
    }

    func testBrewFormulaDefaultSizeIsZero() {
        let formula = BrewFormula(
            name: "wget",
            desc: "Internet file retriever",
            version: "1.21",
            installedOnRequest: true,
            pinned: false,
            installDate: nil,
            dependencies: []
        )
        XCTAssertEqual(formula.sizeBytes, 0)
    }

    // MARK: - BrewCask

    func testBrewCaskID() {
        let cask = BrewCask(
            token: "firefox",
            version: "125.0",
            autoUpdates: false,
            installedAppNames: ["Firefox.app"],
            installDate: nil
        )
        XCTAssertEqual(cask.id, "firefox")
        XCTAssertEqual(cask.token, "firefox")
        XCTAssertEqual(cask.version, "125.0")
        XCTAssertFalse(cask.autoUpdates)
        XCTAssertEqual(cask.installedAppNames, ["Firefox.app"])
    }

    func testBrewCaskAutoUpdates() {
        let cask = BrewCask(
            token: "dropbox",
            version: "193.4.5963",
            autoUpdates: true,
            installedAppNames: ["Dropbox.app"],
            installDate: nil
        )
        XCTAssertTrue(cask.autoUpdates)
    }

    func testBrewCaskIsOrphanedDefault() {
        let cask = BrewCask(
            token: "cursor",
            version: "0.42.0",
            autoUpdates: false,
            installedAppNames: ["Cursor.app"],
            installDate: nil
        )
        XCTAssertFalse(cask.isOrphaned)
    }

    func testBrewCaskIsOrphanedWhenSet() {
        let cask = BrewCask(
            token: "cursor",
            version: "0.42.0",
            autoUpdates: false,
            installedAppNames: ["Cursor.app"],
            installDate: nil,
            isOrphaned: true
        )
        XCTAssertTrue(cask.isOrphaned)
    }

    func testBrewCaskRetainsLastUsedMetadata() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let cask = BrewCask(
            token: "firefox",
            version: "125.0",
            autoUpdates: false,
            installedAppNames: ["Firefox.app"],
            installDate: nil,
            lastUsed: date
        )
        XCTAssertEqual(cask.lastUsed, date)
        XCTAssertFalse(cask.isOrphaned)
    }

    // MARK: - BrewBulkPlanning (US-7 command construction & batch outcomes)

    func testBulkPlanningFiltersPinnedFromUpgradeable() {
        let packages = [
            BrewOutdatedPackage(
                name: "git", installedVersions: ["1"], currentVersion: "2",
                pinned: false, isAutoUpdate: false, isFormula: true
            ),
            BrewOutdatedPackage(
                name: "openssl", installedVersions: ["1"], currentVersion: "2",
                pinned: true, isAutoUpdate: false, isFormula: true
            )
        ]
        let upgradeable = BrewBulkPlanning.upgradeablePackages(from: packages)
        XCTAssertEqual(upgradeable.map(\.name), ["git"])
        XCTAssertEqual(BrewBulkPlanning.selectableOutdatedIDs(from: packages), ["git"])
    }

    func testBulkPlanningCommandPreviewAndPatternSummary() {
        let commands = [
            ["upgrade", "git"],
            ["upgrade", "--cask", "firefox"],
            ["upgrade", "wget"],
            ["upgrade", "curl"],
            ["upgrade", "jq"],
            ["upgrade", "tree"]
        ]
        let lines = BrewBulkPlanning.commandPreviewLines(commands: commands, maxVisible: 3)
        XCTAssertEqual(lines.count, 4) // 3 + remainder
        XCTAssertEqual(lines[0], "brew upgrade git")
        XCTAssertEqual(lines[1], "brew upgrade --cask firefox")
        XCTAssertTrue(lines.last?.contains("and 3 more") == true)

        let summary = BrewBulkPlanning.commandPatternSummary(commands: commands)
        XCTAssertEqual(summary, "5× upgrade formula, 1× upgrade --cask")
        XCTAssertNil(BrewBulkPlanning.commandPatternSummary(commands: [["upgrade", "git"]]))
    }

    // MARK: - Multi-app lastUsed / matching

    func testMatchingAppURLsFindsAllArtifacts() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("MultiAppMatch-\(UUID().uuidString)")
        let appsDir = tmp.appendingPathComponent("Applications")
        let main = appsDir.appendingPathComponent("Main.app")
        let helper = appsDir.appendingPathComponent("Helper.app")
        try? FileManager.default.createDirectory(at: main, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let urls = BrewInventory.matchingAppURLs(
            appNames: ["Main.app", "Helper.app", "Missing.app"],
            searchDirs: [appsDir.path]
        )
        XCTAssertEqual(urls.map(\.lastPathComponent), ["Main.app", "Helper.app"])
    }

    func testMostRecentLastUsedDatePicksMax() {
        let u1 = URL(fileURLWithPath: "/Applications/App1.app")
        let u2 = URL(fileURLWithPath: "/Applications/App2.app")
        let u3 = URL(fileURLWithPath: "/Applications/App3.app")
        let earlier = Date(timeIntervalSince1970: 1_000)
        let later = Date(timeIntervalSince1970: 2_000)

        let result = BrewInventory.mostRecentLastUsedDate(among: [u1, u2, u3]) { url in
            switch url {
            case u1: return earlier
            case u2: return later
            default: return nil
            }
        }
        XCTAssertEqual(result, later)
        XCTAssertNil(BrewInventory.mostRecentLastUsedDate(among: []))
    }

    // MARK: - Orphaned detection logic

    func testOrphanedDetectionNoAppNames() {
        // CLI-only casks with no app artifacts are never flagged as orphaned.
        XCTAssertFalse(detectOrphaned(appNames: [], searchDirs: ["/Applications"]))
    }

    func testOrphanedDetectionAppExists() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("HomebrewOrphanTest-\(Int.random(in: 1000...9999))")
        let appDir = tmp.appendingPathComponent("Applications")
        let appBundle = appDir.appendingPathComponent("Cursor.app")
        try? FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        XCTAssertFalse(detectOrphaned(appNames: ["Cursor.app"], searchDirs: [appDir.path]))
    }

    func testOrphanedDetectionAppMissing() {
        XCTAssertTrue(detectOrphaned(appNames: ["Cursor.app"], searchDirs: ["/tmp/nonexistent-dir"]))
    }

    func testOrphanedDetectionAnyAppSuffices() {
        // If a cask installs multiple apps and at least one exists, it is not orphaned.
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("HomebrewOrphanMulti-\(Int.random(in: 1000...9999))")
        let appDir = tmp.appendingPathComponent("Applications")
        let appBundle = appDir.appendingPathComponent("SomeHelper.app")
        try? FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        XCTAssertFalse(detectOrphaned(
            appNames: ["MainApp.app", "SomeHelper.app"],
            searchDirs: [appDir.path]
        ))
    }

    // MARK: - BrewOutdatedPackage

    func testOutdatedFormulaProperties() {
        let pkg = BrewOutdatedPackage(
            name: "git",
            installedVersions: ["2.44.0"],
            currentVersion: "2.45.0",
            pinned: false,
            isAutoUpdate: false,
            isFormula: true
        )
        XCTAssertEqual(pkg.id, "git")
        XCTAssertEqual(pkg.installedVersions, ["2.44.0"])
        XCTAssertEqual(pkg.currentVersion, "2.45.0")
        XCTAssertTrue(pkg.isFormula)
        XCTAssertFalse(pkg.pinned)
        XCTAssertFalse(pkg.isAutoUpdate)
    }

    func testOutdatedCaskProperties() {
        let pkg = BrewOutdatedPackage(
            name: "firefox",
            installedVersions: ["124.0"],
            currentVersion: "125.0",
            pinned: false,
            isAutoUpdate: false,
            isFormula: false
        )
        XCTAssertFalse(pkg.isFormula)
    }

    func testPinnedOutdatedPackage() {
        let pkg = BrewOutdatedPackage(
            name: "openssl",
            installedVersions: ["3.2.0"],
            currentVersion: "3.3.0",
            pinned: true,
            isAutoUpdate: false,
            isFormula: true
        )
        XCTAssertTrue(pkg.pinned)
    }

    // MARK: - MigrationCandidate

    func testMigrationCandidateAdoptCommand() {
        let candidate = MigrationCandidate(
            caskToken: "firefox",
            appName: "Firefox",
            bundleID: "org.mozilla.firefox",
            currentPath: "/Applications/Firefox.app"
        )
        XCTAssertEqual(candidate.id, "firefox")
        XCTAssertEqual(candidate.adoptCommand, "brew install --cask --adopt firefox")
        XCTAssertEqual(candidate.bundleID, "org.mozilla.firefox")
        XCTAssertEqual(candidate.currentPath, "/Applications/Firefox.app")
    }

    func testMigrationCandidateWithoutBundleID() {
        let candidate = MigrationCandidate(
            caskToken: "some-app",
            appName: "Some App",
            bundleID: nil,
            currentPath: "/Applications/SomeApp.app"
        )
        XCTAssertNil(candidate.bundleID)
        XCTAssertEqual(candidate.adoptCommand, "brew install --cask --adopt some-app")
    }

    // MARK: - BrewInventory JSON parsing

    func testInventoryParsesFormulae() async throws {
        let json = """
        {
          "formulae": [
            {
              "name": "git",
              "desc": "Distributed revision control system",
              "installed": [
                {
                  "version": "2.45.0",
                  "installed_on_request": true,
                  "time": 1700000000
                }
              ],
              "pinned": false,
              "dependencies": ["gettext", "pcre2"]
            },
            {
              "name": "readline",
              "desc": "Library for command-line editing",
              "installed": [
                {
                  "version": "8.2.10",
                  "installed_on_request": false,
                  "time": 1699000000
                }
              ],
              "pinned": false,
              "dependencies": []
            }
          ],
          "casks": []
        }
        """.data(using: .utf8)!

        let (formulae, casks) = try await parseInventoryJSON(json, showAll: false)

        // Only user-requested formulae
        XCTAssertEqual(formulae.count, 1)
        XCTAssertEqual(formulae[0].name, "git")
        XCTAssertEqual(formulae[0].version, "2.45.0")
        XCTAssertTrue(formulae[0].installedOnRequest)
        XCTAssertEqual(formulae[0].installDate, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(formulae[0].dependencies, ["gettext", "pcre2"])
        XCTAssertTrue(casks.isEmpty)
    }

    func testInventoryShowAllIncludesDependencies() async throws {
        let json = """
        {
          "formulae": [
            {
              "name": "readline",
              "desc": "Library for command-line editing",
              "installed": [
                { "version": "8.2.10", "installed_on_request": false, "time": 1699000000 }
              ],
              "pinned": false,
              "dependencies": []
            }
          ],
          "casks": []
        }
        """.data(using: .utf8)!

        let (formulae, _) = try await parseInventoryJSON(json, showAll: true)
        XCTAssertEqual(formulae.count, 1)
        XCTAssertFalse(formulae[0].installedOnRequest)
    }

    func testInventoryParsesCasks() async throws {
        let json = """
        {
          "formulae": [],
          "casks": [
            {
              "token": "firefox",
              "version": "125.0",
              "auto_updates": false,
              "installed": "125.0",
              "installed_time": 1700100000,
              "artifacts": [
                { "app": ["Firefox.app"] }
              ]
            },
            {
              "token": "dropbox",
              "version": "193.0",
              "auto_updates": true,
              "installed": "193.0",
              "artifacts": [
                { "app": ["Dropbox.app"] }
              ]
            }
          ]
        }
        """.data(using: .utf8)!

        let (_, casks) = try await parseInventoryJSON(json, showAll: false)
        XCTAssertEqual(casks.count, 2)

        let firefox = casks.first { $0.token == "firefox" }!
        XCTAssertEqual(firefox.version, "125.0")
        XCTAssertFalse(firefox.autoUpdates)
        XCTAssertEqual(firefox.installedAppNames, ["Firefox.app"])
        XCTAssertNotNil(firefox.installDate)

        let dropbox = casks.first { $0.token == "dropbox" }!
        XCTAssertTrue(dropbox.autoUpdates)
        XCTAssertNil(dropbox.installDate)  // no installed_time
    }

    func testInventoryIgnoresMalformedEntries() async throws {
        let json = """
        {
          "formulae": [
            { "name": "broken" }
          ],
          "casks": [
            { "token": "also-broken" }
          ]
        }
        """.data(using: .utf8)!

        let (formulae, casks) = try await parseInventoryJSON(json, showAll: true)
        XCTAssertTrue(formulae.isEmpty)
        XCTAssertTrue(casks.isEmpty)
    }

    // MARK: - HomebrewCaskroom

    func testHomebrewCaskroomNormalizeAppName() {
        XCTAssertEqual(HomebrewCaskroom.normalizeAppName("Google Chrome.app"), "google-chrome")
        XCTAssertEqual(HomebrewCaskroom.normalizeAppName("Antigravity"), "antigravity")
    }

    func testHomebrewCaskroomManagesByTokenMatch() {
        let tokens: Set<String> = ["antigravity", "vlc"]
        XCTAssertTrue(HomebrewCaskroom.manages(
            appName: "Antigravity",
            path: "/Applications/Antigravity.app",
            installedTokens: tokens
        ))
        XCTAssertFalse(HomebrewCaskroom.manages(
            appName: "Safari",
            path: "/Applications/Safari.app",
            installedTokens: tokens
        ))
    }

    // MARK: - CaskLeaveHomebrew

    func testLeaveResolveInstalledAppPathsFindsApps() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeaveResolve-\(UUID().uuidString)")
        let appsDir = tmp.appendingPathComponent("Applications")
        let app = appsDir.appendingPathComponent("Zalo.app")
        try? FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let found = CaskLeaveHomebrew.resolveInstalledAppPaths(
            appNames: ["Zalo.app", "Missing.app"],
            searchPaths: [appsDir.path]
        )
        XCTAssertEqual(found.map(\.lastPathComponent), ["Zalo.app"])
    }

    func testLeaveResolveAddsAppSuffixWhenMissing() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeaveSuffix-\(UUID().uuidString)")
        let appsDir = tmp.appendingPathComponent("Applications")
        let app = appsDir.appendingPathComponent("Firefox.app")
        try? FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let found = CaskLeaveHomebrew.resolveInstalledAppPaths(
            appNames: ["Firefox"],
            searchPaths: [appsDir.path]
        )
        XCTAssertEqual(found.count, 1)
    }

    func testLeaveRunningAppsDetection() {
        let app = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        let running = CaskLeaveHomebrew.runningApps(
            among: [app],
            runningPaths: [
                "/Applications/Google Chrome.app",
                "/Applications/Safari.app"
            ]
        )
        XCTAssertEqual(running, ["Google Chrome.app"])
    }

    func testLeaveStageAndRestoreApps() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveStage-\(UUID().uuidString)")
        let appsDir = root.appendingPathComponent("Applications")
        let original = appsDir.appendingPathComponent("Demo.app")
        let marker = original.appendingPathComponent("Contents").appendingPathComponent("marker.txt")
        try fm.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "hello".write(to: marker, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: root) }

        let staging = root.appendingPathComponent("stage")
        let pairs = try CaskLeaveHomebrew.stageApps(
            appPaths: [original],
            stagingRoot: staging
        )
        XCTAssertEqual(pairs.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: pairs[0].staged.path))
        XCTAssertTrue(fm.fileExists(atPath: original.path))

        // Simulate brew uninstall removing the original.
        try fm.removeItem(at: original)
        XCTAssertFalse(fm.fileExists(atPath: original.path))

        try CaskLeaveHomebrew.restoreApps(pairs: pairs)
        XCTAssertTrue(fm.fileExists(atPath: original.path))
        let restored = try String(contentsOf: marker, encoding: .utf8)
        XCTAssertEqual(restored, "hello")
    }

    /// `brew uninstall` deletes every app that was not staged, so one missing app must stop the whole operation.
    func testLeaveNeverUninstallsWhenAnAppIsNotFound() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveMissing-\(UUID().uuidString)")
        let apps = root.appendingPathComponent("Applications")
        let present = apps.appendingPathComponent("Present.app")
        try fm.createDirectory(at: present, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let elsewhere = root.appendingPathComponent("Elsewhere.app")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let link = apps.appendingPathComponent("Link.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: elsewhere)

        let cases: [(names: [String], paths: [String], canLeave: Bool)] = [
            ([], [], true),
            (["Missing.app"], [], true),
            (["Present.app", "Missing.app"], [], true),
            (["Present.app"], [root.appendingPathComponent("Other/Present.app").path], true),
            (["Link.app"], [link.path], true),
            (["Present.app"], [present.path], false),
        ]
        for testCase in cases {
            let uninstalled = Recorder<[String]>([])
            let leaver = CaskLeaveHomebrew(
                applicationSearchPaths: [apps.path],
                fileManager: fm,
                uninstall: { token in uninstalled.mutate { $0.append(token) } },
                records: .unchanged, runningApps: FixedRunningAppsList(apps: []), quitter: NoAppQuitter()
            )
            let cask = BrewCask(
                token: "demo", version: "1.0", autoUpdates: false, installedAppNames: testCase.names, installDate: nil,
                installedAppPaths: testCase.paths, canLeaveHomebrew: testCase.canLeave
            )
            do {
                _ = try await leaver.leave(cask: cask)
                XCTFail("Expected a refusal for \(testCase)")
            } catch {
                XCTAssertEqual(error as? CaskLeaveError, .cannotKeepApp(token: "demo"), "\(testCase)")
            }
            XCTAssertEqual(uninstalled.value, [], "\(testCase)")
        }
    }

    /// Homebrew signals by bundle ID, so it would end a copy that runs from any folder.
    func testLeaveStopsBeforeHomebrewSignalsARunningCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveSignal-\(UUID().uuidString)")
        let app = root.appendingPathComponent("Applications/Paint.app")
        let marker = app.appendingPathComponent("marker.txt")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try "keep".write(to: marker, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: root) }
        let copy = RunningApp(bundleIdentifier: "com.example.paint", name: "Paint")
        let cases: [(signals: Bool, open: [RunningApp], refusal: CaskLeaveError?)] = [
            (true, [copy], .quitFirst("Paint")),
            (true, [], nil),
            (false, [copy], nil),
        ]
        for (index, testCase) in cases.enumerated() {
            let token = "paint-\(UUID().uuidString)"
            let uninstalled = Recorder(false)
            let leaver = CaskLeaveHomebrew(
                applicationSearchPaths: [], fileManager: fm,
                uninstall: { _ in uninstalled.mutate { $0 = true } },
                records: .unchanged, runningApps: FixedRunningAppsList(apps: testCase.open), quitter: NoAppQuitter()
            )
            let cask = BrewCask(
                token: token, version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
                installedAppPaths: [app.path], canLeaveHomebrew: true,
                closedAppIDs: ["com.example.paint"], sendsSignals: testCase.signals
            )
            var refusal: CaskLeaveError?
            do {
                _ = try await leaver.leave(cask: cask)
            } catch {
                refusal = try XCTUnwrap(error as? CaskLeaveError)
            }

            XCTAssertEqual(refusal, testCase.refusal, "case \(index)")
            XCTAssertEqual(uninstalled.value, testCase.refusal == nil, "case \(index)")
            XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "keep", "case \(index)")
            let staged = try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path).filter { $0.contains(token) }
            XCTAssertEqual(staged, [], "case \(index)")
        }
        XCTAssertEqual(CaskLeaveError.quitFirst("Paint").localizedDescription, "Quit Paint first.")
    }

    func testCaskAppsFollowRenamesAndFailClosed() {
        let telegram: [String: Any] = ["app": ["Telegram.app", ["target": "Telegram Desktop.app"]] as [Any]]
        let renamed = BrewCaskApps(
            artifacts: [
                telegram.merging(["target": "/Applications/Telegram Desktop.app"]) { $1 },
                ["zap": [["trash": ["~/Library/Example"]]]],
            ],
            receipt: [telegram, ["uninstall": [["quit": "com.example", "launchctl": "com.example.agent"]]]]
        )
        XCTAssertEqual(renamed.names, ["Telegram Desktop.app"])
        XCTAssertEqual(renamed.paths, ["/Applications/Telegram Desktop.app"])
        XCTAssertTrue(renamed.isAppsOnly)
        XCTAssertTrue(renamed.isConfirmed)

        let nested = BrewCaskApps(artifacts: [["app": ["Bean-3-7/Bean.app"], "target": "/Applications/Bean.app"]], receipt: nil)
        XCTAssertEqual(nested.paths, ["/Applications/Bean.app"])
        XCTAssertFalse(nested.isConfirmed, "no receipt")

        let withoutPath = BrewCaskApps(artifacts: [["app": ["Tool.app"]]], receipt: [["app": ["Tool.app"]]])
        XCTAssertFalse(withoutPath.isConfirmed, "no path")

        let tool: [String: Any] = ["app": ["Tool.app"], "target": "/Applications/Tool.app"]
        for other in ["pkg", "suite", "font", "prefpane", "uninstall_preflight", "something_new"] {
            let apps = BrewCaskApps(artifacts: [tool, [other: ["x"]]], receipt: [["app": ["Tool.app"]]])
            XCTAssertFalse(apps.isAppsOnly, other)
        }
        for directive in ["delete", "trash", "rmdir", "script", "pkgutil", "kext", "something_new"] {
            let apps = BrewCaskApps(artifacts: [tool], receipt: [["app": ["Tool.app"]], ["uninstall": [[directive: "x"]]]])
            XCTAssertFalse(apps.isAppsOnly, directive)
        }
        XCTAssertFalse(BrewCaskApps(artifacts: [["binary": ["tool"]]], receipt: []).isAppsOnly)
        XCTAssertFalse(BrewCaskApps(artifacts: nil, receipt: nil).isAppsOnly)
    }

    /// Homebrew follows the receipt; the current cask only adds what a newer receipt would hold.
    func testAppsHomebrewWouldCloseComeFromBothLists() {
        let tool: [String: Any] = ["app": ["Tool.app"], "target": "/Applications/Tool.app"]
        let quits = BrewCaskApps(
            artifacts: [tool, ["uninstall": [["quit": ["com.example.tool", "com.example.helper"]]]]],
            receipt: [["app": ["Tool.app"]], ["uninstall": [["quit": "com.example.old"]]]]
        )
        XCTAssertEqual(quits.closedAppIDs, ["com.example.helper", "com.example.old", "com.example.tool"])
        XCTAssertFalse(quits.sendsSignals)
        XCTAssertFalse(quits.removesLaunchItems)

        for signal in [["TERM", "com.example.tool"] as Any, [["TERM", "com.example.tool"], ["KILL", "com.example.tool"]] as Any] {
            let signals = BrewCaskApps(artifacts: [tool], receipt: [["app": ["Tool.app"]], ["uninstall": [["signal": signal]]]])
            XCTAssertEqual(signals.closedAppIDs, ["com.example.tool"])
            XCTAssertTrue(signals.sendsSignals)
            XCTAssertTrue(signals.isAppsOnly, "a signal deletes no file")
        }
    }

    func testLoginItemsHomebrewWouldRemoveAreNoticed() {
        func apps(_ step: [String: Any]) -> BrewCaskApps {
            BrewCaskApps(artifacts: [["app": ["Tool.app"], "target": "/Applications/Tool.app"]], receipt: [["app": ["Tool.app"]], ["uninstall": [step]]])
        }
        XCTAssertTrue(apps(["login_item": "Tool"]).removesLoginItems)
        XCTAssertFalse(apps(["login_item": "Tool"]).removesLaunchItems)
        XCTAssertFalse(apps(["quit": "com.example.tool"]).removesLoginItems)
    }

    /// The cask now ships version 6, but Homebrew would delete the version 5 it installed.
    func testAReceiptThatNamesAnotherAppIsNotConfirmed() {
        let apps = BrewCaskApps(
            artifacts: [["app": ["Alfred 6.app"], "target": "/Applications/Alfred 6.app"]],
            receipt: [["app": ["Alfred 5.app"]]]
        )
        XCTAssertFalse(apps.isConfirmed)
    }

    func testReceiptIsUsedOnlyWhenItListsEverything() throws {
        let fm = FileManager.default
        let caskroom = fm.temporaryDirectory.appendingPathComponent("Caskroom-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: caskroom) }
        let cases: [(json: String, isUsed: Bool)] = [
            (#"{"uninstall_flight_blocks": false, "uninstall_artifacts": [{"app": ["Tool.app"]}]}"#, true),
            (#"{"uninstall_flight_blocks": true, "uninstall_artifacts": [{"app": ["Tool.app"]}]}"#, false),
            (#"{"uninstall_artifacts": [{"app": ["Tool.app"]}]}"#, false),
            (#"{"uninstall_flight_blocks": false}"#, false),
            ("not json", false),
        ]
        let metadata = caskroom.appendingPathComponent("tool/.metadata")
        try fm.createDirectory(at: metadata, withIntermediateDirectories: true)
        for testCase in cases {
            try Data(testCase.json.utf8).write(to: metadata.appendingPathComponent("INSTALL_RECEIPT.json"))
            let found = BrewCaskApps.receiptArtifacts(token: "tool", caskrooms: [caskroom.path])
            XCTAssertEqual(found != nil, testCase.isUsed, testCase.json)
        }
        XCTAssertNil(BrewCaskApps.receiptArtifacts(token: "missing", caskrooms: [caskroom.path]))
    }

    func testStrandedAppsAreFoundWhereLeavingStagesThem() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Stranded-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let staging = root.appendingPathComponent("leaving")
        XCTAssertEqual(CaskLeaveHomebrew.strandedApps(in: staging), [], "no folder yet")

        let app = root.appendingPathComponent("Paint.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let pairs = try CaskLeaveHomebrew.stageApps(appPaths: [app], stagingRoot: staging.appendingPathComponent("pare-leave-paint"))

        XCTAssertEqual(CaskLeaveHomebrew.strandedApps(in: staging).map(\.lastPathComponent), ["Paint.app"])
        try CaskLeaveHomebrew.restoreApps(pairs: pairs)
        XCTAssertEqual(CaskLeaveHomebrew.strandedApps(in: staging), [])
    }

    func testRestoreHandlesTheSameAppNameInTwoPlaces() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveTwin-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let originals = ["A", "B"].map { root.appendingPathComponent("\($0)/Twin.app") }
        for original in originals {
            try fm.createDirectory(at: original, withIntermediateDirectories: true)
            try original.path.write(to: original.appendingPathComponent("id"), atomically: true, encoding: .utf8)
        }
        let pairs = try CaskLeaveHomebrew.stageApps(appPaths: originals, stagingRoot: root.appendingPathComponent("stage"))
        try fm.removeItem(at: originals[0])

        try CaskLeaveHomebrew.restoreApps(pairs: pairs)

        for original in originals {
            XCTAssertEqual(try String(contentsOf: original.appendingPathComponent("id"), encoding: .utf8), original.path)
        }
    }

    func testAFailedRestoreKeepsTheOriginalAndTheOthers() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveBroken-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let originals = ["First.app", "Second.app"].map { root.appendingPathComponent($0) }
        for original in originals { try fm.createDirectory(at: original, withIntermediateDirectories: true) }
        let pairs = try CaskLeaveHomebrew.stageApps(appPaths: originals, stagingRoot: root.appendingPathComponent("stage"))
        try fm.removeItem(at: pairs[0].staged)
        try fm.removeItem(at: originals[1])

        XCTAssertThrowsError(try CaskLeaveHomebrew.restoreApps(pairs: pairs))

        for original in originals { XCTAssertTrue(fm.fileExists(atPath: original.path), original.path) }
    }

    func testLeavePreservesAppAndUninstallsCask() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveFull-\(UUID().uuidString)")
        let appsDir = root.appendingPathComponent("Applications")
        let original = appsDir.appendingPathComponent("DemoApp.app")
        let marker = original.appendingPathComponent("Contents").appendingPathComponent("ok.txt")
        try fm.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "keep-me".write(to: marker, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: root) }

        let uninstalled = Recorder<[String]>([])
        let leaver = CaskLeaveHomebrew(
            applicationSearchPaths: [appsDir.path],
            fileManager: fm,
            uninstall: { token in
                uninstalled.mutate { $0.append(token) }
                // Mimic brew uninstall removing the app from Applications.
                try? FileManager.default.removeItem(at: original)
            },
            records: .unchanged, runningApps: FixedRunningAppsList(apps: []), quitter: NoAppQuitter()
        )
        let cask = BrewCask(
            token: "demo-app",
            version: "2.0",
            autoUpdates: true,
            installedAppNames: ["DemoApp.app"],
            installDate: nil,
            canLeaveHomebrew: true
        )
        let result = try await leaver.leave(cask: cask)
        XCTAssertEqual(uninstalled.value, ["demo-app"])
        XCTAssertEqual(result.preservedAppPaths, [original.path])
        XCTAssertTrue(fm.fileExists(atPath: original.path))
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "keep-me")
    }

    /// Found by its path: an app without a bundle ID counts too.
    func testLeaveRefusesWhenAppRunning() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveRunning-\(UUID().uuidString)")
        let appsDir = root.appendingPathComponent("Applications")
        let original = appsDir.appendingPathComponent("Busy.app")
        try? fm.createDirectory(at: original, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let uninstallCalled = Recorder<Bool>(false)
        let leaver = CaskLeaveHomebrew(
            applicationSearchPaths: [appsDir.path],
            fileManager: fm,
            uninstall: { _ in uninstallCalled.mutate { $0 = true } },
            records: .unchanged, runningApps: FixedRunningAppsList(apps: [RunningApp(bundleIdentifier: nil, name: "Busy", bundleURL: original)]), quitter: NoAppQuitter()
        )
        let cask = BrewCask(
            token: "busy",
            version: "1.0",
            autoUpdates: true,
            installedAppNames: ["Busy.app"],
            installDate: nil,
            canLeaveHomebrew: true
        )
        do {
            _ = try await leaver.leave(cask: cask, quitRunning: false)
            XCTFail("Expected appsRunning error")
        } catch let error as CaskLeaveError {
            guard case .appsRunning = error else {
                return XCTFail("Wrong error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertFalse(uninstallCalled.value)
        XCTAssertTrue(fm.fileExists(atPath: original.path))
    }

    /// Stopped while copying: Homebrew must not be asked to delete the app any more.
    func testLeaveStoppedBeforeUninstallChangesNothing() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveStop-\(UUID().uuidString)")
        let app = root.appendingPathComponent("Applications/Keep.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let uninstalled = Recorder(false)
        let leaver = CaskLeaveHomebrew(
            applicationSearchPaths: [app.deletingLastPathComponent().path],
            fileManager: fm,
            uninstall: { _ in uninstalled.mutate { $0 = true } },
            records: .unchanged, runningApps: CancellingRunningApps(), quitter: NoAppQuitter()
        )
        let cask = BrewCask(
            token: "keep", version: "1.0", autoUpdates: false, installedAppNames: ["Keep.app"], installDate: nil, canLeaveHomebrew: true
        )

        do {
            _ = try await Task { try await leaver.leave(cask: cask) }.value
            XCTFail("a stopped leave must not report success")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }

        XCTAssertFalse(uninstalled.value)
        XCTAssertTrue(fm.fileExists(atPath: app.path))
    }

    func testLeaveRestoresOnUninstallFailure() async {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveFail-\(UUID().uuidString)")
        let appsDir = root.appendingPathComponent("Applications")
        let original = appsDir.appendingPathComponent("Keep.app")
        let marker = original.appendingPathComponent("Contents").appendingPathComponent("x.txt")
        try? fm.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "data".write(to: marker, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: root) }

        let leaver = CaskLeaveHomebrew(
            applicationSearchPaths: [appsDir.path],
            fileManager: fm,
            uninstall: { _ in
                try? FileManager.default.removeItem(at: original)
                throw BrewError.failed(exitCode: 1, stderr: "boom")
            },
            records: .unchanged, runningApps: FixedRunningAppsList(apps: []), quitter: NoAppQuitter()
        )
        let cask = BrewCask(
            token: "keep",
            version: "1.0",
            autoUpdates: false,
            installedAppNames: ["Keep.app"],
            installDate: nil,
            canLeaveHomebrew: true
        )
        do {
            _ = try await leaver.leave(cask: cask)
            XCTFail("Expected uninstall failure")
        } catch let error as CaskLeaveError {
            guard case .uninstallFailed = error else {
                return XCTFail("Wrong error: \(error)")
            }
        } catch {
            XCTFail("Unexpected: \(error)")
        }
        // Staged copy should have been restored after failed uninstall.
        XCTAssertTrue(fm.fileExists(atPath: original.path))
    }

    func testCaskLeaveErrorDescriptions() {
        let running = CaskLeaveError.appsRunning(["Chrome.app"])
        XCTAssertTrue(running.localizedDescription.contains("Chrome.app"))
        let uninstall = CaskLeaveError.uninstallFailed(message: "nope")
        XCTAssertTrue(uninstall.localizedDescription.contains("nope"))
    }
}

// MARK: - Test helpers

/// Nothing runs, and asking stops the task: the leave then ends between its check and Homebrew.
private struct CancellingRunningApps: RunningAppsProviding {
    func runningApps() -> [RunningApp] {
        withUnsafeCurrentTask { $0?.cancel() }
        return []
    }
}

private extension HomebrewTests {

    func detectOrphaned(appNames: [String], searchDirs: [String]) -> Bool {
        guard !appNames.isEmpty else { return false }
        return !appNames.contains { appName in
            searchDirs.contains { dir in
                FileManager.default.fileExists(atPath: "\(dir)/\(appName)")
            }
        }
    }

    /// The real inventory over a scripted `brew info` answer.
    func parseInventoryJSON(_ data: Data, showAll: Bool) async throws -> ([BrewFormula], [BrewCask]) {
        let stub = StubProcessRunner(
            result: ProcessResult(standardOutput: String(decoding: data, as: UTF8.self), standardError: "", exitCode: 0)
        )
        let runner = BrewRunner(brewPath: "/fake/bin/brew", processRunner: stub)
        return try await BrewInventory(runner: runner).scan(showAll: showAll)
    }
}
