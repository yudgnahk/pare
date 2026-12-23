import XCTest
@testable import PareCore

/// Answers each brew command from a closure and records what was asked.
final class ScriptedBrew: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private let answer: @Sendable ([String]) -> ProcessResult

    var commands: [[String]] { lock.withLock { recorded } }

    init(answer: @escaping @Sendable ([String]) -> ProcessResult) {
        self.answer = answer
    }

    var runner: BrewRunner { BrewRunner(brewPath: "/fake/bin/brew", processRunner: self) }

    static func ok(_ output: String) -> ProcessResult {
        ProcessResult(standardOutput: output, standardError: "", exitCode: 0)
    }

    private func respond(to arguments: [String]) -> ProcessResult {
        lock.withLock { recorded.append(arguments) }
        return answer(arguments)
    }

    func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        respond(to: arguments)
    }

    func streamLines(
        executablePath: String, arguments: [String], environment: [String: String]?
    ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
        let result = respond(to: arguments)
        return AsyncThrowingStream { continuation in
            result.standardOutput.split(separator: "\n").forEach { continuation.yield(.stdout(String($0))) }
            result.standardError.split(separator: "\n").forEach { continuation.yield(.stderr(String($0))) }
            continuation.finish(throwing: result.exitCode == 0
                ? nil : ProcessRunnerError.nonZeroExit(exitCode: result.exitCode, stderr: result.standardError))
        }
    }
}

final class BrewStateTests: XCTestCase {

    /// The fields Homebrew 7 really sends: `brew outdated` has no `auto_updates`, and casks can be pinned.
    private static let outdated = """
    {"formulae": [
      {"name": "wget", "installed_versions": ["1.21"], "current_version": "1.24", "pinned": false, "pinned_version": null},
      {"name": "jq", "installed_versions": ["1.6"], "current_version": "1.7", "pinned": true, "pinned_version": "1.6"}
    ], "casks": [
      {"name": "firefox", "installed_versions": ["124.0"], "current_version": "125.0", "pinned": false, "pinned_version": null},
      {"name": "vlc", "installed_versions": ["3.0.20"], "current_version": "3.0.21", "pinned": false, "pinned_version": null},
      {"name": "gimp", "installed_versions": ["2.10"], "current_version": "3.0", "pinned": true, "pinned_version": "2.10"},
      {"name": "unlisted", "installed_versions": ["1"], "current_version": "2", "pinned": false, "pinned_version": null}
    ]}
    """

    /// `auto_updates` is `true` or `null`, and `version` is the newest one, not the installed one.
    private static let info = """
    {"formulae": [
      {"name": "wget", "desc": "", "pinned": false, "dependencies": [],
       "installed": [{"version": "1.21", "installed_on_request": true, "time": 1700000000}]}
    ], "casks": [
      {"token": "firefox", "version": "125.0", "installed": "124.0", "auto_updates": true, "artifacts": []},
      {"token": "vlc", "version": "3.0.21", "installed": "3.0.20", "auto_updates": null, "artifacts": []},
      {"token": "gimp", "version": "3.0", "installed": "2.10", "auto_updates": null, "artifacts": []}
    ]}
    """

    private func read(info: String = BrewStateTests.info, outdated: String = BrewStateTests.outdated) async throws -> BrewState {
        try await BrewState.read(runner: ScriptedBrew { arguments in
            ScriptedBrew.ok(arguments.first == "info" ? info : outdated)
        }.runner)
    }

    func testSelfUpdatingFlagComesFromBrewInfo() async throws {
        let state = try await read()
        let byName = Dictionary(uniqueKeysWithValues: state.outdated.map { ($0.name, $0) })

        XCTAssertEqual(state.outdated.map(\.name), ["firefox", "gimp", "jq", "unlisted", "vlc", "wget"])
        XCTAssertEqual(byName["firefox"]?.isAutoUpdate, true)
        XCTAssertEqual(byName["vlc"]?.isAutoUpdate, false)
        XCTAssertEqual(byName["unlisted"]?.isAutoUpdate, true, "an unknown cask must stay out of Upgrade All")
        XCTAssertEqual(byName["wget"]?.isAutoUpdate, false)
        XCTAssertEqual(byName["gimp"]?.pinned, true, "casks can be pinned too")
        XCTAssertEqual(byName["vlc"]?.installedVersions, ["3.0.20"])
    }

    func testCaskVersionIsTheInstalledOne() async throws {
        let state = try await read()

        XCTAssertEqual(state.casks.first { $0.token == "vlc" }?.version, "3.0.20")
    }

    /// An empty list would read as "all up to date" or "all removed".
    func testAnUnreadableAnswerThrows() async {
        for (name, info, outdated) in [("info", "[]", Self.outdated), ("outdated", Self.info, "Error: no")] {
            do {
                _ = try await read(info: info, outdated: outdated)
                XCTFail("\(name): must throw")
            } catch BrewError.unreadableOutput {
            } catch {
                XCTFail("\(name): \(error)")
            }
        }
    }

    // MARK: - Steps

