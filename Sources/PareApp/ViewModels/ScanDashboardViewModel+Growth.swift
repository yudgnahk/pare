import Foundation
import PareCore

// MARK: - Growth since the last scan

extension ScanDashboardViewModel {
    /// Compares with the last complete snapshot, saves this scan's, and returns the top growth as one line.
    nonisolated static func recordGrowth(report: ScanReport, store: GrowthSnapshotStore) -> String? {
        let current = GrowthSnapshot(report: report)
        let previous = store.latestComplete()
        do {
            try store.save(current)
        } catch {
            NSLog("Saving growth snapshot failed: \(error.localizedDescription)")
        }
        guard let previous else { return nil }
        let delta = GrowthDelta.compute(previous: previous, current: current)
        let pathNames = Dictionary(
            report.findings.map { (GrowthSnapshot.key($0.path), URL(fileURLWithPath: $0.path).lastPathComponent) },
            uniquingKeysWith: { first, _ in first }
        )
        let top = (delta.paths.isEmpty ? delta.categories : delta.paths).prefix(5).map { entry in
            let size = ScanReportPresenter.formatBytes(entry.grewBy)
            return "\(pathNames[entry.key] ?? entry.key) " + (entry.isNew ? "new \(size)" : "+\(size)")
        }
        return top.isEmpty ? nil : "Grew since last scan: " + top.joined(separator: ", ")
    }
}
