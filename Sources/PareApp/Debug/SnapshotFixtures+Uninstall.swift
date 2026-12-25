#if DEBUG
import Foundation
import PareCore

/// Canned apps and leftovers for the uninstall scenes; no path exists on disk.
extension SnapshotFixtures {
    static let megabyte: Int64 = 1_048_576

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

    /// Apps with an update, one per route: Homebrew, a cask that updates itself, the store, its own updater, pinned, no newer version.
    static var updateApps: [InstalledApp] {
        func app(_ name: String, _ id: String, to version: String, channel: UpdateChannel = .sparkle, brew: Bool = false) -> InstalledApp {
            var app = uninstallApp(name, bundleID: id, megabytes: 120)
            app.isHomebrewManaged = brew
            app.updateInfo = UpdateInfo(
                bundleID: id, installedVersion: channel == .mas ? "2.1" : "210", availableVersion: channel == .mas ? version : "230",
                displayVersion: version, channel: channel,
                updateURL: channel == .mas ? URL(string: "macappstore://apps.apple.com/app/id1000000001") : nil
            )
            return app
        }
        return [
            app("Brasswork", "com.example.brasswork", to: "2.3"),
            app("Fennel", "com.example.fennel", to: "2.2", brew: true),
            app("Harbor Mail", "com.example.harbormail", to: "2.4", channel: .mas),
            app("Lumen Notes", "com.example.lumen", to: "2.2", brew: true),
            app("Quillfeather", "com.example.quillfeather", to: "2.5", brew: true),
            app("Tidepool", "com.example.tidepool", to: "2.2", brew: true),
        ]
    }

    /// Homebrew's answer for `updateApps`: Lumen Notes has nothing newer there, Fennel is pinned, Quillfeather updates itself.
    static var updateBrewState: BrewState {
        let casks = ["fennel": "Fennel", "lumen-notes": "Lumen Notes", "quillfeather": "Quillfeather", "tidepool": "Tidepool"]
        func outdated(_ name: String, pinned: Bool = false, auto: Bool = false) -> BrewOutdatedPackage {
            BrewOutdatedPackage(
                name: name, installedVersions: ["2.1"], currentVersion: "2.2", pinned: pinned, isAutoUpdate: auto, isFormula: false
            )
        }
        return BrewState(
            formulae: [],
            casks: casks.sorted { $0.key < $1.key }.map { token, name in
                BrewCask(
                    token: token, version: "2.1", autoUpdates: token == "quillfeather", installedAppNames: ["\(name).app"],
                    installDate: nil, installedAppPaths: [root + "/Applications/\(name).app"]
                )
            },
            outdated: [outdated("fennel", pinned: true), outdated("quillfeather", auto: true), outdated("tidepool")]
        )
    }

    static func uninstallPath(_ relative: String) -> String { root + "/home/Library/" + relative }

    static func uninstallApp(_ name: String, bundleID: String, megabytes: Int64) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: bundleID, version: "2.1", buildVersion: "210",
            path: root + "/Applications/\(name).app", sizeBytes: megabytes * megabyte,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
    }

    static func uninstallLeftovers(for app: InstalledApp) -> [AppLeftover] {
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
