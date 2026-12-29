import Foundation
@testable import PareCore

/// Builds forests for the pure process types; pids double as ids.
enum ProcessTreeFixture {
    static func input(
        _ pid: Int32,
        parent: Int32 = 1,
        name: String? = nil,
        executable: String? = nil,
        path: String? = nil,
        mb: UInt64 = 1,
        cpu: Double? = nil,
        cwd: String? = nil
    ) -> ProcessTreeBuilder.Input {
        ProcessTreeBuilder.Input(
            record: ProcessRecord(
                id: id(pid),
                parentPID: parent,
                kernelName: executable ?? "p\(pid)",
                executablePath: path,
                footprintBytes: mb << 20,
                residentBytes: mb << 20,
                cpuTimeNanos: 0
            ),
            identity: ProcessIdentity(displayName: name ?? "p\(pid)", executableName: executable ?? "p\(pid)"),
            cpuPercent: cpu,
            paseoAgent: cwd.map { PaseoAgentInfo(id: UUID(), cwd: $0, lastStatus: "running", lastActivityAt: nil) }
        )
    }

    static func id(_ pid: Int32) -> ProcessID {
        ProcessID(pid: pid, startMicros: 1)
    }

    static func pids(_ nodes: [ProcessNode]) -> [Int32] {
        nodes.flatMap { [$0.id.pid] + pids($0.children) }
    }
}
