import Foundation

/// What one backup's own `Info.plist` says about it.
public struct DeviceBackup: Sendable, Equatable {
    public let url: URL
    public let deviceName: String
    public let osVersion: String
    public let serialNumber: String
    public let lastBackup: Date
}

/// Why a device backup stays.
public enum DeviceBackupRefusal: Sendable, Equatable {
    case notOneBackup
    case infoUnreadable
    case newestOfDevice
    case tooRecent
    case onlyBackupTooRecent
    /// Backed up again since the scan; Finder updates the same folder.
    case changedSinceScan
    /// The newer backup the row was compared with is gone.
    case onlyBackupSinceScan

    public var reason: String {
        switch self {
        case .notOneBackup: return "not a single device backup"
        case .infoUnreadable: return "its device or backup date can't be read"
        case .newestOfDevice: return "it is this device's newest backup"
        case .tooRecent:
            return "this backup is less than \(Self.days(ScanPolicy.deviceBackupStaleAgeSeconds)) days old"
        case .onlyBackupTooRecent:
            return "it is this device's only backup and less than "
                + "\(Self.days(ScanPolicy.deviceBackupSingleStaleAgeSeconds)) days old"
        case .changedSinceScan: return "the device was backed up again after the scan"
        case .onlyBackupSinceScan: return "it is now this device's only backup; scan again to review it"
        }
    }

    private static func days(_ seconds: TimeInterval) -> Int { Int(seconds / (24 * 60 * 60)) }
}

public enum DeviceBackupDecision: Sendable, Equatable {
    /// `isOnlyBackup`: nothing newer or older of this device is left once it goes.
    case offered(isOnlyBackup: Bool)
    case kept(DeviceBackupRefusal)
}

// MARK: - Finder backups of iPhones and iPads

extension ScanPolicy {

    private static let deviceBackupRootComponents = ["library", "application support", "mobilesync", "backup"]

    /// True for one device's backup folder in `home`; never for the folder that holds them all, or anything inside one.
    public static func isDeviceBackupFolder(
        _ url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        lowercasedComponents(of: url, below: home).map { $0.dropLast().elementsEqual(deviceBackupRootComponents) } ?? false
    }

    /// Anything at or under a `MobileSync`, in any home (the marker also matches `Backup-old`): cleanup admits it only
    /// through `deviceBackupRefusal`.
    public static func isDeviceBackupGuardedPath(_ url: URL) -> Bool {
        let components = canonicalPathURL(url).pathComponents.map { $0.lowercased() }
        return components.indices.contains { components[$0...].starts(with: deviceBackupRootComponents.dropLast()) }
    }

    /// Nil without a readable serial number and backup date: folder dates say nothing about the backup inside.
    public static func deviceBackup(at url: URL) -> DeviceBackup? {
        guard let data = try? Data(contentsOf: url.appending(path: "Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let serial = plist["Serial Number"] as? String, !serial.isEmpty,
              let lastBackup = plist["Last Backup Date"] as? Date else { return nil }
        return DeviceBackup(
            url: url,
            deviceName: plist["Display Name"] as? String ?? url.lastPathComponent,
            osVersion: plist["Product Version"] as? String ?? "Unknown",
            serialNumber: serial,
            lastBackup: lastBackup
        )
    }

    /// Every readable backup directly in `root`; an unreadable one is left out, so it never counts as a newer copy.
    public static func deviceBackups(in root: URL) -> [DeviceBackup] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return folders
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap(deviceBackup(at:))
    }

    /// The one decision scan and cleanup share. `all` holds every backup in the folder, `backup` included.
    public static func deviceBackupDecision(
        for backup: DeviceBackup, among all: [DeviceBackup], now: Date
    ) -> DeviceBackupDecision {
        let sameDevice = all.filter { $0.serialNumber == backup.serialNumber }
        let age = now.timeIntervalSince(backup.lastBackup)
        guard sameDevice.count > 1 else {
            return age >= deviceBackupSingleStaleAgeSeconds ? .offered(isOnlyBackup: true) : .kept(.onlyBackupTooRecent)
        }
        guard sameDevice.contains(where: { $0.lastBackup > backup.lastBackup }) else { return .kept(.newestOfDevice) }
        return age >= deviceBackupStaleAgeSeconds ? .offered(isOnlyBackup: false) : .kept(.tooRecent)
    }

    /// Nil when the backup on disk is still the one `finding` described and the decision still offers it.
    public static func deviceBackupRefusal(
        for finding: ScanFinding,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date
    ) -> DeviceBackupRefusal? {
        let url = URL(fileURLWithPath: finding.path)
        guard isDeviceBackupFolder(url, home: home) else { return .notOneBackup }
        guard let backup = deviceBackup(at: url) else { return .infoUnreadable }
        guard finding.lastUsed == backup.lastBackup else { return .changedSinceScan }
        let others = deviceBackups(in: url.deletingLastPathComponent())
            .filter { $0.url.lastPathComponent.lowercased() != url.lastPathComponent.lowercased() }
        switch deviceBackupDecision(for: backup, among: others + [backup], now: now) {
        case .kept(let refusal):
            return refusal
        case .offered(let isOnlyBackup):
            // The user ticked a row that promised a newer backup.
            return isOnlyBackup && !finding.annotations.contains(.onlyDeviceBackup) ? .onlyBackupSinceScan : nil
        }
    }
}
