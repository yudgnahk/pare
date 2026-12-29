import AppKit
import XCTest
import PareCore
@testable import PareApp

/// Every text of a clean on the task screen: Review, Progress and each way a Result can end.
@MainActor
final class CleanTaskTextTests: XCTestCase {
    private typealias Fixture = CleanReviewFixture
    private typealias Text = CleanTaskText

    private static let gb: Int64 = 1_000_000_000

    private let cache = Fixture.finding("Cache", Fixture.large)
    private let logs = Fixture.finding("Logs", Fixture.small)
    private let site = Fixture.finding("Site", Fixture.small, risk: .review, category: .browserCaches)
    private let backup = Fixture.onlyBackup("Backup", Fixture.large)

    private func size(_ bytes: Int64) -> String { ScanReportPresenter.formatBytes(bytes) }

    private func footer(_ review: CleanReview, waitingFor: String? = nil) -> TaskFooterModel {
        Text.reviewFooter(review, waitingFor: waitingFor, confirm: {})
    }

    private func footer(
        _ result: CleanTaskResult, waitingFor: String? = nil, rest: CleanTaskModel.RestOffer? = nil
    ) -> TaskFooterModel {
        Text.resultFooter(result, waitingFor: waitingFor, rest: rest, undo: {}, openTrash: {}, cleanRest: {})
    }

    // MARK: - Review

    func testReviewSaysEverythingTheOldSheetSaid() {
        let review = Fixture.review(
            [cache, logs, site, backup], permanent: [cache.path],
            holds: .init(hot: [logs.path], onlyCopies: [backup.path])
        )
        let trashed = logs.sizeBytes + site.sizeBytes + backup.sizeBytes

        let header = Text.reviewHeader(review)
        XCTAssertEqual(header.title, "Clean Selected")
        XCTAssertEqual(header.facts, "4 items selected")
        XCTAssertEqual(header.backTitle, "Smart Scan")

        let warnings = Text.reviewWarnings(review)
        XCTAssertEqual(warnings, [
            "Only backup of Kim's iPhone",
            "Deleted for good: \(size(cache.sizeBytes)) · can't be undone",
        ])
        XCTAssertEqual(footer(review).warnings, warnings)

        XCTAssertEqual(Array(Text.reviewNotes(review).prefix(3)), [
            Text.Note(kind: .trash, text: "Moves to Trash: \(size(trashed)) · can be undone"),
            Text.Note(kind: .review, text: "1 Review item. Check it first."),
            Text.Note(kind: .recent, text: "1 item written to in the last 3 days; apps will rebuild it."),
        ])
        for line in warnings + Text.reviewNotes(review).map(\.text) {
            XCTAssertTrue(header.announcement.contains(line), line)
        }
    }

    func testProjectsNobodyCouldCheckHaveTheirOwnNote() {
        func notes(_ unchecked: Set<String>) -> [String] {
            let holds = CleanReview.Holds(projectHeld: unchecked, projectUnchecked: unchecked)
            return Text.reviewNotes(Fixture.review([cache, logs], holds: holds)).map(\.text)
        }

        XCTAssertTrue(notes([cache.path]).contains("1 item: couldn't check for recent edits."))
        XCTAssertTrue(notes([cache.path, logs.path]).contains("2 items: couldn't check for recent edits."))
        XCTAssertFalse(notes([]).contains { $0.contains("recent edits") })
    }

    func testSpotlightNoteFollowsTheReview() {
        let review = Fixture.review([cache, logs])
        let note = Text.Note(kind: .spotlight, text: "Spotlight may reindex.")

        XCTAssertEqual(Text.reviewNotes(review).contains(note), review.mayTriggerSpotlightWork)
    }

    func testThePrimarySaysWhatHappensAndNeedsAClick() {
        let cases: [(name: String, permanent: Set<String>, title: String)] = [
            ("all for good", [cache.path, logs.path], "Delete Now"),
            ("all to the Trash", [], "Move to Trash"),
            ("both", [cache.path], "Clean Now"),
        ]
        for testCase in cases {
            let primary = footer(Fixture.review([cache, logs], permanent: testCase.permanent)).primary

            XCTAssertEqual(primary?.title, testCase.title, testCase.name)
            XCTAssertEqual(primary?.isDestructive, true, testCase.name)
            XCTAssertEqual(primary?.isEnabled, true, testCase.name)
        }
    }

