import Darwin
import Foundation
import IOKit
import SystemConfiguration

/// Reads the machine through public Mach, sysctl and IOKit calls; no root, no spawned process.
public final class LiveSystemSampler: SystemSampling, @unchecked Sendable {
    private let lock = NSLock()
    private let host = mach_host_self()
    private let memoryTotal: UInt64?
    private var smc: SMCReader?
    private var smcFailed = false

    public init() {
        memoryTotal = Self.sysctlValue("hw.memsize", as: UInt64.self)
    }

    public func sample() -> SystemSample {
        lock.lock(); defer { lock.unlock() }
        var sample = SystemSample(monotonicNanos: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        sample.cpu = cpuTicks()
        sample.memory = memoryCounters()
        sample.memoryTotalBytes = memoryTotal
        sample.pressureLevel = Self.sysctlValue("kern.memorystatus_vm_pressure_level", as: Int32.self)
        if let swap = Self.sysctlValue("vm.swapusage", as: xsw_usage.self) {
            sample.swapUsedBytes = swap.xsu_used
            sample.swapTotalBytes = swap.xsu_total
        }
        sample.gpuPercent = Self.gpuUtilization()
        sample.network = Self.primaryNetworkCounters()
        sample.thermal = ThermalLevel(ProcessInfo.processInfo.thermalState)
        if smc == nil, !smcFailed {
            smc = SMCReader()
            smcFailed = smc == nil
        }
        if let smc {
            sample.cpuTemperatureCelsius = smc.cpuTemperature()
            (sample.fanCount, sample.fanRPM) = smc.fans()
        }
        return sample
    }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        smc = nil
        smcFailed = false
    }

    private func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return CPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }

    private func memoryCounters() -> MemoryCounters? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard status == KERN_SUCCESS else { return nil }
        return MemoryCounters(
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            pageSize: UInt64(getpagesize())
        )
    }

    static func sysctlValue<T>(_ name: String, as type: T.Type) -> T? {
        var size = MemoryLayout<T>.size
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<T>.alignment)
        defer { pointer.deallocate() }
        guard sysctlbyname(name, pointer, &size, nil, 0) == 0, size == MemoryLayout<T>.size else { return nil }
        return pointer.load(as: T.self)
    }

    /// Highest "Device Utilization %" across powered GPUs; keys are undocumented, so a miss is nil.
    static func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
                let value = (stats["Device Utilization %"] ?? stats["GPU Activity(%)"]) as? NSNumber
            else { continue }
            best = max(best ?? 0, value.doubleValue)
        }
        return best
    }

    static let virtualInterfacePrefixes = ["utun", "ipsec", "ppp", "tun", "tap", "gif", "stf", "wg", "lo", "awdl", "llw", "bridge", "anpi", "ap"]

    /// Counters of the primary physical interface only; tunnels would count VPN traffic twice.
    static func primaryNetworkCounters() -> NetworkCounters? {
        let counters = interfaceCounters()
        let physical = counters.filter { entry in !virtualInterfacePrefixes.contains { entry.key.hasPrefix($0) } }
        if let primary = primaryInterfaceName(), let entry = physical[primary] {
            return NetworkCounters(interface: primary, inBytes: entry.in, outBytes: entry.out)
        }
        guard let busiest = physical.filter({ $0.key.hasPrefix("en") }).max(by: { $0.value.in < $1.value.in }) else { return nil }
        return NetworkCounters(interface: busiest.key, inBytes: busiest.value.in, outBytes: busiest.value.out)
    }

    private static func primaryInterfaceName() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "Pare" as CFString, nil, nil),
              let value = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else { return nil }
        return value["PrimaryInterface"] as? String
    }

    /// 64-bit byte counters per interface from one `NET_RT_IFLIST2` dump (getifaddrs' are 32-bit and wrap).
    private static func interfaceCounters() -> [String: (in: UInt64, out: UInt64)] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return [:] }
        var result: [String: (in: UInt64, out: UInt64)] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= size {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let length = Int(header.ifm_msglen)
                guard length > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil {
                        result[String(cString: name)] = (message.ifm_data.ifi_ibytes, message.ifm_data.ifi_obytes)
                    }
                }
                offset += length
            }
        }
        return result
    }
}
