import Combine
import XCTest
import PareCore
@testable import PareApp

/// Leave Homebrew on the task screen: its Review, the force-quit question, each Result and the copy Pare may still hold.
@MainActor
final class BrewLeaveTests: XCTestCase {
    private typealias Text = BrewLeaveText

    // MARK: - Fixtures

    private struct OpenApps: RunningAppsProviding {
        let apps: [RunningApp]
        func runningApps() -> [RunningApp] { apps }
    }

    /// Never quits when asked, and survives the force quit; counts how often it was forced.
    private struct StubbornApp: OpenAppQuitting {
        let forced: CallCounter
        func quit(_ pids: [Int32], ofAppAt path: String) async -> OpenAppQuitResult { .stillRunning([ProcessID(pid: 10, startMicros: 1)]) }
        func forceQuit(_ ids: [ProcessID], ofAppAt path: String) async -> Bool {
            forced.add()
            return false
        }
    }

    private struct NeverAsked: OpenAppQuitting {
        func quit(_ pids: [Int32], ofAppAt path: String) async -> OpenAppQuitResult { .refused }
        func forceQuit(_ ids: [ProcessID], ofAppAt path: String) async -> Bool { false }
    }

    /// The staging folder as each read finds it; the last answer repeats.
    private final class StagingFolder: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [[URL]]

        init(_ answers: [[URL]]) { self.answers = answers }

