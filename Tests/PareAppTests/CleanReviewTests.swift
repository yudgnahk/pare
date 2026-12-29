import XCTest
import PareCore
@testable import PareApp

/// Findings, list rows and Reviews for the clean task tests; nothing here is on disk.
enum CleanReviewFixture {
    static let root = "/nonexistent/pare-review"
    static let small = CleanListing.smallRowMaxBytes / 50
    static let large = CleanListing.smallRowMaxBytes * 2

    /// One finding in a folder of its own, so each has its own list row.
    static func finding(
        _ name: String, _ bytes: Int64, risk: RiskLevel = .safe, category: ScanCategory = .userCaches,
        reason: String = "test", annotations: [FindingAnnotation] = []
    ) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: reason, path: "\(root)/\(name)/data",
            sizeBytes: bytes, lastUsed: nil, confidence: 0.9, annotations: annotations
        )
    }

    static func onlyBackup(_ name: String, _ bytes: Int64) -> ScanFinding {
        finding(
            name, bytes, risk: .review, category: .deviceBackups, reason: "Only backup of Kim's iPhone",
            annotations: [.onlyDeviceBackup]
        )
    }

    static func folderId(_ finding: ScanFinding) -> String {
        "folder|" + (finding.path as NSString).deletingLastPathComponent
    }

    static func row(_ finding: ScanFinding, group: CleanCategory) -> CleanRow {
        CleanRow(
            record: FolderRecord(
                id: folderId(finding), folderPath: (finding.path as NSString).deletingLastPathComponent,
                category: finding.category, bytes: finding.sizeBytes, itemCount: 1, riskLevel: finding.riskLevel,
                hasPartialSize: !finding.isSizeComplete
            ),
            owner: .other, group: group
        )
    }

    /// Every finding is listed under `group`, unless `groups` names another one for its path.
    static func review(
        _ findings: [ScanFinding], permanent: Set<String> = [], reportOnly: ReportOnlyHolders = .none,
        holds: CleanReview.Holds = .none,
        group: CleanCategory = .appCaches, groups: [String: CleanCategory] = [:], unlisted: Set<String> = []
    ) -> CleanReview {
        let listed = findings.filter { !unlisted.contains($0.path) }
        return CleanReview(
            findings: findings, permanentPaths: permanent, reportOnly: reportOnly, holds: holds,
            rows: listed.map { row($0, group: groups[$0.path] ?? group) },
            folderIdByPath: Dictionary(uniqueKeysWithValues: listed.map { ($0.path, folderId($0)) })
        )
    }
}

/// The frozen Review of a clean: what it holds, what a second look takes out, and what folds.
@MainActor
final class CleanReviewTests: XCTestCase {
    private typealias Fixture = CleanReviewFixture

    private let cache = Fixture.finding("Cache", Fixture.large)
    private let logs = Fixture.finding("Logs", Fixture.small)
    private let build = Fixture.finding("Build", Fixture.large, category: .projectArtifacts)
    private let site = Fixture.finding("Site", Fixture.small, risk: .review, category: .browserCaches)
    private let backup = Fixture.onlyBackup("Backup", Fixture.large)
    private static let dump = ReportOnlyNote(name: "dump.sql", isFile: true)

    private func paths(_ review: CleanReview) -> [String] { review.findings.map(\.path) }

    // MARK: - The freeze

    func testAnAdvancedFindingNeverEntersAReview() {
        let sizeOnly = Fixture.finding("SizeOnly", Fixture.large, risk: .advanced)

        let review = Fixture.review([cache, sizeOnly], permanent: [sizeOnly.path])

        XCTAssertEqual(paths(review), [cache.path])
        XCTAssertTrue(review.permanentPaths.isEmpty)
    }

    func testRouteTotalsEqualCleanupRouteTotalsOfTheSameFindings() {
        let findings = [cache, logs, build, site]
        let permanent: Set<String> = [cache.path, logs.path]

        let review = Fixture.review(findings, permanent: permanent)

        let expected = CleanupRouteTotals(findings: findings) { permanent.contains($0.path) ? .permanent : .trash }
        XCTAssertEqual(review.totals, expected)
        XCTAssertEqual(review.totals.kind, .mixed)
        XCTAssertEqual(review.route(for: cache), .permanent)
        XCTAssertEqual(review.route(for: build), .trash)
    }