    func testAReviewThatWaitsSaysForWhatAndSwitchesThePrimaryOff() {
        let waiting = footer(Fixture.review([cache]), waitingFor: "Uninstalling 2 of 5")

        XCTAssertEqual(waiting.note, "Waiting for “Uninstalling 2 of 5”.")
        XCTAssertEqual(waiting.primary?.isEnabled, false)
        XCTAssertNil(footer(Fixture.review([cache])).note)
    }

    func testRowsLeftOutAreNamedWithTheirReason() {
        let build = Fixture.finding("Build", Fixture.large, category: .projectArtifacts)
        let review = Fixture.review([cache, logs, site, build]).refreshed(CleanReview.Current(
            holds: .init(hot: [cache.path, logs.path], projectHeld: [build.path]), excluded: [site.path]
        ))

        let lines = Text.leftOutLines(review)

        XCTAssertEqual(lines.map(\.text), [
            "1 item left out: now excluded from scans.",
            "1 item left out: project edited in the last 3 days.",
            "2 items left out: written to recently.",
        ])
        XCTAssertEqual(lines.last?.items.map(\.path), [cache.path, logs.path])
        XCTAssertEqual(Text.leftOutReason(.onlyCopy), "may be your only copy")
        XCTAssertEqual(Text.leftOutReason(.projectUnchecked), "couldn't check for recent edits")
        XCTAssertEqual(Text.leftOutReason(.sizeOnly), "now size only")
        XCTAssertEqual(Text.leftOutReason(.needsReview), "now needs your review")
        XCTAssertEqual(Text.leftOutReason(.missing), "no longer in the scan")
    }

    func testAFolderHeldForWhatIsInsideNamesTheFile() {
        let note = ReportOnlyNote(name: "dump.sql", isFile: true)
        let review = Fixture.review([cache, logs]).refreshed(CleanReview.Current(
            advanced: [logs.path], reportOnlyInside: [logs.path: note]
        ))

        let lines = Text.leftOutLines(review)

        XCTAssertEqual(lines.map(\.text), ["1 item left out: holds items Pare only reports."])
        XCTAssertEqual(lines.first?.items, [.init(path: logs.path, detail: "dump.sql")])
    }

    func testAnEmptyReviewHasItsOwnTextAndOnlyDone() {
        let review = Fixture.review([cache]).refreshed(CleanReview.Current(holds: .init(hot: [cache.path])))

        let header = Text.reviewHeader(review)
        let bar = footer(review)

        XCTAssertEqual(header.facts, "Nothing left to clean.")
        XCTAssertTrue(header.announcement.contains("1 item left out: written to recently."))
        XCTAssertNil(bar.primary)
        XCTAssertEqual(bar.leaveTitle, "Done")
        XCTAssertTrue(bar.warnings.isEmpty)
    }

    func testOnlySiteDataCarriesItsNote() {
        let groups = Fixture.review([cache, site], groups: [site.path: .siteData]).groups

        XCTAssertEqual(groups.map(Text.groupTitle), ["App caches & logs", "Site data"])
        XCTAssertEqual(groups.map(Text.groupWarning), [nil, "May sign you out."])
    }

    func testGroupAndRowTexts() {
        let review = Fixture.review(
            [cache, logs, backup], holds: .init(hot: [cache.path], onlyCopies: [backup.path]), unlisted: [logs.path]
        )
        let listed = review.groups.first { $0.category == .appCaches }
        let other = review.groups.first { $0.category == nil }
        let small = Fixture.finding("Tiny", 1)
        let folded = Fixture.review([cache, logs, small]).groups.first

        XCTAssertEqual(other.map(Text.groupTitle), "Other items")
        XCTAssertEqual(listed?.rows.map(Text.rowNote), ["May be your only copy", "Written to recently"])
        XCTAssertEqual(other?.rows.map(Text.rowNote), [nil])
        XCTAssertNil(listed.flatMap(Text.foldTitle))
        XCTAssertEqual(folded.flatMap(Text.foldTitle), "2 small items")
        XCTAssertEqual(folded.map { Text.size($0.totals.whole) }, size(cache.sizeBytes + logs.sizeBytes + small.sizeBytes))
        XCTAssertEqual(Text.showMore(left: 3_000), "Show 200 more")
        XCTAssertEqual(Text.showMore(left: 7), "Show 7 more")
    }

