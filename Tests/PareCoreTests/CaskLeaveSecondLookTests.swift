import XCTest
@testable import PareCore

/// Right before `brew uninstall`, Leave Homebrew asks the process list whether anything runs from the app.
final class CaskLeaveSecondLookTests: XCTestCase {
    private static let helperPath = "Contents/Frameworks/Paint Helper.app/Contents/MacOS/Paint Helper"

    private struct Outcome {
        let refusal: CaskLeaveError?
        let isUninstalled: Bool
        let marker: String?
        let stagedFolders: [String]
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false

        func set() { lock.withLock { isSet = true } }
        var value: Bool { lock.withLock { isSet } }
    }

    /// `running` gets the app's folder and returns the process list of the second look; the app list stays empty.
    private func leave(sendsSignals: Bool = false, running: (URL) -> [String]?) async throws -> Outcome {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveLook-\(UUID().uuidString)")
        let app = root.appendingPathComponent("Applications/Paint.app")
        let marker = app.appendingPathComponent("Contents/MacOS/Paint")
        try fm.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "keep".write(to: marker, atomically: true, encoding: .utf8)
        let helper = app.appendingPathComponent(Self.helperPath)
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "helper".write(to: helper, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: root) }
        let token = "paint-\(UUID().uuidString)"
        let uninstalled = Flag()
        let leaver = CaskLeaveHomebrew(
            applicationSearchPaths: [], fileManager: fm, uninstall: { _ in uninstalled.set() },
            records: .unchanged, runningApps: FixedRunningAppsList(apps: []), runningExecutables: FixedRunningExecutables(paths: running(app)),
            quitter: NoAppQuitter()
        )
        let cask = BrewCask(
            token: token, version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            installedAppPaths: [app.path], canLeaveHomebrew: true, sendsSignals: sendsSignals
        )
        var refusal: CaskLeaveError?
        do {
            _ = try await leaver.leave(cask: cask)
        } catch {
            refusal = try XCTUnwrap(error as? CaskLeaveError)
        }
        let staged = try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path).filter { $0.contains(token) }
        return Outcome(
            refusal: refusal, isUninstalled: uninstalled.value, marker: try? String(contentsOf: marker, encoding: .utf8),
            stagedFolders: staged
        )
    }

    private func assertNothingChanged(_ outcome: Outcome, _ message: String = "", line: UInt = #line) {
        XCTAssertFalse(outcome.isUninstalled, "brew uninstall must not run. \(message)", line: line)
        XCTAssertEqual(outcome.marker, "keep", "The app stays where it was. \(message)", line: line)
        XCTAssertEqual(outcome.stagedFolders, [], "Only the copies go. \(message)", line: line)
    }

    /// The app list saw nothing, before and after the copy; the process list sees the app.
    func testAnAppOpenedDuringTheCopyStopsTheLeave() async throws {
        for sendsSignals in [false, true] {
            let outcome = try await leave(sendsSignals: sendsSignals) { app in
                ["/usr/bin/true", app.appendingPathComponent("Contents/MacOS/Paint").path]
            }
            XCTAssertEqual(outcome.refusal, .partsRunning(["Paint"]), "signals: \(sendsSignals)")
            assertNothingChanged(outcome, "signals: \(sendsSignals)")
        }
    }

    /// A helper deep in the bundle counts: Homebrew would delete it under itself too.
    func testAHelperInsideTheBundleStopsTheLeave() async throws {
        let outcome = try await leave { app in
            [app.appendingPathComponent(Self.helperPath).path]
        }
        XCTAssertEqual(outcome.refusal, .partsRunning(["Paint Helper"]))
        assertNothingChanged(outcome)
    }

    func testAnUnreadableProcessListStopsTheLeave() async throws {
        let outcome = try await leave { _ in nil }
        XCTAssertEqual(outcome.refusal, .cannotCheckOpen(["Paint"]))
        assertNothingChanged(outcome)
    }

    /// Whole path components: "Paint.app" is not open because "Paint.app.old" is.
    func testOtherProgramsDoNotStopTheLeave() async throws {
        let outcome = try await leave { app in
            ["/usr/bin/true", app.path + ".old/Contents/MacOS/Paint", app.deletingLastPathComponent().path + "/Draw.app/Contents/MacOS/Draw"]
        }
        XCTAssertNil(outcome.refusal)
        XCTAssertTrue(outcome.isUninstalled)
        XCTAssertEqual(outcome.marker, "keep", "The app is back in its place")
        XCTAssertEqual(outcome.stagedFolders, [])
    }

    func testTheRefusalsSayThatNothingChanged() {
        XCTAssertEqual(
            CaskLeaveError.partsRunning(["Paint"]).localizedDescription,
            "Still running from the app: Paint. Quit it and try again. Nothing was changed."
        )
        XCTAssertEqual(
            CaskLeaveError.partsRunning(["Paint", "Draw"]).localizedDescription,
            "Still running from the app: Paint, Draw. Quit them and try again. Nothing was changed."
        )
        XCTAssertEqual(
            CaskLeaveError.cannotCheckOpen(["Paint"]).localizedDescription,
            "Pare could not check whether Paint is open. Nothing was changed."
        )
        XCTAssertEqual(
            CaskLeaveError.cannotCheckOpen(["Paint", "Draw"]).localizedDescription,
            "Pare could not check whether Paint, Draw are open. Nothing was changed."
        )
    }
}
