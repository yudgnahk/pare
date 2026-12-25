import Foundation

/// Helper threads shared by every running size walk, so parallel walks never add up to more than `limit`.
final class SizeWalkHelpers: @unchecked Sendable {
    static let defaultLimit = max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 2))
    static let shared = SizeWalkHelpers(limit: defaultLimit)

    private let lock = NSLock()
    private var free: Int

    init(limit: Int) { free = limit }

    func take() -> Bool {
        lock.withLock {
            guard free > 0 else { return false }
            free -= 1
            return true
        }
    }

    func giveBack() { lock.withLock { free += 1 } }
}

/// Sizes one folder tree. The calling thread does the work and is joined by helpers while folders are waiting;
/// only it checks cancellation and the clock, because helpers run outside the caller's task.
final class DirectorySizeWalk: @unchecked Sendable {
    typealias DirectoryPath = ContiguousArray<CChar>

    /// Extra folders to leave out; folders on other volumes or still in the cloud are always left out.
    typealias FolderFilter = @Sendable (DirectoryPath) -> Bool

    struct Totals {
        var bytes: Int64 = 0
        var files = 0
        var newest: timespec?
        var isPartial = false

        mutating func add(_ entry: BulkDirectoryReader.Entry) {
            bytes += entry.allocatedBytes
            files += 1
            guard let current = newest else { newest = entry.modified; return }
            if (entry.modified.tv_sec, entry.modified.tv_nsec) > (current.tv_sec, current.tv_nsec) { newest = entry.modified }
        }

        mutating func merge(_ other: Totals) {
            bytes += other.bytes
            files += other.files
            isPartial = isPartial || other.isPartial
            guard let theirs = other.newest else { return }
            guard let mine = newest else { newest = theirs; return }
            if (theirs.tv_sec, theirs.tv_nsec) > (mine.tv_sec, mine.tv_nsec) { newest = theirs }
        }
    }

    /// Waiting folders per extra helper; small trees finish before a helper would have started.
    private static let foldersPerHelper = 8
    private static let ownerWaitSeconds: TimeInterval = 0.02
    private static let stopCheckInterval = 256

    private let skipsFolder: FolderFilter?
    private let helpers: SizeWalkHelpers
    private let state = NSCondition()
    private var pending: [DirectoryPath]
    private var activeHelpers = 0
    private var stopped = false
    private var totals = Totals()

    init(root: String, helpers: SizeWalkHelpers = .shared, skipsFolder: FolderFilter? = nil) {
        pending = Self.isDataless(root) ? [] : [DirectoryPath(root.utf8CString)]
        self.helpers = helpers
        self.skipsFolder = skipsFolder
    }

    /// `shouldStop` is asked before the first entry and at least every 20 ms or 256 entries after.
    func run(shouldStop: (Int) -> Bool) -> (totals: Totals, finished: Bool) {
        let reader = BulkDirectoryReader()
        var visited = 0
        var local = Totals()
        let stop: () -> Bool = {
            defer { visited += 1 }
            return shouldStop(visited)
        }
        while true {
            if let folder = nextFolder() {
                visit(folder, reader: reader, totals: &local, shouldStop: stop)
            } else if !waitForHelpers(shouldStop: { shouldStop(0) }) {
                break
            }
        }
        return state.withLock {
            totals.merge(local)
            return (totals, !stopped)
        }
    }

    private func nextFolder() -> DirectoryPath? {
        state.withLock { stopped ? nil : pending.popLast() }
    }

    /// True when there may be more folders to visit; false once every helper is done and nothing is waiting.
    private func waitForHelpers(shouldStop: () -> Bool) -> Bool {
        state.lock()
        defer { state.unlock() }
        while activeHelpers > 0 {
            if !stopped, !pending.isEmpty { return true }
            _ = state.wait(until: Date().addingTimeInterval(Self.ownerWaitSeconds))
            if !stopped, shouldStop() { stopped = true }
        }
        return !stopped && !pending.isEmpty
    }

    private func visit(
        _ folder: DirectoryPath, reader: BulkDirectoryReader, totals: inout Totals, shouldStop: () -> Bool
    ) {
        var subfolders: [DirectoryPath] = []
        var tally = totals
        let outcome = folder.withUnsafeBufferPointer { path in
            reader.read(path: path.baseAddress!) { entry in
                if shouldStop() { return false }
                switch entry.kind {
                case .regularFile: tally.add(entry)
                case .directory where !entry.isMountPoint && !entry.isDataless:
                    let path = Self.path(of: entry.name, in: folder)
                    if skipsFolder?(path) != true { subfolders.append(path) }
                case .directory, .other: break
                }
                return true
            }
        }
        switch outcome {
        case .finished(let hadErrors): tally.isPartial = tally.isPartial || hadErrors
        case .unreadable: tally.isPartial = true
        case .stopped: state.withLock { stopped = true }
        }
        totals = tally
        enqueue(subfolders)
    }

    private func enqueue(_ subfolders: [DirectoryPath]) {
        guard !subfolders.isEmpty else { return }
        state.lock()
        defer { state.unlock() }
        guard !stopped else { return }
        pending.append(contentsOf: subfolders)
        state.signal()
        while activeHelpers < pending.count / Self.foldersPerHelper, helpers.take() {
            activeHelpers += 1
            DispatchQueue.global(qos: .userInitiated).async { self.help() }
        }
    }

    private func help() {
        let reader = BulkDirectoryReader()
        var local = Totals()
        var visited = 0
        let stop: () -> Bool = {
            visited += 1
            return visited % Self.stopCheckInterval == 0 && self.state.withLock { self.stopped }
        }
        while let folder = nextFolder() {
            visit(folder, reader: reader, totals: &local, shouldStop: stop)
        }
        helpers.giveBack()
        state.withLock {
            totals.merge(local)
            activeHelpers -= 1
            state.signal()
        }
    }

    private static func isDataless(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    static func path(of name: UnsafePointer<CChar>, in folder: DirectoryPath) -> DirectoryPath {
        let length = strlen(name)
        var result = DirectoryPath()
        result.reserveCapacity(folder.count + length + 1)
        result.append(contentsOf: folder.dropLast())
        if result.last != CChar(UInt8(ascii: "/")) { result.append(CChar(UInt8(ascii: "/"))) }
        result.append(contentsOf: UnsafeBufferPointer(start: name, count: length))
        result.append(0)
        return result
    }
}
