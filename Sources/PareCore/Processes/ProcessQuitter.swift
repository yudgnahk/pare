import Darwin
import Foundation

/// A process as the kernel reports it right now.
public struct LiveProcessInfo: Sendable, Equatable {
    public let id: ProcessID
    public let parentPID: Int32
    public let uid: uid_t
    public let ruid: uid_t
    public let isZombie: Bool
    public let executablePath: String?

    public init(id: ProcessID, parentPID: Int32, uid: uid_t, ruid: uid_t, isZombie: Bool, executablePath: String?) {
        self.id = id
        self.parentPID = parentPID
        self.uid = uid
        self.ruid = ruid
        self.isZombie = isZombie
        self.executablePath = executablePath
    }
}

public protocol ProcessInspecting: Sendable {
    func liveInfo(pid: Int32) -> LiveProcessInfo?
}

public protocol ProcessSignalling: Sendable {
    /// Asks the process to quit (`force`: kill it); returns 0 or an errno.
    func terminate(pid: Int32, force: Bool) -> Int32
}

public enum ProcessQuitOutcome: Sendable, Equatable {
    case signalled
    /// Already exited.
    case gone
    /// The pid now belongs to another process.
    case changed
    case blocked(ProcessQuitBlock)
    /// Force quit without an earlier polite attempt on the same process.
    case notAskedFirst
    case failed(errno: Int32)
}

/// Quits processes after re-checking each one against the kernel and the policy right before the signal.
/// macOS has no pidfd, so a pid reused between the check and the signal remains a tiny window.
public actor ProcessQuitter {
    static let survivorPollNanos: UInt64 = 250_000_000

    private let inspector: ProcessInspecting
    private let signaller: ProcessSignalling
    private var context = ProcessQuitContext(paseoSupervisorPID: nil)
    private let userID: uid_t
    private let sleep: @Sendable (UInt64) async -> Void
    /// Processes asked to quit politely; only these may be force quit.
    private var asked: Set<ProcessID> = []

    public init(
        inspector: ProcessInspecting = LibprocProcessInspector(),
        signaller: ProcessSignalling,
        userID: uid_t = getuid(),
        sleep: @escaping @Sendable (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }
    ) {
        self.inspector = inspector
        self.signaller = signaller
        self.userID = userID
        self.sleep = sleep
    }

    /// `context` is fresh from the caller so a restarted Paseo or Pare is judged by its current pid.
    /// With `bundlePath`, only that app's own processes still running from inside it are asked.
    public func quit(
        _ ids: [ProcessID], context: ProcessQuitContext, inside bundlePath: String? = nil
    ) -> [ProcessID: ProcessQuitOutcome] {
        self.context = context
        var outcomes: [ProcessID: ProcessQuitOutcome] = [:]
        for id in ids {
            let outcome = signal(id, force: false, inside: bundlePath)
            if outcome == .signalled { asked.insert(id) }
            outcomes[id] = outcome
        }
        return outcomes
    }

    public func forceQuit(_ ids: [ProcessID], context: ProcessQuitContext) -> [ProcessID: ProcessQuitOutcome] {
        self.context = context
        var outcomes: [ProcessID: ProcessQuitOutcome] = [:]
        for id in ids {
            guard asked.contains(id) else {
                outcomes[id] = .notAskedFirst
                continue
            }
            asked.remove(id)
            outcomes[id] = signal(id, force: true)
        }
        return outcomes
    }

    /// Processes from `ids` still alive after up to `timeoutNanos`.
    public func survivors(of ids: [ProcessID], timeoutNanos: UInt64 = 5_000_000_000) async -> [ProcessID] {
        var waited: UInt64 = 0
        var alive = ids.filter(isAlive)
        while !alive.isEmpty, waited < timeoutNanos {
            await sleep(Self.survivorPollNanos)
            waited += Self.survivorPollNanos
            alive = alive.filter(isAlive)
        }
        return alive
    }

    private func isAlive(_ id: ProcessID) -> Bool {
        guard let live = inspector.liveInfo(pid: id.pid) else { return false }
        return live.id == id && !live.isZombie
    }

    private func signal(_ id: ProcessID, force: Bool, inside bundlePath: String? = nil) -> ProcessQuitOutcome {
        guard id.pid > 1 else { return .blocked(.systemProcess) }
        guard let live = inspector.liveInfo(pid: id.pid), !live.isZombie else { return .gone }
        guard live.id == id else { return .changed }
        if let bundlePath, !isApp(live, bundlePath: bundlePath) { return .changed }
        guard live.uid == userID, live.ruid == userID else { return .blocked(.notYours) }
        if let block = liveBlock(live) { return .blocked(block) }
        let error = signaller.terminate(pid: id.pid, force: force)
        if error == ESRCH { return .gone }
        return error == 0 ? .signalled : .failed(errno: error)
    }

    private func isApp(_ live: LiveProcessInfo, bundlePath: String) -> Bool {
        BundleProcessQuitter.isExecutable(live.executablePath, inside: bundlePath)
            && BundleProcessOwner.isApp(live.id.pid, bundlePath: bundlePath) { pid in
                inspector.liveInfo(pid: pid).map { ($0.parentPID, $0.executablePath) }
            }
    }

    /// Policy on live data, plus a live ppid walk both ways between the process and Pare.
    private func liveBlock(_ live: LiveProcessInfo) -> ProcessQuitBlock? {
        if let block = ProcessQuitPolicy.block(pid: live.id.pid, executablePath: live.executablePath, context: context) {
            return block
        }
        if ancestors(of: context.pareProcessID).contains(live.id.pid) { return .runsPare }
        let above = ancestors(of: live.id.pid)
        if above.contains(context.pareProcessID) { return .startedByPare }
        let paseoAbove = above.contains { pid in
            ProcessQuitPolicy.isPaseo(pid: pid, executablePath: inspector.liveInfo(pid: pid)?.executablePath, context: context)
        }
        if paseoAbove || ProcessQuitPolicy.isPaseo(pid: live.id.pid, executablePath: live.executablePath, context: context) {
            return .paseo
        }
        return nil
    }

    private func ancestors(of pid: Int32) -> [Int32] {
        var result: [Int32] = []
        var cursor = inspector.liveInfo(pid: pid)?.parentPID
        while let parent = cursor, parent > 1, !result.contains(parent), result.count < 64 {
            result.append(parent)
            cursor = inspector.liveInfo(pid: parent)?.parentPID
        }
        return result
    }
}

/// Live process facts from libproc.
public struct LibprocProcessInspector: ProcessInspecting {
    public init() {}

    public func liveInfo(pid: Int32) -> LiveProcessInfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return LiveProcessInfo(
            id: ProcessID(pid: pid, startMicros: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec),
            parentPID: Int32(bitPattern: info.pbi_ppid),
            uid: info.pbi_uid,
            ruid: info.pbi_ruid,
            isZombie: info.pbi_status == 5, // SZOMB
            executablePath: length > 0 ? String(cString: buffer) : nil
        )
    }
}

/// Plain signals: SIGTERM, or SIGKILL when forced.
public struct POSIXProcessSignaller: ProcessSignalling {
    public init() {}

    public func terminate(pid: Int32, force: Bool) -> Int32 {
        guard pid > 1 else { return EPERM }
        return kill(pid, force ? SIGKILL : SIGTERM) == 0 ? 0 : errno
    }
}
