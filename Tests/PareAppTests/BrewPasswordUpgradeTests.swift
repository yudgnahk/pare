import XCTest
import PareCore
@testable import PareApp

/// Upgrades that need the password: held back in the Review, named in the Result, and never run by Pare.
@MainActor
final class BrewPasswordUpgradeTests: XCTestCase {

    // MARK: - Fixtures

    private let draw = BrewTarget(token: "draw", isFormula: false)
    private let lumen = BrewTarget(token: "lumen", isFormula: false)
    private let paint = BrewTarget(token: "paint", isFormula: false)
    private let vpn = BrewTarget(token: "vpn", isFormula: false)

    private func outdated(_ name: String, isFormula: Bool = false, auto: Bool = false, needsPassword: Bool = false) -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: name, installedVersions: ["1.0"], currentVersion: "2.0", pinned: false, isAutoUpdate: auto, isFormula: isFormula,
            needsPassword: needsPassword
        )
    }

    /// `left` are the casks Homebrew still calls outdated after the run; `answer` is what `brew upgrade` does.
    private func makeModels(
        _ list: [BrewOutdatedPackage], left: [String] = [], answer: ProcessResult = ScriptedBrew.ok("")
    ) -> (vm: HomebrewManagerViewModel, updates: UpdateTaskModel, brew: ScriptedBrew) {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.info(casks: ["draw", "lumen", "paint", "vpn"])
            case "outdated": return ScriptedBrew.outdated(casks: left)
            default: return answer
            }
        }
        let vm = HomebrewManagerViewModel(runner: brew.runner, activity: HomebrewActivity(), runningExecutables: FixedProcessList())
        // Done must not read the real /Applications for the Adopt list.
        vm.loadState = .error("not loaded in tests")
        vm.outdated = list
        return (vm, UpdateTaskModel(homebrew: vm), brew)
    }

    private func upgrades(_ brew: ScriptedBrew) -> [[String]] { brew.commands.filter { $0.first == "upgrade" } }

    private func waitForResult(_ vm: HomebrewManagerViewModel) async throws {
        for _ in 0..<250 where vm.isOperationRunning || vm.operationSummary.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(vm.isOperationRunning)
    }

    private func states(_ vm: HomebrewManagerViewModel) throws -> [String: TaskItem.State] {
        let run = try XCTUnwrap(vm.taskRun)
        let items = BrewRunText.items(run: run, state: vm.operationState, canStop: vm.canStopOperation)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0.state) })
    }

    // MARK: - Review

    func testACaskThatNeedsThePasswordIsListedApartAndNeverRun() async throws {
        let list = [outdated("wget", isFormula: true), outdated("paint"), outdated("vpn", needsPassword: true)]
        let (vm, updates, brew) = makeModels(list, left: ["vpn"])

        vm.requestUpgradeAll()
        let text = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(text.rows.map(\.name), ["wget", "paint"])
        XCTAssertEqual(text.passwordRows.map(\.name), ["vpn"])
        XCTAssertEqual(text.passwordCommandLines, ["brew upgrade --cask vpn"])
        XCTAssertEqual(text.commandLines, ["brew upgrade --formula wget", "brew upgrade --cask paint"])
        XCTAssertEqual(text.title, "Upgrade 2 packages")
        XCTAssertEqual(text.facts, "1 formula · 1 cask · 1 needs your password")
        XCTAssertEqual(text.primaryTitle, "Upgrade 2")

        updates.confirm()
        try await waitForResult(vm)

        XCTAssertEqual(upgrades(brew), [["upgrade", "--formula", "wget"], ["upgrade", "--cask", "paint"]])
        XCTAssertEqual(try states(vm), [
            "wget": .done(note: "Upgraded"), "paint": .done(note: "Upgraded"),
            "vpn": .kept(reason: "Needs your password. Run the command below in Terminal."),
        ])
        XCTAssertEqual(vm.passwordCommands, ["brew upgrade --cask vpn"])
        XCTAssertEqual(updates.retryTargets, [])
        XCTAssertEqual(updates.shownStatus?.needsFollowUp, true, "Its command is on the Result")
        XCTAssertEqual(updates.shownStatus?.hasProblems, false)
    }

    func testWithNothingLeftToRunThereIsNoRunButton() throws {
        let (vm, updates, brew) = makeModels([outdated("vpn", needsPassword: true)])

        vm.requestUpgradeAll()
        let text = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(text.title, "Upgrade vpn")
        XCTAssertEqual(text.facts, "1 needs your password")
        XCTAssertEqual(text.commandLines, [])
        XCTAssertEqual(text.warnings, ["Homebrew may quit open apps. Save your work first."], "Also from Terminal")
        let footer = UpdateTaskText.reviewFooter(text, waitingFor: nil, confirm: {})
        XCTAssertNil(footer.primary)
        XCTAssertEqual(footer.leaveTitle, "Done")

        updates.confirm()
        XCTAssertNotNil(updates.review)
        XCTAssertNil(vm.taskRun)
        XCTAssertTrue(brew.commands.isEmpty)
    }

    func testTheTerminalCommandNamesWhatIsTicked() async throws {
        let list = [outdated("paint"), outdated("draw", needsPassword: true), outdated("vpn", auto: true, needsPassword: true)]
        let (vm, updates, brew) = makeModels(list, left: ["draw", "vpn"])
        vm.requestUpgradeAll()

        let first = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(first.passwordRows.map(\.name), ["draw", "vpn"])
        XCTAssertEqual(first.passwordRows.map(\.isTicked), [true, false], "Upgrade All leaves out what updates itself")
        XCTAssertEqual(first.selfUpdating, [], "Listed once")
        XCTAssertEqual(first.passwordNote, "Not run by Pare")
        XCTAssertEqual(first.passwordCommandLines, ["brew upgrade --cask draw"])

        updates.toggle("cask:vpn")
        let both = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(both.passwordCommandLines, ["brew upgrade --cask draw vpn"])
        XCTAssertEqual(both.commandLines, ["brew upgrade --cask paint"], "A tick there never makes Pare run it")
        XCTAssertEqual(both.facts, "1 cask · 2 need your password")

        updates.toggle("cask:vpn")
        updates.toggle("cask:draw")
        let none = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(none.passwordNote, "Not included")
        XCTAssertEqual(none.passwordCommandLines, [])
        XCTAssertEqual(none.facts, "1 cask")

        updates.confirm()
        try await waitForResult(vm)
        XCTAssertEqual(upgrades(brew), [["upgrade", "--cask", "paint"]])
        XCTAssertEqual(vm.passwordCommands, [], "Nothing the user left out")
    }

    func testTheScreenOverAppsSaysTheSame() throws {
        let path = "/nonexistent/pare-fixture/Applications/Paint.app"
        let app = InstalledApp(
            name: "Paint", bundleID: "com.example.paint", version: "1.0", buildVersion: "1", path: path,
            sizeBytes: 1, installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false, isHomebrewManaged: true
        )
        let cask = BrewCask(
            token: "paint", version: "1.0", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil, installedAppPaths: [path]
        )
        let state = BrewState(formulae: [], casks: [cask], outdated: [outdated("paint", needsPassword: true)])
        let (vm, updates, _) = makeModels([])

        XCTAssertTrue(vm.openUpdates(
            UpdatePlanner(homebrew: .read(state, listDay: nil)).plan(apps: [app]), state: state, tickingSelfUpdating: true
        ))

        let text = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(text.title, "Update Paint")
        XCTAssertEqual(text.facts, "1 needs your password")
        XCTAssertNil(text.homebrewTitle)
        XCTAssertEqual(text.passwordRows.map(\.name), ["Paint"])
        XCTAssertEqual(text.passwordCommandLines, ["brew upgrade --cask paint"])
        XCTAssertTrue(updates.handoffRows.isEmpty)
        XCTAssertNil(UpdateTaskText.reviewFooter(text, waitingFor: nil, confirm: {}).primary)
    }

    func testTheEngineRefusesACaskThatNeedsThePassword() {
        let (vm, _, brew) = makeModels([outdated("vpn", needsPassword: true)])
        let run = BrewTaskRun(kind: .upgrade, runningTitle: "Upgrading vpn", targets: [vpn])

        XCTAssertFalse(vm.startUpgrade(run, steps: [BrewStep(arguments: ["upgrade", "--cask"], targets: [vpn])], appPaths: [:]))
        XCTAssertNil(vm.taskRun)
        XCTAssertTrue(brew.commands.isEmpty)
    }

    // MARK: - Result

    /// What Homebrew 7 prints for one cask upgraded, one stopped at the password and one not downloaded.
    private var threeEndings: ProcessResult {
        let complaint = "sudo: a terminal is required to read the password; either use ssh's -t option or configure an askpass helper"
        return ProcessResult(
            standardOutput: "==> Upgrading 3 outdated packages:\n==> Upgrading paint\n==> Upgrading draw",
            standardError: """
            \(complaint)
            Error: draw: Failure while executing; `/usr/bin/sudo -u root -E -- /usr/sbin/installer -pkg Draw.pkg -target /` exited with 1. Here's the output:
            \(complaint)
            Error: lumen: Download failed for lumen.
            """,
            exitCode: 1
        )
    }

    func testEveryFailedRowSaysWhyAndTheCommandNamesOnlyThePassword() async throws {
        let list = [outdated("paint"), outdated("draw"), outdated("lumen")]
        let (vm, updates, brew) = makeModels(list, left: ["draw", "lumen"], answer: threeEndings)
        vm.requestUpgradeAll()
        updates.confirm()
        try await waitForResult(vm)

        XCTAssertEqual(try states(vm), [
            "paint": .done(note: "Upgraded"),
            "draw": .failed(reason: "Needs your password. Run the command below in Terminal.", canRetry: false),
            "lumen": .failed(reason: "Could not download. Check your connection, then try again.", canRetry: false),
        ])
        XCTAssertEqual(vm.passwordCommands, ["brew upgrade --cask draw"])
        XCTAssertEqual(updates.retryTargets, [lumen])
        let ranBefore = upgrades(brew)

        updates.tryAgain()
        updates.refreshReview()

        let text = UpdateReviewText(try XCTUnwrap(updates.review))
        XCTAssertEqual(text.commandLines, ["brew upgrade --cask lumen"])
        XCTAssertEqual(text.passwordRows.map(\.name), ["draw"], "Its command left with the Result, so the Review carries it")
        XCTAssertEqual(text.passwordCommandLines, ["brew upgrade --cask draw"])
        XCTAssertEqual(upgrades(brew), ranBefore, "Nothing runs before the user confirms again")
    }

    func testAPackageHomebrewReallyUpgradedIsDoneWhateverTheLogSays() async throws {
        let list = [outdated("paint"), outdated("draw"), outdated("lumen")]
        let (vm, updates, _) = makeModels(list, answer: threeEndings)
        vm.requestUpgradeAll()
        updates.confirm()
        try await waitForResult(vm)

        XCTAssertEqual(try Set(states(vm).values.map { "\($0)" }).count, 1)
        XCTAssertEqual(try states(vm)["draw"], .done(note: "Upgraded"))
        XCTAssertEqual(vm.passwordCommands, [])
    }

    // MARK: - Rows

    private func report(left: [String], before: [BrewOutdatedPackage] = [], wasStopped: Bool = false) -> BrewBatchReport {
        let casks = ["draw", "lumen", "paint", "vpn"].map {
            BrewCask(token: $0, version: "2.0", autoUpdates: false, installedAppNames: [], installDate: nil)
        }
        return BrewBatchReport(
            kind: .upgrade, targets: [draw, lumen], exitedCleanly: [], outdatedBefore: before,
            after: BrewState(formulae: [], casks: casks, outdated: left.map { outdated($0) }), wasStopped: wasStopped
        )
    }

    private var ended: BrewTaskRun {
        BrewTaskRun(kind: .upgrade, runningTitle: "Upgrading 2 packages", targets: [draw, lumen], held: [vpn])
            .starting([draw, lumen]).ending([draw, lumen]).failing([draw: .needsPassword, lumen: .downloadFailed])
    }

    func testAStoppedDownloadIsNotTheConnection() {
        let run = ended.reporting(report(left: ["draw", "lumen", "vpn"], wasStopped: true))
        XCTAssertEqual(BrewRunText.items(run: run, state: .stopped, canStop: false).map(\.state), [
            .failed(reason: "Needs your password. Run the command below in Terminal.", canRetry: false),
            .failed(reason: "Not upgraded. Homebrew was stopped.", canRetry: false),
            .kept(reason: "Needs your password. Run the command below in Terminal."),
        ])
    }

    func testAHeldCaskNeverLeavesTheRows() {
        let kept = TaskItem.State.kept(reason: "Needs your password. Not run by Pare.")
        let running = BrewRunText.items(run: ended, state: .running(label: "Upgrade Packages…"), canStop: true)
        XCTAssertEqual(running.last?.state, kept)
        XCTAssertEqual(BrewRunText.items(run: ended, state: .stopped, canStop: false).last?.state, kept, "No command while brew may still run")

        let along = report(left: ["draw", "lumen"], before: [outdated("vpn")])
        let run = ended.reporting(along)
        XCTAssertEqual(along.alsoDone, [vpn])
        XCTAssertEqual(BrewRunText.items(run: run, state: .failed(""), canStop: false).filter { $0.id == "cask:vpn" }.map(\.state), [
            .done(note: "Also upgraded"),
        ])
        let steps = [BrewStep(arguments: ["upgrade", "--cask"], targets: [draw, lumen])]
        XCTAssertEqual(run.passwordSteps(steps, after: along).map(\.command), [["upgrade", "--cask", "draw"]])
    }
}
