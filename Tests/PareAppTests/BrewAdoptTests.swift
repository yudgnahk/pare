import Combine
import XCTest
import PareCore
@testable import PareApp

/// What the scripted Homebrew says, changed while a test runs.
private final class AdoptScript: @unchecked Sendable {
    private let lock = NSLock()
    private var caskVersion = "3.0"
    private var hangingVersionChecks = 0
    private var installedCasks: [String] = []

    var version: String { lock.withLock { caskVersion } }
    var installed: [String] { lock.withLock { installedCasks } }

    func setVersion(_ value: String) { lock.withLock { caskVersion = value } }
    func setInstalled(_ value: [String]) { lock.withLock { installedCasks = value } }
    func hangNextVersionCheck() { lock.withLock { hangingVersionChecks += 1 } }

    /// True once per hang that was asked for.
    func takeHang() -> Bool {
        lock.withLock {
            guard hangingVersionChecks > 0 else { return false }
            hangingVersionChecks -= 1
            return true
        }
    }
}

/// `brew info --json=v2 --cask` for a cask that is not installed and does not update itself.
private func adoptCaskInfo(version: String, target: String) -> ProcessResult {
    ScriptedBrew.ok("""
    {"formulae": [], "casks": [{"token": "vlc", "version": "\(version)", "installed": null, "auto_updates": null,
      "disabled": false, "artifacts": [{"app": ["VLC.app"], "target": "\(target)"}]}]}
    """)
}

/// Adopt on the task screen: the words of its Review, the check behind it, and the run.
@MainActor
final class BrewAdoptTests: XCTestCase {
    private typealias ReviewText = BrewAdoptReviewText
    private typealias Pending = HomebrewManagerViewModel.PendingConfirmation

    // MARK: - Fixtures

    private struct NoRunningApps: RunningAppsProviding {
        func runningApps() -> [RunningApp] { [] }
    }

    private func candidate(_ app: String, path: String? = nil) -> MigrationCandidate {
        MigrationCandidate(
            caskToken: app.lowercased(), appName: app, bundleID: "org.example.\(app.lowercased())",
            currentPath: path ?? "/nonexistent/pare-fixture/Applications/\(app).app"
        )
    }

