import XCTest
@testable import PareCore

/// Only the reviewed link may go, never its target, never another file at its path, never without an undo record.
/// Links, records and "Trash" are temporary folders.
final class LeftoverCommandRemoverTests: XCTestCase {
    private var root: URL!
    private var home: URL { root.appending(path: "home") }
    private var bin: URL { root.appending(path: "usr/local/bin") }
    private var applications: URL { root.appending(path: "Applications") }
    private var trash: URL { root.appending(path: "Trash") }
    private var records: URL { root.appending(path: "transactions") }
    private var store: CleanupTransactionStore { CleanupTransactionStore(directory: records) }

    override func setUpWithError() throws {
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_remover_\(UUID().uuidString)")
        for folder in [home, bin, applications, trash, records] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        for folder in [bin, records] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private func target(_ name: String) -> String { applications.path + "/Lantern.app/Contents/bin/" + name }

    @discardableResult
    private func link(_ name: String, in folder: URL? = nil, to target: String? = nil) throws -> URL {
        let url = (folder ?? bin).appending(path: name)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: target ?? self.target(name))
        return url
    }

    private func destination(of url: URL) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func remover(
        exclusions: ExclusionList? = .empty, userID: uid_t = getuid(), trashItem: (@Sendable (URL) throws -> URL?)? = nil
    ) -> LeftoverCommandRemover {
        let trash = self.trash
        return LeftoverCommandRemover(
            finder: LeftoverCommandFinder(
                environment: ScanEnvironment(
                    homeDirectory: home, tempDirectory: root, systemApplicationDirectories: [applications],
                    systemCommandDirectories: [bin]
                ),
                isOnStartupDisk: { _ in true }
            ),
            store: store, exclusionsProvider: { exclusions }, userID: userID,
            trashItem: trashItem ?? { try FakeTrash.move($0, into: trash) }
        )
    }

    private func exclusion(of url: URL) -> ExclusionList { ExclusionList(entries: [ExclusionEntry(path: url.path)]) }

    // MARK: - Only the link

    func testTheLinkGoesToTheTrashAndIsRecorded() async throws {
        let lantern = try link("lantern")
        try Data("mine".utf8).write(to: bin.appending(path: "other"))
        let remover = remover()
        let listed = await remover.list()
        XCTAssertEqual(listed.map(\.hold), [nil])

        let outcomes = await remover.remove(listed)

        XCTAssertEqual(outcomes, [lantern.path: .trashed])
        XCTAssertEqual(try names(in: bin), ["other"])
        XCTAssertEqual(destination(of: trash.appending(path: "lantern")), target("lantern"))
        let record = try XCTUnwrap(try store.loadAll().first)
        XCTAssertEqual(record.profileName, LeftoverCommandRemover.recordName)
        XCTAssertEqual(record.items.map(\.originalPath), [lantern.path])
        XCTAssertEqual(record.items.map(\.route), [.trash])
        XCTAssertEqual(record.items.first?.place(), .inTrash)
    }

