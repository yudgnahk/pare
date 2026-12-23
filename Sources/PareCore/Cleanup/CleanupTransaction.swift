import Foundation

// MARK: - CleanupItem

/// One file that was moved to Trash or deleted permanently (or would be, in dry-run mode).
public struct CleanupItem: Codable, Hashable, Sendable {
    /// Original absolute path before the move.
    public let originalPath: String
    /// Absolute path inside the Trash after the move. Nil for dry-run and permanently deleted items.
    public let trashedPath: String?
    /// Nil in records written before identities were saved.
    public let trashedIdentity: TrashedItemIdentity?
    /// File size at the time of cleanup.
    public let sizeBytes: Int64
    /// Human-readable reason the file was flagged (from the matching `ScanRule`).
    public let reason: String
    /// Risk level at the time of cleanup.
    public let riskLevelRaw: String
    /// Nil means Trash: records written before permanent deletes existed lack the field.
    public let routeRaw: String?
    /// Saved before a restore moves the item, so a crash right after the move still counts as restored.
    public private(set) var restoreStartedAt: Date?
    public private(set) var restoredAt: Date?

    public var riskLevel: RiskLevel {
        RiskLevel(rawValue: riskLevelRaw) ?? .safe
    }

    /// How the item was (or, in a dry run, would be) removed.
    public var route: DeletionRoute {
        routeRaw.flatMap(DeletionRoute.init(rawValue:)) ?? .trash
    }

    public init(
        originalPath: String,
        trashedPath: String?,
        sizeBytes: Int64,
        reason: String,
        riskLevel: RiskLevel,
        route: DeletionRoute = .trash,
        trashedIdentity: TrashedItemIdentity? = nil
    ) {
        self.originalPath = originalPath
        self.trashedPath = route == .permanent ? nil : trashedPath
        self.trashedIdentity = route == .permanent ? nil : trashedIdentity
        self.sizeBytes = sizeBytes
        self.reason = reason
        self.riskLevelRaw = riskLevel.rawValue
        self.routeRaw = route == .trash ? nil : route.rawValue
    }

    init(finding: ScanFinding, trashedPath: String?, trashedIdentity: TrashedItemIdentity? = nil, route: DeletionRoute) {
        self.init(
            originalPath: finding.path, trashedPath: trashedPath, sizeBytes: finding.sizeBytes,
            reason: finding.reason, riskLevel: finding.riskLevel, route: route, trashedIdentity: trashedIdentity
        )
    }
}

/// Where an item that went to the Trash is now.
public enum TrashedItemPlace: Sendable, Equatable {
    case inTrash, restored, gone, unreadable, diskMissing
}

extension CleanupItem {
    /// Reads the disk; nil for an item that never had a known place in the Trash.
    public func place() -> TrashedItemPlace? {
        if restoredAt != nil { return .restored }
        guard route == .trash, let trashedPath else { return nil }
        switch EntryPresence(path: trashedPath) {
        case .unknown:
            return .unreadable
        // An old record has no identity: whatever has its name in the Trash counts, so its items stay restorable.
        case .present where trashedIdentity?.matches(path: trashedPath) ?? true:
            return .inTrash
        case .missing where EntryPresence.isOnMissingDisk(trashedPath):
            return .diskMissing
        case .present, .missing:
            return restoreStartedAt != nil && isAtOriginalPath ? .restored : .gone
        }
    }

    /// Without this, a mark whose move never ran would read "Restored" once the Trash is emptied.
    private var isAtOriginalPath: Bool {
        trashedIdentity?.matches(path: originalPath) ?? (EntryPresence(path: originalPath) == .present)
    }

    /// True when Pare put the item back, a restore cut short right after its move included.
    public func wasRestored() -> Bool {
        guard restoredAt != nil || restoreStartedAt != nil else { return false }
        return place() == .restored
    }

    func startingRestore(at date: Date) -> CleanupItem { marked(started: date, restored: nil) }
    func cancellingRestore() -> CleanupItem { marked(started: nil, restored: nil) }
    public func restored(at date: Date) -> CleanupItem { marked(started: nil, restored: date) }

    /// Tells the items of one record apart; two of them can share an original path.
    var restoreKey: RestoreKey { RestoreKey(original: originalPath, trashed: trashedPath, identity: trashedIdentity) }

    struct RestoreKey: Hashable {
        let original: String
        let trashed: String?
        let identity: TrashedItemIdentity?
    }

    private func marked(started: Date?, restored: Date?) -> CleanupItem {
        var copy = self
        copy.restoreStartedAt = started
        copy.restoredAt = restored
        return copy
    }
}

extension Sequence where Element == CleanupItem {
    /// Total size of the items removed (or, in a dry run, to be removed) by `route`.
    public func totalBytes(routed route: DeletionRoute) -> Int64 {
        reduce(0) { $1.route == route ? $0 + $1.sizeBytes : $0 }
    }
}

// MARK: - CleanupTransaction

/// A timestamped record of a single cleanup operation (files moved to Trash or deleted permanently).
public struct CleanupTransaction: Codable, Sendable, Identifiable {
    public let id: UUID
    /// ISO-8601 timestamp when the cleanup ran.
    public let timestamp: Date
    /// Profile name used for the scan that produced these findings.
    public let profileName: String
    /// Whether this was a dry-run (no actual files were moved).
    public let isDryRun: Bool
    /// All items included in this transaction.
    public private(set) var items: [CleanupItem]
    /// Volume free space just before and after the trash moves; nil for dry runs and older records.
    public let freeBytesBefore: Int64?
    public let freeBytesAfter: Int64?
    private let unfinishedDeletionsIfAny: [CleanupItem]?
    private var skippedIfAny: [CleanupSkipGroup]?

