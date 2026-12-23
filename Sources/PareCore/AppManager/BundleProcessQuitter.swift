import Foundation

/// What asking an app's own processes to quit led to.
public enum BundleQuitResult: Sendable, Equatable {
    case quit
    /// Nothing the user owns runs from inside the bundle, so there is nothing Pare may quit.
    case nothingToQuit
    /// Asked, but still there; it may be waiting for an answer about unsaved work.
    case stillRunning([String])
    case refused(ProcessQuitBlock)
    case unreadable
}

public protocol BundleProcessQuitting: Sendable {
    func canQuit(appAt path: String) -> Bool
    func quit(appAt path: String) async -> BundleQuitResult
}

/// Asks the processes running from inside one app bundle to quit, never by force.
public struct BundleProcessQuitter: BundleProcessQuitting {
    /// The app first, then what it left running, then what that left.
    static let maxRounds = 3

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
        let own = (try? running(in: path)) ?? []
        return !own.isEmpty && own.allSatisfy {
            ProcessQuitPolicy.block(pid: $0.id.pid, executablePath: $0.executablePath, context: context) == nil
        }
    }

    public func quit(appAt path: String) async -> BundleQuitResult {
        for round in 0..<Self.maxRounds {
            guard let own = try? running(in: path) else { return .unreadable }
            if own.isEmpty { return round == 0 ? .nothingToQuit : .quit }
            let targets = Self.nextToQuit(own, bundlePath: path)
            let outcomes = await quitter.quit(targets.map(\.id), context: makeContext(), inside: path)
            for case .blocked(let block) in outcomes.values { return .refused(block) }
            let alive = Set(await quitter.survivors(of: targets.map(\.id)))
            if !alive.isEmpty { return .stillRunning(targets.filter { alive.contains($0.id) }.map(\.kernelName)) }
        }
        guard let left = try? running(in: path) else { return .unreadable }
        return left.isEmpty ? .quit : .stillRunning(left.map(\.kernelName))
    }

    private func running(in path: String) throws -> [ProcessRecord] {
        try processes.listProcesses().filter { Self.isExecutable($0.executablePath, inside: path) }
    }

    /// The app itself goes alone first: it may ask about unsaved work, and its helpers hold that work.
    private static func nextToQuit(_ own: [ProcessRecord], bundlePath: String) -> [ProcessRecord] {
        let ids = Set(own.map(\.id.pid))
        let roots = own.filter { !ids.contains($0.parentPID) }
        let main = ScanPolicy.physicalAppPath(bundlePath) + "/Contents/MacOS"
        let apps = roots.filter {
            ScanPolicy.isEqualToOrDescendant(path: ScanPolicy.physicalAppPath($0.executablePath ?? ""), rootPath: main)
        }
        return apps.isEmpty ? (roots.isEmpty ? own : roots) : apps
    }
}