    func testATargetThatComesBackIsNeverTouched() async throws {
        let lantern = try link("lantern")
        let remover = remover()
        let listed = await remover.list()
        try FileManager.default.createDirectory(atPath: target("lantern"), withIntermediateDirectories: true)

        let outcomes = await remover.remove(listed)

        XCTAssertEqual(outcomes, [lantern.path: .changed])
        XCTAssertEqual(destination(of: lantern), target("lantern"))
        XCTAssertEqual(try names(in: trash), [])
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    /// The folder it leads to appears after the last check, so the move sees a link that works.
    func testATargetThatComesBackDuringTheMoveStays() async throws {
        let lantern = try link("lantern")
        let (trash, target) = (self.trash, self.target("lantern"))
        let remover = remover(trashItem: { url in
            try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
            XCTAssertFalse(url.absoluteString.hasSuffix("/"), "A trailing slash names the target")
            return try FakeTrash.move(url, into: trash)
        })

        let outcomes = await remover.remove(await remover.list())

        XCTAssertEqual(outcomes, [lantern.path: .trashed])
        XCTAssertTrue(FileManager.default.fileExists(atPath: target))
        XCTAssertEqual(destination(of: trash.appending(path: "lantern")), target)
    }

    // MARK: - Another item in its place

    func testWhatReplacedTheLinkBeforeTheMoveStays() async throws {
        let sameAgain = try link("same-again"), file = try link("file"), repointed = try link("repointed"), gone = try link("gone")
        let remover = remover(trashItem: { _ in
            XCTFail("Nothing may move")
            return nil
        })
        let listed = await remover.list()
        XCTAssertEqual(listed.count, 4)
        for url in [sameAgain, file, repointed, gone] { try FileManager.default.removeItem(at: url) }
        try link("same-again")
        try Data("mine".utf8).write(to: file)
        try link("repointed", to: applications.path + "/Other.app/Contents/x")

        let outcomes = await remover.remove(listed)

        XCTAssertEqual(outcomes, [
            sameAgain.path: .changed, file.path: .changed, repointed.path: .changed, gone.path: .gone,
        ])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "mine")
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    func testAFileThatTakesTheLinksPlaceDuringTheMoveIsPutBack() async throws {
        let lantern = try link("lantern")
        let trash = self.trash
        let remover = remover(trashItem: { url in
            try FileManager.default.removeItem(at: url)
            try Data("mine".utf8).write(to: url)
            return try FakeTrash.move(url, into: trash)
        })

        let outcomes = await remover.remove(await remover.list())

        XCTAssertEqual(outcomes, [lantern.path: .changed])
        XCTAssertEqual(try String(contentsOf: lantern, encoding: .utf8), "mine")
        XCTAssertEqual(try names(in: trash), [])
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    func testAFileThatCannotGoBackIsInHistoryAndNothingIsOverwritten() async throws {
        let lantern = try link("lantern")
        let trash = self.trash
        let remover = remover(trashItem: { url in
            try FileManager.default.removeItem(at: url)
            try Data("first".utf8).write(to: url)
            let trashed = try FakeTrash.move(url, into: trash)
            try Data("second".utf8).write(to: url)
            return trashed
        })

        let outcomes = await remover.remove(await remover.list())

        XCTAssertEqual(outcomes, [lantern.path: .otherItemTrashed])
        XCTAssertEqual(try String(contentsOf: lantern, encoding: .utf8), "second")
        XCTAssertEqual(try String(contentsOf: trash.appending(path: "lantern"), encoding: .utf8), "first")
        XCTAssertEqual(try store.loadAll().first?.items.first?.place(), .inTrash)
    }

    func testARowWithoutAListedLinkIsNeverTaken() async throws {
        let lantern = try link("lantern")
        let command = LeftoverCommand(
            name: "lantern", appName: "Lantern", linkPath: lantern.path, target: target("lantern")
        )

        let outcomes = await remover().remove([LeftoverCommandStatus(command: command, hold: nil)])

        XCTAssertEqual(outcomes, [lantern.path: .changed])
        XCTAssertEqual(destination(of: lantern), target("lantern"))
    }

    // MARK: - Undo record

    func testTheRecordNamesTheLinkBeforeItMoves() async throws {
        let lantern = try link("lantern")
        let (trash, store) = (self.trash, self.store)
        let remover = remover(trashItem: { url in
            XCTAssertEqual(try store.loadAll().first?.items.map(\.originalPath), [url.path])
            return try FakeTrash.move(url, into: trash)
        })

        let outcomes = await remover.remove(await remover.list())

        XCTAssertEqual(outcomes, [lantern.path: .trashed])
    }

    func testNothingMovesWithoutARecord() async throws {
        let first = try link("a"), second = try link("b")
        let remover = remover()
        let listed = await remover.list()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: records.path)

        let outcomes = await remover.remove(listed)

        XCTAssertEqual(outcomes, [first.path: .notRecorded, second.path: .notRecorded])
        XCTAssertEqual(try names(in: bin), ["a", "b"])
        XCTAssertEqual(try names(in: trash), [])
    }

    func testALinkWhoseRecordFailsAfterTheMoveGoesBackAndTheRestStays() async throws {
        let first = try link("a"), second = try link("b")
        let (trash, records) = (self.trash, self.records)
        let remover = remover(trashItem: { url in
            let trashed = try FakeTrash.move(url, into: trash)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: records.path)
            return trashed
        })

        let outcomes = await remover.remove(await remover.list())

        XCTAssertEqual(outcomes, [first.path: .notRecorded, second.path: .notRecorded])
        XCTAssertEqual(try names(in: bin), ["a", "b"])
        XCTAssertEqual(destination(of: first), target("a"))
        XCTAssertEqual(try names(in: trash), [])
    }

