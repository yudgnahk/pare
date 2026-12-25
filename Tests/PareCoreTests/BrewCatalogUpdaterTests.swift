import XCTest
@testable import PareCore

final class BrewCatalogUpdaterTests: XCTestCase {

    private var cache: URL!

    override func setUpWithError() throws {
        cache = FileManager.default.temporaryDirectory.appendingPathComponent("BrewCache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cache.appendingPathComponent("api/internal"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: cache)
    }

    private func write(_ path: String, date: Date) throws {
        let url = cache.appendingPathComponent(path)
        try Data().write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func testLastUpdatedIsTheDateOfTheListItself() throws {
        let updater = BrewCatalogUpdater(runner: BrewRunner(brewPath: "/fake/bin/brew"), cacheDirectory: cache)
        XCTAssertNil(updater.lastUpdated())

        let old = Date(timeIntervalSince1970: 1_700_000_000)
        try write("api/cask.jws.json", date: old)
        XCTAssertEqual(updater.lastUpdated(), old)

        let current = old.addingTimeInterval(86_400)
        try write("api/internal/packages.arm64_tahoe.jws.json", date: current)
        // Written by other commands too, so it says nothing about the list.
        try write("api/internal/executables.txt", date: current.addingTimeInterval(86_400))
        XCTAssertEqual(updater.lastUpdated(), current)
    }

    func testUpdateRunsBrewUpdateAndReportsFailure() async throws {
        let lines = LockedLines()
        let working = ScriptedBrew { _ in ScriptedBrew.ok("==> Updating Homebrew...\nAlready up-to-date.") }
        try await BrewCatalogUpdater(runner: working.runner, cacheDirectory: cache).update { lines.append($0) }
        XCTAssertEqual(working.commands, [["update"]])
        XCTAssertEqual(lines.all, ["==> Updating Homebrew...", "Already up-to-date."])

        let offline = ScriptedBrew { _ in
            ProcessResult(standardOutput: "", standardError: "Error: Fetching /opt/homebrew failed!", exitCode: 1)
        }
        do {
            try await BrewCatalogUpdater(runner: offline.runner, cacheDirectory: cache).update { _ in }
            XCTFail("offline must not look updated")
        } catch BrewError.failed(let code, _) {
            XCTAssertEqual(code, 1)
        }
    }

    private final class LockedLines: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        var all: [String] { lock.withLock { stored } }
        func append(_ line: String) { lock.withLock { stored.append(line) } }
    }
}
