import Darwin
import XCTest
@testable import PareCore

/// What the activity walk must not miss: an edit it overlooks would offer a project in use.
final class ProjectActivityWalkTests: XCTestCase {

    private var root: URL!
    private let now = Date()
    private let day: TimeInterval = 24 * 60 * 60

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_activity_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        chmod(root.appending(path: "locked-project/locked").path, 0o755)
        try? FileManager.default.removeItem(at: root)
    }

    func testEditInAHiddenFileOrAPackageCounts() throws {
        let edited = [
            ".env", ".github/workflows/ci.yml", "Demo.app/Contents/Info.plist",
            "Assets.xcassets/icon.png", "Sketch.playground/Contents.swift",
        ]
        for (index, file) in edited.enumerated() {
            let project = try makeIdleProject("project-\(index)")
            XCTAssertTrue(isIdle(project), "control: \(file)")

            try write(project.appending(path: file), ageDays: 1)

            XCTAssertEqual(try activityDays(project), 1, accuracy: 0.01, file)
            XCTAssertFalse(isIdle(project), file)
        }
    }

    func testUnreadableSubfolderCountsAsActive() throws {
        try XCTSkipIf(geteuid() == 0, "root reads every folder")
        let project = try makeIdleProject("locked-project")
        try write(project.appending(path: "locked/old.txt"), ageDays: 30)
        XCTAssertTrue(isIdle(project), "control: readable")

        chmod(project.appending(path: "locked").path, 0)

        XCTAssertNil(ScanPolicy.projectActivityDate(projectRoot: project))
        XCTAssertFalse(isIdle(project))
    }

    func testLinksAreNotFollowed() throws {
        let project = try makeIdleProject("linked")
        let outside = root.appending(path: "outside")
        try write(outside.appending(path: "fresh.txt"), ageDays: 0)
        let links = ["folder": outside, "file": outside.appending(path: "fresh.txt"), "loop": project]
        for (name, target) in links {
            try FileManager.default.createSymbolicLink(at: project.appending(path: name), withDestinationURL: target)
        }

        XCTAssertEqual(try activityDays(project), 30, accuracy: 0.01)
    }

    func testProjectReachedThroughALinkIsUnknown() throws {
        let link = root.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: try makeIdleProject("real"))

        XCTAssertNil(ScanPolicy.projectActivityDate(projectRoot: link))
    }

    func testEntryBudgetIsExact() throws {
        let project = try makeIdleProject("counted")

        // package-lock.json, node_modules, src and src/main.txt.
        XCTAssertNotNil(ScanPolicy.projectActivityDate(projectRoot: project, entryBudget: 4))
        XCTAssertNil(ScanPolicy.projectActivityDate(projectRoot: project, entryBudget: 3))
    }

    func testDeadlinePassedDuringTheWalkCountsAsActive() throws {
        let project = try makeIdleProject("slow")
        XCTAssertNil(activityWithClockJumpAfterStart(project).date, "seen at the end of a small project")

        let interval = ScanPolicy.projectActivityDeadlineCheckInterval
        for index in 0..<(interval * 2 + 1) {
            try write(project.appending(path: "data/\(index).txt"), ageDays: 30)
        }
        let large = activityWithClockJumpAfterStart(project)
        XCTAssertNil(large.date)
        XCTAssertEqual(large.clockReads, 3, "stopped at the first check, not at the end")
    }

    // MARK: - Helpers

    /// The first two clock reads set and check the deadline; every later one is past it.
    private func activityWithClockJumpAfterStart(_ project: URL) -> (date: Date?, clockReads: Int) {
        var reads = 0
        let date = ScanPolicy.projectActivityDate(projectRoot: project, timeBudget: 2, now: {
            reads += 1
            return reads <= 2 ? now : now.addingTimeInterval(3)
        })
        return (date, reads)
    }

    private func activityDays(_ project: URL) throws -> Double {
        let activity = try XCTUnwrap(ScanPolicy.projectActivityDate(projectRoot: project))
        return now.timeIntervalSince(activity) / day
    }

    private func isIdle(_ project: URL) -> Bool {
        ScanPolicy.isReclaimableProjectDependency(
            project.appending(path: "node_modules"), registeredRootPaths: [root.path], tier: .critical, now: now
        )
    }

    private func makeIdleProject(_ name: String) throws -> URL {
        let project = root.appending(path: name)
        for file in ["package-lock.json", "src/main.txt", "node_modules/pkg.js"] {
            try write(project.appending(path: file), ageDays: 30)
        }
        return project
    }

    private func write(_ url: URL, ageDays: Double) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-ageDays * day)], ofItemAtPath: url.path
        )
    }
}
