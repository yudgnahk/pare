import XCTest
@testable import PareCore

/// Every "is this app running" check reads one list; an app without a bundle ID stays in it.
final class RunningAppsTests: XCTestCase {
    private static let bundle = URL(fileURLWithPath: "/Applications/Tool.app")
    private static let withoutID = RunningApp(bundleIdentifier: nil, name: "Tool", bundleURL: bundle)

    func testAppKeepsItsPathAndFallsBackToANameItHas() {
        let cases: [(id: String?, name: String?, url: URL?, expected: String)] = [
            ("com.example.tool", "Tool", Self.bundle, "Tool"),
            ("com.example.tool", nil, Self.bundle, "com.example.tool"),
            (nil, nil, Self.bundle, "Tool.app"),
            (nil, nil, nil, ""),
        ]
        for testCase in cases {
            let app = WorkspaceRunningAppsProvider.app(
                bundleIdentifier: testCase.id, localizedName: testCase.name, bundleURL: testCase.url
            )
            XCTAssertEqual(app, RunningApp(bundleIdentifier: testCase.id, name: testCase.expected, bundleURL: testCase.url))
        }
    }

    func testAppWithoutABundleIDMatchesNoID() {
        let cask = BrewCask(
            token: "tool", version: "1", autoUpdates: false, installedAppNames: ["Tool.app"], installDate: nil,
            closedAppIDs: ["*"], sendsSignals: true
        )

        XCTAssertNil(cask.appToQuit(among: [Self.withoutID]))
        XCTAssertNil(XcodeActivity.current(runningApps: [Self.withoutID], executables: ["/usr/bin/true"]))
        XCTAssertNil(InUseGate.holder(forPath: "/Users/u/Library/Caches/com.example.tool/a", snapshot: nil) { [Self.withoutID] })
    }

    /// The app list has no "unknown", so an unreadable process list must still refuse on its own.
    func testUnreadableProcessListStaysUnknown() {
        XCTAssertEqual(XcodeActivity.current(runningApps: [], executables: nil), .unknown)
        XCTAssertEqual(XcodeActivity.current(runningApps: [Self.withoutID], executables: nil), .unknown)
        XCTAssertTrue(CodexActivity.isRunning(processNames: nil, bundleIdentifiers: []))
    }
}