    func testCountsFollowTheHoldsOfTheFreeze() {
        let undated = Fixture.finding("Undated", Fixture.small)
        let holds = CleanReview.Holds(
            hot: [cache.path, undated.path], undated: [undated.path], projectHeld: [build.path],
            onlyCopies: [backup.path]
        )

        let review = Fixture.review([cache, logs, build, site, backup, undated], holds: holds)

        XCTAssertEqual(review.onlyCopies.map(\.path), [backup.path])
        XCTAssertEqual(review.reviewCount, 1, "the only copy has its own line, so only the site data counts")
        XCTAssertEqual(review.hotCount, 2, "the cache and the build; an unknown last write is not counted")
        XCTAssertFalse(review.isEmpty)
    }

    func testSpotlightFlagFollowsScanPolicy() {
        let review = Fixture.review([cache, logs])
        let expected = ScanPolicy.shouldWarnAboutSpotlightIndexing(
            itemCount: 2, totalBytes: cache.sizeBytes + logs.sizeBytes
        )

        XCTAssertEqual(review.mayTriggerSpotlightWork, expected)
    }

    // MARK: - Looking again

    func testEachChangeSinceTheFreezeTakesItsRowOutWithItsReason() {
        typealias Current = CleanReview.Current
        let path = logs.path
        let cases: [(name: String, current: Current, reason: CleanReview.LeftOutReason)] = [
            ("hot", Current(holds: .init(hot: [path])), .hot),
            ("held by a project", Current(holds: .init(projectHeld: [path])), .projectHeld),
            ("project not checked", Current(holds: .init(projectHeld: [path], projectUnchecked: [path])), .projectUnchecked),
            ("possible only copy", Current(holds: .init(onlyCopies: [path])), .onlyCopy),
            ("advanced", Current(advanced: [path]), .sizeOnly),
            ("risk went up", Current(needsReview: [path]), .needsReview),
            ("size only wins over review", Current(advanced: [path], needsReview: [path]), .sizeOnly),
            ("held for what is inside", Current(advanced: [path], reportOnlyInside: [path: Self.dump]), .reportOnlyInside),
            ("excluded", Current(excluded: [path]), .excluded),
            ("gone from the scan", Current(missing: [path]), .missing),
            ("excluded wins over hot", Current(holds: .init(hot: [path]), excluded: [path]), .excluded),
        ]
        for testCase in cases {
            let review = Fixture.review([cache, logs], permanent: [logs.path]).refreshed(testCase.current)

            XCTAssertEqual(paths(review), [cache.path], testCase.name)
            XCTAssertEqual(review.leftOut.map(\.finding.path), [path], testCase.name)
            XCTAssertEqual(review.leftOut.map(\.reason), [testCase.reason], testCase.name)
            XCTAssertTrue(review.permanentPaths.isEmpty, testCase.name)
            XCTAssertEqual(review.totals.count, 1, testCase.name)
        }
    }

    func testAnUncheckedProjectIsNotCountedAsRecentlyEdited() {
        let holds = CleanReview.Holds(projectHeld: [build.path, cache.path], projectUnchecked: [cache.path])
        let review = Fixture.review([cache, build], holds: holds)

        XCTAssertEqual(review.hotCount, 1)
        XCTAssertEqual(review.uncheckedCount, 1)
        let rows = Dictionary(uniqueKeysWithValues: review.groups.flatMap { $0.rows + $0.folded }.map { ($0.id, $0) })
        XCTAssertEqual(rows[Fixture.folderId(cache)].flatMap(CleanTaskText.rowNote), "Couldn't check for recent edits")
        XCTAssertEqual(rows[Fixture.folderId(build)].flatMap(CleanTaskText.rowNote), "Edited in the last 3 days")
    }

