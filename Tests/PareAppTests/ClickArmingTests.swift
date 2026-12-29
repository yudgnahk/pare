import AppKit
import XCTest
@testable import PareApp

/// A button that has just appeared, or that now means something else, takes no click at once.
@MainActor
final class ClickArmingTests: XCTestCase {

    private var time: TimeInterval = 100

    private func click(at time: TimeInterval, count: Int = 1, _ type: NSEvent.EventType = .leftMouseUp) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: count, pressure: 1
        ))
    }

    private func armed(_ event: NSEvent? = nil) -> ClickArming {
        let arming = ClickArming(now: { [unowned self] in self.time })
        arming.arm(event)
        return arming
    }

    func testAClickInTheFirstMomentIsDropped() throws {
        let arming = armed()
        time = 100.3
        XCTAssertFalse(arming.accepts(try click(at: 100.3)), "a second quick click has clickCount 1 once the pointer moved")
        time = 100.6
        XCTAssertTrue(arming.accepts(try click(at: 100.6)))
    }

    func testTheMomentStartsAgainWhenTheContentChanges() throws {
        let arming = armed()
        time = 105
        arming.arm(nil)
        XCTAssertFalse(arming.accepts(try click(at: 105.2)))
        XCTAssertTrue(arming.accepts(try click(at: 105.7)))
    }

    func testAClickThatWaitedInTheQueueCountsFromWhenItWasMade() throws {
        let arming = armed()
        time = 103
        XCTAssertFalse(arming.accepts(try click(at: 99.8)), "made before the button was there, handled after a hang")
    }

    func testDoubleAndTripleClicksNeverCount() throws {
        let arming = armed()
        time = 110
        XCTAssertFalse(arming.accepts(try click(at: 109, count: 2)))
        XCTAssertFalse(arming.accepts(try click(at: 110, count: 3)))
    }

    func testKeysAndVoiceOverPassAtOnce() throws {
        let key = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 100, windowNumber: 0, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        ))
        XCTAssertTrue(armed().accepts(key))
        XCTAssertTrue(armed().accepts(nil))
    }

    func testVoiceOverPassesWhileTheClickThatOpenedTheReviewIsStillTheLastEvent() throws {
        let opener = try click(at: 99.9, count: 2)
        let arming = armed(opener)
        time = 102
        XCTAssertTrue(arming.accepts(opener))
    }

    func testADroppedClickDoesNotHoldVoiceOverBackLater() throws {
        let arming = armed()
        let early = try click(at: 100.2)
        time = 100.2
        XCTAssertFalse(arming.accepts(early))
        time = 102
        XCTAssertTrue(arming.accepts(early))
    }

    func testAPressStartsTheMomentAgain() {
        let arming = armed()
        time = 120
        var runs = 0
        arming.press { runs += 1 }
        XCTAssertEqual(runs, 1)
        XCTAssertFalse(arming.accepts(try? click(at: 120.1)), "the page has not been drawn again yet")
    }

    func testALongerMomentHoldsLonger() throws {
        let arming = armed()
        time = 100.8
        XCTAssertFalse(arming.accepts(try click(at: 100.8), after: 1))
        time = 101.2
        XCTAssertTrue(arming.accepts(try click(at: 101.2), after: 1))
    }

    // MARK: - What the footer arms for

    private func content(
        _ phase: TaskPhase = .review, facts: String = "3 items · 2 GB", isEnabled: Bool = true, note: String? = nil
    ) -> TaskFooterContent {
        TaskFooterContent(
            phase: phase, header: TaskHeaderModel(backTitle: "Smart Scan", title: "Clean", facts: facts, announcement: ""),
            footer: TaskFooterModel(
                note: note, primary: TaskAction(title: "Move to Trash", isDestructive: true, isEnabled: isEnabled) {}
            )
        )
    }

    func testASmallerReviewIsNewContent() {
        XCTAssertNotEqual(content(), content(facts: "2 items · 1 GB"))
    }

    func testAPrimaryThatTurnsOnIsNewContent() {
        XCTAssertNotEqual(content(isEnabled: false), content())
    }

    func testEachPhaseIsNewContentButARunsWordsAreNot() {
        XCTAssertNotEqual(content(.review), content(.progress))
        XCTAssertNotEqual(content(.progress), content(.result))
        XCTAssertEqual(content(.progress, facts: "1 of 5"), content(.progress, facts: "2 of 5"), "Stop stays usable")
        XCTAssertEqual(content(), content(note: "Undo in History."))
    }
}
