import PareCore

/// Every sentence of the "Left behind" lists.
enum LeftBehindText {
    static let heading = "Left behind"
    static let images = "Disk images still open"
    static let commands = "Commands left by removed apps"
    static let checkAgain = "Open this page again to check again."

    static func reason(for hold: DiskImageHold) -> String {
        switch hold {
        case .inUse(let program?): return "In use by \(program)."
        case .inUse(nil): return "Still in use."
        case .unverified: return "Pare can't check if it is in use."
        }
    }

    static func reason(for outcome: DiskImageEjectOutcome) -> String {
        switch outcome {
        case .ejected: return "Ejected"
        case .held(let hold): return reason(for: hold)
        case .changed: return "It changed. Open this page again."
        case .failed: return "macOS did not eject it."
        case .unknown: return "Pare can't tell if it was ejected."
        }
    }

    static func announcement(of outcome: DiskImageEjectOutcome, for image: OpenDiskImage) -> String {
        "\(image.name): \(reason(for: outcome))"
    }

    static func detail(of image: OpenDiskImage) -> String {
        image.isWritable ? "\(image.fileName) · Writable" : image.fileName
    }

    static func help(for image: OpenDiskImage) -> String {
        "\(image.path)\nOpen at \(image.mountPoints.joined(separator: ", "))"
    }

    static func ejectHelp(for image: OpenDiskImage) -> String {
        "Runs: \(image.ejectCommand)\nThe file \(image.fileName) stays."
    }

    static func detail(of command: LeftoverCommand) -> String { "\(command.appName) is gone." }

    static func help(for command: LeftoverCommand) -> String { "\(command.linkPath)\nLeads to \(command.target)" }
}

// MARK: - Removing commands

extension LeftBehindText {
    static let moveToTrash = "Move to Trash"
    static let movingToTrash = "Moving to Trash"
    static let movedToTrash = "Moved to Trash"
    static let restoreHelp = "You can restore it in History."
    static let removalDetails = ["Only the links go.", "You can restore them in History."]
    static let terminalTitle = "Remove these in Terminal:"

    private static let needsAdministrator = "Needs an administrator."

    static func question(count: Int) -> String { "Move \(commandCount(count)) to the Trash?" }

    /// Points to Finder only when the list below has no Terminal line for the row.
    static func note(for status: LeftoverCommandStatus) -> String? {
        status.terminalCommand == nil ? status.hold.map(reason(for:)) : needsAdministrator
    }

    static func reason(for hold: LeftoverCommandHold) -> String {
        switch hold {
        case .notYours: return needsAdministrator + " Remove it in Finder."
        case .excluded: return "Excluded by you."
        case .exclusionsUnreadable: return "Pare can't read your exclusion list."
        }
    }

    static func reason(for outcome: LeftoverCommandOutcome) -> String {
        switch outcome {
        case .trashed: return movedToTrash
        case .held(let hold): return reason(for: hold)
        case .changed: return "It changed. Open this page again."
        case .gone: return "Already gone."
        case .failed: return "macOS did not move it."
        case .notRecorded: return "Not moved. Pare couldn't save an undo record."
        case .otherItemTrashed: return "Another item took its place and is in the Trash. Restore it in History."
        case .trashedWithoutRecord: return "In the Trash, but History couldn't save it."
        }
    }

    /// Said once for the whole run; with nothing moved, the first reason.
    static func announcement(of outcomes: [LeftoverCommandOutcome]) -> String {
        let moved = outcomes.filter { $0 == .trashed }.count
        guard moved > 0 else {
            return ["No command moved.", outcomes.first.map(reason(for:))].compactMap { $0 }.joined(separator: " ")
        }
        guard moved < outcomes.count else { return "\(commandCount(moved)) moved to the Trash." }
        return "\(moved) of \(commandCount(outcomes.count)) moved to the Trash."
    }

    private static func commandCount(_ count: Int) -> String { count == 1 ? "1 command" : "\(count) commands" }
}
