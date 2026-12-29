import XCTest
@testable import PareCore

/// What the list keeps without macOS's own processes, and the numbers that stand for them.
final class MacOSProcessSplitTests: XCTestCase {
    private typealias Fixture = ProcessTreeFixture

    private func splitting(_ tree: ProcessTree) -> MacOSProcessSplit {
        let context = ProcessQuitContext(pareProcessID: 999, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil })
        return MacOSProcessSplit(tree, eligibility: ProcessQuitPolicy.eligibility(in: tree, context: context))
    }

    /// macOS 10 runs the user's 11 and macOS's 14; 11 runs macOS's 12, which runs the user's 13. 20 has no readable path.
    private let nested = ProcessTreeBuilder.build([
        ProcessTreeFixture.input(10, path: "/usr/libexec/runner", mb: 10, cpu: 2),
        ProcessTreeFixture.input(11, parent: 10, path: "/opt/tools/bin/sync", mb: 100, cpu: 1),
        ProcessTreeFixture.input(12, parent: 11, name: "helper", path: "/usr/sbin/helper", mb: 20, cpu: 60),
        ProcessTreeFixture.input(13, parent: 12, path: "/opt/tools/bin/leaf", mb: 5, cpu: 0),
        ProcessTreeFixture.input(14, parent: 10, path: "/System/Library/agent", mb: 3, cpu: 5),
        ProcessTreeFixture.input(20, mb: 7, cpu: 0)
    ])

    func testOnlyMacOSLeavesAndWhatRanUnderItMovesUp() {
        let split = splitting(nested)

        XCTAssertEqual(Fixture.pids(split.roots), [11, 13, 20], "an unknown executable is not macOS")
        XCTAssertEqual(split.roots.map(\.id.pid), [11, 20])
        XCTAssertEqual(split.roots.first?.children.map(\.id.pid), [13], "under its nearest listed ancestor")
    }

    func testTotalsKeepTheWholeBranchAndSayWhatIsNotListed() throws {
        let split = splitting(nested)
        let lifted = try XCTUnwrap(split.roots.first)

        XCTAssertEqual(lifted.branchFootprintBytes, 125 << 20)
        XCTAssertEqual(lifted.branchCPUPercent, 61)
        XCTAssertEqual(lifted.descendantCount, 2)
        XCTAssertEqual(split.hiddenBelow, [Fixture.id(11): 1])
    }

    func testEachMacOSProcessIsCountedOnceByItsOwnNumbers() {
        let usage = splitting(nested).usage

        XCTAssertEqual(usage.processCount, 3)
        XCTAssertEqual(usage.footprintBytes, 33 << 20)
        XCTAssertEqual(usage.cpuPercent, 67)
        XCTAssertEqual(usage.busiest, MacOSProcessUsage.Busy(name: "helper", cpuPercent: 60))
    }

    func testABusyOneIsNamedFromHalfACore() {
        func busiest(_ loads: [Double?]) -> String? {
            splitting(ProcessTreeBuilder.build(loads.enumerated().map { index, load in
                Fixture.input(Int32(30 + index), path: "/usr/libexec/d", cpu: load)
            })).usage.busiest?.name
        }
        XCTAssertNil(busiest([ProcessHolders.minCPUPercent - 0.1, nil]))
        XCTAssertEqual(busiest([1, ProcessHolders.minCPUPercent]), "p31")
        XCTAssertEqual(busiest([70, 70]), "p30", "a tie does not flicker")
    }

    func testWithoutAReadingThereIsNoCPUNumber() {
        XCTAssertNil(splitting(ProcessTreeBuilder.build([Fixture.input(30, path: "/usr/libexec/d")])).usage.cpuPercent)
    }

    func testAppsOfAppleStayAndTheirWidgetsLeave() {
        let safari = "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari"
        let widget = "/System/Applications/Clock.app/Contents/PlugIns/WorldClockWidget.appex/Contents/MacOS/WorldClockWidget"
        let split = splitting(ProcessTreeBuilder.build([
            Fixture.input(40, path: safari),
            Fixture.input(41, path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
            Fixture.input(42, path: widget),
            Fixture.input(43, path: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"),
        ]))

        XCTAssertEqual(Set(Fixture.pids(split.roots)), [40, 41])
        XCTAssertEqual(split.usage.processCount, 2)
    }

    func testAnUnjudgedProcessStays() {
        let split = MacOSProcessSplit(nested, eligibility: [:])

        XCTAssertEqual(split.roots, nested.roots)
        XCTAssertEqual(split.usage.processCount, 0)
        XCTAssertTrue(split.hiddenBelow.isEmpty)
    }

    func testEveryProcessIsListedOrCountedAndNoneTwice() {
        // Three deep chains that change between macOS and the user at every length.
        let pids: [Int32] = Array(100..<400)
        let users = Set(pids.filter { $0 % 7 >= 4 })
        let tree = ProcessTreeBuilder.build(pids.map { pid in
            Fixture.input(pid, parent: pid < 103 ? 1 : pid - 3, path: users.contains(pid) ? "/opt/tools/bin/t" : "/usr/libexec/d", mb: 1)
        })
        let split = splitting(tree)
        let listed = Fixture.pids(split.roots)

        XCTAssertEqual(Set(listed), users)
        XCTAssertEqual(listed.count, users.count)
        XCTAssertEqual(split.usage.processCount + listed.count, tree.processCount)
        XCTAssertEqual(split.usage.footprintBytes, UInt64(split.usage.processCount) << 20)
    }
}
