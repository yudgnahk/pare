import Darwin
import Foundation

/// Why Pare does not take a command of a removed app.
public enum LeftoverCommandHold: Sendable, Equatable {
    /// The folder belongs to someone else, mostly root, or does not let the user change it.
    case notYours
    case excluded
    case exclusionsUnreadable
}

/// One row of the list: the command, whether Pare may take it, and which link was looked at.
public struct LeftoverCommandStatus: Identifiable, Sendable, Equatable {
    public let command: LeftoverCommand
    public let hold: LeftoverCommandHold?
    /// Nil never matches a link on disk, so such a row cannot be removed.
    let link: LeftoverLink?

    public var id: LeftoverCommand.ID { command.id }

    /// Only for the user to run, and only where Pare itself may not.
    public var terminalCommand: String? { hold == .notYours ? command.terminalRemoval : nil }

    public init(command: LeftoverCommand, hold: LeftoverCommandHold?) {
        self.init(command: command, hold: hold, link: nil)
    }

    init(command: LeftoverCommand, hold: LeftoverCommandHold?, link: LeftoverLink?) {
        self.command = command
        self.hold = hold
        self.link = link
    }
}

public enum LeftoverCommandOutcome: Sendable, Equatable {
    case trashed
    case held(LeftoverCommandHold)
    /// The link, its target or its folder is not what the list showed; it was left alone or put back.
    case changed
    case gone
    case failed
    /// No undo record, so the link stayed or was put back.
    case notRecorded
    /// Something else took the link's place during the move and could not be put back; History has it.
    case otherItemTrashed
    /// The link moved, then the record failed, and something new at the old path kept it from going back.
    case trashedWithoutRecord
}

/// A link itself, never what it leads to.
struct LeftoverLink: Sendable, Equatable {
    /// With the folder's own links resolved.
    let path: String
    let device: dev_t
    let ownerID: uid_t
    let identity: TrashedItemIdentity

    var folder: String { (path as NSString).deletingLastPathComponent }

    /// Nil unless a symbolic link is there, in a folder reached without a cloud-only one.
    init?(of command: LeftoverCommand) {
        let listed = (command.linkPath as NSString).deletingLastPathComponent
        guard case .exists(let folder) = PathWalk.follow(listed).end else { return nil }
        let path = folder + "/" + command.name
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK,
              let identity = TrashedItemIdentity(path: path) else { return nil }
        self.path = path
        device = info.st_dev
        ownerID = info.st_uid
        self.identity = identity
    }
}

extension LeftoverCommand {
    /// `sudo rm` for the link; nil when the path holds characters a terminal would not show or would act on.
    var terminalRemoval: String? {
        let isPlain = linkPath.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .unassigned, .privateUse: return false
            default: return !scalar.properties.isDefaultIgnorableCodePoint
            }
        }
        guard isPlain, linkPath.hasPrefix("/") else { return nil }
        return "sudo rm '" + linkPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
