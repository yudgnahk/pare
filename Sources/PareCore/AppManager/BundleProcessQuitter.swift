import Foundation

/// What asking an app's own processes to quit led to.
public enum BundleQuitResult: Sendable, Equatable {
    case quit
    /// Nothing the user owns runs from inside the bundle, so there is nothing Pare may quit.
    case nothingToQuit
    /// Asked, but still there; it may be waiting for an answer about unsaved work.
    case stillRunning([String])
    /// Programs from the bundle that something else started, such as a job in Terminal; Pare never ends those.
    case usedByOthers([String])
    case refused(ProcessQuitBlock)
    case unreadable
}

public protocol BundleProcessQuitting: Sendable {
    func canQuit(appAt path: String) -> Bool
    func quit(appAt path: String) async -> BundleQuitResult
}

/// What asking one open app to quit led to.
public enum OpenAppQuitResult: Sendable, Equatable {
    case quit
    /// Asked, but still there; it may be waiting for an answer about unsaved work.
    case stillRunning([ProcessID])
    /// Pare may not quit it, or could not ask.
    case refused
}

/// Quits the open app itself and leaves its background helpers alone.
public protocol OpenAppQuitting: Sendable {
    /// `pids` are the running copies of the app at `path`.
    func quit(_ pids: [Int32], ofAppAt path: String) async -> OpenAppQuitResult
    /// Only processes `quit` asked before; true once none of them is left.
    func forceQuit(_ ids: [ProcessID], ofAppAt path: String) async -> Bool
}

/// Tells an app's own processes from programs in its bundle that something else started.
enum BundleProcessOwner {
    /// Climbs to the process launchd started: an app's descendants end at the app, a job in Terminal ends at Terminal.
    /// A parent that can't be read (root's `login` or `sudo`) counts as someone else.
    static func isApp(
        _ pid: Int32, bundlePath: String, process: (Int32) -> (parentPID: Int32, executablePath: String?)?
    ) -> Bool {
        var seen: Set<Int32> = []
        var cursor = pid
        while let current = process(cursor), seen.insert(cursor).inserted {
            if current.parentPID <= 1 {
                return BundleProcessQuitter.isExecutable(current.executablePath, inside: bundlePath)
            }
            cursor = current.parentPID
        }
        return false
    }
}

/// Asks an app's own processes to quit; force is only for an open app the user confirmed (`OpenAppQuitting`).
public struct BundleProcessQuitter: BundleProcessQuitting {
    /// The app first, then what it left running, then what that left.
    static let maxRounds = 3
    /// Long enough for an app that saves on its way out.
    static let openAppTimeoutNanos: UInt64 = 10_000_000_000

    private let processes: any ProcessSnapshotProviding
    private let quitter: ProcessQuitter
    private let makeContext: @Sendable () -> ProcessQuitContext

    public init(
        processes: any ProcessSnapshotProviding = LibprocProcessSnapshotProvider(),
        quitter: ProcessQuitter,
        makeContext: @escaping @Sendable () -> ProcessQuitContext = { ProcessQuitContext() }
    ) {
        self.processes = processes
        self.quitter = quitter
        self.makeContext = makeContext
    }

    /// Whole path components on the physical path, as the kernel reports executables.
    static func isExecutable(_ path: String?, inside bundlePath: String) -> Bool {
        guard let path, path.hasPrefix("/"), bundlePath.lowercased().hasSuffix(".app") else { return false }
        return ScanPolicy.isEqualToOrDescendant(
            path: ScanPolicy.physicalAppPath(path), rootPath: ScanPolicy.physicalAppPath(bundlePath)
        )
    }

    public func canQuit(appAt path: String) -> Bool {
        let context = makeContext()
        let own = (try? running(in: path))?.own ?? []
        return !own.isEmpty && own.allSatisfy {
            ProcessQuitPolicy.block(pid: $0.id.pid, executablePath: $0.executablePath, context: context) == nil
        }
    }

    public func quit(appAt path: String) async -> BundleQuitResult {
        for round in 0..<Self.maxRounds {
            guard let found = try? running(in: path) else { return .unreadable }
            // Before any signal: the uninstall can't go on, so the app stays open too.
            guard found.others.isEmpty else { return .usedByOthers(Self.names(found.others)) }
            if found.own.isEmpty { return round == 0 ? .nothingToQuit : .quit }
            let targets = Self.nextToQuit(found.own, bundlePath: path)
            let outcomes = await quitter.quit(targets.map(\.id), context: makeContext(), inside: path)
            for case .blocked(let block) in outcomes.values { return .refused(block) }
            let alive = Set(await quitter.survivors(of: targets.map(\.id)))
            if !alive.isEmpty { return .stillRunning(targets.filter { alive.contains($0.id) }.map(\.kernelName)) }
        }
        guard let left = try? running(in: path) else { return .unreadable }
        guard left.others.isEmpty else { return .usedByOthers(Self.names(left.others)) }
        return left.own.isEmpty ? .quit : .stillRunning(left.own.map(\.kernelName))
    }

    private func running(in path: String) throws -> (own: [ProcessRecord], others: [ProcessRecord]) {
        let all = try processes.listProcesses()
        let byPID = Dictionary(all.map { ($0.id.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let inside = all.filter { Self.isExecutable($0.executablePath, inside: path) }
        let isOwn = { (record: ProcessRecord) in
            BundleProcessOwner.isApp(record.id.pid, bundlePath: path) { pid in byPID[pid].map { ($0.parentPID, $0.executablePath) } }
        }
        return (inside.filter(isOwn), inside.filter { !isOwn($0) })
    }

    private static func names(_ records: [ProcessRecord]) -> [String] { Set(records.map(\.kernelName)).sorted() }

    /// The app itself goes alone first: it may ask about unsaved work, and its helpers hold that work.
    private static func nextToQuit(_ own: [ProcessRecord], bundlePath: String) -> [ProcessRecord] {
        let roots = own.filter { $0.parentPID <= 1 }
        let main = ScanPolicy.physicalAppPath(bundlePath) + "/Contents/MacOS"
        let apps = roots.filter {
            ScanPolicy.isEqualToOrDescendant(path: ScanPolicy.physicalAppPath($0.executablePath ?? ""), rootPath: main)
        }
        return apps.isEmpty ? roots : apps
    }
}

extension BundleProcessQuitter: OpenAppQuitting {
    public func quit(_ pids: [Int32], ofAppAt path: String) async -> OpenAppQuitResult {
        guard let all = try? processes.listProcesses() else { return .refused }
        let ids = all.map(\.id).filter { pids.contains($0.pid) }
        let outcomes = await quitter.quit(ids, context: makeContext(), inside: path)
        guard outcomes.values.allSatisfy({ $0 == .signalled || $0 == .gone }) else { return .refused }
        let left = await quitter.survivors(of: ids, timeoutNanos: Self.openAppTimeoutNanos)
        return left.isEmpty ? .quit : .stillRunning(left)
    }

    public func forceQuit(_ ids: [ProcessID], ofAppAt path: String) async -> Bool {
        _ = await quitter.forceQuit(ids, context: makeContext(), inside: path)
        return await quitter.survivors(of: ids).isEmpty
    }
}
