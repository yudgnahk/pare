import Foundation
import PareCore

// MARK: - Possible only copies (what the user reads before one goes)

extension ScanFinding {
    /// Names the item and says why it may be the only copy; nil for everything else.
    var onlyCopyWarning: String? {
        guard mayBeOnlyCopy else { return nil }
        // A backup's reason names its device; its folder is only a device ID.
        guard let note = ScanPolicy.xcodeOnlyCopyNote(forPath: path) else { return reason }
        let name = URL(fileURLWithPath: path).lastPathComponent
        return "\(name): \(note.prefix(1).lowercased())\(note.dropFirst())"
    }
}

enum OnlyCopyText {
    static let insideFolder = "May hold your only copies. Open it to add them one by one."

    /// Shown in the review tray when adding a folder skipped the possible only copies in it.
    static func leftOut(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1
            ? "1 possible only copy left out. Add it on its own."
            : "\(count) possible only copies left out. Add each on its own."
    }
}
