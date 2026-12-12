import Foundation

public enum MemoryPressure: Sendable, Equatable {
    case normal, warning, critical

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    public init?(level: Int32) {
        switch level {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: return nil
        }
    }
}

public enum ThermalLevel: Sendable, Equatable, Comparable {
    case nominal, fair, serious, critical

    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .serious
        }
    }
}

/// Cumulative CPU ticks of all cores, from `HOST_CPU_LOAD_INFO`.
public struct CPUTicks: Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

/// Page counts from `HOST_VM_INFO64`.
public struct MemoryCounters: Sendable, Equatable {
    public var internalPages: UInt64
    public var purgeablePages: UInt64
    public var wiredPages: UInt64
    public var compressorPages: UInt64
    public var pageSize: UInt64

    public init(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressorPages: UInt64, pageSize: UInt64) {
        self.internalPages = internalPages
        self.purgeablePages = purgeablePages
        self.wiredPages = wiredPages
        self.compressorPages = compressorPages
        self.pageSize = pageSize
    }
}

public struct NetworkCounters: Sendable, Equatable {
    public var interface: String
    public var inBytes: UInt64
    public var outBytes: UInt64

    public init(interface: String, inBytes: UInt64, outBytes: UInt64) {
        self.interface = interface
        self.inBytes = inBytes
        self.outBytes = outBytes
    }
}

/// One raw reading of the machine; every field is optional because each source can fail on its own.
public struct SystemSample: Sendable, Equatable {
    public var monotonicNanos: UInt64
    public var cpu: CPUTicks?
    public var memory: MemoryCounters?
    public var memoryTotalBytes: UInt64?
    public var pressureLevel: Int32?
    public var swapUsedBytes: UInt64?
    public var swapTotalBytes: UInt64?
    public var gpuPercent: Double?
    public var network: NetworkCounters?
    public var cpuTemperatureCelsius: Double?
    /// Nil when fans can't be read; 0 fans means a fanless Mac.
    public var fanCount: Int?
    public var fanRPM: Double?
    public var thermal: ThermalLevel

    public init(
        monotonicNanos: UInt64, cpu: CPUTicks? = nil, memory: MemoryCounters? = nil, memoryTotalBytes: UInt64? = nil,
        pressureLevel: Int32? = nil, swapUsedBytes: UInt64? = nil, swapTotalBytes: UInt64? = nil, gpuPercent: Double? = nil,
        network: NetworkCounters? = nil, cpuTemperatureCelsius: Double? = nil, fanCount: Int? = nil, fanRPM: Double? = nil,
        thermal: ThermalLevel = .nominal
    ) {
        self.monotonicNanos = monotonicNanos
        self.cpu = cpu
        self.memory = memory
        self.memoryTotalBytes = memoryTotalBytes
        self.pressureLevel = pressureLevel
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.gpuPercent = gpuPercent
        self.network = network
        self.cpuTemperatureCelsius = cpuTemperatureCelsius
        self.fanCount = fanCount
        self.fanRPM = fanRPM
        self.thermal = thermal
    }
}

/// What the cards show; rates need two samples.
public struct SystemVitalsReading: Sendable, Equatable {
    public var cpuPercent: Double?
    public var gpuPercent: Double?
    public var memoryUsedBytes: UInt64?
    public var memoryTotalBytes: UInt64?
    public var memoryPressure: MemoryPressure?
    public var swapUsedBytes: UInt64?
    public var swapTotalBytes: UInt64?
    public var networkInterface: String?
    public var networkInBytesPerSecond: Double?
    public var networkOutBytesPerSecond: Double?
    public var cpuTemperatureCelsius: Double?
    public var fanCount: Int?
    public var fanRPM: Double?
    public var thermal: ThermalLevel

    public init(
        cpuPercent: Double? = nil, gpuPercent: Double? = nil, memoryUsedBytes: UInt64? = nil, memoryTotalBytes: UInt64? = nil,
        memoryPressure: MemoryPressure? = nil, swapUsedBytes: UInt64? = nil, swapTotalBytes: UInt64? = nil,
        networkInterface: String? = nil, networkInBytesPerSecond: Double? = nil, networkOutBytesPerSecond: Double? = nil,
        cpuTemperatureCelsius: Double? = nil, fanCount: Int? = nil, fanRPM: Double? = nil, thermal: ThermalLevel = .nominal
    ) {
        self.cpuPercent = cpuPercent
        self.gpuPercent = gpuPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryPressure = memoryPressure
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.networkInterface = networkInterface
        self.networkInBytesPerSecond = networkInBytesPerSecond
        self.networkOutBytesPerSecond = networkOutBytesPerSecond
        self.cpuTemperatureCelsius = cpuTemperatureCelsius
        self.fanCount = fanCount
        self.fanRPM = fanRPM
        self.thermal = thermal
    }
}

