import SwiftUI
import XCTest
@testable import PareApp

final class BreathingHaloTests: XCTestCase {
    func testLoopingIsAllowedOnlyWithoutReduceMotion() {
        XCTAssertTrue(MotionPolicy.allowsLooping(reduceMotion: false))
        XCTAssertFalse(MotionPolicy.allowsLooping(reduceMotion: true))
    }

    func testLoopRunsOnlyWhenVisibleActiveAndMotionAllowed() {
        let cases: [(visible: Bool, active: Bool, reduceMotion: Bool, expected: Bool)] = [
            (true, true, false, true),
            (false, true, false, false),
            (true, false, false, false),
            (true, true, true, false),
            (false, false, false, false),
            (false, true, true, false),
            (true, false, true, false),
            (false, false, true, false),
        ]
        for item in cases {
            XCTAssertEqual(
                MotionPolicy.shouldLoop(
                    windowVisible: item.visible, appActive: item.active, reduceMotion: item.reduceMotion
                ),
                item.expected,
                "visible \(item.visible), active \(item.active), reduce motion \(item.reduceMotion)"
            )
        }
    }

    func testHaloStopsRunFromFullCentreToClearEdge() throws {
        let stops = HaloProfile.stops
        let first = try XCTUnwrap(stops.first)
        let last = try XCTUnwrap(stops.last)
        XCTAssertEqual(first.location, 0)
        XCTAssertEqual(first.strength, 1)
        XCTAssertEqual(last.location, 1)
        XCTAssertEqual(last.strength, 0)
        for (inner, outer) in zip(stops, stops.dropFirst()) {
            XCTAssertLessThan(inner.location, outer.location)
            XCTAssertGreaterThanOrEqual(inner.strength, outer.strength)
        }
    }

    func testHaloIsHalfStrengthJustInsideTheDiscEdge() {
        let edge = HaloProfile.discRadius / (HaloProfile.extent / 2)
        XCTAssertLessThan(HaloProfile.strength(atFraction: edge), 0.5)
        XCTAssertGreaterThan(HaloProfile.strength(atFraction: edge * 0.95), 0.5)
    }

    func testHaloBoxHoldsTheBreathAtItsPeak() {
        let reach = HaloProfile.discRadius + 2 * HaloProfile.softness
        XCTAssertLessThan(reach * HaloProfile.peakScale, HaloProfile.extent / 2)
        XCTAssertLessThan(HaloProfile.restOpacity, HaloProfile.hoverOpacity)
    }

    @MainActor
    func testRingAnimatesOnlyWhenItsShareCrossesAGrain() {
        typealias Ring = DiskUsageRing<EmptyView>
        XCTAssertEqual(Ring.animationStep(of: 0.9290), Ring.animationStep(of: 0.9301))
        XCTAssertNotEqual(Ring.animationStep(of: 0.92), Ring.animationStep(of: 0.93))
        XCTAssertEqual(Ring.animationStep(of: 0), 0)
    }
}
