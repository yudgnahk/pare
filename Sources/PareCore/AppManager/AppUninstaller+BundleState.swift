import Foundation

/// Whether Pare can move an app's bundle itself.
public enum AppBundleState: Sendable, Equatable {
    case movable
    /// macOS asks for an administrator, which Pare never does.
    case needsAdministrator
    /// The user removed it already, so only leftovers are left.
    case gone
}

// MARK: - Apps Pare can't move, and apps that are gone

extension AppUninstaller {
    static let finderFiles: Set<String> = [".DS_Store", ".localized", "Icon\r"]
    static let emptyFolderReason = "Empty now"

    public func bundleState(of app: InstalledApp) -> AppBundleState {
        switch EntryPresence(path: app.path) {
        case .missing: return isProvablyGone(app.path) ? .gone : .movable
        case .unknown: return .movable
        case .present:
            // Moving a folder rewrites its own `..`, so the bundle must be writable as well as its parent.
            let parent = URL(fileURLWithPath: app.path).deletingLastPathComponent().path
            let isDenied = Self.deniesWriting(app.path) || Self.deniesWriting(parent)
            return isDenied && !ScanPolicy.isSymbolicLink(atPath: app.path) ? .needsAdministrator : .movable
        }
    }

    /// Only a missing permission; an administrator can't help on a read-only disk image.
    private static func deniesWriting(_ path: String) -> Bool {
        access(path, W_OK) != 0 && (errno == EACCES || errno == EPERM)
    }

    /// False when the app may only be out of reach: a disk or linked folder that is not there now.
    private func isProvablyGone(_ path: String) -> Bool {
        guard !EntryPresence.isOnMissingDisk(path) else { return false }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        var folder = parent
        while folder.path != "/" {
            if FileManager.default.fileExists(atPath: folder.path) {
                return folder == parent || isInApplications(folder, orEqual: true)
            }
            guard EntryPresence(path: folder.path) == .missing else { return false }
            folder = folder.deletingLastPathComponent()
        }
        return false
    }

    private func isInApplications(_ folder: URL, orEqual: Bool) -> Bool {
        [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")].contains { root in
            ScanPolicy.isEqualToOrDescendant(candidate: folder, root: root)
                && (orEqual || !ScanPolicy.isEqualToOrDescendant(candidate: root, root: folder))
        }
    }

    /// The suite folder an app left empty; Pare leaves it, because Undo puts the app back into it.
    func emptiedFolder(of app: InstalledApp) -> String? {
        let folder = URL(fileURLWithPath: app.path).deletingLastPathComponent()
        guard isInApplications(folder, orEqual: false),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              Set(names).isSubset(of: Self.finderFiles) else { return nil }
        return folder.path
    }

    // MARK: - Leftovers of an app that is gone

    /// Copies Spotlight knows of: the user may have moved the app to another folder instead of the Trash.
    private func movedCopies(of app: InstalledApp) throws -> [String] {
        // Without the list a moved app looks like a removed one.
        guard let installed = installedApps.installedApps() else { throw AppUninstallError.appListUnavailable(app.name) }
        guard let bundleID = app.bundleID?.lowercased() else { return [] }
        return installed
            .filter { $0.bundleID?.lowercased() == bundleID && $0.path != app.path }.map(\.path)
    }

    /// Moves `leftovers` of an app the user removed, under the same checks as an uninstall.
    public func cleanLeftovers(
        ofRemoved app: InstalledApp, leftovers: [AppLeftover], otherCopyPaths: [String] = []
    ) async throws -> AppUninstallResult {
        guard bundleState(of: app) == .gone else { throw AppUninstallError.appStillThere(app.name) }
        let (excluded, snapshot) = try await sharedPreflight(app)
        let moved = try movedCopies(of: app)
        let evidence = UninstallEvidence(
            excluded: excluded, snapshot: snapshot,
            shared: sharedReason(of: app, otherCopyPaths: otherCopyPaths + moved),
            names: nameEvidence(for: app, leftovers: leftovers)
        )
        var history = UninstallHistory(appName: app.name, store: transactionStore)
        transactionStore.beginWriting(id: history.id)
        defer { transactionStore.endWriting(id: history.id) }
        do { try history.begin() } catch { throw AppUninstallError.undoRecordUnavailable }
        let result = await moveLeftovers(leftovers, of: app, evidence: evidence, after: [], history: &history)
        if result.items.isEmpty { history.discard() }
        return AppUninstallResult(
            trashed: result.items.map(\.originalPath), skipped: result.skipped, failed: result.failed,
            transactionID: result.items.isEmpty ? nil : history.id, undoSaveError: history.saveError, bundleWasGone: true
        )
    }
}
