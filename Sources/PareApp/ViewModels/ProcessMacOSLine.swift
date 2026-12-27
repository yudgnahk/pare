import Foundation
import PareCore

/// The line under the whole list that stands for macOS's own processes, hidden or not.
struct ProcessMacOSLine: Equatable, Sendable {
    static let help = "Part of macOS, so Pare can't quit them. " + ProcessFormat.cpuHelp

    let isShown: Bool
    /// "macOS · 445 processes · 3.1 GB · 12% CPU"
    let summary: String
    /// "siriactionsd 96%", only while the list hides it.
    let busyText: String?
    let accessibilityValue: String

    var actionTitle: String { isShown ? "Hide" : "Show" }

    /// Nil when macOS has no process in the list.
    init?(_ usage: MacOSProcessUsage, isShown: Bool) {
        guard usage.processCount > 0 else { return nil }
        let count = ProcessFormat.processes(usage.processCount)
        let memory = ProcessFormat.memory(usage.footprintBytes)
        let cpu = usage.cpuPercent.map { ProcessFormat.cpu($0) }
        self.isShown = isShown
        summary = ["macOS", count, memory, cpu.map { $0 + " CPU" }].compactMap { $0 }.joined(separator: " · ")
        busyText = isShown ? nil : usage.busiest.map { "\($0.name) \(ProcessFormat.cpu($0.cpuPercent))" }
        accessibilityValue = [
            count, "Memory \(memory)", cpu.map { "CPU " + $0 }, busyText.map { "busiest " + $0 }, isShown ? "shown" : "hidden"
        ].compactMap { $0 }.joined(separator: ", ")
    }
}
