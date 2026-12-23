import Foundation

/// Detects old iPhone/iPad backups stored locally by Finder (or iTunes) in
/// `~/Library/Application Support/MobileSync/Backup/`.
///
/// Which backups are offered is `ScanPolicy.deviceBackupDecision`, which `CleanupEngine` applies again.
/// A backup without a readable device and date is not offered, nor is an unfinished one without a newer complete one.
public struct MobileSyncBackupsRule: ScanRule {
    public let id = "mobile-sync-backups"
    public let title = "iOS / iPadOS Device Backups"
    public let reason = "Old or stale device backup taking significant disk space"
    public let category: ScanCategory = .deviceBackups
    public let riskLevel: RiskLevel = .review
    public let confidence: Double = 0.90

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let backupRoot = environment.homeDirectory.appending(path: "Library/Application Support/MobileSync/Backup")
        let backups = ScanPolicy.deviceBackups(in: backupRoot)
        let now = Date()
        return backups.compactMap { backup in
            guard case .offered(let offer) = ScanPolicy.deviceBackupDecision(for: backup, among: backups, now: now)
            else { return nil }
            return ScanFinding(
                category: category,
                riskLevel: riskLevel,
                reason: Self.reasonText(for: backup, offer: offer, now: now),
                path: backup.url.path,
                sizeBytes: environment.sizeIndex.directorySize(url: backup.url),
                lastUsed: backup.lastBackup,
                confidence: confidence,
                annotations: offer.annotation.map { [$0] } ?? []
            )
        }
    }

    // MARK: - Helpers

    private static func reasonText(for backup: DeviceBackup, offer: DeviceBackupOffer, now: Date) -> String {
        let device = "\(backup.deviceName) (\(backup.osVersion))"
        switch offer {
        case .newerCompleteBackupStays:
            return "\(device) — backup from \(formatDate(backup.lastBackup))"
        case .onlyUnencryptedBackupsStay:
            return "\(device) — encrypted backup from \(formatDate(backup.lastBackup)). "
                + "Newer ones aren't encrypted: no saved passwords or Health data."
        case .noCompleteBackupStays:
            let age = formatAge(from: backup.lastBackup, now: now)
            return "Only complete backup of \(device), \(age) old. Back up again before deleting."
        }
    }

    private static func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private static func formatAge(from date: Date, now: Date) -> String {
        let days = Int(now.timeIntervalSince(date) / (24 * 60 * 60))
        if days > 365 {
            return "\(days / 365)y \(days % 365)d"
        }
        return "\(days)d"
    }
}
