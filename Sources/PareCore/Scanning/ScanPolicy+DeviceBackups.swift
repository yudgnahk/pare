import Darwin
import Foundation

/// What one backup's own files say about it.
public struct DeviceBackup: Sendable, Equatable {
    public let url: URL
    public let deviceName: String
    public let osVersion: String
    public let serialNumber: String
    /// From `Info.plist`, which is written before any data moves, so it says nothing about completion.
    public let lastBackup: Date
    /// When the last completed run started; nil unless the backup's own files say it finished.
    public let finishedRun: Date?
    /// From `Manifest.plist`; nil when it can't be read.
    public let isEncrypted: Bool?
}

/// What stays of a device once an offered backup goes.
public enum DeviceBackupOffer: Sendable, Equatable {
    case newerCompleteBackupStays
    /// Only encrypted backups hold saved passwords and Health data, and every newer one is unencrypted.
    case onlyUnencryptedBackupsStay
    case noCompleteBackupStays

    /// What the row must have told the user before cleanup may take the backup.
    public var annotation: FindingAnnotation? {
        switch self {
        case .newerCompleteBackupStays: return nil
        case .onlyUnencryptedBackupsStay: return .onlyEncryptedDeviceBackup
        case .noCompleteBackupStays: return .onlyDeviceBackup
        }
    }
}

/// Why a device backup stays.
public enum DeviceBackupRefusal: Sendable, Equatable {
    case notOneBackup
    case infoUnreadable
    /// Stopped half-way or still running; it can hold the only usable data, so it goes only when a newer one is complete.
    case unfinished
    case newestOfDevice
    case tooRecent
    case onlyBackupTooRecent
    /// Backed up again since the scan; Finder updates the same folder.
    case changedSinceScan
    /// The newer backup the row was compared with is gone.
    case onlyBackupSinceScan
    case onlyEncryptedBackupSinceScan

    public var reason: String {
        switch self {
        case .notOneBackup: return "not a single device backup"
        case .infoUnreadable: return "its device or backup date can't be read"
        case .unfinished: return "it is not a finished backup, and this device has no newer finished one"
        case .newestOfDevice: return "it is this device's newest backup"
        case .tooRecent:
            return "this backup is less than \(Self.days(ScanPolicy.deviceBackupStaleAgeSeconds)) days old"
        case .onlyBackupTooRecent:
            return "it is this device's only complete backup and less than "
                + "\(Self.days(ScanPolicy.deviceBackupSingleStaleAgeSeconds)) days old"
        case .changedSinceScan: return "the device was backed up again after the scan"
        case .onlyBackupSinceScan: return "it is now this device's only complete backup; scan again to review it"
        case .onlyEncryptedBackupSinceScan:
            return "it is now this device's only encrypted backup; scan again to review it"
        }
    }

    private static func days(_ seconds: TimeInterval) -> Int { Int(seconds / (24 * 60 * 60)) }
}

public enum DeviceBackupDecision: Sendable, Equatable {
    case offered(DeviceBackupOffer)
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
        guard let plist = propertyList(at: url.appending(path: "Info.plist")),
              let serial = plist["Serial Number"] as? String, !serial.isEmpty,
              let lastBackup = plist["Last Backup Date"] as? Date else { return nil }
        return DeviceBackup(
            url: url,
            deviceName: plist["Display Name"] as? String ?? url.lastPathComponent,
            osVersion: plist["Product Version"] as? String ?? "Unknown",
            serialNumber: serial,
            lastBackup: lastBackup,
            finishedRun: finishedBackupRun(in: url),
            isEncrypted: propertyList(at: url.appending(path: "Manifest.plist"))?["IsEncrypted"] as? Bool
        )
    }

    private static let finishedSnapshotState = "finished"
    /// `Manifest.mbdb` is the index of iOS 9 and earlier.
    private static let deviceBackupIndexNames = ["Manifest.db", "Manifest.mbdb"]
    /// The device keeps new files in it during a run and removes it at the very end.
    private static let deviceBackupStagingFolderName = "Snapshot"

    /// The state alone is not enough: some tools write `finished` before any file arrives.
    private static func finishedBackupRun(in url: URL) -> Date? {
        guard let status = propertyList(at: url.appending(path: "Status.plist")),
              status["SnapshotState"] as? String == finishedSnapshotState,
              let started = status["Date"] as? Date,
              propertyList(at: url.appending(path: "Manifest.plist")) != nil,
              deviceBackupIndexNames.contains(where: { isFileWithContent(url.appending(path: $0)) }),
              isMissing(url.appending(path: deviceBackupStagingFolderName)) else { return nil }
        return started
    }

    private static func propertyList(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    private static func isFileWithContent(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        return values?.isRegularFile == true && (values?.fileSize ?? 0) > 0
    }

    private static func isMissing(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) != 0 && errno == ENOENT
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
        let finishedOthers = all.filter {
            $0.serialNumber == backup.serialNumber && $0.url != backup.url && $0.finishedRun != nil
        }
        let age = now.timeIntervalSince(backup.lastBackup)
        let newer = finishedOthers.filter { isNewerCompleteBackup($0, than: backup) }
        if !newer.isEmpty {
            let losesEncrypted = backup.isEncrypted == true && !newer.contains { $0.isEncrypted == true }
            let offer: DeviceBackupOffer = losesEncrypted ? .onlyUnencryptedBackupsStay : .newerCompleteBackupStays
            return age >= deviceBackupStaleAgeSeconds ? .offered(offer) : .kept(.tooRecent)
        }
        guard backup.finishedRun != nil else { return .kept(.unfinished) }
        guard finishedOthers.isEmpty else { return .kept(.newestOfDevice) }
        return age >= deviceBackupSingleStaleAgeSeconds ? .offered(.noCompleteBackupStays) : .kept(.onlyBackupTooRecent)
    }

    /// Both dates must be later: a failed run updates `Info.plist` and leaves the state of the run before it.
    private static func isNewerCompleteBackup(_ other: DeviceBackup, than backup: DeviceBackup) -> Bool {
        guard let finishedRun = other.finishedRun else { return false }
        return min(finishedRun, other.lastBackup) > backup.lastBackup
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
        case .offered(let offer):
            // The user may have ticked a row that promised more would stay.
            guard let needed = offer.annotation, !finding.annotations.contains(needed) else { return nil }
            return offer == .noCompleteBackupStays ? .onlyBackupSinceScan : .onlyEncryptedBackupSinceScan
        }
    }
}
