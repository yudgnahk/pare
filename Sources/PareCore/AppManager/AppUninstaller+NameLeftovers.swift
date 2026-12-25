import Foundation

/// What the uninstaller knows about names, read before the bundle moves.
struct AppNameEvidence {
    let candidates: [AppNameLeftoverCandidate]
    /// Nil when installed apps could not be listed, so no name can be trusted.
    let otherApps: [AppIdentity]?
}

// MARK: - Leftovers matched by name, updater caches and /Library

extension AppUninstaller {
    static let nameMatchReason = "Matched by app name only"
    static let updaterCacheReason = "Left by the app's updater"
    static let adminReason = "Needs administrator rights, so Pare only shows it"
    static let nameUnprovenReason = "Pare can't tell that only this app uses it"
    static let nameMatchFolders: Set<String> = ["application support", "caches", "logs"]

    /// Weaker matches, never ticked by default: name folders and updater caches, plus report-only `/Library` entries.
    func weakLeftovers(
        for app: InstalledApp, bundleID: String, otherBundleIDs: Set<String>, excluded: ExclusionList, shared: String?
    ) -> [AppLeftover] {
        nameLeftovers(for: app, bundleID: bundleID, otherBundleIDs: otherBundleIDs, excluded: excluded, shared: shared)
            + updateInstallerCache(bundleID: bundleID, otherBundleIDs: otherBundleIDs, excluded: excluded, shared: shared)
            + adminLeftovers(bundleID: bundleID, excluded: excluded)
    }

    private func nameLeftovers(
        for app: InstalledApp, bundleID: String, otherBundleIDs: Set<String>, excluded: ExclusionList, shared: String?
    ) -> [AppLeftover] {
        let identity = identity(of: app)
        let listings = Dictionary(uniqueKeysWithValues: ["Application Support", "Caches", "Logs"].map { folder in
            (folder, Set((try? FileManager.default.contentsOfDirectory(atPath: library.appendingPathComponent(folder).path)) ?? []))
        })
        // Compared with the real listing: a lookup by path would also accept another spelling of the name.
        var seen: Set<String> = []
        let present = ScanPolicy.nameLeftoverCandidates(for: identity, bundleID: bundleID).filter {
            listings[$0.folder]?.contains($0.entry) == true && !ScanPolicy.isBundleIDLeftoverEntry($0.entry, bundleID: bundleID)
                && seen.insert("\($0.folder)/\($0.entry)").inserted
        }
        // Listing every app costs a Spotlight query, so only when something matched.
        guard !present.isEmpty, let installed = otherApps(than: app) else { return [] }
        let others = installed + otherBundleIDs.map { AppIdentity(path: "", bundleID: $0, names: []) }
        return present.filter { !ScanPolicy.isLeftoverName($0.name, claimedByAnyOf: others) }.compactMap { candidate in
            let url = library.appendingPathComponent(candidate.folder).appendingPathComponent(candidate.entry)
            guard isRealDirectory(url) else { return nil }
            let isUpdater = candidate.entry != candidate.name
            return makeLeftover(
                at: url, category: candidate.category, selected: false, excluded: excluded, reportOnly: shared,
                matchReason: isUpdater ? Self.updaterCacheReason : Self.nameMatchReason
            )
        }
    }

    /// The names seen when the app was listed stand in once the bundle is gone.
    private func identity(of app: InstalledApp) -> AppIdentity {
        guard EntryPresence(path: app.path) == .missing, !app.bundleNames.isEmpty else {
            return AppIdentity.read(URL(fileURLWithPath: app.path))
        }
        return AppIdentity(path: app.path, bundleID: app.bundleID, names: app.bundleNames)
    }

    private func updateInstallerCache(
        bundleID: String, otherBundleIDs: Set<String>, excluded: ExclusionList, shared: String?
    ) -> [AppLeftover] {
        let entry = bundleID + ScanPolicy.updateInstallerCacheSuffix
        guard !ScanPolicy.isLeftoverClaimedByOtherApp(
            entry, bundleID: bundleID, otherBundleIDs: otherBundleIDs, isGroupContainer: false
        ) else { return [] }
        let url = library.appendingPathComponent("Caches").appendingPathComponent(entry)
        return [makeLeftover(
            at: url, category: .caches, selected: false, excluded: excluded, reportOnly: shared,
            matchReason: Self.updaterCacheReason
        )].compactMap { $0 }
    }

    /// `/Library` entries with the exact bundle ID: shown so the user can remove them, never moved by Pare.
    private func adminLeftovers(bundleID: String, excluded: ExclusionList) -> [AppLeftover] {
        let entries: [(folder: String, name: String, category: AppLeftoverCategory)] = [
            ("Application Support", bundleID, .support),
            ("Caches", bundleID, .caches),
            ("Preferences", "\(bundleID).plist", .preferences),
            ("Preferences", bundleID, .preferences),
        ]
        return entries.compactMap { entry in
            let url = systemLibrary.appendingPathComponent(entry.folder).appendingPathComponent(entry.name)
            return makeLeftover(at: url, category: entry.category, excluded: excluded, reportOnly: Self.adminReason)
        }
    }

    // MARK: - Uninstall time

    /// Call before the bundle moves: its names are unreadable afterwards. Nil when every leftover carries the bundle ID.
    func nameEvidence(for app: InstalledApp, leftovers: [AppLeftover]) -> AppNameEvidence? {
        guard leftovers.contains(where: { !$0.isReportOnly && needsNameProof($0, bundleID: app.bundleID) }) else { return nil }
        let identity = identity(of: app)
        return AppNameEvidence(
            candidates: ScanPolicy.nameLeftoverCandidates(for: identity, bundleID: app.bundleID ?? ""),
            otherApps: otherApps(than: app)
        )
    }

    /// Why a leftover without the app's bundle ID must stay, or nil. Decided by path, not by how it was listed.
    func nameRefusal(for leftover: AppLeftover, bundleID: String?, evidence: AppNameEvidence?) -> String? {
        guard needsNameProof(leftover, bundleID: bundleID) else { return nil }
        let url = URL(fileURLWithPath: leftover.path)
        let folder = url.deletingLastPathComponent().lastPathComponent
        guard let evidence, let others = evidence.otherApps, isRealDirectory(url),
              let match = evidence.candidates.first(where: { $0.folder == folder && $0.entry == url.lastPathComponent }),
              !ScanPolicy.isLeftoverName(match.name, claimedByAnyOf: others) else { return Self.nameUnprovenReason }
        return nil
    }

    private func needsNameProof(_ leftover: AppLeftover, bundleID: String?) -> Bool {
        let url = URL(fileURLWithPath: leftover.path)
        guard Self.nameMatchFolders.contains(url.deletingLastPathComponent().lastPathComponent.lowercased()) else { return false }
        return !ScanPolicy.isBundleIDLeftoverEntry(url.lastPathComponent, bundleID: bundleID ?? "")
    }

    private func otherApps(than app: InstalledApp) -> [AppIdentity]? {
        let own = ScanPolicy.physicalAppPath(app.path)
        // Its own helper apps are no reason to keep its folder.
        return installedApps.installedApps()?.filter {
            !ScanPolicy.isEqualToOrDescendant(path: ScanPolicy.physicalAppPath($0.path), rootPath: own)
        }
    }
}
