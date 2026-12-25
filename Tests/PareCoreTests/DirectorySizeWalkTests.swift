import Darwin
import XCTest
@testable import PareCore

/// The bulk walk must count exactly what the file system allocates, alone and with helpers.
final class DirectorySizeWalkTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("pare_walk_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        chmod(root.appendingPathComponent("locked").path, 0o755)
        try? FileManager.default.removeItem(at: root)
    }

    func testSumsAllocatedBlocksOfEveryNestedFile() throws {
        let files = [try write("a.bin", bytes: 1), try write("one/b.bin", bytes: 5_000), try write("one/two/.hidden", bytes: 70_000)]

        let walk = sizeOf()

        XCTAssertTrue(walk.finished)
        XCTAssertFalse(walk.totals.isPartial)
        XCTAssertEqual(walk.totals.files, 3)
        XCTAssertEqual(walk.totals.bytes, try files.map(allocatedBytes).reduce(0, +))
    }

    func testEachHardLinkedNameIsCounted() throws {
        let original = try write("original.bin", bytes: 20_000)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: original, to: root.appendingPathComponent("sub/link.bin"))

        XCTAssertEqual(sizeOf().totals.files, 2)
        XCTAssertEqual(sizeOf().totals.bytes, try 2 * allocatedBytes(original))
    }

    func testSymbolicLinksAreNeverFollowed() throws {
        let outside = root.appendingPathComponent("outside")
        let tree = root.appendingPathComponent("tree")
        try write("outside/big.bin", bytes: 50_000)
        let inside = try write("tree/small.bin", bytes: 100)
        let link = tree.appendingPathComponent("folder-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(
            at: tree.appendingPathComponent("file-link"), withDestinationURL: outside.appendingPathComponent("big.bin")
        )

        XCTAssertEqual(sizeOf(tree).totals.bytes, try allocatedBytes(inside))
        XCTAssertEqual(sizeOf(link).totals.files, 0)
        XCTAssertTrue(sizeOf(link).totals.isPartial, "a root that is a link cannot be read")
    }

    func testSparseFileCountsItsBlocksNotItsLength() throws {
        let sparse = try write("disk.raw", bytes: 1)
        let handle = try FileHandle(forWritingTo: sparse)
        try handle.truncate(atOffset: 200_000_000)
        try handle.close()

        XCTAssertEqual(sizeOf().totals.bytes, try allocatedBytes(sparse))
        XCTAssertLessThan(sizeOf().totals.bytes, 200_000_000)
    }

    func testUnreadableFolderMarksTheResultPartialAndKeepsTheRest() throws {
        try XCTSkipIf(geteuid() == 0, "root reads every folder")
        let readable = try write("open/a.bin", bytes: 9_000)
        try write("locked/b.bin", bytes: 9_000)
        chmod(root.appendingPathComponent("locked").path, 0)

        let walk = sizeOf()

        XCTAssertTrue(walk.totals.isPartial)
        XCTAssertTrue(walk.finished)
        XCTAssertEqual(walk.totals.bytes, try allocatedBytes(readable))
    }

    func testMissingRootIsPartialAndEmpty() {
        let walk = sizeOf(root.appendingPathComponent("missing"))

        XCTAssertTrue(walk.totals.isPartial)
        XCTAssertEqual(walk.totals.bytes, 0)
    }

    func testDeeplyNestedFileIsFound() throws {
        let deep = Array(repeating: "d", count: 60).joined(separator: "/")
        let file = try write("\(deep)/leaf.bin", bytes: 4_000)

        XCTAssertEqual(sizeOf().totals.bytes, try allocatedBytes(file))
    }

    func testNewestDateIsTheLatestFile() throws {
        let newest = Date(timeIntervalSince1970: 2_000_000)
        for (name, date) in [("old.bin", Date(timeIntervalSince1970: 1_000_000)), ("sub/new.bin", newest)] {
            let file = try write(name, bytes: 10)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }

        XCTAssertEqual(sizeOf().totals.newest.map(BulkDirectoryReader.date(from:)), newest)
    }

    func testHelpersCountTheSameAsOneThreadAndAreGivenBack() throws {
        try makeManyFiles(folders: 120, filesEach: 12)
        let helpers = SizeWalkHelpers(limit: 4)

        let alone = sizeOf()
        let helped = sizeOf(helpers: helpers)

        XCTAssertEqual(alone.totals.files, 120 * 12)
        XCTAssertEqual(helped.totals.files, alone.totals.files)
        XCTAssertEqual(helped.totals.bytes, alone.totals.bytes)
        XCTAssertTrue(helped.finished)
        XCTAssertEqual((0..<5).map { _ in helpers.take() }, [true, true, true, true, false])
    }

    func testStoppingMidWalkIsUnfinishedAndLeavesNoHelperBehind() throws {
        try makeManyFiles(folders: 120, filesEach: 12)
        let helpers = SizeWalkHelpers(limit: 2)

        let inRoot = DirectorySizeWalk(root: root.path, helpers: helpers).run { visited in visited >= 60 }
        XCTAssertFalse(inRoot.finished)
        XCTAssertEqual(inRoot.totals.files, 0, "the root holds folders only")

        // Helpers may finish the tree before the owner stops here, so only the hand-back is certain.
        _ = DirectorySizeWalk(root: root.path, helpers: helpers).run { visited in visited >= 130 }
        XCTAssertEqual((0..<3).map { _ in helpers.take() }, [true, true, false])
    }

    func testCancelledTaskStopsBeforeCounting() async throws {
        try write("a.bin", bytes: 10)
        let folder: URL = root

        let result = await Task { () -> DirectorySizeResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return FileSystemUtils.directorySize(at: folder, deadline: nil)
        }.value

        XCTAssertEqual(result, DirectorySizeResult(bytes: 0, isComplete: false))
    }

    // MARK: - Helpers

    private func sizeOf(
        _ folder: URL? = nil, helpers: SizeWalkHelpers = SizeWalkHelpers(limit: 0)
    ) -> (totals: DirectorySizeWalk.Totals, finished: Bool) {
        DirectorySizeWalk(root: (folder ?? root).path, helpers: helpers).run { _ in false }
    }

    @discardableResult
    private func write(_ name: String, bytes: Int) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: bytes).write(to: url)
        return url
    }

    private func makeManyFiles(folders: Int, filesEach: Int) throws {
        for folder in 0..<folders {
            for file in 0..<filesEach { try write("f\(folder)/\(file).bin", bytes: 64) }
        }
    }

    private func allocatedBytes(_ url: URL) throws -> Int64 {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        return Int64(info.st_blocks) * 512
    }
}
