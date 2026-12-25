import Foundation

/// Failures with nothing to decide: they stay on screen until the user closes them.
extension ShellNotice {
    static func exclusionNotSaved(_ reason: String) -> ShellNotice {
        ShellNotice(id: UUID(), text: "Exclusion not saved.", detail: reason)
    }

    static func exportFailed(_ reason: String) -> ShellNotice {
        ShellNotice(id: UUID(), text: "Export failed.", detail: reason)
    }

    static func diagnosticsNotBuilt(_ reason: String) -> ShellNotice {
        ShellNotice(id: UUID(), text: "Could not build diagnostics.", detail: reason)
    }

    static func diagnosticsNotSaved(_ reason: String) -> ShellNotice {
        ShellNotice(id: UUID(), text: "Could not save diagnostics.", detail: reason)
    }
}
