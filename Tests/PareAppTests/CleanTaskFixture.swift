import Combine
import XCTest
import PareCore
@testable import PareApp

/// A clean flow on a coordinator whose engine works in a temp folder, next to a scan model with canned results.
@MainActor
struct CleanTaskFixture {
    struct Models {
        let flow: CleanTaskModel
        let scan: ScanDashboardViewModel
        let cleanup: CleanupCoordinator
        let files: [URL]
    }

    let hermetic: HermeticCleanupFixture

    /// `name` is part of every path, so it must not hold a word the engine refuses, such as "history".
    init(name: String) throws {
        hermetic = try HermeticCleanupFixture(name: name)
    }

    /// One cache folder per file, so each is a row of its own on the list.
    func makeCache(_ name: String) throws -> URL {
        let folder = hermetic.root.appending(path: "Library/Caches/com.pare.\(name)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "blob.bin")
        try Data("test".utf8).write(to: file)
        return URL(fileURLWithPath: file.path)
    }

    func finding(_ url: URL) -> ScanFinding {
        ScanFinding(
            category: .userCaches, riskLevel: .safe, reason: "Test", path: url.path, sizeBytes: 4, lastUsed: nil,
            confidence: 1
        )
    }

    /// The scan model listens to a coordinator of its own: a finished clean would otherwise start its scan of the real disk.
    func makeModels(_ names: [String] = ["one", "two"], engine: CleanupEngine? = nil) throws -> Models {
        let files = try names.map { try makeCache($0) }
        let router = CleanupRouter(homeDirectory: hermetic.homeDirectory)
        let cleanup = CleanupCoordinator(engine: engine ?? hermetic.makeEngine(), router: router)
        let scan = ScanDashboardViewModel(
            cleanup: CleanupCoordinator(engine: hermetic.makeEngine(), router: router),
            growthStore: GrowthSnapshotStore(directory: hermetic.root.appending(path: "growth")),
            cacheActivityLabeler: { _ in [:] },
            projectActivityLabeler: { _ in [:] }
        )
        let findings = files.map { finding($0) }
        scan.applySnapshotResults(ScanReport(
            findings: findings,
            summaries: [
                ScanCategorySummary(
                    category: .userCaches, reclaimableBytes: Int64(4 * findings.count), fileCount: findings.count
                ),
            ]
        ))
        return Models(flow: CleanTaskModel(cleanup: cleanup, scan: scan), scan: scan, cleanup: cleanup, files: files)
    }

    /// What the tray hands the shared coordinator: its own findings, as `.diskReview`.
    func startTrayClean(_ cleanup: CleanupCoordinator, named name: String = "tray.bin") throws -> URL {
        let file = try hermetic.makeFile(named: name)
        cleanup.confirm(.diskReview, findings: [finding(file)])
        return file
    }

    func sorted(_ review: CleanReview?) -> [String] { (review?.findings.map(\.path) ?? []).sorted() }
    func sorted(_ files: [URL]) -> [String] { files.map(\.path).sorted() }
    func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
    func allExist(_ files: [URL]) -> Bool { files.allSatisfy { exists($0) } }

    /// Every path the engine removed, from the undo records it saved.
    func cleanedPaths() throws -> [String] {
        try hermetic.store.loadAll().flatMap { $0.items.map(\.originalPath) }.sorted()
    }
}

extension XCTestCase {
    /// Opens the Review, starts the clean and waits for its Result.
    @MainActor
    func runClean(_ models: CleanTaskFixture.Models, line: UInt = #line) async {
        XCTAssertTrue(models.flow.open(), line: line)
        models.flow.start()
        XCTAssertEqual(models.flow.phase, .progress, line: line)
        await waitForCleanupToFinish(models.cleanup)
    }

    @MainActor
    func waitForUndoToFinish(_ cleanup: CleanupCoordinator, timeout: TimeInterval = 10) async {
        let finished = expectation(description: "undo finished")
        let watch = cleanup.$state
            .first { if case .undone = $0 { return true } else { return false } }
            .sink { _ in finished.fulfill() }
        await fulfillment(of: [finished], timeout: timeout)
        watch.cancel()
    }
}

/// Every status a flow published, in order.
@MainActor
final class TaskStatusLog {
    private(set) var all: [TaskStatus?] = []
    private var watch: AnyCancellable?

    init(_ flow: any TaskFlow) {
        watch = flow.taskStatus.sink { [weak self] in self?.all.append($0) }
    }

    var phases: [TaskPhase?] { all.map { $0?.phase } }
}
