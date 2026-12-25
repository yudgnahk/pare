import XCTest
@testable import PareCore

final class DirectoryUsageTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("directory-usage-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        try super.tearDownWithError()
    }

    private func writeFile(named name: String, byteCount: Int, modified: Date? = nil) throws {
        let data = Data(repeating: 0xAB, count: byteCount)
        let url = tempDir.appendingPathComponent(name)
        try data.write(to: url)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
    }

    func testMatchesDirectorySizeForAllocatedBytes() throws {
        try writeFile(named: "a.bin", byteCount: 64 * 1024)
        try writeFile(named: "b.bin", byteCount: 32 * 1024)

        let usage = FileSystemUtils.directoryUsage(url: tempDir)
        XCTAssertEqual(usage.allocatedBytes, FileSystemUtils.directorySize(url: tempDir))
        XCTAssertGreaterThan(usage.allocatedBytes, 0)
    }

    func testCountsRegularFilesOnly() throws {
        try writeFile(named: "a.bin", byteCount: 1024)
        try writeFile(named: "b.bin", byteCount: 1024)
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("subdir"), withIntermediateDirectories: true
        )
        try writeFile(named: "subdir/c.bin", byteCount: 1024)

        let usage = FileSystemUtils.directoryUsage(url: tempDir)
        XCTAssertEqual(usage.itemCount, 3)
    }

    func testNewestModificationIsTheMostRecentFile() throws {
        let older = Date(timeIntervalSince1970: 1_000_000)
        let newer = Date(timeIntervalSince1970: 2_000_000)
        try writeFile(named: "old.bin", byteCount: 1024, modified: older)
        try writeFile(named: "new.bin", byteCount: 1024, modified: newer)

        let usage = FileSystemUtils.directoryUsage(url: tempDir)
        XCTAssertEqual(usage.newestModification, newer)
    }

    func testEmptyDirectoryReportsZeroesAndNilDate() throws {
        let usage = FileSystemUtils.directoryUsage(url: tempDir)
        XCTAssertEqual(usage.allocatedBytes, 0)
        XCTAssertEqual(usage.itemCount, 0)
        XCTAssertNil(usage.newestModification)
    }

    func testNonexistentURLReturnsZeroUsage() {
        let missing = tempDir.appendingPathComponent("does-not-exist")
        let usage = FileSystemUtils.directoryUsage(url: missing)
        XCTAssertEqual(usage.allocatedBytes, 0)
        XCTAssertEqual(usage.itemCount, 0)
        XCTAssertNil(usage.newestModification)
        XCTAssertTrue(usage.isPartial)
    }

    func testMountPointPredicateSkipsNestedVolumeContents() throws {
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("local"), withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("mounted/deep"), withIntermediateDirectories: true
        )
        try writeFile(named: "local/a.bin", byteCount: 1024)
        try writeFile(named: "mounted/b.bin", byteCount: 64 * 1024)
        try writeFile(named: "mounted/deep/c.bin", byteCount: 64 * 1024)
        let fakeMount = tempDir.appendingPathComponent("mounted").standardizedFileURL.resolvingSymlinksInPath().path

        let staying = FileSystemUtils.directoryUsage(url: tempDir, mountPoints: .custom({
            $0.standardizedFileURL.resolvingSymlinksInPath().path == fakeMount
        }))
        let crossing = FileSystemUtils.directoryUsage(url: tempDir)

        XCTAssertEqual(staying.itemCount, 1)
        XCTAssertFalse(staying.isPartial)
        XCTAssertEqual(crossing.itemCount, 3)
        XCTAssertEqual(crossing.allocatedBytes, FileSystemUtils.directorySize(url: tempDir))
    }

    /// The file system's mount status must not flag plain folders, or it would under-count them.
    func testMountStatusKeepsPlainFoldersInTheTotal() throws {
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("nested/deeper"), withIntermediateDirectories: true
        )
        try writeFile(named: "nested/a.bin", byteCount: 1024)
        try writeFile(named: "nested/deeper/b.bin", byteCount: 4096)

        let usage = FileSystemUtils.directoryUsage(url: tempDir)

        let files = ["nested/a.bin", "nested/deeper/b.bin"].map { tempDir.appendingPathComponent($0) }
        XCTAssertEqual(usage.itemCount, 2)
        XCTAssertEqual(usage.allocatedBytes, files.map(FileSystemUtils.fileSize(url:)).reduce(0, +))
        XCTAssertFalse(usage.isPartial)
    }

    /// Cancellation is checked before the first entry, so a cancelled walk counts nothing.
    func testCancelledWalkStopsBeforeFirstEntryAndIsPartial() async throws {
        try writeFile(named: "a.bin", byteCount: 1024)
        try writeFile(named: "b.bin", byteCount: 1024)
        let root: URL = tempDir

        let usage = await Task { () -> DirectoryUsage in
            withUnsafeCurrentTask { $0?.cancel() }
            return FileSystemUtils.directoryUsage(url: root)
        }.value

        XCTAssertEqual(usage.itemCount, 0)
        XCTAssertTrue(usage.isPartial)
    }

    func testIsVolumeRootDistinguishesRootFromPlainFolder() {
        XCTAssertTrue(FileSystemUtils.isVolumeRoot(URL(fileURLWithPath: "/")))
        XCTAssertFalse(FileSystemUtils.isVolumeRoot(tempDir))
    }

    /// `/.nofollow` lists the disk root again, so sizing it counted the whole disk twice.
    func testOnlyTheTwoAliasesInTheDiskRootLeadBackToIt() {
        let cases: [(path: String, isAlias: Bool)] = [
            ("/.nofollow/", true), ("/.resolve", true), ("/.vol", false), ("/Users", false), ("/Users/k/.nofollow", false),
        ]
        for testCase in cases {
            XCTAssertEqual(FileSystemUtils.isRootAlias(URL(fileURLWithPath: testCase.path)), testCase.isAlias, testCase.path)
        }
    }
}
