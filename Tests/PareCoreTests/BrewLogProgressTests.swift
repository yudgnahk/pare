import XCTest
@testable import PareCore

final class BrewLogProgressTests: XCTestCase {
    private let larkspur = BrewTarget(token: "larkspur", isFormula: true)
    private let tidepool = BrewTarget(token: "tidepool", isFormula: false)

    private func active(_ line: String) -> BrewTarget? {
        BrewLogProgress.activeTarget(in: line, among: [larkspur, tidepool])
    }

    func testAnUpgradingLineNamesItsTarget() {
        XCTAssertEqual(active("==> Upgrading larkspur"), larkspur)
        XCTAssertEqual(active("==> Upgrading tidepool"), tidepool)
        XCTAssertEqual(active("  ==> Upgrading tidepool  "), tidepool)
        XCTAssertEqual(active("==> Upgrading homebrew/cask/tidepool"), tidepool, "The tap in front is not part of the name")
    }

    func testOtherLinesNameNothing() {
        let lines = [
            "==> Upgrading 2 outdated packages:", "==> Upgrading", "==> Upgrading larkspur and tidepool",
            "larkspur 1.4.2 -> 1.5.0", "==> Fetching larkspur", "==> Pouring larkspur--1.5.0.arm64_sequoia.bottle.tar.gz",
            "==> Downloading https://example.com/tidepool.dmg", "Upgrading larkspur", "==> Upgrading wrenfold",
            "==> Upgrading lark", "==> Uninstalling Cask tidepool", "",
        ]
        for line in lines {
            XCTAssertNil(active(line), line)
        }
    }

    func testTheFirstTargetOfThatNameWins() {
        let formula = BrewTarget(token: "quill", isFormula: true)
        let cask = BrewTarget(token: "quill", isFormula: false)
        XCTAssertEqual(BrewLogProgress.activeTarget(in: "==> Upgrading quill", among: [cask, formula]), cask)
        XCTAssertNil(BrewLogProgress.activeTarget(in: "==> Upgrading quill", among: []))
    }
}
