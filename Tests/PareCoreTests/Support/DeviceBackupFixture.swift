import Foundation

/// Writes a device folder as Finder leaves it: four property and index files, and hashed files in two-letter folders.
enum DeviceBackupFixture {

    static func infoData(
        serial: String?, lastBackup: Date?, name: String = "Phone", osVersion: String = "17.0"
    ) throws -> Data {
        var info: [String: Any] = ["Device Name": name, "Display Name": name, "Product Version": osVersion]
        info["Serial Number"] = serial
        info["Last Backup Date"] = lastBackup
        return try data(info)
    }

    static func write(
        to folder: URL, serial: String?, lastBackup: Date?, name: String = "Phone", osVersion: String = "17.0",
        isEncrypted: Bool = false
    ) throws {
        let shard = folder.appending(path: "3d")
        try FileManager.default.createDirectory(at: shard, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 4096)
            .write(to: shard.appending(path: "3d0d7e5fb2ce288813306e4d4636395e047a3d28"))
        try Data("SQLite format 3\0".utf8).write(to: folder.appending(path: "Manifest.db"))
        try infoData(serial: serial, lastBackup: lastBackup, name: name, osVersion: osVersion)
            .write(to: folder.appending(path: "Info.plist"))
        try data(["IsEncrypted": isEncrypted, "Version": "10.0", "WasPasscodeSet": true] as [String: Any])
            .write(to: folder.appending(path: "Manifest.plist"))
        try writeStatus(to: folder, started: lastBackup)
    }

    static func writeStatus(to folder: URL, state: String? = "finished", started: Date?) throws {
        var status: [String: Any] = ["BackupState": "new", "IsFullBackup": false, "UUID": UUID().uuidString, "Version": "3.3"]
        status["SnapshotState"] = state
        status["Date"] = started
        try data(status).write(to: folder.appending(path: "Status.plist"))
    }

    private static func data(_ plist: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    }
}
