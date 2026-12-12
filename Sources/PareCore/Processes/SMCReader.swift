import Foundation
import IOKit

/// Read-only AppleSMC client for CPU temperature and fan speed; no root and no writes.
/// The struct layout and key names are undocumented, so every value is range-checked and failures read as nil.
final class SMCReader {
    private struct KeyInfo {
        let size: UInt32
        let type: UInt32
    }

    private let connection: io_connect_t
    private var keyInfo: [UInt32: KeyInfo?] = [:]
    private let cpuKeys: [String]

    init?(brand: String? = SMCReader.cpuBrand()) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        self.connection = connection
        self.cpuKeys = SMCReader.cpuTemperatureKeys(brand: brand)
    }

    deinit {
        IOServiceClose(connection)
    }

    /// Hottest CPU sensor in 10–110 °C; an unknown chip has no key list, so the caller falls back to thermal state.
    func cpuTemperature() -> Double? {
        cpuKeys.compactMap(read).filter { (10...110).contains($0) }.max()
    }

    /// Fan count (0 = fanless) and the fastest fan's speed; a stopped fan reads 0 rpm.
    func fans() -> (count: Int?, rpm: Double?) {
        guard let count = read("FNum").map({ Int($0) }), count >= 0 else { return (nil, nil) }
        guard count > 0 else { return (0, nil) }
        let speeds = (0..<min(count, 4)).compactMap { read("F\($0)Ac") }.filter { (0...20_000).contains($0) }
        return (count, speeds.max())
    }

    // MARK: - Protocol

    /// Mirrors the kernel's `SMCKeyData_t` (80 bytes). Swift places a field right after the previous
    /// struct's size, not its stride, hence the explicit `padding` after `keyInfo`.
    private struct KeyData {
        struct Version { var major: UInt8 = 0; var minor: UInt8 = 0; var build: UInt8 = 0; var reserved: UInt8 = 0; var release: UInt16 = 0 }
        struct LimitData { var version: UInt16 = 0; var length: UInt16 = 0; var cpuLimit: UInt32 = 0; var gpuLimit: UInt32 = 0; var memLimit: UInt32 = 0 }
        struct Info { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0 }

        var key: UInt32 = 0
        var version = Version()
        var limitData = LimitData()
        var info = Info()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private static let handleEvent: UInt32 = 2
    private static let readBytes: UInt8 = 5
    private static let readKeyInfo: UInt8 = 9

    private func call(_ input: inout KeyData) -> KeyData? {
        guard MemoryLayout<KeyData>.size == 80 else { return nil }
        var output = KeyData()
        var outputSize = MemoryLayout<KeyData>.size
        let status = IOConnectCallStructMethod(connection, Self.handleEvent, &input, MemoryLayout<KeyData>.size, &output, &outputSize)
        guard status == KERN_SUCCESS, output.result == 0 else { return nil }
        return output
    }

    private func info(for key: UInt32) -> KeyInfo? {
        if let cached = keyInfo[key] { return cached }
        var input = KeyData()
        input.key = key
        input.command = Self.readKeyInfo
        let found = call(&input).map { KeyInfo(size: $0.info.dataSize, type: $0.info.dataType) }
        keyInfo[key] = found
        return found
    }

    func read(_ name: String) -> Double? {
        guard let key = Self.fourCC(name), let info = info(for: key), info.size > 0, info.size <= 32 else { return nil }
        var input = KeyData()
        input.key = key
        input.info.dataSize = info.size
        input.command = Self.readBytes
        guard let output = call(&input) else { return nil }
        let bytes = withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(info.size))) }
        return Self.decode(bytes, type: info.type)
    }

    // MARK: - Pure helpers

    static func fourCC(_ name: String) -> UInt32? {
        let scalars = Array(name.utf8)
        guard scalars.count == 4 else { return nil }
        return scalars.reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// Decodes by the type the SMC reports, never by platform; an all-zero value reads as 0.
    static func decode(_ bytes: [UInt8], type: UInt32) -> Double? {
        switch type {
        case fourCC("flt ")!:
            guard bytes.count == 4 else { return nil }
            let value = Double(Float(bitPattern: UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24))
            return value.isFinite ? value : nil
        case fourCC("ui8 ")!:
            return bytes.first.map(Double.init)
        case fourCC("ui16")!:
            guard bytes.count == 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case fourCC("fpe2")!:
            guard bytes.count == 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case fourCC("sp78")!:
            guard bytes.count == 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        default:
            return nil
        }
    }

    static func cpuBrand() -> String? {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// CPU die sensor keys per chip generation. Key names from Stats (MIT, (c) 2019 Serhiy Mytrovtsiy),
    /// `Modules/Sensors/values.swift` at 95ff9fb; a new chip gets no keys until it is added here.
    static let appleSiliconCPUKeys: [Int: [String]] = [
        1: ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"],
        2: ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"],
        3: ["Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"],
        4: ["Te05", "Te0S", "Te09", "Te0H", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"],
    ]
    static let intelCPUKeys = ["TC0P", "TC0D", "TC0E", "TC0F"]

    static func cpuTemperatureKeys(brand: String?) -> [String] {
        guard let brand else { return [] }
        if brand.contains("Intel") { return intelCPUKeys }
        guard let range = brand.range(of: #"Apple M(\d+)"#, options: .regularExpression),
              let generation = Int(brand[range].dropFirst("Apple M".count))
        else { return [] }
        return appleSiliconCPUKeys[generation] ?? []
    }
}