    // MARK: - Progress and status

    func testProgressAndStatus() {
        XCTAssertEqual(Text.progressHeader(isUndoing: false).title, "Cleaning…")
        XCTAssertEqual(Text.progressHeader(isUndoing: true).title, "Restoring items from Trash…")

        XCTAssertEqual(
            Text.reviewStatus(),
            TaskStatus(destination: .smartScan, kind: .clean, phase: .review, label: "Clean Selected")
        )
        XCTAssertEqual(
            Text.progressStatus(isUndoing: false),
            TaskStatus(destination: .smartScan, kind: .clean, phase: .progress, label: "Cleaning")
        )
        XCTAssertEqual(Text.progressStatus(isUndoing: true).label, "Undoing the last clean")
    }

    // MARK: - Result

    private func mixedOutcome(unfinished: Int = 0, skipLines: [SkipReasonLine] = []) -> CleanupOutcome {
        CleanupOutcome(
            totals: .init(permanent: .init(count: 4, bytes: 4 * Self.gb), trash: .init(count: 2, bytes: Self.gb)),
            unfinishedCount: unfinished, skippedCount: skipLines.reduce(0) { $0 + $1.count }, skipLines: skipLines
        )
    }

    func testCleanedResult() {
        let result = CleanTaskResult(kind: .cleaned(mixedOutcome()), canUndo: true)

        let header = Text.resultHeader(result)
        let bar = footer(result)

        XCTAssertEqual(header.title, "\(size(4 * Self.gb)) freed now")
        XCTAssertNil(header.facts, "the headline says it")
        XCTAssertEqual(Text.resultNotes(result), [Text.Note(kind: .trash, text: "\(size(Self.gb)) moved to Trash")])
        XCTAssertEqual(bar.secondary.map(\.title), ["Undo", "Open Trash"])
        XCTAssertEqual(bar.note, "Undo puts back what went to the Trash.")
        XCTAssertTrue(bar.warnings.isEmpty)
        XCTAssertNil(bar.primary)
        XCTAssertFalse(Text.resultStatus(result).hasProblems)
        XCTAssertEqual(Text.resultStatus(result).phase, .result)
    }

    func testTrashOnlyResultSaysEverythingComesBack() {
        let outcome = CleanupOutcome(totals: .init(permanent: .zero, trash: .init(count: 2, bytes: Self.gb)))
        let result = CleanTaskResult(kind: .cleaned(outcome), canUndo: true)

        XCTAssertEqual(Text.resultTitle(result), "\(size(Self.gb)) moved to Trash")
        XCTAssertTrue(Text.resultNotes(result).isEmpty)
        XCTAssertEqual(footer(result).note, "Undo puts everything back.")
        XCTAssertEqual(footer(result, waitingFor: "Cleaning").note, "Waiting for “Cleaning”.")
        XCTAssertEqual(footer(result, waitingFor: "Cleaning").secondary.map(\.isEnabled), [false, true])
    }

    func testPermanentOnlyResultOffersNoUndoAndNoTrash() {
        let outcome = CleanupOutcome(totals: .init(permanent: .init(count: 1, bytes: Self.gb), trash: .zero))
        let bar = footer(CleanTaskResult(kind: .cleaned(outcome)))

        XCTAssertTrue(bar.secondary.isEmpty)
        XCTAssertNil(bar.note)
    }

