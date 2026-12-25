import XCTest
@testable import PareCore

final class AdoptTests: XCTestCase {

    // MARK: - Fixtures

    /// Real entries of formulae.brew.sh/api/cask.json, cut down to the fields that collide.
    private static let catalog: [[String: Any]] = [
        cask("google-chrome", "159.0.8154.113", app: "Google Chrome.app", quit: ["com.google.Chrome"]),
        cask("wondershare-uniconverter", "18.1", app: "Wondershare UniConverter 18.app", quit: ["com.google.Chrome", "com.Wondershare.UniConverter18"]),
        cask("slack", "4.52.0", app: "Slack.app", quit: ["com.tinyspeck.slackmacgap"]),
        cask("slack@beta", "4.53.1", app: "Slack.app", quit: ["com.tinyspeck.slackmacgap"]),
        cask("firefox", "162.0.2", app: "Firefox.app", quit: ["org.mozilla.firefox"]),
        cask("firefox@beta", "163.0b4", app: "Firefox.app", quit: ["org.mozilla.firefox"]),
        cask("firefox@esr", "153.5.0", app: "Firefox.app", quit: ["org.mozilla.firefox"]),
        cask("ghostty", "1.4.0", app: "Ghostty.app", quit: []),
        cask("ghostty@tip", "1.4.1,abc", app: "Ghostty.app", quit: []),
        cask("chatgpt", "1.2026", app: "ChatGPT.app", quit: ["com.openai.chat"]),
        cask("vincelwt-chatgpt", "0.0.5", app: "ChatGPT.app", quit: [], zap: ["~/Library/Preferences/com.vincelwt.chatgptmac.plist"]),
        cask("crest", "1", app: "Crest.app", quit: []),
        cask("crest-browser", "1", app: "Crest.app", quit: []),
        cask("1password@7", "7.9", app: "1Password 7.app", quit: []),
    ]

    private static func cask(
        _ token: String, _ version: String, app: String, quit: [String], zap: [String] = [], extra: [[String: Any]] = [], disabled: Bool = false
    ) -> [String: Any] {
        var artifacts: [[String: Any]] = [["app": [app], "target": "/Applications/\(app)"]]
        artifacts += extra
        if !quit.isEmpty { artifacts.append(["uninstall": [["quit": quit.count == 1 ? quit[0] as Any : quit as Any]]]) }
        if !zap.isEmpty { artifacts.append(["zap": [["trash": zap]]]) }
        return ["token": token, "version": version, "disabled": disabled, "artifacts": artifacts]
    }

