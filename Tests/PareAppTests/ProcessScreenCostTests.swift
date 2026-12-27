import Foundation
import PareCore
import XCTest
@testable import PareApp

/// What one sample of a busy Mac costs; `screen` and `search` run on the main thread, `policy` does not.
@MainActor
final class ProcessScreenCostTests: XCTestCase {
    private static let rootCount = 50
    private static let childrenPerRoot = 9
    private static let rounds = 20

    private func processes() -> [ScreenProcess] {
        (0..<Self.rootCount).flatMap { root -> [ScreenProcess] in
            let parent = Int32(1_000 + root * 100)
            let children = (1...Self.childrenPerRoot).map { child in
                ScreenProcess(pid: parent + Int32(child), parent: parent, name: "Tool \(child)", mb: UInt64(10 * child))
            }
            return [ScreenProcess(pid: parent, name: "App \(root)", mb: UInt64(100 + root))] + children
        }
    }

    private func milliseconds(_ work: () -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        for _ in 0..<Self.rounds { work() }
        return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / Double(Self.rounds) / 1_000_000
    }

    /// Prints one `MEASURE P11` line; the times are never asserted, because they depend on the machine.
    func testCostOfASampleWithFiveHundredProcesses() async {
        let model = ProcessMonitorViewModel.fixture(ScreenProvider(processes()))
        await model.refreshOnce()
        for root in model.tree.roots { model.toggle(root.id) }
        XCTAssertEqual(model.screen.processCount, 500)
        XCTAssertEqual(model.screen.rows.count, 500)

        let context = ProcessQuitContext(pareProcessID: 999, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil })
        let draw = milliseconds { model.update { _ in } }
        let policy = milliseconds { _ = ProcessQuitPolicy.eligibility(in: model.tree, context: context) }
        model.query = "tool 3"
        let search = milliseconds { model.update { _ in } }

        XCTAssertEqual(model.screen.search?.matchCount, Self.rootCount)
        print(String(format: "MEASURE P11 processes=500 rows=500 screen_ms=%.2f policy_ms=%.2f search_ms=%.2f", draw, policy, search))
    }

    /// The usual Mac: 445 of 547 processes belong to macOS. Only the listed ones are formatted.
    func testCostOfASampleWithMacOSHiddenAndShown() async {
        let macOS = (0..<445).map { ScreenProcess(pid: Int32(10_000 + $0), name: "daemon \($0)", binary: "/usr/libexec/daemon\($0)") }
        let users = (0..<102).map { ScreenProcess(pid: Int32(20_000 + $0), name: "App \($0)") }
        let model = ProcessMonitorViewModel.fixture(ScreenProvider(macOS + users))
        await model.refreshOnce()
        XCTAssertEqual(model.screen.rows.count, 102)

        let tree = model.tree
        let eligibility = model.eligibility
        let split = milliseconds { _ = MacOSProcessSplit(tree, eligibility: eligibility) }
        let hidden = milliseconds { model.update { _ in } }
        model.toggleMacOS()
        XCTAssertEqual(model.screen.rows.count, 547)
        let shown = milliseconds { model.update { _ in } }

        print(String(format: "MEASURE P11 processes=547 macos=445 split_ms=%.2f hidden_ms=%.2f shown_ms=%.2f", split, hidden, shown))
    }
}