    func testPartlyCleanedResultKeepsEverySkipReason() {
        let items = (1...CleanupSkipGroup.itemLimit).map { CleanupSkipGroup.Item(path: "\(Fixture.root)/Kept/\($0)") }
        let inUse = SkipReasonLine(text: "25 items skipped: in use.", count: 25, items: items)
        let quitFirst = SkipReasonLine(
            text: "Quit Chrome first.", count: 1, items: [.init(path: Fixture.root + "/Chrome/Cache", detail: "pid 9")]
        )
        let result = CleanTaskResult(kind: .cleaned(mixedOutcome(unfinished: 1, skipLines: [quitFirst, inUse])))

        XCTAssertEqual(Text.resultHeader(result).facts, "Cleanup not finished")
        XCTAssertEqual(Text.resultNotes(result).map(\.text), [
            "\(size(Self.gb)) moved to Trash", "1 delete did not finish; part of it may be gone",
        ])
        XCTAssertEqual(Text.resultNotes(result).last?.kind, .problem)
        XCTAssertEqual(Text.resultKept(result), [quitFirst, inUse])
        XCTAssertEqual(Text.itemLines(of: quitFirst).map(\.title), ["Cache"])
        XCTAssertEqual(Text.itemLines(of: quitFirst).map(\.note), ["pid 9"])
        XCTAssertEqual(Text.itemLines(of: inUse).count, CleanupSkipGroup.itemLimit + 1)
        XCTAssertEqual(Text.itemLines(of: inUse).last?.title, "and 5 more")
        XCTAssertTrue(Text.resultStatus(result).hasProblems)
        for line in [quitFirst, inUse] {
            XCTAssertTrue(Text.resultHeader(result).announcement.contains(line.text), line.text)
        }
    }

    // MARK: - Clean the Rest

    func testCleanTheRestIsAFooterButtonThatSaysWhatItWaitsFor() {
        let result = CleanTaskResult(kind: .cleaned(mixedOutcome()), canUndo: true)

        XCTAssertEqual(footer(result).secondary.map(\.title), ["Undo", "Open Trash"], "Not offered")

        let ready = footer(result, rest: .ready)
        XCTAssertEqual(ready.secondary.map(\.title), ["Undo", "Open Trash", "Clean the Rest"])
        XCTAssertEqual(ready.secondary.last?.isEnabled, true)
        XCTAssertEqual(ready.secondary.last?.isDestructive, false, "It opens a Review; it cleans nothing")
        XCTAssertEqual(ready.secondary.last?.help, "Opens a new Review. History keeps this clean's Undo.")
        XCTAssertEqual(ready.note, "Undo puts back what went to the Trash.")
        XCTAssertNil(ready.primary)

        let waiting = footer(result, rest: .waiting("Scanning"))
        XCTAssertEqual(waiting.secondary.map(\.isEnabled), [true, true, false])
        XCTAssertEqual(waiting.note, "Clean the Rest waits for “Scanning”.")

        let cancelled = footer(result, rest: .scanAgain)
        XCTAssertEqual(cancelled.secondary.map(\.isEnabled), [true, true, false])
        XCTAssertEqual(cancelled.note, "Scan again to clean the rest.")

        // Another task keeps the Undo waiting; a Review may still open.
        let busy = footer(result, waitingFor: "Uninstalling 1 of 2", rest: .ready)
        XCTAssertEqual(busy.secondary.map(\.isEnabled), [false, true, true])
        XCTAssertEqual(busy.note, "Waiting for “Uninstalling 1 of 2”.")
    }

    func testCleanTheRestIsNeverOnAnUndoneOrFailedResult() {
        let undone = CleanTaskResult(kind: .undone(restored: 1, failed: 1, report: nil), canUndo: true)
        let failed = CleanTaskResult(kind: .failed("no"))

        XCTAssertEqual(footer(undone, rest: .ready).secondary.map(\.title), ["Try Again"])
        XCTAssertTrue(footer(failed, rest: .ready).secondary.isEmpty)
    }

    func testOnlyItemsThatWereInUseOrUncheckedMayBeTriedAgain() {
        let root = Fixture.root
        let skipped = [
            CleanupSkippedItem(path: root + "/open", error: .inUse(root + "/open", holder: "tail (pid 9)")),
            CleanupSkippedItem(
                path: root + "/unchecked",
                error: .inUse(root + "/unchecked", holder: "application data may be in use (open-file check unavailable)")
            ),
            CleanupSkippedItem(path: root + "/new", error: .tooNew(root + "/new")),
            CleanupSkippedItem(path: root + "/mine", error: .excludedByUser(root + "/mine")),
            CleanupSkippedItem(path: root + "/gone", error: .fileNotFound(root + "/gone")),
            CleanupSkippedItem(path: root + "/review", error: .reviewRequired(root + "/review")),
            CleanupSkippedItem(path: root + "/link", error: .symbolicLinkBlocked(root + "/link")),
        ]

        let kept = CleanTaskResult.kept(in: skipped, risks: [root + "/open": .review])

        XCTAssertEqual(kept, [
            CleanReview.Kept(path: root + "/open", risk: .review),
            CleanReview.Kept(path: root + "/unchecked", risk: .safe),
        ])
    }

