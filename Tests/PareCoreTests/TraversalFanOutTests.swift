import XCTest
@testable import PareCore

/// The one task group both traversals use to read several folders side by side.
final class TraversalFanOutTests: XCTestCase {

    private let folders = (0..<20).map { URL(fileURLWithPath: "/x/\($0)") }

    private static func result(for folder: URL) -> TraversalResult {
        TraversalResult(
            files: [ScannedFile(url: folder.appending(path: "f"), sizeBytes: 1, lastModified: nil)],
            unreadablePaths: [folder.appending(path: "locked").path]
        )
    }

    func testEveryFolderReachesTheMergedResult() async {
        let merged = await TraversalResult.merging(folders) { Self.result(for: $0) }

        XCTAssertEqual(Set(merged.files.map(\.url.path)), Set(folders.map { $0.path + "/f" }))
        XCTAssertEqual(merged.files.count, folders.count)
        XCTAssertEqual(merged.unreadablePaths, Set(folders.map { $0.path + "/locked" }))
    }

    func testNoFoldersGiveAnEmptyResult() async {
        let merged = await TraversalResult.merging([]) { Self.result(for: $0) }

        XCTAssertTrue(merged.files.isEmpty)
        XCTAssertTrue(merged.unreadablePaths.isEmpty)
    }

    func testCancelledTaskStartsNoFolder() async {
        let folders = self.folders
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return await TraversalResult.merging(folders) { Self.result(for: $0) }
        }
        task.cancel()

        let merged = await task.value
        XCTAssertTrue(merged.files.isEmpty)
    }

    /// The cache is an actor, so this is the shape that once lost results.
    func testCachedTraversalReadsEveryFolderThroughTheActor() async throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: "pare_fanout_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let real = (0..<8).map { tmp.appending(path: "d\($0)") }
        for folder in real {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 64).write(to: folder.appending(path: "f.bin"))
        }
        let cache = ScanMetadataCache(persistURL: tmp.appending(path: "cache.json"))
        let traversal = CachedFileTraversal(inner: FileSystemTraversal(), cache: cache)

        let first = await traversal.collectFilesReportingErrors(in: real)
        let cached = await traversal.collectFilesReportingErrors(in: real)

        XCTAssertEqual(first.files.count, real.count)
        XCTAssertEqual(Set(cached.files.map(\.url.path)), Set(first.files.map(\.url.path)))
    }
}
