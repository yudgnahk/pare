import Foundation

/// Folder listings shared by the rules of one scan: several walk the same project, dot and app support folders.
public final class DirectoryListingIndex: @unchecked Sendable {
    enum Lookup {
        case listing(DirectoryListing.Listing)
        case unreadable
        /// More than `folderEntryLimit` entries: never held in memory, so the caller reads it itself.
        case large
    }

    /// Longer listings are not kept, and nothing more is once `totalEntryLimit` entries are (about 20 MB).
    static let folderEntryLimit = 5_000
    static let totalEntryLimit = 300_000

    private let state = NSCondition()
    private var known: [String: Lookup] = [:]
    /// Folders being read now; a second rule waits for that read instead of repeating it.
    private var reading: Set<String> = []
    private var entriesLeft: Int
    private let folderEntryLimit: Int

    public convenience init() {
        self.init(folderEntryLimit: Self.folderEntryLimit, totalEntryLimit: Self.totalEntryLimit)
    }

    init(folderEntryLimit: Int, totalEntryLimit: Int) {
        self.folderEntryLimit = folderEntryLimit
        entriesLeft = totalEntryLimit
    }

    /// Same answer as `DirectoryListing.contents(of:)`.
    public func contents(of directory: URL) -> DirectoryListing.Listing? {
        switch lookup(directory) {
        case .listing(let listing): return listing
        case .unreadable: return nil
        case .large: return DirectoryListing.contents(of: directory)
        }
    }

    func lookup(_ directory: URL) -> Lookup {
        let key = directory.path
        if let answer = knownOrStartReading(key) { return answer }
        let answer = Self.read(directory, limit: folderEntryLimit)
        state.withLock {
            reading.remove(key)
            keep(answer, for: key)
            state.broadcast()
        }
        return answer
    }

    /// Nil when the caller must read the folder.
    private func knownOrStartReading(_ key: String) -> Lookup? {
        state.withLock {
            while true {
                if let answer = known[key] { return answer }
                if reading.insert(key).inserted { return nil }
                state.wait()
            }
        }
    }

    /// Call with `state` locked.
    private func keep(_ answer: Lookup, for key: String) {
        guard entriesLeft > 0 else { return }
        if case .listing(let listing) = answer { entriesLeft -= listing.entries.count }
        entriesLeft -= 1
        known[key] = answer
    }

    private static func read(_ directory: URL, limit: Int) -> Lookup {
        var entries: [DirectoryListing.Entry] = []
        let resolved = DirectoryListing.forEach(in: directory) { entry in
            entries.append(entry)
            return entries.count <= limit
        }
        guard let resolved else { return .unreadable }
        guard entries.count <= limit else { return .large }
        return .listing(DirectoryListing.Listing(directory: resolved, entries: entries))
    }
}
