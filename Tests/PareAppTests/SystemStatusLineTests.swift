import XCTest
import PareCore
@testable import PareApp

final class SystemStatusLineTests: XCTestCase {

    private let roomy = VolumeUsage(name: "HD", totalBytes: 228 << 30, availableBytes: 60 << 30)

    func testAllNormal() {
        let line = SystemStatusLine.make(SystemVitalsReading(cpuPercent: 20, memoryPressure: .normal, swapUsedBytes: 1 << 30), volume: roomy)
        XCTAssertEqual(line, SystemStatusLine(text: "All normal.", severity: .normal))
    }

    func testMostSevereWins() {
        let vitals = SystemVitalsReading(cpuPercent: 95, memoryPressure: .critical, swapUsedBytes: 8 << 30, thermal: .serious)
        XCTAssertEqual(SystemStatusLine.make(vitals, volume: roomy).text, "Memory is critically low.")

        let hot = SystemVitalsReading(cpuPercent: 95, swapUsedBytes: 8 << 30, thermal: .serious)
        XCTAssertEqual(SystemStatusLine.make(hot, volume: roomy).text, "Your Mac is running hot.")

        let swapping = SystemVitalsReading(cpuPercent: 95, swapUsedBytes: 8 << 30)
        XCTAssertEqual(SystemStatusLine.make(swapping, volume: roomy).text, "Heavy swap: \(ProcessFormat.memory(8 << 30)).")
    }

    func testSwapUsesTheLimitSmartScanUses() {
        let limit = UInt64(HeavySwap.limitBytes)
        XCTAssertEqual(SystemStatusLine.make(SystemVitalsReading(swapUsedBytes: limit - 1), volume: roomy).severity, .normal)
        XCTAssertEqual(SystemStatusLine.make(SystemVitalsReading(swapUsedBytes: limit), volume: roomy).severity, .notice)
    }

    func testLowDiskByBytesOrShare() {
        let tight = VolumeUsage(name: "HD", totalBytes: 228 << 30, availableBytes: 4 << 30)
        XCTAssertEqual(SystemStatusLine.make(nil, volume: tight), SystemStatusLine(text: "Disk space is low.", severity: .warning))

        let bigDisk = VolumeUsage(name: "HD", totalBytes: 4_000 << 30, availableBytes: 350 << 30)
        XCTAssertEqual(SystemStatusLine.make(nil, volume: bigDisk).text, "Disk space is low.")
        XCTAssertEqual(SystemStatusLine.make(nil, volume: nil).text, "All normal.")
    }

    func testCardFormatting() {
        XCTAssertEqual(SystemVitalsPanel.percent(nil), "—")
        XCTAssertEqual(SystemVitalsPanel.percent(31.4), "31%")
        XCTAssertEqual(SystemVitalsPanel.bytes(0), "0 KB")
        XCTAssertEqual(SystemVitalsPanel.rate(0, arrow: "↓"), "↓ 0 KB/s")
        XCTAssertEqual(SystemVitalsPanel.rate(5_000_000, arrow: "↓"), "↓ 5 MB/s", "network counts in thousands")
        XCTAssertEqual(SystemVitalsPanel.bytes(16 << 30), "16 GB")
        XCTAssertEqual(SystemVitalsPanel.rate(nil, arrow: "↓"), "—")
        XCTAssertNotEqual(SystemVitalsPanel.rate(1e30, arrow: "↓"), "—", "huge finite rates clamp instead of trapping")
        XCTAssertEqual(SystemVitalsPanel.temperature(SystemVitalsReading(cpuTemperatureCelsius: 54.4)), "54 °C")
        XCTAssertEqual(SystemVitalsPanel.temperature(SystemVitalsReading(thermal: .serious)), "Hot")
        XCTAssertNil(SystemVitalsPanel.fan(SystemVitalsReading(fanCount: 0)), "fanless Macs show no fan")
        XCTAssertNil(SystemVitalsPanel.fan(SystemVitalsReading()))
        XCTAssertEqual(SystemVitalsPanel.fan(SystemVitalsReading(fanCount: 1, fanRPM: 0)), "Fan off")
        XCTAssertNotNil(SystemVitalsPanel.fan(SystemVitalsReading(fanCount: 1, fanRPM: 1_001))?.contains("rpm"))
    }

    func testBadgesOnlyForElevatedLevels() {
        XCTAssertNil(SystemVitalsPanel.pressureBadge(nil))
        XCTAssertNil(SystemVitalsPanel.pressureBadge(.normal))
        XCTAssertEqual(SystemVitalsPanel.pressureBadge(.warning)?.text, "Pressure")
        XCTAssertEqual(SystemVitalsPanel.pressureBadge(.critical)?.text, "Critical")
        XCTAssertNil(SystemVitalsPanel.thermalBadge(.fair))
        XCTAssertEqual(SystemVitalsPanel.thermalBadge(.serious)?.text, "Hot")
        XCTAssertEqual(SystemVitalsPanel.thermalBadge(.critical)?.text, "Very hot")
    }
}