    /// Permanent deletes that started and never finished (an error or a crash): part of each may be gone.
    public var unfinishedDeletions: [CleanupItem] { unfinishedDeletionsIfAny ?? [] }

    /// Why items stayed, by reason; empty in older records and after a crash.
    public var skipped: [CleanupSkipGroup] { skippedIfAny ?? [] }

    /// What the disk actually gained, which can differ from `totalBytesFreed` (clones, Trash on the same volume).
    public var measuredBytesFreed: Int64? {
        guard !isDryRun, let freeBytesBefore, let freeBytesAfter else { return nil }
        return freeBytesAfter - freeBytesBefore
    }

    public var totalBytesFreed: Int64 {
        isDryRun ? 0 : items.reduce(0) { $0 + $1.sizeBytes }
    }

    /// The parts of `totalBytesFreed` that sit in the Trash and that were deleted for good.
    public var trashedBytes: Int64 { isDryRun ? 0 : items.totalBytes(routed: .trash) }
    public var permanentlyDeletedBytes: Int64 { isDryRun ? 0 : items.totalBytes(routed: .permanent) }

    public var totalBytesCandidates: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        profileName: String,
        isDryRun: Bool,
        items: [CleanupItem],
        freeBytesBefore: Int64? = nil,
        freeBytesAfter: Int64? = nil,
        unfinishedDeletions: [CleanupItem] = [],
        skipped: [CleanupSkipGroup] = []
    ) {
        self.id = id
        self.timestamp = timestamp
        self.profileName = profileName
        self.isDryRun = isDryRun
        self.items = items
        self.freeBytesBefore = freeBytesBefore
        self.freeBytesAfter = freeBytesAfter
        self.unfinishedDeletionsIfAny = unfinishedDeletions.isEmpty ? nil : unfinishedDeletions
        self.skippedIfAny = skipped.isEmpty ? nil : skipped
    }

    func replacingItems(_ items: [CleanupItem]) -> CleanupTransaction {
        var copy = self
        copy.items = items
        return copy
    }

    /// This record with its items as `other` marks them; items `other` lacks stay as they are.
    public func takingRestoreMarks(from other: CleanupTransaction) -> CleanupTransaction {
        let marked = Dictionary(other.items.map { ($0.restoreKey, $0) }, uniquingKeysWith: { first, _ in first })
        return replacingItems(items.map { marked[$0.restoreKey] ?? $0 })
    }

    /// For an export: skipped items stayed on disk, and their paths can be ones the user excluded.
    public func withoutSkipped() -> CleanupTransaction {
        var copy = self
        copy.skippedIfAny = nil
        return copy
    }
}

// MARK: - CleanupTransactionStore

private final class RecordsBeingWritten: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<UUID> = []

    func insert(_ id: UUID) { lock.withLock { _ = ids.insert(id) } }
    func remove(_ id: UUID) { lock.withLock { _ = ids.remove(id) } }
    func contains(_ id: UUID) -> Bool { lock.withLock { ids.contains(id) } }
}

/// Persists and retrieves `CleanupTransaction` records as JSON files under
/// `~/Library/Application Support/Pare/transactions/`.
public final class CleanupTransactionStore: Sendable {
    public static let shared = CleanupTransactionStore()

    private let transactionsDirectory: URL
    private let restoreLock = NSLock()
    private let recordsBeingWritten = RecordsBeingWritten()

    public init(directory: URL? = nil) {
        if let directory {
            transactionsDirectory = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
                    .appending(path: "Library/Application Support")
            transactionsDirectory = appSupport
                .appending(path: "Pare")
                .appending(path: "transactions")
        }
    }

    /// One restore at a time: Undo and History each have an engine and may both rewrite the same record.
    func withRestoreLock<T>(_ body: () throws -> T) rethrows -> T {
        try restoreLock.withLock(body)
    }

    /// Between these two a clean or uninstall rewrites its record from memory, so a restore must not touch it.
    func beginWriting(id: UUID) { recordsBeingWritten.insert(id) }
    func endWriting(id: UUID) { recordsBeingWritten.remove(id) }
    func isBeingWritten(id: UUID) -> Bool { recordsBeingWritten.contains(id) }

    // MARK: Write

    public func save(_ transaction: CleanupTransaction) throws {
        try FileManager.default.createDirectory(at: transactionsDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(transaction)
        let file = transactionsDirectory.appending(path: "\(transaction.id.uuidString).json")
        try data.write(to: file, options: .atomicWrite)
    }

    // MARK: Read

    public func loadAll() throws -> [CleanupTransaction] {
        guard FileManager.default.fileExists(atPath: transactionsDirectory.path) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = try FileManager.default.contentsOfDirectory(
            at: transactionsDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }

        return files.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(CleanupTransaction.self, from: data)
        }.sorted { $0.timestamp > $1.timestamp }
    }

    /// Removes a single transaction record (no-op when absent).
    public func delete(id: UUID) throws {
        let file = transactionsDirectory.appending(path: "\(id.uuidString).json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    public func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: transactionsDirectory.path) else { return }
        let files = try FileManager.default.contentsOfDirectory(
            at: transactionsDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
        for file in files {
            try FileManager.default.removeItem(at: file)
        }
    }

    func contains(id: UUID) -> Bool {
        EntryPresence(path: transactionsDirectory.appending(path: "\(id.uuidString).json").path) == .present
    }

    /// Nil when there is no such record; throws when it is there but cannot be read.
    public func load(id: UUID) throws -> CleanupTransaction? {
        let file = transactionsDirectory.appending(path: "\(id.uuidString).json")
        guard EntryPresence(path: file.path) != .missing else { return nil }
        let data = try Data(contentsOf: file)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CleanupTransaction.self, from: data)
    }
}
