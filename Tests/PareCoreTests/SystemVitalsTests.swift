import XCTest
@testable import PareCore

final class SystemVitalsTests: XCTestCase {

    func testCPUPercentFromTickDeltas() {
        let before = CPUTicks(user: 100, system: 50, idle: 800, nice: 50)
        let after = CPUTicks(user: 200, system: 100, idle: 1_000, nice: 100)
        XCTAssertEqual(SystemVitals.cpuPercent(previous: before, current: after) ?? -1, 50, accuracy: 0.0001)
    }

    func testCPUPercentSurvivesCounterWrap() {
        let before = CPUTicks(user: UInt32.max - 9, system: 0, idle: UInt32.max - 9, nice: 0)
        let after = CPUTicks(user: 10, system: 0, idle: 10, nice: 0)
        XCTAssertEqual(SystemVitals.cpuPercent(previous: before, current: after) ?? -1, 50, accuracy: 0.0001)
    }

    func testCPUPercentNilWithoutElapsedTicks() {
        let ticks = CPUTicks(user: 1, system: 1, idle: 1, nice: 1)
        XCTAssertNil(SystemVitals.cpuPercent(previous: ticks, current: ticks))
    }

    func testMemoryUsedIsAppPlusWiredPlusCompressed() {
        let counters = MemoryCounters(internalPages: 1_000, purgeablePages: 200, wiredPages: 300, compressorPages: 100, pageSize: 16_384)
        XCTAssertEqual(SystemVitals.memoryUsedBytes(counters), 1_200 * 16_384)

        let odd = MemoryCounters(internalPages: 10, purgeablePages: 50, wiredPages: 1, compressorPages: 0, pageSize: 4_096)
        XCTAssertEqual(SystemVitals.memoryUsedBytes(odd), 4_096, "purgeable above internal clamps app memory to zero")
    }

    func testPressureLevels() {
        XCTAssertEqual(MemoryPressure(level: 1), .normal)
        XCTAssertEqual(MemoryPressure(level: 2), .warning)
        XCTAssertEqual(MemoryPressure(level: 4), .critical)
        XCTAssertNil(MemoryPressure(level: 0))
        XCTAssertNil(MemoryPressure(level: 3))
    }

    func testNetworkRatesAndDiscardedBaselines() {
        let before = NetworkCounters(interface: "en1", inBytes: 1_000, outBytes: 500)
        let after = NetworkCounters(interface: "en1", inBytes: 6_000, outBytes: 1_500)
        let rates = SystemVitals.networkRates(previous: before, current: after, elapsedNanos: 2_500_000_000)
        XCTAssertEqual(rates?.in ?? -1, 2_000, accuracy: 0.001)
        XCTAssertEqual(rates?.out ?? -1, 400, accuracy: 0.001)

        XCTAssertNil(SystemVitals.networkRates(previous: before, current: NetworkCounters(interface: "en0", inBytes: 9_000, outBytes: 900), elapsedNanos: 1))
        XCTAssertNil(SystemVitals.networkRates(previous: after, current: before, elapsedNanos: 1), "a counter reset is not a negative rate")
        XCTAssertNil(SystemVitals.networkRates(previous: before, current: after, elapsedNanos: 0))
    }

    func testReadingNeedsTwoSamplesForRates() {
        let first = SystemSample(monotonicNanos: 1_000, cpu: CPUTicks(user: 0, system: 0, idle: 0, nice: 0),
                                 memory: MemoryCounters(internalPages: 10, purgeablePages: 0, wiredPages: 0, compressorPages: 0, pageSize: 1),
                                 memoryTotalBytes: 100, pressureLevel: 2, swapUsedBytes: 5, swapTotalBytes: 10, gpuPercent: 140,
                                 network: NetworkCounters(interface: "en1", inBytes: 0, outBytes: 0), fanCount: 0, thermal: .fair)
        var second = first
        second.monotonicNanos = 1_000_001_000
        second.cpu = CPUTicks(user: 25, system: 0, idle: 75, nice: 0)
        second.network = NetworkCounters(interface: "en1", inBytes: 1_000, outBytes: 0)

        let alone = SystemVitals.reading(previous: nil, current: first)
        XCTAssertNil(alone.cpuPercent)
        XCTAssertNil(alone.networkInBytesPerSecond)
        XCTAssertEqual(alone.memoryUsedBytes, 10)
        XCTAssertEqual(alone.memoryPressure, .warning)
        XCTAssertEqual(alone.gpuPercent, 100, "out-of-range GPU readings are clamped")
        XCTAssertEqual(alone.fanCount, 0)
        XCTAssertEqual(alone.thermal, .fair)

        let paired = SystemVitals.reading(previous: first, current: second)
        XCTAssertEqual(paired.cpuPercent ?? -1, 25, accuracy: 0.0001)
        XCTAssertEqual(paired.networkInBytesPerSecond ?? -1, 1_000, accuracy: 0.001)
    }

