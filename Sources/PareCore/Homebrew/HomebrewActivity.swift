import Foundation

/// Homebrew work under way, so stopping and quitting wait for it instead of leaving it behind.
public final class HomebrewActivity: @unchecked Sendable {
    public static let shared = HomebrewActivity()

    private enum Kind { case operation, changingCommand, readOnlyCommand }

    private struct Entry {
        let kind: Kind
        let stop: @Sendable () -> Void
    }

    private static let readOnlySubcommands: Set<String> = ["info", "outdated", "list", "--version"]

    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]

    public init() {}

    /// True while something runs that changes what is installed.
    public var isChanging: Bool { has([.operation, .changingCommand]) }

    /// Registers work that spans several commands, like putting an app back after `brew uninstall`.
    public func beginOperation(stop: @escaping @Sendable () -> Void) -> UUID {
        add(Entry(kind: .operation, stop: stop))
    }

    func beginCommand(arguments: [String], stop: @escaping @Sendable () -> Void) -> UUID {
        let isReadOnly = Self.readOnlySubcommands.contains(arguments.first ?? "") || arguments.contains("-n")
        return add(Entry(kind: isReadOnly ? .readOnlyCommand : .changingCommand, stop: stop))
    }

    public func end(_ id: UUID) {
        lock.withLock { _ = entries.removeValue(forKey: id) }
    }

    /// Operations first, so none of them starts its next command.
    public func stopAll() {
        let all = lock.withLock { Array(entries.values) }
        all.filter { $0.kind == .operation }.forEach { $0.stop() }
        all.filter { $0.kind != .operation }.forEach { $0.stop() }
    }

    /// Waits for the brew processes only; false when one is still running after `seconds`.
    public func waitForCommands(seconds: TimeInterval) async -> Bool {
        await waitWhileRunning([.changingCommand], seconds: seconds)
    }

    /// Also waits for the operations around them.
    public func waitUntilQuiet(seconds: TimeInterval) async -> Bool {
        await waitWhileRunning([.operation, .changingCommand], seconds: seconds)
    }

    private func add(_ entry: Entry) -> UUID {
        let id = UUID()
        lock.withLock { entries[id] = entry }
        return id
    }

    private func has(_ kinds: Set<Kind>) -> Bool {
        lock.withLock { entries.values.contains { kinds.contains($0.kind) } }
    }

    /// Detached: a stopped caller is cancelled already, and must still wait.
    private func waitWhileRunning(_ kinds: Set<Kind>, seconds: TimeInterval) async -> Bool {
        await Task.detached { [self] in
            let deadline = Date().addingTimeInterval(seconds)
            while has(kinds) {
                guard Date() < deadline else { return false }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return true
        }.value
    }
}
