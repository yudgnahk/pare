import XCTest
import PareCore
@testable import PareApp

/// Answers from memory: no file is read and launchd is never asked.
final class FakeSystemFiles: SystemFilesInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var isHeld: Bool
    private var guideCount = 0
    private var refreshCount = 0
    private var goneNow: Set<String> = []
    private var offered: VendorUninstaller?
    private let ownership: [String: SystemItemOwnership]

    init(ownership: [String: SystemItemOwnership], uninstaller: VendorUninstaller? = nil, held: Bool = false) {
        self.ownership = ownership
        offered = uninstaller
        isHeld = held
    }

    var guideCalls: Int { lock.withLock { guideCount } }
    var refreshCalls: Int { lock.withLock { refreshCount } }

    func release() { lock.withLock { isHeld = false } }
    func setGone(_ paths: Set<String>) { lock.withLock { goneNow = paths } }
    func setUninstaller(_ uninstaller: VendorUninstaller?) { lock.withLock { offered = uninstaller } }

    func guide(for app: InstalledApp, leftovers: [AppLeftover], installed: [InstalledApp]) async -> SystemFilesGuide? {
        lock.withLock { guideCount += 1 }
        while lock.withLock({ isHeld }) { try? await Task.sleep(nanoseconds: 5_000_000) }
        let items = leftovers.filter { UninstallGroups.kind(of: $0) == .systemFiles }.map {
            SystemItem(path: $0.path, category: $0.category, ownership: ownership[$0.path] ?? .unsure, label: nil)
        }
        return items.isEmpty ? nil : lock.withLock { SystemFilesGuide(items: items, gone: goneNow, uninstaller: offered) }
    }

    func refreshed(_ guide: SystemFilesGuide, for app: InstalledApp) async -> SystemFilesGuide {
        lock.withLock {
            refreshCount += 1
            return SystemFilesGuide(items: guide.items, gone: goneNow, uninstaller: offered)
        }
    }

    func uninstaller(for app: InstalledApp) -> VendorUninstaller? { lock.withLock { offered } }
}

