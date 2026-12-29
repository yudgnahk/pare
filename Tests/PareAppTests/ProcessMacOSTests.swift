import XCTest
@testable import PareApp
@testable import PareCore

/// macOS's own processes stand in one line; hiding them changes what is drawn and nothing else.
@MainActor
final class ProcessMacOSTests: XCTestCase {
    private let slack = ScreenProcess(pid: 10, name: "Slack", mb: 300)
    private let figma = ScreenProcess(pid: 20, name: "Figma", mb: 200)
    private let trustd = ScreenProcess(pid: 40, name: "trustd", mb: 500, binary: "/usr/libexec/trustd")
    /// The user's own, although macOS started it.
    private let importer = ScreenProcess(pid: 41, parent: 40, name: "Importer", mb: 50)

    private func loaded(_ processes: [ScreenProcess]) async -> (ProcessMonitorViewModel, ScreenProvider) {
        let provider = ScreenProvider(processes)
        let model = ProcessMonitorViewModel.fixture(provider)
        await model.refreshOnce()
        return (model, provider)
    }

    private func sample(_ model: ProcessMonitorViewModel, _ processes: [ScreenProcess]) {
        let reading = SystemVitalsReading(memoryTotalBytes: 16 << 30, memoryPressure: .warning, swapUsedBytes: 0)
        model.applySnapshotTree(ScreenProcess.tree(processes), expanded: [], readings: [reading])
    }

    private func pids(_ model: ProcessMonitorViewModel) -> [Int32] { model.screen.rows.map(\.id.pid) }

    // MARK: - What is listed

    func testMacOSIsHiddenAtFirstAndTheUsersOwnNeverIs() async {
        let (model, _) = await loaded([trustd, importer, slack, figma])

        XCTAssertEqual(pids(model), [10, 20, 41], "Importer stands at the top level, by its own memory")
        XCTAssertEqual(model.screen.rows.map(\.depth), [0, 0, 0])
        XCTAssertEqual(model.screen.countText, "3 processes")
        XCTAssertEqual(model.screen.processCount, 4)

        model.toggleMacOS()
        XCTAssertEqual(pids(model), [40, 10, 20])
        XCTAssertEqual(model.screen.countText, "4 processes")

        model.toggleMacOS()
        XCTAssertEqual(pids(model), [10, 20, 41])
    }

    func testTheChoiceOutlastsSamplesAndTheTab() async {
        let (model, _) = await loaded([trustd, slack])
        let host = UUID()
        model.activate(host: host, visible: false)
        model.toggleMacOS()

        model.deactivate(host: host)
        await model.refreshOnce()

        XCTAssertEqual(pids(model), [40, 10])
        XCTAssertEqual(model.screen.macOSLine?.isShown, true)
    }

    func testAnUnknownExecutableStays() async {
        let unknown = ScreenProcess(pid: 60, name: "mystery", binary: "mystery")
        let (model, _) = await loaded([trustd, unknown])

        XCTAssertEqual(model.eligibility[unknown.id], .blocked(.unknownExecutable))
        XCTAssertEqual(pids(model), [60])
    }

    func testARowSaysThatItsTotalCountsWhatIsNotListed() async throws {
        let helper = ScreenProcess(pid: 11, parent: 10, name: "helperd", mb: 20, binary: "/usr/libexec/helperd")
        let (model, _) = await loaded([slack, helper])

        let hidden = try XCTUnwrap(model.screen.rows.first)
        XCTAssertFalse(hidden.hasChildren, "nothing to open")
        XCTAssertEqual(hidden.processCount, 2)
        XCTAssertEqual(hidden.memoryText, ProcessFormat.memory(320 << 20))
        XCTAssertTrue(hidden.helpText.contains("\nThis process: \(ProcessFormat.memory(300 << 20)), "))
        XCTAssertTrue(hidden.helpText.contains("\nNot listed under it: 1 process of macOS."))

        model.toggleMacOS()
        let shown = try XCTUnwrap(model.screen.rows.first)
        XCTAssertTrue(shown.hasChildren)
        XCTAssertEqual(shown.memoryText, hidden.memoryText)
        XCTAssertFalse(shown.helpText.contains("Not listed"))
    }

