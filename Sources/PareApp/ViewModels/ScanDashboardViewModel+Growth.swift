import Foundation
import PareCore

/// One path, or one category when no path grew enough, since the last scan.
struct GrowthChange: Equatable, Sendable {
    /// The finding's path; nil for a category.
    let path: String?
    /// The folder or category name, used when the path has no known owner.
    let name: String
    let grewBy: Int64
    let isNew: Bool
}

// MARK: - Growth since the last scan

extension ScanDashboardViewModel {
    /// Compares with the last complete snapshot, saves this scan's, and returns what grew.
    nonisolated static func recordGrowth(report: ScanReport, store: GrowthSnapshotStore) -> [GrowthChange] {
        let current = GrowthSnapshot(report: report)
        let previous = store.latestComplete()
        do {
            try store.save(current)
        } catch {
            NSLog("Saving growth snapshot failed: \(error.localizedDescription)")
        }
        guard let previous else { return [] }
        let delta = GrowthDelta.compute(previous: previous, current: current)
        let paths = Dictionary(
            report.findings.map { (GrowthSnapshot.key($0.path), $0.path) }, uniquingKeysWith: { first, _ in first }
        )
        return (delta.paths.isEmpty ? delta.categories : delta.paths).map { entry in
            let path = paths[entry.key]
            return GrowthChange(
                path: path, name: path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? entry.key,
                grewBy: entry.grewBy, isNew: entry.isNew
            )
        }
    }

    /// Named by owner where the list knows one, else by folder or category.
    var growthLine: GrowthLine? {
        guard !growthChanges.isEmpty else { return nil }
        let owners = Dictionary(cleanRows.map { ($0.id, $0.owner) }, uniquingKeysWith: { first, _ in first })
        return GrowthLine(items: growthChanges.map { change in
            let owner = change.path.flatMap { selection.folderIdByPath[$0] }.flatMap { owners[$0] }
            let known = owner.flatMap { $0.kind == .other ? nil : $0 }
            return GrowthLine.Item(
                id: known?.key ?? change.path ?? change.name, name: known?.displayName ?? change.name,
                grewBy: change.grewBy, isNew: change.isNew
            )
        })
    }
}
