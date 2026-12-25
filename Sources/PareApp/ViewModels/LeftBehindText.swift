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
