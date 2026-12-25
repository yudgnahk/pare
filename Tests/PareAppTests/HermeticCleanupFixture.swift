import Combine
import XCTest
import PareCore
@testable import PareApp

/// Temp-only cleanup sandbox: fixtures, undo store and "Trash" all live under one `/private/tmp` root;
/// the in-use gate sees nothing open and nothing running.
struct HermeticCleanupFixture {
    let root: URL
    /// Contains `/Library/Caches/` so `ScanPolicy.isLowImpactPath` accepts it, like `CleanupEngineTests`.
    let cacheDirectory: URL
    let trashDirectory: URL
    /// Home the engine and router anchor the permanent-delete list to.
    let homeDirectory: URL
    let store: CleanupTransactionStore

    /// `name` is part of every path, so it must not contain a `ScanPolicy.sensitiveDataMarkers` word such as "history".
    init(name: String) throws {
        root = URL(fileURLWithPath: "/private/tmp/\(name)-\(UUID().uuidString)")
        cacheDirectory = root.appending(path: "Library/Caches/com.pare.test")
        trashDirectory = root.appending(path: "Trash")
        homeDirectory = root.appending(path: "home")
        store = CleanupTransactionStore(directory: root.appending(path: "transactions"))
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
    }

    func makeFile(named name: String, contents: String = "test") throws -> URL {
        let url = cacheDirectory.appending(path: name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// A folder cache on the permanent list, inside the fixture's home.
    func makePermanentCache() throws -> URL {
        let folder = homeDirectory.appending(path: ".npm/_cacache")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("test".utf8).write(to: folder.appending(path: "payload.bin"))
        return URL(fileURLWithPath: folder.path)
    }

    @MainActor
    func makeRoutedCoordinator() -> CleanupCoordinator {
        CleanupCoordinator(engine: makeEngine(), router: CleanupRouter(homeDirectory: homeDirectory))
    }

    /// `openFiles` nil means nothing is open.
    func makeEngine(openFiles: (any OpenFileSnapshotProviding)? = nil) -> CleanupEngine {
        let trash = trashDirectory
        return CleanupEngine(
            store: store,
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            now: { .distantFuture },
            trashItem: { try Self.moveToFakeTrash($0, trash) },
            openFiles: openFiles ?? NothingOpenProvider(),
            runningApps: NothingRunningProvider(),
            permanentDeletion: PermanentCacheDeletion(mountPoints: { [] }),
            homeDirectory: homeDirectory
        )
    }

    /// A freed name goes to the next item, as in the macOS Trash.
    private static func moveToFakeTrash(_ url: URL, _ trash: URL) throws -> URL {
        var destination = trash.appending(path: url.lastPathComponent)
        var copy = 2
        while EntryPresence(path: destination.path) == .present {
            destination = trash.appending(path: "\(url.lastPathComponent) \(copy)")
            copy += 1
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

/// In-use gate stubs so app tests never spawn `lsof` or read `NSWorkspace`.
private struct NothingOpenProvider: OpenFileSnapshotProviding {
    // A well-formed listing, as the real provider returns; it yields nil for output without a `p` record.
    func snapshot() async -> OpenFileSnapshot? {
        OpenFileSnapshot(lsofFieldOutput: "p1\ncfixture\nn/nonexistent/pare-fixture\n")
    }
}

private struct NothingRunningProvider: RunningAppsProviding {
    func runningApps() -> [RunningApp] { [] }
}

extension XCTestCase {
    /// Waits for the coordinator to leave `.cleaning` for a terminal state instead of sleeping.
    @MainActor
    func waitForCleanupToFinish(_ coordinator: CleanupCoordinator, timeout: TimeInterval = 10) async {
        let finished = expectation(description: "cleanup finished")
        let subscription = coordinator.$state
            .first { state in
                switch state {
                case .done, .error: return true
                default: return false
                }
            }
            .sink { _ in finished.fulfill() }
        await fulfillment(of: [finished], timeout: timeout)
        subscription.cancel()
    }
}
