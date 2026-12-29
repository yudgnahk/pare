import Foundation
@testable import PareCore

/// Answers `hdiutil info` with one list per call, the last one repeated, and records every command.
final class ScriptedHdiutil: BoundedCommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private let lists: [Data?]
    private let detachExitCode: Int32?
    private var recorded: [String] = []
    private var listings = 0

    /// A nil list or exit code is a call that failed or timed out.
    init(_ lists: [Data?], detachExitCode: Int32? = 0) {
        self.lists = lists
        self.detachExitCode = detachExitCode
    }

    var commands: [String] { lock.withLock { recorded } }

    func run(
        executable: URL, arguments: [String], exactEnvironment: [String: String]
    ) async -> (exitCode: Int32, stdout: Data)? {
        lock.withLock { () -> (exitCode: Int32, stdout: Data)? in
            recorded.append(([executable.path] + arguments).joined(separator: " "))
            guard arguments.first == "info" else { return detachExitCode.map { ($0, Data()) } }
            defer { listings += 1 }
            return lists[min(listings, lists.count - 1)].map { (0, $0) }
        }
    }
}

/// `hdiutil info -plist` output for invented images.
enum HdiutilFixture {
    static let path = "/Users/sample/Downloads/Example.dmg"
    static let volume = "/Volumes/Example Installer"

    static func list(_ images: [[String: Any]]) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["framework": "710.60.3", "images": images], format: .xml, options: 0
        )
    }

    /// One partitioned image with one mounted volume; `overrides` replaces top-level keys.
    static func image(
        path: String = HdiutilFixture.path, disk: String = "/dev/disk4", volume: String? = HdiutilFixture.volume, overrides: [String: Any] = [:]
    ) -> [String: Any] {
        var partition: [String: Any] = ["content-hint": "Apple_HFS", "dev-entry": disk + "s1"]
        partition["mount-point"] = volume
        let image: [String: Any] = [
            "image-path": path, "image-type": "read-only disk image", "image-encrypted": false, "writeable": false,
            "owner-uid": 501,
            "system-entities": [["content-hint": "GUID_partition_scheme", "dev-entry": disk], partition],
        ]
        return image.merging(overrides) { _, override in override }
    }
}