    func testMonitorDropsAStaleBaseline() async {
        let sampler = SteppingSampler(step: SystemVitalsMonitor.maxBaselineAgeNanos + 1)
        let monitor = SystemVitalsMonitor(sampler: sampler)

        _ = await monitor.refresh()
        let second = await monitor.refresh()

        XCTAssertNil(second.cpuPercent)
    }

    func testMonitorFailureReadsAsDashes() async {
        let monitor = SystemVitalsMonitor(sampler: SteppingSampler(step: 1_000_000_000, empty: true))
        _ = await monitor.refresh()
        let reading = await monitor.refresh()

        XCTAssertNil(reading.cpuPercent)
        XCTAssertNil(reading.memoryUsedBytes)
        XCTAssertNil(reading.swapUsedBytes)
        XCTAssertNil(reading.cpuTemperatureCelsius)
    }

    // MARK: - SMC decoding

    func testFourCC() {
        XCTAssertEqual(SMCReader.fourCC("FNum"), 0x464E_756D)
        XCTAssertNil(SMCReader.fourCC("TOO LONG"))
    }

    func testDecodesByReportedType() throws {
        let flt = try XCTUnwrap(SMCReader.fourCC("flt "))
        let bits = Float(54.5).bitPattern
        let little = [UInt8(bits & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 24)]
        XCTAssertEqual(SMCReader.decode(little, type: flt) ?? -1, 54.5, accuracy: 0.001)
        XCTAssertEqual(SMCReader.decode([0, 0, 0, 0], type: flt), 0, "a stopped fan reads zero")
        XCTAssertEqual(SMCReader.decode([2], type: try XCTUnwrap(SMCReader.fourCC("ui8 "))), 2)
        XCTAssertEqual(SMCReader.decode([0x0F, 0xA0], type: try XCTUnwrap(SMCReader.fourCC("fpe2"))), 1_000)
        XCTAssertEqual(SMCReader.decode([0x36, 0x80], type: try XCTUnwrap(SMCReader.fourCC("sp78"))) ?? -1, 54.5, accuracy: 0.001)
        XCTAssertNil(SMCReader.decode([1, 2, 3], type: flt))
        XCTAssertNil(SMCReader.decode([1, 2], type: try XCTUnwrap(SMCReader.fourCC("ch8*"))))
    }

    func testCPUKeysPerChip() {
        XCTAssertTrue(SMCReader.cpuTemperatureKeys(brand: "Apple M4").contains("Tp01"))
        XCTAssertEqual(SMCReader.cpuTemperatureKeys(brand: "Apple M4 Pro"), SMCReader.cpuTemperatureKeys(brand: "Apple M4"))
        XCTAssertTrue(SMCReader.cpuTemperatureKeys(brand: "Apple M1 Max").contains("Tp09"))
        XCTAssertTrue(SMCReader.cpuTemperatureKeys(brand: "Apple M9").isEmpty, "an unknown chip falls back to thermal state")
        XCTAssertEqual(SMCReader.cpuTemperatureKeys(brand: "Intel(R) Core(TM) i7"), SMCReader.intelCPUKeys)
        XCTAssertTrue(SMCReader.cpuTemperatureKeys(brand: nil).isEmpty)
    }
}

/// Sampler with a fixed clock step; `empty` mimics every source failing.
private final class SteppingSampler: SystemSampling, @unchecked Sendable {
    private let lock = NSLock()
    private let step: UInt64
    private let empty: Bool
    private var now: UInt64 = 0
    private var ticks: UInt32 = 0

    init(step: UInt64, empty: Bool = false) {
        self.step = step
        self.empty = empty
    }

    func sample() -> SystemSample {
        lock.lock(); defer { lock.unlock() }
        now += step
        ticks += 100
        guard !empty else { return SystemSample(monotonicNanos: now) }
        return SystemSample(monotonicNanos: now, cpu: CPUTicks(user: ticks, system: 0, idle: ticks, nice: 0))
    }

    func close() {}
}
