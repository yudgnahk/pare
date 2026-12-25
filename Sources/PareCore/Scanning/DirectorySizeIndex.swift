import Foundation

/// Folder sizes for one scan, so rules with overlapping trees walk each folder once.
// A locked class, not an actor: synchronous rule helpers call it. The lock never covers a walk.
public final class DirectorySizeIndex: @unchecked Sendable {
    /// Longest one directory may take to size before its finding is reported as "at least".
    public static let defaultPerDirectoryBudgetSeconds: TimeInterval = 10

    private let lock = NSLock()
    private var resultsByPath: [String: DirectorySizeResult] = [:]
    private let budgetSeconds: TimeInterval
    private let now: @Sendable () -> Date

    public init(
        budgetSeconds: TimeInterval = DirectorySizeIndex.defaultPerDirectoryBudgetSeconds,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.budgetSeconds = budgetSeconds
        self.now = now
    }

    /// Allocated size of the tree at `url`, walked once per scan and without a time limit.
    public func directorySize(url: URL) -> Int64 {
        let key = url.standardizedFileURL.path
        if let cached = cached(key), cached.isComplete { return cached.bytes }
        let computed = DirectorySizeResult(bytes: FileSystemUtils.directorySize(url: url), isComplete: true)
        return store(computed, for: key).bytes
    }

    /// Like `directorySize(url:)` but stops after `budgetSeconds`; an unfinished result is memoized as is.
    public func directorySizeResult(url: URL) -> DirectorySizeResult {
        let key = url.standardizedFileURL.path
        if let cached = cached(key) { return cached }
        let deadline = now().addingTimeInterval(budgetSeconds)
        let computed = FileSystemUtils.directorySize(at: url, deadline: deadline, now: now)
        return store(computed, for: key)
    }

    // The lock is only held around dictionary access, never during the walk.
    private func cached(_ key: String) -> DirectorySizeResult? {
        lock.lock()
        defer { lock.unlock() }
        return resultsByPath[key]
    }

    /// Two rules can size one folder at once; a cut-short size never replaces a complete one.
    private func store(_ result: DirectorySizeResult, for key: String) -> DirectorySizeResult {
        lock.lock()
        defer { lock.unlock() }
        if !result.isComplete, let kept = resultsByPath[key], kept.isComplete { return kept }
        resultsByPath[key] = result
        return result
    }
}
