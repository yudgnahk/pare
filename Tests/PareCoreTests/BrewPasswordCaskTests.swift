import XCTest
@testable import PareCore

/// Which outdated casks are known to need the password before anything runs.
final class BrewPasswordCaskTests: XCTestCase {
    /// `version` in `brew info` is the version Homebrew would install now, and `artifacts` belong to it.
    private func read(infoVersion: String = "2.0", artifacts: String) async throws -> BrewState {
        let info = """
        {"formulae": [], "casks": [{"token": "pare-fixture-vpn", "version": "\(infoVersion)", "installed": "1.0",
          "auto_updates": null, "artifacts": \(artifacts)}]}
        """
        let outdated = """
        {"formulae": [], "casks": [{"name": "pare-fixture-vpn", "installed_versions": ["1.0"], "current_version": "2.0",
          "pinned": false, "pinned_version": null}]}
        """
        return try await BrewState.read(runner: ScriptedBrew { ScriptedBrew.ok($0.first == "info" ? info : outdated) }.runner)
    }

    func testAPackageInstallerAlwaysNeedsThePassword() async throws {
        let plain = try await read(artifacts: #"[{"uninstall": [{"pkgutil": "com.example.vpn"}]}, {"pkg": ["Vpn.pkg"]}]"#)
        XCTAssertEqual(plain.outdated.map(\.needsPassword), [true])
        let choices = try await read(artifacts: #"[{"pkg": ["Vpn.pkg", {"choices": [{"choiceIdentifier": "a"}]}]}]"#)
        XCTAssertEqual(choices.outdated.map(\.needsPassword), [true])
    }

    func testWhatIsNotCertainIsNotHeldBack() async throws {
        let others = [
            "[]", #"[{"app": ["Vpn.app"], "target": "/Applications/Pare-Fixture-Vpn.app"}]"#,
            #"[{"installer": [{"script": {"executable": "install.sh", "sudo": true}}]}]"#,
            #"[{"uninstall": [{"pkgutil": "com.example.vpn", "launchctl": "com.example.vpn"}]}]"#,
        ]
        for artifacts in others {
            let state = try await read(artifacts: artifacts)
            XCTAssertEqual(state.outdated.map(\.needsPassword), [false], artifacts)
        }
    }

    func testOnlyTheVersionThatWouldBeInstalledCounts() async throws {
        let state = try await read(infoVersion: "1.0", artifacts: #"[{"pkg": ["Vpn.pkg"]}]"#)
        XCTAssertEqual(state.casks.map(\.passwordVersion), ["1.0"])
        XCTAssertEqual(state.outdated.map(\.needsPassword), [false], "The new version may install another way")
    }

    func testAPlanNeverRunsACaskThatNeedsThePassword() {
        func package(_ name: String, needsPassword: Bool = false) -> BrewOutdatedPackage {
            BrewOutdatedPackage(
                name: name, installedVersions: ["1.0"], currentVersion: "2.0", pinned: false, isAutoUpdate: false, isFormula: false,
                needsPassword: needsPassword
            )
        }
        let plan = UpdatePlanner(homebrew: .absent).plan(packages: [package("vpn", needsPassword: true), package("quill"), package("draw")])
        let ids = Set(plan.items.map(\.id))

        XCTAssertEqual(plan.brewSteps(for: ids).map(\.command), [["upgrade", "--cask", "quill", "draw"]])
        XCTAssertEqual(plan.passwordStep(for: ids)?.command, ["upgrade", "--cask", "vpn"])
        XCTAssertTrue(plan.handoffItems.isEmpty)
        XCTAssertEqual(plan.homebrewItems.count, 3)

        let learned = plan.needingPassword([BrewTarget(token: "draw", isFormula: false)])
        XCTAssertEqual(learned.brewSteps(for: ids).map(\.command), [["upgrade", "--cask", "quill"]])
        XCTAssertEqual(learned.passwordStep(for: ids)?.command, ["upgrade", "--cask", "vpn", "draw"])
        XCTAssertEqual(learned.items.map(\.id), plan.items.map(\.id))
        XCTAssertNil(plan.passwordStep(for: []))
    }
}
