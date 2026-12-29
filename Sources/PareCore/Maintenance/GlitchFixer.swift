import Foundation

/// How long a "Fix glitches" action waits for its command and for macOS to start a process again.
public struct GlitchFixTiming: Sendable {
    let checks: Int
    let interval: Duration
    let commandLimit: Duration

    public init(checks: Int = 20, interval: Duration = .milliseconds(250), commandLimit: Duration = .seconds(20)) {
        self.checks = checks
        self.interval = interval
        self.commandLimit = commandLimit
    }
}

/// Runs the "Fix glitches" commands and checks that what was stopped is running again.
struct GlitchFixer: Sendable {
    static let notStartedAgain = "macOS has not started it again yet."
    static let notQuit = "It has not quit yet."
    static let cannotTell = "Pare can't tell if it started again."
    static let thumbnailsKept = "The thumbnail cache was not cleared."

    let processRunner: any ProcessRunning
    let processes: any ProcessSnapshotProviding
    let timing: GlitchFixTiming

    // MARK: - Restart

    func restart(_ restart: ProcessRestart, log: @Sendable (String) -> Void) async throws -> MaintenanceOutcome {
        let before = instances(of: restart.targets)
        log("→ \(restart.progress)")
        do {
            try await run(restart.command, log: log)
        } catch MaintenanceError.nonZeroExit(_, let stderr) where stderr.contains(MaintenanceRunner.killallNoMatch) {
            return .nothingDone(restart.notRunning)
        }
        return try await outcome(of: restart.targets, before: before)
    }

    /// Waits for a new instance of every target that ran before; one that did not run has nothing to come back from.
    private func outcome(
        of targets: [RestartTarget], before: [String: Set<ProcessID>]?
    ) async throws -> MaintenanceOutcome {
        guard let before else { return .partlyDone(Self.cannotTell) }
        let stopped = targets.filter { before[$0.processName] != nil }
        guard !stopped.isEmpty else { return .partlyDone(Self.cannotTell) }

        var now: [String: Set<ProcessID>]?
        for check in 0..<timing.checks {
            if check > 0 { try await Task.sleep(for: timing.interval) }
            now = instances(of: stopped)
            if let now, stopped.allSatisfy({ Self.isBack($0, before: before, now: now) }) { return .done }
        }
        guard let now else { return .partlyDone(Self.cannotTell) }
        return Self.outcome(ofMissing: stopped.filter { !Self.isBack($0, before: before, now: now) }, now: now)
    }

    /// `missing` have no new instance: any that `now` still lists is the old one.
    private static func outcome(
        ofMissing missing: [RestartTarget], now: [String: Set<ProcessID>]
    ) -> MaintenanceOutcome {
        if missing.contains(where: { now[$0.processName] != nil }) { return .partlyDone(notQuit) }
        if missing.contains(where: { !$0.startsOnDemand }) { return .partlyDone(notStartedAgain) }
        let labels = missing.map(\.label).joined(separator: " and ")
        return .stopped("macOS starts \(labels) when it is next needed.")
    }

    private static func isBack(
        _ target: RestartTarget, before: [String: Set<ProcessID>], now: [String: Set<ProcessID>]
    ) -> Bool {
        !(now[target.processName] ?? []).subtracting(before[target.processName] ?? []).isEmpty
    }

    /// Running instances by process name; nil when the process list can't be read.
    private func instances(of targets: [RestartTarget]) -> [String: Set<ProcessID>]? {
        guard let records = try? processes.listProcesses() else { return nil }
        let names = Set(targets.map(\.processName))
        let named = records.map { (name: Self.name(of: $0), id: $0.id) }.filter { names.contains($0.name) }
        return Dictionary(grouping: named, by: \.name).mapValues { Set($0.map(\.id)) }
    }

    private static func name(of record: ProcessRecord) -> String {
        record.executablePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? record.kernelName
    }

    // MARK: - Quick Look

    func resetQuickLook(log: @Sendable (String) -> Void) async throws -> MaintenanceOutcome {
        log("→ Resetting Quick Look…")
        try await run(.resetQuickLook, log: log)
        do {
            try await run(.clearThumbnails, log: log)
        } catch {
            log("✗ \(error.localizedDescription)")
            return .partlyDone(Self.thumbnailsKept)
        }
        return .done
    }

    // MARK: - Commands

    /// Stopped at the limit: a stuck Quick Look server must not leave the card running forever.
    private func run(_ command: MaintenanceCommand, log: @Sendable (String) -> Void) async throws {
        let result = try await withThrowingTaskGroup(of: ProcessResult.self) { group in
            group.addTask { [processRunner] in
                try await processRunner.run(
                    executablePath: command.executable, arguments: command.arguments, environment: nil
                )
            }
            group.addTask { [timing] in
                try await Task.sleep(for: timing.commandLimit)
                throw MaintenanceError.timedOut(command.text)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
        result.standardOutput.split(whereSeparator: \.isNewline).forEach { log(String($0)) }
        guard result.exitCode == 0 else {
            let reason = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MaintenanceError.nonZeroExit(result.exitCode, reason)
        }
    }
}
