#if DEBUG
import PareCore
import SwiftUI

/// Sections ticked with their Review rows, and an open section right below a closed one, at 100 % and 200 % text.
extension SnapshotRenderer {
    static var sectionTickScenes: [Scene] {
        [
            Scene(name: "03r-sections-ticked", destination: .smartScan, height: 1500, prepare: tickSections),
            Scene(name: "03s-sections-ticked-largest-text", destination: .smartScan,
                  width: AppTheme.Window.minWidth, height: 2600, root: largestText(.smartScan), prepare: tickSections),
        ]
    }

    private static func tickSections(_ store: AppModelStore) {
        store.scan.applySnapshotResults(
            SnapshotFixtures.sectionTickReport, cacheActivity: SnapshotFixtures.sectionTickActivity,
            projectActivity: SnapshotFixtures.dependencyActivity(), owners: SnapshotFixtures.dependencyOwners
        )
        for section in store.scan.cleanSections where [.projects, .appCaches].contains(section.group) {
            store.scan.toggleCleanSection(section)
        }
        for group in [CleanCategory.appCaches, .communication] { store.scan.toggleCleanExpanded(group) }
    }
}

extension SnapshotFixtures {
    private static let testBrowsers = ScanFinding(
        category: .userCaches, riskLevel: .review, reason: "Test browsers (ms-playwright); slow to re-download",
        path: homeURL.path + "/Library/Caches/ms-playwright", sizeBytes: 1_100 << 20, lastUsed: nil, confidence: 0.9
    )

    static var sectionTickReport: ScanReport { report(of: dependencyReport.findings + [testBrowsers]) }

    static var sectionTickActivity: [String: CacheActivityLabel] {
        let old = CacheActivityLabel(activity: .cold, newestEntryDate: Date().addingTimeInterval(-86_400 * 45))
        return cacheActivity.merging([testBrowsers.path: old]) { $1 }
    }
}
#endif
