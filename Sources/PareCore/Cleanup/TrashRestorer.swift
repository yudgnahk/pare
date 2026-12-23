import Foundation

/// Moves a record's items from the Trash back to where they were and marks them in the record.
/// Each group is marked as started before its first move, so a crash cannot make a restored item look removed.
struct TrashRestorer {
    /// Same bound as the trash moves of a clean.
    static let groupSize = 20

    let store: CleanupTransactionStore
    var homebrewIsBusy: @Sendable () -> Bool = { HomebrewActivity.shared.isChanging }
    var now: @Sendable () -> Date = { Date() }
    var move: @Sendable (URL, URL) throws -> Void = { try TrashRestorer.moveWithoutOverwriting(from: $0, to: $1) }

    /// `requested` may hold only some items of the stored record; the rest of that record is kept as it is.
    func restore(_ requested: CleanupTransaction) -> RestoreResult {
        guard !requested.isDryRun else { return Self.refused(requested, .dryRun) }
        // Once a clean has ended it never writes its record again, so one look is enough.
        guard !store.isBeingWritten(id: requested.id) else { return Self.refused(requested, .stillRunning) }
        return store.withRestoreLock { restoreLocked(requested) }
    }

    private static func refused(_ requested: CleanupTransaction, _ reason: RestoreFailure.Reason) -> RestoreResult {
        let failed = requested.items.map { RestoreFailure(path: $0.originalPath, reason: reason) }
        return RestoreResult(restored: [], failed: failed, record: requested, recordSaveError: nil)
    }

    private func restoreLocked(_ requested: CleanupTransaction) -> RestoreResult {
        var saveError: String?
        var stored: CleanupTransaction?
        do { stored = try store.load(id: requested.id) } catch { saveError = error.localizedDescription }
        var items = (stored ?? requested).items
        let known = Set(items.map(\.restoreKey))
        items += requested.items.filter { !known.contains($0.restoreKey) }
        let wanted = Set(requested.items.map(\.restoreKey))
        // Last out, first back: a folder trashed after its own content must return before that content.
        let order = items.indices.reversed().filter { wanted.contains(items[$0].restoreKey) }

        var restored: [String] = []
        var failed: [RestoreFailure] = []
        func save() {
            guard let stored else { return }
            saveError = saveIfKept(stored.replacingItems(items))
        }
        for start in stride(from: 0, to: order.count, by: Self.groupSize) {
            var pending: [Int] = []
            for index in order[start..<min(start + Self.groupSize, order.count)] {
                let item = items[index]
                if item.wasRestored() {
                    restored.append(item.originalPath)
                    items[index] = item.restored(at: item.restoredAt ?? item.restoreStartedAt ?? now())
                } else if let reason = refusal(for: item) {
                    failed.append(RestoreFailure(path: item.originalPath, reason: reason))
                } else {
                    pending.append(index)
                    items[index] = item.startingRestore(at: now())
                }
            }
            // A failed save does not stop the restore: having the file back matters more than the mark.
            save()
            for index in pending {
                if let reason = refusal(for: items[index]) ?? putBack(items[index]) {
                    failed.append(RestoreFailure(path: items[index].originalPath, reason: reason))
                    items[index] = items[index].cancellingRestore()
                } else {
                    restored.append(items[index].originalPath)
                    items[index] = items[index].restored(at: now())
                }
            }
        }
        save()
        return RestoreResult(
            restored: restored, failed: failed, record: (stored ?? requested).replacingItems(items), recordSaveError: saveError
        )
    }

    /// A record the user cleared from History in the meantime is not written back.
    private func saveIfKept(_ record: CleanupTransaction) -> String? {
        guard store.contains(id: record.id) else { return nil }
        do {
            try store.save(record)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Why the item cannot go back now; asked again right before its move.
    private func refusal(for item: CleanupItem) -> RestoreFailure.Reason? {
        guard item.route == .trash else { return .deletedForGood }
        let isApp = (item.originalPath as NSString).pathExtension.lowercased() == "app"
        if isApp, homebrewIsBusy() { return .homebrewBusy }
        switch item.place() {
        case nil: return .noTrashLocation
        case .gone, .restored: return .notInTrash
        case .unreadable: return .trashUnreadable
        case .diskMissing: return .diskNotConnected
        case .inTrash where EntryPresence.isOnMissingDisk(item.originalPath): return .diskNotConnected
        case .inTrash: return EntryPresence(path: item.originalPath) == .present ? .replaced : nil
        }
    }

    /// Nil once the item is back at its old path.
    private func putBack(_ item: CleanupItem) -> RestoreFailure.Reason? {
        guard let trashedPath = item.trashedPath else { return .noTrashLocation }
        let destination = URL(fileURLWithPath: item.originalPath)
        // A failure here surfaces through the move below.
        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try move(URL(fileURLWithPath: trashedPath), destination)
            return nil
        } catch let error as POSIXError {
            return error.code == .EEXIST ? .replaced : .moveFailed(String(cString: strerror(error.code.rawValue)))
        } catch CocoaError.fileWriteFileExists {
            return .replaced
        } catch {
            return .moveFailed(error.localizedDescription)
        }
    }

    /// `RENAME_EXCL` leaves no gap in which an app could create the item and lose it to the move.
    static func moveWithoutOverwriting(from source: URL, to destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) != 0 else { return }
        let code = errno
        // Another volume, or one without exclusive renames; FileManager refuses an existing item too.
        guard code == EXDEV || code == ENOTSUP else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        try FileManager.default.moveItem(at: source, to: destination)
    }
}