        func read() -> [URL] {
            lock.withLock { answers.count > 1 ? answers.removeFirst() : answers.first ?? [] }
        }
    }

    private static let copy = URL(fileURLWithPath: "/nonexistent/pare-fixture/leaving/pare-leave-paint-1/0/Paint.app")

    private func cask(_ token: String = "paint", path: String = "/nonexistent/pare-fixture/Applications/Paint.app") -> BrewCask {
        BrewCask(
            token: token, version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            installedAppPaths: [path], canLeaveHomebrew: true
        )
    }

    private func started(_ copies: [URL] = []) -> BrewLeaveTask {
        BrewLeaveTask(cask: cask()).started().keeping(copies)
    }

    private func scriptedRunner() -> BrewRunner {
        ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.emptyInfo
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return ScriptedBrew.ok("")
            }
        }.runner
    }

    private func makeApp() throws -> URL {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("LeaveTask-\(UUID().uuidString)/Paint.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        return app
    }

    /// A leave with the box ticked, stopped at the second question.
    private func makeLeaveWaitingForAnAnswer(
        activity: HomebrewActivity = HomebrewActivity(), forced: CallCounter = CallCounter()
    ) async throws -> HomebrewManagerViewModel {
        let app = try makeApp()
        let open = OpenApps(apps: [RunningApp(bundleIdentifier: nil, name: "Paint", bundleURL: app, processID: 10)])
        let vm = HomebrewManagerViewModel(
            runner: scriptedRunner(), activity: activity,
            makeLeaver: {
                CaskLeaveHomebrew(
                    applicationSearchPaths: [], fileManager: .default, uninstall: { _ in XCTFail("nothing may be uninstalled") },
                    runningApps: open, quitter: StubbornApp(forced: forced)
                )
            },
            strandedApps: { [] }
        )
        vm.requestLeaveHomebrew(cask: cask(path: app.path))
        vm.setLeaveQuitsApp(true)
        vm.confirmLeaveHomebrew()
        try await waitUntil { vm.forceQuitQuestion != nil }
        XCTAssertNotNil(vm.forceQuitQuestion)
        return vm
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// The card as the screen builds it: each button answers the question it was drawn for.
    private func makeCard(of vm: HomebrewManagerViewModel) throws -> InlineQuestion {
        let asked = try XCTUnwrap(vm.forceQuitQuestion)
        return Text.question(asked) { vm.answerForceQuit($0, to: asked.id) }
    }

    private func status(_ phase: TaskPhase, _ label: String, needsAnswer: Bool = false, hasProblems: Bool = false) -> TaskStatus {
        TaskStatus(
            destination: .homebrew, kind: .leaveHomebrew, phase: phase, label: label, needsAnswer: needsAnswer, hasProblems: hasProblems
        )
    }

    // MARK: - Review

    func testTheReviewKeepsEveryLineOfTheSheet() {
        XCTAssertEqual(Text.reviewLines(for: cask()), ["Keeps the app and its data.", "Homebrew stops upgrading it."])
        let busy = BrewCask(
            token: "paint", version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            canLeaveHomebrew: true, removesLaunchItems: true, closedAppIDs: ["com.example.paint"]
        )
        XCTAssertEqual(Text.reviewLines(for: busy), [
            "Keeps the app and its data.", "Homebrew stops upgrading it.",
            "Homebrew may quit open apps, and removes background items.",
        ])
        XCTAssertEqual(Text.quitTick, "Quit the app if it is running")

        let header = Text.header(BrewLeaveTask(cask: cask()), state: .idle, summary: [])
        XCTAssertEqual(header.title, "Leave Homebrew: paint")
        XCTAssertEqual(header.facts, "The app stays · Homebrew stops upgrading it")
        XCTAssertEqual(header.backTitle, "Homebrew")
    }

    /// With the box ticked, Return would quit an app; the button is not destructive, so the frame has to be told.
    func testThePrimaryNeedsAClick() {
        let footer = Text.reviewFooter(waitingFor: nil, confirm: {})
        let primary = footer.primary
        XCTAssertEqual(primary?.title, "Leave Homebrew")
        XCTAssertEqual(primary?.isDestructive, false)
        XCTAssertEqual(primary?.isEnabled, true)
        XCTAssertNil(footer.note)
        let plan = TaskKeyPlan.plan(phase: .review, primary: primary, hasQuestion: false, contentClaimsKeys: false)
        XCTAssertEqual(plan.enter, .nothing)
        XCTAssertEqual(plan.escape, .leave)

        let waiting = Text.reviewFooter(waitingFor: "Uninstalling Tidepool", confirm: {})
        XCTAssertEqual(waiting.primary?.isEnabled, false)
        XCTAssertEqual(waiting.note, "Waiting for “Uninstalling Tidepool”.")
    }

    func testAnotherPrimaryStillGetsReturn() {
        let harmless = TaskAction(title: "Go", run: {})
        XCTAssertEqual(TaskKeyPlan.plan(phase: .review, primary: harmless, hasQuestion: false, contentClaimsKeys: false).enter, .primary)
    }

    func testTheReviewIsATaskAndItsTickStartsOff() {
        let vm = HomebrewManagerViewModel(runner: scriptedRunner(), activity: HomebrewActivity(), strandedApps: { [] })
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }

        vm.requestLeaveHomebrew(cask: cask())
        XCTAssertEqual(vm.leaving?.quitsApp, false)
        XCTAssertEqual(vm.leaving?.isStarted, false)
        XCTAssertEqual(vm.shownTask, status(.review, "Leave Homebrew: paint"))

        vm.setLeaveQuitsApp(true)
        XCTAssertEqual(vm.leaving?.quitsApp, true)
        vm.refreshReview()
        XCTAssertEqual(vm.leaving?.quitsApp, true, "Coming back keeps the tick")

        vm.leaveTask()
        XCTAssertNil(vm.leaving)
        XCTAssertEqual(seen, [nil, status(.review, "Leave Homebrew: paint"), nil], "A tick is not a new status")
        subscription.cancel()
    }

    func testOneReviewAtATime() {
        let vm = HomebrewManagerViewModel(runner: scriptedRunner(), activity: HomebrewActivity(), strandedApps: { [] })
        var said: [String] = []
        vm.onRefusedRequest = { said.append($0) }
        vm.outdated = [BrewOutdatedPackage(
            name: "wget", installedVersions: ["1.0"], currentVersion: "2.0", pinned: false, isAutoUpdate: false, isFormula: true
        )]
        vm.requestLeaveHomebrew(cask: cask())

        vm.requestLeaveHomebrew(cask: cask("other"))
        vm.uninstall(cask: cask("other"))
        vm.requestUpgradeAll()

        XCTAssertEqual(vm.leaving?.cask.token, "paint", "The waiting Review is never replaced")
        XCTAssertNil(vm.pendingConfirmation)
        XCTAssertEqual(said, Array(repeating: "Finish “Leave Homebrew: paint” first.", count: 3))
    }

    func testNoLeaveWhileAnUpgradeAsksOrReports() {
        let vm = HomebrewManagerViewModel(runner: scriptedRunner(), activity: HomebrewActivity(), strandedApps: { [] })
        vm.outdated = [BrewOutdatedPackage(
            name: "wget", installedVersions: ["1.0"], currentVersion: "2.0", pinned: false, isAutoUpdate: false, isFormula: true
        )]
        vm.requestUpgradeAll()
        XCTAssertNotNil(vm.sheetConfirmation)
        vm.requestLeaveHomebrew(cask: cask())
        XCTAssertNil(vm.leaving)

        vm.cancelConfirmation()
        vm.showOperationSheet = true
        vm.requestLeaveHomebrew(cask: cask())
        XCTAssertNil(vm.leaving, "The report of an upgrade is still open")
    }

    func testTheStartWaitsForATaskAndForWorkWithoutAScreen() {
        for blocksAsTask in [true, false] {
            let vm = HomebrewManagerViewModel(runner: scriptedRunner(), activity: HomebrewActivity(), strandedApps: { [] })
            vm.requestLeaveHomebrew(cask: cask())
            if blocksAsTask {
                vm.busyCheck = { "Uninstalling Tidepool" }
            } else {
                vm.outsideWorkCheck = { OutsideWork.restoring }
            }

            vm.confirmLeaveHomebrew()

            XCTAssertEqual(vm.leaving?.isStarted, false, "The Review stays")
            XCTAssertFalse(vm.isOperationRunning)
            XCTAssertFalse(vm.showOperationSheet)
            XCTAssertEqual(vm.shownTask?.phase, .review)
        }
    }

    // MARK: - The question

    func testTheQuestionShowsOnTheCardAndInTheSidebar() async throws {
        let vm = try await makeLeaveWaitingForAnAnswer()

        let card = try makeCard(of: vm)
        XCTAssertEqual(card.title, "Paint didn't quit")
        XCTAssertEqual(card.detail, "Force quit it? Unsaved changes will be lost.")
        XCTAssertEqual(card.safe.title, "Cancel")
        XCTAssertEqual(card.risky?.title, "Force Quit")
        XCTAssertEqual(card.risky?.isDestructive, true)
        let keys = TaskKeyPlan.plan(phase: .progress, primary: nil, hasQuestion: true, contentClaimsKeys: false)
        XCTAssertEqual(keys, TaskKeyPlan(escape: .safeAnswer, enter: .safeAnswer), "Esc and Return both cancel")

        let shown = try XCTUnwrap(vm.shownTask)
        XCTAssertEqual(shown, status(.progress, "Leaving Homebrew: paint", needsAnswer: true))
        XCTAssertEqual(SidebarMark(status: shown, activity: nil)?.symbol, .needsAnswer)
        XCTAssertFalse(vm.showOperationSheet, "A leave never opens the operation sheet")

        vm.stopOperation()
        try await waitUntil { !vm.isOperationRunning }
    }

    /// A second click, on either button, must not reach the leave: its continuation resumes once.
    func testTheFirstClickAnswersAndLaterOnesDoNothing() async throws {
        for forcesFirst in [true, false] {
            let forced = CallCounter()
            let vm = try await makeLeaveWaitingForAnAnswer(forced: forced)
            let card = try makeCard(of: vm)

            if forcesFirst { card.risky?.run() } else { card.safe.run() }
            XCTAssertNil(vm.forceQuitQuestion)
            card.safe.run()
            card.risky?.run()
            try await waitUntil { !vm.isOperationRunning }

            XCTAssertEqual(forced.value, forcesFirst ? 1 : 0, "forcesFirst: \(forcesFirst)")
            switch vm.operationState {
            case .failed(let message) where forcesFirst: XCTAssertEqual(message, "Paint is still open. Nothing was changed.")
            case .stopped where !forcesFirst: XCTAssertEqual(vm.operationSummary, ["Paint is still open. Nothing was changed."])
            default: XCTFail("forcesFirst \(forcesFirst): \(vm.operationState)")
            }
            XCTAssertEqual(vm.shownTask?.phase, .result)
            XCTAssertEqual(vm.shownTask?.needsAnswer, false)
        }
    }

    func testStopAnswersCancel() async throws {
        let forced = CallCounter()
        let vm = try await makeLeaveWaitingForAnAnswer(forced: forced)
        let card = try makeCard(of: vm)

        vm.stopOperation()
        try await waitUntil { !vm.isOperationRunning }
        card.risky?.run()

        XCTAssertNil(vm.forceQuitQuestion)
        XCTAssertEqual(forced.value, 0, "A click after Stop forces nothing")
        XCTAssertEqual(vm.operationSummary, ["Stopped. The app stays installed."])
        XCTAssertEqual(vm.shownTask, status(.result, "Stopped leaving Homebrew: paint", hasProblems: true))
    }

    /// Quitting Pare stops every Homebrew operation; the question goes with it.
    func testQuittingAnswersCancel() async throws {
        let activity = HomebrewActivity()
        let forced = CallCounter()
        let vm = try await makeLeaveWaitingForAnAnswer(activity: activity, forced: forced)
        XCTAssertTrue(activity.isHoldingApp, "Quitting is asked about as before")
        let card = try makeCard(of: vm)

        activity.stopAll()
        try await waitUntil { !vm.isOperationRunning && !activity.isChanging }
        card.risky?.run()

        XCTAssertNil(vm.forceQuitQuestion)
        XCTAssertEqual(forced.value, 0)
        XCTAssertEqual(vm.operationSummary, ["Stopped. The app stays installed."])
        XCTAssertFalse(activity.isHoldingApp)
    }

    /// Another page, and coming back, are not answers: the leave keeps waiting and nothing is forced.
    func testSwitchingPagesKeepsTheQuestionOpen() async throws {
        let forced = CallCounter()
        let vm = try await makeLeaveWaitingForAnAnswer(forced: forced)
        let center = TaskCenter()
        center.attach(vm)
        let asked = try XCTUnwrap(vm.forceQuitQuestion?.id)

        center.didReturn(to: .homebrew)
        center.leaveTask(in: .homebrew)
        vm.leaveTask()
        vm.refreshReview()
        vm.cancelLeaveHomebrew()
        vm.dismissOperation()
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(vm.forceQuitQuestion?.id, asked)
        XCTAssertTrue(vm.isOperationRunning)
        XCTAssertEqual(forced.value, 0)
        XCTAssertEqual(center.statuses[.homebrew]?.needsAnswer, true)
        XCTAssertEqual(center.running?.kind, .leaveHomebrew)
        XCTAssertEqual(center.route(for: .homebrew), .task(.leaveHomebrew))

        vm.stopOperation()
        try await waitUntil { !vm.isOperationRunning }
        XCTAssertEqual(center.statuses[.homebrew]?.needsAnswer, false)
    }

    // MARK: - Result

    func testEachResultKeepsItsWords() {
        let leaving = started()
        let cases: [(state: Text.State, summary: [String], title: String, facts: String?, lines: [String], label: String)] = [
            (.succeeded, ["paint left Homebrew. The app stays."], "paint left Homebrew", "The app stays.", [], "paint left Homebrew"),
            (.stopped, ["Stopped. The app stays installed."], "Stopped", "The app stays installed.", [],
             "Stopped leaving Homebrew: paint"),
            (.stopped, ["Paint is still open. Nothing was changed."], "Stopped", "Paint is still open. Nothing was changed.", [],
             "Stopped leaving Homebrew: paint"),
            (.failed("Homebrew uninstall failed: boom"), [], "Operation Failed", nil, ["Homebrew uninstall failed: boom"],
             "Could not leave Homebrew: paint"),
        ]
        for (index, test) in cases.enumerated() {
            let header = Text.header(leaving, state: test.state, summary: test.summary)
            XCTAssertEqual(header.title, test.title, "case \(index)")
            XCTAssertEqual(header.facts, test.facts, "case \(index)")
            XCTAssertEqual(Text.resultLines(leaving, state: test.state, summary: test.summary), test.lines, "case \(index)")
            let isSuccess = index == 0
            XCTAssertEqual(
                Text.status(leaving: leaving, state: test.state, asksForceQuit: false),
                status(.result, test.label, hasProblems: !isSuccess), "case \(index)"
            )
            let footer = Text.resultFooter(leaving) { _ in }
            XCTAssertTrue(footer.warnings.isEmpty && footer.secondary.isEmpty, "case \(index): no copy, no line")
        }
        XCTAssertEqual(Text.left("paint"), "paint left Homebrew. The app stays.")
        XCTAssertEqual(Text.stopped, "Stopped. The app stays installed.")
    }

    /// The copy can be the only one left, so its line sits in the footer and is read out, whatever the end was.
    func testAKeptCopyIsNamedWithShowInFinder() {
        let leaving = started([Self.copy])
        let failure = "Could not restore /Applications/Paint.app: no room. A copy is at \(Self.copy.path)."
        for state in [Text.State.failed(failure), .stopped, .succeeded] {
            var shown: [URL] = []
            let footer = Text.resultFooter(leaving) { shown = $0 }
            XCTAssertEqual(footer.warnings, ["Pare still has a copy of Paint.app."], "\(state)")
            XCTAssertEqual(footer.secondary.map(\.title), ["Show in Finder"], "\(state)")
            footer.secondary.first?.run()
            XCTAssertEqual(shown, [Self.copy], "\(state)")

            let summary = BrewRunText.isSuccess(state) ? [Text.left("paint")] : []
            XCTAssertEqual(Text.resultLines(leaving, state: state, summary: summary).last, StrandedAppNotice.detail, "\(state)")
            let header = Text.header(leaving, state: state, summary: summary)
            XCTAssertTrue(header.announcement.contains("Pare still has a copy of Paint.app."), "\(state)")
            XCTAssertEqual(Text.status(leaving: leaving, state: state, asksForceQuit: false)?.hasProblems, true, "\(state)")
        }
        XCTAssertEqual(Text.resultLines(leaving, state: .failed(failure), summary: []), [failure, StrandedAppNotice.detail])
    }

    /// A copy from an earlier leave is not this run's; a new one is, and it is there before the Result shows.
    func testTheRunNamesOnlyTheCopiesItLeftBehind() async throws {
        let old = URL(fileURLWithPath: "/nonexistent/pare-fixture/leaving/pare-leave-draw-1/0/Draw.app")
        let folder = StagingFolder([[old], [old, Self.copy]])
        let vm = HomebrewManagerViewModel(
            runner: scriptedRunner(), activity: HomebrewActivity(),
            makeLeaver: {
                CaskLeaveHomebrew(
                    applicationSearchPaths: [], fileManager: .default, uninstall: { _ in XCTFail("nothing may be uninstalled") },
                    runningApps: OpenApps(apps: []), quitter: NeverAsked()
                )
            },
            strandedApps: { folder.read() }
        )
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }
        // Its app is missing, so the leave fails before it stages anything.
        vm.requestLeaveHomebrew(cask: cask())
        vm.confirmLeaveHomebrew()
        XCTAssertEqual(vm.leaving?.isStarted, true)
        try await waitUntil { !vm.isOperationRunning }

        XCTAssertEqual(vm.leaving?.keptCopies, [Self.copy])
        let result = status(.result, "Could not leave Homebrew: paint", hasProblems: true)
        XCTAssertEqual(seen, [nil, status(.review, "Leave Homebrew: paint"), status(.progress, "Leaving Homebrew: paint"), result])
        guard case .failed(let message) = vm.operationState else { return XCTFail("\(vm.operationState)") }
        XCTAssertEqual(message, CaskLeaveError.cannotKeepApp(token: "paint").localizedDescription)
        subscription.cancel()
    }

    func testALeaveThatWorksEndsWithTheAppInPlace() async throws {
        let app = try makeApp()
        let vm = HomebrewManagerViewModel(
            runner: scriptedRunner(), activity: HomebrewActivity(),
            makeLeaver: {
                CaskLeaveHomebrew(
                    applicationSearchPaths: [], fileManager: .default,
                    uninstall: { _ in _ = try? FileManager.default.removeItem(at: app) },
                    runningApps: OpenApps(apps: []), quitter: NeverAsked()
                )
            },
            strandedApps: { [] }
        )
        let leftCask = cask(path: app.path)
        vm.casks = [leftCask]
        vm.requestLeaveHomebrew(cask: leftCask)
        vm.confirmLeaveHomebrew()
        try await waitUntil { !vm.isOperationRunning }

        XCTAssertEqual(vm.operationSummary, ["paint left Homebrew. The app stays."])
        XCTAssertEqual(vm.shownTask, status(.result, "paint left Homebrew"))
        XCTAssertTrue(vm.casks.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
        XCTAssertEqual(vm.leaving?.keptCopies, [])
        XCTAssertFalse(vm.showOperationSheet)
    }

    // MARK: - One owner

    func testNothingElseStartsDuringALeaveOrItsUnreadResult() async {
        let app = InstalledApp(
            name: "Paint", bundleID: "com.example.paint", version: "1.0", buildVersion: "1", path: "/nonexistent/Paint.app",
            sizeBytes: 1, installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, isHomebrewManaged: true
        )
        let cases: [(Text.State, String)] = [
            (.running(label: "Leaving Homebrew: paint…"), "Finish “Leaving Homebrew: paint” first."),
            (.succeeded, "Close “paint left Homebrew” first."),
        ]
        for (state, reason) in cases {
            let vm = SnapshotFixtures.makeHomebrewModel()
            vm.applySnapshotLeave(started(), state: state, log: [])
            vm.selectedTab = .casks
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
            XCTAssertEqual(vm.leaving?.cask.token, "paint", reason)

            vm.toggleSelection(id: "vlc")
            vm.selectAllVisible()
            XCTAssertEqual(vm.selectedCount, 0, reason)
            vm.markStale()
            vm.loadIfNeeded()
            vm.refresh()
            vm.reloadFormulae()
            XCTAssertEqual(vm.loadState, .loaded, reason)
            XCTAssertFalse(vm.isUpdatingList, reason)
            XCTAssertTrue(vm.needsReload, "The reload waits for Done")
        }
    }

    func testTheLeaveIsATaskAndNotOutsideWork() {
        let store = SnapshotFixtures.makeModelStore()

        store.homebrew.requestLeaveHomebrew(cask: cask())
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.leaveHomebrew))
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.homebrew.taskRunWaitsFor)

        store.homebrew.applySnapshotLeave(started(), state: .running(label: "Leaving Homebrew: paint…"), log: [])
        XCTAssertNil(store.tasks.outsideWork, "Counted once, as a task")
        XCTAssertEqual(store.tasks.running, status(.progress, "Leaving Homebrew: paint"))
        XCTAssertEqual(store.apps.busyCheck(), "Leaving Homebrew: paint")
        XCTAssertEqual(store.cleanup.busyCheck(), "Leaving Homebrew: paint")
        XCTAssertNil(store.homebrew.busyCheck(), "Homebrew never waits for itself")

        store.homebrew.applySnapshotLeave(started(), state: .succeeded, log: [], summary: [Text.left("paint")])
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.tasks.outsideWork)
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.leaveHomebrew), "The Result keeps the slot")

        store.homebrew.leaveTask()
        XCTAssertNil(store.tasks.route(for: .homebrew))
        XCTAssertNil(store.homebrew.leaving)
    }

    /// One run, one question: `HomebrewQuitGuard` asks, stops the leave and refuses while the app is held.
    func testTheTaskGuardLeavesQuittingToTheHomebrewGuard() {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.applySnapshotLeave(started(), state: .running(label: "Leaving Homebrew: paint…"), log: [])

        XCTAssertFalse(TaskQuitGuard(tasks: store.tasks).refusesQuit())
        XCTAssertNil(store.tasks.notice)
    }

    func testALeaveWaitsForWorkWithoutATaskScreen() {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.requestLeaveHomebrew(cask: cask())
        let action = MaintenanceCatalog.restartFinder
        store.maintenance.applySnapshot(states: [action.id: .running])

        XCTAssertEqual(store.homebrew.taskRunWaitsFor, "Running: \(action.title)")
        store.homebrew.confirmLeaveHomebrew()

        XCTAssertEqual(store.homebrew.leaving?.isStarted, false, "The Review stays, with its button off")
        XCTAssertFalse(store.homebrew.isOperationRunning)
    }
}
