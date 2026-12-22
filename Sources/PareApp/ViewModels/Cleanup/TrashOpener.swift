import AppKit

/// Opens the user's Trash in Finder.
@MainActor
struct TrashOpener {
    static let title = "Open Trash"

    var open: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    static var trashURL: URL {
        (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false))
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")
    }

    func openTrash() {
        if !open(Self.trashURL) { NSLog("Opening the Trash in Finder failed") }
    }
}
