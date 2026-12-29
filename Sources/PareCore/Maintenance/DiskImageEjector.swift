import Darwin
import Foundation

public enum DiskImageEjectOutcome: Sendable, Equatable {
    /// The image is no longer attached.
    case ejected
    case held(DiskImageHold)
    /// Another image or volume took its place since it was listed; nothing was run.
    case changed
    case failed
    /// The list could not be read, so nobody knows what is attached.
    case unknown
}

/// Lists the disk images the user left open and ejects one, never by force and never touching the image file.
public struct DiskImageEjector: Sendable {
    public static let listLimit: TimeInterval = 10
    /// A writable image is written out first.
    public static let detachLimit: TimeInterval = 60

    private let reader: any BoundedCommandRunning
    private let detacher: any BoundedCommandRunning
    private let openFiles: any OpenFileSnapshotProviding
    private let runningExecutables: any RunningExecutablesProviding
    private let visibleVolumes: @Sendable () -> Set<String>
    private let home: URL
    private let userID: Int
    private let environment: [String: String]

    public init(
        reader: any BoundedCommandRunning = ToolCommandRunner(timeoutSeconds: DiskImageEjector.listLimit),
        detacher: any BoundedCommandRunning = ToolCommandRunner(timeoutSeconds: DiskImageEjector.detachLimit),
        openFiles: any OpenFileSnapshotProviding = LsofOpenFileSnapshotProvider(),
        runningExecutables: any RunningExecutablesProviding = LibprocRunningExecutablesProvider(),
        visibleVolumes: @escaping @Sendable () -> Set<String> = { DiskImageEjector.systemVisibleVolumes() },
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        userID: Int = Int(getuid()),
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.reader = reader
        self.detacher = detacher
        self.openFiles = openFiles
        self.runningExecutables = runningExecutables
        self.visibleVolumes = visibleVolumes
        self.home = home
        self.userID = userID
        environment = ToolSpawnEnvironment.sanitized(baseEnvironment)
    }

    /// Empty when the mount table can't be read, which leaves every image out.
    public static func systemVisibleVolumes() -> Set<String> {
        let volumes = PermanentCacheDeletion.mountedVolumes() ?? []
        return Set(volumes.filter { $0.flags & UInt32(MNT_DONTBROWSE) == 0 }.map(\.path))
    }

    // MARK: - List

    public func openImages() async throws -> [DiskImageStatus] {
        let images = userImages(in: try await attachedImages())
        guard !images.isEmpty else { return [] }
        let files = await openFiles.snapshot()
        let programs = await runningExecutables.runningExecutablePaths()
        return images
            .map { DiskImageStatus(image: $0, hold: Self.hold(on: $0, files: files, programs: programs)) }
            .sorted { $0.image.name.localizedStandardCompare($1.image.name) == .orderedAscending }
    }

    // MARK: - Eject

    public func eject(_ image: OpenDiskImage) async -> DiskImageEjectOutcome {
        guard let command = MaintenanceCommand.detach(image.device) else { return .failed }
        if let hold = await currentHold(on: image) { return .held(hold) }
        // Last, so as little as possible can change between this check and the command.
        guard let before = try? await attachedImages() else { return .unknown }
        guard Self.isAttached(image, in: before) else { return .ejected }
        guard userImages(in: before).contains(image) else { return .changed }

        let result = await run(command, with: detacher)
        guard let after = try? await attachedImages() else { return .unknown }
        guard Self.isAttached(image, in: after) else { return .ejected }
        if case .inUse(let program)? = await currentHold(on: image) { return .held(.inUse(by: program)) }
        return result?.exitCode == EBUSY ? .held(.inUse(by: nil)) : .failed
    }

    // MARK: - Checks

    private func currentHold(on image: OpenDiskImage) async -> DiskImageHold? {
        let files = await openFiles.snapshot()
        return Self.hold(on: image, files: files, programs: await runningExecutables.runningExecutablePaths())
    }

    private static func hold(on image: OpenDiskImage, files: OpenFileSnapshot?, programs: [String]?) -> DiskImageHold? {
        for volume in image.mountPoints {
            if let program = programs?.first(where: { ScanPolicy.isEqualToOrDescendant(path: $0, rootPath: volume) }) {
                return .inUse(by: programName(ofExecutable: program))
            }
            if let holder = files?.holder(atOrUnder: volume) { return .inUse(by: programName(ofHolder: holder)) }
        }
        return files == nil || programs == nil ? .unverified : nil
    }

    private static func programName(ofExecutable path: String) -> String {
        let parts = URL(fileURLWithPath: path).pathComponents
        let app = parts.first { $0.lowercased().hasSuffix(".app") }.map { String($0.dropLast(4)) }
        return app ?? parts.last ?? path
    }

    /// `Preview (pid 12)` → `Preview`; nil when `lsof` gave no name.
    private static func programName(ofHolder holder: String) -> String? {
        let name = LsofFieldName.unescaped(holder.components(separatedBy: " (pid ")[0])
        return name == OpenFileSnapshot.unnamedHolder ? nil : name
    }

    /// By path or by device, so a half-detached image still counts.
    private static func isAttached(_ image: OpenDiskImage, in attached: [AttachedDiskImage]) -> Bool {
        attached.contains { other in
            other.path == image.path || other.entities.contains { $0.device == image.device }
        }
    }

    // MARK: - Commands

    private func userImages(in attached: [AttachedDiskImage]) -> [OpenDiskImage] {
        guard !attached.isEmpty else { return [] }
        let filter = DiskImageFilter(home: home, userID: userID, visibleVolumes: visibleVolumes())
        return attached.compactMap(filter.openImage)
    }

    private func attachedImages() async throws -> [AttachedDiskImage] {
        guard let result = await run(.listDiskImages, with: reader), result.exitCode == 0 else {
            throw DiskImageListError.unreadable
        }
        return try AttachedDiskImage.parse(result.stdout)
    }

    private func run(
        _ command: MaintenanceCommand, with runner: any BoundedCommandRunning
    ) async -> (exitCode: Int32, stdout: Data)? {
        await runner.run(
            executable: URL(fileURLWithPath: command.executable), arguments: command.arguments,
            exactEnvironment: environment
        )
    }
}
