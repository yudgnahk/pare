import AppKit
import Combine
import XCTest
import PareCore
@testable import PareApp

/// Stands in for History's restore: records what it was asked and answers from a script.
@MainActor
final class RestoreLog {
    struct Call: Equatable {
        let id: UUID
        let onlyPaths: Set<String>?
    }

    private(set) var calls: [Call] = []
    var isHeld = false
    /// Answer by record ID; the first of a list is used once, the last one stays.
    var answers: [UUID: [RecordRestore]] = [:]
    var fallback: RecordRestore = .unreadable

    func restore(_ id: UUID, _ onlyPaths: Set<String>?) async -> RecordRestore {
        calls = calls + [Call(id: id, onlyPaths: onlyPaths)]
        while isHeld { try? await Task.sleep(nanoseconds: 5_000_000) }
        guard let scripted = answers[id], let next = scripted.first else { return fallback }
        if scripted.count > 1 { answers[id] = Array(scripted.dropFirst()) }
        return next
    }
}

/// Homebrew still lists every removed app; its answer can be held back.
final class ListedCaskRecords: CaskRecordCleaning, @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    private var answers = 0
    private var isHeld: Bool

    init(held: Bool = false) { isHeld = held }

    var asked: [String] { lock.withLock { paths } }
    var answered: Int { lock.withLock { answers } }
    func release() { lock.withLock { isHeld = false } }

    func state(forRemovedApp path: String) async throws -> CaskRecordState {
        lock.withLock { paths.append(path) }
        while lock.withLock({ isHeld }) { try await Task.sleep(nanoseconds: 5_000_000) }
        lock.withLock { answers += 1 }
        return .listed(token: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent.lowercased())
    }

    func removeRecord(token: String, forRemovedApp path: String) async throws {}
}

