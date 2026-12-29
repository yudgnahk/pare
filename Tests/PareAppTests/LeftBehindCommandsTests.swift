import PareCore
import XCTest
@testable import PareApp

/// The one button that moves the commands of removed apps, from the question to the result.
@MainActor
final class LeftBehindCommandsTests: XCTestCase {
    private var fixture: HermeticCleanupFixture!
    private var bin: URL { fixture.homeDirectory.appending(path: "bin") }
    private var applications: URL { fixture.homeDirectory.appending(path: "Applications") }

    override func setUp() async throws {
        fixture = try HermeticCleanupFixture(name: "LeftBehindCommands")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        fixture.remove()
    }

    private func addLink(_ name: String) throws {
        try FileManager.default.createSymbolicLink(
            atPath: bin.appending(path: name).path, withDestinationPath: applications.path + "/Lantern.app/Contents/bin/" + name
        )
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func remover() -> LeftoverCommandRemover {
        let trash = fixture.trashDirectory
        return LeftoverCommandRemover(
            finder: LeftoverCommandFinder(
                environment: ScanEnvironment(
                    homeDirectory: fixture.homeDirectory, systemApplicationDirectories: [], systemCommandDirectories: []
                ),
                isOnStartupDisk: { _ in true }
            ),
            store: fixture.store, exclusionsProvider: { .empty },
            trashItem: { url in
                let destination = trash.appending(path: url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            }
        )
    }

    private func loaded(_ names: [String]) async throws -> LeftBehindViewModel {
        for name in names { try addLink(name) }
        let model = LeftBehindKit.model(HdiutilStub(isAttached: false), commands: remover())
        model.reload()
        try await waitUntil { model.commands.count == names.count }
        return model
    }

    private func waitUntil(_ isDone: () -> Bool) async throws {
        for _ in 0..<100 where !isDone() { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(isDone())
    }

    func testNothingMovesBeforeTheQuestionIsAnswered() async throws {
        let model = try await loaded(["lantern"])

        model.confirmRemoval()
        XCTAssertTrue(model.removing.isEmpty, "No question was open")
        model.requestRemoval()
        XCTAssertEqual(model.pendingRemoval, model.commands)
        model.cancelRemoval()
        model.confirmRemoval()

        XCTAssertTrue(model.removing.isEmpty)
        XCTAssertEqual(try names(in: bin), ["lantern"])
    }

    func testEveryCommandMovesAndTheEndIsSaidOnce() async throws {
        let model = try await loaded(["lantern", "lantern-helper"])
        var spoken: [String] = []
        model.announce = { spoken.append($0) }

        model.requestRemoval()
        model.confirmRemoval()
        XCTAssertEqual(model.removing, model.commands)
        XCTAssertEqual(model.commands.map { model.state(of: $0) }, [.moving, .moving])
        try await waitUntil { model.removing.isEmpty }

        XCTAssertEqual(model.commands.map { model.state(of: $0) }, [.trashed, .trashed])
        XCTAssertTrue(model.removable.isEmpty)
        XCTAssertEqual(spoken, ["2 commands moved to the Trash."])
        XCTAssertEqual(try names(in: bin), [])
        XCTAssertEqual(try names(in: fixture.trashDirectory), ["lantern", "lantern-helper"])
    }

    func testHistoryPutsTheLinksBack() async throws {
        let model = try await loaded(["lantern", "lantern-helper"])
        model.requestRemoval()
        model.confirmRemoval()
        try await waitUntil { model.removing.isEmpty }
        let history = HistoryViewModel(store: fixture.store, engine: fixture.makeEngine())
        let record = try XCTUnwrap(history.transactions.first)

        await history.restoreAll(in: record)

        XCTAssertNil(history.errorMessage)
        XCTAssertEqual(try names(in: bin), ["lantern", "lantern-helper"])
        model.reload()
        try await waitUntil { model.removable.count == 2 }
    }

    func testOnlyTheRowsOfTheQuestionMove() async throws {
        let model = try await loaded(["lantern"])
        model.requestRemoval()
        try addLink("lantern-late")

        model.confirmRemoval()
        try await waitUntil { model.removing.isEmpty }

        XCTAssertEqual(try names(in: bin), ["lantern-late"])
    }

    func testAChangedListClosesTheQuestion() async throws {
        let model = try await loaded(["lantern"])
        model.requestRemoval()
        try addLink("lantern-late")

        model.reload()
        try await waitUntil { model.commands.count == 2 }

        XCTAssertNil(model.pendingRemoval)
    }

    func testARunningTaskHoldsTheQuestionAndTheMove() async throws {
        let model = try await loaded(["lantern"])
        let waiting = "Waiting for “Uninstalling 2 of 5”."
        model.busyCheck = { "Uninstalling 2 of 5" }
        model.requestRemoval()
        XCTAssertNil(model.pendingRemoval)
        XCTAssertEqual(model.removalNote, waiting)

        model.busyCheck = { nil }
        model.requestRemoval()
        XCTAssertNil(model.removalNote)
        model.busyCheck = { "Uninstalling 2 of 5" }
        model.confirmRemoval()

        XCTAssertTrue(model.removing.isEmpty)
        XCTAssertEqual(model.removalNote, waiting)
        XCTAssertEqual(try names(in: bin), ["lantern"])
    }

    func testThePageHasOneQuestionOpen() async throws {
        let list = try await loaded(["lantern"])
        let page = MaintenanceViewModel(leftBehind: list)
        XCTAssertNil(page.openQuestionID)

        page.requestRun(MaintenanceCatalog.restartFinder)
        list.requestRemoval()
        XCTAssertNil(page.pendingConfirmation)
        XCTAssertEqual(page.openQuestionID, MaintenanceViewModel.commandsQuestionID)

        page.requestRun(MaintenanceCatalog.restartFinder)
        XCTAssertNil(list.pendingRemoval)
        XCTAssertEqual(page.openQuestionID, MaintenanceCatalog.restartFinder.id)

        list.requestRemoval()
        page.cancelPending()
        XCTAssertNil(page.openQuestionID)
        XCTAssertNil(list.pendingRemoval)
    }

    func testRowsPareMayNotTakeSayWhy() {
        let model = LeftBehindKit.quiet()
        let commands = SnapshotFixtures.leftoverCommands
        model.applySnapshot(images: [], commands: commands)

        XCTAssertEqual(model.removable.map(\.command.name), ["lantern", "lantern-helper"])
        XCTAssertEqual(model.terminalCommands, ["sudo rm '/usr/local/bin/tide'", "sudo rm '/usr/local/bin/tide'\\''s-log'"])
        XCTAssertEqual(
            commands.map { model.state(of: $0) },
            [nil, nil, "Needs an administrator.", "Needs an administrator.", "Excluded by you."]
                .map { LeftBehindViewModel.CommandState.listed(note: $0) }
        )

        model.applySnapshot(images: [], commands: commands, outcomes: SnapshotFixtures.leftoverOutcomes)
        XCTAssertEqual(model.state(of: commands[1]), .stayed(reason: "It changed. Open this page again."))
        XCTAssertTrue(model.removable.isEmpty)
    }

    func testTheEndSaysHowManyMoved() {
        XCTAssertEqual(LeftBehindText.announcement(of: [.trashed]), "1 command moved to the Trash.")
        XCTAssertEqual(LeftBehindText.announcement(of: [.trashed, .gone, .trashed]), "2 of 3 commands moved to the Trash.")
        XCTAssertEqual(
            LeftBehindText.announcement(of: [.held(.exclusionsUnreadable)]),
            "No command moved. Pare can't read your exclusion list."
        )
        XCTAssertEqual(LeftBehindText.question(count: 1), "Move 1 command to the Trash?")
    }
}
