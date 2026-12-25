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

    func finding(
        _ url: URL, risk: RiskLevel = .safe, bytes: Int64 = 4, annotations: [FindingAnnotation] = []
    ) -> ScanFinding {
        ScanFinding(
            category: .userCaches, riskLevel: risk, reason: "Test", path: url.path, sizeBytes: bytes, lastUsed: nil,
            confidence: 1, annotations: annotations
        )
    }

    func report(_ findings: [ScanFinding]) -> ScanReport {
        ScanReport(
            findings: findings,
            summaries: [
                ScanCategorySummary(
                    category: .userCaches, reclaimableBytes: findings.reduce(0) { $0 + $1.sizeBytes },
                    fileCount: findings.count
                ),
            ]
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

    struct TrayModels {
        let flow: CleanTaskModel
        let disk: DiskAnalyzerViewModel
        let scan: ScanDashboardViewModel
        let cleanup: CleanupCoordinator
        let files: [URL]
    }

    func entry(_ file: URL) -> DiskEntry {
        DiskEntry(
            id: file.path, url: file, name: file.lastPathComponent, isDirectory: false, isPackage: false,
            sizeBytes: 4, itemCount: 1, modified: nil, kind: .other
        )
    }

    /// The tray's flow wired as the store does it: the tray reads the scan model's findings and waits for its scans
    /// and labels. Every file is a finding; the first `inTray` of them are in the tray.
    func makeTrayModels(
        _ names: [String] = ["one", "two"], inTray: Int? = nil, engine: CleanupEngine? = nil
    ) throws -> TrayModels {
        let files = try names.map { try makeCache($0) }
        let router = CleanupRouter(homeDirectory: hermetic.homeDirectory)
        let cleanup = CleanupCoordinator(engine: engine ?? hermetic.makeEngine(), router: router)
        let scan = ScanDashboardViewModel(
            cleanup: CleanupCoordinator(engine: hermetic.makeEngine(), router: router),
            growthStore: GrowthSnapshotStore(directory: hermetic.root.appending(path: "growth")),
            cacheActivityLabeler: { _ in [:] },
            projectActivityLabeler: { _ in [:] }
        )
        scan.applySnapshotResults(report(files.map { finding($0) }))
        let disk = DiskAnalyzerViewModel(
            findingsProvider: { [scan] in scan.latestFindingsSnapshot },
            smartScanRunning: scan.$state.combineLatest(scan.$isLabelingCacheActivity)
                .map { $0 == .scanning || $1 }.eraseToAnyPublisher(),
            coordinator: cleanup
        )
        files.prefix(inTray ?? files.count).forEach { disk.addToReview(entry($0)) }
        return TrayModels(
            flow: CleanTaskModel(cleanup: cleanup, scan: scan, tray: disk), disk: disk, scan: scan, cleanup: cleanup,
            files: files
        )
    }

    func trayPaths(_ models: TrayModels) -> [String] { models.disk.reviewTrayFindings.map(\.path).sorted() }

    /// What the tray hands the shared coordinator: its own findings, as `.diskReview`.
    func startTrayClean(_ cleanup: CleanupCoordinator, named name: String = "tray.bin") throws -> URL {
        let file = try hermetic.makeFile(named: name)
        cleanup.confirm(.diskReview, reportOnly: .none, findings: [finding(file)])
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

    /// Opens the tray's Review, starts the clean and waits for its Result.
    @MainActor
    func runClean(_ models: CleanTaskFixture.TrayModels, line: UInt = #line) async {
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

/// Files a test says are open, as the real listing would name them.
final class OpenFilesStub: OpenFileSnapshotProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var open: [String] = []

    func hold(_ files: [URL]) {
        lock.withLock { open = files.map(\.path) }
    }

    func snapshot() async -> OpenFileSnapshot? {
        let paths = lock.withLock { open }
        // A well-formed listing even when nothing of the test's is open.
        let names = (["/nonexistent/pare-fixture"] + paths).map { "n\($0)\n" }.joined()
        return OpenFileSnapshot(lsofFieldOutput: "p9\nctail\n" + names)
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
