import XCTest
@testable import PareCore

final class VitalsHistoryTests: XCTestCase {
    private let second: UInt64 = 1_000_000_000

    private func reading(_ cpu: Double) -> SystemVitalsReading {
        SystemVitalsReading(cpuPercent: cpu, memoryUsedBytes: 8 << 30, swapUsedBytes: 1 << 30)
    }

    func testKeepsTheNewestSixtyPoints() {
        var history = VitalsHistory()
        for index in 0..<75 {
            history = history.appending(reading(Double(index)), atNanos: UInt64(index) * 3 * second)
        }

        XCTAssertEqual(history.points.count, 60)
        XCTAssertEqual(history.points.first?.cpuPercent, 15)
        XCTAssertEqual(history.points.last?.cpuPercent, 74)
        XCTAssertEqual(history.points.last?.memoryUsedBytes, 8 << 30)
        XCTAssertEqual(history.points.last?.swapUsedBytes, 1 << 30)
    }

    func testAGapOverTheBaselineAgeClears() {
        let limit = SystemVitalsMonitor.maxBaselineAgeNanos
        let first = VitalsHistory().appending(reading(1), atNanos: second)

        XCTAssertEqual(first.appending(reading(2), atNanos: second + limit).points.count, 2)
        XCTAssertEqual(first.appending(reading(2), atNanos: second + limit + 1).points.map(\.cpuPercent), [2])
    }

    func testMissingReadingsStayNil() {
        let history = VitalsHistory().appending(SystemVitalsReading(), atNanos: second)

        XCTAssertEqual(history.points.count, 1)
        XCTAssertNil(history.points[0].memoryUsedBytes)
        XCTAssertNil(history.points[0].cpuPercent)
        XCTAssertNil(history.points[0].swapUsedBytes)
    }

    func testAppendingReturnsANewValue() {
        let empty = VitalsHistory()
        let one = empty.appending(reading(1), atNanos: second)
        _ = one.appending(reading(2), atNanos: 2 * second)

        XCTAssertTrue(empty.points.isEmpty)
        XCTAssertEqual(one.points.count, 1)
    }
}
