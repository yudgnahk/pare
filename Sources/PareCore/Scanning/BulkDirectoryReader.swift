import Darwin
import Foundation

/// Lists one directory with `getattrlistbulk`: name, type, size and date of many children per system call,
/// without the URL object per file that `FileManager` creates.
final class BulkDirectoryReader {
    enum Kind { case directory, regularFile, other }

    /// Valid only inside the `read` callback; `name` points into the reader's buffer.
    struct Entry {
        let name: UnsafePointer<CChar>
        let kind: Kind
        /// All forks, as `URLResourceValues.totalFileAllocatedSize`; 0 for anything but a regular file.
        let allocatedBytes: Int64
        let modified: timespec
        /// Another volume is mounted here, or would be on first access.
        let isMountPoint: Bool
        /// A cloud folder whose list is not on this Mac yet: it takes no space here, and opening it waits for the network.
        let isDataless: Bool

        var nameString: String { String(cString: name) }
        var modificationDate: Date {
            BulkDirectoryReader.date(from: modified)
        }
    }

    enum Outcome {
        /// `hadErrors` when a child was left out: its attributes could not be read, or a file came without date or size.
        case finished(hadErrors: Bool)
        case unreadable
        case stopped
    }

    static func date(from time: timespec) -> Date {
        let whole = TimeInterval(time.tv_sec) - Date.timeIntervalBetween1970AndReferenceDate
        return Date(timeIntervalSinceReferenceDate: whole + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }

    private static let bufferBytes = 128 * 1024
    private static let mountFlags = UInt32(DIR_MNTSTATUS_MNTPOINT) | UInt32(DIR_MNTSTATUS_TRIGGER)
    private static let unsignedSize = MemoryLayout<UInt32>.size

    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferBytes, alignment: 16)
    private var request = attrlist()

    init() {
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(bitPattern: ATTR_CMN_ERROR)
            | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME)
            | attrgroup_t(ATTR_CMN_FLAGS)
        request.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        request.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE)
    }

    deinit { buffer.deallocate() }

    /// Calls `body` per child until it returns false. A directory that is itself a symlink is not followed.
    func read(path: UnsafePointer<CChar>, _ body: (Entry) -> Bool) -> Outcome {
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return .unreadable }
        defer { close(descriptor) }
        var hadErrors = false
        while true {
            let count = getattrlistbulk(descriptor, &request, buffer, Self.bufferBytes, 0)
            if count == 0 { return .finished(hadErrors: hadErrors) }
            guard count > 0 else {
                if errno == EINTR { continue }
                return .unreadable
            }
            var cursor = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                if let entry = Self.parse(cursor) {
                    guard body(entry) else { return .stopped }
                } else {
                    hadErrors = true
                }
                cursor += Int(cursor.loadUnaligned(as: UInt32.self))
            }
        }
    }

    /// Attributes are packed in bit order after the returned-attributes set; an absent one takes no space.
    /// Nil on a per-entry error, and for a file without date or size: a default would read as 1970 or as empty.
    static func parse(_ start: UnsafeRawPointer) -> Entry? {
        var cursor = start + unsignedSize
        let returned = cursor.loadUnaligned(as: attribute_set_t.self)
        cursor += MemoryLayout<attribute_set_t>.size
        if returned.commonattr & attrgroup_t(bitPattern: ATTR_CMN_ERROR) != 0 {
            guard cursor.loadUnaligned(as: UInt32.self) == 0 else { return nil }
            cursor += unsignedSize
        }
        guard returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 else { return nil }
        let reference = cursor.loadUnaligned(as: attrreference_t.self)
        let name = (cursor + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
        cursor += MemoryLayout<attrreference_t>.size
        guard returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 else { return nil }
        let kind = kind(of: cursor.loadUnaligned(as: UInt32.self))
        cursor += unsignedSize
        let hasDate = returned.commonattr & attrgroup_t(ATTR_CMN_MODTIME) != 0
        let hasSize = returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0
        guard kind != .regularFile || (hasDate && hasSize) else { return nil }
        var modified = timespec()
        if hasDate {
            modified = cursor.loadUnaligned(as: timespec.self)
            cursor += MemoryLayout<timespec>.size
        }
        var flags: UInt32 = 0
        if returned.commonattr & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
            flags = cursor.loadUnaligned(as: UInt32.self)
            cursor += unsignedSize
        }
        var isMountPoint = false
        if returned.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 {
            isMountPoint = cursor.loadUnaligned(as: UInt32.self) & mountFlags != 0
            cursor += unsignedSize
        }
        let allocated = kind == .regularFile ? cursor.loadUnaligned(as: off_t.self) : 0
        return Entry(
            name: name, kind: kind, allocatedBytes: allocated, modified: modified,
            isMountPoint: isMountPoint, isDataless: flags & UInt32(SF_DATALESS) != 0
        )
    }

    private static func kind(of type: UInt32) -> Kind {
        switch type {
        case VDIR.rawValue: return .directory
        case VREG.rawValue: return .regularFile
        default: return .other
        }
    }
}
