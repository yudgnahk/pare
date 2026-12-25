import XCTest
@testable import PareApp

final class DestinationShortcutsTests: XCTestCase {

    func testFirstSevenSidebarRowsGetDigitsInOrder() {
        let sidebarOrder = SidebarSection.allCases.flatMap(\.destinations)

        XCTAssertEqual(sidebarOrder.compactMap(\.shortcutDigit), Array("1234567"))
        XCTAssertEqual(sidebarOrder.first?.shortcutDigit, "1")
        XCTAssertNil(AppDestination.settings.shortcutDigit)
    }

    func testTooltipNamesTheShortcut() {
        XCTAssertEqual(AppDestination.smartScan.sidebarHelp, "Smart Scan (⌘1)")
        XCTAssertEqual(AppDestination.settings.sidebarHelp, "Settings (⌘,)")
    }
}
