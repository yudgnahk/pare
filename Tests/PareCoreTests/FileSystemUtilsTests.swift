import XCTest
@testable import PareCore

final class FileSystemUtilsTests: XCTestCase {

    func testRealSubdirectoriesLeavesOutFilesAndLinks() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pare-subdirs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["plain", ".hidden"] {
            try FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true)
        }
        try Data("x".utf8).write(to: root.appending(path: "file"))
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "link"), withDestinationURL: root.appending(path: "plain")
        )

        let names = FileSystemUtils.realSubdirectories(of: root).map(\.lastPathComponent)

        XCTAssertEqual(names.sorted(), [".hidden", "plain"])
        XCTAssertTrue(FileSystemUtils.realSubdirectories(of: root.appending(path: "missing")).isEmpty)
    }
}
