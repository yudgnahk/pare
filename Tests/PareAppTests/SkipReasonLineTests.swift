import XCTest
import PareCore
@testable import PareApp

final class SkipReasonLineTests: XCTestCase {

    private struct Failure: Error {}

    private func held(_ path: String, by holder: String) -> CleanupSkippedItem {
        CleanupSkippedItem(path: path, error: .inUse(path, holder: holder))
    }

    func testAnItemExplainedByQuitChromeIsNotListedAsInUseToo() {
        let lines = SkipReasonLine.lines(after: [
            held("/chrome", by: "Chrome; quit Chrome first"),
            held("/tail", by: "tail (pid 9)"),
            CleanupSkippedItem(path: "/new", error: .tooNew("/new")),
            CleanupSkippedItem(path: "/half", error: .permanentDeleteFailed("/half", Failure(), mayBePartial: true)),
        ])

        XCTAssertEqual(lines.map(\.text), [
            "1 of 3 items skipped: quit Chrome first.", "1 item skipped: in use.", "1 item skipped: too recent.",
        ])
        XCTAssertEqual(lines.map { $0.items.map(\.path) }, [["/chrome"], ["/tail"], ["/new"]])
        XCTAssertEqual(lines[1].items.first?.detail, "tail (pid 9)")
    }

    func testNothingSkippedMeansNoLine() {
        XCTAssertEqual(SkipReasonLine.lines(after: []), [])
    }

    func testHiddenCountIsWhatTheCapLeftOut() {
        let skipped = (0..<30).map { CleanupSkippedItem(path: "/f\($0)", error: .tooNew("/f\($0)")) }

        let lines = SkipReasonLine.lines(after: skipped)

        XCTAssertEqual(lines.map(\.count), [30])
        XCTAssertEqual(lines.first?.hiddenCount, 30 - CleanupSkipGroup.itemLimit)
    }
}