/// Pure maths turning raw samples into card values.
public enum SystemVitals {
    /// Busy share of all cores between two tick readings; tick counters may wrap.
    public static func cpuPercent(previous: CPUTicks, current: CPUTicks) -> Double? {
        let user = Double(current.user &- previous.user)
        let system = Double(current.system &- previous.system)
        let nice = Double(current.nice &- previous.nice)
        let idle = Double(current.idle &- previous.idle)
        let total = user + system + nice + idle
        guard total > 0 else { return nil }
        return (user + system + nice) / total * 100
    }

    /// Activity Monitor's "Memory Used": app memory (internal − purgeable) + wired + compressed.
    public static func memoryUsedBytes(_ counters: MemoryCounters) -> UInt64 {
        let app = counters.internalPages > counters.purgeablePages ? counters.internalPages - counters.purgeablePages : 0
        return (app + counters.wiredPages + counters.compressorPages) * counters.pageSize
    }

    /// Bytes per second; nil across an interface switch or a counter that went backwards.
    public static func networkRates(previous: NetworkCounters, current: NetworkCounters, elapsedNanos: UInt64) -> (in: Double, out: Double)? {
        guard elapsedNanos > 0, previous.interface == current.interface,
              current.inBytes >= previous.inBytes, current.outBytes >= previous.outBytes
        else { return nil }
        let seconds = Double(elapsedNanos) / 1_000_000_000
        return (Double(current.inBytes - previous.inBytes) / seconds, Double(current.outBytes - previous.outBytes) / seconds)
    }

    public static func reading(previous: SystemSample?, current: SystemSample) -> SystemVitalsReading {
        var reading = SystemVitalsReading(
            gpuPercent: current.gpuPercent.map { min(max($0, 0), 100) },
            memoryUsedBytes: current.memory.map(memoryUsedBytes),
            memoryTotalBytes: current.memoryTotalBytes,
            memoryPressure: current.pressureLevel.flatMap(MemoryPressure.init(level:)),
            swapUsedBytes: current.swapUsedBytes,
            swapTotalBytes: current.swapTotalBytes,
            networkInterface: current.network?.interface,
            cpuTemperatureCelsius: current.cpuTemperatureCelsius,
            fanCount: current.fanCount,
            fanRPM: current.fanRPM,
            thermal: current.thermal
        )
        if let used = reading.memoryUsedBytes, let total = reading.memoryTotalBytes, used > total {
            reading.memoryUsedBytes = total
        }
        guard let previous, current.monotonicNanos > previous.monotonicNanos else { return reading }
        if let before = previous.cpu, let now = current.cpu {
            reading.cpuPercent = cpuPercent(previous: before, current: now)
        }
        if let before = previous.network, let now = current.network,
           let rates = networkRates(previous: before, current: now, elapsedNanos: current.monotonicNanos - previous.monotonicNanos) {
            reading.networkInBytesPerSecond = rates.in
            reading.networkOutBytesPerSecond = rates.out
        }
        return reading
    }
}

public protocol SystemSampling: Sendable {
    func sample() -> SystemSample
    /// Releases anything held open between samples (the SMC connection).
    func close()
}

/// Samples the machine only while the Processes tab is visible; keeps the last sample for rates.
public actor SystemVitalsMonitor {
    /// A gap this long means the tab was closed; rates over it would be averages.
    static let maxBaselineAgeNanos: UInt64 = 10_000_000_000

    private let sampler: SystemSampling
    private var previous: SystemSample?

    public init(sampler: SystemSampling = LiveSystemSampler()) {
        self.sampler = sampler
    }

    public func refresh() -> SystemVitalsReading {
        let current = sampler.sample()
        let baseline = previous.flatMap { current.monotonicNanos &- $0.monotonicNanos <= Self.maxBaselineAgeNanos ? $0 : nil }
        previous = current
        return SystemVitals.reading(previous: baseline, current: current)
    }

    public func close() {
        sampler.close()
    }
}
