import XCTest
@testable import PareCore

/// Which folders a scan's report-only findings hold back.
final class ReportOnlyHoldersTests: XCTestCase {

    private func note(_ kind: DiagnosticKind?, _ path: String) -> ScanFinding {
        ScanFinding(
            category: .diagnostics, riskLevel: .advanced, reason: "test", path: path, sizeBytes: 1, lastUsed: nil,
            confidence: 1, annotations: kind.map { [.brief(DiagnosticBrief(kind: $0, title: "note"))] } ?? []
        )
    }

    private func isHeld(_ folder: String, by finding: ScanFinding) -> Bool {
        ReportOnlyHolders(findings: [finding]).note(inFolder: folder) != nil
    }

    func testOnlyFoldersAboveTheFindingAreHeld() {
        let holders = ReportOnlyHolders(findings: [note(.largeFiles, "/Users/u/Code/shop/build/db/dump.sql")])
        let cases: [(path: String, held: Bool)] = [
            ("/Users/u/Code/shop/build", true),
            ("/users/U/code/shop/BUILD/", true),
            ("/Users/u/Code/shop/build/db", true),
            ("/Users/u/Code/shop/build/db/dump.sql", false),
            ("/Users/u/Code/shop/build/db/dump.sql/inner", false),
            ("/Users/u/Code/shop/build2", false),
            ("/Users/u/Code/shop/dist", false),
        ]
        for testCase in cases {
            XCTAssertEqual(holders.note(inFolder: testCase.path) != nil, testCase.held, testCase.path)
        }
        XCTAssertEqual(holders.note(inFolder: "/Users/u/Code/shop/build")?.text, "Holds a file Pare only reports: dump.sql")
    }

    func testEveryKindHoldsOrNotByWhatItIsAbout() {
        let holding: Set<DiagnosticKind> = [
            .largeFiles, .oldDownloadArchives, .partialDownloads, .vmDiskImages, .androidEmulatorImages, .aiModelWeights,
            .staleDotFolders, .goToolchains, .iCloudStuckUploads, .launchdRestartLoop,
        ]
        for kind in DiagnosticKind.allCases {
            XCTAssertEqual(isHeld("/Users/u/x", by: note(kind, "/Users/u/x/y")), holding.contains(kind), "\(kind)")
        }
    }

    func testANoteOfUnknownKindHolds() {
        XCTAssertTrue(isHeld("/Users/u/x", by: note(nil, "/Users/u/x/y")))
    }

    func testANoteWithoutAPathHoldsNothing() {
        let holders = ReportOnlyHolders(findings: [note(.launchdRestartLoop, "launchd:gui/501/com.example.agent")])

        XCTAssertNil(holders.note(inFolder: FileManager.default.currentDirectoryPath))
        XCTAssertNil(ReportOnlyHolders.none.note(inFolder: "/Users/u"))
    }

    func testAHeldFolderIsNamedAfterTheFileInItNotAfterAnotherHeldFolder() {
        let file = note(.largeFiles, "/Users/u/x/y/dump.sql")
        let inner = ScanFinding(
            category: .userCaches, riskLevel: .safe, reason: "test", path: "/Users/u/x/y", sizeBytes: 1, lastUsed: nil,
            confidence: 1
        ).held(for: ReportOnlyNote(name: "dump.sql", isFile: true))

        XCTAssertEqual(ReportOnlyHolders(findings: [inner, file]).note(inFolder: "/Users/u/x")?.name, "dump.sql")
        XCTAssertEqual(inner.riskLevel, .advanced)
    }
}
