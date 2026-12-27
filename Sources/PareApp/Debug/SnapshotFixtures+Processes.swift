#if DEBUG
import Foundation
import PareCore

/// Fake process tree for the Processes snapshot: a Paseo daemon running Claude Code agents, plus a browser.
extension SnapshotFixtures {
    private struct FakeProcess {
        let pid: Int32
        let ppid: Int32
        let name: String
        let path: String
        let megabytes: UInt64
        /// Idle agents sit mostly compressed or swapped, so resident is well under the footprint.
        let residentMegabytes: UInt64
        let cpu: Double
        var agent: PaseoAgentInfo? = nil
        var quietMinutes: Double? = nil

        var executable: String { (path as NSString).lastPathComponent }
    }

    static let paseoProcess = ProcessID(pid: 900, startMicros: 1)
    static let agentProcess = ProcessID(pid: 1002, startMicros: 1)
    static let chromeProcess = ProcessID(pid: 2000, startMicros: 1)
    static let xcodeProcess = ProcessID(pid: 3000, startMicros: 1)
    static let slackProcess = ProcessID(pid: 3100, startMicros: 1)

    /// Knows only the fixture's Paseo, so checkboxes and locks don't depend on this Mac's apps.
    static var processQuitContext: ProcessQuitContext {
        ProcessQuitContext(pareProcessID: 0, paseoSupervisorPID: nil) { app in
            app == "/Applications/Paseo.app" ? PaseoDeepLink.appBundleIdentifier : nil
        }
    }

    private static func app(_ name: String, _ executable: String? = nil) -> String {
        "/Applications/\(name).app/Contents/MacOS/\(executable ?? name)"
    }

    private static func chromeHelper(_ kind: String) -> String {
        let name = "Google Chrome Helper (\(kind))"
        return "/Applications/Google Chrome.app/Contents/Frameworks/\(name).app/Contents/MacOS/\(name)"
    }

    private static let node = "/opt/homebrew/bin/node"
    private static let claude = "/opt/homebrew/bin/claude"

    static var processTree: ProcessTree { processTree(memoryTimes: 1) }

    /// The same processes holding twice the memory, for a Mac under pressure.
    static var heavyProcessTree: ProcessTree { processTree(memoryTimes: 2) }

    private static func processTree(memoryTimes: UInt64) -> ProcessTree {
        ProcessTreeBuilder.build(processInputs(memoryTimes: memoryTimes))
    }

    static func processInputs(memoryTimes: UInt64 = 1) -> [ProcessTreeBuilder.Input] {
        fakeProcesses.map { process in
            ProcessTreeBuilder.Input(
                record: ProcessRecord(
                    id: ProcessID(pid: process.pid, startMicros: 1),
                    parentPID: process.ppid,
                    kernelName: process.executable,
                    executablePath: process.path,
                    footprintBytes: process.megabytes * memoryTimes << 20,
                    residentBytes: process.residentMegabytes * memoryTimes << 20,
                    cpuTimeNanos: 0
                ),
                identity: ProcessIdentity(displayName: process.name, executableName: process.executable),
                cpuPercent: process.cpu,
                quietSeconds: process.quietMinutes.map { $0 * 60 },
                paseoAgent: process.agent
            )
        }
    }

    /// Paseo daemon and its first agent open, the way a user drills into the heaviest branch.
    static var processSnapshotExpanded: Set<ProcessID> {
        [paseoProcess, ProcessID(pid: 1001, startMicros: 1)]
    }

    private static func agent(_ project: String, _ status: String, minutesAgo: Double) -> PaseoAgentInfo {
        PaseoAgentInfo(
            id: UUID(),
            cwd: root + "/home/Projects/acme/" + project,
            lastStatus: status,
            lastActivityAt: Date().addingTimeInterval(-minutesAgo * 60)
        )
    }

    private static var fakeProcesses: [FakeProcess] {
        var processes = [
            FakeProcess(pid: 900, ppid: 1, name: "Paseo Daemon", path: app("Paseo"), megabytes: 182, residentMegabytes: 141, cpu: 2.1),
            FakeProcess(pid: 1001, ppid: 900, name: "Claude Code", path: claude, megabytes: 290, residentMegabytes: 244, cpu: 18.4,
                        agent: agent("storefront", "running", minutesAgo: 2)),
            FakeProcess(pid: 1002, ppid: 900, name: "Claude Code", path: claude, megabytes: 236, residentMegabytes: 88, cpu: 0.3,
                        agent: agent("checkout-api", "idle", minutesAgo: 41)),
            FakeProcess(pid: 1003, ppid: 900, name: "Claude Code", path: claude, megabytes: 147, residentMegabytes: 39, cpu: 0,
                        agent: agent("storefront-design-system-and-components", "idle", minutesAgo: 180)),
            FakeProcess(pid: 1101, ppid: 1001, name: "zsh", path: "/bin/zsh", megabytes: 412, residentMegabytes: 380, cpu: 61.0),
            FakeProcess(pid: 1102, ppid: 1101, name: "swift-frontend", path: "/usr/bin/swift-frontend", megabytes: 1_240, residentMegabytes: 1_190, cpu: 96.5),
            FakeProcess(pid: 2000, ppid: 1, name: "Google Chrome", path: app("Google Chrome"), megabytes: 420, residentMegabytes: 352, cpu: 1.2),
            FakeProcess(pid: 2001, ppid: 2000, name: "Google Chrome Helper (Renderer)", path: chromeHelper("Renderer"), megabytes: 615, residentMegabytes: 498, cpu: 3.4),
            FakeProcess(pid: 2002, ppid: 2000, name: "Google Chrome Helper (GPU)", path: chromeHelper("GPU"), megabytes: 233, residentMegabytes: 205, cpu: 2.0),
            FakeProcess(pid: 3000, ppid: 1, name: "Xcode", path: app("Xcode"), megabytes: 1_310, residentMegabytes: 702, cpu: 0, quietMinutes: 47),
            FakeProcess(pid: 3100, ppid: 1, name: "Slack", path: app("Slack"), megabytes: 380, residentMegabytes: 214, cpu: 0.4),
            FakeProcess(pid: 3200, ppid: 1, name: "vite dev", path: node, megabytes: 210, residentMegabytes: 168, cpu: 0.6),
            FakeProcess(pid: 3300, ppid: 1, name: "Finder", path: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", megabytes: 96, residentMegabytes: 81, cpu: 0, quietMinutes: 12)
        ]
        for (offset, parent) in [1001, 1002, 1003].enumerated() {
            let base = Int32(1200 + offset * 10)
            processes.append(FakeProcess(pid: base, ppid: Int32(parent), name: "code-review-graph serve", path: "/opt/homebrew/bin/python3.11", megabytes: 79, residentMegabytes: 21, cpu: 0.1))
            processes.append(FakeProcess(pid: base + 1, ppid: Int32(parent), name: "gitnexus mcp", path: node, megabytes: 157 - UInt64(offset) * 40, residentMegabytes: 52 - UInt64(offset) * 12, cpu: 0))
        }
        return processes
    }
}
#endif
