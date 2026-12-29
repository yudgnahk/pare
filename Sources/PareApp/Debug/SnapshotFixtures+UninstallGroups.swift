#if DEBUG
import Foundation
import PareCore

/// One app with every group of the Review, and one app per state a Review can be in; no path exists on disk.
extension SnapshotFixtures {
    static let tidepool = uninstallApp("Tidepool", bundleID: "com.acme.tidepool", megabytes: 281)

    private static let stateApps: [InstalledApp] = [
        uninstallApp("Driftwood", bundleID: "com.acme.driftwood", megabytes: 64),
        uninstallApp("Lumen Notes", bundleID: "com.acme.lumen", megabytes: 120),
        uninstallApp("Harbor VPN", bundleID: "com.acme.harbor", megabytes: 96),
        uninstallApp("Sketchpad", bundleID: "com.acme.sketchpad", megabytes: 1_310),
        uninstallApp("Tiny Notes", bundleID: "com.acme.notes", megabytes: 38),
        uninstallApp("Whisper", bundleID: "com.acme.whisper", megabytes: 420),
    ]

    private static let systemReason = "System file, needs an administrator"

    /// Every group at once: the choice ticks two, three need their own tick, three stay.
    static var groupedLeftovers: [AppLeftover] {
        let id = tidepool.bundleID ?? ""
        return [
            AppLeftover(path: uninstallPath("Caches/\(id)"), sizeBytes: 4 * megabyte, category: .caches),
            AppLeftover(path: uninstallPath("Logs/\(id)"), sizeBytes: megabyte, category: .logs),
            AppLeftover(path: uninstallPath("Saved Application State/\(id).savedState"), sizeBytes: megabyte / 2, category: .savedState),
            AppLeftover(path: uninstallPath("Application Support/\(id)"), sizeBytes: 11 * megabyte, category: .support),
            AppLeftover(path: uninstallPath("Preferences/\(id).plist"), sizeBytes: megabyte / 8, category: .preferences),
            AppLeftover(path: uninstallPath("Containers/\(id)"), sizeBytes: megabyte, category: .containers),
            AppLeftover(path: uninstallPath("HTTPStorages/\(id)"), sizeBytes: megabyte / 4, category: .httpStorage),
            AppLeftover(
                path: uninstallPath("LaunchAgents/\(id).agent.plist"), sizeBytes: megabyte / 256, category: .launchAgents,
                isSelectedByDefault: false
            ),
            AppLeftover(
                path: uninstallPath("Group Containers/TEAM123456.\(id)"), sizeBytes: 54 * megabyte,
                category: .groupContainers, isGroupContainer: true
            ),
            AppLeftover(
                path: uninstallPath("Preferences/\(id).helper.plist"), sizeBytes: megabyte / 8, category: .preferences,
                isSelectedByDefault: false
            ),
            AppLeftover(
                path: uninstallPath("Application Support/Tidepool"), sizeBytes: 3 * megabyte, category: .support,
                isSelectedByDefault: false, matchReason: "Matched by app name only"
            ),
            AppLeftover(
                path: root + "/Library/LaunchDaemons/\(id).daemon.plist", sizeBytes: megabyte / 256,
                category: .launchDaemons, reportOnlyReason: systemReason
            ),
            AppLeftover(
                path: root + "/Library/PrivilegedHelperTools/\(id).helper", sizeBytes: 2 * megabyte,
                category: .privilegedHelpers, reportOnlyReason: systemReason
            ),
            AppLeftover(
                path: uninstallPath("Application Support/\(id).archive"), sizeBytes: 320 * megabyte, category: .support,
                reportOnlyReason: "In your exclusion list"
            ),
        ]
    }

    static var groupedBatch: UninstallBatch {
        let empty = UninstallBatch(apps: [tidepool])
        return empty.receiving(groupedLeftovers, forApp: tidepool.id, batchID: empty.id)
    }

    /// One settings path ticked by hand, so its group reads "some" and the choice "Custom".
    static var groupedCustomBatch: UninstallBatch {
        groupedBatch.settingLeftover(uninstallPath("Preferences/com.acme.tidepool.plist"), ticked: true, forApp: tidepool.id)
    }

