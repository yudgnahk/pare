import XCTest
import PareCore
@testable import PareApp

/// The health card's numbers, tags and spoken text.
final class HealthMeterTests: XCTestCase {
    private let gigabyte: UInt64 = 1 << 30
    private let calm = SystemHealth(title: "All normal", detail: "Nothing needs quitting.", severity: .normal)

    private func history(_ readings: [SystemVitalsReading]) -> VitalsHistory {
        readings.enumerated().reduce(VitalsHistory()) { history, sample in
            history.appending(sample.element, atNanos: UInt64(sample.offset) * 3_000_000_000)
        }
    }

    private func full(pressure: MemoryPressure = .normal, swapGigabytes: UInt64 = 1) -> SystemVitalsReading {
        SystemVitalsReading(
            cpuPercent: 31.4, gpuPercent: 12, memoryUsedBytes: 9 * gigabyte, memoryTotalBytes: 16 * gigabyte,
            memoryPressure: pressure, swapUsedBytes: swapGigabytes * gigabyte,
            networkInBytesPerSecond: 5_000_000, networkOutBytesPerSecond: 0
        )
    }

    func testFormatting() {
        XCTAssertEqual(HealthFormat.percent(nil), "—")
        XCTAssertEqual(HealthFormat.percent(31.4), "31%")
        XCTAssertEqual(HealthFormat.bytes(nil), "—")
        XCTAssertEqual(HealthFormat.bytes(0), "0 KB")
        XCTAssertEqual(HealthFormat.bytes(16 * gigabyte), "16 GB")
        XCTAssertEqual(HealthFormat.rate(0), "0 KB/s")
        XCTAssertEqual(HealthFormat.rate(5_000_000), "5 MB/s", "network counts in thousands")
        XCTAssertEqual(HealthFormat.rate(nil), "—")
        XCTAssertNotEqual(HealthFormat.rate(1e30), "—", "huge finite rates clamp instead of trapping")
    }

    func testQuietLine() {
        XCTAssertEqual(HealthFormat.quietLine(full()), "GPU 12% · Network ↓ 5 MB/s ↑ 0 KB/s")
        XCTAssertEqual(HealthFormat.quietLine(SystemVitalsReading(gpuPercent: 12)), "GPU 12% · Network —")
        XCTAssertEqual(HealthFormat.quietLine(nil), "GPU — · Network —")
    }

    func testMetersShowNumbersAndTags() {
        let vitals = full(pressure: .warning, swapGigabytes: 5)
        let meters = HealthMeterModel.all(vitals: vitals, history: history([vitals]))

        XCTAssertEqual(meters.map(\.title), ["Memory", "CPU", "Swap"])
        XCTAssertEqual(meters.map(\.value), ["9 GB", "31%", "5 GB"])
        XCTAssertEqual(meters.map(\.detail), ["of 16 GB", "all cores", nil])
        XCTAssertEqual(meters.map { $0.tag?.text }, ["Pressure", nil, "Heavy"])
        XCTAssertEqual(meters.map { $0.limit?.label }, [nil, nil, "heavy from 4 GB"])
    }

    /// The numbers themselves, since a wrong conversion still draws a line.
    func testPointsAndScales() {
        let meters = HealthMeterModel.all(vitals: full(), history: history([SystemVitalsReading(), full()]))

        XCTAssertEqual(meters[0].points, [nil, Double(9 * gigabyte)])
        XCTAssertEqual(meters[0].upperBound, Double(16 * gigabyte))
        XCTAssertEqual(meters[1].points, [nil, 31.4])
        XCTAssertEqual(meters[1].upperBound, 100)
        XCTAssertEqual(meters[2].points, [nil, Double(gigabyte)])
        XCTAssertEqual(meters[2].upperBound, 2 * Double(HeavySwap.limitBytes))
        XCTAssertEqual(meters[2].limit?.value, Double(HeavySwap.limitBytes))
    }

    func testSwapScaleGrowsWithTheHighestReading() {
        let meters = HealthMeterModel.all(vitals: full(), history: history([full(swapGigabytes: 12), full()]))
        XCTAssertEqual(meters[2].upperBound, Double(12 * gigabyte))
    }

    func testUnreadValuesShowADash() {
        for vitals in [nil, SystemVitalsReading()] {
            let meters = HealthMeterModel.all(vitals: vitals, history: VitalsHistory())
            XCTAssertEqual(meters.map(\.value), ["—", "—", "—"])
            XCTAssertEqual(meters.map(\.spokenValue), ["unavailable", "unavailable", "unavailable"])
            XCTAssertTrue(meters.allSatisfy { $0.tag == nil && $0.points.isEmpty })
        }
    }

    func testSpokenCardIsOneSentencePerReading() {
        let vitals = full(pressure: .warning, swapGigabytes: 5)
        let health = SystemHealth(title: "Memory is under pressure", detail: "No single app stands out.", severity: .warning)
        XCTAssertEqual(
            HealthFormat.spokenCard(health, meters: HealthMeterModel.all(vitals: vitals, history: VitalsHistory()), vitals: vitals),
            "Mac health: Memory is under pressure. No single app stands out. Memory 9 GB of 16 GB, pressure. "
                + "CPU 31 percent. Swap 5 GB, heavy. GPU 12 percent. Network down 5 MB/s, up 0 KB/s."
        )
    }

    func testSpokenCardSaysWhatIsUnavailable() {
        XCTAssertEqual(
            HealthFormat.spokenCard(calm, meters: HealthMeterModel.all(vitals: nil, history: VitalsHistory()), vitals: nil),
            "Mac health: All normal. Nothing needs quitting. Memory unavailable. CPU unavailable. Swap unavailable. "
                + "GPU unavailable. Network unavailable."
        )
    }

    /// The label covers the older part of the line, so it sits on the other side of the limit.
    func testLimitLabelAvoidsTheOlderReadings() {
        let limit = HealthMeterModel.Limit(value: 4, label: "heavy from 4 GB")
        XCTAssertFalse(limit.labelGoesBelow([]))
        XCTAssertFalse(limit.labelGoesBelow([5]), "one reading sits at the right edge, clear of the label")
        XCTAssertTrue(limit.labelGoesBelow(Array(repeating: 5, count: 60)))
        XCTAssertFalse(limit.labelGoesBelow(Array(repeating: 1, count: 40) + Array(repeating: 5, count: 20)), "climbing")
        XCTAssertFalse(limit.labelGoesBelow(Array(repeating: nil, count: 60)))
    }
}
