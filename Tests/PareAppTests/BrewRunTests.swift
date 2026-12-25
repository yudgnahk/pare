import AppKit
import Combine
import XCTest
import PareCore
@testable import PareApp

/// Progress and Result of a Homebrew uninstall on the task screen: status, rows, the busy gate and quitting.
@MainActor
final class BrewRunTests: XCTestCase {
    private typealias Words = BrewRunText

    // MARK: - Fixtures

    private struct NoRunningApps: RunningAppsProviding {
        func runningApps() -> [RunningApp] { [] }
    }

    private let wget = BrewTarget(token: "wget", isFormula: true)
    private let jq = BrewTarget(token: "jq", isFormula: true)
    private let running = HomebrewManagerViewModel.OperationState.running(label: "Uninstall Formulae…")

    private func formula(_ name: String) -> BrewFormula {
        BrewFormula(name: name, desc: "", version: "1.0", installedOnRequest: true, pinned: false, installDate: nil, dependencies: [])
    }

    private func cask(_ token: String, app: String) -> BrewCask {
        BrewCask(
            token: token, version: "1.0", autoUpdates: false, installedAppNames: ["\(app).app"], installDate: nil,
            installedAppPaths: ["/nonexistent/pare-fixture/Applications/\(app).app"]
        )
    }

    private func run(_ targets: [BrewTarget]) -> BrewTaskRun {
        BrewTaskRun(kind: .uninstall, runningTitle: "Uninstalling \(targets.count) formulae", targets: targets)
    }

    /// What Homebrew says after the run: `left` are the formulae still installed; nil means it could not be read.
    private func report(
        _ targets: [BrewTarget], left: [String]?, exitedCleanly: Set<BrewTarget> = [], wasStopped: Bool = false
    ) -> BrewBatchReport {
        BrewBatchReport(
            kind: .uninstall, targets: targets, exitedCleanly: exitedCleanly, outdatedBefore: [],
            after: left.map { BrewState(formulae: $0.map(formula), casks: [], outdated: []) }, wasStopped: wasStopped
        )
    }

    private func states(_ run: BrewTaskRun, _ state: HomebrewManagerViewModel.OperationState, canStop: Bool = false) -> [TaskItem.State] {
        Words.items(run: run, state: state, canStop: canStop).map(\.state)
    }

    private func rows(_ vm: HomebrewManagerViewModel) throws -> [TaskItem] {
        Words.items(run: try XCTUnwrap(vm.taskRun), state: vm.operationState, canStop: vm.canStopOperation)
    }