    func testUpgradeAllNamesExactlyThePackagesItCounts() async throws {
        let state = try await read()
        let managed = BrewListFiltering.brewManagedOutdated(state.outdated)
        let selfUpdating = BrewListFiltering.autoUpdateOutdated(state.outdated)

        XCTAssertEqual(BrewBulkPlanning.upgradeSteps(for: managed).map(\.command), [
            ["upgrade", "--formula", "wget"], ["upgrade", "--cask", "vlc"],
        ])
        XCTAssertEqual(BrewBulkPlanning.upgradeSteps(for: selfUpdating).map(\.command), [["upgrade", "--cask", "firefox", "unlisted"]])
        XCTAssertTrue(BrewBulkPlanning.upgradeSteps(for: []).isEmpty)
    }

    func testStepCommands() {
        let formula = BrewFormula(
            name: "wget", desc: "", version: "1", installedOnRequest: true, pinned: false, installDate: nil, dependencies: []
        )
        let cask = BrewCask(token: "vlc", version: "1", autoUpdates: false, installedAppNames: [], installDate: nil)
        let candidate = MigrationCandidate(caskToken: "vlc", appName: "VLC", bundleID: nil, currentPath: "/Applications/VLC.app")
        let outdated = { BrewOutdatedPackage(name: "x", installedVersions: [], currentVersion: "2", pinned: false, isAutoUpdate: false, isFormula: $0) }

        XCTAssertEqual(BrewBulkPlanning.uninstallStep(for: formula).command, ["uninstall", "wget"])
        XCTAssertEqual(BrewBulkPlanning.uninstallStep(for: cask).command, ["uninstall", "--cask", "vlc"])
        XCTAssertEqual(BrewBulkPlanning.adoptStep(for: candidate).command, ["install", "--cask", "--adopt", "vlc"])
        XCTAssertEqual(BrewBulkPlanning.adoptStep(for: candidate).targets.map(\.name), ["VLC"])
        XCTAssertEqual(BrewBulkPlanning.upgradeStep(for: outdated(true)).command, ["upgrade", "x"])
        XCTAssertEqual(BrewBulkPlanning.upgradeStep(for: outdated(false)).command, ["upgrade", "--cask", "x"])
    }

    // MARK: - Report

    private func target(_ name: String, isFormula: Bool = false) -> BrewTarget { BrewTarget(token: name, isFormula: isFormula) }

    private func package(_ name: String, isFormula: Bool = false) -> BrewOutdatedPackage {
        BrewOutdatedPackage(name: name, installedVersions: ["1"], currentVersion: "2", pinned: false, isAutoUpdate: false, isFormula: isFormula)
    }

    private func state(casks: [String] = [], outdated: [BrewOutdatedPackage] = []) -> BrewState {
        BrewState(
            formulae: [],
            casks: casks.map { BrewCask(token: $0, version: "1", autoUpdates: false, installedAppNames: [], installDate: nil) },
            outdated: outdated
        )
    }

    func testReportFollowsWhatIsLeftNotTheExitCode() {
        let targets = [target("a"), target("b")]
        let before = [package("a"), package("b"), package("dep", isFormula: true)]
        func report(_ after: BrewState?, clean: Set<BrewTarget> = [], stopped: Bool = false) -> BrewBatchReport {
            BrewBatchReport(kind: .upgrade, targets: targets, exitedCleanly: clean, outdatedBefore: before, after: after, wasStopped: stopped)
        }

        let nothing = report(state(outdated: before), clean: Set(targets))
        XCTAssertEqual(nothing.outcome, .failed, "brew exits 0 when it upgrades nothing")
        XCTAssertEqual(nothing.lines, ["Nothing was upgraded."])

        let some = report(state(outdated: [package("b"), before[2]]))
        XCTAssertEqual(some.outcome, .partiallySucceeded)
        XCTAssertEqual(some.lines, ["Upgraded 1 of 2.", "Not upgraded: b."])

        let all = report(state())
        XCTAssertEqual(all.outcome, .succeeded)
        XCTAssertEqual(all.lines, ["Upgraded 2.", "Also upgraded: dep."])

        let stopped = report(state(outdated: [package("b"), before[2]]), stopped: true)
        XCTAssertEqual(stopped.outcome, .stopped)
        XCTAssertEqual(stopped.lines, ["Stopped. Upgraded 1 of 2.", "Not upgraded: b."])

        let unread = report(nil, clean: Set(targets))
        XCTAssertEqual(unread.outcome, .succeeded)
        XCTAssertEqual(unread.lines, ["Upgraded 2.", "Pare could not check the result."])
    }

    /// A formula and a cask can share a name.
    func testReportTellsAFormulaFromACaskOfTheSameName() {
        let report = BrewBatchReport(
            kind: .upgrade, targets: [target("same", isFormula: true)], exitedCleanly: [], outdatedBefore: [],
            after: state(outdated: [package("same")]), wasStopped: false
        )

        XCTAssertEqual(report.lines, ["Upgraded same."])
    }

    func testReportForUninstallAndAdopt() {
        let after = state(casks: ["kept"])
        func lines(_ kind: BrewBatchKind) -> [String] {
            BrewBatchReport(
                kind: kind, targets: [target("kept"), target("gone")], exitedCleanly: [], outdatedBefore: [], after: after, wasStopped: false
            ).lines
        }

        XCTAssertEqual(lines(.uninstall), ["Uninstalled 1 of 2.", "Not uninstalled: kept."])
        XCTAssertEqual(lines(.adopt), ["Adopted 1 of 2.", "Not adopted: gone."])
    }
}