    func testASmallUncheckedRowIsNotFolded() {
        let small = ["One", "Two", "Three"].map { Fixture.finding($0, Fixture.small, category: .projectArtifacts) }
        let holds = CleanReview.Holds(projectHeld: [small[0].path], projectUnchecked: [small[0].path])

        let group = Fixture.review([cache] + small, holds: holds).groups.first

        XCTAssertEqual(group?.rows.map(\.id), [cache, small[0]].map(Fixture.folderId))
        XCTAssertEqual(Set(group?.folded.map(\.id) ?? []), Set(small.dropFirst().map(Fixture.folderId)))
    }

    func testARowTickedKnowinglyStays() {
        let holds = CleanReview.Holds(hot: [cache.path], projectHeld: [build.path], onlyCopies: [backup.path])
        let review = Fixture.review([cache, build, backup, logs], holds: holds)

        let again = review.refreshed(CleanReview.Current(holds: holds))

        XCTAssertEqual(paths(again), paths(review))
        XCTAssertTrue(again.leftOut.isEmpty)
    }

    func testAKnowinglyTickedHotRowStillLeavesWhenItBecomesAnOnlyCopy() {
        let holds = CleanReview.Holds(hot: [cache.path])
        let review = Fixture.review([cache, logs], holds: holds)

        let again = review.refreshed(CleanReview.Current(holds: .init(hot: [cache.path], onlyCopies: [cache.path])))

        XCTAssertEqual(paths(again), [logs.path])
        XCTAssertEqual(again.leftOut.map(\.reason), [.onlyCopy])
    }

    func testARefreshNeverAddsARowAndNeverBringsOneBack() {
        let stranger = Fixture.finding("Stranger", Fixture.large)
        let review = Fixture.review([cache, logs])
        let narrowed = review.refreshed(CleanReview.Current(holds: .init(hot: [logs.path])))

        // The row is cold again, and paths the Review never held turn up everywhere.
        let again = narrowed.refreshed(CleanReview.Current(
            holds: .init(hot: [stranger.path]), advanced: [stranger.path], excluded: [stranger.path]
        ))

        XCTAssertEqual(paths(again), [cache.path])
        XCTAssertEqual(again.leftOut.map(\.finding.path), [logs.path])
        XCTAssertEqual(again.leftOut.map(\.reason), [.hot])
    }

    func testASizeFromANewerScanReplacesTheFrozenOneAndNothingElse() {
        let review = Fixture.review([cache, logs], permanent: [cache.path])
        let grown = CleanReview.Size(bytes: cache.sizeBytes * 3, isComplete: false)

        let again = review.refreshed(CleanReview.Current(sizes: [cache.path: grown, "/nonexistent/stranger": grown]))

        XCTAssertEqual(paths(again), paths(review))
        XCTAssertTrue(again.leftOut.isEmpty)
        XCTAssertEqual(again.findings.map(\.sizeBytes), [cache.sizeBytes * 3, logs.sizeBytes])
        XCTAssertEqual(again.findings.map(\.isSizeComplete), [false, true])
        XCTAssertEqual(again.findings.map(\.riskLevel), review.findings.map(\.riskLevel))
        XCTAssertEqual(again.totals.permanent, .init(count: 1, bytes: cache.sizeBytes * 3, isSizeComplete: false))
        XCTAssertEqual(again.groups.reduce(0) { $0 + $1.totals.bytes }, cache.sizeBytes * 3 + logs.sizeBytes)
        XCTAssertEqual(again.permanentPaths, [cache.path])
    }

    // MARK: - The rest of a clean

    private func kept(_ findings: [ScanFinding]) -> [CleanReview.Kept] {
        findings.map { CleanReview.Kept(path: $0.path, risk: $0.riskLevel) }
    }

