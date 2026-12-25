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

    func testButtonTitles() {
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .copyCommand("ollama list")), "Copy Command")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openApp(bundleID: "com.example.vm", name: "Example")), "Open Example")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .showProcesses(pids: [])), "Activity Monitor")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openLoginItems), "Login Items")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .revealInFinder(path: "/x")), "Show in Finder")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openICloudStorage), "iCloud Storage")
        XCTAssertEqual(DiagnosticActionPerformer.title(for: .openDockerDesktop), "Docker Desktop")
    }
}