    func testTheReviewOfTheRestHasItsOwnTitleAndFacts() {
        let review = CleanReview.rest(
            of: [cache, logs].map { CleanReview.Kept(path: $0.path, risk: .safe) },
            in: [cache.path: cache, logs.path: logs], reportOnly: .none, holds: .init(hot: [logs.path])
        )

        XCTAssertEqual(Text.reviewHeader(review).title, "Clean the Rest")
        XCTAssertEqual(Text.reviewHeader(review).facts, "1 item the last clean kept")
        XCTAssertEqual(Text.leftOutLines(review).map(\.text), ["1 item left out: written to recently."])
        XCTAssertEqual(Text.reviewStatus(isRest: true).label, "Clean the Rest")
        XCTAssertEqual(footer(review).primary?.title, "Move to Trash")
    }

    func testNothingCleanedResult() {
        let nothing = CleanTaskResult(kind: .cleaned(.empty))
        let nothingWhole = CleanTaskResult(kind: .cleaned(CleanupOutcome(totals: .empty, unfinishedCount: 2)))

        XCTAssertEqual(Text.resultHeader(nothing).title, "Nothing was cleaned")
        XCTAssertNil(Text.resultHeader(nothing).facts, "the title says it")
        XCTAssertTrue(footer(nothing).secondary.isEmpty)
        XCTAssertTrue(Text.resultStatus(nothing).hasProblems)
        XCTAssertEqual(Text.resultTitle(nothingWhole), "Nothing was fully removed")
        XCTAssertEqual(
            Text.resultNotes(nothingWhole).map(\.text), ["2 deletes did not finish; parts of them may be gone"]
        )
    }

    func testTheHistoryFailureWarningSurvives() {
        let cases: [(name: String, canUndo: Bool, warning: String)] = [
            ("Undo still works", true, "History could not be fully saved. Undo from here."),
            ("nothing to undo", false, "History could not be fully saved"),
        ]
        for testCase in cases {
            let result = CleanTaskResult(
                kind: .cleaned(mixedOutcome()), historySaveFailed: true, canUndo: testCase.canUndo
            )

            XCTAssertEqual(footer(result).warnings, [testCase.warning], testCase.name)
            XCTAssertTrue(Text.resultHeader(result).announcement.contains(testCase.warning), testCase.name)
            XCTAssertTrue(Text.resultStatus(result).hasProblems, testCase.name)
        }
    }

    func testTheMeasuredGainAndItsTrashHintAreSaid() throws {
        let measured = ReclaimSummary(estimatedBytes: 4_200_000_000, measuredBytes: 12_000_000)
        let unmeasured = ReclaimSummary(estimatedBytes: 4_200_000_000, measuredBytes: nil)
        let outcome = CleanupOutcome(totals: .init(permanent: .zero, trash: .init(count: 2, bytes: 4_200_000_000)))

        let hint = try XCTUnwrap(measured.trashHint)

        let notes = Text.resultNotes(CleanTaskResult(kind: .cleaned(outcome), reclaim: measured))

        XCTAssertEqual(notes, [Text.Note(kind: .plain, text: measured.text), Text.Note(kind: .trash, text: hint)])
        XCTAssertTrue(Text.resultNotes(CleanTaskResult(kind: .cleaned(outcome), reclaim: unmeasured)).isEmpty)
    }

    private func makeReport(restored: [String], failed: [RestoreFailure], saveError: String? = nil) -> RestoreReport {
        RestoreReport(result: RestoreResult(
            restored: restored, failed: failed,
            record: CleanupTransaction(profileName: "all", isDryRun: false, items: []), recordSaveError: saveError
        ))
    }