    /// Fourteen paths matched by an uncertain name; two of them ticked when asked, one far down the list.
    static func manyPathsBatch(isTicked: Bool = false) -> UninstallBatch {
        let id = tidepool.bundleID ?? ""
        let names = ["agent", "beta", "helper", "importer", "nightly", "preview", "relay", "share", "sync", "tips", "tools", "widget"]
        let derived = names.enumerated().map { index, name in
            AppLeftover(
                path: uninstallPath("Preferences/\(id).\(name).plist"), sizeBytes: Int64(index + 1) * megabyte / 8,
                category: .preferences, isSelectedByDefault: false
            )
        }
        let named = ["Application Support", "Caches"].map { folder in
            AppLeftover(
                path: uninstallPath("\(folder)/Tidepool"), sizeBytes: 3 * megabyte, category: folder == "Caches" ? .caches : .support,
                isSelectedByDefault: false, matchReason: "Matched by app name only"
            )
        }
        let empty = UninstallBatch(apps: [tidepool])
        let batch = empty.receiving(Array(groupedLeftovers.prefix(5)) + derived + named, forApp: tidepool.id, batchID: empty.id)
        guard isTicked else { return batch }
        return [derived[1], named[1]].reduce(batch) { $0.settingLeftover($1.path, ticked: true, forApp: tidepool.id) }
    }

    /// Two of the three paths that need their own tick are ticked.
    static var fewTickedBatch: UninstallBatch {
        ["Group Containers/TEAM123456.com.acme.tidepool", "Application Support/Tidepool"].reduce(groupedBatch) {
            $0.settingLeftover(uninstallPath($1), ticked: true, forApp: tidepool.id)
        }
    }

    static var uncertainOpenKey: Set<String> { [UninstallOpenKey.group("Might belong to another app", app: tidepool.id)] }

    static var groupedOpenKeys: Set<String> {
        ["Settings and data", "System files"].map { UninstallOpenKey.group($0, app: tidepool.id) }.reduce(into: []) { $0.insert($1) }
    }

    /// Tidepool is gone; a cache was in use, the settings were kept by choice, and what stays stayed.
    static var groupedOutcomes: [AppUninstallOutcome] {
        let item = groupedBatch.items[0]
        let cache = uninstallPath("Caches/com.acme.tidepool")
        let result = AppUninstallResult(
            trashed: [tidepool.path] + item.tickedLeftovers.map(\.path).filter { $0 != cache },
            skipped: [AppUninstallSkip(path: cache, reason: "Tidepool Helper is using it")], failed: [],
            transactionID: nil, undoSaveError: nil
        )
        return [AppUninstallOutcome(app: tidepool, status: .finished(result), unticked: item.untickedLeftovers)]
    }

    static var groupedKeptKeys: Set<String> { [UninstallOpenKey.kept("Settings and data", app: tidepool.id)] }

    // MARK: - One app per state

    static var reviewStateApps: [InstalledApp] { stateApps }

    /// Checking, only a link, needs an administrator, gone with leftovers, gone with nothing, another copy installed.
    static var reviewStatesBatch: UninstallBatch {
        let link = AppUninstallError.appIsLink(app: "Lumen Notes", target: root + "/Volumes/Tools/Lumen Notes.app")
        let states: [String: AppBundleState] = [
            stateApps[2].id: .needsAdministrator, stateApps[3].id: .gone, stateApps[4].id: .gone,
        ]
        let empty = UninstallBatch(apps: stateApps) { $0.id == stateApps[1].id ? link.localizedDescription : nil }
            .updatingBundleStates { states[$0.id] ?? .movable }
        let found: [(Int, [AppLeftover])] = [
            (1, [shared(stateApps[1], reason: "Lumen Notes stays installed at \(root)/Volumes/Tools/Lumen Notes.app")]),
            (2, Array(uninstallLeftovers(for: stateApps[2]).prefix(2))),
            (3, Array(uninstallLeftovers(for: stateApps[3]).prefix(3))),
            (4, []),
            (5, ["Caches", "Application Support"].map { folder in
                shared(stateApps[5], folder: folder, reason: "Shared with the copy of Whisper at \(root)/Applications/Old/Whisper.app")
            }),
        ]
        return found.reduce(empty) { $0.receiving($1.1, forApp: stateApps[$1.0].id, batchID: empty.id) }
    }

    static var reviewStatesOpenKeys: Set<String> { [stateApps[3].id, stateApps[5].id] }

    private static func shared(_ app: InstalledApp, folder: String = "Caches", reason: String) -> AppLeftover {
        AppLeftover(
            path: uninstallPath("\(folder)/\(app.bundleID ?? "")"), sizeBytes: 48 * megabyte,
            category: folder == "Caches" ? .caches : .support, reportOnlyReason: reason
        )
    }
}
#endif
