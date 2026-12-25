import CoreGraphics
import PareCore
import XCTest
@testable import PareApp

/// Where readings land in a sparkline, and what a missing one leaves.
@MainActor
final class SparklineTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 40, height: 100)

    private func runs(_ points: [Double?], upperBound: Double = 10, capacity: Int = 5) -> [[CGPoint]] {
        SparklineGeometry.runs(points, upperBound: upperBound, capacity: capacity, in: frame)
    }

    func testScalesFromZeroAtTheBottomToTheUpperBoundAtTheTop() {
        XCTAssertEqual(runs([0, 5, 10, 2.5, 0]), [[
            CGPoint(x: 0, y: 100), CGPoint(x: 10, y: 50), CGPoint(x: 20, y: 0), CGPoint(x: 30, y: 75), CGPoint(x: 40, y: 100)
        ]])
    }

    func testValuesOutsideTheScaleStayInTheFrame() {
        XCTAssertEqual(runs([-5, 25]).flatMap { $0 }.map(\.y), [100, 0])
    }

    func testAFewReadingsStartAtTheRightWithTheSameSpacing() {
        XCTAssertEqual(runs([5, 5]).flatMap { $0 }.map(\.x), [30, 40])
    }

    func testOnlyTheNewestReadingsThatFitAreDrawn() {
        XCTAssertEqual(runs([10, 10, 0, 0, 0, 0, 0]).flatMap { $0 }.map(\.y), [100, 100, 100, 100, 100])
    }

    func testAMissingReadingBreaksTheLine() {
        XCTAssertEqual(runs([5, nil, 5, 5, nil]).map { $0.map(\.x) }, [[0], [20, 30]])
        XCTAssertEqual(runs([nil, .nan, .infinity]), [])
    }

    func testNothingIsDrawnWithoutReadingsOrAScale() {
        XCTAssertEqual(runs([]), [])
        XCTAssertEqual(runs([5], upperBound: 0), [])
        XCTAssertEqual(SparklineGeometry.runs([5], upperBound: 10, capacity: 5, in: .zero), [])
        XCTAssertTrue(SparklineShape(points: [5], upperBound: 0).path(in: frame).isEmpty)
    }

    func testOneReadingIsADotAtTheRightEdge() {
        XCTAssertEqual(runs([5]), [[CGPoint(x: 40, y: 50)]])
        let bounds = SparklineShape(points: [5], upperBound: 10).path(in: frame).boundingRect
        XCTAssertLessThan(bounds.width, 5)
        XCTAssertEqual(bounds.midX, frame.maxX - SparklineShape.inset, accuracy: 0.01)
    }

    /// The end dot means "now", so it is missing when the newest reading is.
    func testTheEndDotNeedsTheNewestReading() {
        let known = SparklineShape(points: [5, 5, 5], upperBound: 10).path(in: frame).boundingRect
        let unread = SparklineShape(points: [5, 5, nil], upperBound: 10).path(in: frame).boundingRect
        XCTAssertGreaterThan(known.height, 1)
        XCTAssertEqual(unread.height, 0, accuracy: 0.01)
    }

    func testSnapshotReadingsFillTheHistoryAndLeaveTheGap() {
        XCTAssertEqual(SnapshotFixtures.history(of: SnapshotFixtures.calmReadings).points.count, VitalsHistory.capacity)
        XCTAssertEqual(SnapshotFixtures.calmReadings.last, SnapshotFixtures.vitals)
        let cpu = SnapshotFixtures.history(of: SnapshotFixtures.unreadReadings).points.map(\.cpuPercent)
        let drawn = SparklineGeometry.runs(cpu, upperBound: 100, in: frame)
        XCTAssertEqual(drawn.map(\.count), [24, 1, 14])
    }
}