@MainActor
final class UninstallSystemFilesTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private static let daemon = "/tmp/pare-test/Library/LaunchDaemons/com.test.harbor.plist"
    private static let helper = "/tmp/pare-test/Library/PrivilegedHelperTools/com.test.harbor.helper"
    private static let sharedDaemon = "/tmp/pare-test/Library/LaunchDaemons/com.test.updater.plist"
    private static let unsureDaemon = "/tmp/pare-test/Library/LaunchDaemons/com.test.harbor.extra.plist"
    private static let ownership: [String: SystemItemOwnership] = [
        daemon: .owned, helper: .owned, sharedDaemon: .shared(with: "Lumen"), unsureDaemon: .unsure,
    ]
    private static let uninstaller = VendorUninstaller(url: URL(fileURLWithPath: "/tmp/pare-test/Harbor Uninstaller.app"))
    private static let other = VendorUninstaller(url: URL(fileURLWithPath: "/tmp/pare-test/Other Uninstaller.app"))

    /// The reason `AppUninstaller` gives every file it finds in the system launch folders.
    private static let systemReason = "System file, needs an administrator"

    private static let systemLeftovers: [AppLeftover] = [
        AppLeftover(path: daemon, sizeBytes: 1, category: .launchDaemons, reportOnlyReason: systemReason),
        AppLeftover(path: sharedDaemon, sizeBytes: 1, category: .launchDaemons, reportOnlyReason: systemReason),
        AppLeftover(path: unsureDaemon, sizeBytes: 1, category: .launchDaemons, reportOnlyReason: systemReason),
        AppLeftover(path: helper, sizeBytes: 1, category: .privilegedHelpers, reportOnlyReason: systemReason),
    ]

    private func makeModel(_ fake: FakeSystemFiles, uninstaller: RecordingUninstaller = RecordingUninstaller()) -> AppManagerViewModel {
        let model = AppManagerViewModel(
            leftoverFinder: { app, _, _ in Kit.leftovers(of: app) + Self.systemLeftovers },
            batchRunner: UninstallBatchRunner(uninstaller: uninstaller),
            bundleState: { _ in .movable },
            processQuitter: WillingQuitter(),
            caskRecords: NoCaskRecords(),
            homebrewIsBusy: { false },
            systemFiles: fake
        )
        model.apps = [Kit.app("Harbor")]
        return model
    }

    private func item(of model: AppManagerViewModel) throws -> AppUninstallItem {
        try XCTUnwrap(model.uninstallBatch?.items.first)
    }

    private func guide(of model: AppManagerViewModel) -> SystemFilesGuide? {
        model.systemGuides[Kit.app("Harbor").id]
    }

    /// Opens the Review, waits for the guide, runs the uninstall and waits for the Result.
    private func finishedModel(_ fake: FakeSystemFiles) async throws -> AppManagerViewModel {
        let model = makeModel(fake)
        try await Kit.openReview(model)
        try await Kit.waitUntil { self.guide(of: model) != nil }
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        return model
    }

    // MARK: - The uninstall does not depend on the guide

    func testTheReviewNeverWaitsForTheSystemFilesCheck() async throws {
        let fake = FakeSystemFiles(ownership: Self.ownership, held: true)
        let recorder = RecordingUninstaller()
        let model = makeModel(fake, uninstaller: recorder)

        try await Kit.openReview(model)

        XCTAssertTrue(model.canConfirmUninstall, "The button is ready while the files are still being read")
        XCTAssertNil(guide(of: model))
        let row = try item(of: model)
        XCTAssertEqual(model.systemFilesMode(of: row, outcome: nil), .review)

        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        fake.release()

        XCTAssertEqual(recorder.calls.map(\.leftovers), [[Kit.cachePath("Harbor")]], "System files are never sent to the uninstaller")
        XCTAssertEqual(model.uninstallOutcomes.map(\.isClean), [true], "Files Pare never moves are no problem of the run")
    }

    func testTheGuideIsReadOncePerLeftoverCheckNotPerRender() async throws {
        let fake = FakeSystemFiles(ownership: Self.ownership)
        let model = makeModel(fake)
        try await Kit.openReview(model)
        try await Kit.waitUntil { self.guide(of: model) != nil }

        let row = try item(of: model)
        for _ in 0..<5 { _ = model.systemFilesMode(of: row, outcome: nil) }

        XCTAssertEqual(fake.guideCalls, 1)
        XCTAssertEqual(fake.refreshCalls, 0)
        XCTAssertEqual(Set(guide(of: model)?.items.map(\.path) ?? []), Set(Self.systemLeftovers.map(\.path)))
    }

    // MARK: - Finder

    func testFinderGetsOnlyOwnedFilesOneSelectionPerFolder() async throws {
        let model = try await finishedModel(FakeSystemFiles(ownership: Self.ownership))
        var revealed: [[String]] = []
        model.revealInFinder = { revealed.append($0.map(\.path)) }
        let row = try item(of: model)

        model.showSystemFilesInFinder(of: row)

        XCTAssertEqual(revealed, [[Self.daemon], [Self.helper]])
        XCTAssertFalse(revealed.joined().contains(Self.sharedDaemon))
        XCTAssertFalse(revealed.joined().contains(Self.unsureDaemon))
    }

    func testFinderStepIsNotOfferedWhileTheAppIsStillThere() async throws {
        let fake = FakeSystemFiles(ownership: Self.ownership)
        let model = makeModel(fake)
        try await Kit.openReview(model)
        try await Kit.waitUntil { self.guide(of: model) != nil }
        var revealed: [[URL]] = []
        model.revealInFinder = { revealed.append($0) }
        let row = try item(of: model)

        let file = try XCTUnwrap(guide(of: model)?.items.last)

        model.showSystemFilesInFinder(of: row)
        model.showSystemFile(file, of: row)

        XCTAssertEqual(revealed, [])
    }

    func testAFileThatIsNotInTheGuideIsNotRevealed() async throws {
        let model = try await finishedModel(FakeSystemFiles(ownership: Self.ownership))
        var revealed: [[String]] = []
        model.revealInFinder = { revealed.append($0.map(\.path)) }
        let row = try item(of: model)
        let stranger = SystemItem(path: "/tmp/pare-test/Library/LaunchDaemons/other.plist", category: .launchDaemons, ownership: .unsure, label: nil)
        let unsure = try XCTUnwrap(guide(of: model)?.items.first { $0.ownership == .unsure })

        model.showSystemFile(stranger, of: row)
        model.showSystemFile(unsure, of: row)

        XCTAssertEqual(revealed, [[Self.unsureDaemon]])
    }

    // MARK: - Re-check

    func testARecheckTurnsMovedFilesGoneAndKeepsTheClasses() async throws {
        let fake = FakeSystemFiles(ownership: Self.ownership)
        let model = try await finishedModel(fake)
        let before = try XCTUnwrap(guide(of: model))

        fake.setGone([Self.daemon, Self.helper])
        model.recheckSystemFiles()
        try await Kit.waitUntil { self.guide(of: model)?.allOwnedGone == true }

        let after = try XCTUnwrap(guide(of: model))
        XCTAssertEqual(after.items, before.items)
        XCTAssertEqual(after.finderSelections, [])
        XCTAssertEqual(fake.guideCalls, 1, "Classes are read while the app is there, never again")
        XCTAssertEqual(SystemFilesText.heading(of: after).title, SystemFilesText.removedTitle)
    }

    func testClosingTheTaskDropsTheGuides() async throws {
        let model = try await finishedModel(FakeSystemFiles(ownership: Self.ownership))

        model.leaveTask()

        XCTAssertEqual(model.systemGuides, [:])
    }

    // MARK: - The vendor's uninstaller

    func testTheUninstallerOpensOnlyOnTheClick() async throws {
        let fake = FakeSystemFiles(ownership: Self.ownership, uninstaller: Self.uninstaller)
        let model = makeModel(fake)
        var opened: [URL] = []
        model.openUninstallerApp = { opened.append($0) }
        try await Kit.openReview(model)
        try await Kit.waitUntil { self.guide(of: model)?.uninstaller != nil }
        XCTAssertEqual(opened, [], "Finding it opens nothing")
        let row = try item(of: model)

        model.openUninstaller(of: row)
        try await Kit.waitUntil { !opened.isEmpty }

        XCTAssertEqual(opened, [Self.uninstaller.url])
    }

    func testAnUninstallerThatChangedSinceItWasShownIsNotOpened() async throws {
        let fake = FakeSystemFiles(ownership: Self.ownership, uninstaller: Self.uninstaller)
        let model = makeModel(fake)
        var opened: [URL] = []
        model.openUninstallerApp = { opened.append($0) }
        try await Kit.openReview(model)
        try await Kit.waitUntil { self.guide(of: model)?.uninstaller != nil }

        let row = try item(of: model)

        fake.setUninstaller(Self.other)
        model.openUninstaller(of: row)
        try await Kit.waitUntil { self.guide(of: model)?.uninstaller == Self.other }

        XCTAssertEqual(opened, [])
    }

    func testNothingOpensWhileFilesMove() async throws {
        let fake = FakeSystemFiles(ownership: Self.ownership, uninstaller: Self.uninstaller)
        let recorder = RecordingUninstaller(held: true)
        let model = makeModel(fake, uninstaller: recorder)
        var opened: [URL] = []
        var revealed: [[URL]] = []
        model.openUninstallerApp = { opened.append($0) }
        model.revealInFinder = { revealed.append($0) }
        try await Kit.openReview(model)
        try await Kit.waitUntil { self.guide(of: model)?.uninstaller != nil }
        model.confirmUninstall()
        try await Kit.waitUntil { !recorder.calls.isEmpty }
        let row = try item(of: model)

        XCTAssertEqual(model.systemFilesMode(of: row, outcome: nil), .quiet)
        model.openUninstaller(of: row)
        model.showSystemFilesInFinder(of: row)
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(opened, [])
        XCTAssertEqual(revealed, [])
        recorder.release()
        try await Kit.waitUntil { model.uninstallState == .finished }
    }

    // MARK: - Modes

    func testModeFollowsTheAppNotTheGuide() throws {
        let app = Kit.app("Harbor")
        let empty = UninstallBatch(apps: [app])
        let withFiles = try XCTUnwrap(empty.receiving(Self.systemLeftovers, forApp: app.id, batchID: empty.id).items.first)
        let without = try XCTUnwrap(empty.receiving(Kit.leftovers(of: app), forApp: app.id, batchID: empty.id).items.first)
        let goneBatch = empty.updatingBundleStates { _ in .gone }
        let gone = try XCTUnwrap(goneBatch.receiving(Self.systemLeftovers, forApp: app.id, batchID: goneBatch.id).items.first)
        let removed = AppUninstallOutcome(app: app, status: .finished(AppUninstallResult(
            trashed: [app.path], skipped: [], failed: [], transactionID: nil, undoSaveError: nil
        )))
        let refused = AppUninstallOutcome(app: app, status: .refused("Harbor is running."), refusal: .appRunning("Harbor"))

        XCTAssertEqual(SystemFilesMode.of(without, outcome: nil, state: .confirming, isBack: false), .hidden)
        XCTAssertEqual(SystemFilesMode.of(withFiles, outcome: nil, state: .confirming, isBack: false), .review)
        XCTAssertEqual(SystemFilesMode.of(gone, outcome: nil, state: .confirming, isBack: false), .result)
        XCTAssertEqual(SystemFilesMode.of(withFiles, outcome: nil, state: .uninstalling, isBack: false), .quiet)
        XCTAssertEqual(SystemFilesMode.of(withFiles, outcome: removed, state: .uninstalling, isBack: false), .quiet)
        XCTAssertEqual(SystemFilesMode.of(withFiles, outcome: removed, state: .finished, isBack: false), .result)
        XCTAssertEqual(SystemFilesMode.of(withFiles, outcome: refused, state: .finished, isBack: false), .review)
        XCTAssertEqual(SystemFilesMode.of(withFiles, outcome: removed, state: .undoing, isBack: false), .quiet)
        XCTAssertEqual(SystemFilesMode.of(withFiles, outcome: removed, state: .finished, isBack: true), .quiet)
    }
}
