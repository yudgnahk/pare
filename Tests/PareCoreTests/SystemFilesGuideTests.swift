import XCTest
@testable import PareCore

/// What goes to Finder, what counts as running, and what a re-check changes.
final class SystemFilesGuideTests: XCTestCase {
    private let daemons = "/Library/LaunchDaemons"
    private let helpers = "/Library/PrivilegedHelperTools"

    private func item(
        _ path: String, _ ownership: SystemItemOwnership, category: AppLeftoverCategory = .launchDaemons, label: String? = nil
    ) -> SystemItem {
        SystemItem(path: path, category: category, ownership: ownership, label: label)
    }

    private func printOutput(path: String? = nil, program: String? = nil, state: String, pid: Int? = nil) -> String {
        let lines = [
            "system/com.northwind.harbor = {", "\tactive count = 1",
            path.map { "\tpath = \($0)" }, "\ttype = LaunchDaemon", "\tstate = \(state)", "",
            program.map { "\tprogram = \($0)" }, "\targuments = {", "\t\tstate = running", "\t}",
            pid.map { "\tpid = \($0)" }, "}",
        ]
        return lines.compactMap { $0 }.joined(separator: "\n")
    }

    // MARK: - Finder selection

    func testSharedAndUnsureFilesAreNeverInTheFinderSelection() {
        let guide = SystemFilesGuide(items: [
            item("\(daemons)/com.northwind.harbor.plist", .owned),
            item("\(daemons)/com.northwind.updater.plist", .shared(with: "Lumen Notes")),
            item("\(daemons)/com.northwind.harbor.extra.plist", .unsure),
            item("\(helpers)/com.northwind.harbor.helper", .owned, category: .privilegedHelpers),
            item("\(helpers)/com.northwind.harbor.other", .unsure, category: .privilegedHelpers),
        ])

        XCTAssertEqual(guide.finderSelections, [
            ["\(daemons)/com.northwind.harbor.plist"], ["\(helpers)/com.northwind.harbor.helper"],
        ])
    }

    func testOnlySharedAndUnsureFilesGiveNoFinderSelection() {
        let guide = SystemFilesGuide(items: [
            item("\(daemons)/a.plist", .shared(with: "Lumen Notes")), item("\(daemons)/b.plist", .unsure),
        ])

        XCTAssertEqual(guide.finderSelections, [])
        XCTAssertFalse(guide.allOwnedGone)
    }

    func testOneSelectionPerFolderAndGoneFilesAreLeftOut() {
        let paths = ["\(daemons)/a.plist", "\(daemons)/b.plist", "\(helpers)/a"]
        let guide = SystemFilesGuide(items: paths.map { item($0, .owned) }, gone: [paths[1]])

        XCTAssertEqual(guide.finderSelections, [[paths[0]], [paths[2]]])
        XCTAssertFalse(guide.allOwnedGone)
    }

    func testAllOwnedGoneIgnoresFilesThatAreNotOwned() {
        let guide = SystemFilesGuide(
            items: [item("\(daemons)/a.plist", .owned), item("\(daemons)/b.plist", .unsure)], gone: ["\(daemons)/a.plist"]
        )

        XCTAssertTrue(guide.allOwnedGone)
        XCTAssertEqual(guide.finderSelections, [])
    }

    func testRestartIsNeededOnlyWhileAnOwnedFileRuns() {
        let owned = item("\(daemons)/a.plist", .owned)
        let shared = item("\(daemons)/b.plist", .shared(with: "Lumen Notes"))

        XCTAssertTrue(SystemFilesGuide(items: [owned, shared], gone: [owned.path], running: [owned.path]).needsRestart)
        XCTAssertFalse(SystemFilesGuide(items: [owned, shared], running: [shared.path]).needsRestart)
        XCTAssertFalse(SystemFilesGuide(items: [owned, shared]).needsRestart)
    }

    // MARK: - Running

    func testRunningNeedsARunningStateAndThisFile() {
        let daemon = item("\(daemons)/com.northwind.harbor.plist", .owned, label: "com.northwind.harbor")

        XCTAssertTrue(SystemItemRunCheck.isRunning(daemon, output: printOutput(path: daemon.path, state: "running")))
        XCTAssertTrue(SystemItemRunCheck.isRunning(daemon, output: printOutput(path: daemon.path, state: "xpcproxy", pid: 412)))
        // Loaded and idle; the nested `state = running` belongs to another block.
        XCTAssertFalse(SystemItemRunCheck.isRunning(daemon, output: printOutput(path: daemon.path, state: "not running")))
        XCTAssertFalse(SystemItemRunCheck.isRunning(daemon, output: printOutput(path: "\(daemons)/other.plist", state: "running")))
        XCTAssertFalse(SystemItemRunCheck.isRunning(daemon, output: "Could not find service \"com.northwind.harbor\" in domain for system"))
    }

