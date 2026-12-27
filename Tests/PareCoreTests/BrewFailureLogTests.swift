import XCTest
@testable import PareCore

/// Why a package failed, from the lines Homebrew 7 prints.
final class BrewFailureLogTests: XCTestCase {
    private let harbor = BrewTarget(token: "harbor-vpn", isFormula: false)
    private let quill = BrewTarget(token: "quill", isFormula: false)
    private let tidepool = BrewTarget(token: "tidepool", isFormula: false)

    private let complaint = "sudo: a terminal is required to read the password; either use ssh's -t option or configure an askpass helper"

    private func sudoError(_ name: String) -> String {
        "Error: \(name): Failure while executing; `/usr/bin/sudo -u root -E -- /usr/sbin/installer -pkg \(name).pkg -target /` "
            + "exited with 1. Here's the output:"
    }

    private func reasons(_ lines: [String], _ targets: [BrewTarget]) -> [BrewTarget: BrewFailureReason] {
        BrewFailureLog.reasons(in: lines, for: BrewStep(arguments: ["upgrade", "--cask"], targets: targets))
    }

    func testEachPackageGetsItsOwnReason() {
        let lines = [
            "==> Upgrading 3 outdated packages:", "==> Upgrading harbor-vpn", complaint, sudoError("harbor-vpn"), complaint,
            "Error: quill: Download failed for quill.", "==> Upgrading tidepool",
        ]
        XCTAssertEqual(reasons(lines, [harbor, quill, tidepool]), [harbor: .needsPassword, quill: .downloadFailed])
    }

    func testAComplaintThatNamesNoPackageIsNobodysReason() {
        XCTAssertEqual(reasons([complaint, "Error: Something else"], [harbor, quill]), [:])
        let later = ["Error: quill: Download failed for quill.", complaint, sudoError("harbor-vpn"), complaint]
        XCTAssertEqual(reasons(later, [harbor, quill]), [harbor: .needsPassword, quill: .downloadFailed], "The two streams can mix")
        let another = [complaint, "Error: quill: It seems there is already an App at '/Applications/Quill.app'."]
        XCTAssertEqual(reasons(another, [harbor, quill]), [:])
        XCTAssertEqual(reasons(another, [quill]), [:], "Homebrew went on after the complaint and failed for something else")
        XCTAssertEqual(reasons([sudoError("harbor-vpn"), "installer: The install failed."], [harbor, quill]), [:])
        XCTAssertEqual(reasons([sudoError("harbor-vpn"), "==> Upgrading quill", complaint], [harbor, quill]), [:])
    }

    func testACommandForOnePackageNamesIt() {
        XCTAssertEqual(reasons([complaint], [harbor]), [harbor: .needsPassword])
        XCTAssertEqual(reasons(["==> Upgrading harbor-vpn"], [harbor]), [:])
        XCTAssertEqual(reasons([], []), [:])
    }

    func testNamesAreMatchedWhole() {
        XCTAssertEqual(reasons(["Error: northwind/tap/quill: Download failed for quill."], [quill, harbor]), [quill: .downloadFailed])
        XCTAssertEqual(reasons(["Error: quill-pro: Download failed for quill-pro."], [quill, harbor]), [:])
        XCTAssertEqual(reasons(["quill: Download failed for quill."], [quill, harbor]), [quill: .downloadFailed], "Older Homebrew")
        XCTAssertEqual(reasons(["quill: 1.0 -> 2.0"], [quill, harbor]), [:])
    }

    func testTheLastErrorOfAPackageCounts() {
        let lines = ["Error: quill: Download failed on Cask 'quill' with message: timed out", "Error: quill: App source is not there."]
        XCTAssertEqual(reasons(lines, [quill, harbor]), [:])
        XCTAssertEqual(reasons(lines.reversed(), [quill, harbor]), [quill: .downloadFailed])
    }

    func testAChecksumOrAFullDiskIsNotTheConnection() {
        let failed = ["Error: quill: Download failed for quill.", "Error: harbor-vpn: Download failed for harbor-vpn."]
        let checksum = "Error: Cask quill (2.0) reports different checksum: 0a1b2c"
        XCTAssertEqual(reasons([checksum] + failed, [quill, harbor]), [harbor: .downloadFailed])
        let disk = "Error: Could not write download to /tmp/pare-fixture/quill.dmg"
        XCTAssertEqual(reasons([disk] + failed, [quill, harbor]), [:], "The line does not say which one")
    }
}
