#if DEBUG
import Foundation
import PareCore

/// Fake machine readings for the health card, oldest first, as many as `VitalsHistory` keeps.
extension SnapshotFixtures {
    /// Busy but healthy, with some swap.
    static var vitals: SystemVitalsReading {
        SystemVitalsReading(
            cpuPercent: 31, gpuPercent: 12, memoryUsedBytes: 11_800 << 20, memoryTotalBytes: 16 << 30, memoryPressure: .normal,
            swapUsedBytes: 2_150 << 20, swapTotalBytes: 3 << 30, networkInterface: "en1",
            networkInBytesPerSecond: 1_240_000, networkOutBytesPerSecond: 86_000,
            cpuTemperatureCelsius: 54, fanCount: 1, fanRPM: 1_001, thermal: .nominal
        )
    }

    static var calmReadings: [SystemVitalsReading] {
        readings(endingWith: vitals) { step in
            (cpu: 24 + 14 * wobble(step), megabytes: 11_700 + 160 * wobble(step), swapMegabytes: 2_150)
        }
    }

    /// Memory and swap climbing to the limit.
    static var pressureReadings: [SystemVitalsReading] {
        var last = vitals
        last.memoryUsedBytes = 15_260 << 20
        last.memoryPressure = .warning
        last.swapUsedBytes = 5_320 << 20
        last.swapTotalBytes = 6 << 30
        return readings(endingWith: last) { step in
            let climb = Double(step) / Double(VitalsHistory.capacity)
            return (cpu: 34 + 22 * wobble(step), megabytes: 11_400 + 3_860 * climb + 90 * wobble(step),
                    swapMegabytes: 2_300 + 3_020 * climb)
        }
    }

    /// Swap over its limit while memory pressure is normal.
    static var heavySwapReadings: [SystemVitalsReading] {
        pressureReadings.map { reading in
            var calm = reading
            calm.memoryPressure = .normal
            return calm
        }
    }

    /// Nothing but the memory size readable now; before that a gap with one reading alone in it.
    static var unreadReadings: [SystemVitalsReading] {
        let gap = Set(24..<40).subtracting([32])
        return calmReadings.enumerated().map { step, reading in
            step >= 54 || gap.contains(step) ? SystemVitalsReading(memoryTotalBytes: 16 << 30) : reading
        }
    }

    static func history(of readings: [SystemVitalsReading]) -> VitalsHistory {
        readings.reduce(VitalsHistory()) { $0.appending($1, atNanos: 0) }
    }

    private static func readings(
        endingWith last: SystemVitalsReading,
        before: (Int) -> (cpu: Double, megabytes: Double, swapMegabytes: Double)
    ) -> [SystemVitalsReading] {
        (0..<VitalsHistory.capacity - 1).map { step in
            let values = before(step)
            var reading = last
            reading.cpuPercent = values.cpu
            reading.memoryUsedBytes = UInt64(values.megabytes) << 20
            reading.swapUsedBytes = UInt64(values.swapMegabytes) << 20
            return reading
        } + [last]
    }

    /// Repeatable noise between -1 and 1, so two pictures of a scene are equal.
    private static func wobble(_ step: Int) -> Double {
        sin(Double(step) * 1.7) * cos(Double(step) * 0.6)
    }
}
#endif
