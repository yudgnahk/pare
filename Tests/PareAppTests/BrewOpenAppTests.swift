import PareCore
import XCTest
@testable import PareApp

/// Homebrew deletes a cask's app while it runs, so Pare names it in the Review and holds the cask back.
@MainActor
final class BrewOpenAppTests: XCTestCase {
    /// Open apps that a test can change between the Review and the command.
    private final class Desktop: RunningAppsProviding, @unchecked Sendable {
        private let lock = NSLock()
        private var apps: [RunningApp] = []

        func open(_ name: String) {
            let app = RunningApp(
                bundleIdentifier: "com.example.\(name.lowercased())", name: name, bundleURL: URL(fileURLWithPath: BrewOpenAppTests.path(name))
            )
            lock.withLock { apps.append(app) }
        }

        func quitAll() { lock.withLock { apps = [] } }
        func runningApps() -> [RunningApp] { lock.withLock { apps } }
    }

    private nonisolated static func path(_ name: String) -> String { "/nonexistent/pare-fixture/Applications/\(name).app" }

    private func cask(_ name: String, closes: [String] = []) -> BrewCask {
        BrewCask(
            token: name.lowercased(), version: "1.0", autoUpdates: false, installedAppNames: ["\(name).app"], installDate: nil,
            installedAppPaths: [Self.path(name)], closedAppIDs: closes
        )
    }

    private func model(
        _ desktop: Desktop, processes: FixedProcessList = FixedProcessList(), left: [String] = []
    ) -> (vm: HomebrewManagerViewModel, brew: ScriptedBrew) {
        let brew = ScriptedBrew { arguments in
            switch arguments.first {
            case "info": return ScriptedBrew.info(casks: left)
            case "outdated": return ScriptedBrew.outdated(casks: [])
            default: return ScriptedBrew.ok("")
            }
        }
        let vm = HomebrewManagerViewModel(
            runner: brew.runner, activity: HomebrewActivity(), runningApps: desktop, runningExecutables: processes
        )
        return (vm, brew)
    }

    private func request(_ casks: [BrewCask], in vm: HomebrewManagerViewModel) {
        vm.requestConfirmation(action: .uninstallCasks, steps: casks.map(BrewBulkPlanning.uninstallStep(for:)), casks: casks)
    }

    private func finish(_ vm: HomebrewManagerViewModel) async throws {
        vm.confirmPendingOperation()
        for _ in 0..<250 where vm.isOperationRunning { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(vm.isOperationRunning)
    }

    private func warnings(_ vm: HomebrewManagerViewModel) throws -> [String] {
        try XCTUnwrap(vm.pendingConfirmation.flatMap { BrewUninstallReviewText($0) }).warnings
    }

    func testTheReviewNamesTheOpenAppsAndLooksAgain() throws {
        let desktop = Desktop()
        desktop.open("Paint")
        desktop.open("Ledger")
        let vm = model(desktop).vm
        request([cask("Paint"), cask("Ledger", closes: ["com.example.ledger"]), cask("Tidepool")], in: vm)
        XCTAssertEqual(try warnings(vm), [
            BrewUninstallReviewText.permanent, "Paint is open. Quit it first, or Pare skips it.", "Ledger is open. Homebrew quits it.",
            BrewUninstallReviewText.quitWarning,
        ])

        desktop.quitAll()
        vm.refreshReview()
        XCTAssertEqual(try warnings(vm), [BrewUninstallReviewText.permanent, BrewUninstallReviewText.quitWarning])
    }

    /// Opened after the Review: only the look right before the command can see it.
    func testAnOpenAppHoldsBackItsCaskAndTheOthersGoOn() async throws {
        let desktop = Desktop()
        let (vm, brew) = model(desktop, left: ["paint"])
        request([cask("Paint"), cask("Tidepool")], in: vm)
        desktop.open("Paint")
        try await finish(vm)

        XCTAssertEqual(brew.commands.filter { $0.first == "uninstall" }, [["uninstall", "--cask", "tidepool"]])
        XCTAssertEqual(vm.taskRun?.kept[BrewTarget(token: "paint", isFormula: false)], "Paint is open. Quit Paint first.")
        XCTAssertEqual(vm.operationSummary.last, "Quit Paint first.")
    }

    func testAnAppHomebrewQuitsItselfIsNotHeldBack() async throws {
        let desktop = Desktop()
        desktop.open("Ledger")
        let (vm, brew) = model(desktop)
        request([cask("Ledger", closes: ["com.example.ledger"])], in: vm)
        try await finish(vm)
        XCTAssertEqual(brew.commands.filter { $0.first == "uninstall" }, [["uninstall", "--cask", "ledger"]])
    }

    func testAnUnreadableProcessListHoldsBackEveryCask() async throws {
        let (vm, brew) = model(Desktop(), processes: FixedProcessList(paths: nil), left: ["paint"])
        request([cask("Paint")], in: vm)
        try await finish(vm)
        XCTAssertFalse(brew.commands.contains { $0.first == "uninstall" })
        XCTAssertEqual(
            vm.taskRun?.kept[BrewTarget(token: "paint", isFormula: false)], "Pare could not check whether Paint is open."
        )
    }
}
