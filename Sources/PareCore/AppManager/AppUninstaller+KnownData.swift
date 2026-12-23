import Foundation

// MARK: - Data folders an app is known to use under another name

extension KnownOwners {
    private static let apps = browsers + communication + productivity + editors + creative + aiTools
    private static let vendorIDComponents = 2

    /// The table entry for an installed app. Only a vendor ID (`com.adobe`) covers longer ones, so Chrome Canary is not Chrome.
    static func knownApp(bundleID: String, name: String) -> KnownOwner? {
        let id = bundleID.lowercased()
        return apps.first { $0.bundleIDs.contains(id) }
            ?? apps.first { owner in
                owner.bundleIDs.contains { $0.split(separator: ".").count == vendorIDComponents && id.hasPrefix($0 + ".") }
            }
            ?? apps.first { $0.bundleIDs.isEmpty && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}

extension AppUninstaller {
    static func knownDataReason(_ ownerName: String) -> String {
        "Known \(ownerName) folder; may be shared, so Pare only shows it"
    }

    /// Known data folders that `listed` misses, always report-only: the table names folders, it doesn't prove who uses them.
    func knownDataLeftovers(
        for app: InstalledApp, bundleID: String, listed: [AppLeftover], excluded: ExclusionList, shared: String?
    ) -> [AppLeftover] {
        guard let owner = KnownOwners.knownApp(bundleID: bundleID, name: app.name) else { return [] }
        let listedURLs = listed.map { URL(fileURLWithPath: $0.path) }
        return owner.homePrefixes.flatMap(libraryFolders).filter { folder in
            !listedURLs.contains { ScanPolicy.isEqualToOrDescendant(candidate: folder, root: $0) }
        }.compactMap { folder in
            makeLeftover(
                at: folder, category: libraryCategory(of: folder), excluded: excluded,
                reportOnly: shared ?? Self.knownDataReason(owner.name)
            )
        }
    }

    /// The folders a table prefix names under `~/Library`; a trailing `*` means "starts with".
    private func libraryFolders(_ prefix: String) -> [URL] {
        guard prefix.hasPrefix("Library/") else { return [] }
        let url = library.deletingLastPathComponent().appendingPathComponent(prefix)
        guard prefix.hasSuffix("*") else { return [url] }
        let parent = url.deletingLastPathComponent()
        let start = url.lastPathComponent.dropLast().lowercased()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        return names.sorted().filter { $0.lowercased().hasPrefix(start) }.map { parent.appendingPathComponent($0) }
    }

    private func libraryCategory(of folder: URL) -> AppLeftoverCategory {
        switch folder.pathComponents.dropFirst(library.pathComponents.count).first {
        case "Application Support": return .support
        case "Caches": return .caches
        case "Logs": return .logs
        case "Preferences": return .preferences
        case "Group Containers": return .groupContainers
        default: return .other
        }
    }
}
