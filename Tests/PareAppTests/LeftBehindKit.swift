import Foundation
import PareCore
@testable import PareApp

/// "Left behind" models that read only what a test scripted.
@MainActor
enum LeftBehindKit {
    nonisolated static let volume = "/Volumes/Example Installer"
    nonisolated static let detach = "/usr/bin/hdiutil detach /dev/disk4"

    /// Without `commands` no command folder is read and nothing can move.
    static func model(
        _ hdiutil: HdiutilStub, openPath: String? = nil, commands: LeftoverCommandRemover? = nil
    ) -> LeftBehindViewModel {
        LeftBehindViewModel(
            ejector: DiskImageEjector(
                reader: hdiutil, detacher: hdiutil, openFiles: OpenFiles(path: openPath), runningExecutables: OnlyLaunchd(),
                visibleVolumes: { [LeftBehindKit.volume] }, home: URL(fileURLWithPath: "/Users/sample"), userID: 501,
                baseEnvironment: [:]
            ),
            remover: commands ?? noCommands()
        )
    }

    private static func noCommands() -> LeftoverCommandRemover {
        LeftoverCommandRemover(
            finder: LeftoverCommandFinder(
                environment: ScanEnvironment(
                    homeDirectory: URL(fileURLWithPath: "/nonexistent/pare-home"), systemApplicationDirectories: [],
                    systemCommandDirectories: []
                ),
                isOnStartupDisk: { _ in true }
            ),
            store: CleanupTransactionStore(directory: URL(fileURLWithPath: "/nonexistent/pare-records")),
            exclusionsProvider: { .empty }, trashItem: { _ in throw CocoaError(.featureUnsupported) }
        )
    }

    /// No image, no command, and no real tool behind it.
    static func quiet() -> LeftBehindViewModel { model(HdiutilStub(isAttached: false)) }

    private struct OpenFiles: OpenFileSnapshotProviding {
        let path: String?

        func snapshot() async -> OpenFileSnapshot? {
            OpenFileSnapshot(lsofFieldOutput: "p12\ncPreview\nn\(path ?? "/nonexistent/pare-fixture")\n")
        }
    }

    private struct OnlyLaunchd: RunningExecutablesProviding {
        func runningExecutablePaths() async -> [String]? { ["/sbin/launchd"] }
    }
}

/// One image that a successful detach removes from the list.
final class HdiutilStub: BoundedCommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private let detachExitCode: Int32
    private var isAttached: Bool
    private var recorded: [String] = []

    init(isAttached: Bool = true, detachExitCode: Int32 = 0) {
        self.isAttached = isAttached
        self.detachExitCode = detachExitCode
    }

    var commands: [String] { lock.withLock { recorded } }

    func run(
        executable: URL, arguments: [String], exactEnvironment: [String: String]
    ) async -> (exitCode: Int32, stdout: Data)? {
        lock.withLock { () -> (exitCode: Int32, stdout: Data)? in
            recorded.append(([executable.path] + arguments).joined(separator: " "))
            guard arguments.first == "info" else {
                if detachExitCode == 0 { isAttached = false }
                return (detachExitCode, Data())
            }
            return Self.list(isAttached ? [Self.image] : []).map { (0, $0) }
        }
    }

    private static var image: [String: Any] {
        [
            "image-path": "/Users/sample/Downloads/Example.dmg", "image-type": "read-only disk image",
            "image-encrypted": false, "writeable": false, "owner-uid": 501,
            "system-entities": [
                ["content-hint": "GUID_partition_scheme", "dev-entry": "/dev/disk4"],
                ["content-hint": "Apple_HFS", "dev-entry": "/dev/disk4s1", "mount-point": LeftBehindKit.volume],
            ],
        ]
    }

    private static func list(_ images: [[String: Any]]) -> Data? {
        try? PropertyListSerialization.data(fromPropertyList: ["images": images], format: .xml, options: 0)
    }
}
