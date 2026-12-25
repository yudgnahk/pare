import Combine
import XCTest
import PareCore
@testable import PareApp

/// The Review of a Homebrew uninstall on the task screen: its status, its words, and what Confirm runs.
@MainActor
final class BrewTaskTests: XCTestCase {
    private typealias ReviewText = BrewUninstallReviewText
    private typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    // MARK: - Fixtures

    private struct NoRunningApps: RunningAppsProviding {
        func runningApps() -> [RunningApp] { [] }
    }

    private func formula(_ name: String) -> BrewFormula {
        BrewFormula(name: name, desc: "", version: "1.0", installedOnRequest: true, pinned: false, installDate: nil, dependencies: [])
    }

    /// `known` means the receipt showed that apps are all the cask deletes.
    private func cask(
        _ token: String, app: String? = "Paint", known: Bool = false, gone: Bool = false, launchItems: Bool = false,
        loginItems: Bool = false, signals: Bool = false, closes: [String] = [], leftovers: Set<String> = []
    ) -> BrewCask {
        BrewCask(
            token: token, version: "1.0", autoUpdates: false, installedAppNames: app.map { ["\($0).app"] } ?? [],
            installDate: nil, isOrphaned: gone,
            installedAppPaths: app.map { ["/nonexistent/pare-fixture/Applications/\($0).app"] } ?? [],
            canLeaveHomebrew: known && !gone, removesLaunchItems: launchItems, removesLoginItems: loginItems,
            closedAppIDs: closes, sendsSignals: signals, upgradeLeftovers: leftovers
        )
    }

