#if DEBUG
import Foundation
import PareCore

/// Possible only copies for the review tray and clean Review scenes.
extension SnapshotFixtures {
    private static let library = root + "/home/Library"
    private static let archive = library + "/Developer/Xcode/Archives/2026-01-01/Shop 01-01-26, 10.00.xcarchive"
    private static let backup = library + "/Application Support/MobileSync/Backup/00008110-000A"
    private static let encryptedBackup = library + "/Application Support/MobileSync/Backup/00008110-000B"
    private static let caches = library + "/Caches"

    static var onlyCopyReport: ScanReport {
        report(of: [
            finding(caches + "/com.spotify.client", .safe, .userCaches, reason: "Cache"),
            finding(caches + "/com.acme.Whisper", .safe, .userCaches, reason: "Cache"),
            finding(library + "/Developer/Xcode/DerivedData/my notes", .review, .developerBuildArtifacts, reason: "Unknown folder"),
            finding(archive, .review, .developerBuildArtifacts, reason: XcodeArchivesRule().reason),
            finding(
                backup, .review, .deviceBackups,
                reason: "Only complete backup of iPhone (26.1), 200d old. Back up again before deleting.",
                annotations: [.onlyDeviceBackup]),
            finding(
                encryptedBackup, .review, .deviceBackups,
                reason: "iPad (26.1) — encrypted backup from 1 Jan 2026. "
                    + "Newer ones aren't encrypted: no saved passwords or Health data.",
                annotations: [.onlyEncryptedDeviceBackup]),
        ])
    }

    /// `Library` leaves all four out; two of them are then added on their own.
    static var trayEntries: [DiskEntry] {
        [library, archive, encryptedBackup].map { path in
            let url = URL(fileURLWithPath: path)
            return DiskEntry(
                id: path, url: url, name: url.lastPathComponent, isDirectory: true, isPackage: false,
                sizeBytes: 1_000_000_000, itemCount: 1, modified: nil, kind: .folder)
        }
    }

    private static func finding(
        _ path: String, _ risk: RiskLevel, _ category: ScanCategory, reason: String, annotations: [FindingAnnotation] = []
    ) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: reason, path: path, sizeBytes: 1_000_000_000,
            lastUsed: nil, confidence: 1, annotations: annotations)
    }
}
#endif
