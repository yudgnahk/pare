import XCTest
@testable import PareCore

final class DirectoryListingIndexTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("pare_listing_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try addFile("a.txt")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAnswersLikeADirectListing() throws {
        let shared = try XCTUnwrap(DirectoryListingIndex().contents(of: root))
        let direct = try XCTUnwrap(DirectoryListing.contents(of: root))

        XCTAssertEqual(shared.directory, direct.directory)
        XCTAssertEqual(shared.entries, direct.entries)
        XCTAssertNil(DirectoryListingIndex().contents(of: root.appendingPathComponent("missing")))
    }

    func testAFolderIsReadOncePerIndex() throws {
        let index = DirectoryListingIndex()
        let first = index.contents(of: root)?.entries
        try addFile("late.txt")

        XCTAssertEqual(index.contents(of: root)?.entries, first)
        XCTAssertEqual(DirectoryListingIndex().contents(of: root)?.entries.count, 3, "a new scan sees the new file")
    }

    func testLargeFolderIsReadInFullButNotKept() throws {
        let index = DirectoryListingIndex(folderEntryLimit: 1, totalEntryLimit: 100)

        XCTAssertEqual(index.contents(of: root)?.entries.count, 2)
        guard case .large = index.lookup(root) else { return XCTFail("two entries are over the limit of one") }
        try addFile("late.txt")
        XCTAssertEqual(index.contents(of: root)?.entries.count, 3)
    }

    func testNothingIsKeptOnceTheTotalIsSpent() throws {
        let index = DirectoryListingIndex(folderEntryLimit: 10, totalEntryLimit: 0)
        XCTAssertEqual(index.contents(of: root)?.entries.count, 2)
        try addFile("late.txt")

        XCTAssertEqual(index.contents(of: root)?.entries.count, 3)
    }

    func testParallelRequestsAllGetTheListing() throws {
        let index = DirectoryListingIndex()
        let folder: URL = root
        let counts = Counts()

        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            counts.add(index.contents(of: folder)?.entries.count ?? -1)
        }

        XCTAssertEqual(counts.all, Array(repeating: 2, count: 32))
    }

    private func addFile(_ name: String) throws {
        try Data([1]).write(to: root.appendingPathComponent(name))
    }

    private final class Counts: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        var all: [Int] { lock.withLock { values } }
        func add(_ value: Int) { lock.withLock { values.append(value) } }
    }
}
