import AppKit
import XCTest
import PareCore
@testable import PareApp

/// Each note button opens exactly one place and never changes anything itself.
@MainActor
final class DiagnosticActionPerformerTests: XCTestCase {

    func testEachActionRoutesToItsTarget() {
        var opened: [[URL]] = []
        var revealed: [String] = []
        var shown: [[Int32]] = []
        let performer = DiagnosticActionPerformer(
            openFirst: { opened.append($0) },
            reveal: { revealed.append($0) },
            showProcesses: { shown.append($0) }
        )

        performer.perform(.openLoginItems)
        performer.perform(.openICloudStorage)
        performer.perform(.openDockerDesktop)
        performer.perform(.revealInFinder(path: "/x.plist"))
        performer.perform(.showProcesses(pids: [10, 40]))

        XCTAssertEqual(opened, [SystemSettingsLinks.loginItems, SystemSettingsLinks.iCloudStorage, DockerDesktopLinks.dashboard])
        XCTAssertEqual(revealed, ["/x.plist"])
        XCTAssertEqual(shown, [[10, 40]])
    }

    func testCopyWritesExactlyTheCommandAndOpenAppOnlyOpens() {
        var copied: [String] = []
        var launched: [String] = []
        var opened: [[URL]] = []
        var revealed: [String] = []
        var shown: [[Int32]] = []
        let performer = DiagnosticActionPerformer(
            openFirst: { opened.append($0) },
            reveal: { revealed.append($0) },
            showProcesses: { shown.append($0) },
            copy: { copied.append($0) },
            openApp: { launched.append($0) }
        )

        performer.perform(.copyCommand("limactl delete build"))
        performer.perform(.openApp(bundleID: "com.example.vm", name: "Example"))

        XCTAssertEqual(copied, ["limactl delete build"])
        XCTAssertEqual(launched, ["com.example.vm"])
        XCTAssertTrue(opened.isEmpty)
        XCTAssertTrue(revealed.isEmpty)
        XCTAssertTrue(shown.isEmpty)
    }

    func testCopyPutsExactlyTheCommandOnThePasteboard() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("left over", forType: .string)

        DiagnosticActionPerformer(reveal: { _ in }, showProcesses: { _ in }, copy: { DiagnosticActionPerformer.write($0, to: pasteboard) })
            .perform(.copyCommand("avdmanager delete avd -n Pixel_8"))

        XCTAssertEqual(pasteboard.string(forType: .string), "avdmanager delete avd -n Pixel_8")
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
    }

    func testProcessesButtonOpensParesTabOnTheScansProcesses() {
        let store = SnapshotFixtures.makeModelStore()
        store.scan.applySnapshotResults(ScanReport(findings: [], summaries: []))
        var opened: [AppDestination] = []

        store.showProcesses([SnapshotFixtures.xcodeProcess.pid], select: { opened.append($0) })
        store.processes.applySnapshotTree(SnapshotFixtures.processTree, expanded: [])

        XCTAssertEqual(opened, [.processes])
        XCTAssertEqual(store.processes.screen.rows.map(\.id), [SnapshotFixtures.xcodeProcess])
        XCTAssertTrue(store.processes.selection.isEmpty)
        XCTAssertNil(store.processes.quitRequest)
    }

    func testWithoutAScanDateNoProcessIsNamed() {
        let store = SnapshotFixtures.makeModelStore()

        store.showProcesses([SnapshotFixtures.xcodeProcess.pid], select: { _ in })
        store.processes.applySnapshotTree(SnapshotFixtures.processTree, expanded: [])

        XCTAssertTrue(store.processes.screen.rows.isEmpty)
    }

    func testNoButtonChangesAnythingItself() {
        var touched: [String] = []
        let performer = DiagnosticActionPerformer(
            openFirst: { _ in touched.append("open") },
            reveal: { _ in touched.append("reveal") },
            showProcesses: { _ in touched.append("processes") },
            copy: { _ in touched.append("copy") },
            openApp: { _ in touched.append("app") }
        )
        let actions: [DiagnosticAction] = [
            .showProcesses(pids: [7]), .openLoginItems, .revealInFinder(path: "/x"), .openICloudStorage,
            .openDockerDesktop, .copyCommand("ollama list"), .openApp(bundleID: "com.example.vm", name: "Example"),
        ]

        for action in actions { performer.perform(action) }

        XCTAssertEqual(touched, ["processes", "open", "reveal", "open", "open", "copy", "app"], "one place each")
    }

    func testHelpSaysWhatATitleCannot() {
        XCTAssertEqual(DiagnosticActionPerformer.help(for: .openDockerDesktop), "Starts Docker's VM.")
        XCTAssertEqual(DiagnosticActionPerformer.help(for: .copyCommand("ollama list")), "Copies the command. Pare never runs it.")
        XCTAssertNil(DiagnosticActionPerformer.help(for: .showProcesses(pids: [])))
        XCTAssertNil(DiagnosticActionPerformer.help(for: .openApp(bundleID: "com.example.vm", name: "Example")))
    }

    func testButtonTitles() {
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .copyCommand("ollama list")), "Copy Command")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openApp(bundleID: "com.example.vm", name: "Example")), "Open Example")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .showProcesses(pids: [])), "Processes")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openLoginItems), "Login Items")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .revealInFinder(path: "/x")), "Show in Finder")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openICloudStorage), "iCloud Storage")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openDockerDesktop), "Docker Desktop")
    }
}
