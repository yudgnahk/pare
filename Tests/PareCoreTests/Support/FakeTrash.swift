import Foundation
import PareCore

/// Names items as the macOS Trash does: a name freed by emptying it goes to the next item.
enum FakeTrash {
    static func move(_ url: URL, into trash: URL) throws -> URL {
        var destination = trash.appending(path: url.lastPathComponent)
        var copy = 2
        while EntryPresence(path: destination.path) == .present {
            destination = trash.appending(path: "\(url.lastPathComponent) \(copy)")
            copy += 1
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}
