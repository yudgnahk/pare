import Foundation

public enum DiskImageListError: Error, LocalizedError, Equatable {
    case unreadable

    public var errorDescription: String? { "Pare can't read the open disk images." }
}

/// One attached image as `hdiutil info -plist` reports it, whoever opened it.
struct AttachedDiskImage: Sendable, Equatable {
    struct Entity: Sendable, Equatable {
        let device: String
        let content: String
        let mountPoint: String?
    }

    let path: String
    let type: String
    let isWritable: Bool
    let isEncrypted: Bool
    let ownerID: Int?
    let entities: [Entity]

    /// `hdiutil` lists an APFS container as a second whole disk; its content hint starts like this.
    private static let apfsContainer = "EF57347C-"

    var mountPoints: [String] { entities.compactMap(\.mountPoint).sorted() }

    /// The image's own `/dev/disk<N>`; nil unless there is exactly one.
    var wholeDisk: String? {
        let disks = entities.filter {
            MaintenanceCommand.detach($0.device) != nil && !$0.content.uppercased().hasPrefix(Self.apfsContainer)
        }
        return disks.count == 1 ? disks[0].device : nil
    }

    /// Anything but a readable list throws, so a broken answer never reads as "no images".
    static func parse(_ data: Data) throws -> [AttachedDiskImage] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = plist["images"] as? [[String: Any]] else { throw DiskImageListError.unreadable }
        return images.map(Self.init)
    }

    private init(_ image: [String: Any]) {
        path = image["image-path"] as? String ?? ""
        type = image["image-type"] as? String ?? ""
        isWritable = image["writeable"] as? Bool ?? true
        isEncrypted = image["image-encrypted"] as? Bool ?? false
        ownerID = image["owner-uid"] as? Int
        entities = (image["system-entities"] as? [[String: Any]] ?? []).map {
            Entity(
                device: $0["dev-entry"] as? String ?? "", content: $0["content-hint"] as? String ?? "",
                mountPoint: $0["mount-point"] as? String
            )
        }
    }
}
