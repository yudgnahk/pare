import XCTest
@testable import PareApp

final class SidebarMarkTests: XCTestCase {

    private func status(
        _ phase: TaskPhase, label: String = "Uninstalling 3 of 6", fraction: Double? = nil,
        needsAnswer: Bool = false, hasProblems: Bool = false
    ) -> TaskStatus {
        TaskStatus(
            destination: .apps, kind: .uninstall, phase: phase, label: label,
            fraction: fraction, needsAnswer: needsAnswer, hasProblems: hasProblems
        )
    }

    func testIdleRowHasNoMark() {
        XCTAssertNil(SidebarMark(status: nil, activity: nil))
    }

    func testEveryStateOfTheTable() {
        let activity = PageActivity(label: "Scanning")
        let cases: [(name: String, status: TaskStatus?, activity: PageActivity?,
                     symbol: SidebarMark.Symbol?, value: String, tooltip: String?)] = [
            ("activity", nil, activity, .spinner, "working", "Scanning"),
            ("activity with fraction", nil, PageActivity(label: "Scanning", fraction: 0.4),
             .ring(percent: 40), "working, 40 percent", "Scanning"),
            ("progress", status(.progress), nil, .spinner, "working", "Uninstalling 3 of 6"),
            ("progress with fraction", status(.progress, fraction: 0.4), nil,
             .ring(percent: 40), "working, 40 percent", "Uninstalling 3 of 6"),
            ("needs answer", status(.progress, fraction: 0.4, needsAnswer: true), nil,
             .needsAnswer, "needs your answer", "Needs your answer. Uninstalling 3 of 6"),
            ("result", status(.result, label: "6 uninstalled"), nil, .done, "done", "6 uninstalled"),
            ("result with problems", status(.result, label: "4 of 6 uninstalled", hasProblems: true), nil,
             .doneWithProblems, "done, some items kept", "4 of 6 uninstalled"),
            ("review", status(.review), nil, nil, "review open", nil),
        ]
        for row in cases {
            let mark = SidebarMark(status: row.status, activity: row.activity)
            XCTAssertEqual(mark?.symbol, row.symbol, row.name)
            XCTAssertEqual(mark?.spokenValue, row.value, row.name)
            XCTAssertEqual(mark?.tooltip, row.tooltip, row.name)
        }
    }

    func testTaskComesBeforePageActivity() {
        let activity = PageActivity(label: "Scanning")

        XCTAssertEqual(SidebarMark(status: status(.result), activity: activity)?.symbol, .done)
        XCTAssertEqual(SidebarMark(status: status(.progress, fraction: 0.5), activity: activity)?.symbol, .ring(percent: 50))
    }

    func testReviewLetsPageActivityShow() {
        let mark = SidebarMark(status: status(.review), activity: PageActivity(label: "Scanning"))

        XCTAssertEqual(mark?.symbol, .spinner)
        XCTAssertEqual(mark?.tooltip, "Scanning")
    }

    func testQuestionInReviewOrResultStillAsks() {
        XCTAssertEqual(SidebarMark(status: status(.review, needsAnswer: true), activity: nil)?.symbol, .needsAnswer)
        XCTAssertEqual(SidebarMark(status: status(.result, needsAnswer: true), activity: nil)?.symbol, .needsAnswer)
    }

    func testFractionIsCoarseAndClamped() {
        func symbol(_ fraction: Double) -> SidebarMark.Symbol? {
            SidebarMark(status: status(.progress, fraction: fraction), activity: nil)?.symbol
        }

        XCTAssertEqual(symbol(0.41), symbol(0.44))
        XCTAssertEqual(symbol(0.44), .ring(percent: 40))
        XCTAssertEqual(symbol(0.45), .ring(percent: 45))
        XCTAssertEqual(symbol(0.999), .ring(percent: 100))
        XCTAssertEqual(symbol(-1), .ring(percent: 0))
        XCTAssertEqual(symbol(7), .ring(percent: 100))
        XCTAssertEqual(symbol(.nan), .spinner)
    }

    func testEmptyLabelKeepsTheRowTooltip() {
        XCTAssertNil(SidebarMark(status: status(.progress, label: ""), activity: nil)?.tooltip)
    }
}