    // MARK: - The line

    func testTheLineCountsMacOSAloneHiddenOrShown() throws {
        let model = ProcessMonitorViewModel.fixture()
        var system = trustd
        system.cpu = 12
        sample(model, [system, importer, slack])
        let summary = "macOS · 1 process · \(ProcessFormat.memory(500 << 20)) · 12% CPU"

        let hidden = try XCTUnwrap(model.screen.macOSLine)
        XCTAssertEqual(hidden.summary, summary, "not Importer, which is listed")
        XCTAssertEqual(hidden.actionTitle, "Show")
        XCTAssertNil(hidden.busyText)
        XCTAssertEqual(hidden.accessibilityValue, "1 process, Memory \(ProcessFormat.memory(500 << 20)), CPU 12%, hidden")

        model.toggleMacOS()
        XCTAssertEqual(model.screen.macOSLine?.summary, summary)
        XCTAssertEqual(model.screen.macOSLine?.actionTitle, "Hide")
    }

    func testABusyHiddenProcessIsNamedAndTheVerdictReadsTheWholeTree() {
        let model = ProcessMonitorViewModel.fixture()
        let busy = ScreenProcess(pid: 50, name: "siriactionsd", mb: 4_096, cpu: 96, binary: "/usr/libexec/siriactionsd")
        sample(model, [busy, slack])

        XCTAssertEqual(model.screen.macOSLine?.busyText, "siriactionsd 96%")
        XCTAssertEqual(model.screen.macOSLine?.accessibilityValue.contains("busiest siriactionsd 96%"), true)
        XCTAssertTrue(model.screen.health.detail.contains("siriactionsd"), "it holds the memory")

        let health = model.screen.health
        model.toggleMacOS()
        XCTAssertNil(model.screen.macOSLine?.busyText, "its row says it")
        XCTAssertEqual(model.screen.health, health)
    }

    func testWithoutMacOSProcessesThereIsNoLine() async {
        let (model, _) = await loaded([slack])
        XCTAssertNil(model.screen.macOSLine)
        XCTAssertEqual(model.screen.countText, "1 process")
    }

    // MARK: - Filters

    func testASearchAChipAndSmartScanFindHiddenProcesses() async {
        let workers = [61, 62].map { ScreenProcess(pid: $0, name: "mdworker", mb: 80, binary: "/usr/libexec/mdworker") }
        let (model, _) = await loaded([trustd, slack] + workers)
        XCTAssertEqual(model.screen.kinds.map(\.name), ["mdworker"])

        model.query = "trustd"
        XCTAssertEqual(pids(model), [40])
        XCTAssertEqual(model.screen.countText, "1 of 4 · \(ProcessFormat.memory(500 << 20))")
        XCTAssertNil(model.screen.macOSLine, "the search looks through all of them")

        model.query = model.screen.kinds[0].name
        XCTAssertEqual(pids(model), [61, 62])

        model.show(pids: [40], seenAt: Date(timeIntervalSince1970: 100))
        await model.refreshOnce()
        XCTAssertEqual(pids(model), [40])

        model.showAll()
        XCTAssertEqual(pids(model), [10], "hidden again")
        XCTAssertNotNil(model.screen.macOSLine)
    }

    // MARK: - Order

    func testTheHeldOrderIsKeptAndTheOtherRowsKeepTheirsWhenShown() async {
        let (model, provider) = await loaded([trustd, importer, slack, figma])
        model.toggleSelection(slack.id)
        var grown = importer
        grown.mb = 900
        var heavier = figma
        heavier.mb = 400
        provider.set([trustd, grown, slack, heavier])

        await model.refreshOnce()
        XCTAssertEqual(pids(model), [10, 20, 41])
        model.toggleMacOS()
        XCTAssertEqual(pids(model), [40, 10, 20])
        XCTAssertEqual(model.selection, [slack.id])

        model.toggleMacOS()
        model.toggleSelection(slack.id)
        await model.refreshOnce()
        XCTAssertEqual(pids(model), [41, 20, 10])
    }
}
