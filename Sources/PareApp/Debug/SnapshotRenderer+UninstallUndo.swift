#if DEBUG
import Foundation
import PareCore

/// Progress with Stop, a stopped run, and the Result after an Undo.
extension SnapshotRenderer {
    static var uninstallUndoScenes: [Scene] {
        typealias Fixtures = SnapshotFixtures
        return [
            Scene(name: "06q-uninstall-progress-three", destination: .apps) { store in
                showThree(store, outcomes: Array(Fixtures.threeRemoved.prefix(1)), isRunning: true)
            },
            Scene(name: "06r-uninstall-stopping", destination: .apps) { store in
                showThree(store, outcomes: Array(Fixtures.threeRemoved.prefix(1)), isRunning: true)
                store.apps.applySnapshotUndo(isStopping: true)
            },
            Scene(name: "06s-uninstall-stopped", destination: .apps) { store in
                showThree(store, outcomes: Fixtures.stoppedOutcomes)
                store.apps.applySnapshotUndo(records: Array(Fixtures.undoRecords(undone: false).prefix(1)))
            },
            Scene(name: "06t-uninstall-undoing", destination: .apps) { store in
                showThree(store, outcomes: Fixtures.threeRemoved)
                let records = Fixtures.undoingRecords
                store.apps.applySnapshotUndo(records: records, queue: records.prefix(2).reversed().map(\.id))
            },
            Scene(name: "06u-uninstall-undone", destination: .apps) { store in
                showThree(store, outcomes: Fixtures.threeRemoved)
                store.apps.applySnapshotUndo(records: Fixtures.undoRecords(undone: true))
            },
            Scene(name: "06v-uninstall-undone-partly", destination: .apps, height: 820) { store in
                showThree(store, outcomes: Fixtures.threeRemoved, homebrew: [Fixtures.uninstallApps[1].id: .removed])
                store.apps.applySnapshotUndo(records: Fixtures.partlyUndoneRecords)
            },
        ]
    }

    private static func showThree(
        _ store: AppModelStore, outcomes: [AppUninstallOutcome], isRunning: Bool = false,
        homebrew: [String: HomebrewRecordStep] = [:]
    ) {
        store.apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.threeAppBatch,
            outcomes: outcomes, isRunning: isRunning, homebrew: homebrew
        )
    }
}

extension SnapshotFixtures {
    static var threeAppBatch: UninstallBatch {
        let empty = UninstallBatch(apps: uninstallApps)
        return empty.items.reduce(empty) { batch, item in
            batch.receiving(uninstallLeftovers(for: item.app), forApp: item.id, batchID: empty.id)
        }
    }

    private static func trashedPaths(of app: InstalledApp) -> [String] {
        [app.path, uninstallPath("Caches/\(app.bundleID ?? "")"), uninstallPath("LaunchAgents/\(app.bundleID ?? "").plist")]
    }

    static var threeRemoved: [AppUninstallOutcome] {
        zip(uninstallApps, undoRecordIDs).map { app, id in
            AppUninstallOutcome(app: app, status: .finished(AppUninstallResult(
                trashed: trashedPaths(of: app), skipped: [], failed: [], transactionID: id, undoSaveError: nil
            )))
        }
    }

    static var stoppedOutcomes: [AppUninstallOutcome] {
        threeRemoved.prefix(1) + uninstallApps.dropFirst().map {
            AppUninstallOutcome(app: $0, status: .refused(UninstallBatchRunner.stoppedReason), wasStopped: true)
        }
    }

    private static let undoRecordIDs = [UUID(), UUID(), UUID()]

    static func undoRecords(undone: Bool) -> [UninstallRecord] {
        zip(uninstallApps, undoRecordIDs).map { app, id in
            let paths = trashedPaths(of: app)
            return UninstallRecord(
                id: id, appID: app.id, itemCount: paths.count,
                undo: undone ? RecordUndo(restoredPaths: paths, restoredAgents: 1) : nil
            )
        }
    }

    /// The newest app is back, the other two are still to do.
    static var undoingRecords: [UninstallRecord] {
        let fresh = undoRecords(undone: false)
        return Array(fresh.prefix(2)) + undoRecords(undone: true).suffix(1)
    }

    /// One app is back, one found a new copy in its place, one lost its cache from the Trash.
    static var partlyUndoneRecords: [UninstallRecord] {
        let full = undoRecords(undone: true)
        let (second, third) = (trashedPaths(of: uninstallApps[1]), trashedPaths(of: uninstallApps[2]))
        return [
            full[0],
            UninstallRecord(id: full[1].id, appID: full[1].appID, itemCount: 3, undo: RecordUndo(
                restoredPaths: Array(second.dropFirst()), failures: [RestoreFailure(path: second[0], reason: .replaced)]
            )),
            UninstallRecord(id: full[2].id, appID: full[2].appID, itemCount: 3, undo: RecordUndo(
                restoredPaths: [third[0], third[2]], failures: [RestoreFailure(path: third[1], reason: .notInTrash)]
            )),
        ]
    }
}
#endif
