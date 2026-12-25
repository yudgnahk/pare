import Darwin

/// Swap as the kernel reports it, read without a child process or text to parse.
public struct SwapUsage: Sendable, Equatable {
    public let usedBytes: UInt64
    public let totalBytes: UInt64

    /// Nil when the kernel gives no answer, so "unknown" never reads as "no swap".
    public static func current() -> SwapUsage? {
        LiveSystemSampler.sysctlValue("vm.swapusage", as: xsw_usage.self).map {
            SwapUsage(usedBytes: $0.xsu_used, totalBytes: $0.xsu_total)
        }
    }

    public static func currentUsedBytes() -> Int64? {
        current().map { Int64(clamping: $0.usedBytes) }
    }
}
