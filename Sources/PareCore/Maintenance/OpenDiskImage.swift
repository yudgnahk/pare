import Foundation

/// A disk image the user opened and that is still mounted.
public struct OpenDiskImage: Identifiable, Sendable, Equatable {
    public let path: String
    /// The whole disk, `/dev/disk<N>`.
    public let device: String
    public let mountPoints: [String]
    public let isWritable: Bool

    public var id: String { "\(device) \(path)" }
    public var fileName: String { URL(fileURLWithPath: path).lastPathComponent }

    /// The volume as Finder's sidebar names it; several are joined.
    public var name: String {
        mountPoints.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
    }

    public var ejectCommand: String { MaintenanceCommand.detach(device)?.text ?? "" }

    public init(path: String, device: String, mountPoints: [String], isWritable: Bool) {
        self.path = path
        self.device = device
        self.mountPoints = mountPoints
        self.isWritable = isWritable
    }
}

/// Why an image can't be ejected now.
public enum DiskImageHold: Sendable, Equatable {
    case inUse(by: String?)
    /// No list of open files or running programs.
    case unverified
}

public struct DiskImageStatus: Identifiable, Sendable, Equatable {
    public let image: OpenDiskImage
    /// Nil when nothing on the volume is open.
    public let hold: DiskImageHold?

    public var id: String { image.id }

    public init(image: OpenDiskImage, hold: DiskImageHold?) {
        self.image = image
        self.hold = hold
    }
}

/// Tells images the user opened from those macOS and other tools mount; when unsure, an image is left out.
struct DiskImageFilter: Sendable {
    private static let fileTypes: Set<String> = ["dmg", "iso"]
    /// Tools and installers unpack into the temporary folders.
    private static let toolFolders = ["/System", "/Library", "/private/var", "/private/tmp"]
    private static let trashName = ".Trash"

    let home: URL
    let userID: Int
    /// Mount points Finder shows; an updater's own mount is hidden.
    let visibleVolumes: Set<String>

    func openImage(from image: AttachedDiskImage) -> OpenDiskImage? {
        guard isUserFile(image.path), !image.isEncrypted, !image.type.lowercased().contains("sparse"),
              image.ownerID == nil || image.ownerID == userID,
              let device = image.wholeDisk,
              !image.mountPoints.isEmpty, image.mountPoints.allSatisfy(isUserVolume) else { return nil }
        return OpenDiskImage(
            path: image.path, device: device, mountPoints: image.mountPoints, isWritable: image.isWritable
        )
    }

    private func isUserFile(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard path.hasPrefix("/"), Self.fileTypes.contains(url.pathExtension.lowercased()) else { return false }
        let folders = url.standardizedFileURL.pathComponents.dropLast()
        guard !folders.contains(where: Self.isBundleOrHidden) else { return false }
        let key = ScanPolicy.canonicalPathKey(path)
        return !(Self.toolFolders + [home.appending(path: "Library").path]).contains {
            ScanPolicy.isEqualToOrDescendant(path: key, rootPath: ScanPolicy.canonicalPathKey($0))
        }
    }

    private static func isBundleOrHidden(_ folder: String) -> Bool {
        folder.lowercased().hasSuffix(".app") || (folder.hasPrefix(".") && folder != trashName)
    }

    private func isUserVolume(_ mountPoint: String) -> Bool {
        let parts = mountPoint.split(separator: "/")
        return mountPoint.hasPrefix("/Volumes/") && parts.count == 2 && !parts[1].hasPrefix(".")
            && visibleVolumes.contains(mountPoint)
    }
}
