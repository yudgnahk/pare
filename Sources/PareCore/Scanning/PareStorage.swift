import Foundation

/// Pare's own folder, `~/Library/Application Support/Pare`.
enum PareStorage {
    /// Where the folder goes when macOS names no Application Support folder.
    enum Fallback {
        /// For what must not be lost, such as undo records and exclusions.
        case home
        /// For what a new scan rebuilds.
        case temporary
    }

    static func directory(
        fallback: Fallback,
        applicationSupport: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    ) -> URL {
        if let applicationSupport { return applicationSupport.appending(path: folderName) }
        switch fallback {
        case .home: return homeDirectory
        case .temporary: return FileManager.default.temporaryDirectory.appending(path: folderName)
        }
    }

    /// The folder in the user's home, whatever macOS answers.
    static var homeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support").appending(path: folderName)
    }

    private static let folderName = "Pare"
}
