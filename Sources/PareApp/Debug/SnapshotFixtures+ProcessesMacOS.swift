#if DEBUG
import Foundation
import PareCore

/// The fixture's processes with macOS's own around them, and one tool that runs under a macOS process.
extension SnapshotFixtures {
    static func macOSProcessTree(isBusy: Bool = false) -> ProcessTree {
        let heavy = [
            macOS(4000, "photoanalysisd", megabytes: 940, cpu: 2.4), macOS(4001, "mediaanalysisd", megabytes: 610, cpu: 0),
            macOS(4002, "Spotlight", megabytes: 320, cpu: 0.2), macOS(4003, "siriactionsd", megabytes: 74, cpu: isBusy ? 96 : 0.3)
        ]
        let daemons = (0..<60).map { macOS(4100 + Int32($0), "assistantd \($0 + 1)", megabytes: 6 + UInt64($0 % 9), cpu: 0) }
        let underMacOS = process(4200, parent: 4002, "Notes Importer", "/Applications/Notes Importer.app/Contents/MacOS/Notes Importer",
                                 megabytes: 260, cpu: 0.8)
        return ProcessTreeBuilder.build(processInputs() + heavy + daemons + [underMacOS])
    }

    private static func macOS(_ pid: Int32, _ name: String, megabytes: UInt64, cpu: Double) -> ProcessTreeBuilder.Input {
        process(pid, parent: 1, name, "/usr/libexec/" + name, megabytes: megabytes, cpu: cpu)
    }

    private static func process(
        _ pid: Int32, parent: Int32, _ name: String, _ path: String, megabytes: UInt64, cpu: Double
    ) -> ProcessTreeBuilder.Input {
        ProcessTreeBuilder.Input(
            record: ProcessRecord(
                id: ProcessID(pid: pid, startMicros: 1), parentPID: parent, kernelName: name, executablePath: path,
                footprintBytes: megabytes << 20, residentBytes: megabytes << 20, cpuTimeNanos: 0
            ),
            identity: ProcessIdentity(displayName: name, executableName: name), cpuPercent: cpu, paseoAgent: nil
        )
    }
}
#endif
