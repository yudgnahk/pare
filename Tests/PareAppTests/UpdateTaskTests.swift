import AppKit
import Combine
import XCTest
import PareCore
@testable import PareApp

/// The update screen for Homebrew upgrades: what each entry point ticks and runs, row states, refusals, one owner, quitting.
@MainActor
final class UpdateTaskTests: XCTestCase {

    // MARK: - Fixtures

    private struct OpenApps: RunningAppsProviding {
        var apps: [RunningApp] = []
        func runningApps() -> [RunningApp] { apps }
    }

    private let wget = BrewTarget(token: "wget", isFormula: true)
    private let jq = BrewTarget(token: "jq", isFormula: true)
    private let paint = BrewTarget(token: "paint", isFormula: false)
    private let running = HomebrewManagerViewModel.OperationState.running(label: "Upgrade Packages…")

    private func outdated(_ name: String, isFormula: Bool = true, pinned: Bool = false, auto: Bool = false) -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: name, installedVersions: ["1.0"], currentVersion: "2.0", pinned: pinned, isAutoUpdate: auto, isFormula: isFormula
        )
    }

    private var list: [BrewOutdatedPackage] {
        [
            outdated("wget"), outdated("jq"), outdated("paint", isFormula: false),
            outdated("auto", isFormula: false, auto: true), outdated("held", pinned: true),
        ]
    }

    /// `hanging` never finishes until brew is stopped; `left` are the casks Homebrew still calls outdated afterwards.
    private func makeModels(
        hanging: String? = nil, left: [String] = [], open: [RunningApp] = []
    ) -> (vm: HomebrewManagerViewModel, updates: UpdateTaskModel, brew: ScriptedBrew, activity: HomebrewActivity) {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.info(casks: ["paint", "auto", "draw"])
            case "outdated": return ScriptedBrew.outdated(casks: left)
            default: return hanging.map { arguments.contains($0) } == true ? nil : ScriptedBrew.ok("")
            }
        }
        let activity = HomebrewActivity()
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: activity, runningApps: OpenApps(apps: open))
        // Done must not read the real /Applications for the Adopt list.
        vm.loadState = .error("not loaded in tests")
        vm.outdated = list
        return (vm, UpdateTaskModel(homebrew: vm), brew, activity)
    }

    private func commands(_ updates: UpdateTaskModel) -> [[String]] { updates.review?.steps.map(\.command) ?? [] }
    private func listed(_ updates: UpdateTaskModel) -> [String] { updates.review?.plan.items.map(\.name) ?? [] }
    private func ticked(_ updates: UpdateTaskModel) -> [String] { updates.review?.tickedItems.map(\.name) ?? [] }
    private func upgrades(_ brew: ScriptedBrew) -> [[String]] { brew.commands.filter { $0.first == "upgrade" } }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition())
    }

    private func run(_ targets: [BrewTarget], destination: AppDestination = .homebrew) -> BrewTaskRun {
        BrewTaskRun(kind: .upgrade, runningTitle: "Upgrading \(targets.count) packages", targets: targets, destination: destination)
    }

    /// `left` are the formulae Homebrew still calls outdated; nil means it could not be read.
    private func report(_ targets: [BrewTarget], left: [String]?) -> BrewBatchReport {
        BrewBatchReport(
            kind: .upgrade, targets: targets, exitedCleanly: [], outdatedBefore: [],
            after: left.map { BrewState(formulae: [], casks: [], outdated: $0.map { outdated($0) }) }, wasStopped: false
        )
    }

    // MARK: - Entry points

    func testEachEntryPointTicksAndRunsWhatItDidBefore() throws {
        let (vm, updates, _, _) = makeModels()

        vm.requestUpgradeAll()
        XCTAssertEqual(ticked(updates), ["wget", "jq", "paint"])
        XCTAssertEqual(listed(updates), ["wget", "jq", "paint", "auto"], "The cask that updates itself is listed, pinned is not")
        XCTAssertEqual(commands(updates), [["upgrade", "--formula", "wget", "jq"], ["upgrade", "--cask", "paint"]])
        let all = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(all.title, "Upgrade 3 packages")
        XCTAssertEqual(all.facts, "2 formulae · 1 cask")
        XCTAssertEqual(all.selfUpdating.map(\.isTicked), [false])
        XCTAssertEqual(all.selfUpdatingNote, "Not included")
        XCTAssertEqual(all.commandsTitle, "Commands (2)")
        XCTAssertEqual(all.primaryTitle, "Upgrade 3")
        XCTAssertNil(vm.pendingConfirmation, "An upgrade never waits in the Homebrew flow")
        updates.leaveTask()

        vm.requestUpgradeSelfUpdating()
        XCTAssertEqual(listed(updates), ["auto"], "Nothing the user did not ask for")
        XCTAssertEqual(ticked(updates), ["auto"])
        XCTAssertEqual(commands(updates), [["upgrade", "--cask", "auto"]])
        XCTAssertNil(UpdateReviewText(try XCTUnwrap(updates.review)).selfUpdatingNote)
        updates.leaveTask()

        vm.upgrade(package: vm.outdated[0])
        XCTAssertEqual(listed(updates), ["wget"])
        XCTAssertEqual(commands(updates), [["upgrade", "wget"]])
        XCTAssertEqual(UpdateReviewText(try XCTUnwrap(updates.review)).title, "Upgrade wget")
        updates.leaveTask()

        vm.selectedTab = .outdated
        ["wget", "paint", "held"].forEach(vm.toggleSelection(id:))
        vm.requestBulkAction()
        XCTAssertEqual(listed(updates), ["wget", "paint"])
        XCTAssertEqual(commands(updates), [["upgrade", "wget"], ["upgrade", "--cask", "paint"]], "One command per package, as before")
        updates.leaveTask()
        XCTAssertNil(updates.review)
    }

    func testTicksRebuildTheCommands() throws {
        let (vm, updates, _, _) = makeModels()
        vm.requestUpgradeAll()

        updates.toggle("formula:jq")
        XCTAssertEqual(commands(updates), [["upgrade", "--formula", "wget"], ["upgrade", "--cask", "paint"]])
        updates.toggle("cask:paint")
        XCTAssertEqual(commands(updates), [["upgrade", "wget"]], "One package is named alone")
        XCTAssertEqual(UpdateReviewText(try XCTUnwrap(updates.review)).warnings, [], "No cask is ticked")
        updates.toggle("cask:auto")
        XCTAssertEqual(commands(updates), [["upgrade", "--formula", "wget"], ["upgrade", "--cask", "auto"]])
        let withCask = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(withCask.warnings, ["Homebrew may quit open apps. Save your work first."])
        XCTAssertEqual(withCask.notes, ["Homebrew may also upgrade related packages."])
        XCTAssertNil(withCask.selfUpdatingNote)
        XCTAssertEqual(withCask.commandLines, ["brew upgrade --formula wget", "brew upgrade --cask auto"])
        let footer = UpdateTaskText.reviewFooter(withCask, waitingFor: nil, confirm: {})
        XCTAssertEqual(footer.primary?.title, "Upgrade 2")
        XCTAssertEqual(footer.warnings, withCask.warnings)
        let keys = TaskKeyPlan.plan(phase: .review, primary: footer.primary, hasQuestion: false, contentClaimsKeys: false)
        XCTAssertEqual(keys.enter, .primary, "The button keeps Return, as the sheet's did")

        updates.toggle("formula:wget")
        updates.toggle("cask:auto")
        updates.toggle("formula:unknown")
        let none = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(commands(updates), [])
        XCTAssertEqual(none.facts, "Nothing is ticked.")
        XCTAssertEqual(UpdateTaskText.reviewFooter(none, waitingFor: nil, confirm: {}).primary?.isEnabled, false)
        updates.confirm()
        XCTAssertNotNil(updates.review, "Nothing ticked, nothing starts")
        XCTAssertNil(vm.taskRun)
    }

    func testAnOpenAppIsMarked() throws {
        let path = "/nonexistent/pare-fixture/Applications/Paint.app"
        let app = RunningApp(bundleIdentifier: "com.example.paint", name: "Paint", bundleURL: URL(fileURLWithPath: path))
        let (vm, updates, _, _) = makeModels(open: [app])
        vm.casks = [BrewCask(
            token: "paint", version: "1.0", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            installedAppPaths: [path]
        )]

        vm.requestUpgradeAll()

        let rows = UpdateReviewText(try XCTUnwrap(updates.review)).rows
        XCTAssertEqual(rows.map(\.isOpen), [false, false, true])
        XCTAssertEqual(rows.map(\.kind), ["formula", "formula", "cask"])
        XCTAssertEqual(rows.map(\.installed), ["1.0", "1.0", "1.0"])
        XCTAssertEqual(rows.map(\.new), ["2.0", "2.0", "2.0"])
    }

    func testEverySymbolOfTheReviewExists() {
        for name in UpdateReviewText.symbols {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), "\(name) is not an SF Symbol")
        }
    }

    // MARK: - The list under a waiting Review

    func testAPackageThatIsGoneOrPinnedLeavesTheReview() {
        let (vm, updates, brew, _) = makeModels()
        vm.requestUpgradeAll()

        vm.outdated = [outdated("wget", pinned: true), outdated("paint", isFormula: false)]
        updates.refreshReview()

        XCTAssertEqual(listed(updates), ["paint"])
        XCTAssertEqual(ticked(updates), ["paint"])
        XCTAssertEqual(commands(updates), [["upgrade", "--cask", "paint"]])

        vm.outdated = []
        updates.confirm()
        XCTAssertEqual(listed(updates), [], "The Review shows what is left and waits again")
        XCTAssertNil(vm.taskRun)
        XCTAssertTrue(upgrades(brew).isEmpty)
    }

    func testTheEngineNeverUpgradesWhatTheListDoesNotOffer() {
        let (vm, _, brew, _) = makeModels()
        let gone = BrewStep(arguments: ["upgrade"], targets: [BrewTarget(token: "gone", isFormula: true)])
        let held = BrewStep(arguments: ["upgrade"], targets: [BrewTarget(token: "held", isFormula: true)])

        XCTAssertFalse(vm.startUpgrade(run(gone.targets), steps: [gone], appPaths: [:]))
        XCTAssertFalse(vm.startUpgrade(run(held.targets), steps: [held], appPaths: [:]), "Pinned")
        XCTAssertFalse(vm.startUpgrade(run([]), steps: [], appPaths: [:]))

        XCTAssertNil(vm.taskRun)
        XCTAssertFalse(vm.isOperationRunning)
        XCTAssertTrue(brew.commands.isEmpty)
    }

    // MARK: - One owner of the status

    func testTheUpdateTaskAloneOwnsTheStatusOfAnUpgrade() async throws {
        let (vm, updates, brew, _) = makeModels()
        // Only what is asked for: Homebrew would report any other package that left the list as "also upgraded".
        vm.outdated = Array(list.prefix(3))
        let center = TaskCenter()
        center.attach(vm)
        center.attach(updates)
        var fromHomebrew: [TaskStatus?] = []
        var phases: [TaskPhase?] = []
        let first = vm.taskStatus.sink { fromHomebrew.append($0) }
        let second = updates.taskStatus.sink { status in
            if phases.isEmpty || phases.last != .some(status?.phase) { phases.append(status?.phase) }
        }

        vm.requestUpgradeAll()
        XCTAssertEqual(center.statuses[.homebrew]?.kind, .appUpdates)
        XCTAssertEqual(center.route(for: .homebrew), .task(.appUpdates))
        let shown = commands(updates)
        updates.confirm()
        XCTAssertNil(updates.review, "The run started")
        XCTAssertEqual(center.running?.kind, .appUpdates)
        XCTAssertNil(center.outsideWork)
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(upgrades(brew), shown, "What ran is what the Review showed")
        XCTAssertEqual(vm.operationSummary, ["Upgraded 3."])
        let finished = try XCTUnwrap(updates.run)
        let rows = BrewRunText.items(run: finished, state: vm.operationState, canStop: vm.canStopOperation)
        XCTAssertEqual(rows.map(\.state), Array(repeating: .done(note: "Upgraded"), count: 3))
        XCTAssertEqual(center.statuses[.homebrew]?.phase, .result)

        updates.leaveTask()

        XCTAssertNil(vm.taskRun)
        XCTAssertNil(center.statuses[.homebrew])
        XCTAssertEqual(phases, [nil, .review, .progress, .result, nil])
        XCTAssertEqual(fromHomebrew, [nil], "Homebrew publishes nothing for an upgrade")
        first.cancel()
        second.cancel()
    }

    func testTheStatusFollowsWhereTheUpgradeWasAskedFor() {
        let inApps = run([paint], destination: .apps).starting([paint])
        let status = UpdateTaskText.status(review: nil, run: inApps, state: running)
        XCTAssertEqual(status?.destination, .apps)
        XCTAssertEqual(status?.kind, .appUpdates)
        XCTAssertEqual(BrewRunText.header(run: inApps, state: running, summary: []).backTitle, AppDestination.apps.title)

        let uninstall = BrewTaskRun(kind: .uninstall, runningTitle: "Uninstalling wget", targets: [wget])
        XCTAssertNil(UpdateTaskText.status(review: nil, run: uninstall, state: running), "Not the update task's run")
        XCTAssertEqual(BrewTaskText.status(pending: nil, run: uninstall, state: running)?.kind, .brewBatch)
    }

    // MARK: - Rows

    func testARowIsDoneOnlyAfterHomebrewWasReadAgain() {
        func states(_ run: BrewTaskRun, _ state: HomebrewManagerViewModel.OperationState) -> [TaskItem.State] {
            BrewRunText.items(run: run, state: state, canStop: true).map(\.state)
        }
        let upgrading = TaskItem.State.running(fraction: nil, note: "Upgrading")
        let started = run([wget, jq, paint]).starting([wget, jq])
        XCTAssertEqual(states(started, running), [upgrading, upgrading, .waiting], "No hint yet: the whole command works")

        let first = started.hinting(wget)
        XCTAssertEqual(states(first, running), [upgrading, .waiting, .waiting])
        let second = first.hinting(jq)
        XCTAssertEqual(states(second, running), [.ended(note: "Homebrew moved on. Not checked yet."), upgrading, .waiting])
        XCTAssertEqual(second.hinting(jq), second, "The same hint changes nothing")

        let ended = second.ending([wget, jq])
        XCTAssertEqual(states(ended, running), [
            .ended(note: "Command ended. Not checked yet."), .ended(note: "Command ended. Not checked yet."), .waiting,
        ])

        let read = ended.reporting(report([wget, jq, paint], left: ["jq"]))
        XCTAssertEqual(states(read, .partiallySucceeded), [
            .done(note: "Upgraded"), .failed(reason: "Not upgraded. The log says why.", canRetry: false), .kept(reason: "Not started."),
        ])
    }

    func testTryAgainCoversOnlyFailuresThatCanChange() {
        let targets = [wget, jq, paint]
        let read = run(targets).starting(targets).ending(targets).reporting(report(targets, left: ["jq"]))
        XCTAssertEqual(BrewRunText.retryTargets(run: read, needingPassword: []), [jq, paint])
        XCTAssertEqual(BrewRunText.retryTargets(run: read, needingPassword: [paint]), [jq], "Pare can't give a password")

        let unread = run(targets).starting(targets).ending(targets).reporting(report(targets, left: nil))
        XCTAssertEqual(BrewRunText.retryTargets(run: unread, needingPassword: []), [], "The list on screen is old")
        XCTAssertEqual(BrewRunText.retryTargets(run: run(targets), needingPassword: []), [], "Homebrew has not stopped")

        let footer = UpdateTaskText.resultFooter(repairs: [], passwordCommands: ["brew upgrade --cask paint"], retryCount: 2, tryAgain: {})
        XCTAssertEqual(footer.secondary.map(\.title), ["Try Again (2)"])
        XCTAssertEqual(footer.commands.map(\.title), ["Needs your password: run this in Terminal"])
        XCTAssertTrue(UpdateTaskText.resultFooter(repairs: [], passwordCommands: [], retryCount: 0, tryAgain: {}).secondary.isEmpty)
    }

    func testTryAgainOpensANewReviewAndRunsNothing() async throws {
        let (vm, updates, brew, _) = makeModels(left: ["draw"])
        vm.outdated = [outdated("paint", isFormula: false), outdated("draw", isFormula: false)]
        vm.requestUpgradeAll()
        updates.confirm()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }
        XCTAssertEqual(vm.operationSummary, ["Upgraded 1 of 2.", "Not upgraded: draw."])
        XCTAssertEqual(updates.retryTargets, [BrewTarget(token: "draw", isFormula: false)])
        let ranBefore = upgrades(brew)

        updates.tryAgain()

        XCTAssertNil(vm.taskRun, "The Result is closed")
        XCTAssertEqual(listed(updates), ["draw"])
        XCTAssertEqual(ticked(updates), ["draw"])
        XCTAssertEqual(upgrades(brew), ranBefore, "Nothing runs before the user confirms again")
        XCTAssertEqual(updates.shownStatus?.phase, .review)
    }

    // MARK: - Refusals, both ways

    private let app = InstalledApp(
        name: "Paint", bundleID: "com.example.paint", version: "1.0", buildVersion: "1", path: "/nonexistent/Paint.app",
        sizeBytes: 1, installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, isHomebrewManaged: true
    )

    func testAnUpgradeBlocksEveryOtherHomebrewRequest() async throws {
        typealias Prepare = @MainActor (HomebrewManagerViewModel) -> Void
        let cmake = BrewTarget(token: "cmake", isFormula: true)
        let read = run([cmake]).starting([cmake]).ending([cmake]).reporting(report([cmake], left: []))
        let cases: [(name: String, first: String, prepare: Prepare)] = [
            ("Review", "Finish", { $0.requestUpgradeAll() }),
            ("run", "Finish", { $0.applySnapshotOperation(.running(label: "Upgrade Packages…"), log: [], run: self.run([cmake])) }),
            ("unread Result", "Close", { $0.applySnapshotOperation(.succeeded, log: [], run: read) }),
        ]
        for testCase in cases {
            let vm = SnapshotFixtures.makeHomebrewModel()
            let updates = UpdateTaskModel(homebrew: vm)
            testCase.prepare(vm)
            let label = try XCTUnwrap(updates.shownStatus?.label, testCase.name)
            let reason = "\(testCase.first) “\(label)” first."
            vm.selectedTab = .casks
            var said: [String] = []
            vm.onRefusedRequest = { said.append($0) }

            vm.uninstall(formula: vm.formulae[0])
            vm.uninstall(cask: vm.casks[0])
            vm.requestUpgradeAll()
            vm.upgrade(package: vm.outdated[0])
            vm.migrate(candidate: vm.migrationCandidates[0])
            vm.requestLeaveHomebrew(cask: vm.casks[0])
            vm.requestCleanup()
            guard case .reviewWaiting = await vm.answer(forUpdateOf: app) else { return XCTFail("\(testCase.name): Update was not refused") }

            XCTAssertEqual(said, Array(repeating: reason, count: 8), testCase.name)
            XCTAssertNil(vm.pendingConfirmation, testCase.name)
            XCTAssertNil(vm.leaving, testCase.name)
            XCTAssertNil(vm.cleanup, testCase.name)
            XCTAssertEqual(updates.shownStatus?.label, label, "\(testCase.name): the task on screen is never replaced")

            vm.toggleSelection(id: "vlc")
            vm.selectAllVisible()
            XCTAssertEqual(vm.selectedCount, 0, testCase.name)
            vm.markStale()
            vm.loadIfNeeded()
            vm.refresh()
            vm.reloadFormulae()
            XCTAssertEqual(vm.loadState, .loaded, testCase.name)
            XCTAssertFalse(vm.isUpdatingList, testCase.name)
            XCTAssertTrue(vm.needsReload, "\(testCase.name): the reload waits for the task")
        }
    }

    func testNoUpgradeOpensWhileAnotherHomebrewTaskHoldsTheScreen() throws {
        typealias Prepare = @MainActor (HomebrewManagerViewModel) -> Void
        let cases: [(name: String, prepare: Prepare)] = [
            ("uninstall Review", { $0.uninstall(cask: $0.casks[0]) }),
            ("leave Review", { $0.requestLeaveHomebrew(cask: $0.casks[0]) }),
            ("cleanup Review", { $0.applySnapshotCleanup(BrewCleanupTask()) }),
            ("uninstall run", { model in
                let target = BrewTarget(token: "vlc", isFormula: false)
                let run = BrewTaskRun(kind: .uninstall, runningTitle: "Uninstalling VLC from Homebrew", targets: [target])
                model.applySnapshotOperation(.running(label: "Uninstall Casks…"), log: [], run: run)
            }),
        ]
        for testCase in cases {
            let vm = SnapshotFixtures.makeHomebrewModel()
            let updates = UpdateTaskModel(homebrew: vm)
            testCase.prepare(vm)
            let before = try XCTUnwrap(vm.shownTask, testCase.name)
            var said: [String] = []
            vm.onRefusedRequest = { said.append($0) }

            vm.requestUpgradeAll()
            vm.requestUpgradeSelfUpdating()
            vm.upgrade(package: vm.outdated[0])

            XCTAssertNil(updates.review, testCase.name)
            XCTAssertEqual(said, Array(repeating: "Finish “\(before.label)” first.", count: 3), testCase.name)
            XCTAssertEqual(vm.shownTask, before, testCase.name)
            let step = BrewBulkPlanning.upgradeStep(for: vm.outdated[0])
            XCTAssertFalse(vm.startUpgrade(run(step.targets), steps: [step], appPaths: [:]), "\(testCase.name): the engine refuses too")
        }
    }

    func testTheStartWaitsForATaskAndForWorkWithoutAScreen() throws {
        for blocksAsTask in [true, false] {
            let (vm, updates, brew, _) = makeModels()
            vm.requestUpgradeAll()
            if blocksAsTask {
                vm.busyCheck = { "Uninstalling Tidepool" }
            } else {
                vm.outsideWorkCheck = { OutsideWork.restoring }
            }

            updates.confirm()

            let text = UpdateReviewText(try XCTUnwrap(updates.review, "The Review stays"))
            XCTAssertNil(vm.taskRun)
            XCTAssertFalse(vm.isOperationRunning)
            XCTAssertTrue(upgrades(brew).isEmpty)
            let footer = UpdateTaskText.reviewFooter(text, waitingFor: vm.taskRunWaitsFor, confirm: {})
            XCTAssertEqual(footer.note, "Waiting for “\(blocksAsTask ? "Uninstalling Tidepool" : OutsideWork.restoring)”.")
            XCTAssertEqual(footer.primary?.isEnabled, false)
        }
    }

    // MARK: - Quitting

    func testQuittingDuringAnUpgradeAsksOnce() async throws {
        let (vm, updates, brew, activity) = makeModels(hanging: "wget")
        let center = TaskCenter()
        center.attach(vm)
        center.attach(updates)
        var shown: [AppDestination] = []
        let watch = center.revealRequests.sink { shown.append($0) }
        vm.upgrade(package: vm.outdated[0])
        updates.confirm()
        try await waitUntil { brew.commands.contains(["upgrade", "wget"]) }
        XCTAssertEqual(center.running?.kind, .appUpdates)

        XCTAssertFalse(TaskQuitGuard(tasks: center).refusesQuit(), "Homebrew's guard asks; a second refusal would be a second question")
        XCTAssertNil(center.notice)
        XCTAssertEqual(shown, [.homebrew], "The window shows the run behind the question")

        var asked = 0
        let reply = HomebrewQuitGuard(
            activity: activity, confirmStop: {
                asked += 1
                return false
            }, confirmLeavingItRunning: { false }
        ).reply { _ in }
        XCTAssertEqual(reply, .terminateCancel)
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(activity.isChanging, "Keep Working stops nothing")

        updates.stop()
        try await waitUntil { !vm.isOperationRunning }
        XCTAssertFalse(activity.isChanging, "Stopped with brew's own signal and waited for")
        XCTAssertFalse(TaskQuitGuard(tasks: center).refusesQuit())
        watch.cancel()
    }
}