    private func byPath(_ findings: [ScanFinding]) -> [String: ScanFinding] {
        Dictionary(findings.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func testTheRestTakesOnlyWhatTheFreshScanListsAndMaySelect() {
        let sizeOnly = Fixture.finding("SizeOnly", Fixture.large, risk: .advanced)
        let note = Fixture.finding("Note", Fixture.large, risk: .review, category: .diagnostics)
        let gone = Fixture.finding("Gone", Fixture.large)
        let stranger = Fixture.finding("Stranger", Fixture.large)
        let grown = Fixture.finding("Cache", Fixture.large * 2)

        let review = CleanReview.rest(
            of: kept([cache, site, sizeOnly, note, gone]), in: byPath([grown, site, sizeOnly, note, stranger]),
            reportOnly: .none, holds: .none, permanentPaths: [cache.path, stranger.path],
            rows: [Fixture.row(grown, group: .appCaches)], folderIdByPath: [cache.path: Fixture.folderId(cache)]
        )

        XCTAssertTrue(review.isRest)
        XCTAssertEqual(paths(review), [cache.path, site.path], "Never a path the clean did not keep")
        XCTAssertEqual(review.findings.first?.sizeBytes, Fixture.large * 2, "The fresh finding, not the old one")
        XCTAssertTrue(review.leftOut.isEmpty, "What the scan no longer offers is simply not there")
        XCTAssertEqual(review.permanentPaths, [cache.path])
        XCTAssertEqual(review.reviewCount, 1, "A Review item the user ticked before is named again")
        XCTAssertEqual(review.groups.reduce(0) { $0 + $1.totals.count }, 2)
        XCTAssertFalse(Fixture.review([cache]).isRest)
    }

    func testTheRestFollowsTheBulkRules() {
        let safeBefore = Fixture.finding("Site", Fixture.small, category: .browserCaches)
        let all = [backup, build, cache, logs, site]

        let review = CleanReview.rest(
            of: kept([backup, build, cache, logs, safeBefore]), in: byPath(all), reportOnly: .none,
            holds: .init(hot: [cache.path], projectHeld: [build.path], onlyCopies: [backup.path])
        )

        XCTAssertEqual(paths(review), [logs.path])
        XCTAssertEqual(
            review.leftOut.map(\.finding.path).sorted(), [backup.path, build.path, cache.path, site.path].sorted()
        )
        let reasons = Dictionary(review.leftOut.map { ($0.finding.path, $0.reason) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(reasons[backup.path], .onlyCopy)
        XCTAssertEqual(reasons[build.path], .projectHeld)
        XCTAssertEqual(reasons[cache.path], .hot)
        XCTAssertEqual(reasons[site.path], .needsReview, "Safe when it was cleaned, Review now")
        XCTAssertEqual(review.holds, .none)
    }

    func testAnOnlyCopyIsLeftOutOfTheRestEvenWithoutItsHold() {
        let review = CleanReview.rest(of: kept([backup, logs]), in: byPath([backup, logs]), reportOnly: .none, holds: .none)

        XCTAssertEqual(paths(review), [logs.path])
        XCTAssertEqual(review.leftOut.map(\.reason), [.onlyCopy])
    }

    func testARefreshOfTheRestStaysTheRest() {
        let review = CleanReview.rest(of: kept([cache, logs]), in: byPath([cache, logs]), reportOnly: .none, holds: .none)

        let again = review.refreshed(CleanReview.Current(holds: .init(hot: [logs.path])))

        XCTAssertTrue(again.isRest)
        XCTAssertEqual(paths(again), [cache.path])
    }

    func testEverythingLeftOutIsAnEmptyReview() {
        let review = Fixture.review([cache, logs])
            .refreshed(CleanReview.Current(excluded: [cache.path, logs.path]))

        XCTAssertTrue(review.isEmpty)
        XCTAssertEqual(review.totals, .empty)
        XCTAssertTrue(review.groups.isEmpty)
        XCTAssertEqual(review.leftOut.count, 2)
    }

    // MARK: - Groups and folding

    func testGroupsAreBiggestFirstAndSumToTheTotals() {
        let review = Fixture.review(
            [logs, cache, build, site], permanent: [cache.path],
            groups: [build.path: .projects, site.path: .siteData]
        )

        let groups = review.groups

        XCTAssertEqual(groups.map(\.category), [.appCaches, .projects, .siteData])
        XCTAssertEqual(groups.map(\.totals.bytes), [cache.sizeBytes + logs.sizeBytes, build.sizeBytes, site.sizeBytes])
        XCTAssertEqual(groups.reduce(0) { $0 + $1.totals.count }, review.totals.count)
        XCTAssertEqual(groups.reduce(0) { $0 + $1.totals.permanent.bytes }, review.totals.permanent.bytes)
        XCTAssertEqual(groups.reduce(0) { $0 + $1.totals.trash.bytes }, review.totals.trash.bytes)
    }

    func testSmallRowsFoldAtTheListsThresholdAndRowsAreBiggestFirst() {
        let atLine = Fixture.finding("AtLine", CleanListing.smallRowMaxBytes)
        let under = Fixture.finding("Under", CleanListing.smallRowMaxBytes - 1)

        let group = try? XCTUnwrap(Fixture.review([logs, under, atLine, cache]).groups.first)

        XCTAssertEqual(group?.rows.map(\.id), [cache, atLine].map(Fixture.folderId))
        XCTAssertEqual(group?.folded.map(\.id), [under, logs].map(Fixture.folderId))
        XCTAssertEqual(group?.foldedPart.count, 2)
        XCTAssertEqual(group?.foldedPart.bytes, under.sizeBytes + logs.sizeBytes)
    }

    func testFoldingNeverHidesAnOnlyCopyAReviewRowOrAPermanentDelete() {
        let smallBackup = Fixture.onlyBackup("SmallBackup", Fixture.small)
        let smallReview = Fixture.finding("SmallReview", Fixture.small + 1, risk: .review)
        let smallPermanent = Fixture.finding("SmallPermanent", Fixture.small + 2)
        let plain = Fixture.finding("Plain", Fixture.small - 1)
        let review = Fixture.review(
            [logs, plain, smallBackup, smallReview, smallPermanent, cache], permanent: [smallPermanent.path],
            holds: .init(onlyCopies: [smallBackup.path])
        )

        let group = try? XCTUnwrap(review.groups.first)

        XCTAssertEqual(Set(group?.folded.map(\.id) ?? []), Set([logs, plain].map(Fixture.folderId)))
        XCTAssertEqual(
            group?.rows.map(\.id), [cache, smallPermanent, smallReview, smallBackup].map(Fixture.folderId),
            "shown, and still biggest first"
        )
        XCTAssertEqual(group?.rows.map(\.neverFolds), [false, true, true, true])
        XCTAssertEqual(group?.rows.last?.onlyCopyCount, 1)
    }

    func testOneSmallRowIsListedEvenBesideSmallRowsThatNeverFold() {
        let smallReview = Fixture.finding("SmallReview", Fixture.small + 1, risk: .review)

        let alone = Fixture.review([cache, logs]).groups.first
        let beside = Fixture.review([cache, logs, smallReview]).groups.first

        XCTAssertEqual(alone?.rows.map(\.id), [cache, logs].map(Fixture.folderId))
        XCTAssertEqual(alone?.folded.isEmpty, true)
        XCTAssertEqual(Set(beside?.rows.map(\.id) ?? []), Set([cache, smallReview, logs].map(Fixture.folderId)))
        XCTAssertEqual(beside?.folded.isEmpty, true)
    }

    func testAFindingWithoutAListRowIsStillShown() {
        let review = Fixture.review([cache, logs], unlisted: [logs.path])

        let other = review.groups.first { $0.category == nil }

        XCTAssertEqual(other?.rows.map(\.id), [logs.path])
        XCTAssertEqual(other?.rows.map(\.title), ["data"])
        XCTAssertEqual(other?.folded.isEmpty, true)
        XCTAssertEqual(review.groups.reduce(0) { $0 + $1.totals.count }, 2)
    }

    func testARowCarriesWhyTheListHeldIt() {
        let review = Fixture.review(
            [cache, build, logs], permanent: [logs.path], holds: .init(hot: [cache.path], projectHeld: [build.path])
        )

        let rows = Dictionary(uniqueKeysWithValues: review.groups.flatMap { $0.rows + $0.folded }.map { ($0.id, $0) })

        XCTAssertEqual(rows[Fixture.folderId(cache)]?.isHot, true)
        XCTAssertEqual(rows[Fixture.folderId(build)]?.isProjectHeld, true)
        XCTAssertEqual(rows[Fixture.folderId(logs)]?.isHot, false)
        XCTAssertEqual(rows[Fixture.folderId(logs)]?.totals.kind, .permanentOnly)
        XCTAssertEqual(rows[Fixture.folderId(cache)]?.folderPath, Fixture.root + "/Cache")
    }
}
