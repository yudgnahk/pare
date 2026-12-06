import XCTest
@testable import PareCore

final class PaseoDeepLinkTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pare_deeplink_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func serverIDFile(_ contents: String) throws -> URL {
        let file = folder.appendingPathComponent("server-id")
        try Data(contents.utf8).write(to: file)
        return file
    }

    func testBuildsTheAgentLinkPaseoParses() throws {
        let agent = try XCTUnwrap(UUID(uuidString: "0B221517-AAFA-461F-BFF5-0B201ECEF295"))

        let url = PaseoDeepLink.agentURL(serverID: "srv_qLeZ_piD59xP", agentID: agent)

        XCTAssertEqual(url?.absoluteString, "paseo://h/srv_qLeZ_piD59xP/agent/0b221517-aafa-461f-bff5-0b201ecef295")
        XCTAssertEqual(url?.host, "h")
        XCTAssertNil(url?.query)
        XCTAssertNil(url?.fragment)
    }

    func testRejectsServerIDsThatCouldReshapeTheLink() {
        for bad in ["", "a/b", "a?b", "a#b", "a b", "a\n", "a.b", "ü", String(repeating: "a", count: 65)] {
            XCTAssertNil(PaseoDeepLink.agentURL(serverID: bad, agentID: UUID()), bad)
        }
        XCTAssertNotNil(PaseoDeepLink.agentURL(serverID: String(repeating: "a", count: 64), agentID: UUID()))
    }

    func testReadsServerIDWithTrailingNewline() throws {
        XCTAssertEqual(PaseoDeepLink.readServerID(from: try serverIDFile("srv_qLeZ_piD59xP\n")), "srv_qLeZ_piD59xP")
    }

    func testRejectsMalformedServerIDFiles() throws {
        XCTAssertNil(PaseoDeepLink.readServerID(from: try serverIDFile("srv/../x\n")))
        XCTAssertNil(PaseoDeepLink.readServerID(from: try serverIDFile("srv a\n")))
        XCTAssertNil(PaseoDeepLink.readServerID(from: try serverIDFile(String(repeating: "a", count: 300))))
        XCTAssertNil(PaseoDeepLink.readServerID(from: folder.appendingPathComponent("missing")))
    }

    func testSymlinkedServerIDFileIsNotRead() throws {
        let real = try serverIDFile("srv_real\n")
        let link = folder.appendingPathComponent("linked-server-id")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertNil(PaseoDeepLink.readServerID(from: link))
    }
}
