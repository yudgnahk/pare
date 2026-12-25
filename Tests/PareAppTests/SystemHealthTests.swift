import XCTest
import PareCore
@testable import PareApp

final class SystemHealthTests: XCTestCase {

    private let roomy = VolumeUsage(name: "HD", totalBytes: 228 << 30, availableBytes: 60 << 30)
    private let heavySwap = UInt64(HeavySwap.limitBytes)

    private func reading(
        cpu: Double? = 20,
        pressure: MemoryPressure? = .normal,
        swap: UInt64? = 1 << 30,
        thermal: ThermalLevel = .nominal
    ) -> SystemVitalsReading {
        SystemVitalsReading(
            cpuPercent: cpu, memoryTotalBytes: 16 << 30, memoryPressure: pressure, swapUsedBytes: swap, thermal: thermal
        )
    }

    private func tree(_ processes: [(name: String, gigabytes: UInt64, cpu: Double)]) -> ProcessTree {
        ProcessTreeBuilder.build(processes.enumerated().map { offset, process in
            ProcessTreeBuilder.Input(
                record: ProcessRecord(
                    id: ProcessID(pid: Int32(offset + 10), startMicros: 1), parentPID: 1, kernelName: process.name,
                    executablePath: nil, footprintBytes: process.gigabytes << 30, residentBytes: 0, cpuTimeNanos: 0
                ),
                identity: ProcessIdentity(displayName: process.name, executableName: process.name),
                cpuPercent: process.cpu,
                paseoAgent: nil
            )
        })
    }

    private func history(_ cpu: [Double?]) -> VitalsHistory {
        cpu.enumerated().reduce(VitalsHistory()) { history, sample in
            history.appending(SystemVitalsReading(cpuPercent: sample.element), atNanos: UInt64(sample.offset) * 3_000_000_000)
        }
    }

    private func health(
        _ vitals: SystemVitalsReading?,
        volume: VolumeUsage? = nil,
        tree: ProcessTree = .empty,
        history: VitalsHistory = VitalsHistory()
    ) -> SystemHealth {
        SystemHealth.make(vitals: vitals, volume: volume ?? roomy, tree: tree, history: history)
    }

    func testAllNormal() {
        XCTAssertEqual(health(reading()), SystemHealth(title: "All normal", detail: "Nothing needs quitting.", severity: .normal))
    }

    func testMostSevereWins() {
        let busy = history([95, 95, 95])
        let critical = health(reading(pressure: .critical, swap: 8 << 30, thermal: .serious), history: busy)
        XCTAssertEqual(critical.title, "Memory is critically low")
        XCTAssertEqual(critical.severity, .critical)

        let warned = health(reading(pressure: .warning, swap: 8 << 30, thermal: .serious), history: busy)
        XCTAssertEqual(warned.title, "Memory is under pressure")
        XCTAssertEqual(warned.severity, .warning)

        XCTAssertEqual(health(reading(swap: 8 << 30, thermal: .serious), history: busy).title, "Your Mac is running hot")
        XCTAssertEqual(health(reading(pressure: .warning, thermal: .critical)).title, "Your Mac is running hot")

        let swapping = health(reading(swap: 8 << 30), history: busy)
        XCTAssertEqual(swapping.title, "Heavy swap: \(ProcessFormat.memory(8 << 30))")
        XCTAssertEqual(swapping.severity, .notice)
    }

    func testSwapUsesTheLimitSmartScanUses() {
        XCTAssertEqual(health(reading(swap: heavySwap - 1)).severity, .normal)
        XCTAssertEqual(health(reading(swap: heavySwap)).severity, .notice)
        XCTAssertNil(SystemHealth.swapTag(heavySwap - 1))
        XCTAssertNil(SystemHealth.swapTag(nil))
        XCTAssertEqual(SystemHealth.swapTag(heavySwap), SystemHealth.Tag(text: "Heavy", severity: .notice))
    }

    func testLowDiskOnlyAddsToASwapVerdict() {
        let low = VolumeUsage(name: "HD", totalBytes: 228 << 30, availableBytes: LowDisk.limitBytes - 1)
        let enough = VolumeUsage(name: "HD", totalBytes: 228 << 30, availableBytes: LowDisk.limitBytes)

        XCTAssertEqual(health(reading(), volume: low).title, "All normal")
        XCTAssertEqual(health(reading(swap: heavySwap), volume: low).detail, "No single app stands out, and the disk is nearly full.")
        XCTAssertEqual(health(reading(swap: heavySwap), volume: enough).detail, "No single app stands out.")
    }

