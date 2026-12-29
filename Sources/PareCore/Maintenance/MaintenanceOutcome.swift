import Foundation

/// How a maintenance action ended when it did not throw; reasons are short sentences shown on the card.
public enum MaintenanceOutcome: Sendable, Equatable {
    case done
    /// Stopped what the title names, which macOS starts again only when something asks for it.
    case stopped(String)
    case partlyDone(String)
    case nothingDone(String)

    public var reason: String? {
        switch self {
        case .done: return nil
        case .stopped(let reason), .partlyDone(let reason), .nothingDone(let reason): return reason
        }
    }
}

/// One item of a running action's stream; `finished` comes last, and a stream without it did not finish.
public enum MaintenanceEvent: Sendable, Equatable {
    case output(String)
    case finished(MaintenanceOutcome)
}