    private func outdated(_ name: String, isFormula: Bool) -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: name, installedVersions: ["1.0"], currentVersion: "2.0", pinned: false, isAutoUpdate: false, isFormula: isFormula
        )
    }

    private func pending(_ casks: [BrewCask]) -> Pending {
        Pending(action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks)
    }

    private func text(_ casks: BrewCask...) throws -> ReviewText {
        try XCTUnwrap(ReviewText(pending(casks)))
    }

    private func review(_ label: String) -> TaskStatus {
        TaskStatus(destination: .homebrew, kind: .brewBatch, phase: .review, label: label)
    }

    private func scriptedModel() -> (HomebrewManagerViewModel, ScriptedBrew) {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.emptyInfo
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return ScriptedBrew.ok("")
            }
        }
        let model = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity(), runningApps: NoRunningApps())
        return (model, brew)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition())
    }

    // MARK: - Status

    func testOnlyAnUninstallOrARecordRemovalIsATask() {
        let vm = HomebrewManagerViewModel()
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }

        vm.uninstall(formula: formula("wget"))
        vm.leaveTask()
        vm.uninstall(cask: cask("paint"))
        vm.leaveTask()
        vm.uninstall(cask: cask("paint", gone: true))
        vm.leaveTask()

        XCTAssertEqual(seen, [
            nil, review("Uninstall wget"), nil, review("Uninstall Paint from Homebrew"), nil,
            review("Remove Paint from Homebrew"), nil,
        ])
        XCTAssertNil(vm.pendingConfirmation)
        subscription.cancel()
    }

    /// Upgrades belong to the updates task; adopt and leave get their screens later.
    func testUpgradeAdoptAndLeaveGiveNoStatus() {
        let vm = HomebrewManagerViewModel()
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }

        vm.outdated = [outdated("wget", isFormula: true), outdated("paint", isFormula: false)]
        vm.requestUpgradeAll()
        XCTAssertEqual(vm.pendingConfirmation?.action, .upgradePackages)
        XCTAssertNotNil(vm.sheetConfirmation, "An upgrade keeps its sheet")
        vm.leaveTask()
        XCTAssertNotNil(vm.pendingConfirmation, "The sheet is not the task's to close")
        vm.cancelConfirmation()

        vm.requestLeaveHomebrew(cask: cask("paint", known: true))
        XCTAssertEqual(vm.leaveConfirmCask?.token, "paint")
        vm.cancelLeaveHomebrew()

        let candidate = MigrationCandidate(caskToken: "paint", appName: "Paint", bundleID: nil, currentPath: "/Applications/Paint.app")
        XCTAssertNil(BrewTaskText.status(pending: Pending(adopting: [candidate])))
        XCTAssertNil(BrewTaskText.status(pending: nil))
        XCTAssertEqual(seen, [nil])
        subscription.cancel()
    }

    func testAnUninstallHasNoSheet() {
        let vm = HomebrewManagerViewModel()
        vm.uninstall(cask: cask("paint"))

        XCTAssertNil(vm.sheetConfirmation)
        // A sheet binding that closes must not cancel the Review.
        vm.sheetConfirmation = nil
        XCTAssertNotNil(vm.pendingConfirmation)
    }

    // MARK: - Confirm

    func testConfirmNeedsItsClickAndRunsTheCommandsItShowed() async throws {
        let (vm, brew) = scriptedModel()
        vm.formulae = [formula("wget"), formula("jq")]
        vm.selectedTab = .formulae
        vm.selectAllVisible()
        vm.requestBulkAction()
        let shown = try XCTUnwrap(vm.pendingConfirmation).commands
        XCTAssertEqual(shown, [["uninstall", "wget"], ["uninstall", "jq"]])

        vm.refreshReview()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(brew.commands.isEmpty, "A Review runs nothing")
        XCTAssertEqual(vm.pendingConfirmation?.commands, shown, "The targets stay as agreed")

        vm.confirmPendingOperation()
        XCTAssertNil(vm.pendingConfirmation)
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(brew.commands.filter { $0.first == "uninstall" }, shown)
        XCTAssertFalse(brew.commands.contains { $0.contains("--zap") })
    }

    func testACaskUninstallRunsTheOneCommandItShowed() async throws {
        let (vm, brew) = scriptedModel()
        vm.uninstall(cask: cask("paint", known: true))
        let shown = try XCTUnwrap(vm.pendingConfirmation).commands
        XCTAssertEqual(shown, [["uninstall", "--cask", "paint"]])

        vm.confirmPendingOperation()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(brew.commands.filter { $0.first == "uninstall" }, shown)
        XCTAssertFalse(brew.commands.contains { $0.contains("--zap") })
    }

    func testThePrimaryIsDestructiveSoReturnDoesNothing() throws {
        let shown = try text(cask("paint", closes: ["com.example.paint"]))
        let footer = BrewTaskText.footer(shown, canConfirm: true, waitingFor: nil, confirm: {})

        XCTAssertEqual(footer.primary?.title, "Uninstall Casks")
        XCTAssertEqual(footer.primary?.isDestructive, true)
        XCTAssertEqual(footer.primary?.isEnabled, true)
        XCTAssertEqual(footer.warnings, [ReviewText.permanent, ReviewText.quitWarning])
        let keys = TaskKeyPlan.plan(phase: .review, primary: footer.primary, hasQuestion: false, contentClaimsKeys: false)
        XCTAssertEqual(keys, TaskKeyPlan(escape: .leave, enter: .nothing))

        let waiting = BrewTaskText.footer(shown, canConfirm: true, waitingFor: "Uninstalling Tidepool", confirm: {})
        XCTAssertEqual(waiting.primary?.isEnabled, false)
        XCTAssertEqual(waiting.note, "Waiting for “Uninstalling Tidepool”.")
    }

    // MARK: - A second request

    func testASecondRequestIsRefusedAndSaysWhy() async {
        let (vm, brew) = scriptedModel()
        var said: [String] = []
        vm.onRefusedRequest = { said.append($0) }
        vm.outdated = [outdated("wget", isFormula: true)]
        vm.uninstall(cask: cask("paint"))
        let first = vm.pendingConfirmation?.id
        let reason = "Finish “Uninstall Paint from Homebrew” first."

        vm.uninstall(formula: formula("wget"))
        vm.requestUpgradeAll()
        vm.requestLeaveHomebrew(cask: cask("other", known: true))

        XCTAssertEqual(vm.pendingConfirmation?.id, first, "The waiting Review is never replaced")
        XCTAssertNil(vm.leaveConfirmCask)
        XCTAssertEqual(said, [reason, reason, reason])

        let app = InstalledApp(
            name: "Paint", bundleID: "com.example.paint", version: "1.0", buildVersion: "1", path: "/nonexistent/Paint.app",
            sizeBytes: 1, installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, isHomebrewManaged: true
        )
        guard case .reviewWaiting = await vm.answer(forUpdateOf: app) else { return XCTFail("expected a refusal") }
        XCTAssertEqual(said.count, 4)
        XCTAssertTrue(brew.commands.isEmpty)
    }

    func testTheShellShowsTheRefusalWithAWayToTheReview() {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.uninstall(cask: SnapshotFixtures.brewCasks[1])
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.brewBatch))
        XCTAssertNil(store.tasks.notice)

        store.homebrew.uninstall(formula: store.homebrew.formulae[0])

        XCTAssertEqual(store.tasks.notice?.text, "Finish “Uninstall VLC from Homebrew” first.")
        XCTAssertEqual(store.tasks.notice?.action?.title, "Show")
        var revealed: [AppDestination] = []
        let subscription = store.tasks.revealRequests.sink { revealed.append($0) }
        store.tasks.notice?.action?.run()
        XCTAssertEqual(revealed, [.homebrew])
        XCTAssertNil(store.tasks.notice)
        subscription.cancel()

        store.tasks.leaveTask(in: .homebrew)
        XCTAssertNil(store.homebrew.pendingConfirmation)
        XCTAssertNil(store.tasks.route(for: .homebrew))
    }

    // MARK: - Busy gate

    func testAReviewStopsNothingAndARunWithASheetStillCountsAsOutsideWork() {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.uninstall(cask: SnapshotFixtures.brewCasks[1])
        XCTAssertNil(store.cleanup.busyCheck())
        XCTAssertNil(store.apps.busyCheck())
        XCTAssertNil(store.homebrew.busyCheck())

        store.homebrew.cancelConfirmation()
        store.homebrew.applySnapshotOperation(.running(label: "Uninstall Casks…"), log: [])

        XCTAssertEqual(store.apps.busyCheck(), "Uninstall Casks")
        XCTAssertNil(store.homebrew.busyCheck(), "Homebrew never waits for itself")
        XCTAssertNil(store.tasks.running, "A run behind the operation sheet is not a task")
        XCTAssertNil(store.tasks.route(for: .homebrew))
    }

    // MARK: - Coming back

    func testComingBackNoticesAnAppThatReturned() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("Returned-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let gone = BrewCask(
            token: "paint", version: "1.0", autoUpdates: false, installedAppNames: ["Paint.app"],
            installDate: nil, isOrphaned: true, installedAppPaths: [app.path]
        )
        let vm = HomebrewManagerViewModel()
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }
        vm.uninstall(cask: gone)
        let first = vm.pendingConfirmation?.id

        vm.refreshReview()
        XCTAssertEqual(seen, [nil, review("Remove Paint from Homebrew")], "Nothing changed, so nothing is sent")

        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        vm.refreshReview()

        XCTAssertEqual(seen.last ?? nil, review("Uninstall Paint from Homebrew"))
        XCTAssertEqual(vm.pendingConfirmation?.id, first)
        let shown = try XCTUnwrap(vm.pendingConfirmation.flatMap { ReviewText($0) })
        XCTAssertEqual(shown.warnings, [ReviewText.permanent])
        XCTAssertEqual(shown.casks.first?.removed.first, ReviewText.Line(title: "The app", detail: app.path))
        subscription.cancel()
    }

    func testAReloadWaitsForTheReview() {
        let vm = SnapshotFixtures.makeHomebrewModel()
        vm.selectedTab = .casks
        vm.toggleSelection(id: "vlc")
        vm.requestBulkAction()
        vm.markStale()

        vm.loadIfNeeded()

        XCTAssertEqual(vm.loadState, .loaded, "A reload would clear the ticks the Review came from")
        XCTAssertTrue(vm.isSelected("vlc"))
        XCTAssertTrue(vm.needsReload)
    }

    // MARK: - Words

    func testRecordOnlyHasItsOwnWordsAndNoWarning() throws {
        let plain = try text(cask("paint", gone: true))
        XCTAssertEqual(plain.title, "Remove Paint from Homebrew")
        XCTAssertEqual(plain.facts, "The app is gone already.")
        XCTAssertEqual(plain.primaryTitle, "Remove Record")
        XCTAssertEqual(plain.warnings, [])
        XCTAssertEqual(plain.casks.map(\.removedTitle), ["Homebrew's record"])
        XCTAssertEqual(plain.casks.map(\.removedDetail), ["Nothing else is removed."])
        XCTAssertEqual(plain.casks.flatMap(\.removed), [])
        XCTAssertEqual(plain.casks.flatMap(\.stays), [])

        let loginItem = try text(cask("paint", gone: true, loginItems: true))
        XCTAssertEqual(loginItem.casks.map(\.removedTitle), ["Homebrew's record and the app's login item"])
        XCTAssertEqual(loginItem.warnings, [])

        let two = try text(cask("paint", gone: true), cask("draw", app: "Draw", gone: true))
        XCTAssertEqual(two.title, "Remove 2 records from Homebrew")
        XCTAssertEqual(two.facts, "The apps are gone already.")
        XCTAssertEqual(two.primaryTitle, "Remove Records")
        XCTAssertEqual(two.casks.map(\.summary), Array(repeating: "Homebrew's record. The app is gone already.", count: 2))
    }

    func testAnUninstallNamesWhatGoesAndWhatStays() throws {
        let known = try text(cask("paint", known: true, loginItems: true, closes: ["com.example.paint"]))
        XCTAssertEqual(known.title, "Uninstall Paint from Homebrew")
        XCTAssertEqual(known.facts, "Homebrew removes it · no Trash, no Undo")
        XCTAssertEqual(known.primaryTitle, "Uninstall Casks")
        XCTAssertEqual(known.warnings, ["Skips the Trash. Can't be undone.", "Homebrew may quit open apps. Save your work first."])
        XCTAssertEqual(known.casks.map(\.removedTitle), ["Removed for good by Homebrew"])
        XCTAssertEqual(known.casks.flatMap(\.removed), [
            ReviewText.Line(title: "The app", detail: "/nonexistent/pare-fixture/Applications/Paint.app"),
            ReviewText.Line(title: "Its background items", detail: "login item"),
        ])
        XCTAssertEqual(known.casks.flatMap(\.stays), [
            ReviewText.Line(title: "Its data in your Library", detail: "Homebrew leaves it. Pare never passes --zap."),
        ])

        let quiet = try text(cask("paint", known: true))
        XCTAssertEqual(quiet.warnings, ["Skips the Trash. Can't be undone."])
        XCTAssertEqual(quiet.casks.flatMap(\.removed).map(\.title), ["The app"], "No background item is named without a step for it")
    }

    func testUnknownArtifactsSayLess() throws {
        let unread = try text(cask("paint", launchItems: true))
        XCTAssertEqual(unread.casks.flatMap(\.removed).map(\.title), [
            "The app", "Its background items", "Anything else its uninstall steps name",
        ])
        XCTAssertEqual(unread.casks.flatMap(\.stays), [], "Pare can't promise that the data stays")
        XCTAssertEqual(unread.warnings, [ReviewText.permanent])

        let noApp = try text(cask("fonts", app: nil))
        XCTAssertEqual(noApp.title, "Uninstall fonts from Homebrew")
        XCTAssertEqual(noApp.casks.flatMap(\.removed), [ReviewText.unknownCask])
        XCTAssertEqual(noApp.casks.flatMap(\.stays), [])
    }

    func testAGoneAppWithMoreThanARecordKeepsItsWarnings() throws {
        let signals = try text(cask("paint", gone: true, launchItems: true, signals: true, closes: ["com.example.paint"]))
        XCTAssertEqual(signals.title, "Uninstall Paint from Homebrew")
        XCTAssertEqual(signals.warnings, [ReviewText.permanent, ReviewText.quitWarning])
        XCTAssertEqual(signals.casks.flatMap(\.removed), [
            ReviewText.Line(title: "Homebrew's record", detail: "The app is gone already."),
            ReviewText.Line(title: "Its background items", detail: "launch agents or daemons"),
        ])

        let unfinished = try text(cask("paint", gone: true, leftovers: ["1.0.upgrading"]))
        XCTAssertEqual(unfinished.warnings, [ReviewText.permanent])
        XCTAssertEqual(unfinished.casks.flatMap(\.removed).map(\.title), ["Homebrew's record", "Leftovers of an unfinished upgrade"])
    }

    /// The five cases the confirmation sheet told apart for an app that is gone.
    func testEveryCaseOfTheOldSheetKeepsItsFactsAndWarnings() throws {
        let closes = ["com.example.paint"]
        let both = [ReviewText.permanent, ReviewText.quitWarning]
        let record = "Homebrew's record", items = "Its background items"
        let cases: [(BrewCask, [String], [String])] = [
            (cask("paint", gone: true, closes: closes), [], []),
            (cask("paint", gone: true, loginItems: true, closes: closes), [], []),
            (cask("paint", gone: true, signals: true, closes: closes), [record], both),
            (cask("paint", gone: true, loginItems: true, signals: true, closes: closes), [record, items], both),
            (cask("paint", gone: true, launchItems: true, closes: closes), [record, items], both),
        ]
        for (index, (cask, removed, warnings)) in cases.enumerated() {
            let shown = try text(cask)
            XCTAssertEqual(shown.casks.flatMap(\.removed).map(\.title), removed, "case \(index)")
            XCTAssertEqual(shown.warnings, warnings, "case \(index)")
            XCTAssertEqual(shown.primaryTitle, removed.isEmpty ? "Remove Record" : "Uninstall Casks", "case \(index)")
        }
    }

    func testABatchSaysEachCasksOwnTruth() throws {
        let batch = try text(cask("paint", known: true), cask("draw", app: "Draw", gone: true))
        XCTAssertEqual(batch.title, "Uninstall 2 casks from Homebrew")
        XCTAssertEqual(batch.facts, "Homebrew removes them · no Trash, no Undo")
        XCTAssertEqual(batch.warnings, [ReviewText.permanent], "One real app is enough")
        XCTAssertEqual(batch.casks.map(\.summary), ["The app", "Homebrew's record. The app is gone already."])
    }

    func testFormulaeAreAPlainList() throws {
        let vm = HomebrewManagerViewModel()
        vm.uninstall(formula: formula("wget"))
        let one = try XCTUnwrap(vm.pendingConfirmation.flatMap { ReviewText($0) })
        XCTAssertEqual(one.title, "Uninstall wget")
        XCTAssertEqual(one.facts, "Homebrew removes it · no Trash, no Undo")
        XCTAssertEqual(one.primaryTitle, "Uninstall Formulae")
        XCTAssertEqual(one.formulae, ["wget"])
        XCTAssertEqual(one.casks, [])
        XCTAssertEqual(one.warnings, ["Skips the Trash. Can't be undone."])

        let steps = [formula("wget"), formula("jq")].map(BrewBulkPlanning.uninstallStep(for:))
        let two = try XCTUnwrap(ReviewText(Pending(action: .uninstallFormulae, steps: steps)))
        XCTAssertEqual(two.title, "Uninstall 2 formulae")
        XCTAssertEqual(two.facts, "Homebrew removes them · no Trash, no Undo")
    }

    func testOtherActionsHaveNoReview() {
        let steps = [BrewBulkPlanning.upgradeStep(for: outdated("wget", isFormula: true))]
        XCTAssertNil(ReviewText(Pending(action: .upgradePackages, steps: steps)))
    }
}
