import XCTest
import PareCore
@testable import PareApp

/// The Review's line about dependency folders: how many, how big and how to get them back.
@MainActor
final class CleanReviewDependencyTests: XCTestCase {
    private typealias Fixture = CleanReviewFixture

    private static let mb: Int64 = 1_000_000

    /// The reason as `ProjectDependenciesRule` writes it.
    private func folder(
        _ path: String, _ megabytes: Int64, command: String?, isSizeComplete: Bool = true
    ) -> ScanFinding {
        let restore = command.map { " · " + ScanPolicy.projectDependencyRestoreNote(command: $0) } ?? ""
        return ScanFinding(
            category: .projectArtifacts, riskLevel: .review, reason: "Inactive 40 days · 14-day threshold" + restore,
            path: "\(Fixture.root)/Code/\(path)", sizeBytes: megabytes * Self.mb, lastUsed: nil, confidence: 0.8,
            isSizeComplete: isSizeComplete
        )
    }

    private func size(_ megabytes: Int64) -> String { ScanReportPresenter.formatBytes(megabytes * Self.mb) }

    private func reinstallNotes(_ review: CleanReview) -> [String] {
        CleanTaskText.reviewNotes(review).filter { $0.kind == .reinstall }.map(\.text)
    }

    func testTheLineCountsTheFoldersAndNamesOnlyTheirCommands() {
        let review = Fixture.review([
            folder("atlas/node_modules", 500, command: "npm ci"),
            folder("harbor/node_modules", 400, command: "pnpm install"),
            folder("quay/node_modules", 200, command: "pnpm install"),
            folder("pier/.venv", 300, command: "uv sync"),
            Fixture.finding("Cache", Fixture.large),
            Fixture.finding("Build", Fixture.large, category: .projectArtifacts),
        ])

        XCTAssertEqual(review.dependencies?.part.count, 4)
        XCTAssertEqual(review.dependencies?.restoreCommands, ["pnpm install", "npm ci", "uv sync"])
        XCTAssertEqual(
            reinstallNotes(review),
            ["4 dependency folders · \(size(1_400)). Reinstall with pnpm install, npm ci, uv sync."]
        )
    }

    func testOneFolderAndAFolderWithoutAKnownCommand() {
        XCTAssertEqual(
            reinstallNotes(Fixture.review([folder("atlas/node_modules", 500, command: "npm ci")])),
            ["1 dependency folder · \(size(500)). Reinstall with npm ci."]
        )
        XCTAssertEqual(
            reinstallNotes(Fixture.review([folder("atlas/node_modules", 500, command: nil)])),
            ["1 dependency folder · \(size(500)). Reinstall before you work on those projects."]
        )
    }

    func testACutSizeIsALowerBound() {
        let review = Fixture.review([
            folder("atlas/node_modules", 500, command: "npm ci", isSizeComplete: false),
            folder("harbor/node_modules", 400, command: "npm ci"),
        ])

        XCTAssertEqual(reinstallNotes(review), ["2 dependency folders · ≥ \(size(900)). Reinstall with npm ci."])
    }

    func testNoLineWithoutDependencyFolders() {
        let review = Fixture.review([
            Fixture.finding("Cache", Fixture.large),
            Fixture.finding("Build", Fixture.large, category: .projectArtifacts),
            // Another category's folder of that name is not a project's dependencies.
            ScanFinding(
                category: .userCaches, riskLevel: .safe, reason: "test", path: Fixture.root + "/Tool/node_modules",
                sizeBytes: 5, lastUsed: nil, confidence: 1
            ),
        ])

        XCTAssertNil(review.dependencies)
        XCTAssertEqual(reinstallNotes(review), [])
    }

    func testTheLineIsAddedToTheOtherWarningsAndAnnounced() {
        let modules = folder("atlas/node_modules", 500, command: "npm ci")
        let site = Fixture.finding("Site", Fixture.small, risk: .review, category: .browserCaches)
        let backup = Fixture.onlyBackup("Backup", Fixture.large)
        let review = Fixture.review(
            [modules, site, backup], holds: .init(hot: [modules.path], onlyCopies: [backup.path])
        )

        let kinds = CleanTaskText.reviewNotes(review).map(\.kind)

        XCTAssertEqual(kinds.filter { $0 != .spotlight }, [.trash, .review, .reinstall, .recent])
        XCTAssertTrue(CleanTaskText.reviewNotes(review).contains { $0.text == "2 Review items. Check them first." })
        XCTAssertEqual(CleanTaskText.reviewWarnings(review), ["Only backup of Kim's iPhone"])
        XCTAssertTrue(CleanTaskText.reviewHeader(review).announcement.contains("Reinstall with npm ci."))
    }

    func testTheLineFollowsARefresh() {
        let modules = folder("atlas/node_modules", 500, command: "npm ci")
        let venv = folder("pier/.venv", 300, command: "uv sync")

        let review = Fixture.review([modules, venv]).refreshed(.init(holds: .init(projectHeld: [modules.path])))

        XCTAssertEqual(reinstallNotes(review), ["1 dependency folder · \(size(300)). Reinstall with uv sync."])
    }
}
