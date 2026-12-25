#if DEBUG
import Foundation
import PareCore

/// Canned apps and leftovers for the uninstall scenes; no path exists on disk.
extension SnapshotFixtures {
    private static let megabyte: Int64 = 1_048_576

    static let uninstallApps: [InstalledApp] = [
        uninstallApp("Whisper", bundleID: "com.acme.whisper", megabytes: 420),
        uninstallApp("Sketchpad", bundleID: "com.acme.sketchpad", megabytes: 1_310),
        uninstallApp("Tiny Notes", bundleID: "com.acme.notes", megabytes: 38),
    ]

    static var uninstallSelection: Set<String> { Set(uninstallApps.prefix(2).map(\.id)) }

    /// Whisper reads "Custom", Sketchpad keeps its data.
    static var uninstallBatch: UninstallBatch {
        let empty = UninstallBatch(apps: Array(uninstallApps.prefix(2)))
        let filled = empty.items.reduce(empty) { batch, item in
            batch.receiving(uninstallLeftovers(for: item.app), forApp: item.id, batchID: empty.id)
        }
        let whisper = uninstallApps[0]
        return filled.settingLeftover(
            uninstallPath("Preferences/com.acme.whisper.plist"), ticked: true, forApp: whisper.id
        )
    }

    static var uninstallOutcomes: [AppUninstallOutcome] {
        let job = AppManagerViewModel.quitProblem(.usedByOthers(["python3"]), app: uninstallApps[0].name)
        return uninstallApps.prefix(2).enumerated().map { index, app in
            let refusal = AppUninstallError.appRunning(app.name)
            let reason = (index == 0 ? job : nil) ?? refusal.localizedDescription
            return AppUninstallOutcome(app: app, status: .refused(reason), refusal: refusal)
        }
    }

    /// Clean Leftovers without a list of installed apps.
    static var unlistedOutcomes: [AppUninstallOutcome] {
        uninstallApps.prefix(1).map { app in
            let refusal = AppUninstallError.appListUnavailable(app.name)
            return AppUninstallOutcome(app: app, status: .refused(refusal.localizedDescription), refusal: refusal)
        }
    }

    /// One app only an administrator can move, one the user already moved in Finder.
    static var finderUninstallBatch: UninstallBatch {
        let first = uninstallApps[0].id
        let batch = uninstallBatch.updatingBundleStates { $0.id == first ? .needsAdministrator : .gone }
        return batch.items.reduce(batch) { batch, item in
            batch.receiving(uninstallLeftovers(for: item.app) + [systemHelper(of: item.app)], forApp: item.id, batchID: batch.id)
        }
    }

    static var removedOutcomes: [AppUninstallOutcome] {
        uninstallApps.prefix(2).map { app in
            AppUninstallOutcome(app: app, status: .finished(AppUninstallResult(
                trashed: [app.path], skipped: [], failed: [], transactionID: nil, undoSaveError: nil,
                emptiedFolder: root + "/Applications/\(app.name)"
            )))
        }
    }

    /// One small app, for the Result of an ordinary uninstall that left nothing behind.
    static var singleUninstallBatch: UninstallBatch {
        let empty = UninstallBatch(apps: Array(uninstallApps.suffix(1)))
        return empty.items.reduce(empty) { batch, item in
            batch.receiving(uninstallLeftovers(for: item.app), forApp: item.id, batchID: empty.id)
        }
    }

    static var cleanOutcomes: [AppUninstallOutcome] {
        uninstallApps.suffix(1).map { app in
            AppUninstallOutcome(app: app, status: .finished(AppUninstallResult(
                trashed: [app.path, uninstallPath("Caches/\(app.bundleID ?? "")")], skipped: [], failed: [],
                transactionID: nil, undoSaveError: nil
            )))
        }
    }

    private static func systemHelper(of app: InstalledApp) -> AppLeftover {
        AppLeftover(
            path: root + "/Library/PrivilegedHelperTools/\(app.bundleID ?? "").helper", sizeBytes: megabyte,
            category: .privilegedHelpers, reportOnlyReason: "System file, needs an administrator"
        )
    }

    /// The Apps list: a long name, unknown dates and one update.
    static var listedApps: [InstalledApp] {
        let updated = UpdateInfo(
            bundleID: "com.acme.whisper", installedVersion: "210", availableVersion: "214", displayVersion: "2.2", channel: .sparkle
        )
        return uninstallApps.enumerated().map { index, app in
            guard index == 0 else { return app }
            var changed = app
            changed.updateInfo = updated
            changed.isHomebrewManaged = true
            return changed
        }
    }

    private static func uninstallPath(_ relative: String) -> String { root + "/home/Library/" + relative }

    private static func uninstallApp(_ name: String, bundleID: String, megabytes: Int64) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: bundleID, version: "2.1", buildVersion: "210",
            path: root + "/Applications/\(name).app", sizeBytes: megabytes * megabyte,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
    }

    private static func uninstallLeftovers(for app: InstalledApp) -> [AppLeftover] {
        guard let id = app.bundleID else { return [] }
        return [
            AppLeftover(path: uninstallPath("Application Support/\(id)"), sizeBytes: 640 * megabyte, category: .support),
            AppLeftover(path: uninstallPath("Caches/\(id)"), sizeBytes: 212 * megabyte, category: .caches),
            AppLeftover(
                path: uninstallPath("Group Containers/TEAM123456.\(id)"), sizeBytes: 54 * megabyte,
                category: .groupContainers, isGroupContainer: true
            ),
            AppLeftover(
                path: uninstallPath("Containers/\(id)"), sizeBytes: 9_200 * megabyte, category: .containers,
                reportOnlyReason: "Holds VM disks; delete them yourself once you no longer need them"
            ),
            AppLeftover(path: uninstallPath("Preferences/\(id).plist"), sizeBytes: megabyte, category: .preferences),
        ]
    }
}
#endif
