import Darwin
import Foundation
import os

/// Moves the links that removed apps left in command folders to the Trash, and nothing else.
public actor LeftoverCommandRemover {
    public static let recordName = "Left-behind commands"
    private static let logger = Logger(subsystem: "Pare", category: "maintenance")

    private struct Step {
        let outcome: LeftoverCommandOutcome
        /// What is in the Trash now and has to be in the record.
        var item: CleanupItem?
    }

    private let finder: LeftoverCommandFinder
    private let store: CleanupTransactionStore
    private let exclusionsProvider: @Sendable () -> ExclusionList?
    private let userID: uid_t
    private let trashItem: @Sendable (URL) throws -> URL?

    public init(
        finder: LeftoverCommandFinder = LeftoverCommandFinder(),
        store: CleanupTransactionStore = .shared,
        exclusionsProvider: @escaping @Sendable () -> ExclusionList? = { try? ExclusionStore.shared.load() },
        userID: uid_t = getuid(),
        trashItem: @escaping @Sendable (URL) throws -> URL? = { try LeftoverCommandRemover.moveToSystemTrash($0) }
    ) {
        self.finder = finder
        self.store = store
        self.exclusionsProvider = exclusionsProvider
        self.userID = userID
        self.trashItem = trashItem
    }

    public static func moveToSystemTrash(_ url: URL) throws -> URL? {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        return trashed as URL?
    }

    // MARK: - List

    public func list() -> [LeftoverCommandStatus] {
        let exclusions = exclusionsProvider()
        return finder.find().compactMap { command in
            LeftoverLink(of: command).map {
                LeftoverCommandStatus(command: command, hold: hold(on: command, link: $0, exclusions: exclusions), link: $0)
            }
        }
    }

    // MARK: - Remove

    /// Takes the rows as they were listed; each one is found and checked again right before its move.
    public func remove(_ reviewed: [LeftoverCommandStatus]) -> [LeftoverCommand.ID: LeftoverCommandOutcome] {
        let record = CleanupTransaction(profileName: Self.recordName, isDryRun: false, items: [])
        store.beginWriting(id: record.id)
        defer { store.endWriting(id: record.id) }
        var trashed: [CleanupItem] = []
        var outcomes: [LeftoverCommand.ID: LeftoverCommandOutcome] = [:]
        var canRecord = true
        for status in reviewed {
            guard canRecord else {
                outcomes[status.id] = .notRecorded
                continue
            }
            let step = remove(status, after: trashed, in: record)
            outcomes[status.id] = step.outcome
            trashed += [step.item].compactMap { $0 }
            canRecord = step.outcome != .notRecorded && step.outcome != .trashedWithoutRecord
        }
        close(record, with: trashed)
        return outcomes
    }

    private func remove(_ status: LeftoverCommandStatus, after trashed: [CleanupItem], in record: CleanupTransaction) -> Step {
        guard let link = status.link else { return Step(outcome: .changed) }
        // Named in the record before it moves, so even a crash in between leaves its path in History.
        guard save(record, trashed + [Self.item(for: status.command, at: link.path)]) else { return Step(outcome: .notRecorded) }
        if let refusal = refusal(for: status.command, link: link) { return Step(outcome: refusal) }

        let placement: TrashedPlacement
        do {
            // Never `isDirectory: true`: a trailing slash would name the target.
            placement = try TrashedPlacement(moving: URL(fileURLWithPath: link.path, isDirectory: false), with: trashItem)
        } catch {
            Self.logger.error("Moving a left-behind command failed: \(error.localizedDescription, privacy: .public)")
            return Step(outcome: .failed)
        }
        let item = Self.item(for: status.command, at: link.path, placement: placement)
        // The Trash takes whatever has the name at that moment, so what it got is looked at too.
        guard placement.identity == link.identity else {
            return putBack(item) ? Step(outcome: .changed) : Step(outcome: .otherItemTrashed, item: item)
        }
        guard save(record, trashed + [item]) else {
            return putBack(item) ? Step(outcome: .notRecorded) : Step(outcome: .trashedWithoutRecord, item: item)
        }
        return Step(outcome: .trashed, item: item)
    }

    // MARK: - Checks

    /// The identity comes last, so as little as possible can change between it and the move.
    private func refusal(for command: LeftoverCommand, link: LeftoverLink) -> LeftoverCommandOutcome? {
        guard EntryPresence(path: link.path) != .missing else { return .gone }
        guard finder.find().contains(command) else { return .changed }
        if let hold = hold(on: command, link: link, exclusions: exclusionsProvider()) { return .held(hold) }
        return LeftoverLink(of: command) == link ? nil : .changed
    }

    private func hold(on command: LeftoverCommand, link: LeftoverLink, exclusions: ExclusionList?) -> LeftoverCommandHold? {
        guard let exclusions else { return .exclusionsUnreadable }
        guard ![command.linkPath, link.path].contains(where: exclusions.blocksRemoval) else { return .excluded }
        var info = stat()
        guard lstat(link.folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              Self.mayChange(folderOwner: info.st_uid, isSticky: info.st_mode & S_ISVTX != 0, linkOwner: link.ownerID, userID: userID),
              access(link.folder, W_OK | X_OK) == 0 else { return .notYours }
        return nil
    }

    /// A folder others own is not the user's to change, even where its group may write.
    static func mayChange(folderOwner: uid_t, isSticky: Bool, linkOwner: uid_t, userID: uid_t) -> Bool {
        folderOwner == userID && (!isSticky || linkOwner == userID)
    }

    // MARK: - Record

    private static func item(for command: LeftoverCommand, at path: String, placement: TrashedPlacement? = nil) -> CleanupItem {
        // A link takes no space of its own.
        CleanupItem(
            originalPath: path, trashedPath: placement?.path, sizeBytes: 0, reason: "Command left by \(command.appName)",
            riskLevel: .review, trashedIdentity: placement?.identity
        )
    }

    private func save(_ record: CleanupTransaction, _ items: [CleanupItem]) -> Bool {
        do {
            try store.save(record.replacingItems(items))
            return true
        } catch {
            Self.logger.error("Saving the undo record failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Drops the name of a link that stayed, or the whole record when nothing moved.
    private func close(_ record: CleanupTransaction, with trashed: [CleanupItem]) {
        guard trashed.isEmpty else {
            _ = save(record, trashed)
            return
        }
        do {
            try store.delete(id: record.id)
        } catch {
            Self.logger.error("Removing an empty undo record failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Never over something new at the old path.
    private func putBack(_ item: CleanupItem) -> Bool {
        guard let trashedPath = item.trashedPath else { return false }
        do {
            try TrashRestorer.moveWithoutOverwriting(
                from: URL(fileURLWithPath: trashedPath, isDirectory: false),
                to: URL(fileURLWithPath: item.originalPath, isDirectory: false)
            )
            return true
        } catch {
            Self.logger.error("Putting a command back failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
