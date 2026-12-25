import XCTest
@testable import PareCore

/// Android emulator devices are reported with a Device Manager / `avdmanager` action, never cleaned.
final class AndroidEmulatorImagesRuleTests: XCTestCase {

    private static let diskBytes = 64 * 1024

    private var tmp: URL!
    private var home: URL { tmp.appending(path: "home") }

    override func setUpWithError() throws {
        // Canonical `/private/var/…` spelling, as directory listings report it.
        tmp = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_avds_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeFile(_ relative: String, under base: URL? = nil) throws {
        let url = (base ?? home).appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xA5, count: Self.diskBytes).write(to: url)
    }

    /// A `<name>.avd` folder with `config.ini`, one disk and (when registered) the sibling `<name>.ini` under `root`.
    private func makeAVD(_ name: String, under root: URL? = nil, registered: Bool = true) throws {
        let base = root ?? home.appending(path: ".android/avd")
        if registered { try writeIni(name, under: base, lines: ["path=\(base.appending(path: "\(name).avd").path)"]) }
        try makeFile("\(name).avd/config.ini", under: base)
        try makeFile("\(name).avd/userdata-qemu.img.qcow2", under: base)
    }

    private func writeIni(_ name: String, under base: URL, lines: [String]) throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let body = (["avd.ini.encoding=UTF-8"] + lines + ["target=android-34"]).joined(separator: "\n") + "\n"
        try Data(body.utf8).write(to: base.appending(path: "\(name).ini"))
    }

    private func scan(
        environment: [String: String] = [:],
        minimumReportedBytes: Int64 = 1
    ) async throws -> [ScanFinding] {
        let rule = AndroidEmulatorImagesRule(environment: environment, minimumReportedBytes: minimumReportedBytes)
        let findings = await rule.customScan(environment: ScanEnvironment(homeDirectory: home))
        return try XCTUnwrap(findings, "a custom-scan rule must answer non-nil")
    }

    private func action(_ finding: ScanFinding) -> String? {
        finding.annotations.lazy.compactMap { annotation -> String? in
            if case .explainOnly(let action) = annotation { return action }
            return nil
        }.first
    }

    // MARK: - Detection

    func testEmptyHomeReportsNothing() async throws {
        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testAVDIsOneExplainOnlyFinding() async throws {
        try makeAVD("Pixel_8")

        let findings = try await scan()

        XCTAssertEqual(findings.count, 1)
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertEqual(finding.path, home.appending(path: ".android/avd/Pixel_8.avd").path)
        XCTAssertGreaterThan(finding.sizeBytes, 0)
        XCTAssertNotNil(finding.lastUsed)
        XCTAssertTrue(action(finding)?.contains("`avdmanager delete avd -n Pixel_8`") == true)
        XCTAssertTrue(finding.reason.hasPrefix("Android emulator \"Pixel_8\" — "))
        let brief = assertBrief(finding, kind: .androidEmulatorImages)
        XCTAssertEqual(brief?.title, "Android emulator \"Pixel_8\"")
        XCTAssertEqual(brief?.fact, ScanReportPresenter.formatBytes(finding.sizeBytes))
        XCTAssertNil(brief?.tag)
        XCTAssertEqual(finding.noteButton, .copyCommand("avdmanager delete avd -n Pixel_8"))
    }

    func testRegisteredNamesUnsafeInAShellGetNoCommand() async throws {
        let names = ["my avd", "it's", "a;b", "$(id)", "-n"]
        for name in names { try makeAVD(name) }

        let findings = try await scan()

        XCTAssertEqual(findings.count, names.count, "\(findings.map(\.path))")
        for finding in findings {
            assertBrief(finding, kind: .androidEmulatorImages, namedTitle: true)
            XCTAssertNil(finding.noteButton, finding.path)
            XCTAssertTrue(action(finding)?.contains("avdmanager delete avd -n") == true, "the CLI text is unchanged")
        }
    }

    func testUnregisteredAVDGetsFinderAction() async throws {
        try makeAVD("Orphan", registered: false)

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertEqual(findings.count, 1)
        XCTAssertTrue(finding.reason.hasPrefix("Android emulator \"Orphan\" — "))
        XCTAssertEqual(
            action(finding),
            "Not registered with Android Studio; quit the emulator, then delete the folder in Finder if you no longer need it"
        )
        XCTAssertEqual(assertBrief(finding, kind: .androidEmulatorImages)?.tag, "Not registered")
        XCTAssertEqual(finding.noteButton, .revealInFinder(path: finding.path))
    }

    func testIniNamingADifferentFolderRegistersItUnderItsName() async throws {
        let base = home.appending(path: ".android/avd")
        try makeAVD("bar", registered: false)
        try writeIni("foo", under: base, lines: ["path=\(base.appending(path: "bar.avd").path)"])

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.path, base.appending(path: "bar.avd").path)
        XCTAssertTrue(finding.reason.hasPrefix("Android emulator \"foo\" — "))
        XCTAssertTrue(action(finding)?.contains("`avdmanager delete avd -n foo`") == true)
        XCTAssertFalse(action(finding)?.contains("Finder") == true)
    }

    func testRelativeIniPathRegistersTheFolder() async throws {
        let base = home.appending(path: ".android/avd")
        try makeAVD("bar", registered: false)
        try writeIni("foo", under: base, lines: ["path=/nowhere/bar.avd", "path.rel=avd/bar.avd"])

        let findings = try await scan()
        XCTAssertTrue(findings.first.flatMap(action)?.contains("`avdmanager delete avd -n foo`") == true)
    }

    func testSameNamedIniPointingElsewhereDoesNotRegister() async throws {
        let base = home.appending(path: ".android/avd")
        try makeAVD("Pixel_8", registered: false)
        try writeIni("Pixel_8", under: base, lines: ["path=/Volumes/Other/Pixel_8.avd"])

        let findings = try await scan()
        XCTAssertTrue(findings.first.flatMap(action)?.hasPrefix("Not registered") == true)
    }

    func testAVDWithoutConfigIsIgnored() async throws {
        try makeFile(".android/avd/Pixel_8.avd/userdata-qemu.img")

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty)
    }

    func testNonAVDFolderAndSiblingIniAreIgnored() async throws {
        try makeFile(".android/avd/Pixel_8.ini")
        try makeFile(".android/avd/notes/config.ini")
        try makeFile(".android/avd/.avd/config.ini")

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testMinimumSizeDropsSmallAVDs() async throws {
        try makeAVD("Pixel_8")

        let findings = try await scan(minimumReportedBytes: 1024 * 1024)
        XCTAssertTrue(findings.isEmpty)
    }

    func testSymlinkedAVDFolderIsSkipped() async throws {
        let elsewhere = tmp.appending(path: "elsewhere")
        try makeAVD("Pixel_8", under: elsewhere)
        try FileManager.default.createDirectory(at: home.appending(path: ".android/avd"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".android/avd/Pixel_8.avd"),
            withDestinationURL: elsewhere.appending(path: "Pixel_8.avd")
        )

        let findings = try await scan()
        XCTAssertTrue(findings.isEmpty, findings.map(\.path).description)
    }

    func testSymlinkedDiskDoesNotDateTheAVD() async throws {
        let configDate = Date(timeIntervalSince1970: 1_000_000)
        try makeFile(".android/avd/Pixel_8.avd/config.ini")
        let config = home.appending(path: ".android/avd/Pixel_8.avd/config.ini")
        try FileManager.default.setAttributes([.modificationDate: configDate], ofItemAtPath: config.path)
        try makeFile("real.img", under: tmp)
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".android/avd/Pixel_8.avd/userdata.img"),
            withDestinationURL: tmp.appending(path: "real.img")
        )

        let findings = try await scan()
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(finding.lastUsed, configDate)
    }

    // MARK: - Roots

    func testEachEnvironmentRoot() async throws {
        let cases: [(key: String, avdRoot: String)] = [
            ("ANDROID_AVD_HOME", ""),
            ("ANDROID_EMULATOR_HOME", "avd"),
            ("ANDROID_USER_HOME", "avd"),
            ("ANDROID_SDK_HOME", ".android/avd"),
        ]
        for testCase in cases {
            let declared = tmp.appending(path: "env-\(testCase.key)")
            let avdRoot = testCase.avdRoot.isEmpty ? declared : declared.appending(path: testCase.avdRoot)
            try makeAVD("Dev", under: avdRoot)

            let findings = try await scan(environment: [testCase.key: declared.path])

            XCTAssertEqual(findings.map(\.path), [avdRoot.appending(path: "Dev.avd").path], testCase.key)
        }
    }

    func testEnvironmentEqualToDefaultIsReportedOnce() async throws {
        try makeAVD("Pixel_8")

        let findings = try await scan(environment: ["ANDROID_AVD_HOME": home.appending(path: ".android/avd").path + "/"])
        XCTAssertEqual(findings.count, 1)
    }

    func testRelativeAndHomeEnvironmentValuesAreIgnored() {
        let roots = AndroidAVDRoots.resolve(
            environment: ["ANDROID_AVD_HOME": "avds", "ANDROID_EMULATOR_HOME": "~/.android", "ANDROID_USER_HOME": home.path],
            home: home
        )
        XCTAssertEqual(roots.map(\.path), [home.appending(path: ".android/avd").path])
    }

    // MARK: - Safety and registration

    func testAVDHomeIsNeverClean() {
        let cases: [(path: String, neverClean: Bool)] = [
            ("/Users/u/.android/avd/x.avd/userdata.img", true),
            ("/Users/u/.android/cache/x", false),
            ("/Users/u/Library/Android/sdk/system-images/x", false),
        ]
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.isNeverCleanPath(URL(fileURLWithPath: testCase.path), customRoots: [], aiDataRoots: []),
                testCase.neverClean,
                testCase.path
            )
        }
    }

    func testRegisteredInDeveloperProfileOnly() {
        let id = AndroidEmulatorImagesRule().id
        XCTAssertEqual(id, "android-emulator-images")
        XCTAssertTrue(RuleCatalog.developer.contains { $0.id == id })
        XCTAssertTrue(RuleCatalog.all.contains { $0.id == id })
        XCTAssertFalse(RuleCatalog.baseline.contains { $0.id == id })
    }

    func testFindingsAreExcludedFromReclaimableTotals() async throws {
        try makeAVD("Pixel_8")
        let runner = ScanRunner(environment: ScanEnvironment(homeDirectory: home))

        let report = await runner.run(rules: [AndroidEmulatorImagesRule(environment: [:], minimumReportedBytes: 1)])

        XCTAssertEqual(report.findings.count, 1)
        XCTAssertEqual(report.totalReclaimableBytes, 0)
    }
}
