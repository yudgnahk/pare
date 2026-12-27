import AppKit
import XCTest
import PareCore
@testable import PareApp

/// Which row the keyboard is on after a change, and what each key does to it.
final class ProcessRowFocusTests: XCTestCase {
    private func id(_ pid: Int32) -> ProcessID { ProcessID(pid: pid, startMicros: 1) }

    private func row(
        _ pid: Int32, depth: Int = 0, children: Bool = false, open: Bool = false,
        eligibility: ProcessQuitEligibility = .allowed, agent: PaseoAgentInfo? = nil
    ) -> ProcessRowModel {
        let child = node(pid + 500)
        return ProcessRowModel(
            ProcessRow(node: node(pid, agent: agent, children: children ? [child] : []), depth: depth, isExpanded: open),
            eligibility: eligibility, canOpenPaseo: agent != nil,
            scale: ProcessBarScale(tree: .empty, physicalBytes: nil), now: Date(timeIntervalSince1970: 0)
        )
    }

    private func node(_ pid: Int32, agent: PaseoAgentInfo? = nil, children: [ProcessNode] = []) -> ProcessNode {
        ProcessNode(
            id: id(pid), name: "node", executableName: "node", executablePath: nil,
            footprintBytes: 1, residentBytes: 1, cpuPercent: nil,
            branchFootprintBytes: 1, branchResidentBytes: 1, branchCPUPercent: nil,
            descendantCount: children.count, branchQuietSeconds: nil, paseoAgent: agent, children: children
        )
    }

    /// 1 is open over 2 (open over 3) and 4; 5 is a closed branch.
    private var rows: [ProcessRowModel] {
        [
            row(1, children: true, open: true), row(2, depth: 1, children: true, open: true), row(3, depth: 2),
            row(4, depth: 1), row(5, children: true)
        ]
    }

    private func command(_ key: ProcessListKey, on pid: Int32?, in rows: [ProcessRowModel]? = nil, hasTicks: Bool = false) -> ProcessListCommand? {
        ProcessListCommand.make(key, rows: rows ?? self.rows, focused: pid.map(id), hasTicks: hasTicks)
    }

    /// The pid the ring is on after the rows changed from `old` to `new`.
    private func followed(_ pid: Int32, from old: [ProcessRowModel], to new: [ProcessRowModel], running: Set<Int32>) -> Int32? {
        ProcessRowFocus(row: id(pid), isActive: true)
            .following(from: old, to: new) { running.contains($0.pid) }.row?.pid
    }

    // MARK: - Keys

    func testArrowsWalkTheShownRowsAndStopAtTheEnds() {
        XCTAssertEqual(command(.down, on: 1), .focus(id(2)))
        XCTAssertEqual(command(.down, on: 3), .focus(id(4)))
        XCTAssertEqual(command(.up, on: 4), .focus(id(3)))
        XCTAssertNil(command(.up, on: 1))
        XCTAssertNil(command(.down, on: 5))
    }

    func testTheMacOSLineComesAfterTheLastRow() {
        XCTAssertEqual(ProcessListCommand.make(.down, rows: rows, focused: id(5), hasTicks: false, hasMacOSLine: true), .focusMacOSLine)
        XCTAssertEqual(ProcessListCommand.make(.down, rows: rows, focused: id(4), hasTicks: false, hasMacOSLine: true), .focus(id(5)))

        func onLine(_ key: ProcessListKey, hasTicks: Bool = false) -> ProcessListCommand? {
            .onMacOSLine(key, rows: rows, hasTicks: hasTicks)
        }
        XCTAssertEqual(onLine(.up), .focus(id(5)))
        XCTAssertEqual(onLine(.space), .toggleMacOS)
        XCTAssertEqual(onLine(.returnKey), .toggleMacOS)
        XCTAssertEqual(onLine(.commandDelete, hasTicks: true), .askAboutTicked)
        for key in [ProcessListKey.down, .left, .right, .commandDelete] { XCTAssertNil(onLine(key)) }
    }

    func testRightOpensAndLeftClosesOrGoesToTheParent() {
        XCTAssertEqual(command(.right, on: 5), .toggle(id(5)))
        XCTAssertNil(command(.right, on: 1), "already open")
        XCTAssertNil(command(.right, on: 3), "nothing to open")

        XCTAssertEqual(command(.left, on: 2), .toggle(id(2)))
        XCTAssertEqual(command(.left, on: 3), .focus(id(2)))
        XCTAssertEqual(command(.left, on: 4), .focus(id(1)), "past the rows of its sibling")
        XCTAssertNil(command(.left, on: 5), "closed and without a parent")
    }

