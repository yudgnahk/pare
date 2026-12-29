import AppKit
import Combine
import XCTest
import PareCore
@testable import PareApp

/// `brew cleanup` on the task screen: the preview, the second look, the run and how it ends.
@MainActor
final class BrewCleanupTaskTests: XCTestCase {
    private typealias Text = BrewCleanupText

    private typealias Fixture = BrewCleanupFixture

    /// Counts the previews asked for, so a script can answer the second one differently.
    private final class Previews: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func next() -> Int {
            lock.withLock {
                count += 1
                return count
            }
        }
    }

    /// A preview that never answers and says when it was stopped.
    private final class HangingPreview: ProcessRunning, @unchecked Sendable {
        private let lock = NSLock()
        private var started = false
        private var cancelled = false

        var hasStarted: Bool { lock.withLock { started } }
        var wasCancelled: Bool { lock.withLock { cancelled } }

        func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
            lock.withLock { started = true }
            do {
                try await Task.sleep(nanoseconds: 60_000_000_000)
            } catch {
                lock.withLock { cancelled = true }
                throw error
            }
            return ScriptedBrew.ok("")
        }

        func streamLines(
            executablePath: String, arguments: [String], environment: [String: String]?
        ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
            AsyncThrowingStream { $0.finish() }
        }
    }

    /// Answers the preview and `brew cleanup`; every other command fails, so Done never reads the real Applications folder.
    private func scripted(
        preview: @escaping @Sendable (Int) -> ProcessResult? = { _ in ScriptedBrew.ok(BrewCleanupFixture.listing) },
        cleanup: ProcessResult? = ScriptedBrew.ok("Removing: /opt/homebrew/Cellar/jq/1.6... (18 files, 1.1MB)\n")
    ) -> ScriptedBrew {
        let previews = Previews()
        return ScriptedBrew { arguments in
            switch arguments {
            case BrewCleanupAction.previewArguments: return preview(previews.next())
            case BrewCleanupAction.cleanupArguments: return cleanup
            default: return BrewCleanupFixture.failure
            }
        }
    }

    private func makeModel(_ runner: BrewRunner) -> HomebrewManagerViewModel {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pare-brew-cleanup-tests")
        return HomebrewManagerViewModel(
            runner: runner, activity: HomebrewActivity(), updater: BrewCatalogUpdater(runner: runner, cacheDirectory: folder)
        )
    }

    /// A Review with its list on screen.
    private func makeReadyModel(_ brew: ScriptedBrew) async throws -> HomebrewManagerViewModel {
        let vm = makeModel(brew.runner)
        vm.requestCleanup()
        try await waitUntil { vm.cleanup?.preview != nil }
        return vm
    }

    private func footer(of vm: HomebrewManagerViewModel) throws -> TaskFooterModel {
        Text.reviewFooter(
            try XCTUnwrap(vm.cleanup), waitingFor: vm.taskRunWaitsFor, arm: vm.armCleanupConfirm, confirm: vm.confirmCleanup
        )
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func status(_ phase: TaskPhase, _ label: String, hasProblems: Bool = false) -> TaskStatus {
        TaskStatus(destination: .homebrew, kind: .brewCleanup, phase: phase, label: label, hasProblems: hasProblems)
    }

    private var ready: BrewCleanupTask { BrewCleanupTask().showing(.ready(Fixture.preview)) }

    // MARK: - Review

    func testTheReviewAsksHomebrewAndListsWhatItNamed() async throws {
        let brew = scripted()
        let vm = makeModel(brew.runner)

        vm.requestCleanup()
        let asking = try XCTUnwrap(vm.cleanup)
        XCTAssertEqual(asking.step, .previewing)
        XCTAssertEqual(Text.message(asking), "Asking Homebrew what it would remove…")
        XCTAssertEqual(vm.shownTask, status(.review, "Old Versions & Downloads"))
        XCTAssertNil(try footer(of: vm).primary, "Nothing to confirm before the list is there")

        try await waitUntil { vm.cleanup?.preview != nil }
        let task = try XCTUnwrap(vm.cleanup)
        XCTAssertEqual(task.preview?.items.map(\.path), ["/opt/homebrew/Cellar/jq/1.6", "/opt/homebrew/Cellar/wget/1.21"])
        XCTAssertEqual(Text.total(Fixture.preview), "Total: about \(ScanReportPresenter.formatBytes(Fixture.preview.totalBytes))")
        XCTAssertNil(Text.message(task))
        let header = Text.header(task)
        XCTAssertEqual(header.title, "Old Versions & Downloads")
        XCTAssertEqual(header.facts, "brew cleanup removes outdated versions and old cached downloads.")
        XCTAssertEqual(header.backTitle, AppDestination.homebrew.title)
        XCTAssertTrue(header.announcement.hasSuffix(Text.total(Fixture.preview)))
        XCTAssertEqual(brew.commands, [["cleanup", "-n"]], "Only the dry run")
    }

    func testNothingToCleanAndAFailedPreviewHaveNoButton() async throws {
        let empty = makeModel(scripted(preview: { _ in ScriptedBrew.ok("") }).runner)
        empty.requestCleanup()
        try await waitUntil { empty.cleanup?.step == .nothingToClean }
        XCTAssertEqual(Text.message(try XCTUnwrap(empty.cleanup)), "Homebrew has nothing to clean up.")
        XCTAssertEqual(empty.shownTask, status(.review, "Old Versions & Downloads"))
        XCTAssertNil(try footer(of: empty).primary)
        XCTAssertNil(try footer(of: empty).confirm)

        let failed = makeModel(scripted(preview: { _ in BrewCleanupFixture.failure }).runner)
        failed.requestCleanup()
        try await waitUntil { failed.cleanup?.step != .previewing }
        let task = try XCTUnwrap(failed.cleanup)
        guard case .failed(let text) = task.step else { return XCTFail("expected a failure, got \(task.step)") }
        XCTAssertTrue(text.hasPrefix("Could not preview Homebrew cleanup: "), text)
        XCTAssertEqual(Text.message(task), text, "In full, in the content")
        XCTAssertEqual(task.phase, .review, "Nothing ran, so it is no Result")
        XCTAssertNil(try footer(of: failed).primary)
    }

    // MARK: - The second look

    func testTheRunNeedsAClickOnTheArmedFooter() async throws {
        let brew = scripted(cleanup: nil)
        let vm = try await makeReadyModel(brew)

        let resting = try footer(of: vm)
        let primary = try XCTUnwrap(resting.primary)
        XCTAssertEqual(primary.title, "Clean Up with Homebrew")
        XCTAssertTrue(primary.isDestructive)
        XCTAssertEqual(resting.confirm?.isArmed, false)
        let keys = TaskKeyPlan.plan(phase: .review, primary: primary, hasQuestion: false, contentClaimsKeys: false)
        XCTAssertEqual(keys.enter, .nothing, "Return never opens the question")

        vm.confirmCleanup()
        XCTAssertEqual(vm.cleanup?.phase, .review, "Not armed: nothing starts")

        primary.run()
        XCTAssertEqual(vm.cleanup?.isConfirmArmed, true)
        XCTAssertEqual(vm.cleanup?.phase, .review, "The primary only asks")
        let armed = try XCTUnwrap(try footer(of: vm).confirm)
        XCTAssertTrue(armed.isArmed)
        XCTAssertEqual(armed.confirmTitle, "Clean Up")
        XCTAssertEqual(
            armed.question, "Deletes 2 items (~\(ScanReportPresenter.formatBytes(Fixture.preview.totalBytes))). Not via the Trash."
        )
        // The armed confirm owns both keys and answers them with Cancel.
        let armedKeys = TaskKeyPlan.plan(phase: .review, primary: primary, hasQuestion: false, contentClaimsKeys: true)
        XCTAssertEqual(armedKeys, TaskKeyPlan(escape: .content, enter: .content))

        armed.setArmed(false)
        XCTAssertEqual(vm.cleanup?.isConfirmArmed, false)
        XCTAssertEqual(brew.commands, [["cleanup", "-n"]])

        vm.armCleanupConfirm(true)
        try XCTUnwrap(try footer(of: vm).confirm).run()
        XCTAssertEqual(vm.shownTask, status(.progress, "Homebrew cleanup"))
        XCTAssertEqual(vm.cleanup?.isConfirmArmed, false)

        vm.stopCleanup()
        try await waitUntil { vm.cleanup?.phase == .result }
    }

    func testTheQuestionCountsOneItem() {
        let one = BrewCleanupPreview.parse("Would remove: /opt/homebrew/Cellar/jq/1.6 (18 files, 1.1MB)")
        XCTAssertTrue(Text.question(one).hasPrefix("Deletes 1 item (~"), Text.question(one))
    }

    func testOnlyAListOnScreenCanBeArmed() {
        XCTAssertFalse(BrewCleanupTask().armed(true).isConfirmArmed, "Still asking")
        XCTAssertFalse(BrewCleanupTask().showing(.nothingToClean).armed(true).isConfirmArmed)
        XCTAssertFalse(BrewCleanupTask().showing(.failed("No.")).armed(true).isConfirmArmed)
        XCTAssertTrue(ready.armed(true).isConfirmArmed)
        XCTAssertFalse(ready.armed(true).showing(.ready(Fixture.preview)).isConfirmArmed, "A new answer closes the question")
        XCTAssertFalse(ready.started().armed(true).isConfirmArmed, "Not after the run began")
    }

    func testANewPreviewClosesTheQuestionAndSwitchesTheButtonOff() async throws {
        let brew = scripted()
        let vm = try await makeReadyModel(brew)
        vm.armCleanupConfirm(true)
        XCTAssertEqual(vm.cleanup?.isConfirmArmed, true)

        vm.refreshReview()

        XCTAssertEqual(vm.cleanup?.step, .previewing)
        XCTAssertEqual(vm.cleanup?.isConfirmArmed, false)
        XCTAssertNil(try footer(of: vm).primary, "Off until the new list is there")
        vm.armCleanupConfirm(true)
        vm.confirmCleanup()
        XCTAssertEqual(vm.cleanup?.phase, .review, "Nothing to confirm while Homebrew is asked")

        try await waitUntil { vm.cleanup?.preview != nil }
        XCTAssertEqual(vm.cleanup?.isConfirmArmed, false)
        XCTAssertNotNil(try footer(of: vm).primary)
        XCTAssertEqual(brew.commands, [["cleanup", "-n"], ["cleanup", "-n"]])
    }

    func testComingBackToTheReviewAsksAgainThroughTheTaskCenter() async throws {
        let vm = try await makeReadyModel(scripted())
        let center = TaskCenter()
        center.attach(vm)
        vm.armCleanupConfirm(true)

        center.didReturn(to: .homebrew)

        XCTAssertEqual(vm.cleanup?.step, .previewing)
        XCTAssertEqual(vm.cleanup?.isConfirmArmed, false)
        try await waitUntil { vm.cleanup?.preview != nil }
    }

    // MARK: - Leaving the Review

    func testLeavingTheReviewStopsThePreviewAndReadsNothingAgain() async throws {
        let hanging = HangingPreview()
        let vm = makeModel(BrewRunner(brewPath: "/fake/bin/brew", processRunner: hanging))
        vm.requestCleanup()
        try await waitUntil { hanging.hasStarted }

        vm.leaveTask()

        XCTAssertNil(vm.cleanup)
        XCTAssertNil(vm.shownTask)
        try await waitUntil { hanging.wasCancelled }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(vm.cleanup, "A stopped preview never answers")
        XCTAssertEqual(vm.loadState, .idle, "Cancel changed nothing, so nothing is read again")
    }

    func testCancellingAReadReviewRunsNothing() async throws {
        let brew = scripted()
        let vm = try await makeReadyModel(brew)
        vm.armCleanupConfirm(true)

        vm.leaveTask()

        XCTAssertNil(vm.cleanup)
        XCTAssertEqual(vm.loadState, .idle)
        XCTAssertEqual(brew.commands, [["cleanup", "-n"]])
    }

    // MARK: - The run

    func testAFinishedRunSaysWhatItFreedAndDoneReadsHomebrewAgain() async throws {
        let brew = scripted()
        let vm = try await makeReadyModel(brew)
        vm.armCleanupConfirm(true)

        vm.confirmCleanup()
        XCTAssertEqual(vm.cleanup?.phase, .progress, "Progress at once, so nothing else can start in between")
        try await waitUntil { vm.cleanup?.phase == .result }

        let task = try XCTUnwrap(vm.cleanup)
        XCTAssertEqual(task.step, .finished(freedBytes: Fixture.preview.totalBytes))
        XCTAssertEqual(Text.title(task), "Homebrew cleanup finished")
        XCTAssertEqual(Text.facts(task), "About \(ScanReportPresenter.formatBytes(Fixture.preview.totalBytes)) freed.")
        XCTAssertEqual(vm.shownTask, status(.result, "Homebrew cleanup finished"))
        // The run asks for the list again before it deletes, as `BrewCleanupAction.run` promises.
        XCTAssertEqual(brew.commands, [["cleanup", "-n"], ["cleanup", "-n"], ["cleanup"]])
        try await waitUntil { vm.operationLog == ["Removing: /opt/homebrew/Cellar/jq/1.6... (18 files, 1.1MB)"] }

        vm.leaveTask()
        XCTAssertNil(vm.cleanup)
        XCTAssertTrue(vm.operationLog.isEmpty)
        XCTAssertEqual(vm.loadState, .loading, "Done reads Homebrew again")
        try await waitUntil { vm.loadState != .loading }
    }

    func testAListThatGrewComesBackToTheReview() async throws {
        let longer = BrewCleanupFixture.listing + "\nWould remove: /opt/homebrew/Cellar/wget/1.24.5 (91 files, 4.5MB)"
        let brew = scripted(preview: { ScriptedBrew.ok($0 == 1 ? BrewCleanupFixture.listing : longer) })
        let vm = try await makeReadyModel(brew)
        vm.armCleanupConfirm(true)
        vm.confirmCleanup()
        try await waitUntil { vm.cleanup?.phase == .review }

        XCTAssertFalse(brew.commands.contains(["cleanup"]), "Nothing was deleted")
        XCTAssertEqual(vm.cleanup?.preview, BrewCleanupPreview.parse(longer))
        XCTAssertEqual(try footer(of: vm).warnings, [Text.listChanged])
        XCTAssertEqual(try footer(of: vm).confirm?.isArmed, false, "The new list needs its own two clicks")

        vm.armCleanupConfirm(true)
        vm.confirmCleanup()
        try await waitUntil { vm.cleanup?.phase == .result }
        XCTAssertEqual(brew.commands.last, ["cleanup"], "The same list again runs")
    }

    func testARunThatFindsNothingLeftDeletesNothing() async throws {
        let brew = scripted(preview: { $0 == 1 ? ScriptedBrew.ok(BrewCleanupFixture.listing) : ScriptedBrew.ok("") })
        let vm = try await makeReadyModel(brew)
        vm.armCleanupConfirm(true)

        vm.confirmCleanup()
        try await waitUntil { vm.cleanup?.phase == .result }

        let task = try XCTUnwrap(vm.cleanup)
        XCTAssertEqual(task.step, .nothingToClean)
        XCTAssertEqual(Text.message(task), "Homebrew has nothing to clean up.")
        XCTAssertEqual(vm.shownTask, status(.result, "Old Versions & Downloads"))
        XCTAssertFalse(brew.commands.contains(["cleanup"]))
    }

    func testStopAndTheTimeLimitBothEndTheRun() async throws {
        for stops in [true, false] {
            let brew = scripted(cleanup: nil)
            let vm = try await makeReadyModel(brew)
            if !stops { vm.cleanupAction = BrewCleanupAction(runner: brew.runner, cleanupTimeoutSeconds: 0.5) }
            vm.armCleanupConfirm(true)
            vm.confirmCleanup()
            try await waitUntil { brew.commands.contains(["cleanup"]) }

            if stops {
                XCTAssertEqual(Text.facts(try XCTUnwrap(vm.cleanup)), "Homebrew is working…")
                vm.stopCleanup()
                let stopping = try XCTUnwrap(vm.cleanup)
                XCTAssertTrue(stopping.isStopping)
                XCTAssertEqual(Text.facts(stopping), "Stopping…")
                let footer = Text.progressFooter(stopping, stop: {})
                XCTAssertEqual(footer.secondary.map(\.title), ["Stop"])
                XCTAssertEqual(footer.secondary.first?.isEnabled, false, "Stop was clicked")
                XCTAssertEqual(footer.note, "Stopping…")
            }
            try await waitUntil { vm.cleanup?.phase == .result }

            let task = try XCTUnwrap(vm.cleanup)
            XCTAssertFalse(task.isStopping)
            if stops {
                XCTAssertEqual(task.step, .stopped)
                XCTAssertEqual(Text.title(task), "Stopped")
                XCTAssertEqual(Text.facts(task), "What Homebrew already removed is gone; the rest is untouched.")
                XCTAssertEqual(vm.shownTask, status(.result, "Homebrew cleanup stopped", hasProblems: true))
            } else {
                guard case .failed(let text) = task.step else { return XCTFail("expected a failure, got \(task.step)") }
                XCTAssertTrue(text.hasPrefix("Homebrew cleanup failed: Homebrew did not finish within"), text)
                XCTAssertEqual(Text.title(task), "Operation Failed")
                XCTAssertEqual(Text.message(task), text)
                XCTAssertEqual(vm.shownTask, status(.result, "Homebrew cleanup failed", hasProblems: true))
            }
        }
    }

    func testStopOnlyWorksInProgress() async throws {
        let vm = try await makeReadyModel(scripted())
        vm.stopCleanup()
        XCTAssertEqual(vm.cleanup?.isStopping, false)
        XCTAssertFalse(ready.stopping().isStopping)
        XCTAssertTrue(ready.started().stopping().isStopping)
        XCTAssertEqual(Text.progressFooter(ready.started(), stop: {}).secondary.first?.isEnabled, true)
    }

    func testEveryEndHasItsWords() {
        let ran = ready.started()
        XCTAssertEqual(Text.title(ran), "Cleaning Up with Homebrew")
        XCTAssertEqual(Text.status(ran), status(.progress, "Homebrew cleanup"))

        let late = ran.ended(.stillRunning)
        XCTAssertEqual(Text.title(late), "Homebrew has not stopped yet")
        XCTAssertEqual(Text.facts(late), "It may still be working.")
        XCTAssertEqual(Text.status(late), status(.result, "Homebrew has not stopped yet", hasProblems: true))

        XCTAssertEqual(Text.end(of: CancellationError()), .stopped)
        let timedOut = BrewCleanupError.timedOut(seconds: 600)
        XCTAssertEqual(
            Text.end(of: timedOut), .failed("Homebrew cleanup failed: Homebrew did not finish within 600 seconds and was stopped.")
        )
        let failed = ran.ended(Text.end(of: timedOut))
        XCTAssertNil(Text.facts(failed), "Too long for the header")
        XCTAssertEqual(Text.header(failed).announcement, "Operation Failed \(Text.runFailed(timedOut))")

        XCTAssertEqual(Text.status(ran.ended(.finished(freedBytes: 1))), status(.result, "Homebrew cleanup finished"))
        XCTAssertNil(Text.status(nil))
    }

    // MARK: - One task at a time

    func testTheStartWaitsForATaskAndForWorkWithoutAScreen() async throws {
        for blocksAsTask in [true, false] {
            let brew = scripted()
            let vm = try await makeReadyModel(brew)
            vm.armCleanupConfirm(true)
            if blocksAsTask {
                vm.busyCheck = { "Uninstalling Tidepool" }
            } else {
                vm.outsideWorkCheck = { OutsideWork.restoring }
            }
            let waiting = blocksAsTask ? "Waiting for “Uninstalling Tidepool”." : "Waiting for “Restoring from History”."
            XCTAssertEqual(try footer(of: vm).confirm?.isArmed, false, "No question over a start that must wait")

            vm.confirmCleanup()

            XCTAssertEqual(vm.shownTask, status(.review, "Old Versions & Downloads"), "The Review stays")
            XCTAssertEqual(vm.cleanup?.isConfirmArmed, false)
            XCTAssertEqual(try footer(of: vm).note, waiting)
            XCTAssertEqual(try footer(of: vm).primary?.isEnabled, false)
            XCTAssertEqual(brew.commands, [["cleanup", "-n"]])
        }
    }

    func testNothingElseStartsWhileACleanupHoldsTheScreen() async {
        let app = InstalledApp(
            name: "Paint", bundleID: "com.example.paint", version: "1.0", buildVersion: "1", path: "/nonexistent/Paint.app",
            sizeBytes: 1, installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, isHomebrewManaged: true
        )
        let cases: [(BrewCleanupTask, String)] = [
            (ready, "Finish “Old Versions & Downloads” first."),
            (ready.started(), "Finish “Homebrew cleanup” first."),
            (ready.started().ended(.finished(freedBytes: 1)), "Close “Homebrew cleanup finished” first."),
        ]
        for (task, reason) in cases {
            let vm = SnapshotFixtures.makeHomebrewModel()
            vm.applySnapshotCleanup(task)
            vm.selectedTab = .casks
            var said: [String] = []
            vm.onRefusedRequest = { said.append($0) }

            vm.uninstall(formula: vm.formulae[0])
            vm.uninstall(cask: vm.casks[0])
            vm.requestUpgradeAll()
            vm.migrate(candidate: vm.migrationCandidates[0])
            vm.requestLeaveHomebrew(cask: vm.casks[0])
            vm.requestCleanup()
            guard case .reviewWaiting = await vm.planUpdates(of: [app]) else { return XCTFail("\(reason): Update was not refused") }
            XCTAssertEqual(said, Array(repeating: reason, count: 7))
            XCTAssertNil(vm.pendingConfirmation, reason)
            XCTAssertNil(vm.leaving, reason)
            XCTAssertEqual(vm.cleanup, task, reason)

            vm.toggleSelection(id: "vlc")
            vm.selectAllVisible()
            XCTAssertEqual(vm.selectedCount, 0, reason)
            vm.markStale()
            vm.loadIfNeeded()
            vm.refresh()
            vm.reloadFormulae()
            XCTAssertEqual(vm.loadState, .loaded, reason)
            XCTAssertFalse(vm.isUpdatingList, reason)
            XCTAssertTrue(vm.needsReload, "The reload waits for the task")
        }
    }

    func testNoCleanupOpensWhileAnotherHomebrewTaskHoldsTheScreen() {
        typealias Prepare = @MainActor (HomebrewManagerViewModel) -> Void
        let cases: [(name: String, prepare: Prepare)] = [
            ("uninstall Review", { $0.uninstall(cask: $0.casks[0]) }),
            ("leave Review", { $0.requestLeaveHomebrew(cask: $0.casks[0]) }),
            ("an upgrade's Review waits", { model in
                model.updateReview = { TaskStatus(destination: .homebrew, kind: .appUpdates, phase: .review, label: "Upgrade 3 packages") }
            }),
            ("an upgrade runs", { $0.applySnapshotOperation(.running(label: "Upgrade Packages…"), log: []) }),
            ("the list updates", { $0.applySnapshotUpdating(line: "Updating Homebrew...") }),
        ]
        for testCase in cases {
            let vm = SnapshotFixtures.makeHomebrewModel()
            testCase.prepare(vm)
            let before = vm.shownTask
            var said: [String] = []
            vm.onRefusedRequest = { said.append($0) }

            vm.requestCleanup()

            XCTAssertNil(vm.cleanup, testCase.name)
            XCTAssertEqual(vm.shownTask, before, testCase.name)
            XCTAssertEqual(said.count, before == nil ? 0 : 1, "\(testCase.name): the shell says why a Review is in the way")
        }
    }

    func testTheCleanupIsATaskAndNotOutsideWork() {
        let store = SnapshotFixtures.makeModelStore()

        store.homebrew.applySnapshotCleanup(ready)
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.brewCleanup))
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.homebrew.taskRunWaitsFor)

        store.homebrew.applySnapshotCleanup(ready.started())
        XCTAssertNil(store.tasks.outsideWork, "Counted once, as a task")
        XCTAssertEqual(store.tasks.running, status(.progress, "Homebrew cleanup"))
        XCTAssertEqual(store.apps.busyCheck(), "Homebrew cleanup")
        XCTAssertEqual(store.cleanup.busyCheck(), "Homebrew cleanup")
        XCTAssertNil(store.homebrew.busyCheck(), "Homebrew never waits for itself")
        store.homebrew.leaveTask()
        XCTAssertNotNil(store.homebrew.cleanup, "A run in Progress can't be left")

        store.homebrew.applySnapshotCleanup(ready.started().ended(.stopped))
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.tasks.outsideWork)
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.brewCleanup), "The Result keeps the slot")
        XCTAssertEqual(store.tasks.statuses[.homebrew]?.hasProblems, true)

        // Back in Review, so leaving reads nothing again.
        store.homebrew.applySnapshotCleanup(ready)
        store.homebrew.leaveTask()
        XCTAssertNil(store.tasks.route(for: .homebrew))
        XCTAssertNil(store.homebrew.cleanup)
    }

    // MARK: - Quitting

    func testQuittingDuringTheRunIsAskedOnItsScreen() {
        let vm = SnapshotFixtures.makeHomebrewModel()
        let kit = QuitKit()
        kit.center.attach(vm)
        vm.applySnapshotCleanup(ready.started())
        XCTAssertEqual(kit.center.running?.kind, .brewCleanup)
        // The canned run starts no brew, so its process is registered by hand.
        let id = kit.activity.beginOperation {}

        XCTAssertEqual(kit.guardian.reply(), .terminateCancel)
        XCTAssertEqual(kit.center.quitQuestion(in: .homebrew)?.step, .homebrewWorking)
        XCTAssertEqual(kit.revealed, [.homebrew], "The window shows the run behind the question")

        kit.activity.end(id)
        XCTAssertEqual(kit.guardian.reply(), .terminateNow, "Between two commands nothing is cut short")
    }

    // MARK: - Symbols

    func testEverySymbolOfTheHomebrewTaskTextsExists() {
        let names = BrewLeaveText.symbols + BrewTaskText.symbols + BrewCleanupText.symbols
        XCTAssertEqual(Set(names), ["rectangle.portrait.and.arrow.right", "folder", "trash", "sparkles"])
        for name in names {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), "\(name) is not an SF Symbol")
        }
    }
}

/// Outside the test class, so a brew script on another thread may read it.
private enum BrewCleanupFixture {
    static let listing = """
        Would remove: /opt/homebrew/Cellar/jq/1.6 (18 files, 1.1MB)
        Would remove: /opt/homebrew/Cellar/wget/1.21 (50 files, 4.0MB)
        """
    static let preview = BrewCleanupPreview.parse(listing)
    static let failure = ProcessResult(standardOutput: "", standardError: "no", exitCode: 1)
}