    func testUndoneResult() {
        let report = makeReport(restored: [cache.path, logs.path], failed: [])
        let result = CleanTaskResult(kind: .undone(restored: 2, failed: 0, report: report))

        XCTAssertEqual(Text.resultHeader(result).title, "2 items restored.")
        XCTAssertNil(Text.resultHeader(result).facts)
        XCTAssertTrue(Text.resultNotes(result).isEmpty)
        XCTAssertTrue(footer(result).secondary.isEmpty)
        XCTAssertTrue(footer(result).warnings.isEmpty)
        XCTAssertFalse(Text.resultStatus(result).hasProblems)
        XCTAssertEqual(
            Text.resultTitle(CleanTaskResult(kind: .undone(restored: 1, failed: 0, report: nil))), "1 item restored."
        )
    }

    func testUndoWithFailuresNamesThemAndOffersAnotherTry() {
        let failures = ["One", "Two", "Three", "Four"].map {
            RestoreFailure(path: "\(Fixture.root)/\($0)", reason: .replaced)
        }
        let report = makeReport(restored: [cache.path], failed: failures, saveError: "disk full")
        let result = CleanTaskResult(kind: .undone(restored: 1, failed: 4, report: report), canUndo: true)

        XCTAssertEqual(Text.resultTitle(result), "Restored 1 of 5 items.")
        XCTAssertEqual(Text.resultNotes(result).map(\.text), [
            "One: A new copy is already there. The old one stays in the Trash.",
            "Two: A new copy is already there. The old one stays in the Trash.",
            "Three: A new copy is already there. The old one stays in the Trash.",
            "1 more in History.",
        ])
        XCTAssertEqual(footer(result).warnings, ["History could not be saved."])
        XCTAssertEqual(footer(result).secondary.map(\.title), ["Try Again"])
        XCTAssertEqual(footer(result, waitingFor: "Cleaning").secondary.map(\.isEnabled), [false])
        XCTAssertTrue(Text.resultStatus(result).hasProblems)

        let spent = CleanTaskResult(kind: .undone(restored: 1, failed: 4, report: report), canUndo: false)
        XCTAssertTrue(footer(spent).secondary.isEmpty)
    }

    func testEngineErrorResult() {
        let result = CleanTaskResult(kind: .failed("The undo record could not be saved."))

        XCTAssertEqual(Text.resultHeader(result).title, "Cleaning failed")
        XCTAssertEqual(
            Text.resultNotes(result), [Text.Note(kind: .problem, text: "The undo record could not be saved.")]
        )
        XCTAssertTrue(Text.resultHeader(result).announcement.contains("The undo record could not be saved."))
        XCTAssertTrue(footer(result).secondary.isEmpty)
        XCTAssertTrue(Text.resultStatus(result).hasProblems)
    }

    func testAResultKindComesOnlyFromAStateThatHasOne() {
        typealias State = CleanupCoordinator.CleanupState
        let outcome = mixedOutcome()
        let quiet: [State] = [.idle, .cleaning, .undoing]

        for state in quiet {
            XCTAssertNil(CleanTaskResult.kind(of: state, outcome: outcome, undoReport: nil), "\(state)")
        }
        XCTAssertEqual(
            CleanTaskResult.kind(of: .done(bytesFreed: 5, skippedCount: 0), outcome: outcome, undoReport: nil),
            .cleaned(outcome)
        )
        XCTAssertEqual(
            CleanTaskResult.kind(of: .done(bytesFreed: 0, skippedCount: 0), outcome: nil, undoReport: nil),
            .cleaned(.empty)
        )
        XCTAssertEqual(
            CleanTaskResult.kind(of: .undone(restoredCount: 2, failedCount: 1), outcome: nil, undoReport: nil),
            .undone(restored: 2, failed: 1, report: nil)
        )
        XCTAssertEqual(CleanTaskResult.kind(of: .error("no"), outcome: nil, undoReport: nil), .failed("no"))
    }

    func testEverySymbolOfTheCleanTaskTextsExists() {
        XCTAssertFalse(Text.symbols.isEmpty)
        for name in Text.symbols {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), "\(name) is not an SF Symbol")
        }
    }
}
