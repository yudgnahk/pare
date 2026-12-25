import XCTest
@testable import PareApp
@testable import PareCore

/// What Smart Scan asked to show, the line for an empty search, and when Many copies opens.
@MainActor
final class ProcessListFilterTests: XCTestCase {
    private let slack = ScreenProcess(pid: 10, name: "Slack", mb: 300)
    private let helper = ScreenProcess(pid: 11, parent: 10, name: "Helper", mb: 50)
    private let figma = ScreenProcess(pid: 20, name: "Figma", mb: 200)
    /// 100 s after 1970; the fixture's processes start in its first microsecond.
    private let scanned = Date(timeIntervalSince1970: 100)

    private func pids(_ model: ProcessMonitorViewModel) -> [Int32] {
        model.screen.rows.map(\.id.pid)
    }

    // MARK: - show(pids:)

    func testShowLeavesOnlyTheNamedProcessesAndTicksNothing() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, helper, figma]))
        await model.refreshOnce()
        model.toggleSelection(figma.id)

        model.show(pids: [11], seenAt: scanned)
        await model.refreshOnce()

        XCTAssertEqual(pids(model), [10, 11], "with its parent")
        XCTAssertEqual(model.screen.rows.map(\.isSearchContext), [true, false])
        XCTAssertEqual(model.screen.focusText, "Showing 1 process from Smart Scan.")
        XCTAssertNil(model.screen.emptyText)
        XCTAssertEqual(model.screen.countText, "1 of 3 · \(ProcessFormat.memory(50 << 20))")
        XCTAssertEqual(model.selection, [figma.id], "the user's own hidden tick stays, and nothing joins it")
        XCTAssertEqual(model.screen.selectedBytes, 200 << 20)
        XCTAssertNil(model.quitRequest)
        XCTAssertNil(model.forceQuitRequest)
        XCTAssertEqual(model.eligibility.count, 3, "the policy still reads the whole tree")
    }

    func testAProcessThatIsGoneIsSaidOnlyAfterANewSample() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, figma]))
        await model.refreshOnce()

        model.show(pids: [40], seenAt: scanned)
        XCTAssertEqual(model.screen.focusText, "Looking for 1 process from Smart Scan.")
        XCTAssertNil(model.screen.emptyText, "the last tree may be old")

        await model.refreshOnce()
        XCTAssertNil(model.screen.focusText)
        XCTAssertEqual(model.screen.emptyText, "This process has quit or restarted since the scan.")
        XCTAssertEqual(model.screen.countText, "0 of 2")
        XCTAssertTrue(model.screen.rows.isEmpty)

        model.showAll()
        XCTAssertNil(model.screen.emptyText)
        XCTAssertEqual(pids(model), [10, 20])
    }

    func testAReusedPidIsNeverShownAsTheOneTheScanSaw() async {
        let atTheScan = ScreenProcess(pid: 10, name: "Slack", mb: 300, start: 100_000_000)
        let later = ScreenProcess(pid: 20, name: "Notes", mb: 200, start: 100_000_001)
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([atTheScan, later]))

        model.show(pids: [10, 20], seenAt: scanned)
        await model.refreshOnce()

        XCTAssertEqual(pids(model), [10])
        XCTAssertEqual(model.screen.focusText, "Showing 1 process from Smart Scan. 1 more quit or restarted since.")
    }

    func testANamedProcessUnderAnotherIsShownToo() async {
        let other = ScreenProcess(pid: 12, parent: 10, name: "Other Helper", mb: 50)
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, helper, other, figma]))

        model.show(pids: [10, 11], seenAt: scanned)
        await model.refreshOnce()

        XCTAssertEqual(pids(model), [10, 11])
        XCTAssertEqual(model.screen.rows.map(\.isSearchContext), [false, false], "both were named")
        XCTAssertEqual(model.screen.search, ProcessScreenModel.Search(matchCount: 2, footprintBytes: 400 << 20))
    }

    func testTypingEndsAFocusButAFieldWritingBackItsTextDoesNot() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, figma]))
        model.show(pids: [10], seenAt: scanned)
        await model.refreshOnce()

        model.query = ""
        XCTAssertEqual(pids(model), [10])

        model.query = "figma"
        XCTAssertEqual(pids(model), [20])
        XCTAssertNil(model.screen.focusText)

        model.query = ""
        XCTAssertEqual(pids(model), [10, 20], "the focus does not come back")
    }

    func testShowWithoutPidsSortsEverythingByMemory() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, figma]))
        await model.refreshOnce()
        model.sort = .cpu
        model.query = "figma"

        model.show(pids: [], seenAt: scanned)

        XCTAssertEqual(model.query, "")
        XCTAssertEqual(model.screen.sort, .memory)
        XCTAssertEqual(pids(model), [10, 20])
        XCTAssertNil(model.screen.focusText)
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testRowsOpenedInAFocusLeaveTheTreeAlone() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, helper, figma]))
        await model.refreshOnce()
        model.query = "figma"

        model.show(pids: [10], seenAt: scanned)
        XCTAssertEqual(model.query, "", "one filter at a time")
        XCTAssertEqual(pids(model), [10])
        model.toggle(slack.id)
        XCTAssertEqual(pids(model), [10, 11])

        model.showAll()
        XCTAssertEqual(pids(model), [10, 20])
        XCTAssertTrue(model.expanded.isEmpty)
    }

    // MARK: - Search without a match

    func testNoMatchSaysWhatWasTyped() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider([slack, figma]))
        await model.refreshOnce()

        model.query = " figmaa "

        XCTAssertEqual(model.screen.emptyText, "No process named “figmaa”.")
        XCTAssertEqual(model.screen.countText, "0 of 2")
        model.showAll()
        XCTAssertEqual(model.query, "")
        XCTAssertNil(model.screen.emptyText)
    }

    // MARK: - Many copies

    private func kind(_ bytes: UInt64) -> ProcessKindTotal {
        ProcessKindTotal(name: "node", processCount: 3, footprintBytes: bytes, residentBytes: 0)
    }

    func testCopiesMatterOnlyWithMemoryTroubleAndAHeavyKind() {
        let trouble = SystemHealth(title: "Heavy swap", detail: "", severity: .notice, isAboutMemory: true)
        let hot = SystemHealth(title: "Your Mac is running hot", detail: "", severity: .warning)

        XCTAssertTrue(ManyCopiesDisclosure.matters(health: trouble, kinds: [kind(1 << 20), kind(1 << 30)]))
        XCTAssertFalse(ManyCopiesDisclosure.matters(health: trouble, kinds: [kind((1 << 30) - 1)]))
        XCTAssertFalse(ManyCopiesDisclosure.matters(health: trouble, kinds: []))
        XCTAssertFalse(ManyCopiesDisclosure.matters(health: hot, kinds: [kind(1 << 30)]))
    }

    func testTheChipsOpenByThemselvesButNeverShutOnASample() {
        let calm = ManyCopiesDisclosure()
        XCTAssertFalse(calm.isOpen)
        XCTAssertFalse(calm.sampled(matters: false).isOpen)

        let opened = calm.sampled(matters: true)
        XCTAssertTrue(opened.isOpen)
        XCTAssertTrue(opened.sampled(matters: false).isOpen)
        XCTAssertTrue(calm.toggled(whileItMatters: false).sampled(matters: false).isOpen, "the user's choice")
    }

    func testChipsClosedDuringTroubleStayClosed() {
        let closed = ManyCopiesDisclosure().sampled(matters: true).toggled(whileItMatters: true)
        XCTAssertFalse(closed.isOpen)
        XCTAssertFalse(closed.sampled(matters: false).sampled(matters: true).isOpen)

        let closedInCalm = ManyCopiesDisclosure().toggled(whileItMatters: false).toggled(whileItMatters: false)
        XCTAssertFalse(closedInCalm.isOpen)
        XCTAssertTrue(closedInCalm.sampled(matters: true).isOpen)
    }

    /// Opening the chips, or another line of them, would move the row under the pointer.
    func testTheChipsWaitWhileTheOrderIsHeld() {
        let model = ProcessMonitorViewModel.fixture()
        model.applySnapshotTree(SnapshotFixtures.processTree, expanded: [], readings: SnapshotFixtures.calmReadings)
        XCTAssertFalse(model.screen.showsCopies)
        let kinds = model.screen.kinds
        model.toggleSelection(SnapshotFixtures.xcodeProcess)
        XCTAssertTrue(model.isOrderFrozen)

        model.applySnapshotTree(SnapshotFixtures.heavyProcessTree, expanded: [], readings: SnapshotFixtures.pressureReadings)
        XCTAssertTrue(model.screen.health.isAboutMemory)
        XCTAssertFalse(model.screen.showsCopies)
        XCTAssertEqual(model.screen.kinds, kinds)

        model.clearSelection()
        model.applySnapshotTree(SnapshotFixtures.heavyProcessTree, expanded: [], readings: SnapshotFixtures.pressureReadings)
        XCTAssertTrue(model.screen.showsCopies)
        XCTAssertNotEqual(model.screen.kinds, kinds)

        model.toggleCopies()
        XCTAssertFalse(model.screen.showsCopies)
    }
}
