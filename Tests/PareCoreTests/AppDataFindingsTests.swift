import XCTest
@testable import PareCore

/// The shared gate of the browser and productivity rules: exists, not empty, old enough.
final class AppDataFindingsTests: XCTestCase {

    private let rule = BrowserExtendedArtifactsRule()
    private let minimumAge: TimeInterval = 3 * .day
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "pare_appdata_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Creation date too, because a folder's age is the older of the two.
    private func setAge(days: Double) throws {
        let date = Date().addingTimeInterval(-days * .day)
        try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: folder.path)
    }

    private func findings(minimumAgeSeconds: TimeInterval?, bytes: Int64 = 42) -> [ScanFinding] {
        ScanFindingBuilder.appDataFindings(
            at: folder, rule: rule, riskLevel: .review, reason: "Test data",
            minimumAgeSeconds: minimumAgeSeconds, size: { _ in bytes }
        )
    }

    func testOldFolderIsOneFindingWithTheRulesFields() throws {
        try setAge(days: 4)

        let found = findings(minimumAgeSeconds: minimumAge)

        let finding = try XCTUnwrap(found.first)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(finding.path, folder.path)
        XCTAssertEqual(finding.category, rule.category)
        XCTAssertEqual(finding.confidence, rule.confidence)
        XCTAssertEqual(finding.riskLevel, .review)
        XCTAssertEqual(finding.reason, "Test data")
        XCTAssertEqual(finding.sizeBytes, 42)
        XCTAssertNotNil(finding.lastUsed)
    }

    func testRecentFolderIsReportedOnlyWithoutAnAgeGate() throws {
        try setAge(days: 1)

        XCTAssertTrue(findings(minimumAgeSeconds: minimumAge).isEmpty)
        XCTAssertEqual(findings(minimumAgeSeconds: nil).count, 1)
    }

    func testEmptyOrMissingFolderIsNotReported() throws {
        try setAge(days: 4)
        XCTAssertTrue(findings(minimumAgeSeconds: minimumAge, bytes: 0).isEmpty)

        try FileManager.default.removeItem(at: folder)
        XCTAssertTrue(findings(minimumAgeSeconds: minimumAge).isEmpty)
    }
}