    /// `hanging` casks never finish until brew is stopped; `left` are still installed when Homebrew is read again.
    private func scriptedModel(hanging: String? = nil, left: [String] = []) -> (HomebrewManagerViewModel, ScriptedBrew, HomebrewActivity) {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.info(casks: left)
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return hanging.map { arguments.contains($0) } == true ? nil : ScriptedBrew.ok("")
            }
        }
        let activity = HomebrewActivity()
        let model = HomebrewManagerViewModel(runner: brew.runner, activity: activity, runningApps: NoRunningApps())
        // Done must not read the real /Applications for the Adopt list.
        model.loadState = .error("not loaded in tests")
        return (model, brew, activity)
    }

    private func requestUninstall(_ casks: [BrewCask], in vm: HomebrewManagerViewModel) {
        vm.requestConfirmation(action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition())
    }

    private func status(_ phase: TaskPhase, _ label: String, fraction: Double? = nil, hasProblems: Bool = false) -> TaskStatus {
        TaskStatus(
            destination: .homebrew, kind: .brewBatch, phase: phase, label: label, fraction: fraction, hasProblems: hasProblems
        )
    }

    // MARK: - Status

    func testStatusPerPhase() {
        let two = run([wget, jq])
        XCTAssertNil(Words.status(run: two, state: .idle))
        XCTAssertEqual(Words.status(run: two.starting([wget]), state: running), status(.progress, "Uninstalling 2 formulae", fraction: 0))
        let half = two.starting([wget]).ending([wget]).starting([jq])
        XCTAssertEqual(Words.status(run: half, state: running), status(.progress, "Uninstalling 2 formulae", fraction: 0.5))
        XCTAssertEqual(
            Words.status(run: half, state: .running(label: Words.stopping)), Words.status(run: half, state: running),
            "Stopping changes the screen, not what the sidebar says"
        )
        XCTAssertNil(Words.status(run: run([wget]), state: running)?.fraction, "One command has no amount")

        let done = two.reporting(report([wget, jq], left: []))
        XCTAssertEqual(Words.status(run: done, state: .succeeded), status(.result, "Uninstalled 2 formulae"))
        let partial = two.reporting(report([wget, jq], left: ["jq"]))
        XCTAssertEqual(
            Words.status(run: partial, state: .partiallySucceeded), status(.result, "Uninstalled 1 of 2", hasProblems: true)
        )
        let failed = two.reporting(report([wget, jq], left: ["wget", "jq"]))
        XCTAssertEqual(
            Words.status(run: failed, state: .failed("Nothing was uninstalled.")),
            status(.result, "Nothing was uninstalled", hasProblems: true)
        )
        XCTAssertEqual(
            Words.status(run: two, state: .stopped), status(.result, "Homebrew has not stopped yet", hasProblems: true),
            "Without a report Homebrew never stopped"
        )
    }

    func testTheFlowPublishesReviewThenTheRunThenNothing() {
        let pending = HomebrewManagerViewModel.PendingConfirmation(
            action: .uninstallFormulae, steps: [BrewBulkPlanning.uninstallStep(for: formula("wget"))]
        )
        let one = run([wget])
        XCTAssertEqual(BrewTaskText.status(pending: pending, run: one, state: running)?.phase, .review, "The Review stays until the run started")
        XCTAssertEqual(BrewTaskText.status(pending: nil, run: one, state: running)?.phase, .progress)
        XCTAssertNil(BrewTaskText.status(pending: nil, run: one, state: .idle))
        XCTAssertNil(BrewTaskText.status(pending: nil, run: nil, state: running), "A run behind the sheet is no task")
        XCTAssertNil(BrewTaskRun(HomebrewManagerViewModel.PendingConfirmation(
            action: .upgradePackages, steps: [BrewStep(arguments: ["upgrade"], targets: [wget])]
        )), "An upgrade never runs on this screen")
    }

    // MARK: - The same screen, without a sheet

    func testConfirmGoesFromReviewToProgressToResultWithoutASheet() async throws {
        let (vm, brew, _) = scriptedModel()
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }
        var appsChanged = 0
        vm.onInstalledAppsChanged = { appsChanged += 1 }
        requestUninstall([cask("paint", app: "Paint")], in: vm)

        vm.confirmPendingOperation()
        XCTAssertNil(vm.pendingConfirmation)
        XCTAssertFalse(vm.showOperationSheet, "The uninstall never opens the operation sheet")
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(seen.map { $0?.phase }, [nil, .review, .progress, .result])
        XCTAssertEqual(seen.last ?? nil, status(.result, "Uninstalled Paint"))
        XCTAssertEqual(brew.commands.filter { $0.first == "uninstall" }, [["uninstall", "--cask", "paint"]])
        XCTAssertFalse(vm.showOperationSheet)
        XCTAssertEqual(try rows(vm).map(\.title), ["Paint"])
        XCTAssertEqual(try rows(vm).map(\.state), [.done(note: "Uninstalled")])
        XCTAssertNotNil(vm.finishedReload, "Done still has to read Homebrew again")

        vm.leaveTask()

        XCTAssertEqual(seen.count, 5)
        XCTAssertEqual(seen.last, .some(nil))
        XCTAssertNil(vm.taskRun)
        XCTAssertNil(vm.finishedReload)
        XCTAssertTrue(vm.operationLog.isEmpty)
        XCTAssertEqual(appsChanged, 1, "Apps hears about the change however the Result is left")
        subscription.cancel()
    }

    func testACommandThatEndedIsNotDoneUntilHomebrewWasReadAgain() async throws {
        let (vm, brew, _) = scriptedModel(hanging: "draw", left: ["draw"])
        requestUninstall([cask("paint", app: "Paint"), cask("draw", app: "Draw")], in: vm)
        vm.confirmPendingOperation()
        try await waitUntil { brew.commands.contains(["uninstall", "--cask", "draw"]) }

        XCTAssertEqual(try rows(vm).map(\.state), [
            .ended(note: "Command ended. Not checked yet."), .running(fraction: nil, note: nil),
        ])
        let run = try XCTUnwrap(vm.taskRun)
        XCTAssertEqual(Words.header(run: run, state: vm.operationState, summary: []).title, "Uninstalling 2 casks from Homebrew")
        XCTAssertEqual(Words.header(run: run, state: vm.operationState, summary: []).facts, "2 of 2 · Homebrew is working…")
        vm.leaveTask()
        XCTAssertNotNil(vm.taskRun, "A run in Progress can't be left")

        vm.stopOperation()
        let stopping = Words.progressFooter(state: vm.operationState, canStop: vm.canStopOperation, stop: {})
        XCTAssertEqual(stopping.note, "Stopping…")
        XCTAssertEqual(stopping.secondary.map(\.isEnabled), [false])
        try await waitUntil { !vm.isOperationRunning }

        XCTAssertEqual(vm.operationSummary, ["Stopped. Uninstalled 1 of 2.", "Not uninstalled: draw."])
        XCTAssertEqual(try rows(vm).map(\.state), [
            .done(note: "Uninstalled"), .failed(reason: "Not uninstalled. Homebrew was stopped.", canRetry: false),
        ])
        let stopped = try XCTUnwrap(vm.taskRun)
        XCTAssertEqual(Words.title(run: stopped, state: vm.operationState), "Stopped")
    }

    func testACaskWhoseAppCameBackIsKeptAndSaysWhy() async throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("Returned-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let gone = BrewCask(
            token: "paint", version: "1.0", autoUpdates: false, installedAppNames: ["Paint.app"],
            installDate: nil, isOrphaned: true, installedAppPaths: [app.path]
        )
        let (vm, brew, _) = scriptedModel(left: ["paint"])
        vm.uninstall(cask: gone)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)

        vm.confirmPendingOperation()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertFalse(brew.commands.contains { $0.first == "uninstall" })
        XCTAssertEqual(vm.operationLog, ["Kept paint: its app is installed again."])
        XCTAssertEqual(try rows(vm).map(\.state), [.kept(reason: "Its app is installed again.")])
        XCTAssertEqual(vm.operationSummary, ["Nothing was uninstalled."])
        let run = try XCTUnwrap(vm.taskRun)
        XCTAssertEqual(Words.title(run: run, state: vm.operationState), "Operation Failed")
        XCTAssertEqual(Words.status(run: run, state: vm.operationState)?.hasProblems, true)
    }

    // MARK: - Rows

    func testProgressRowsNeverSayDone() {
        let two = run([wget, jq])
        XCTAssertEqual(states(two, running, canStop: true), [.waiting, .waiting])
        XCTAssertEqual(states(two.starting([wget]), running, canStop: true), [.running(fraction: nil, note: nil), .waiting])
        let ended = two.starting([wget]).ending([wget])
        XCTAssertEqual(states(ended, running, canStop: true), [.ended(note: Words.commandEnded), .waiting])
        XCTAssertEqual(
            states(ended, .running(label: Words.checking)), [.ended(note: Words.commandEnded), .kept(reason: "Not started.")],
            "Nothing more starts once only the check is left"
        )
        let skipped = two.keeping([wget], reason: Words.isOpen("Paint")).ending([wget])
        XCTAssertEqual(states(skipped, running, canStop: true), [.kept(reason: "Paint is open. Quit Paint first."), .waiting])
    }

    func testResultRowsComeFromWhatHomebrewSays() {
        let two = run([wget, jq])
        let both = two.starting([wget]).ending([wget]).starting([jq]).ending([jq])

        XCTAssertEqual(
            states(both.reporting(report([wget, jq], left: [])), .succeeded),
            [.done(note: "Uninstalled"), .done(note: "Uninstalled")]
        )
        XCTAssertEqual(
            states(both.reporting(report([wget, jq], left: ["jq"])), .partiallySucceeded),
            [.done(note: "Uninstalled"), .failed(reason: "Not uninstalled. The log says why.", canRetry: false)]
        )
        XCTAssertEqual(
            states(both.reporting(report([wget, jq], left: ["wget", "jq"])), .failed("Nothing was uninstalled.")),
            Array(repeating: TaskItem.State.failed(reason: "Not uninstalled. The log says why.", canRetry: false), count: 2)
        )
        let stopped = two.starting([wget]).ending([wget]).reporting(report([wget, jq], left: ["jq"], wasStopped: true))
        XCTAssertEqual(
            states(stopped, .stopped), [.done(note: "Uninstalled"), .kept(reason: "Not started. You stopped the run.")]
        )
        let kept = two.keeping([wget], reason: Words.changed).ending([wget]).starting([jq]).ending([jq])
        XCTAssertEqual(
            states(kept.reporting(report([wget, jq], left: ["wget"])), .partiallySucceeded),
            [.kept(reason: "It changed after you confirmed."), .done(note: "Uninstalled")]
        )
    }

    func testAnExitCodeAloneIsNeverDone() {
        let unread = run([wget, jq]).starting([wget, jq]).ending([wget, jq])
            .reporting(report([wget, jq], left: nil, exitedCleanly: [wget]))
        XCTAssertEqual(states(unread, .partiallySucceeded), [
            .ended(note: "Homebrew reported no error. Pare could not check."),
            .failed(reason: "Not uninstalled. The log says why.", canRetry: false),
        ])
        XCTAssertTrue(unread.report?.lines.contains("Pare could not check the result.") == true)
    }

    func testHomebrewThatHasNotStoppedIsNotCalledStopped() {
        let hung = run([wget, jq]).keeping([wget], reason: Words.installedAgain).ending([wget]).starting([jq]).ending([jq])
        let summary = ["Homebrew has not stopped yet.", "It may still be working."]

        XCTAssertEqual(states(hung, .stopped), [
            .kept(reason: "Its app is installed again."), .ended(note: "Not checked. Homebrew may still be working."),
        ])
        let header = Words.header(run: hung, state: .stopped, summary: summary)
        XCTAssertEqual(header.title, "Homebrew has not stopped yet")
        XCTAssertEqual(header.facts, "It may still be working.")
        XCTAssertEqual(header.announcement, "Homebrew has not stopped yet It may still be working.")
    }

    // MARK: - Words

    func testTheResultKeepsEveryLineOfTheReport() {
        let partial = run([wget, jq]).reporting(report([wget, jq], left: ["jq"]))
        let summary = ["Uninstalled 1 of 2.", "Not uninstalled: jq.", "Quit Paint first."]

        let header = Words.header(run: partial, state: .partiallySucceeded, summary: summary)
        XCTAssertEqual(header.title, "Completed with Errors")
        XCTAssertEqual(header.facts, "Uninstalled 1 of 2.")
        XCTAssertEqual(Words.shownLines(run: partial, state: .partiallySucceeded, summary: summary), summary)
        XCTAssertEqual(Words.shownLines(run: partial, state: .failed("No."), summary: []), ["No."])
    }

    func testAFullSuccessTitlesItselfWithWhatItDid() {
        let one = run([wget]).reporting(report([wget], left: []))
        let header = Words.header(run: one, state: .succeeded, summary: ["Uninstalled wget."])
        XCTAssertEqual(header.title, "Uninstalled wget")
        XCTAssertNil(header.facts, "The title already says it")
        XCTAssertEqual(header.announcement, "Uninstalled wget")
        XCTAssertEqual(Words.shownLines(run: one, state: .succeeded, summary: ["Uninstalled wget."]), [])

        let unread = run([wget]).reporting(report([wget], left: nil, exitedCleanly: [wget]))
        let lines = ["Uninstalled wget.", "Pare could not check the result."]
        XCTAssertEqual(unread.report?.lines, lines)
        let unchecked = Words.header(run: unread, state: .succeeded, summary: lines)
        XCTAssertEqual(unchecked.title, "Uninstalled wget")
        XCTAssertEqual(unchecked.facts, "Pare could not check the result.")

        let apps = ["Tidepool", "Driftwood", "Lumen"].map { BrewTarget(name: $0, token: $0.lowercased(), isFormula: false) }
        let casks = apps.map { BrewCask(token: $0.token, version: "1.0", autoUpdates: false, installedAppNames: [], installDate: nil) }
        let adopted = BrewTaskRun(kind: .adopt, runningTitle: "Adopting 3 apps", targets: apps).reporting(BrewBatchReport(
            kind: .adopt, targets: apps, exitedCleanly: [], outdatedBefore: [],
            after: BrewState(formulae: [], casks: casks, outdated: []), wasStopped: false
        ))
        XCTAssertEqual(Words.title(run: adopted, state: .succeeded), "Adopted 3 apps")
        XCTAssertEqual(Words.status(run: adopted, state: .succeeded)?.label, "Adopted 3 apps")
        XCTAssertEqual(Words.shownLines(run: adopted, state: .succeeded, summary: ["Adopted 3."]), [])
    }

    func testEveryOtherEndKeepsItsTitle() {
        let read = run([wget, jq]).reporting(report([wget, jq], left: ["jq"]))
        XCTAssertEqual(Words.title(run: read, state: .partiallySucceeded), "Completed with Errors")
        XCTAssertEqual(Words.title(run: read, state: .failed("Nothing was uninstalled.")), "Operation Failed")
        XCTAssertEqual(Words.title(run: read, state: .stopped), "Stopped")
        XCTAssertEqual(Words.title(run: run([wget]), state: .stopped), "Homebrew has not stopped yet")
        XCTAssertEqual(Words.title(run: run([wget]), state: .succeeded), "Operation Completed", "No report, so nothing to quote")
    }

    func testProgressSaysWhatHomebrewIsDoing() {
        let one = run([wget]).starting([wget])
        XCTAssertEqual(Words.header(run: one, state: running, summary: []).facts, "Homebrew is working…")
        XCTAssertEqual(Words.header(run: one, state: .running(label: Words.checking), summary: []).facts, "Checking the result…")
        XCTAssertEqual(Words.header(run: one, state: .running(label: Words.stopping), summary: []).facts, "Stopping…")

        var stopped = 0
        let footer = Words.progressFooter(state: running, canStop: true) { stopped += 1 }
        XCTAssertEqual(footer.secondary.map(\.title), ["Stop"])
        XCTAssertEqual(footer.secondary.map(\.isEnabled), [true])
        XCTAssertNil(footer.note)
        XCTAssertNil(footer.primary)
        footer.secondary.first?.run()
        XCTAssertEqual(stopped, 1)
        let checking = Words.progressFooter(state: .running(label: Words.checking), canStop: false, stop: {})
        XCTAssertEqual(checking.note, "Checking the result…")
        XCTAssertEqual(checking.secondary.map(\.isEnabled), [false])
        let keys = TaskKeyPlan.plan(phase: .progress, primary: nil, hasQuestion: false, contentClaimsKeys: false)
        XCTAssertEqual(keys, TaskKeyPlan(escape: .nothing, enter: .nothing))
    }

    func testRepairsAndPasswordCommandsStayAboveTheFooter() {
        XCTAssertEqual(Words.resultFooter(repairs: [], passwordCommands: []).commands, [])

        let footer = Words.resultFooter(repairs: [], passwordCommands: ["brew uninstall --cask paint"])
        XCTAssertEqual(footer.commands, [
            TaskCommand(title: "Needs your password: run this in Terminal", commands: ["brew uninstall --cask paint"]),
        ])
        XCTAssertTrue(footer.secondary.isEmpty)
    }

    func testTheRunningTitleFollowsTheReview() throws {
        let titles = try [[cask("paint", app: "Paint")], [cask("paint", app: "Paint"), cask("draw", app: "Draw")]].map { casks in
            try XCTUnwrap(BrewUninstallReviewText(HomebrewManagerViewModel.PendingConfirmation(
                action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks
            ))).runningTitle
        }
        XCTAssertEqual(titles, ["Uninstalling Paint from Homebrew", "Uninstalling 2 casks from Homebrew"])

        let gone = BrewCask(
            token: "paint", version: "1.0", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            isOrphaned: true, installedAppPaths: ["/nonexistent/pare-fixture/Applications/Paint.app"]
        )
        let record = try XCTUnwrap(BrewUninstallReviewText(HomebrewManagerViewModel.PendingConfirmation(
            action: .uninstallCasks, steps: [BrewBulkPlanning.uninstallStep(for: gone)], casks: [gone]
        )))
        XCTAssertEqual(record.runningTitle, "Removing Paint from Homebrew")
    }

    // MARK: - One owner

    func testTheRunIsATaskAndNoLongerOutsideWork() {
        let store = SnapshotFixtures.makeModelStore()
        let run = BrewTaskRun(kind: .uninstall, runningTitle: "Uninstalling VLC from Homebrew", targets: [
            BrewTarget(token: "vlc", isFormula: false),
        ])

        store.homebrew.applySnapshotOperation(.running(label: "Uninstall Casks…"), log: [], run: run)

        XCTAssertNil(store.tasks.outsideWork, "Counted once, as a task")
        XCTAssertEqual(store.tasks.running, status(.progress, "Uninstalling VLC from Homebrew"))
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.brewBatch))
        XCTAssertEqual(store.apps.busyCheck(), "Uninstalling VLC from Homebrew")
        XCTAssertEqual(store.cleanup.busyCheck(), "Uninstalling VLC from Homebrew")
        XCTAssertNil(store.homebrew.busyCheck(), "Homebrew never waits for itself")
        XCTAssertNil(store.homebrew.taskRunWaitsFor)

        store.homebrew.applySnapshotOperation(.stopped, log: [], run: run)
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.tasks.outsideWork)
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.brewBatch), "The Result keeps the slot")
        XCTAssertNil(store.apps.busyCheck())

        store.homebrew.leaveTask()
        XCTAssertNil(store.tasks.route(for: .homebrew))
    }

    func testOperationsWithASheetStayOutsideWork() {
        let store = SnapshotFixtures.makeModelStore()

        store.homebrew.applySnapshotOperation(.running(label: "Upgrade Packages…"), log: [])

        XCTAssertEqual(store.tasks.outsideWork, "Upgrade Packages")
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.tasks.route(for: .homebrew))
        XCTAssertEqual(store.apps.busyCheck(), "Upgrade Packages")

        func label(isTask: Bool) -> String? {
            OutsideWork.label(
                clean: .idle, isRestoring: false, maintenance: [:], brew: .running(label: "Uninstall Casks…"),
                isBrewCleaningUp: false, brewRunIsTask: isTask
            )
        }
        XCTAssertEqual(label(isTask: false), "Uninstall Casks")
        XCTAssertNil(label(isTask: true))
        XCTAssertEqual(OutsideWork.label(
            clean: .idle, isRestoring: false, maintenance: [:], brew: .idle, isBrewCleaningUp: true, brewRunIsTask: true
        ), "Homebrew cleanup", "brew cleanup has no task screen yet")
    }

    func testAnUninstallWaitsForWorkWithoutATaskScreen() {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.uninstall(cask: SnapshotFixtures.brewCasks[1])
        let action = MaintenanceCatalog.restartFinder
        store.maintenance.applySnapshot(states: [action.id: .running])

        XCTAssertEqual(store.homebrew.taskRunWaitsFor, "Running: \(action.title)")
        XCTAssertNil(store.homebrew.busyCheck(), "Homebrew never waits for itself here")
        store.homebrew.confirmPendingOperation()

        XCTAssertNotNil(store.homebrew.pendingConfirmation, "The Review stays, with its button off")
        XCTAssertNil(store.homebrew.taskRun)
        XCTAssertFalse(store.homebrew.isOperationRunning)
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.brewBatch))

        store.maintenance.applySnapshot(states: [action.id: .success])
        XCTAssertNil(store.homebrew.taskRunWaitsFor)
    }

    // MARK: - A refused start

    func testAStartRefusedAtTheLastMomentKeepsTheReviewAndSaysWhy() async throws {
        let (vm, brew, _) = scriptedModel()
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }
        vm.uninstall(formula: formula("wget"))
        // Free when the button is clicked and when the run is made, busy when brew would start.
        var asked = 0
        vm.busyCheck = {
            asked += 1
            return asked > 2 ? "Uninstalling Tidepool" : nil
        }

        vm.confirmPendingOperation()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(asked, 3)
        XCTAssertNotNil(vm.pendingConfirmation)
        XCTAssertNil(vm.taskRun)
        XCTAssertFalse(vm.isOperationRunning)
        XCTAssertNil(Words.phase(of: vm.operationState), "Not a finished run")
        XCTAssertFalse(vm.showOperationSheet)
        XCTAssertTrue(vm.operationSummary.isEmpty)
        XCTAssertTrue(brew.commands.isEmpty)
        XCTAssertEqual(seen, [nil, status(.review, "Uninstall wget")])
        let shown = try XCTUnwrap(vm.pendingConfirmation.flatMap { BrewUninstallReviewText($0) })
        let footer = BrewTaskText.footer(shown, canConfirm: true, waitingFor: vm.taskRunWaitsFor, confirm: {})
        XCTAssertEqual(footer.note, "Waiting for “Uninstalling Tidepool”.")
        XCTAssertEqual(footer.primary?.isEnabled, false)
        subscription.cancel()
    }

    // MARK: - What the sheet used to prevent

    private var vlcRun: BrewTaskRun {
        BrewTaskRun(kind: .uninstall, runningTitle: "Uninstalling VLC from Homebrew", targets: [
            BrewTarget(token: "vlc", isFormula: false),
        ])
    }

    private func modelShowing(_ state: HomebrewManagerViewModel.OperationState, _ run: BrewTaskRun) -> HomebrewManagerViewModel {
        let vm = SnapshotFixtures.makeHomebrewModel()
        vm.applySnapshotOperation(state, log: [], run: run)
        return vm
    }

    func testNothingNewStartsWhileTheRunOrItsResultIsOnScreen() async {
        let vlc = BrewTarget(token: "vlc", isFormula: false)
        let read = vlcRun.starting([vlc]).ending([vlc]).reporting(BrewBatchReport(
            kind: .uninstall, targets: [vlc], exitedCleanly: [], outdatedBefore: [],
            after: BrewState(formulae: [], casks: [], outdated: []), wasStopped: false
        ))
        let cases: [(HomebrewManagerViewModel, String)] = [
            (modelShowing(.running(label: "Uninstall Casks…"), vlcRun), "Finish “Uninstalling VLC from Homebrew” first."),
            (modelShowing(.succeeded, read), "Close “Uninstalled vlc” first."),
        ]
        let app = InstalledApp(
            name: "Paint", bundleID: "com.example.paint", version: "1.0", buildVersion: "1", path: "/nonexistent/Paint.app",
            sizeBytes: 1, installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, isHomebrewManaged: true
        )
        for (vm, reason) in cases {
            var said: [String] = []
            vm.onRefusedRequest = { said.append($0) }

            vm.uninstall(formula: vm.formulae[0])
            vm.uninstall(cask: vm.casks[0])
            vm.requestUpgradeAll()
            vm.migrate(candidate: vm.migrationCandidates[0])
            vm.requestLeaveHomebrew(cask: vm.casks[0])
            guard case .reviewWaiting = await vm.answer(forUpdateOf: app) else { return XCTFail("\(reason): Update was not refused") }

            XCTAssertEqual(said, Array(repeating: reason, count: 6))
            XCTAssertNil(vm.pendingConfirmation, reason)
            XCTAssertNil(vm.leaving, reason)
        }
    }

    func testTicksReloadsAndLeaveWaitToo() {
        for state in [HomebrewManagerViewModel.OperationState.running(label: "Uninstall Casks…"), .stopped] {
            let vm = modelShowing(state, vlcRun)
            vm.selectedTab = .casks

            vm.toggleSelection(id: "vlc")
            vm.selectAllVisible()
            XCTAssertEqual(vm.selectedCount, 0, "A tick now would be lost when Done reads Homebrew again")

            vm.markStale()
            vm.loadIfNeeded()
            vm.refresh()
            vm.reloadFormulae()
            XCTAssertEqual(vm.loadState, .loaded)
            XCTAssertFalse(vm.isUpdatingList)
            XCTAssertTrue(vm.needsReload, "The reload waits for Done")

            vm.leaving = BrewLeaveTask(cask: vm.casks[0])
            vm.confirmLeaveHomebrew()
            XCTAssertEqual(vm.leaving?.isStarted, false, "Leave did not start")
            XCTAssertNotNil(vm.taskRun)
        }
    }

    func testBrewCleanupWaitsForTheRun() async {
        let brew = ScriptedBrew { _ in ScriptedBrew.ok("") }
        let vm = modelShowing(.running(label: "Uninstall Casks…"), vlcRun)
        let model = vm.makeCleanupModel(action: BrewCleanupAction(runner: brew.runner))

        model.startCleanUp()
        await model.cleanUp()

        XCTAssertNotEqual(model.phase, .running)
        XCTAssertFalse(vm.isCleaningUp)
        XCTAssertTrue(brew.commands.isEmpty, "Homebrew's own gate excuses its task; cleanup must not")
    }

    // MARK: - Quitting

    func testQuittingDuringTheRunAsksOnce() async throws {
        let (vm, brew, activity) = scriptedModel(hanging: "paint", left: ["paint"])
        let center = TaskCenter()
        center.attach(vm)
        var shown: [AppDestination] = []
        let watch = center.revealRequests.sink { shown.append($0) }
        requestUninstall([cask("paint", app: "Paint")], in: vm)
        vm.confirmPendingOperation()
        try await waitUntil { brew.commands.contains(["uninstall", "--cask", "paint"]) }
        XCTAssertEqual(center.running?.kind, .brewBatch)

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

        vm.stopOperation()
        try await waitUntil { !vm.isOperationRunning }
        XCTAssertFalse(activity.isChanging, "Stopped with brew's own signal and waited for")
        XCTAssertFalse(TaskQuitGuard(tasks: center).refusesQuit())
        watch.cancel()
    }
}