    func testCPUIsBusyOnlyAfterThreeSamplesInARow() {
        for calm in [[95.0, 95], [95, 95, 89], [95, nil, 95], [89, 95, 95]] as [[Double?]] {
            XCTAssertEqual(health(reading(cpu: 95), history: history(calm)).title, "All normal", "\(calm)")
        }
        let busy = health(reading(cpu: 95), history: history([10, 90, 95, 99]))
        XCTAssertEqual(busy.title, "CPU is busy")
        XCTAssertEqual(busy.severity, .notice)
        XCTAssertEqual(busy.detail, "No single app stands out.")
        XCTAssertNil(busy.detailHelp)
    }

    func testAnUnreadValueNeverReadsAllNormal() {
        let unknown: [(SystemVitalsReading?, String)] = [
            (nil, "Memory pressure unavailable."),
            (reading(pressure: nil, swap: nil), "Memory pressure unavailable."),
            (reading(swap: nil), "Swap unavailable.")
        ]
        for (vitals, detail) in unknown {
            XCTAssertEqual(health(vitals), SystemHealth(title: "Health partly unknown", detail: detail, severity: .unknown))
        }
        XCTAssertEqual(health(reading(pressure: nil, swap: heavySwap)).severity, .notice, "a known problem still shows")
    }

    func testMemoryHolders() {
        let two = tree([("Paseo Daemon", 6, 0), ("Xcode", 2, 0), ("Figma", 1, 0)])
        XCTAssertEqual(health(reading(pressure: .warning), tree: two).detail,
                       "Paseo Daemon and Xcode hold \(ProcessFormat.memory(8 << 30)).")
        let one = tree([("Paseo Daemon", 6, 0), ("Xcode", 1, 0)])
        XCTAssertEqual(health(reading(swap: heavySwap), tree: one).detail,
                       "Paseo Daemon holds \(ProcessFormat.memory(6 << 30)).")
        let none = tree([("Xcode", 1, 0)])
        XCTAssertEqual(health(reading(pressure: .critical), tree: none).detail, "No single app stands out.")
        XCTAssertEqual(health(reading(pressure: .critical)).detail, "No single app stands out.")
    }

    func testCPUHolder() {
        let busy = tree([("Paseo Daemon", 1, 179), ("Xcode", 1, 60)])
        let hot = health(reading(thermal: .serious), tree: busy)

        XCTAssertEqual(hot.detail, "Paseo Daemon uses 179% CPU.")
        XCTAssertEqual(hot.detailHelp, "100% is one core.")
        XCTAssertEqual(health(reading(), tree: busy, history: history([95, 95, 95])).detail, "Paseo Daemon uses 179% CPU.")
    }

    /// Two branches of one name are said once, not "node and node".
    func testTwoHoldersOfOneNameAreNamedOnce() {
        let twins = tree([("node", 4, 0), ("node", 3, 0), ("Xcode", 1, 0)])
        XCTAssertEqual(health(reading(pressure: .warning), tree: twins).detail,
                       "Two node processes hold \(ProcessFormat.memory(7 << 30)).")
    }

    func testANearlyFullDiskIsAddedAfterTheHolders() {
        let low = VolumeUsage(name: "HD", totalBytes: 228 << 30, availableBytes: LowDisk.limitBytes - 1)
        XCTAssertEqual(health(reading(swap: heavySwap), volume: low, tree: tree([("Paseo Daemon", 6, 0)])).detail,
                       "Paseo Daemon holds \(ProcessFormat.memory(6 << 30)), and the disk is nearly full.")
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

    func testTagsOnlyForElevatedLevels() {
        XCTAssertNil(SystemHealth.memoryTag(nil))
        XCTAssertNil(SystemHealth.memoryTag(.normal))
        XCTAssertEqual(SystemHealth.memoryTag(.warning)?.text, "Pressure")
        XCTAssertEqual(SystemHealth.memoryTag(.critical)?.text, "Critical")
        XCTAssertNil(SystemVitalsPanel.thermalBadge(.fair))
        XCTAssertEqual(SystemVitalsPanel.thermalBadge(.serious)?.text, "Hot")
        XCTAssertEqual(SystemVitalsPanel.thermalBadge(.critical)?.text, "Very hot")
    }
}
