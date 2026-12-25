import SwiftUI
import XCTest
@testable import PareApp

/// Column widths, bars and header labels of the process list.
@MainActor
final class ProcessListLayoutTests: XCTestCase {
    /// The list at the default and the smallest window.
    private let defaultWidth: CGFloat = 952
    private let smallestWidth: CGFloat = 692

    private func scale(zoom: CGFloat = 1) -> DisplayScale {
        DisplayScale(sizeClass: .compact, baseFactor: DisplayScale.compactBase, userZoom: zoom)
    }

    func testBarsAndIconsGoAsRoomRunsOut() {
        let wide = ProcessColumns(listWidth: defaultWidth, scale: .regular)
        XCTAssertEqual(wide.density, .wide)
        XCTAssertNotNil(wide.memoryBar)
        XCTAssertNotNil(wide.cpuBar)
        XCTAssertNotNil(wide.icon)

        let narrow = ProcessColumns(listWidth: smallestWidth, scale: scale())
        XCTAssertEqual(narrow.density, .narrow)
        XCTAssertEqual(narrow.memoryBar, 56)
        XCTAssertNil(narrow.cpuBar)

        let tight = ProcessColumns(listWidth: smallestWidth, scale: scale(zoom: 2))
        XCTAssertEqual(tight.density, .tight)
        XCTAssertNil(tight.icon, "the name needs the room more")
        XCTAssertNil(tight.memoryBar)
        XCTAssertNil(tight.cpuBar)
    }

    func testTheNumbersKeepTheirWidthWhateverTheLayout() {
        let wide = ProcessColumns(listWidth: defaultWidth, scale: scale())
        let narrow = ProcessColumns(listWidth: smallestWidth, scale: scale())
        XCTAssertEqual(wide.memoryText, narrow.memoryText)
        XCTAssertEqual(wide.cpuText, narrow.cpuText)
    }

    func testAnIndentLeavesRoomForTheName() {
        let columns = ProcessColumns(listWidth: smallestWidth, scale: scale(zoom: 2))
        XCTAssertEqual(columns.indent(depth: 0), 0)
        XCTAssertLessThan(columns.indent(depth: 1), columns.indent(depth: 2))

        let deepest = columns.indent(depth: 200)
        XCTAssertEqual(deepest, columns.indent(depth: 100), "it stops growing")
        let marks = columns.control + columns.disclosure + (columns.icon ?? 0)
        XCTAssertLessThan(marks + deepest + columns.memory + columns.cpu, smallestWidth)
    }

    func testABarShowsAnythingAboveZeroAndNeverMoreThanItsTrack() {
        XCTAssertEqual(ShareBarFill.width(of: 0, in: 100), 0)
        XCTAssertEqual(ShareBarFill.width(of: -1, in: 100), 0)
        XCTAssertEqual(ShareBarFill.width(of: 0.0001, in: 100), ShareBarFill.minWidth)
        XCTAssertEqual(ShareBarFill.width(of: 0.5, in: 100), 50)
        XCTAssertEqual(ShareBarFill.width(of: 1.5, in: 100), 100)
        XCTAssertEqual(ShareBarFill.width(of: 0.5, in: 0), 0)
        XCTAssertTrue(ShareBarFill(fraction: 0).path(in: CGRect(x: 0, y: 0, width: 100, height: 6)).isEmpty)
    }

    func testHeadersSayHowTheListIsSorted() {
        XCTAssertEqual(ProcessListCard.headerLabel("Memory", isSorted: true), "Memory, sorted descending")
        XCTAssertEqual(ProcessListCard.headerLabel("CPU", isSorted: false), "CPU")
    }
}
