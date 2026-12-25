import AppKit
import XCTest
import PareCore
@testable import PareApp

@MainActor
final class HomebrewManagerViewModelTests: XCTestCase {

    // MARK: - Fixtures

    private func makeFormula(
        name: String,
        desc: String = "",
        sizeBytes: Int64 = 0,
        installDate: Date? = nil
    ) -> BrewFormula {
        BrewFormula(
            name: name,
            desc: desc,
            version: "1.0",
            installedOnRequest: true,
            pinned: false,
            installDate: installDate,
            dependencies: [],
            sizeBytes: sizeBytes
        )
    }

    private func makeCask(token: String, apps: [String] = [], isOrphaned: Bool = false) -> BrewCask {
        BrewCask(
            token: token,
            version: "1.0",
            autoUpdates: false,
            installedAppNames: apps,
            installDate: nil,
            isOrphaned: isOrphaned
        )
    }

    private func makeOutdated(
        name: String,
        pinned: Bool = false,
        isAutoUpdate: Bool = false,
        isFormula: Bool = true
    ) -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: name,
            installedVersions: ["1.0"],
            currentVersion: "2.0",
            pinned: pinned,
            isAutoUpdate: isAutoUpdate,
            isFormula: isFormula
        )
    }

    private func makeCandidate(token: String, appName: String) -> MigrationCandidate {
        MigrationCandidate(caskToken: token, appName: appName, bundleID: nil, currentPath: "/Applications/\(appName).app")
    }

    // MARK: - Clean up

    /// "Clean up" promises to remove a record only; an app reinstalled since the list was read must stay.
    func testCleanUpNoticesAnAppThatCameBack() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("Returned-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        func cask(isOrphaned: Bool) -> BrewCask {
            BrewCask(
                token: "returned", version: "1.0", autoUpdates: false, installedAppNames: [app.lastPathComponent],
                installDate: nil, isOrphaned: isOrphaned, installedAppPaths: [app.path]
            )
        }
        let vm = HomebrewManagerViewModel()
        vm.uninstall(cask: cask(isOrphaned: true))
        let pending = try XCTUnwrap(vm.pendingConfirmation)
        XCTAssertFalse(pending.hasReturned(BrewTarget(token: "returned", isFormula: false)), "still gone")

        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)

        XCTAssertTrue(pending.hasReturned(BrewTarget(token: "returned", isFormula: false)))
        XCTAssertFalse(pending.hasReturned(BrewTarget(token: "other", isFormula: false)))
        XCTAssertFalse(cask(isOrphaned: false).hasReturned, "a plain uninstall is meant to remove the app")
    }

    // MARK: - LoadState

    func testLoadStateEquality() {
        XCTAssertEqual(LoadState.idle, .idle)
        XCTAssertEqual(LoadState.error("a"), .error("a"))
        XCTAssertNotEqual(LoadState.error("a"), .error("b"))
        XCTAssertNotEqual(LoadState.loading, .loaded)
    }

    // MARK: - Outdated partition

    func testBrewManagedVersusAutoUpdatePartition() {
        let vm = HomebrewManagerViewModel()
        let formula = makeOutdated(name: "wget")
        let managedCask = makeOutdated(name: "firefox", isAutoUpdate: false, isFormula: false)
        let autoCask = makeOutdated(name: "chrome", isAutoUpdate: true, isFormula: false)
        let autoFormulaLike = makeOutdated(name: "weird", isAutoUpdate: true, isFormula: true)
        vm.outdated = [formula, managedCask, autoCask, autoFormulaLike]

        XCTAssertEqual(vm.upgradeAllPackages.map(\.name), ["wget", "firefox", "weird"])
        XCTAssertEqual(vm.selfUpdatingPackages.map(\.name), ["chrome"])
    }

    // MARK: - Filtering & sorting

    func testFilteredFormulaeMatchesNameOrDescription() {
        let vm = HomebrewManagerViewModel()
        vm.formulae = [
            makeFormula(name: "wget", desc: "internet file retriever"),
            makeFormula(name: "jq", desc: "JSON processor"),
        ]

        vm.searchText = "json"
        XCTAssertEqual(vm.filteredFormulae.map(\.name), ["jq"])

        vm.searchText = "wge"
        XCTAssertEqual(vm.filteredFormulae.map(\.name), ["wget"])
    }

    func testFormulaDefaultSortIsSizeDescendingAndToggleFlips() {
        let vm = HomebrewManagerViewModel()
        vm.formulae = [
            makeFormula(name: "small", sizeBytes: 5),
            makeFormula(name: "big", sizeBytes: 500),
        ]

        XCTAssertEqual(vm.formulaSortField, .size)
        XCTAssertFalse(vm.formulaSortAscending)
        XCTAssertEqual(vm.filteredFormulae.map(\.name), ["big", "small"])

        vm.toggleFormulaSort(.size)
        XCTAssertTrue(vm.formulaSortAscending)
        XCTAssertEqual(vm.filteredFormulae.map(\.name), ["small", "big"])

        vm.toggleFormulaSort(.name)
        XCTAssertEqual(vm.formulaSortField, .name)
        XCTAssertTrue(vm.formulaSortAscending)
        XCTAssertEqual(vm.filteredFormulae.map(\.name), ["big", "small"])
    }

    func testFilteredCasksFloatsOrphansToTop() {
        let vm = HomebrewManagerViewModel()
        vm.casks = [
            makeCask(token: "alfred"),
            makeCask(token: "zoom", isOrphaned: true),
            makeCask(token: "beta-app"),
        ]

        XCTAssertEqual(vm.filteredCasks.map(\.token), ["zoom", "alfred", "beta-app"])
    }

    func testFilteredCasksSearchMatchesTokenAndAppNames() {
        let vm = HomebrewManagerViewModel()
        vm.casks = [
            makeCask(token: "visual-studio-code", apps: ["Visual Studio Code.app"]),
            makeCask(token: "iterm2", apps: ["iTerm.app"]),
        ]

        vm.searchText = "iterm"
        XCTAssertEqual(vm.filteredCasks.map(\.token), ["iterm2"])

        vm.searchText = "studio"
        XCTAssertEqual(vm.filteredCasks.map(\.token), ["visual-studio-code"])
    }

    func testFilteredOutdatedAndMigrationCandidatesRespectSearch() {
        let vm = HomebrewManagerViewModel()
        vm.outdated = [makeOutdated(name: "wget"), makeOutdated(name: "jq")]
        vm.migrationCandidates = [
            makeCandidate(token: "figma", appName: "Figma"),
            makeCandidate(token: "slack", appName: "Slack"),
        ]

        vm.searchText = "wg"
        XCTAssertEqual(vm.filteredOutdated.map(\.name), ["wget"])

        vm.searchText = "sla"
        XCTAssertEqual(vm.filteredMigrationCandidates.map(\.caskToken), ["slack"])
    }

    // MARK: - Selection

    func testToggleSelectionIsScopedToActiveTab() {
        let vm = HomebrewManagerViewModel()
        vm.formulae = [makeFormula(name: "wget")]
        vm.casks = [makeCask(token: "zoom")]

        vm.selectedTab = .formulae
        vm.toggleSelection(id: "wget")
        XCTAssertTrue(vm.isSelected("wget"))
        XCTAssertEqual(vm.selectedCount, 1)

        vm.selectedTab = .casks
        XCTAssertFalse(vm.isSelected("wget"), "Selection must not leak across tabs")
        XCTAssertEqual(vm.selectedCount, 0)

        vm.toggleSelection(id: "zoom")
        XCTAssertEqual(vm.selectedCount, 1)

        // Toggling again deselects.
        vm.toggleSelection(id: "zoom")
        XCTAssertEqual(vm.selectedCount, 0)
    }

    func testPinnedOutdatedPackagesCannotBeSelected() {
        let vm = HomebrewManagerViewModel()
        vm.outdated = [makeOutdated(name: "pinned-pkg", pinned: true), makeOutdated(name: "free-pkg")]
        vm.selectedTab = .outdated

        vm.toggleSelection(id: "pinned-pkg")
        XCTAssertFalse(vm.isSelected("pinned-pkg"))
        XCTAssertEqual(vm.selectedCount, 0)

        vm.toggleSelection(id: "free-pkg")
        XCTAssertTrue(vm.isSelected("free-pkg"))
    }

    func testSelectAllVisibleOnOutdatedSkipsPinnedAndActionableCountAgrees() {
        let vm = HomebrewManagerViewModel()
        vm.outdated = [
            makeOutdated(name: "a"),
            makeOutdated(name: "b", pinned: true),
            makeOutdated(name: "c"),
        ]
        vm.selectedTab = .outdated

        vm.selectAllVisible()
        XCTAssertEqual(vm.selectedCount, 2)
        XCTAssertEqual(vm.actionableSelectedCount, 2)
        XCTAssertFalse(vm.isSelected("b"))

        vm.clearSelection()
        XCTAssertEqual(vm.selectedCount, 0)
    }

    func testSelectAllVisibleHonorsSearchFilter() {
        let vm = HomebrewManagerViewModel()
        vm.formulae = [makeFormula(name: "wget"), makeFormula(name: "jq")]
        vm.selectedTab = .formulae
        vm.searchText = "wget"

        vm.selectAllVisible()

        XCTAssertTrue(vm.isSelected("wget"))
        XCTAssertFalse(vm.isSelected("jq"))
        XCTAssertEqual(vm.selectedCount, 1)
    }

    // MARK: - Confirmation flow

    func testRequestBulkActionBuildsPerItemConfirmation() {
        let vm = HomebrewManagerViewModel()
        vm.formulae = [makeFormula(name: "wget"), makeFormula(name: "jq")]
        vm.selectedTab = .formulae
        vm.selectAllVisible()

        vm.requestBulkAction()

        let pending = vm.pendingConfirmation
        XCTAssertNotNil(pending)
        XCTAssertEqual(pending?.action, .uninstallFormulae)
        XCTAssertEqual(Set(pending?.names ?? []), ["wget", "jq"])
        XCTAssertEqual(pending?.commands.count, 2)
        XCTAssertTrue(pending?.commands.allSatisfy { $0.contains("uninstall") } ?? false)

        vm.cancelConfirmation()
        XCTAssertNil(vm.pendingConfirmation)
    }

    func testEachUpgradeButtonTakesExactlyWhatItCounts() {
        let vm = HomebrewManagerViewModel()
        vm.outdated = [
            makeOutdated(name: "wget"),
            makeOutdated(name: "vlc", isFormula: false),
            makeOutdated(name: "held", pinned: true),
            makeOutdated(name: "auto-cask", isAutoUpdate: true, isFormula: false),
            makeOutdated(name: "auto-held", pinned: true, isAutoUpdate: true, isFormula: false),
        ]

        vm.requestUpgradeAll()
        XCTAssertEqual(vm.pendingConfirmation?.action, .upgradePackages)
        XCTAssertEqual(vm.pendingConfirmation?.names, vm.upgradeAllPackages.map(\.name))
        XCTAssertEqual(vm.pendingConfirmation?.commands, [["upgrade", "--formula", "wget"], ["upgrade", "--cask", "vlc"]])

        vm.requestUpgradeSelfUpdating()
        XCTAssertEqual(vm.pendingConfirmation?.names, vm.selfUpdatingPackages.map(\.name))
        XCTAssertEqual(vm.pendingConfirmation?.commands, [["upgrade", "--cask", "auto-cask"]])
    }

    func testOnlyCaskUpgradesWarnAboutOpenApps() {
        let vm = HomebrewManagerViewModel()

        vm.upgrade(package: makeOutdated(name: "wget"))
        XCTAssertEqual(vm.pendingConfirmation?.warnings, [])

        vm.upgrade(package: makeOutdated(name: "vlc", isFormula: false))
        XCTAssertEqual(vm.pendingConfirmation?.warnings, ["Homebrew may quit open apps. Save your work first."])
    }

    func testOnlyFormulaUpgradesSayThatRelatedPackagesMayFollow() {
        let vm = HomebrewManagerViewModel()

        vm.upgrade(package: makeOutdated(name: "wget"))
        XCTAssertEqual(vm.pendingConfirmation?.facts, ["Homebrew may also upgrade related packages."])

        vm.upgrade(package: makeOutdated(name: "vlc", isFormula: false))
        XCTAssertEqual(vm.pendingConfirmation?.facts, [])
    }

    func testUninstallSaysItSkipsTheTrash() {
        let vm = HomebrewManagerViewModel()
        let permanent = ["Skips the Trash. Can't be undone."]

        vm.uninstall(formula: makeFormula(name: "wget"))
        XCTAssertEqual(vm.pendingConfirmation?.warnings, permanent)

        vm.uninstall(cask: makeCask(token: "vlc"))
        XCTAssertEqual(vm.pendingConfirmation?.warnings, permanent)
        XCTAssertEqual(vm.pendingConfirmation?.facts, ["Also removes their apps."])

        vm.casks = [makeCask(token: "vlc"), makeCask(token: "gone", isOrphaned: true)]
        vm.selectedTab = .casks
        vm.selectAllVisible()
        vm.requestBulkAction()
        XCTAssertEqual(vm.pendingConfirmation?.warnings, permanent, "one real app is enough")

        vm.uninstall(cask: makeCask(token: "gone", isOrphaned: true))
        XCTAssertEqual(vm.pendingConfirmation?.warnings, [], "only the record goes")
    }

    private struct FixedRunningApps: RunningAppsProviding {
        let apps: [RunningApp]
        func runningApps() -> [RunningApp] { apps }
    }

    private func makeGoneCask(launchItems: Bool = false, loginItems: Bool = false, signals: Bool = false) -> BrewCask {
        BrewCask(
            token: "paint", version: "1.0", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil, isOrphaned: true,
            installedAppPaths: ["/Applications/Gone-\(UUID().uuidString).app"], removesLaunchItems: launchItems,
            removesLoginItems: loginItems, closedAppIDs: ["com.example.paint"], sendsSignals: signals
        )
    }

    func testCleanUpNamesEverythingThatGoes() {
        let vm = HomebrewManagerViewModel()
        let permanent = "Skips the Trash. Can't be undone.", quits = "Homebrew may quit open apps. Save your work first."
        let cases: [(BrewCask, String, [String])] = [
            (makeGoneCask(), "Removes only Homebrew's record. The app is gone already.", []),
            (makeGoneCask(loginItems: true), "Removes Homebrew's record and the app's login item. The app is gone already.", []),
            (makeGoneCask(signals: true), "The app is gone already.", [permanent, quits]),
            (makeGoneCask(loginItems: true, signals: true), "The app is gone already. Also removes its background items.", [permanent, quits]),
            (makeGoneCask(launchItems: true), "The app is gone already. Also removes its background items.", [permanent, quits]),
        ]
        for (cask, fact, warnings) in cases {
            vm.uninstall(cask: cask)
            XCTAssertEqual(vm.pendingConfirmation?.facts, [fact])
            XCTAssertEqual(vm.pendingConfirmation?.warnings, warnings, fact)
        }
    }

    func testAppsNamesTheLoginItemThatGoesToo() {
        XCTAssertEqual(HomebrewRecordStep.removable(token: "paint").text, "Homebrew still lists this app.")
        XCTAssertEqual(
            HomebrewRecordStep.removable(token: "paint", removesLoginItem: true).text,
            "Homebrew still lists this app. Removing it also removes its login item."
        )
    }

    /// The app is "gone" from its place, but a copy elsewhere is open.
    func testCleanUpLeavesARunningCopyAlone() async throws {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.info(casks: ["paint"])
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return ScriptedBrew.ok("")
            }
        }
        let open = FixedRunningApps(apps: [RunningApp(bundleIdentifier: "com.example.paint", name: "Paint")])
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity(), runningApps: open)

        vm.uninstall(cask: makeGoneCask())
        vm.confirmPendingOperation()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(vm.operationSummary, ["Nothing was uninstalled.", "Quit Paint first."])
        XCTAssertFalse(brew.commands.contains { $0.first == "uninstall" })
    }

    func testAPasswordFailureOffersOnlyWhatIsLeftForTerminal() async throws {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.info(casks: ["vlc", "pkg-cask"])
            case "outdated": return ScriptedBrew.outdated(casks: ["pkg-cask"])
            default:
                return ProcessResult(
                    standardOutput: "==> Upgrading 2 outdated packages:",
                    standardError: """
                    sudo: a terminal is required to read the password; either use the -S option to read from standard input or configure an askpass helper
                    sudo: a password is required
                    """,
                    exitCode: 1
                )
            }
        }
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity())
        vm.outdated = [makeOutdated(name: "vlc", isFormula: false), makeOutdated(name: "pkg-cask", isFormula: false)]

        vm.requestUpgradeAll()
        vm.confirmPendingOperation()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(vm.passwordCommands, ["brew upgrade --cask pkg-cask"])
    }

    /// The bug this guards: brew exits 0, upgrades nothing, and Pare called it a success.
    func testUpgradeReportsWhatHomebrewStillCallsOutdated() async throws {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.emptyInfo
            case "outdated": return ScriptedBrew.outdated(casks: ["vlc"])
            default: return ScriptedBrew.ok("Warning: Not upgrading vlc, the latest version is already installed")
            }
        }
        let vm = HomebrewManagerViewModel(runner: brew.runner)
        vm.outdated = [makeOutdated(name: "wget"), makeOutdated(name: "vlc", isFormula: false)]

        vm.requestUpgradeAll()
        vm.confirmPendingOperation()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(vm.operationSummary, ["Upgraded 1 of 2.", "Not upgraded: vlc."])
        XCTAssertEqual(vm.outdated.map(\.name), ["vlc"], "the list shows what is left")
        XCTAssertEqual(brew.commands.filter { $0.first == "upgrade" }, [["upgrade", "--formula", "wget"], ["upgrade", "--cask", "vlc"]])
    }

    /// brew exits 0, no longer calls the cask outdated, and its app is gone.
    func testAnUpgradeThatLostItsAppOffersTheWayBack() async throws {
        let app = "/Applications/Lost-\(UUID().uuidString).app"
        let sudo = "sudo: a password is required"
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info":
                return ScriptedBrew.ok("""
                {"formulae": [], "casks": [{"token": "lost", "version": "2.0", "installed": "2.0", "auto_updates": true,
                  "artifacts": [{"app": ["Lost.app"], "target": "\(app)"}]}]}
                """)
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return ScriptedBrew.ok(sudo)
            }
        }
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity())

        vm.upgrade(package: makeOutdated(name: "lost", isFormula: false))
        vm.confirmPendingOperation()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(vm.operationSummary, ["Nothing was upgraded."])
        XCTAssertEqual(vm.repairs.map(\.token), ["lost"])
        XCTAssertEqual(vm.repairs.map(\.text), ["\((app as NSString).lastPathComponent) is missing."])
        XCTAssertEqual(vm.passwordCommands, [], "upgrading again can't work while the app is missing")

        vm.dismissOperation()
        XCTAssertTrue(vm.repairs.isEmpty)
    }

    // MARK: - Refresh

    private func makeRefreshModel(
        timeout: TimeInterval = 60, update: @escaping @Sendable () -> ProcessResult?
    ) -> (vm: HomebrewManagerViewModel, brew: ScriptedBrew) {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.emptyInfo
            case "outdated": return ScriptedBrew.outdated(casks: ["vlc"])
            default: return update()
            }
        }
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("NoBrewCache-\(UUID().uuidString)")
        let updater = BrewCatalogUpdater(runner: brew.runner, cacheDirectory: empty, timeoutSeconds: timeout)
        return (HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity(), updater: updater), brew)
    }

    func testOnlyRefreshRunsBrewUpdate() async throws {
        let (vm, brew) = makeRefreshModel { ScriptedBrew.ok("Already up-to-date.") }

        vm.load()
        try await waitUntil { vm.loadState == .loaded }
        XCTAssertFalse(brew.commands.contains(["update"]))

        vm.refresh()
        XCTAssertTrue(vm.isUpdatingList)
        vm.requestUpgradeAll()
        XCTAssertNil(vm.pendingConfirmation, "nothing may start during the update")
        try await waitUntil { !vm.isUpdatingList && vm.loadState == .loaded }

        XCTAssertEqual(brew.commands.filter { $0 == ["update"] }.count, 1)
        XCTAssertNil(vm.reloadError)
        XCTAssertEqual(vm.outdated.map(\.name), ["vlc"])
    }

    func testAFailedUpdateShowsTheOldListAndSaysSo() async throws {
        let failed: @Sendable () -> ProcessResult? = {
            ProcessResult(standardOutput: "", standardError: "Error: Fetching /opt/homebrew failed!", exitCode: 1)
        }
        let cases: [(update: @Sendable () -> ProcessResult?, timeout: TimeInterval, stop: Bool, expected: String)] = [
            (failed, 60, false, "Could not update Homebrew. Showing the old list."),
            ({ nil }, 0.2, false, "The update took too long. Showing the old list."),
            ({ nil }, 60, true, "Update stopped. Showing the old list."),
        ]
        for testCase in cases {
            let (vm, brew) = makeRefreshModel(timeout: testCase.timeout, update: testCase.update)

            vm.refresh()
            if testCase.stop {
                try await waitUntil { brew.commands.contains(["update"]) }
                vm.stopRefresh()
            }
            try await waitUntil { !vm.isUpdatingList && vm.loadState == .loaded }

            XCTAssertEqual(vm.reloadError, testCase.expected)
            XCTAssertEqual(vm.outdated.map(\.name), ["vlc"], testCase.expected)
        }
    }

    func testOldListTextNamesTheDate() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertTrue(HomebrewManagerViewModel.oldListText(date: date).hasPrefix("Showing the list from "))
        XCTAssertTrue(HomebrewManagerViewModel.oldListText(date: date).contains("2023"))
    }

    // MARK: - Adopt

    /// The button waits for Homebrew's answer, and an app it can't confirm is never adopted.
    func testAdoptWaitsForTheCheckAndDropsSkippedApps() async throws {
        let brew = ScriptedBrew { $0 == ["--version"] ? ScriptedBrew.version : ScriptedBrew.emptyInfo }
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity())

        vm.migrate(candidate: makeCandidate(token: "vlc", appName: "VLC"))
        XCTAssertEqual(vm.pendingConfirmation?.isChecking, true)
        XCTAssertEqual(vm.pendingConfirmation?.canConfirm, false)
        try await waitUntil { vm.pendingConfirmation?.isChecking == false }

        XCTAssertEqual(vm.pendingConfirmation?.verdicts, ["vlc": .skipped])
        XCTAssertEqual(vm.pendingConfirmation?.commands, [])
        vm.confirmPendingOperation()
        XCTAssertNotNil(vm.pendingConfirmation, "nothing to confirm")
        XCTAssertFalse(brew.commands.contains { $0.first == "install" })
    }

    // MARK: - Stop

    /// `first` finishes, `second` hangs until it is stopped, `third` must never start.
    func testStopEndsTheBatchReportsAndReloads() async throws {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.info(casks: ["first", "second", "third"])
            case "outdated": return ScriptedBrew.outdated(casks: ["second", "third"])
            default: return arguments.contains("second") ? nil : ScriptedBrew.ok("==> Upgrading")
            }
        }
        let activity = HomebrewActivity()
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: activity)
        vm.outdated = ["first", "second", "third"].map { makeOutdated(name: $0, isFormula: false) }
        vm.selectedTab = .outdated
        vm.selectAllVisible()

        vm.requestBulkAction()
        vm.confirmPendingOperation()
        try await waitUntil { brew.commands.contains(["upgrade", "--cask", "second"]) }
        XCTAssertTrue(vm.canStopOperation)
        XCTAssertTrue(activity.isChanging)
        vm.dismissOperation()
        XCTAssertTrue(vm.showOperationSheet, "a running operation can't be dismissed")

        vm.stopOperation()
        XCTAssertFalse(vm.canStopOperation)
        try await waitUntil { !vm.isOperationRunning }

        XCTAssertEqual(vm.operationSummary, ["Stopped. Upgraded 1 of 3.", "Not upgraded: second, third."])
        guard case .stopped = vm.operationState else { return XCTFail("\(vm.operationState)") }
        XCTAssertFalse(brew.commands.contains(["upgrade", "--cask", "third"]))
        XCTAssertEqual(vm.outdated.map(\.name), ["second", "third"])
        XCTAssertFalse(activity.isChanging)
    }

    @MainActor
    private final class Answers {
        var values: [Bool] = []
    }

    func testQuittingWhileHomebrewWorksAsksStopsAndWaits() async throws {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.emptyInfo
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return nil
            }
        }
        let activity = HomebrewActivity()
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: activity)
        let answers = Answers()
        func reply(stop: Bool) -> NSApplication.TerminateReply {
            HomebrewQuitGuard(activity: activity, confirmStop: { stop }, confirmLeavingItRunning: { false }).reply { answers.values.append($0) }
        }
        XCTAssertEqual(reply(stop: false), .terminateNow, "nothing runs, nothing to ask")

        vm.uninstall(formula: makeFormula(name: "wget"))
        vm.confirmPendingOperation()
        try await waitUntil { brew.commands.contains(["uninstall", "wget"]) }

        XCTAssertEqual(reply(stop: false), .terminateCancel)
        XCTAssertTrue(activity.isChanging, "Keep Working must not stop anything")
        XCTAssertEqual(reply(stop: true), .terminateLater)
        try await waitUntil { !answers.values.isEmpty }
        XCTAssertEqual(answers.values, [true])
        XCTAssertFalse(activity.isChanging)
    }

    /// Quitting would leave the user's only copy of the app in Pare's own folder.
    func testPareDoesNotQuitWhileItHoldsAnApp() async throws {
        for holdsApp in [true, false] {
            let activity = HomebrewActivity()
            _ = activity.beginOperation(holdsApp: holdsApp) {}
            let answers = Answers(), explained = Answers()

            let reply = HomebrewQuitGuard(
                activity: activity, stopTimeoutSeconds: 0.1, confirmStop: { true },
                explainAppIsHeld: { explained.values.append(true) }, confirmLeavingItRunning: { true }
            ).reply { answers.values.append($0) }
            try await waitUntil { !answers.values.isEmpty }

            XCTAssertEqual(reply, .terminateLater)
            XCTAssertEqual(answers.values, [!holdsApp], "Quit Anyway is only for work Homebrew can end alone")
            XCTAssertEqual(explained.values.count, holdsApp ? 1 : 0)
        }
    }

    func testStrandedAppTitleNamesEveryApp() {
        let apps = ["/x/0/Paint.app", "/x/1/Draw.app"].map { URL(fileURLWithPath: $0) }

        XCTAssertEqual(StrandedAppNotice.title(for: apps), "Pare still has a copy of Paint.app, Draw.app")
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func testRequestUpgradeAllWithNothingOutdatedDoesNothing() {
        let vm = HomebrewManagerViewModel()
        vm.outdated = []
        vm.requestUpgradeAll()
        XCTAssertNil(vm.pendingConfirmation)
    }

    func testUpgradeSinglePinnedPackageIsRefused() {
        let vm = HomebrewManagerViewModel()
        vm.upgrade(package: makeOutdated(name: "pinned", pinned: true))
        XCTAssertNil(vm.pendingConfirmation)

        vm.upgrade(package: makeOutdated(name: "free"))
        XCTAssertNotNil(vm.pendingConfirmation)
        XCTAssertEqual(vm.pendingConfirmation?.names, ["free"])
    }

    // MARK: - Leave Homebrew flow

    func testLeaveSaysWhatHomebrewDoesBesidesLettingGo() {
        func note(launch: Bool = false, items: Bool = false, closes: [String] = []) -> String? {
            LeaveHomebrewConfirmSheet.sideEffect(of: BrewCask(
                token: "paint", version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
                removesLaunchItems: launch, removesLoginItems: items, closedAppIDs: closes
            ))
        }
        XCTAssertNil(note())
        XCTAssertEqual(note(launch: true), "Homebrew removes the app's background items.")
        XCTAssertEqual(note(items: true), "Homebrew removes the app's background items.")
        XCTAssertEqual(note(closes: ["com.example.paint"]), "Homebrew may quit open apps.")
        XCTAssertEqual(
            note(launch: true, closes: ["com.example.paint"]), "Homebrew may quit open apps, and removes background items."
        )
    }

    func testNoHomebrewOperationStartsWhileATaskIsInProgress() async throws {
        let brew = ScriptedBrew { _ in ScriptedBrew.ok("") }
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity())
        vm.uninstall(formula: makeFormula(name: "wget"))
        XCTAssertNotNil(vm.pendingConfirmation)
        // The task starts while the confirmation is open.
        vm.busyCheck = { "Uninstalling Tidepool" }

        vm.confirmPendingOperation()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNotNil(vm.pendingConfirmation, "The confirmation stays, with its button off")
        XCTAssertFalse(vm.isOperationRunning)

        vm.cancelConfirmation()
        vm.requestLeaveHomebrew(cask: makeCask(token: "zoom"))
        vm.confirmLeaveHomebrew()
        XCTAssertEqual(vm.leaveConfirmCask?.token, "zoom")
        XCTAssertFalse(vm.isOperationRunning)
        XCTAssertTrue(brew.commands.isEmpty)
    }

    func testAnOperationThatMeetsATaskAtItsStartSaysWhyAndRunsNothing() async throws {
        let vm = HomebrewManagerViewModel(runner: ScriptedBrew { _ in ScriptedBrew.ok("") }.runner, activity: HomebrewActivity())
        let ran = CallCounter()
        vm.busyCheck = { "Uninstalling Tidepool" }

        vm.startOperation(label: "Adopt Apps…") { ran.add() }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(ran.value, 0)
        XCTAssertFalse(vm.isOperationRunning)
        guard case .failed(let message) = vm.operationState else { return XCTFail("expected a refusal, got \(vm.operationState)") }
        XCTAssertEqual(message, "Waiting for “Uninstalling Tidepool”.")
    }

    func testARunningBrewCleanupShowsInTheViewModel() async throws {
        let vm = HomebrewManagerViewModel(runner: ScriptedBrew { _ in ScriptedBrew.ok("") }.runner, activity: HomebrewActivity())
        // Never answers, so the cleanup runs until it is stopped.
        let model = vm.makeCleanupModel(action: BrewCleanupAction(runner: ScriptedBrew { _ in nil }.runner))
        XCTAssertFalse(vm.isCleaningUp)

        model.startCleanUp()
        try await UninstallTestKit.waitUntil { vm.isCleaningUp }
        model.cancelCleanUp()
        try await UninstallTestKit.waitUntil { !vm.isCleaningUp }
    }

    func testBrewCleanupWaitsForATask() async {
        let brew = ScriptedBrew { _ in ScriptedBrew.ok("") }
        let model = HomebrewCleanupModel(action: BrewCleanupAction(runner: brew.runner), busyCheck: { "Uninstalling Tidepool" })

        model.startCleanUp()
        await model.cleanUp()

        XCTAssertEqual(model.phase, .previewing)
        XCTAssertTrue(brew.commands.isEmpty)
    }

    func testLeaveHomebrewRequestAndCancelResetState() {
        let vm = HomebrewManagerViewModel()
        let cask = makeCask(token: "zoom")

        vm.requestLeaveHomebrew(cask: cask)
        XCTAssertEqual(vm.leaveConfirmCask?.token, "zoom")
        XCTAssertFalse(vm.leaveQuitsApp)

        vm.leaveQuitsApp = true
        vm.cancelLeaveHomebrew()
        XCTAssertNil(vm.leaveConfirmCask)
        XCTAssertFalse(vm.leaveQuitsApp)
    }

    private struct StubbornApp: OpenAppQuitting {
        func quit(_ pids: [Int32], ofAppAt path: String) async -> OpenAppQuitResult { .stillRunning([ProcessID(pid: 10, startMicros: 1)]) }
        func forceQuit(_ ids: [ProcessID], ofAppAt path: String) async -> Bool { false }
    }

    /// Leaves with the box ticked, up to the second question.
    private func makeLeaveWaitingForAnAnswer(activity: HomebrewActivity) async throws -> HomebrewManagerViewModel {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("LeaveAsk-\(UUID().uuidString)/Paint.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let open = FixedRunningApps(apps: [RunningApp(bundleIdentifier: nil, name: "Paint", bundleURL: app, processID: 10)])
        let vm = HomebrewManagerViewModel(
            runner: ScriptedBrew { _ in ScriptedBrew.ok("") }.runner, activity: activity,
            makeLeaver: {
                CaskLeaveHomebrew(
                    applicationSearchPaths: [], fileManager: .default, uninstall: { _ in XCTFail("nothing may be uninstalled") },
                    runningApps: open, quitter: StubbornApp()
                )
            }
        )
        vm.requestLeaveHomebrew(cask: BrewCask(
            token: "paint", version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            installedAppPaths: [app.path], canLeaveHomebrew: true
        ))
        vm.leaveQuitsApp = true
        vm.confirmLeaveHomebrew()
        try await waitUntil { vm.forceQuitQuestion != nil }
        XCTAssertEqual(vm.forceQuitQuestion?.title, "Paint didn't quit")
        XCTAssertEqual(vm.forceQuitQuestion?.message, "Force quit it? Unsaved changes will be lost.")
        return vm
    }

    func testTheSecondQuestionDecidesTheLeave() async throws {
        for isConfirmed in [false, true] {
            let vm = try await makeLeaveWaitingForAnAnswer(activity: HomebrewActivity())

            vm.answerForceQuit(isConfirmed)
            try await waitUntil { !vm.isOperationRunning }

            XCTAssertNil(vm.forceQuitQuestion)
            switch vm.operationState {
            case .stopped where !isConfirmed: XCTAssertEqual(vm.operationSummary, ["Paint is still open. Nothing was changed."])
            case .failed(let message) where isConfirmed: XCTAssertEqual(message, "Paint is still open. Nothing was changed.")
            default: XCTFail("\(isConfirmed): \(vm.operationState)")
            }
        }
    }

    /// Quitting Pare stops the leave while the question is still open.
    func testStoppingAnswersTheSecondQuestionWithNo() async throws {
        let activity = HomebrewActivity()
        let vm = try await makeLeaveWaitingForAnAnswer(activity: activity)

        activity.stopAll()
        try await waitUntil { !vm.isOperationRunning && !activity.isChanging }

        XCTAssertNil(vm.forceQuitQuestion)
        XCTAssertEqual(vm.operationSummary, ["Stopped. The app stays installed."])
        XCTAssertFalse(activity.isChanging)
    }
}
