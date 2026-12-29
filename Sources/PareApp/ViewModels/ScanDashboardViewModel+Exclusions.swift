import Foundation
import PareCore

// MARK: - Exclusions (the rows leave in `dropRows`)

extension ScanDashboardViewModel {
    /// Excludes the findings a row stands for; its folder may be a rolled-up parent such as `~/Downloads`.
    func excludeRow(folderId: String) {
        exclude(paths: pathsByFolderId[folderId] ?? [])
    }

    /// Excludes a finding; every current finding the entry covers leaves the results.
    func exclude(path: String) {
        exclude(paths: [path])
    }

    private func exclude(paths: [String]) {
        guard !paths.isEmpty else { return }
        do {
            try exclusionStore.addEntries(paths.map { ExclusionEntry(path: $0) })
        } catch {
            // The rows stay: the next scan would offer them again.
            onExclusionFailed(error.localizedDescription)
            return
        }
        applyExclusions(of: paths)
    }

    /// Same as the scanner: what an exclusion covers goes, and so does a cleanable folder that holds one.
    nonisolated static func findings(_ findings: [ScanFinding], heldBy excludedPaths: [String]) -> [ScanFinding] {
        let roots = Set(excludedPaths.flatMap { [$0.lowercased(), ScanPolicy.canonicalPathKey($0)] })
        let holders = Set(roots.flatMap(ancestors))
        return findings.filter {
            isCovered($0.path, byAnyOf: roots) || ($0.riskLevel != .advanced && holders.contains($0.path.lowercased()))
        }
    }

    nonisolated private static func ancestors(of path: String) -> [String] {
        let components = path.split(separator: "/")
        return components.indices.map { "/" + components[..<$0].joined(separator: "/") }
    }

    /// Ancestor walk against lowercased roots: O(depth) per finding however many paths a row excludes.
    nonisolated static func isCovered(_ path: String, byAnyOf roots: Set<String>) -> Bool {
        var url = URL(fileURLWithPath: path.lowercased())
        while url.path != "/" {
            if roots.contains(url.path) { return true }
            url = url.deletingLastPathComponent()
        }
        return roots.contains("/")
    }

    /// Category totals after `excluded` leave; a category with no findings left drops out.
    nonisolated static func summaries(
        _ current: [SummaryItem],
        removing excluded: [ScanFinding],
        remaining: [ScanFinding],
        folderRows: [ScanCategory: [CategoryFolderRow]]
    ) -> [SummaryItem] {
        let byCategory = Dictionary(grouping: excluded, by: \.category)
        let partialCategories = ScanReport.categoriesWithPartialSizes(in: remaining)
        return current.compactMap { item in
            var reclaimable = item.reclaimableBytes
            var fileCount = item.fileCount
            if let removed = byCategory[item.category] {
                fileCount = max(0, fileCount - removed.count)
                let bytes = removed.filter { $0.riskLevel != .advanced }.reduce(Int64(0)) { $0 + $1.sizeBytes }
                reclaimable = max(0, reclaimable - bytes)
                guard fileCount > 0 else { return nil }
            }
            return SummaryItem(
                summary: ScanCategorySummary(category: item.category, reclaimableBytes: reclaimable, fileCount: fileCount),
                folderCount: folderRows[item.category]?.count ?? 0,
                hasPartialSize: partialCategories.contains(item.category)
            )
        }
    }
}
