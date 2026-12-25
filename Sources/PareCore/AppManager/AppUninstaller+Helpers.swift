import Foundation

// MARK: - Privileged helper tools

extension AppUninstaller {
    /// Files in `/Library/PrivilegedHelperTools` the app names itself or that carry its bundle ID; always report-only.
    func privilegedHelpers(
        for app: InstalledApp, bundleID: String, others: Set<String>, allowDerived: Bool, excluded: ExclusionList
    ) -> [AppLeftover] {
        let folder = systemLibrary.appendingPathComponent("PrivilegedHelperTools")
        let declared = declaredHelpers(of: app)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().filter { name in
            if declared.contains(name) { return true }
            let match = ScanPolicy.bundleIDNameMatch(name, bundleID: bundleID)
            return (match == .exact || (allowDerived && match == .derived)) && !ScanPolicy.isLeftoverClaimedByOtherApp(
                name, bundleID: bundleID, otherBundleIDs: others, isGroupContainer: false
            )
        }.compactMap { name in
            makeLeftover(
                at: folder.appendingPathComponent(name), category: .privilegedHelpers, excluded: excluded,
                reportOnly: Self.systemLaunchItemReason
            )
        }
    }

    private func declaredHelpers(of app: InstalledApp) -> Set<String> {
        let plist = NSDictionary(contentsOf: URL(fileURLWithPath: app.path).appendingPathComponent("Contents/Info.plist"))
        return Set((plist?["SMPrivilegedExecutables"] as? [String: Any])?.keys.map { $0 } ?? [])
    }
}

extension AppUninstallItem {
    /// True when the app has system files only its own uninstaller can remove, so that has to run first.
    public var hasSystemFiles: Bool {
        (leftovers ?? []).contains { $0.reportOnlyReason == AppUninstaller.systemLaunchItemReason }
    }
}
