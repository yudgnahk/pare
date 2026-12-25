import Foundation

/// Old local iPhone and iPad backups, chosen by `ScanPolicy.deviceBackupDecision`, which the engine applies again.
public struct MobileSyncBackupsRule: ScanRule {
    public let id = "mobile-sync-backups"
    public let title = "iOS / iPadOS Device Backups"
    public let reason = "Old or stale device backup taking significant disk space"
    public let category: ScanCategory = .deviceBackups
    public let riskLevel: RiskLevel = .review
    public let confidence: Double = 0.90

    private let list: KnownFolderAccess.Lister

    /// `list` is injected so tests can deny a folder without touching permissions.
    public init(list: @escaping KnownFolderAccess.Lister = KnownFolderAccess.fileSystemLister) {
        self.list = list
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        ScanRuleResult(
            findings: await customScan(environment: environment) ?? [],
            unreadablePaths: KnownFolderAccess.deniedPaths(among: [Self.backupRoot(environment)], list: list)
        )
    }

    private static func backupRoot(_ environment: ScanEnvironment) -> URL {
        environment.homeDirectory.appending(path: "Library/Application Support/MobileSync/Backup")
    }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let backupRoot = Self.backupRoot(environment)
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
        let days = Int(now.timeIntervalSince(date) / .day)
        if days > 365 {
            return "\(days / 365)y \(days % 365)d"
        }
        return "\(days)d"
    }
}
