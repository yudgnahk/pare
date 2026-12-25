import Foundation
import PareCore
@testable import PareApp

/// One process of a fake forest; pids double as ids.
struct ScreenProcess {
    let pid: Int32
    var parent: Int32 = 1
    let name: String
    var mb: UInt64 = 100
    var cpu: Double? = nil
    var agent: PaseoAgentInfo? = nil
    var start: UInt64 = 1
    var quiet: Double? = nil
    /// For a process outside any `.app`.
    var binary: String? = nil

    var id: ProcessID { ProcessID(pid: pid, startMicros: start) }
    var path: String { binary ?? "/Applications/\(name).app/Contents/MacOS/\(name)" }

    var record: ProcessRecord {
        ProcessRecord(
            id: id, parentPID: parent, kernelName: name, executablePath: path,
            footprintBytes: mb << 20, residentBytes: mb << 20, cpuTimeNanos: 0
        )
    }

    static func tree(_ processes: [ScreenProcess]) -> ProcessTree {
        ProcessTreeBuilder.build(processes.map {
            ProcessTreeBuilder.Input(
                record: $0.record,
                identity: ProcessIdentity(displayName: $0.name, executableName: $0.name),
                cpuPercent: $0.cpu,
                quietSeconds: $0.quiet,
                paseoAgent: $0.agent
            )
        })
    }
}

/// The process list a test sets, or a failure to read it.
final class ScreenProvider: ProcessSnapshotProviding, @unchecked Sendable {
    struct Unreadable: Error {}

    private let lock = NSLock()
    private var stored: [ScreenProcess]?
    private var readCount = 0

    init(_ processes: [ScreenProcess] = []) {
        stored = processes
    }

    /// Nil makes the next reads fail.
    func set(_ processes: [ScreenProcess]?) {
        lock.lock(); defer { lock.unlock() }
        stored = processes
    }

    var reads: Int {
        lock.lock(); defer { lock.unlock() }
        return readCount
    }

    func listProcesses() throws -> [ProcessRecord] {
        lock.lock(); defer { lock.unlock() }
        readCount += 1
        guard let stored else { throw Unreadable() }
        return stored.map(\.record)
    }

    func arguments(of pid: Int32) -> [String]? { nil }
}

/// Swap grows by 1 MB per sample, so a test can tell which reading is on screen.
final class ScreenSampler: SystemSampling, @unchecked Sendable {
    private let lock = NSLock()
    private var count: UInt64 = 0
    private var pressureLevel: Int32
    private var thermal: ThermalLevel
    private let isCPUBusy: Bool

    /// Level 1 is normal, 2 a warning, 4 critical; a busy CPU reads 100 % from the second sample.
    init(pressureLevel: Int32 = 1, thermal: ThermalLevel = .nominal, isCPUBusy: Bool = false) {
        self.pressureLevel = pressureLevel
        self.thermal = thermal
        self.isCPUBusy = isCPUBusy
    }

    func setPressure(_ level: Int32) {
        lock.lock(); defer { lock.unlock() }
        pressureLevel = level
    }

    func sample() -> SystemSample {
        lock.lock(); defer { lock.unlock() }
        count += 1
        let ticks = CPUTicks(user: UInt32(count) * 100, system: 0, idle: 0, nice: 0)
        return SystemSample(
            monotonicNanos: count * 3_000_000_000, cpu: isCPUBusy ? ticks : nil, pressureLevel: pressureLevel,
            swapUsedBytes: count << 20, thermal: thermal
        )
    }
}

/// A clock moved by hand and a sleep that lasts until it is cancelled.
final class ScreenClock: @unchecked Sendable {
    private let lock = NSLock()
    private var now: UInt64 = 1_000_000_000
    private var asked: [UInt64] = []

    var nanos: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return now
    }

    /// Every pause the view model asked for, in order.
    var pauses: [UInt64] {
        lock.lock(); defer { lock.unlock() }
        return asked
    }

    func advance(_ nanos: UInt64) {
        lock.lock(); defer { lock.unlock() }
        now += nanos
    }

    func sleep(_ nanos: UInt64) async {
        note(nanos)
        try? await Task.sleep(nanoseconds: 600_000_000_000)
    }

    private func note(_ nanos: UInt64) {
        lock.lock(); defer { lock.unlock() }
        asked.append(nanos)
    }
}

extension ProcessMonitorViewModel {
    /// Reads only what the fixtures say: no real process, bundle, Paseo folder or app state.
    static func fixture(
        _ provider: ScreenProvider = ScreenProvider(), vitals: SystemVitalsMonitor? = nil,
        isActive: Bool = true, clock: ScreenClock = ScreenClock(), onContext: @escaping @Sendable () -> Void = {}
    ) -> ProcessMonitorViewModel {
        ProcessMonitorViewModel(
            monitor: ProcessMonitor(provider: provider, paseo: nil),
            vitals: vitals,
            paseo: PaseoLauncher(appURL: { nil }, serverID: { nil }, openInApp: { _, _ in }),
            makeQuitContext: {
                onContext()
                return ProcessQuitContext(pareProcessID: 999, paseoSupervisorPID: nil, bundleIdentifier: { _ in nil })
            },
            appIsActive: { isActive },
            uptimeNanos: { clock.nanos },
            sleep: { await clock.sleep($0) }
        )
    }
}