    func testOnlyARowThatMayBeQuitIsTickedOrAskedAbout() {
        let locks: [ProcessQuitEligibility] = [.blocked(.systemProcess), .viaPaseo(agentID: nil)]
        XCTAssertEqual(command(.space, on: 3), .tick(id(3)))
        XCTAssertEqual(command(.commandDelete, on: 3), .ask(id(3)))
        for lock in locks {
            XCTAssertNil(command(.space, on: 9, in: [row(9, eligibility: lock)]))
            XCTAssertNil(command(.commandDelete, on: 9, in: [row(9, eligibility: lock)]))
        }
    }

    func testCommandDeletePrefersTheTicks() {
        XCTAssertEqual(command(.commandDelete, on: 3, hasTicks: true), .askAboutTicked)
        XCTAssertEqual(command(.commandDelete, on: nil, in: [], hasTicks: true), .askAboutTicked, "a search may hide them")
    }

    func testReturnOnlyOpensAnAgent() {
        let agent = PaseoAgentInfo(id: UUID(), cwd: "/u/work/storefront", lastStatus: "running", lastActivityAt: nil)
        XCTAssertEqual(
            command(.returnKey, on: 9, in: [row(9, eligibility: .viaPaseo(agentID: agent.id), agent: agent)]), .openInPaseo(id(9))
        )
        XCTAssertNil(command(.returnKey, on: 3))
    }

    func testWithoutARowNoKeyActsOnOne() {
        for key in [ProcessListKey.up, .down, .left, .right, .space, .commandDelete, .returnKey] {
            XCTAssertNil(command(key, on: nil))
            XCTAssertNil(command(key, on: 77), "a process that is not shown")
        }
    }

    func testKeyCodesNeedTheirExactModifiers() {
        // Arrow keys always come with these two.
        let arrow: NSEvent.ModifierFlags = [.numericPad, .function]
        XCTAssertEqual(ProcessListKey(keyCode: 126, modifiers: arrow), .up)
        XCTAssertEqual(ProcessListKey(keyCode: 125, modifiers: arrow), .down)
        XCTAssertEqual(ProcessListKey(keyCode: 123, modifiers: arrow), .left)
        XCTAssertEqual(ProcessListKey(keyCode: 124, modifiers: arrow), .right)
        XCTAssertEqual(ProcessListKey(keyCode: 49, modifiers: .capsLock), .space)
        XCTAssertEqual(ProcessListKey(keyCode: 36, modifiers: []), .returnKey)
        XCTAssertEqual(ProcessListKey(keyCode: 53, modifiers: []), .escape)
        XCTAssertEqual(ProcessListKey(keyCode: 51, modifiers: .command), .commandDelete)
        XCTAssertNil(ProcessListKey(keyCode: 51, modifiers: []), "Delete alone asks nothing")
        XCTAssertNil(ProcessListKey(keyCode: 51, modifiers: [.command, .option]))
        XCTAssertNil(ProcessListKey(keyCode: 49, modifiers: .command))
        XCTAssertTrue(ProcessListKey.down.repeats)
        XCTAssertFalse(ProcessListKey.space.repeats, "a held Space must not flip the tick")
    }

    // MARK: - Following

    func testTheFocusStaysWithItsProcessWhereverItMoves() {
        XCTAssertEqual(followed(4, from: rows, to: rows.reversed(), running: [1, 2, 3, 4, 5]), 4)
    }

    func testAnEndedProcessHandsOverToTheRowBelowElseAbove() {
        XCTAssertEqual(followed(3, from: rows, to: [row(1), row(2), row(4), row(5)], running: [1, 2, 4, 5]), 4)
        XCTAssertEqual(followed(5, from: rows, to: [row(1), row(2), row(3), row(4)], running: [1, 2, 3, 4]), 4)
        XCTAssertEqual(followed(2, from: rows, to: [row(1), row(4), row(5), row(3)], running: [1, 3, 4, 5]), 4,
                       "not to its own child, which moved away")
    }

    func testAClosedBranchTakesTheFocusOfWhatItHides() {
        XCTAssertEqual(followed(3, from: rows, to: [row(1), row(5)], running: [1, 2, 3, 4, 5]), 1)
        XCTAssertEqual(followed(4, from: rows, to: [row(1), row(5)], running: [1, 2, 3, 5]), 5, "it ended, so not its parent")
    }

    func testAnEmptyListKeepsTheProcessForLater() {
        XCTAssertEqual(followed(3, from: rows, to: [], running: [3]), 3)
        XCTAssertEqual(followed(3, from: [], to: rows, running: [3]), 3)
        XCTAssertEqual(followed(9, from: [], to: rows, running: []), 1)
    }

    func testAListNeverFocusedChoosesNoRow() {
        XCTAssertNil(ProcessRowFocus().following(from: [], to: rows) { _ in true }.row)
        XCTAssertEqual(ProcessRowFocus(isActive: true).following(from: [], to: rows) { _ in true }.row, id(1))
    }
}
