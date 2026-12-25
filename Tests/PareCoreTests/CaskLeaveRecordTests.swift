import XCTest
@testable import PareCore

/// The list on screen can be old; a leave asks Homebrew again before it stages anything and looks once more before `brew uninstall`.
final class CaskLeaveRecordTests: XCTestCase {
    private struct Outcome {
        let error: Error?
        let isUninstalled: Bool
        let isAppKept: Bool
        let stagedFolders: [String]

        var refusal: CaskLeaveError? { error as? CaskLeaveError }
    }

    private struct Unreadable: Error {}

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var isSet = false

        func set() { lock.withLock { isSet = true } }
        var value: Bool { lock.withLock { isSet } }
    }

    private static let receipt = Data("first".utf8)

    /// The last answer repeats.
    private final class Receipts: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [Data?]

        init(_ answers: [Data?]) { self.answers = answers }

        func next() -> Data? { lock.withLock { answers.count > 1 ? answers.removeFirst() : answers[0] } }
    }

    private static func cask(
        _ token: String, _ app: URL, version: String = "1", names: [String] = ["Paint.app"], paths: [String]? = nil, canLeave: Bool = true
    ) -> BrewCask {
        BrewCask(
            token: token, version: version, autoUpdates: false, installedAppNames: names, installDate: nil,
            installedAppPaths: paths ?? [app.path], canLeaveHomebrew: canLeave
        )
    }

    /// `now` is what Homebrew says when it is asked again; it gets the token and the app's folder.
    private func leave(
        receipts: [Data?] = [CaskLeaveRecordTests.receipt], now: @escaping @Sendable (String, URL) throws -> BrewCask?
    ) async throws -> Outcome {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LeaveRecord-\(UUID().uuidString)")
        let app = root.appendingPathComponent("Applications/Paint.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let token = "paint-\(UUID().uuidString)"
        let uninstalled = Flag()
        let answers = Receipts(receipts)
        let leaver = CaskLeaveHomebrew(
            applicationSearchPaths: [], fileManager: fm, uninstall: { _ in uninstalled.set() },
            records: CaskRecordReader(cask: { _ in try now(token, app) }, receipt: { _ in answers.next() }),
            runningApps: FixedRunningAppsList(apps: []), quitter: NoAppQuitter()
        )
        var failure: Error?
        do {
            _ = try await leaver.leave(cask: Self.cask(token, app))
        } catch {
            failure = error
        }
        return Outcome(
            error: failure, isUninstalled: uninstalled.value, isAppKept: fm.fileExists(atPath: app.path),
            stagedFolders: try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path).filter { $0.contains(token) }
        )
    }

    private func assertNothingChanged(_ outcome: Outcome, _ message: String, line: UInt = #line) {
        XCTAssertFalse(outcome.isUninstalled, message, line: line)
        XCTAssertTrue(outcome.isAppKept, message, line: line)
        XCTAssertEqual(outcome.stagedFolders, [], message, line: line)
    }

    func testACaskThatIsNoLongerWhatWasListedStays() async throws {
        let cases: [(name: String, now: @Sendable (String, URL) -> BrewCask?)] = [
            ("another version", { Self.cask($0, $1, version: "2") }),
            ("a second app", {
                Self.cask($0, $1, names: ["Paint.app", "Draw.app"], paths: [$1.path, $1.path + "/../Draw.app"])
            }),
            ("another path", { Self.cask($0, $1, paths: [$1.path + "/../Other/Paint.app"]) }),
            ("not listed any more", { _, _ in nil }),
        ]
        for testCase in cases {
            let outcome = try await leave(now: testCase.now)
            guard case .caskChanged = outcome.refusal else {
                XCTFail("\(testCase.name): \(String(describing: outcome.error))")
                continue
            }
            assertNothingChanged(outcome, testCase.name)
        }
    }

    /// The same version can still have gained a file that Pare would not stage.
    func testACaskThatCanNoLongerLeaveStays() async throws {
        let outcome = try await leave { Self.cask($0, $1, canLeave: false) }
        guard case .cannotKeepApp = outcome.refusal else { return XCTFail("\(String(describing: outcome.error))") }
        assertNothingChanged(outcome, "can't leave")
    }

    func testAnUnreadableRecordStopsTheLeave() async throws {
        let unread = try await leave { _, _ in throw Unreadable() }
        guard case .cannotReadCask = unread.refusal else { return XCTFail("\(String(describing: unread.error))") }
        assertNothingChanged(unread, "Homebrew did not answer")

        let noReceipt = try await leave(receipts: [nil]) { Self.cask($0, $1) }
        guard case .cannotReadCask = noReceipt.refusal else { return XCTFail("\(String(describing: noReceipt.error))") }
        assertNothingChanged(noReceipt, "no receipt")
    }

    /// Every install and upgrade writes a new receipt; it is compared after the copy, right before the command.
    func testAnUpgradeDuringTheCopyStopsTheLeave() async throws {
        for second in [Data("second".utf8), nil] {
            let outcome = try await leave(receipts: [Self.receipt, second]) { Self.cask($0, $1) }
            guard case .caskChanged = outcome.refusal else { return XCTFail("\(String(describing: outcome.error))") }
            assertNothingChanged(outcome, "receipt: \(second.map { "\($0.count) bytes" } ?? "gone")")
        }
    }

    func testACaskThatIsTheSameLeaves() async throws {
        let outcome = try await leave { Self.cask($0, $1) }
        XCTAssertNil(outcome.error)
        XCTAssertTrue(outcome.isUninstalled)
        XCTAssertTrue(outcome.isAppKept)
    }

    func testTheRefusalsSayWhatToDo() {
        XCTAssertEqual(
            CaskLeaveError.caskChanged(token: "paint").localizedDescription,
            "Homebrew changed paint after Pare listed it. Pare left everything as it is. Close this and try again."
        )
        XCTAssertEqual(
            CaskLeaveError.cannotReadCask(token: "paint").localizedDescription,
            "Pare could not ask Homebrew about paint again. Nothing was changed."
        )
    }
}