@MainActor
final class UninstallUndoTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private func report(restored: [String], failed: [RestoreFailure] = [], saveError: String? = nil) -> RecordRestore {
        let record = CleanupTransaction(profileName: "Uninstall", isDryRun: false, items: [])
        return .report(RestoreReport(result: RestoreResult(
            restored: restored, failed: failed, record: record, recordSaveError: saveError
        )))
    }

    /// The app and its cache, as "Keep data" moves them.
    private func everything(of name: String) -> [String] { [Kit.app(name).path, Kit.cachePath(name)] }

    /// A model whose uninstalls write records, with every restore answered in full.
    private func makeModel(
        _ names: [String], uninstaller: RecordingUninstaller? = nil, homebrewIsBusy: Bool = false
    ) -> (AppManagerViewModel, RecordingUninstaller, RestoreLog) {
        let uninstaller = uninstaller ?? RecordingUninstaller(savingRecords: true)
        let model = Kit.model(apps: names, uninstaller: uninstaller, homebrewIsBusy: homebrewIsBusy)
        let log = RestoreLog()
        model.restoreRecord = { id, paths in await log.restore(id, paths) }
        return (model, uninstaller, log)
    }

    private func uninstall(_ model: AppManagerViewModel) async throws {
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
    }

    private func answerInFull(_ log: RestoreLog, _ uninstaller: RecordingUninstaller) {
        log.answers = Dictionary(uniqueKeysWithValues: uninstaller.records.map { ($0.id, [report(restored: everything(of: $0.app))]) })
    }

    private func header(_ model: AppManagerViewModel) throws -> (title: String, facts: String) {
        let batch = try XCTUnwrap(model.uninstallBatch)
        let (state, outcomes, records) = (model.uninstallState, model.uninstallOutcomes, model.uninstallRecords)
        return (
            UninstallTaskText.title(batch: batch, state: state, outcomes: outcomes, records: records),
            UninstallTaskText.facts(batch: batch, state: state, outcomes: outcomes, records: records)
        )
    }

    // MARK: - Order and reach

    func testUndoRestoresEveryRecordOfTheTaskNewestFirst() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool", "Lumen", "Driftwood"])
        try await uninstall(model)
        XCTAssertTrue(model.apps.isEmpty)
        XCTAssertEqual(model.uninstallRecords.map(\.id), uninstaller.records.map(\.id))
        answerInFull(log, uninstaller)
        XCTAssertTrue(model.canUndoUninstall)

        model.undoUninstall()

        XCTAssertEqual(model.uninstallState, .undoing)
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(log.calls.map(\.id), uninstaller.records.reversed().map(\.id))
        XCTAssertEqual(log.calls.map(\.onlyPaths), [nil, nil, nil])
        XCTAssertEqual(Set(model.apps.map(\.name)), ["Tidepool", "Lumen", "Driftwood"], "the apps are listed again")
        XCTAssertEqual(try header(model).title, "Put back 6 items")
        XCTAssertEqual(try header(model).facts, "Everything is back where it was.")
        XCTAssertFalse(model.canUndoUninstall, "nothing is left to put back")
        XCTAssertTrue(model.undoQueue.isEmpty)
    }

    func testUndoCoversARecordFromQuitAndContinue() async throws {
        let uninstaller = RecordingUninstaller(refusingOnce: ["Lumen"], savingRecords: true)
        let (model, _, log) = makeModel(["Tidepool", "Lumen"], uninstaller: uninstaller)
        let lumen = model.apps[1]
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.quittableAppIDs.contains(lumen.id) }
        model.quitAndContinue(lumen)
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(uninstaller.records.map(\.app), ["Tidepool", "Lumen"])
        answerInFull(log, uninstaller)

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(log.calls.map(\.id), uninstaller.records.reversed().map(\.id))
        XCTAssertEqual(try header(model).title, "Put back 4 items")
    }

    func testUndoCoversARecordFromTryAgain() async throws {
        let uninstaller = RecordingUninstaller(refusingOnce: ["Lumen"], savingRecords: true)
        let (model, _, log) = makeModel(["Tidepool", "Lumen"], uninstaller: uninstaller)
        try await uninstall(model)
        model.retryRefusedApps()
        try await Kit.waitUntil { model.canConfirmUninstall }
        XCTAssertEqual(model.uninstallRecords.count, 1, "Try Again keeps the record of the first run")
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        answerInFull(log, uninstaller)

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(log.calls.map(\.id), uninstaller.records.reversed().map(\.id))
        XCTAssertEqual(log.calls.count, 2)
        XCTAssertEqual(Set(model.apps.map(\.name)), ["Tidepool", "Lumen"])
    }

    func testANewTaskStartsWithoutTheOldRecords() async throws {
        let (model, _, _) = makeModel(["Tidepool"])
        try await uninstall(model)
        XCTAssertEqual(model.uninstallRecords.count, 1)

        model.leaveTask()

        XCTAssertTrue(model.uninstallRecords.isEmpty)
        XCTAssertFalse(model.canUndoUninstall)
    }

    func testARunThatMovedNothingOffersNoUndo() async throws {
        let uninstaller = RecordingUninstaller(refusingOnce: ["Tidepool"], savingRecords: true)
        let (model, _, log) = makeModel(["Tidepool"], uninstaller: uninstaller)
        try await uninstall(model)

        XCTAssertFalse(model.canUndoUninstall)
        model.undoUninstall()
        XCTAssertEqual(model.uninstallState, .finished)
        XCTAssertTrue(log.calls.isEmpty)
    }

    // MARK: - Partial restore

    func testAPartialRestoreSaysSoAndASecondUndoTakesOnlyWhatCanStillWork() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool"])
        let app = model.apps[0]
        try await Kit.openReview(model)
        model.setChoice(.removeFoundData, for: try XCTUnwrap(model.uninstallBatch?.items.first))
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        let id = try XCTUnwrap(uninstaller.records.first?.id)
        let (cache, support) = (Kit.cachePath("Tidepool"), Kit.supportPath("Tidepool"))
        let gone = RestoreFailure(path: support, reason: .notInTrash)
        log.answers = [id: [
            report(restored: [app.path], failed: [RestoreFailure(path: cache, reason: .replaced), gone]),
            report(restored: [cache]),
        ]]

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(try header(model).title, "Put back 1 of 3")
        XCTAssertEqual(try header(model).facts, "2 items were not put back.")
        XCTAssertEqual(model.apps.map(\.name), ["Tidepool"], "the bundle is back, so the app is listed")
        XCTAssertTrue(model.canUndoUninstall, "the replaced item can be tried again")

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(log.calls, [.init(id: id, onlyPaths: nil), .init(id: id, onlyPaths: [cache])])
        XCTAssertEqual(try header(model).title, "Put back 2 of 3")
        XCTAssertEqual(model.uninstallRecords.first?.undo?.failures, [gone], "what left the Trash is not asked for again")
        XCTAssertFalse(model.canUndoUninstall)
    }

    func testAnUnreadableRecordCountsAsNotPutBackAndCanBeTriedAgain() async throws {
        let (model, _, log) = makeModel(["Tidepool"])
        try await uninstall(model)

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(log.calls.count, 1)
        XCTAssertEqual(try header(model).title, "Put back 0 of 2")
        XCTAssertTrue(model.apps.isEmpty, "an app that is not back is not listed")
        XCTAssertTrue(model.canUndoUninstall)
        let summary = try XCTUnwrap(UninstallUndoSummary(model.uninstallRecords))
        XCTAssertEqual(summary.rowText, "Its undo record can't be read. Try History.")
    }

    func testAHistoryThatCouldNotBeSavedIsSaid() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool"])
        try await uninstall(model)
        let id = try XCTUnwrap(uninstaller.records.first?.id)
        log.answers = [id: [report(restored: everything(of: "Tidepool"), saveError: "disk full")]]

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(try header(model).facts, "History could not be saved.")
    }

    func testARestoredLaunchAgentIsNotPromisedToRun() {
        let agent = "/tmp/pare-test/Tidepool/LaunchAgents/com.test.tidepool.plist"
        let fresh = UninstallRecord(id: UUID(), appID: Kit.app("Tidepool").id, itemCount: 2)

        let undone = fresh.receiving(report(restored: [fresh.appID, agent]))

        XCTAssertEqual(undone.undo?.restoredAgents, 1)
        XCTAssertEqual(UninstallUndoSummary([undone])?.facts, "Background items start again at your next login.")
        XCTAssertEqual(UninstallUndoSummary([undone])?.title, "Put back 2 items")
    }

    // MARK: - Restored from History meanwhile

    func testUndoOfARecordHistoryRestoredSaysSo() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool"])
        let app = model.apps[0]
        try await uninstall(model)
        model.homebrewRecords = [app.id: .removable(token: "tidepool")]
        let id = try XCTUnwrap(uninstaller.records.first?.id)
        log.answers = [id: [.nothingLeft(alreadyBack: everything(of: "Tidepool"))]]

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(try header(model).title, "Already put back")
        XCTAssertEqual(try header(model).facts, "It was restored before. Undo changed nothing.")
        XCTAssertEqual(UninstallUndoSummary(model.uninstallRecords)?.rowText, "Already put back")
        XCTAssertFalse(model.canUndoUninstall)
        XCTAssertEqual(model.apps.map(\.name), ["Tidepool"], "it is back, so it is listed")
        XCTAssertTrue(model.homebrewRecords.isEmpty, "Homebrew is right to list it")
        XCTAssertEqual(model.shownUninstall?.hasProblems, false)
    }

    func testUndoPutsBackTheRestAndCountsWhatWasBack() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool"])
        let app = model.apps[0]
        try await uninstall(model)
        let id = try XCTUnwrap(uninstaller.records.first?.id)
        guard case .report(let rest, _) = report(restored: [Kit.cachePath("Tidepool")]) else { return XCTFail("no report") }
        log.answers = [id: [.report(rest, alreadyBack: [app.path])]]

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(try header(model).title, "Put back 1 item")
        XCTAssertEqual(try header(model).facts, "1 item was back already.")
        XCTAssertEqual(model.apps.map(\.name), ["Tidepool"])
    }

    func testASecondUndoDoesNotCallItsOwnItemsBackAlready() {
        let app = Kit.app("Tidepool")
        let cache = Kit.cachePath("Tidepool")
        let first = UninstallRecord(id: UUID(), appID: app.id, itemCount: 2).receiving(
            report(restored: [app.path], failed: [RestoreFailure(path: cache, reason: .replaced)])
        )

        let second = first.receiving(.nothingLeft(alreadyBack: [app.path, cache]))

        XCTAssertEqual(second.undo?.alreadyBack, [cache])
        XCTAssertEqual(second.failedCount, 0)
        XCTAssertEqual(UninstallUndoSummary([second])?.title, "Put back 1 item")
    }

    // MARK: - One at a time

    func testUndoWaitsForOtherWorkAndSaysWhy() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool"])
        try await uninstall(model)
        answerInFull(log, uninstaller)
        // A clean starts while the Result is open.
        model.busyCheck = { "Cleaning" }

        XCTAssertEqual(model.undoBlocker, "Waiting for “Cleaning”.")
        model.undoUninstall()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(model.uninstallState, .finished)
        XCTAssertTrue(log.calls.isEmpty)

        model.busyCheck = { nil }
        XCTAssertNil(model.undoBlocker)
        model.undoUninstall()
        XCTAssertEqual(model.uninstallState, .undoing)
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(log.calls.count, 1)
    }

    func testUndoWaitsForHomebrew() async throws {
        let (model, _, log) = makeModel(["Tidepool"], homebrewIsBusy: true)
        try await uninstall(model)

        XCTAssertEqual(model.undoBlocker, "Homebrew is busy. Try again in a moment.")
        model.undoUninstall()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(model.uninstallState, .finished)
        XCTAssertTrue(log.calls.isEmpty)
    }

    func testUndoWaitsWhileHomebrewRemovesARecordOfThisTask() async throws {
        let (model, _, log) = makeModel(["Tidepool"])
        let app = model.apps[0]
        try await uninstall(model)
        model.homebrewRecords = [app.id: .removing]

        model.undoUninstall()

        XCTAssertEqual(model.undoBlocker, "Homebrew is busy. Try again in a moment.")
        XCTAssertEqual(model.uninstallState, .finished)
        XCTAssertTrue(log.calls.isEmpty)
    }

    func testAnUndoIsProgressForEveryOtherTaskAndForQuit() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool"])
        let center = TaskCenter()
        center.attach(model)
        try await uninstall(model)
        answerInFull(log, uninstaller)
        XCTAssertNil(center.busyLabel(excluding: nil))
        let quitting = QuitKit(center: center)
        XCTAssertEqual(quitting.guardian.reply(), .terminateNow)
        log.isHeld = true

        model.undoUninstall()
        try await Kit.waitUntil { !log.calls.isEmpty }

        XCTAssertEqual(center.busyLabel(excluding: nil), "Undoing the uninstall")
        XCTAssertNil(center.busyLabel(excluding: model), "its own task is excused")
        XCTAssertEqual(center.running?.phase, .progress)
        XCTAssertEqual(quitting.guardian.reply(), .terminateCancel)
        XCTAssertEqual(center.quitQuestion(in: .apps)?.step, .movingFiles)
        model.leaveTask()
        model.retryRefusedApps()
        model.removeHomebrewRecord(of: Kit.app("Tidepool"))
        XCTAssertEqual(model.uninstallState, .undoing, "an Undo can't be left")
        XCTAssertNotNil(model.uninstallBatch)

        log.isHeld = false
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertNil(center.running)
        try await Kit.waitUntil { center.quitQuestion == nil }
        XCTAssertNil(center.quitQuestion, "the question leaves with the Undo")
        XCTAssertEqual(quitting.guardian.reply(), .terminateNow)
    }

    func testAnUndoPublishesProgressOnceAndThenTheResult() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool", "Lumen"])
        try await uninstall(model)
        answerInFull(log, uninstaller)
        var statuses: [TaskStatus?] = []
        let watch = model.taskStatus.sink { statuses.append($0) }
        defer { watch.cancel() }

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(statuses.map { $0?.phase }, [.result, .progress, .result])
        XCTAssertEqual(statuses.map { $0?.label }, ["2 of 2 uninstalled", "Undoing the uninstall", "Put back 4 items"])
        XCTAssertEqual(statuses.last??.hasProblems, false)
    }

    // MARK: - The lists

    func testAfterAnUndoTheListsAreReadAgainAndHomebrewKeepsItsLine() async throws {
        let (model, uninstaller, log) = makeModel(["Tidepool", "Lumen"])
        let (tidepool, lumen) = (model.apps[0], model.apps[1])
        let changes = CallCounter()
        model.onInstalledAppsChanged = { changes.add() }
        try await uninstall(model)
        answerInFull(log, uninstaller)
        let before = changes.value
        model.homebrewRecords = [tidepool.id: .removed, lumen.id: .removable(token: "lumen")]

        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(changes.value, before + 1, "the Homebrew tab reads its list again")
        XCTAssertEqual(model.apps.map(\.name), ["Lumen", "Tidepool"])
        XCTAssertEqual(model.homebrewRecords, [tidepool.id: .removed], "an app that is back has no record to remove")
        XCTAssertEqual(
            model.homebrewRecords[tidepool.id]?.text,
            "Homebrew's record is gone. If you restore the app, Homebrew won't update it."
        )
    }

    /// Tidepool, Homebrew's, is removed; Lumen is refused once. Undo, then Quit and Continue on Lumen.
    func testAnAppThatIsBackIsNotAskedAboutAfterTheNextRun() async throws {
        let uninstaller = RecordingUninstaller(refusingOnce: ["Lumen"], savingRecords: true)
        let records = ListedCaskRecords()
        let (model, log) = managedModel(uninstaller, records)
        let (tidepool, lumen) = (model.apps[0], model.apps[1])
        try await uninstall(model)
        try await Kit.waitUntil { model.homebrewRecords[tidepool.id] == .listed }
        answerInFull(log, uninstaller)
        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished && model.quittableAppIDs.contains(lumen.id) }
        XCTAssertNil(model.homebrewRecords[tidepool.id])

        model.quitAndContinue(lumen)
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(model.managedAppsRemoved.map(\.name), ["Lumen"])
        try await Kit.waitUntil { model.homebrewRecords[lumen.id] == .listed }
        XCTAssertNil(model.homebrewRecords[tidepool.id])
        XCTAssertEqual(records.asked, [tidepool.path, lumen.path])
    }

    func testAnAnswerThatComesAfterTheUndoIsDropped() async throws {
        let uninstaller = RecordingUninstaller(savingRecords: true)
        let records = ListedCaskRecords(held: true)
        let (model, log) = managedModel(uninstaller, records, names: ["Tidepool"])
        let tidepool = model.apps[0]
        try await uninstall(model)
        XCTAssertEqual(model.homebrewRecords[tidepool.id], .checking)
        answerInFull(log, uninstaller)
        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        records.release()
        try await Kit.waitUntil { records.answered == 1 }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNil(model.homebrewRecords[tidepool.id])
    }

    private func managedModel(
        _ uninstaller: RecordingUninstaller, _ records: ListedCaskRecords, names: [String] = ["Tidepool", "Lumen"]
    ) -> (AppManagerViewModel, RestoreLog) {
        let model = AppManagerViewModel(
            leftoverFinder: { app, _, _ in UninstallTestKit.leftovers(of: app) },
            batchRunner: UninstallBatchRunner(uninstaller: uninstaller),
            bundleState: { _ in .movable },
            processQuitter: WillingQuitter(),
            caskRecords: records,
            homebrewIsBusy: { false }
        )
        model.apps = names.map {
            var app = Kit.app($0)
            app.isHomebrewManaged = true
            return app
        }
        let log = RestoreLog()
        model.restoreRecord = { id, paths in await log.restore(id, paths) }
        return (model, log)
    }

    // MARK: - Stop

    func testStopFinishesTheAppItIsOnAndLeavesTheRest() async throws {
        let uninstaller = RecordingUninstaller(held: true, savingRecords: true)
        let (model, _, _) = makeModel(["Tidepool", "Lumen", "Driftwood"], uninstaller: uninstaller)
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { !uninstaller.calls.isEmpty }
        XCTAssertTrue(model.offersStop)
        XCTAssertTrue(model.canStopUninstall)

        model.stopUninstall()

        XCTAssertTrue(model.isStoppingUninstall)
        XCTAssertFalse(model.canStopUninstall, "the button is off after the click")
        XCTAssertEqual(model.uninstallState, .uninstalling)
        uninstaller.release()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(uninstaller.calls.map(\.app), ["Tidepool"], "the app that was moving finished, no other started")
        XCTAssertEqual(model.uninstallOutcomes.map(\.wasStopped), [false, true, true])
        XCTAssertEqual(model.uninstallOutcomes.map(\.isAppRemoved), [true, false, false])
        XCTAssertEqual(model.apps.map(\.name), ["Lumen", "Driftwood"])
        XCTAssertFalse(model.isStoppingUninstall)
        XCTAssertEqual(try header(model).title, "1 of 3 uninstalled")
        XCTAssertEqual(try header(model).facts, "Stopped · Undo in History")
        XCTAssertTrue(model.canUndoUninstall)
        XCTAssertTrue(model.hasRefusedApps)

        model.retryRefusedApps()

        XCTAssertEqual(model.uninstallBatch?.items.map(\.app.name), ["Lumen", "Driftwood"])
    }

    func testOneAppHasNothingToStop() async throws {
        let uninstaller = RecordingUninstaller(held: true)
        let (model, _, _) = makeModel(["Tidepool"], uninstaller: uninstaller)
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { !uninstaller.calls.isEmpty }

        XCTAssertFalse(model.offersStop)
        model.stopUninstall()
        XCTAssertFalse(model.isStoppingUninstall)

        uninstaller.release()
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(model.uninstallOutcomes.map(\.isAppRemoved), [true])
    }

    func testQuitAndContinueOfOneAppHasNothingToStop() async throws {
        let uninstaller = RecordingUninstaller(refusingOnce: ["Tidepool"])
        let (model, _, _) = makeModel(["Tidepool", "Lumen"], uninstaller: uninstaller)
        let tidepool = model.apps[0]
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.quittableAppIDs.contains(tidepool.id) }
        uninstaller.hold()

        model.quitAndContinue(tidepool)
        try await Kit.waitUntil { uninstaller.calls.count == 3 }

        XCTAssertEqual(model.uninstallState, .uninstalling)
        XCTAssertFalse(model.offersStop)
        model.stopUninstall()
        XCTAssertFalse(model.isStoppingUninstall)
        uninstaller.release()
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(model.uninstallOutcomes.filter(\.isAppRemoved).count, 2)
    }

    func testTheLastAppOfARunCanNotBeStoppedBefore() {
        let model = Kit.model(apps: [])
        model.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch,
            outcomes: Array(SnapshotFixtures.removedOutcomes.prefix(1)), isRunning: true
        )

        XCTAssertTrue(model.offersStop)
        XCTAssertFalse(model.canStopUninstall, "no app is left to stop before")
    }
}
