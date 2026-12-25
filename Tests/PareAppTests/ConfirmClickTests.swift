import AppKit
import XCTest
@testable import PareApp

/// Clicks around an open question: a double click is one answer, and a click elsewhere on the page is Cancel.
final class ConfirmClickTests: XCTestCase {

    private func click(_ type: NSEvent.EventType, count: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: count, pressure: 1
        ))
    }

    func testOnlyTheSecondClickOfADoubleClickIsDropped() throws {
        XCTAssertFalse(RepeatedClick.isOne(nil), "A key or VoiceOver press")
        XCTAssertFalse(RepeatedClick.isOne(try click(.leftMouseUp, count: 1)))
        XCTAssertTrue(RepeatedClick.isOne(try click(.leftMouseUp, count: 2)))
        XCTAssertTrue(RepeatedClick.isOne(try click(.leftMouseDown, count: 2)))
        XCTAssertFalse(RepeatedClick.isOne(try click(.mouseMoved, count: 0)))
    }

    @MainActor
    func testAClickIsPlacedByTheQuestionThenThePage() {
        let page = NSRect(x: 200, y: 0, width: 800, height: 600)
        let question = NSRect(x: 220, y: 20, width: 760, height: 60)
        func place(_ x: CGFloat, _ y: CGFloat, question: NSRect?) -> OutsideClickArea.Place {
            OutsideClickArea.place(of: NSPoint(x: x, y: y), page: page, question: question)
        }
        XCTAssertEqual(place(900, 40, question: question), .question)
        XCTAssertEqual(place(500, 300, question: question), .page)
        XCTAssertEqual(place(100, 300, question: question), .elsewhere, "the sidebar still works")
        XCTAssertEqual(place(900, 40, question: nil), .page)
    }

    func testVoiceOverHearsEveryLineAndTheSafeAnswer() {
        XCTAssertEqual(
            InlineConfirmText.spoken(question: "Restart Finder?", details: ["Stops any copy.", "Runs `killall Finder`."]),
            "Restart Finder? Stops any copy. Runs killall Finder. Return answers Cancel."
        )
    }
}
