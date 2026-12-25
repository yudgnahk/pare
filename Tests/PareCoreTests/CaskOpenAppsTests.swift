import XCTest
@testable import PareCore

/// Which open apps `brew uninstall` would delete under the user, and which it quits itself.
final class CaskOpenAppsTests: XCTestCase {
    private static let folder = "/nonexistent/pare-fixture/Applications"
    private static let paint = folder + "/Paint.app"

    private func cask(paths: [String] = [paint], closes: [String] = []) -> BrewCask {
        BrewCask(
            token: "paint", version: "1", autoUpdates: false, installedAppNames: ["Paint.app"], installDate: nil,
            installedAppPaths: paths, closedAppIDs: closes
        )
    }

    private func app(_ path: String, id: String? = "com.example.paint") -> RunningApp {
        RunningApp(bundleIdentifier: id, name: "Paint", bundleURL: URL(fileURLWithPath: path))
    }

    func testAnOpenAppIsLeftOpenUnlessTheCaskQuitsIt() {
        let cases: [(name: String, cask: BrewCask, apps: [RunningApp], executables: [String], left: [String], quit: [String])] = [
            ("nothing runs", cask(), [], ["/usr/bin/true"], [], []),
            ("open", cask(), [app(Self.paint)], [], ["Paint"], []),
            ("open without an ID", cask(closes: ["com.example.paint"]), [app(Self.paint, id: nil)], [], ["Paint"], []),
            ("Homebrew quits it", cask(closes: ["com.example.*"]), [app(Self.paint)], [Self.paint + "/Contents/MacOS/Paint"], [], ["Paint"]),
            ("Homebrew quits another app", cask(closes: ["com.example.helper"]), [app(Self.paint)], [], ["Paint"], []),
            ("only the process list sees it", cask(), [], [Self.paint + "/Contents/MacOS/Paint"], ["Paint"], []),
            ("a copy elsewhere", cask(), [app("/nonexistent/pare-fixture/Other/Paint.app")], [], [], []),
            ("a longer name", cask(), [app(Self.paint + ".old")], [Self.paint + ".old/Contents/MacOS/Paint"], [], []),
            ("a helper inside", cask(), [], [Self.paint + "/Contents/Library/LoginItems/Helper.app/Contents/MacOS/Helper"], [], []),
            ("no path known: by name", cask(paths: []), [app(Self.paint)], [], ["Paint"], []),
        ]
        for testCase in cases {
            let open = CaskOpenApps(cask: testCase.cask, apps: testCase.apps, executables: testCase.executables)
            XCTAssertEqual(open.leftOpen, testCase.left, testCase.name)
            XCTAssertEqual(open.quitByHomebrew, testCase.quit, testCase.name)
        }
    }
}