    /// A real bundle in a temp folder: the check reads the app's version from disk.
    private func makeBundle(version: String = "3.0") throws -> MigrationCandidate {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PareAdopt-\(UUID().uuidString)/VLC.app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let plist = ["CFBundleIdentifier": "org.example.vlc", "CFBundleShortVersionString": version, "CFBundleVersion": "7"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        return candidate("VLC", path: url.path)
    }

    private func scriptedModel(for app: MigrationCandidate) -> (HomebrewManagerViewModel, ScriptedBrew, AdoptScript) {
        let script = AdoptScript()
        let path = app.currentPath
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "--version": return script.takeHang() ? nil : ScriptedBrew.version
            case "info" where arguments.contains("--installed"): return ScriptedBrew.info(casks: script.installed)
            case "info": return adoptCaskInfo(version: script.version, target: path)
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return ScriptedBrew.ok("")
            }
        }
        let model = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity(), runningApps: NoRunningApps())
        // Done must not read the real /Applications for the Adopt list.
        model.loadState = .error("not loaded in tests")
        return (model, brew, script)
    }

    private func checked(_ candidates: [MigrationCandidate], _ verdicts: [String: AdoptVerdict]) -> Pending {
        var pending = Pending(adopting: candidates)
        pending.resolve(verdicts)
        return pending
    }

    private func text(_ pending: Pending) throws -> ReviewText {
        try XCTUnwrap(ReviewText(pending))
    }

    private func footer(_ pending: Pending, waitingFor: String? = nil) throws -> TaskFooterModel {
        BrewTaskText.adoptFooter(try text(pending), waitingFor: waitingFor, confirm: {})
    }

    private func keys(_ footer: TaskFooterModel) -> TaskKeyPlan {
        TaskKeyPlan.plan(phase: .review, primary: footer.primary, hasQuestion: false, contentClaimsKeys: false)
    }

    private func status(_ phase: TaskPhase, _ label: String, hasProblems: Bool = false) -> TaskStatus {
        TaskStatus(destination: .homebrew, kind: .brewBatch, phase: phase, label: label, hasProblems: hasProblems)
    }

    private func checks(_ brew: ScriptedBrew) -> Int {
        brew.commands.filter { $0.first == "info" && $0.contains("--cask") }.count
    }

    private func installs(_ brew: ScriptedBrew) -> [[String]] {
        brew.commands.filter { $0.first == "install" }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition())
    }

    // MARK: - Words

    func testEveryVerdictHasItsRowAndItsGroup() throws {
        let apps = ["Tidepool", "Lumen", "Driftwood", "Quill", "Harbor", "Beacon"].map { candidate($0) }
        let shown = try text(checked(apps, [
            "tidepool": .sameVersion("4.2"),
            "lumen": .mayReplace(installed: "2.1", homebrew: "2.3"),
            "driftwood": .nameOnly(homebrew: "1.8"),
            "quill": .mayRefuse(installed: "1.0", homebrew: "1.1"),
            "harbor": .skipped,
            "beacon": .oldHomebrew,
        ]))

        XCTAssertEqual(shown.title, "Adopt 4 apps")
        XCTAssertEqual(shown.runningTitle, "Adopting 4 apps")
        XCTAssertEqual(shown.facts, "Homebrew will manage these apps.")
        XCTAssertEqual(shown.takesOver.map(\.name), ["Tidepool", "Lumen", "Driftwood", "Quill"])
        XCTAssertEqual(shown.takesOver.map(\.id), ["tidepool", "lumen", "driftwood", "quill"])
        XCTAssertEqual(shown.takesOver.map(\.line), [
            "Same version (4.2). Your app stays.",
            "You have 2.1. Homebrew may replace it with 2.3.",
            "Matched by name only. Homebrew may replace it with 1.8.",
            "You have 1.0, Homebrew has 1.1. It may refuse.",
        ])
        XCTAssertEqual(shown.takesOver.map(\.isWarning), [false, true, true, true], "A possible replacement is said on its own row")
        XCTAssertEqual(shown.stays.map(\.name), ["Harbor", "Beacon"])
        XCTAssertEqual(shown.stays.map(\.line), ["Skipped. Homebrew can't confirm this app.", "Update Homebrew first."])
        XCTAssertEqual(shown.stays.map(\.isWarning), [false, true])
        XCTAssertFalse((shown.takesOver + shown.stays).contains(where: \.isChecking))
        XCTAssertEqual(shown.commands, ["tidepool", "lumen", "driftwood", "quill"].map { ["install", "--cask", "--adopt", $0] })
        XCTAssertNil(shown.note)
        XCTAssertTrue(shown.canConfirm)
    }

    func testOneAppIsNamedInTheTitle() throws {
        let shown = try text(checked([candidate("Tidepool"), candidate("Harbor")], ["tidepool": .sameVersion("4.2"), "harbor": .skipped]))
        XCTAssertEqual(shown.title, "Adopt Tidepool")
        XCTAssertEqual(shown.runningTitle, "Adopting Tidepool")
        XCTAssertEqual(shown.takesOver.map(\.appPath), ["/nonexistent/pare-fixture/Applications/Tidepool.app"])
    }

    func testOnlyAnAdoptHasThisReview() {
        let step = BrewStep(arguments: ["upgrade"], targets: [BrewTarget(token: "wget", isFormula: true)])
        XCTAssertNil(ReviewText(Pending(action: .upgradePackages, steps: [step])))
        XCTAssertNil(ReviewText(Pending(action: .uninstallFormulae, steps: [step])))
        XCTAssertNil(BrewUninstallReviewText(Pending(adopting: [candidate("Tidepool")])))
    }

    // MARK: - The primary

    func testWhileCheckingEveryRowSpinsAndThePrimaryIsOff() throws {
        let waiting = Pending(adopting: [candidate("Tidepool"), candidate("Harbor")])
        let shown = try text(waiting)

        XCTAssertTrue(shown.isChecking)
        XCTAssertEqual(shown.title, "Adopt 2 apps")
        XCTAssertEqual(shown.takesOver.map(\.isChecking), [true, true])
        XCTAssertEqual(shown.takesOver.map(\.line), [nil, nil])
        XCTAssertEqual(shown.stays, [])
        XCTAssertEqual(shown.commands, [], "Nobody knows yet what will run")
        XCTAssertEqual(shown.note, "Checking with Homebrew…")
        let off = try footer(waiting)
        XCTAssertEqual(off.note, "Checking with Homebrew…")
        XCTAssertEqual(off.primary?.title, "Adopt Apps")
        XCTAssertEqual(off.primary?.isEnabled, false)
        XCTAssertEqual(keys(off), TaskKeyPlan(escape: .leave, enter: .nothing))
    }

    func testAnAnsweredReviewKeepsReturnBecauseAdoptDeletesNothing() throws {
        let ready = checked([candidate("Tidepool")], ["tidepool": .sameVersion("4.2")])
        let on = try footer(ready)

        XCTAssertNil(on.note)
        XCTAssertEqual(on.primary?.isEnabled, true)
        XCTAssertEqual(on.primary?.isDestructive, false)
        XCTAssertEqual(on.warnings, [])
        XCTAssertEqual(keys(on), TaskKeyPlan(escape: .leave, enter: .primary))

        let busy = try footer(ready, waitingFor: "Uninstalling Tidepool")
        XCTAssertEqual(busy.note, "Waiting for “Uninstalling Tidepool”.")
        XCTAssertEqual(busy.primary?.isEnabled, false)
        XCTAssertEqual(keys(busy), TaskKeyPlan(escape: .leave, enter: .nothing))
    }

    func testNothingAdoptableSaysSoAndThePrimaryIsOff() throws {
        let none = checked([candidate("Harbor"), candidate("Beacon")], ["harbor": .skipped, "beacon": .oldHomebrew])
        let shown = try text(none)

        XCTAssertEqual(shown.title, "Adopt 2 apps")
        XCTAssertNil(shown.facts, "Homebrew will manage none of them")
        XCTAssertEqual(shown.takesOver, [])
        XCTAssertEqual(shown.stays.map(\.name), ["Harbor", "Beacon"])
        XCTAssertEqual(shown.commands, [])
        XCTAssertFalse(shown.canConfirm)
        let off = try footer(none, waitingFor: "Uninstalling Tidepool")
        XCTAssertEqual(off.note, "Nothing here can be adopted.")
        XCTAssertEqual(off.primary?.isEnabled, false)
    }

    func testAskingAgainKeepsTheLastAnswerOnScreenWithThePrimaryOff() throws {
        let ready = checked([candidate("Tidepool"), candidate("Harbor")], ["tidepool": .sameVersion("4.2"), "harbor": .skipped])
        let again = ready.rechecking()

        XCTAssertEqual(again.id, ready.id)
        XCTAssertTrue(again.isChecking)
        XCTAssertFalse(again.canConfirm)
        let shown = try text(again)
        XCTAssertEqual(shown.takesOver.map(\.line), ["Same version (4.2). Your app stays."])
        XCTAssertEqual(shown.stays.map(\.line), ["Skipped. Homebrew can't confirm this app."])
        XCTAssertEqual((shown.takesOver + shown.stays).map(\.isChecking), [true, true])
        XCTAssertEqual(try footer(again).note, "Checking with Homebrew…")
        XCTAssertEqual(try footer(again).primary?.isEnabled, false)

        var answered = again
        answered.resolve(["tidepool": .skipped, "harbor": .skipped])
        XCTAssertFalse(answered.isChecking)
        XCTAssertEqual(answered.commands, [])
    }

    // MARK: - The check

    func testAdoptOpensTheReviewOnTheTaskScreen() async throws {
        let app = try makeBundle()
        let (vm, brew, _) = scriptedModel(for: app)
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }

        vm.migrate(candidate: app)

        XCTAssertNil(vm.sheetConfirmation, "Adopt has no sheet any more")
        XCTAssertEqual(vm.pendingConfirmation?.isChecking, true)
        XCTAssertEqual(vm.waitingReview, "Adopt VLC")
        try await waitUntil { vm.pendingConfirmation?.isChecking == false }

        XCTAssertEqual(vm.pendingConfirmation?.verdicts, ["vlc": .sameVersion("3.0")])
        XCTAssertEqual(vm.pendingConfirmation?.commands, [["install", "--cask", "--adopt", "vlc"]])
        XCTAssertEqual(seen, [nil, status(.review, "Adopt VLC")])
        XCTAssertEqual(checks(brew), 1)
        XCTAssertEqual(installs(brew), [], "A Review runs nothing")
        subscription.cancel()
    }

    func testComingBackAsksHomebrewOnceMoreAndTakesTheNewAnswer() async throws {
        let app = try makeBundle()
        let (vm, brew, script) = scriptedModel(for: app)
        vm.migrate(candidate: app)
        try await waitUntil { vm.pendingConfirmation?.isChecking == false }
        let first = vm.pendingConfirmation?.id

        script.setVersion("4.0")
        vm.refreshReview()

        XCTAssertEqual(vm.pendingConfirmation?.isChecking, true, "The primary is off until the new answer is there")
        XCTAssertEqual(vm.pendingConfirmation?.verdicts, ["vlc": .sameVersion("3.0")], "The last answer stays on screen meanwhile")
        vm.confirmPendingOperation()
        XCTAssertNil(vm.taskRun, "Nothing starts on an old answer")
        try await waitUntil { vm.pendingConfirmation?.isChecking == false }

        XCTAssertEqual(vm.pendingConfirmation?.id, first)
        XCTAssertEqual(vm.pendingConfirmation?.verdicts, ["vlc": .mayRefuse(installed: "3.0", homebrew: "4.0")])
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(checks(brew), 2, "One check per return, never a loop")
        XCTAssertEqual(installs(brew), [])
    }

    /// A cancelled check answers "Update Homebrew first." for every app; that answer must never reach the Review.
    func testACheckThatStillRunsIsCancelledAndItsLateAnswerDropped() async throws {
        let app = try makeBundle()
        let (vm, brew, script) = scriptedModel(for: app)
        script.hangNextVersionCheck()
        vm.migrate(candidate: app)
        try await waitUntil { brew.commands.contains(["--version"]) }
        XCTAssertEqual(vm.pendingConfirmation?.isChecking, true)

        vm.refreshReview()

        XCTAssertEqual(vm.pendingConfirmation?.isChecking, true)
        try await waitUntil { vm.pendingConfirmation?.isChecking == false }
        XCTAssertEqual(vm.pendingConfirmation?.verdicts, ["vlc": .sameVersion("3.0")])
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(vm.pendingConfirmation?.verdicts, ["vlc": .sameVersion("3.0")], "The older check came back later and was dropped")
        XCTAssertEqual(vm.pendingConfirmation?.canConfirm, true)
    }

    func testLeavingTheReviewCancelsTheCheck() async throws {
        let app = try makeBundle()
        let (vm, brew, script) = scriptedModel(for: app)
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }
        script.hangNextVersionCheck()
        vm.migrate(candidate: app)
        try await waitUntil { brew.commands.contains(["--version"]) }

        vm.leaveTask()
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertNil(vm.pendingConfirmation, "A late answer must not bring the Review back")
        XCTAssertEqual(seen, [nil, status(.review, "Adopt VLC"), nil])
        XCTAssertEqual(checks(brew), 0, "The cancelled check asked nothing more")
        let asked = brew.commands.count
        vm.refreshReview()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(brew.commands.count, asked, "Without a Review there is nothing to check")
        subscription.cancel()
    }

    // MARK: - The run

    func testConfirmGoesFromReviewToProgressToResultWithoutASheet() async throws {
        let app = try makeBundle()
        let (vm, brew, script) = scriptedModel(for: app)
        var seen: [TaskStatus?] = []
        let subscription = vm.taskStatus.sink { seen.append($0) }
        vm.migrate(candidate: app)
        try await waitUntil { vm.pendingConfirmation?.isChecking == false }
        script.setInstalled(["vlc"])

        vm.confirmPendingOperation()
        XCTAssertNil(vm.pendingConfirmation)
        XCTAssertEqual(vm.taskRun?.kind, .adopt)
        XCTAssertFalse(vm.showOperationSheet, "Adopt never opens the operation sheet")
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(seen, [nil, status(.review, "Adopt VLC"), status(.progress, "Adopting VLC"), status(.result, "Adopted VLC")])
        XCTAssertEqual(installs(brew), [["install", "--cask", "--adopt", "vlc"]])
        XCTAssertEqual(checks(brew), 2, "Homebrew is asked again right before the command")
        let run = try XCTUnwrap(vm.taskRun)
        let rows = BrewRunText.items(run: run, state: vm.operationState, canStop: vm.canStopOperation)
        XCTAssertEqual(rows.map(\.title), ["VLC"])
        XCTAssertEqual(rows.map(\.state), [.done(note: "Adopted")])
        let header = BrewRunText.header(run: run, state: vm.operationState, summary: vm.operationSummary)
        XCTAssertEqual(header.title, "Adopted VLC")
        XCTAssertNil(header.facts)
        XCTAssertFalse(vm.showOperationSheet)

        vm.leaveTask()
        XCTAssertNil(vm.taskRun)
        XCTAssertEqual(seen.last, .some(nil))
        subscription.cancel()
    }

    func testAnAppThatChangedAfterTheAnswerIsKeptAndSaysWhy() async throws {
        let app = try makeBundle()
        let (vm, brew, script) = scriptedModel(for: app)
        vm.migrate(candidate: app)
        try await waitUntil { vm.pendingConfirmation?.isChecking == false }
        // Homebrew got a newer version between the answer and the click.
        script.setVersion("4.0")

        vm.confirmPendingOperation()
        try await waitUntil { !vm.isOperationRunning && !vm.operationSummary.isEmpty }

        XCTAssertEqual(installs(brew), [], "No command runs for an app that is no longer what the Review showed")
        XCTAssertEqual(vm.operationLog, ["Skipped VLC: it changed after you confirmed."])
        XCTAssertEqual(vm.operationSummary, ["Nothing was adopted."])
        let run = try XCTUnwrap(vm.taskRun)
        let rows = BrewRunText.items(run: run, state: vm.operationState, canStop: vm.canStopOperation)
        XCTAssertEqual(rows.map(\.state), [.kept(reason: "It changed after you confirmed.")])
        XCTAssertEqual(BrewRunText.title(run: run, state: vm.operationState), "Operation Failed")
        XCTAssertEqual(BrewRunText.status(run: run, state: vm.operationState), status(.result, "Nothing was adopted", hasProblems: true))
    }

    // MARK: - The gates of every run on the task screen

    func testAnAdoptWaitsForWorkWithoutATaskScreen() throws {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.pendingConfirmation = checked([candidate("Tidepool")], ["tidepool": .sameVersion("4.2")])
        XCTAssertEqual(store.tasks.route(for: .homebrew), .task(.brewBatch))
        let action = MaintenanceCatalog.restartFinder
        store.maintenance.applySnapshot(states: [action.id: .running])

        XCTAssertEqual(store.homebrew.taskRunWaitsFor, "Running: \(action.title)")
        store.homebrew.confirmPendingOperation()

        XCTAssertNotNil(store.homebrew.pendingConfirmation, "The Review stays, with its button off")
        XCTAssertNil(store.homebrew.taskRun)
        XCTAssertFalse(store.homebrew.isOperationRunning)
        let pending = try XCTUnwrap(store.homebrew.pendingConfirmation)
        XCTAssertEqual(try footer(pending, waitingFor: store.homebrew.taskRunWaitsFor).primary?.isEnabled, false)

        store.tasks.leaveTask(in: .homebrew)
        XCTAssertNil(store.homebrew.pendingConfirmation)
        XCTAssertNil(store.tasks.route(for: .homebrew))
    }

    func testARunningAdoptIsATaskAndNotOutsideWork() {
        let store = SnapshotFixtures.makeModelStore()
        let run = BrewTaskRun(kind: .adopt, runningTitle: "Adopting Tidepool", targets: [
            BrewTarget(name: "Tidepool", token: "tidepool", isFormula: false),
        ])

        store.homebrew.applySnapshotOperation(.running(label: "Adopt Apps…"), log: [], run: run)

        XCTAssertNil(store.tasks.outsideWork, "Counted once, as a task")
        XCTAssertEqual(store.tasks.running, status(.progress, "Adopting Tidepool"))
        XCTAssertEqual(store.apps.busyCheck(), "Adopting Tidepool")
        XCTAssertEqual(store.cleanup.busyCheck(), "Adopting Tidepool")
        XCTAssertNil(store.homebrew.busyCheck(), "Homebrew never waits for itself")
    }

    func testASecondRequestIsRefusedWhileAnAdoptWaits() {
        let vm = SnapshotFixtures.makeHomebrewModel()
        var said: [String] = []
        vm.onRefusedRequest = { said.append($0) }
        vm.pendingConfirmation = checked([candidate("Tidepool")], ["tidepool": .sameVersion("4.2")])
        let first = vm.pendingConfirmation?.id

        vm.uninstall(cask: vm.casks[0])
        vm.requestUpgradeAll()
        vm.migrate(candidate: vm.migrationCandidates[0])

        XCTAssertEqual(vm.pendingConfirmation?.id, first, "The waiting Review is never replaced")
        XCTAssertEqual(said, Array(repeating: "Finish “Adopt Tidepool” first.", count: 3))
    }
}