    func testAMoveThatFailsLeavesNoRecord() async throws {
        let lantern = try link("lantern")
        let remover = remover(trashItem: { _ in throw CocoaError(.fileWriteNoPermission) })

        let outcomes = await remover.remove(await remover.list())

        XCTAssertEqual(outcomes, [lantern.path: .failed])
        XCTAssertEqual(destination(of: lantern), target("lantern"))
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    // MARK: - Restore

    func testARestorePutsTheLinkBackDangling() async throws {
        let lantern = try link("lantern")
        let remover = remover()
        _ = await remover.remove(await remover.list())
        let record = try XCTUnwrap(try store.loadAll().first)

        let result = TrashRestorer(store: store).restore(record)

        XCTAssertEqual(result.restored, [lantern.path])
        XCTAssertEqual(destination(of: lantern), target("lantern"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lantern.path), "Its app is still gone")
        XCTAssertEqual(try names(in: trash), [])
        let listed = await remover.list()
        XCTAssertEqual(listed.map(\.hold), [nil], "It can be moved again")
    }

    func testARestoreNeverReplacesANewDanglingLink() async throws {
        let lantern = try link("lantern")
        let remover = remover()
        _ = await remover.remove(await remover.list())
        try link("lantern", to: "/nonexistent/new")
        let record = try XCTUnwrap(try store.loadAll().first)

        let result = TrashRestorer(store: store).restore(record)

        XCTAssertEqual(result.failed, [RestoreFailure(path: lantern.path, reason: .replaced)])
        XCTAssertEqual(destination(of: lantern), "/nonexistent/new")
        XCTAssertEqual(destination(of: trash.appending(path: "lantern")), target("lantern"))
    }

    // MARK: - Holds

    func testAnUnreadableExclusionListStopsEverything() async throws {
        let lantern = try link("lantern")
        let listed = await remover().list()
        let blind = remover(exclusions: nil)

        let held = await blind.list()
        let outcomes = await blind.remove(listed)

        XCTAssertEqual(held.map(\.hold), [.exclusionsUnreadable])
        XCTAssertEqual(outcomes, [lantern.path: .held(.exclusionsUnreadable)])
        XCTAssertEqual(try names(in: bin), ["lantern"])
        XCTAssertEqual(try store.loadAll().count, 0)
    }

    func testAnExcludedCommandStaysUnderEverySpellingOfItsFolder() async throws {
        let dotfiles = root.appending(path: "dotfiles/bin")
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appending(path: "bin"), withDestinationURL: dotfiles)
        let lantern = try link("lantern", in: dotfiles)
        let listed = await remover().list()
        let shown = home.appending(path: "bin/lantern")
        XCTAssertEqual(listed.map(\.command.linkPath), [shown.path])

        for excluded in [lantern, dotfiles, shown] {
            let remover = remover(exclusions: exclusion(of: excluded))
            let held = await remover.list()
            let outcomes = await remover.remove(listed)
            XCTAssertEqual(held.map(\.hold), [.excluded], excluded.path)
            XCTAssertEqual(held.map(\.terminalCommand), [nil])
            XCTAssertEqual(outcomes, [shown.path: .held(.excluded)], excluded.path)
        }
        XCTAssertEqual(destination(of: lantern), target("lantern"))
    }

    func testAFolderOfSomeoneElseIsLeftToTheTerminal() async throws {
        let lantern = try link("lantern")
        let listed = await remover().list()
        let stranger = remover(userID: getuid() + 1)

        let held = await stranger.list()
        let outcomes = await stranger.remove(listed)

        XCTAssertEqual(held.map(\.hold), [.notYours])
        XCTAssertEqual(held.map(\.terminalCommand), ["sudo rm '\(lantern.path)'"])
        XCTAssertEqual(outcomes, [lantern.path: .held(.notYours)])
        XCTAssertEqual(try names(in: bin), ["lantern"])
    }

    func testAFolderThatCannotBeWrittenIsNotTheUsers() async throws {
        try link("lantern")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bin.path)

        let held = await remover().list()

        XCTAssertEqual(held.map(\.hold), [.notYours])
    }

    func testOnlyTheOwnersFolderMayBeChanged() {
        func mayChange(_ folder: uid_t, sticky: Bool, link: uid_t) -> Bool {
            LeftoverCommandRemover.mayChange(folderOwner: folder, isSticky: sticky, linkOwner: link, userID: 501)
        }
        XCTAssertTrue(mayChange(501, sticky: false, link: 501))
        XCTAssertTrue(mayChange(501, sticky: false, link: 0), "An installer made the link in the user's folder")
        XCTAssertTrue(mayChange(501, sticky: true, link: 501))
        XCTAssertFalse(mayChange(501, sticky: true, link: 0))
        XCTAssertFalse(mayChange(0, sticky: false, link: 501))
    }

    // MARK: - Terminal line

    func testTheTerminalLineQuotesThePathAndRefusesHiddenCharacters() {
        func line(_ name: String) -> String? {
            LeftoverCommand(name: name, appName: "Tidepool", linkPath: "/usr/local/bin/" + name, target: "/x").terminalRemoval
        }
        XCTAssertEqual(line("tide"), "sudo rm '/usr/local/bin/tide'")
        XCTAssertEqual(line("tide's $(log) `x`; \"y\""), "sudo rm '/usr/local/bin/tide'\\''s $(log) `x`; \"y\"'")
        XCTAssertEqual(line("flûte"), "sudo rm '/usr/local/bin/flûte'")
        for hidden in ["tide\nrm", "tide\u{1B}[2K", "tide\u{202E}gol", "tide\u{2028}", "tide\u{200B}", "tide\u{7F}"] {
            XCTAssertNil(line(hidden), hidden.debugDescription)
        }
    }
}
