import Foundation

/// Runs `brew update`, the only thing that makes Homebrew's list of newest versions current.
public struct BrewCatalogUpdater: Sendable {
    public static let arguments = ["update"]
    public static let defaultTimeoutSeconds: TimeInterval = 180

    private let runner: BrewRunner
    private let cacheDirectory: URL
    private let timeoutSeconds: TimeInterval

    public init(
        runner: BrewRunner = .shared, cacheDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = BrewCatalogUpdater.defaultTimeoutSeconds
    ) {
        self.runner = runner
        self.cacheDirectory = cacheDirectory ?? Self.defaultCacheDirectory
        self.timeoutSeconds = timeoutSeconds
    }

    private static var defaultCacheDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["HOMEBREW_CACHE"], custom.hasPrefix("/") {
            return URL(fileURLWithPath: custom)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Homebrew")
    }

    /// Throws `BrewCleanupError.timedOut` at the limit; cancelling or timing out stops brew.
    public func update(onLine: @escaping @Sendable (String) -> Void) async throws {
        let runner = runner
        try await BrewCleanupAction.withTimeout(seconds: timeoutSeconds) {
            for try await line in runner.stream(Self.arguments) { onLine(line) }
            // A cancelled stream just ends; that is not a finished update.
            try Task.checkCancellation()
        }
    }

    /// When Homebrew last fetched its list, from here or a terminal: it touches these files even when nothing is new.
    public func lastUpdated() -> Date? {
        let api = cacheDirectory.appendingPathComponent("api")
        let current = files(in: api.appendingPathComponent("internal")).filter {
            $0.lastPathComponent.hasPrefix("packages.") && $0.lastPathComponent.hasSuffix(".jws.json")
        }
        // The names Homebrew used before version 5.
        let older = ["cask.jws.json", "formula.jws.json"].map(api.appendingPathComponent)
        return newestDate(of: current) ?? newestDate(of: older) ?? newestDate(of: repositories)
    }

    /// Where Homebrew keeps its own checkout: the prefix on Apple silicon, a folder in it on Intel.
    private var repositories: [URL] {
        guard let brewPath = runner.brewPath else { return [] }
        let prefix = URL(fileURLWithPath: brewPath).deletingLastPathComponent().deletingLastPathComponent()
        return [prefix, prefix.appendingPathComponent("Homebrew")].map { $0.appendingPathComponent(".git/FETCH_HEAD") }
    }

    private func files(in directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    }

    private func newestDate(of files: [URL]) -> Date? {
        files.compactMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }.max()
    }
}