    func testAHelperRunsOnlyAsTheProgramOfTheJob() {
        let helper = item("\(helpers)/com.northwind.harbor.helper", .owned, category: .privilegedHelpers, label: "com.northwind.harbor.helper")
        let plist = "\(daemons)/com.northwind.harbor.helper.plist"

        XCTAssertTrue(SystemItemRunCheck.isRunning(helper, output: printOutput(path: plist, program: helper.path, state: "running")))
        XCTAssertFalse(SystemItemRunCheck.isRunning(helper, output: printOutput(path: plist, program: "/usr/local/bin/other", state: "running")))
    }

    func testRunCheckAsksTheRightDomainOncePerLabel() async {
        let asked = TargetLog()
        let daemon = item("\(daemons)/com.northwind.harbor.plist", .owned, label: "com.northwind.harbor")
        let helper = item("\(helpers)/com.northwind.harbor", .owned, category: .privilegedHelpers, label: "com.northwind.harbor")
        let agent = item("/Library/LaunchAgents/com.northwind.harbor.agent.plist", .unsure, category: .launchAgents, label: "com.northwind.harbor.agent")
        let unread = item("\(daemons)/com.northwind.harbor.odd.plist", .unsure)
        let output = printOutput(path: daemon.path, program: helper.path, state: "running")
        let check = SystemItemRunCheck(uid: 501) { target in
            asked.add(target)
            return target == "system/com.northwind.harbor" ? output : nil
        }

        let running = await check.running(among: [agent, unread, daemon, helper])

        XCTAssertEqual(running, [daemon.path, helper.path])
        XCTAssertEqual(asked.targets, ["system/com.northwind.harbor", "gui/501/com.northwind.harbor.agent"])
    }

    func testRunCheckStopsAskingAtItsCap() async {
        let asked = TargetLog()
        let items = (0..<(SystemItemRunCheck.maxCalls + 4)).map { index in
            item("\(daemons)/com.northwind.job\(index).plist", .owned, label: "com.northwind.job\(index)")
        }
        let folder = daemons
        let check = SystemItemRunCheck(uid: 501) { target in
            asked.add(target)
            return "\tpath = \(folder)/\(target.dropFirst("system/".count)).plist\n\tstate = running"
        }

        let running = await check.running(among: items)

        XCTAssertEqual(asked.targets.count, SystemItemRunCheck.maxCalls)
        XCTAssertEqual(running, Set(items.prefix(SystemItemRunCheck.maxCalls).map(\.path)))
    }

    // MARK: - Re-check

    func testRefreshMarksOnlyMissingFilesGoneAndKeepsTheClasses() async throws {
        let fixture = try SystemFilesFixture()
        defer { fixture.remove() }
        let app = try fixture.makeApp("Harbor VPN", bundleID: "com.northwind.harbor")
        let program = try fixture.makeProgram(in: app)
        let owned = try fixture.makeDaemon("com.northwind.harbor.plist", ["Label": "com.northwind.harbor", "Program": program])
        let unsure = try fixture.makeDaemon("com.northwind.harbor.extra.plist", ["Label": "com.northwind.harbor.extra"])
        let inspector = SystemFilesInspector(
            runCheck: SystemItemRunCheck(uid: 501) { _ in nil },
            finder: VendorUninstallerFinder(applicationFolders: [fixture.applications])
        )

        let first = await inspector.guide(for: app, leftovers: [owned, unsure], installed: [app])
        let guide = try XCTUnwrap(first)
        XCTAssertEqual(guide.items.map(\.ownership), [.owned, .unsure])
        XCTAssertEqual(guide.gone, [])

        // The app goes to the Trash and the user moves the owned file: the class must not be read again.
        try FileManager.default.removeItem(atPath: app.path)
        try FileManager.default.removeItem(atPath: owned.path)
        let after = await inspector.refreshed(guide, for: app)

        XCTAssertEqual(after.items, guide.items)
        XCTAssertEqual(after.gone, [owned.path])
        XCTAssertTrue(after.allOwnedGone)
        XCTAssertNil(after.uninstaller)
    }

    func testAnAppWithoutSystemFilesHasNoGuide() async throws {
        let fixture = try SystemFilesFixture()
        defer { fixture.remove() }
        let app = try fixture.makeApp("Harbor VPN", bundleID: "com.northwind.harbor")
        let inspector = SystemFilesInspector(runCheck: SystemItemRunCheck(uid: 501) { _ in nil })

        let guide = await inspector.guide(for: app, leftovers: [], installed: [app])

        XCTAssertNil(guide)
    }
}

/// Records launchctl targets from any thread.
private final class TargetLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var targets: [String] { lock.withLock { recorded } }

    func add(_ target: String) { lock.withLock { recorded.append(target) } }
}
