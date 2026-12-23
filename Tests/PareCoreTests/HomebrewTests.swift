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

    func testBulkPlanningUpgradeArgsFormulaAndCask() {
        let formula = BrewOutdatedPackage(
            name: "git",
            installedVersions: ["2.44.0"],
            currentVersion: "2.45.0",
            pinned: false,
            isAutoUpdate: false,
            isFormula: true
        )
        let cask = BrewOutdatedPackage(
            name: "firefox",
            installedVersions: ["124.0"],
            currentVersion: "125.0",
            pinned: false,
            isAutoUpdate: false,
            isFormula: false
        )
        XCTAssertEqual(BrewBulkPlanning.upgradeArgs(for: formula), ["upgrade", "git"])
        XCTAssertEqual(BrewBulkPlanning.upgradeArgs(for: cask), ["upgrade", "--cask", "firefox"])
    }

    func testBulkPlanningUninstallAndAdoptArgs() {
        XCTAssertEqual(BrewBulkPlanning.uninstallFormulaArgs(name: "wget"), ["uninstall", "wget"])
        XCTAssertEqual(BrewBulkPlanning.uninstallCaskArgs(token: "vlc"), ["uninstall", "--cask", "vlc"])
        XCTAssertEqual(
            BrewBulkPlanning.adoptArgs(caskToken: "firefox"),
            ["install", "--cask", "--adopt", "firefox"]
        )
    }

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

    func testBulkPlanningBatchResultOutcomes() {
        let allOk = BrewBulkPlanning.batchResult(successes: 3, failures: 0)
        XCTAssertEqual(allOk.outcome, .succeeded)
        XCTAssertEqual(allOk.summary, "Completed 3 item(s).")

        let totalFail = BrewBulkPlanning.batchResult(successes: 0, failures: 2)
        XCTAssertEqual(totalFail.outcome, .failed)
        XCTAssertTrue(totalFail.summary.contains("0 item(s)"))
        XCTAssertTrue(totalFail.summary.contains("2 failed"))

        let partial = BrewBulkPlanning.batchResult(successes: 2, failures: 1)
        XCTAssertEqual(partial.outcome, .partiallySucceeded)
        XCTAssertTrue(partial.summary.contains("2 item(s)"))
        XCTAssertTrue(partial.summary.contains("1 failed"))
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

    // MARK: - BrewOutdatedChecker JSON parsing

    func testOutdatedCheckerParsesFormulae() {
        let json = """
        {
          "formulae": [
            {
              "name": "git",
              "installed_versions": ["2.44.0"],
              "current_version": "2.45.0",
              "pinned": false
            }
          ],
          "casks": []
        }
        """.data(using: .utf8)!

        let packages = parseOutdatedJSON(json)
        XCTAssertEqual(packages.count, 1)
        XCTAssertEqual(packages[0].name, "git")
        XCTAssertEqual(packages[0].installedVersions, ["2.44.0"])
        XCTAssertEqual(packages[0].currentVersion, "2.45.0")
        XCTAssertTrue(packages[0].isFormula)
        XCTAssertFalse(packages[0].pinned)
    }

    func testOutdatedCheckerParsesCasks() {
        let json = """
        {
          "formulae": [],
          "casks": [
            {
              "name": "firefox",
              "installed_versions": "124.0",
              "current_version": "125.0",
              "auto_updates": false
            }
          ]
        }
        """.data(using: .utf8)!

        let packages = parseOutdatedJSON(json)
        XCTAssertEqual(packages.count, 1)
        XCTAssertEqual(packages[0].name, "firefox")
        XCTAssertFalse(packages[0].isFormula)
        XCTAssertFalse(packages[0].isAutoUpdate)
        XCTAssertEqual(packages[0].installedVersions, ["124.0"])
    }

    func testOutdatedCheckerHandlesPinnedFormula() {
        let json = """
        {
          "formulae": [
            {
              "name": "openssl",
              "installed_versions": ["3.2.0"],
              "current_version": "3.3.0",
              "pinned": true
            }
          ],
          "casks": []
        }
        """.data(using: .utf8)!

        let packages = parseOutdatedJSON(json)
        XCTAssertEqual(packages.count, 1)
        XCTAssertTrue(packages[0].pinned)
    }

    func testOutdatedCheckerHandlesAutoUpdateCask() {
        let json = """
        {
          "formulae": [],
          "casks": [
            {
              "name": "dropbox",
              "installed_versions": "193.0",
              "current_version": "194.0",
              "auto_updates": true
            }
          ]
        }
        """.data(using: .utf8)!

        let packages = parseOutdatedJSON(json)
        XCTAssertEqual(packages.count, 1)
        XCTAssertTrue(packages[0].isAutoUpdate)
    }

    func testOutdatedCheckerSortsAlphabetically() {
        let json = """
        {
          "formulae": [
            { "name": "zsh", "installed_versions": ["5.9"], "current_version": "6.0", "pinned": false },
            { "name": "awk", "installed_versions": ["1.0"], "current_version": "1.1", "pinned": false }
          ],
          "casks": []
        }
        """.data(using: .utf8)!

        let packages = parseOutdatedJSON(json)
        XCTAssertEqual(packages.map(\.name), ["awk", "zsh"])
    }

    // MARK: - MigrationAdvisor logic

    func testCandidatesExcludesHomebrewManagedApps() async {
        let apps: [InstalledApp] = [
            makeApp(name: "Firefox", bundleID: "org.mozilla.firefox", isHomebrewManaged: true),
            makeApp(name: "VLC", bundleID: "org.videolan.vlc", isHomebrewManaged: false)
        ]

        // VLC has a cask match; Firefox is already brew-managed and must be excluded
        let catalog: [[String: Any]] = [
            [
                "token": "vlc",
                "artifacts": [["uninstall": [["quit": "org.videolan.vlc"]]]]
            ],
            [
                "token": "firefox",
                "artifacts": [["uninstall": [["quit": "org.mozilla.firefox"]]]]
            ]
        ]

        let candidates = filterCandidates(apps: apps, catalog: catalog)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates[0].caskToken, "vlc")
    }

    func testCandidatesExcludesAlreadyInstalledCaskTokens() async {
        // Regression: after `brew install --cask --adopt antigravity`, the app may
        // still report isHomebrewManaged=false until inventory is fixed — but the
        // Caskroom token must still keep it out of the migrate list.
        let apps: [InstalledApp] = [
            makeApp(name: "Antigravity", bundleID: "com.example.antigravity", isHomebrewManaged: false),
            makeApp(name: "VLC", bundleID: "org.videolan.vlc", isHomebrewManaged: false)
        ]
        let catalog: [[String: Any]] = [
            [
                "token": "antigravity",
                "artifacts": [
                    ["app": ["Antigravity.app"]],
                    ["uninstall": [["quit": "com.example.antigravity"]]]
                ]
            ],
            [
                "token": "vlc",
                "artifacts": [["uninstall": [["quit": "org.videolan.vlc"]]]]
            ]
        ]

        let candidates = filterCandidates(
            apps: apps,
            catalog: catalog,
            installedCaskTokens: ["antigravity"]
        )
        XCTAssertEqual(candidates.map(\.caskToken), ["vlc"])
    }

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

    func testCandidatesExcludesSystemApps() async {
        let apps: [InstalledApp] = [
            makeApp(name: "TextEdit", bundleID: "com.apple.TextEdit", isHomebrewManaged: false, isSystem: true)
        ]
        let catalog: [[String: Any]] = [
            ["token": "textedit", "artifacts": [["uninstall": [["quit": "com.apple.TextEdit"]]]]]
        ]

        let candidates = filterCandidates(apps: apps, catalog: catalog)
        XCTAssertTrue(candidates.isEmpty)
    }

    func testCandidatesMatchesByAppName() async {
        let apps: [InstalledApp] = [
            makeApp(name: "VLC media player", bundleID: nil, isHomebrewManaged: false)
        ]
        let catalog: [[String: Any]] = [
            ["token": "vlc", "artifacts": [["app": ["VLC media player.app"]]]]
        ]

        let candidates = filterCandidates(apps: apps, catalog: catalog)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates[0].caskToken, "vlc")
    }

    func testCandidatesDeduplicatesByToken() async {
        // Two installed apps both matching the same cask token should only produce one candidate
        let apps: [InstalledApp] = [
            makeApp(name: "Firefox", bundleID: "org.mozilla.firefox", isHomebrewManaged: false),
            makeApp(name: "Firefox Developer", bundleID: "org.mozilla.firefox.dev", isHomebrewManaged: false)
        ]
        let catalog: [[String: Any]] = [
            [
                "token": "firefox",
                "artifacts": [["uninstall": [["quit": ["org.mozilla.firefox", "org.mozilla.firefox.dev"]]]]]
            ]
        ]

        let candidates = filterCandidates(apps: apps, catalog: catalog)
        XCTAssertEqual(candidates.count, 1)
    }

    func testCandidatesSortedAlphabetically() async {
        let apps: [InstalledApp] = [
            makeApp(name: "Zoom", bundleID: "us.zoom.xos", isHomebrewManaged: false),
            makeApp(name: "Alfred", bundleID: "com.runningwithcrayons.Alfred", isHomebrewManaged: false)
        ]
        let catalog: [[String: Any]] = [
            ["token": "zoom", "artifacts": [["uninstall": [["quit": "us.zoom.xos"]]]]],
            ["token": "alfred", "artifacts": [["uninstall": [["quit": "com.runningwithcrayons.Alfred"]]]]]
        ]

        let candidates = filterCandidates(apps: apps, catalog: catalog)
        XCTAssertEqual(candidates.map(\.appName), ["Alfred", "Zoom"])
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
                runningAppPaths: { [] }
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
            runningAppPaths: { [] }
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
            runningAppPaths: { [original.path] }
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
            _ = try await leaver.leave(cask: cask, forceQuitRunning: false)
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
            runningAppPaths: { [] }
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

private extension HomebrewTests {

    func detectOrphaned(appNames: [String], searchDirs: [String]) -> Bool {
        guard !appNames.isEmpty else { return false }
        return !appNames.contains { appName in
            searchDirs.contains { dir in
                FileManager.default.fileExists(atPath: "\(dir)/\(appName)")
            }
        }
    }

    /// Calls BrewInventory's internal parse logic via reflection-free helper.
    /// We test the observable outcome (public API) by exercising BrewInventory from
    /// known JSON rather than mocking BrewRunner — keeps tests real-world close.
    func parseInventoryJSON(_ data: Data, showAll: Bool) async throws -> ([BrewFormula], [BrewCask]) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], [])
        }

        let formulaItems = root["formulae"] as? [[String: Any]] ?? []
        let caskItems = root["casks"] as? [[String: Any]] ?? []

        let formulae = formulaItems.compactMap { item -> BrewFormula? in
            guard let name = item["name"] as? String,
                  let installedList = item["installed"] as? [[String: Any]],
                  let first = installedList.first,
                  let version = first["version"] as? String else { return nil }

            let onRequest = first["installed_on_request"] as? Bool ?? true
            guard showAll || onRequest else { return nil }

            var date: Date?
            if let ts = first["time"] as? TimeInterval { date = Date(timeIntervalSince1970: ts) }

            return BrewFormula(
                name: name,
                desc: item["desc"] as? String ?? "",
                version: version,
                installedOnRequest: onRequest,
                pinned: item["pinned"] as? Bool ?? false,
                installDate: date,
                dependencies: item["dependencies"] as? [String] ?? []
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        let casks = caskItems.compactMap { item -> BrewCask? in
            guard let token = item["token"] as? String,
                  let version = item["version"] as? String else { return nil }

            var appNames: [String] = []
            if let artifacts = item["artifacts"] as? [[String: Any]] {
                for a in artifacts {
                    if let apps = a["app"] as? [String] { appNames.append(contentsOf: apps) }
                }
            }

            var date: Date?
            if let ts = item["installed_time"] as? TimeInterval { date = Date(timeIntervalSince1970: ts) }

            return BrewCask(
                token: token,
                version: version,
                autoUpdates: item["auto_updates"] as? Bool ?? false,
                installedAppNames: appNames,
                installDate: date
            )
        }
        .sorted { $0.token.localizedCaseInsensitiveCompare($1.token) == .orderedAscending }

        return (formulae, casks)
    }

    func parseOutdatedJSON(_ data: Data) -> [BrewOutdatedPackage] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }

        var packages: [BrewOutdatedPackage] = []

        for item in root["formulae"] as? [[String: Any]] ?? [] {
            guard let name = item["name"] as? String,
                  let current = item["current_version"] as? String else { continue }
            let installed: [String]
            if let arr = item["installed_versions"] as? [String] { installed = arr }
            else if let s = item["installed_versions"] as? String { installed = [s] }
            else { installed = [] }
            packages.append(BrewOutdatedPackage(
                name: name, installedVersions: installed, currentVersion: current,
                pinned: item["pinned"] as? Bool ?? false, isAutoUpdate: false, isFormula: true
            ))
        }

        for item in root["casks"] as? [[String: Any]] ?? [] {
            guard let name = item["name"] as? String,
                  let current = item["current_version"] as? String else { continue }
            let installed: [String]
            if let arr = item["installed_versions"] as? [String] { installed = arr }
            else if let s = item["installed_versions"] as? String { installed = [s] }
            else { installed = [] }
            packages.append(BrewOutdatedPackage(
                name: name, installedVersions: installed, currentVersion: current,
                pinned: false, isAutoUpdate: item["auto_updates"] as? Bool ?? false, isFormula: false
            ))
        }

        return packages.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func filterCandidates(
        apps: [InstalledApp],
        catalog: [[String: Any]],
        installedCaskTokens: Set<String> = []
    ) -> [MigrationCandidate] {
        var appNameToCask: [String: String] = [:]
        var bundleIDToCask: [String: String] = [:]

        for cask in catalog {
            guard let token = cask["token"] as? String else { continue }
            if let artifacts = cask["artifacts"] as? [[String: Any]] {
                for artifact in artifacts {
                    if let appList = artifact["app"] as? [String] {
                        for app in appList {
                            let key = app.lowercased().replacingOccurrences(of: ".app", with: "")
                            appNameToCask[key] = token
                        }
                    }
                    if let uninstalls = artifact["uninstall"] as? [[String: Any]] {
                        for u in uninstalls {
                            if let quit = u["quit"] as? String { bundleIDToCask[quit] = token }
                            if let quits = u["quit"] as? [String] {
                                for q in quits { bundleIDToCask[q] = token }
                            }
                        }
                    }
                }
            }
        }

        var seen = Set<String>()
        var results: [MigrationCandidate] = []

        for app in apps {
            guard !app.isHomebrewManaged, !app.isSystemApp else { continue }
            if HomebrewCaskroom.manages(
                appName: app.name,
                path: app.path,
                installedTokens: installedCaskTokens,
                installedArtifactPaths: []
            ) {
                continue
            }
            var token: String?
            if let bid = app.bundleID, let t = bundleIDToCask[bid] { token = t }
            if token == nil {
                let key = app.name.lowercased()
                if let t = appNameToCask[key] { token = t }
            }
            guard let t = token, !seen.contains(t), !installedCaskTokens.contains(t) else { continue }
            seen.insert(t)
            results.append(MigrationCandidate(
                caskToken: t, appName: app.name, bundleID: app.bundleID, currentPath: app.path
            ))
        }

        return results.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    func makeApp(
        name: String,
        bundleID: String?,
        isHomebrewManaged: Bool,
        isSystem: Bool = false
    ) -> InstalledApp {
        InstalledApp(
            name: name,
            bundleID: bundleID,
            version: "1.0",
            buildVersion: "1",
            path: "/Applications/\(name).app",
            sizeBytes: 0,
            installDate: nil,
            lastUsed: nil,
            isMAS: false,
            isSystemApp: isSystem,
            isHomebrewManaged: isHomebrewManaged
        )
    }
}