    private func app(
        _ name: String, _ bundleID: String?, version: String = "1.0", folder: String = "/Applications",
        isMAS: Bool = false, isSystem: Bool = false, isManaged: Bool = false
    ) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: bundleID, version: version, buildVersion: "1", path: "\(folder)/\(name).app", sizeBytes: 0,
            installDate: nil, lastUsed: nil, isMAS: isMAS, isSystemApp: isSystem, isHomebrewManaged: isManaged
        )
    }

    private func tokens(
        _ apps: [InstalledApp], catalog: [[String: Any]] = AdoptTests.catalog, installed: Set<String> = [], missing: Set<String> = []
    ) -> [String] {
        MigrationAdvisor.candidates(
            for: apps, catalog: catalog, installedTokens: installed, installedArtifactPaths: [], exists: { !missing.contains($0) }
        ).map(\.caskToken)
    }

    // MARK: - Matching

    func testRealCollisionsGetTheirOwnCaskOrNone() {
        let cases: [(InstalledApp, [String])] = [
            (app("Google Chrome", "com.google.Chrome"), ["google-chrome"]),
            (app("Slack", "com.tinyspeck.slackmacgap"), ["slack"]),
            (app("Firefox", "org.mozilla.firefox"), ["firefox"]),
            (app("Ghostty", "com.mitchellh.ghostty"), ["ghostty"]),
            (app("ChatGPT", "com.openai.chat"), ["chatgpt"]),
            (app("ChatGPT", "com.vincelwt.chatgptmac"), ["vincelwt-chatgpt"]),
            (app("Crest", "com.example.crest"), []),
            (app("1Password 7", "com.agilebits.onepassword7"), []),
            (app("Unknown", "com.google.Chrome"), []),
        ]
        for (app, expected) in cases {
            XCTAssertEqual(tokens([app]), expected, "\(app.name) \(app.bundleID ?? "")")
        }
    }

    /// A Firefox that already is the ESR build must not be handed to the release cask.
    func testACopyWithAVariantsVersionIsNotOffered() {
        XCTAssertEqual(tokens([app("Firefox", "org.mozilla.firefox", version: "153.5.0")]), [])
        XCTAssertEqual(tokens([app("Slack", "com.tinyspeck.slackmacgap", version: "4.52.0")]), ["slack"])
    }

    func testAnotherVendorsAppWithTheSameNameIsNotOffered() {
        XCTAssertEqual(tokens([app("Slack", "com.example.slack")]), [])
    }

    func testAppsHomebrewMustNotTakeOver() {
        let slack = "com.tinyspeck.slackmacgap"
        XCTAssertEqual(tokens([app("Slack", slack, isMAS: true)]), [], "App Store")
        XCTAssertEqual(tokens([app("Slack", slack, isSystem: true)]), [], "system")
        XCTAssertEqual(tokens([app("Slack", slack, isManaged: true)]), [], "already managed")
        XCTAssertEqual(tokens([app("Slack", slack)], installed: ["slack"]), [], "already in Caskroom")
        XCTAssertEqual(tokens([app("Slack", slack, folder: "/Applications/Work")]), [], "Homebrew would add a second copy")
    }

    func testCasksThatWouldInstallMoreAreNotOffered() {
        let both: [[String: Any]] = [["app": ["Extra.app"], "target": "/Applications/Extra.app"]]
        let twoApps = [Self.cask("vlc", "3", app: "VLC.app", quit: [], extra: both)]
        let withPackage = [Self.cask("vlc", "3", app: "VLC.app", quit: [], extra: [["pkg": ["Driver.pkg"]]])]
        let disabled = [Self.cask("vlc", "3", app: "VLC.app", quit: [], disabled: true)]
        let vlc = [app("VLC", "org.videolan.vlc")]

        XCTAssertEqual(tokens(vlc, catalog: twoApps), ["vlc"])
        XCTAssertEqual(tokens(vlc, catalog: twoApps, missing: ["/Applications/Extra.app"]), [])
        XCTAssertEqual(tokens(vlc, catalog: withPackage), [])
        XCTAssertEqual(tokens(vlc, catalog: disabled), [])
    }

    func testCandidatesAreSortedByAppName() {
        let candidates = tokens([app("Slack", "com.tinyspeck.slackmacgap"), app("Firefox", "org.mozilla.firefox")])

        XCTAssertEqual(candidates, ["firefox", "slack"])
    }

    // MARK: - Check before adopting

    private func makeBundle(version: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Adopt-\(UUID().uuidString)/VLC.app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let plist = ["CFBundleIdentifier": "org.videolan.vlc", "CFBundleShortVersionString": version, "CFBundleVersion": "7"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }

    /// `brew info --json=v2 --cask` for a cask that is not installed: `installed` is null, `auto_updates` true or null.
    private func info(
        _ version: String, target: String, autoUpdates: Bool = true, installed: String? = nil,
        extra: String = #", {"uninstall": [{"quit": "org.videolan.vlc"}]}"#
    ) -> String {
        """
        {"formulae": [], "casks": [{"token": "vlc", "version": "\(version)", "installed": \(installed.map { "\"\($0)\"" } ?? "null"),
          "auto_updates": \(autoUpdates ? "true" : "null"), "disabled": false,
          "artifacts": [{"app": ["VLC.app"], "target": "\(target)"}\(extra)]}]}
        """
    }

    private func brew(version: ProcessResult = ScriptedBrew.version(), info: String) -> ScriptedBrew {
        ScriptedBrew { $0 == ["--version"] ? version : ScriptedBrew.ok(info) }
    }

    /// Before 7.0.13 a failed install deleted the adopted app, and a binary link is enough to make one fail.
    func testAdoptingNeedsAHomebrewThatKeepsTheApp() async throws {
        let path = try makeBundle(version: "3.0").path
        let candidate = MigrationCandidate(caskToken: "vlc", appName: "VLC", bundleID: "org.videolan.vlc", currentPath: path)
        let answer = info("3.0", target: path, autoUpdates: false, extra: #", {"binary": ["vlc.wrapper.sh", {"target": "vlc"}]}"#)
        let cases: [(ProcessResult, AdoptVerdict)] = [
            (ScriptedBrew.version("7.0.13"), .sameVersion("3.0")),
            (ScriptedBrew.version("7.0.13-2-gabcdef0"), .sameVersion("3.0")),
            (ScriptedBrew.version("7.1.0"), .sameVersion("3.0")),
            (ScriptedBrew.version("10.0.0"), .sameVersion("3.0")),
            (ScriptedBrew.version("7.0.12"), .oldHomebrew),
            (ScriptedBrew.version("7.0.12-80-gabcdef0"), .oldHomebrew),
            (ScriptedBrew.version("6.9.99"), .oldHomebrew),
            (ScriptedBrew.version(">=4.3.0 (shallow or no git repository)"), .oldHomebrew),
            (ScriptedBrew.ok(""), .oldHomebrew),
            (ProcessResult(standardOutput: "", standardError: "Error", exitCode: 1), .oldHomebrew),
        ]
        for (version, expected) in cases {
            let checker = AdoptChecker(runner: brew(version: version, info: answer).runner)
            let single = await checker.verdict(for: candidate)
            let all = await checker.verdicts(for: [candidate])
            XCTAssertEqual(single, expected, version.standardOutput)
            XCTAssertEqual(all, ["vlc": expected], version.standardOutput)
        }
        XCTAssertFalse(AdoptVerdict.oldHomebrew.canAdopt)
        XCTAssertEqual(AdoptVerdict.oldHomebrew.line, "Update Homebrew first.")
    }

    func testVerdictComparesHomebrewsVersionWithTheAppOnDisk() async throws {
        let path = try makeBundle(version: "3.0").path
        let candidate = MigrationCandidate(caskToken: "vlc", appName: "VLC", bundleID: "org.videolan.vlc", currentPath: path)
        let cases: [(String, AdoptVerdict)] = [
            (info("3.0,abc", target: path), .sameVersion("3.0")),
            (info("4.0,abc", target: path), .mayReplace(installed: "3.0", homebrew: "4.0")),
            (info("4.0", target: path, autoUpdates: false), .mayRefuse(installed: "3.0", homebrew: "4.0")),
            (info("3.0", target: "/Applications/VLC.app"), .skipped),
            (info("3.0", target: path, installed: "3.0"), .skipped),
            ("not json", .skipped),
        ]
        for (output, expected) in cases {
            let verdict = await AdoptChecker(runner: brew(info: output).runner).verdict(for: candidate)
            XCTAssertEqual(verdict, expected, output)
        }

        let other = MigrationCandidate(caskToken: "vlc", appName: "VLC", bundleID: "com.example.other", currentPath: path)
        let answer = info("3.0", target: path)
        let changed = await AdoptChecker(runner: brew(info: answer).runner).verdict(for: other)
        XCTAssertEqual(changed, .skipped, "another app took its place")
    }

    /// Homebrew compares nothing for a self-updating cask, so the next upgrade could put another product in the app's place.
    func testASelfUpdatingCaskWithoutProofSaysSo() async throws {
        let path = try makeBundle(version: "3.0").path
        let candidate = MigrationCandidate(caskToken: "vlc", appName: "VLC", bundleID: "org.videolan.vlc", currentPath: path)
        let zap = #", {"zap": [{"trash": ["~/Library/Preferences/org.videolan.vlc.plist"]}]}"#
        let cases: [(String, AdoptVerdict)] = [
            (info("4.0", target: path, extra: ""), .nameOnly(homebrew: "4.0")),
            (info("3.0", target: path, extra: ""), .nameOnly(homebrew: "3.0")),
            (info("4.0", target: path, extra: zap), .mayReplace(installed: "3.0", homebrew: "4.0")),
            (info("4.0", target: path, autoUpdates: false, extra: ""), .mayRefuse(installed: "3.0", homebrew: "4.0")),
        ]
        for (output, expected) in cases {
            let verdict = await AdoptChecker(runner: brew(info: output).runner).verdict(for: candidate)
            XCTAssertEqual(verdict, expected, output)
        }
        XCTAssertTrue(AdoptVerdict.nameOnly(homebrew: "4").canAdopt)
        XCTAssertEqual(AdoptVerdict.nameOnly(homebrew: "4").line, "Matched by name only. Homebrew may replace it with 4.")
    }

    /// `brew info` fails as a whole when one cask is unknown to the local catalogue.
    func testOneUnknownCaskDoesNotSkipTheOthers() async throws {
        let path = try makeBundle(version: "3.0").path
        let answer = info("3.0", target: path)
        let brew = ScriptedBrew { arguments in
            if arguments == ["--version"] { return ScriptedBrew.version() }
            return arguments.contains("newcomer")
                ? ProcessResult(standardOutput: "", standardError: "Error: Cask 'newcomer' is unavailable: No Cask with this name exists.", exitCode: 1)
                : ScriptedBrew.ok(answer)
        }

        let verdicts = await AdoptChecker(runner: brew.runner).verdicts(for: [
            MigrationCandidate(caskToken: "vlc", appName: "VLC", bundleID: "org.videolan.vlc", currentPath: path),
            MigrationCandidate(caskToken: "newcomer", appName: "New", bundleID: nil, currentPath: "/Applications/New.app"),
        ])

        XCTAssertEqual(verdicts, ["vlc": .sameVersion("3.0"), "newcomer": .skipped])
        XCTAssertEqual(brew.commands.first { $0.first == "info" }, ["info", "--json=v2", "--cask", "vlc", "newcomer"])
    }

    func testVerdictLines() {
        XCTAssertEqual(AdoptVerdict.sameVersion("3.0").line, "Same version (3.0). Your app stays.")
        XCTAssertEqual(AdoptVerdict.mayReplace(installed: "3", homebrew: "4").line, "You have 3. Homebrew may replace it with 4.")
        XCTAssertEqual(AdoptVerdict.mayRefuse(installed: "3", homebrew: "4").line, "You have 3, Homebrew has 4. It may refuse.")
        XCTAssertFalse(AdoptVerdict.skipped.canAdopt)
    }
}
