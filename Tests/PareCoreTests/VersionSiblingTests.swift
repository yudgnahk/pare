import XCTest
@testable import PareCore

/// Old app versions kept side by side: offered as `.safe`, newest two and running ones always kept.
final class VersionSiblingTests: XCTestCase {

    private var root: URL!
    private var home: URL { root.appending(path: "home") }

    override func setUpWithError() throws {
        // Canonical `/private/var/…` spelling, as directory listings and `ps` report it.
        root = ScanPolicy.canonicalPathURL(FileManager.default.temporaryDirectory)
            .appending(path: "pare_versions_\(UUID().uuidString)")
        // A real home holds `Library`; dot-directory roots count only directly inside such a folder.
        try FileManager.default.createDirectory(at: home.appending(path: "Library"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - SemanticVersion

    func testSemanticVersionOrdering() throws {
        let ascending: [(lower: String, higher: String)] = [
            ("1.0.0", "2.0.0"),
            ("9.9.9", "10.0.0"),
            ("1.9.0", "1.10.0"),
            ("1.2.3-alpha", "1.2.3"),
            ("1.0.0-alpha", "1.0.0-alpha.1"),
            ("1.0.0-alpha.1", "1.0.0-alpha.beta"),
            ("1.0.0-beta.2", "1.0.0-beta.11"),
            ("1.0.0-rc.1", "1.0.0"),
        ]
        for pair in ascending {
            let lower = try XCTUnwrap(SemanticVersion(pair.lower), pair.lower)
            let higher = try XCTUnwrap(SemanticVersion(pair.higher), pair.higher)
            XCTAssertLessThan(lower, higher, "\(pair.lower) < \(pair.higher)")
            XCTAssertFalse(higher < lower, "\(pair.higher) !< \(pair.lower)")
        }
        XCTAssertEqual(SemanticVersion("1.2.3"), SemanticVersion("1.2.3"))
        for invalid in ["1.2", "a.b.c", "1.2.x", "99999999999999999999.0.0"] {
            XCTAssertNil(SemanticVersion(invalid), invalid)
        }
    }

    func testVersionedNameSplitsAroundTheSemverToken() {
        let cases: [(name: String, prefix: String?, token: String?, suffix: String?)] = [
            ("0.12.3-aarch64-apple-darwin", "", "0.12.3-aarch64", "-apple-darwin"),
            ("v18.2.0", "v", "18.2.0", ""),
            ("Tool 2.0.0-beta.1", "Tool ", "2.0.0-beta.1", ""),
            ("plain", nil, nil, nil),
            ("1.2", nil, nil, nil),
        ]
        for testCase in cases {
            let split = VersionedName(testCase.name)
            XCTAssertEqual(split?.prefix, testCase.prefix, testCase.name)
            XCTAssertEqual(split?.token, testCase.token, testCase.name)
            XCTAssertEqual(split?.suffix, testCase.suffix, testCase.name)
        }
    }

    func testTwoDotPrefilterAgreesWithTheTokenPattern() {
        let names = [
            "", "plain", "1.2", "1.2.3", "a1.2.3b", "1..2", "..", "1.2.x", "v18.2.0", "x.y.z",
            "1.2.3-beta.1", "\u{663}.\u{664}.\u{665}", "\u{FF11}\u{FF0E}\u{FF12}\u{FF0E}\u{FF13}",
            "1\u{3002}2\u{3002}3", "1.\u{301}2.3", "1.2.\u{301}3", "1\u{2024}2\u{2024}3", "node-v20.11.1-darwin-arm64",
        ]
        for name in names {
            let range = name.range(of: VersionedName.tokenPattern, options: .regularExpression)
            let expected = range.flatMap { SemanticVersion(String(name[$0])) } != nil
            XCTAssertEqual(VersionedName(name) != nil, expected, name)
            if range != nil { XCTAssertTrue(VersionedName.hasTwoDots(name), name) }
        }
    }

    // MARK: - Rule

    func testKeepsNewestTwoAndOffersOlderVersions() async throws {
        let releases = home.appending(path: ".codex/packages/app-server-daemon/releases")
        for version in ["0.2.5", "0.9.0", "0.10.0", "0.10.1"] {
            try makeVersion(releases, "\(version)-aarch64-apple-darwin")
        }
        let executables = StubExecutables(["/usr/libexec/somed"])

        let findings = await rule(executables).customScan(environment: environment()) ?? []

        XCTAssertEqual(Set(findings.map(\.path)), [
            releases.appending(path: "0.2.5-aarch64-apple-darwin").path,
            releases.appending(path: "0.9.0-aarch64-apple-darwin").path,
        ])
        let older = try XCTUnwrap(findings.first { $0.path.hasSuffix("0.9.0-aarch64-apple-darwin") })
        XCTAssertEqual(older.reason, "Older app-server-daemon version 0.9.0; newest 0.10.1 and 0.10.0 are kept")
        XCTAssertEqual(older.riskLevel, .safe)
        XCTAssertEqual(older.category, .applications)
        XCTAssertGreaterThan(older.sizeBytes, 0)
        XCTAssertEqual(executables.calls, 1)
    }

    func testTwoVersionsAreNotEnough() async throws {
        let versions = home.appending(path: ".tool/versions")
        try makeVersion(versions, "1.0.0")
        try makeVersion(versions, "1.1.0")

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []

        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
    }

    func testVersionARunningProcessExecutesFromIsKept() async throws {
        let versions = home.appending(path: "Library/Application Support/Foo/versions")
        for version in ["1.0.0", "1.1.0", "2.0.0", "2.1.0"] {
            try makeVersion(versions, version)
        }
        // Spelled through the `/var` alias: matching must canonicalize.
        let aliasPath = String(versions.path.dropFirst("/private".count)) + "/1.1.0/bin/foo"
        let findings = await rule(StubExecutables([aliasPath])).customScan(environment: environment()) ?? []

        XCTAssertEqual(findings.map(\.path), [versions.appending(path: "1.0.0").path])
        XCTAssertEqual(findings.first?.reason, "Older Foo version 1.0.0; newest 2.1.0 and 2.0.0 are kept")
    }

    func testSnapshotFailureReportsNothing() async throws {
        let versions = home.appending(path: ".tool/versions")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try makeVersion(versions, version)
        }

        let findings = await rule(StubExecutables(nil)).customScan(environment: environment()) ?? []

        XCTAssertTrue(findings.isEmpty)
    }

    func testVersionManagerAndPackageTreesAreIgnored() async throws {
        for tree in [".nvm/versions/node", ".pyenv/versions", ".cargo/registry/src/index", ".vscode/extensions"] {
            for version in ["v18.0.0", "v19.0.0", "v20.0.0"] {
                try makeVersion(home.appending(path: tree), version)
            }
        }
        let executables = StubExecutables([])

        let findings = await rule(executables).customScan(environment: environment()) ?? []

        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
        XCTAssertEqual(executables.calls, 0, "no process snapshot when there is nothing to offer")
    }

    func testSymlinkedAndPackageVersionsAreNotMembers() async throws {
        let versions = home.appending(path: ".tool/versions")
        try makeVersion(versions, "1.0.0")
        try makeVersion(versions, "1.1.0")
        let elsewhere = try makeVersion(root.appending(path: "elsewhere"), "1.2.0")
        try FileManager.default.createSymbolicLink(at: versions.appending(path: "1.2.0"), withDestinationURL: elsewhere)
        let bundles = home.appending(path: ".tool/bundles")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try makeVersion(bundles, "Tool-\(version).app")
        }

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []

        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
    }

    func testWideDirectoryStillGroupsItsVersionedFolders() async throws {
        let releases = home.appending(path: ".tool/releases")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try makeVersion(releases, version)
        }
        for index in 0...VersionSiblingsRule.fanOutLimit {
            try Data().write(to: releases.appending(path: "session-\(index).json"))
        }

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []

        XCTAssertEqual(findings.map(\.path), [releases.appending(path: "1.0.0").path])
    }

    func testRuntimeManagerHomesAreIgnored() async throws {
        let trees = [
            "Library/Application Support/fnm/node-versions", ".local/share/fnm/node-versions", ".proto/tools/node",
            ".rye/py", ".juliaup/bin", ".swiftly/toolchains", ".elan/toolchains", ".tfenv/versions",
            "Library/Application Support/mise/installs/node",
        ]
        for tree in trees {
            for version in ["v18.0.0", "v19.0.0", "v20.0.0"] {
                try makeVersion(home.appending(path: tree), version)
            }
            XCTAssertFalse(ScanPolicy.isVersionSiblingMember(home.appending(path: tree + "/v18.0.0")), tree)
        }

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []

        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
    }

    func testAliasPinnedGroupIsNeverOffered() async throws {
        let cases: [(name: String, pinned: Bool, pin: (URL, URL) throws -> Void)] = [
            ("aliases/ symlink into a member", true, { manager, oldest in
                try FileManager.default.createDirectory(at: manager.appending(path: "aliases"), withIntermediateDirectories: true)
                try FileManager.default.createSymbolicLink(at: manager.appending(path: "aliases/default"),
                                                           withDestinationURL: oldest.appending(path: "bin"))
            }),
            ("current symlink above the members", true, { manager, oldest in
                try FileManager.default.createSymbolicLink(at: manager.appending(path: "current"), withDestinationURL: oldest)
            }),
            ("default file naming a partial version", true, { manager, _ in
                try "v1.0\n".write(to: manager.appending(path: "default"), atomically: true, encoding: .utf8)
            }),
            ("version file with alias syntax", true, { manager, _ in
                try "lts/*".write(to: manager.appending(path: "version"), atomically: true, encoding: .utf8)
            }),
            ("default file naming another version", false, { manager, _ in
                try "0.9.0".write(to: manager.appending(path: "default"), atomically: true, encoding: .utf8)
            }),
            ("no alias", false, { _, _ in }),
        ]
        for testCase in cases {
            let manager = root.appending(path: "home-\(UUID().uuidString)/.toolman")
            try FileManager.default.createDirectory(at: manager.deletingLastPathComponent().appending(path: "Library"),
                                                    withIntermediateDirectories: true)
            let versions = manager.appending(path: "node-versions")
            let oldest = try makeVersion(versions, "v1.0.0", machO: true)
            try makeVersion(versions, "v1.1.0", machO: true)
            try makeVersion(versions, "v1.2.0", machO: true)
            try testCase.pin(manager, oldest)
            let members = ["v1.0.0", "v1.1.0", "v1.2.0"].map { versions.appending(path: $0) }

            XCTAssertEqual(ScanPolicy.isPinnedVersionSiblingGroup(members), testCase.pinned, testCase.name)
            XCTAssertEqual(ScanPolicy.isReclaimableVersionSibling(oldest, runningExecutables: []), !testCase.pinned, testCase.name)
            let scan = ScanEnvironment(homeDirectory: manager.deletingLastPathComponent(),
                                       tempDirectory: root.appending(path: "tmp"),
                        systemApplicationDirectories: [], systemCommandDirectories: [])
            let findings = await rule(StubExecutables([])).customScan(environment: scan) ?? []
            XCTAssertEqual(findings.map(\.path), testCase.pinned ? [] : [oldest.path], testCase.name)
        }
    }

    func testVersionExecutedThroughASymlinkIsKept() throws {
        let versions = home.appending(path: ".tool/versions")
        let oldest = try makeVersion(versions, "1.0.0")
        try makeVersion(versions, "1.1.0")
        try makeVersion(versions, "1.2.0")
        // Like fnm_multishells: the process runs from a link outside the group's own folders.
        let shell = root.appending(path: "multishells/1234_abcd")
        try FileManager.default.createDirectory(at: shell.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: shell, withDestinationURL: oldest)
        let running = [shell.appending(path: "bin/tool").path]

        XCTAssertTrue(ScanPolicy.isExecutedFrom(oldest, runningExecutables: running))
        XCTAssertFalse(ScanPolicy.isReclaimableVersionSibling(oldest, runningExecutables: running))
        XCTAssertTrue(ScanPolicy.isReclaimableVersionSibling(oldest, runningExecutables: []), "control")
    }

    func testSearchDepthIsBounded() async throws {
        let deep = home.appending(path: ".tool/a/b/c/d/e/f/versions")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try makeVersion(deep, version)
        }

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []

        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
    }

    // MARK: - Cleanup re-verification

    func testReclaimableVersionSiblingPolicy() throws {
        let versions = home.appending(path: ".tool/versions")
        for version in ["1.0.0", "1.1.0", "1.2.0", "1.3.0"] {
            try makeVersion(versions, version)
        }
        let oldest = versions.appending(path: "1.0.0")
        let cases: [(name: String, url: URL, executables: [String]?, reclaimable: Bool)] = [
            ("oldest", oldest, [], true),
            ("second oldest", versions.appending(path: "1.1.0"), [], true),
            ("previous is kept", versions.appending(path: "1.2.0"), [], false),
            ("newest is kept", versions.appending(path: "1.3.0"), [], false),
            ("running", oldest, [oldest.appending(path: "bin/tool").path], false),
            ("no snapshot", oldest, nil, false),
        ]
        for testCase in cases {
            XCTAssertEqual(
                ScanPolicy.isReclaimableVersionSibling(testCase.url, runningExecutables: testCase.executables),
                testCase.reclaimable,
                testCase.name
            )
        }

        try FileManager.default.removeItem(at: versions.appending(path: "1.3.0"))
        XCTAssertFalse(ScanPolicy.isReclaimableVersionSibling(versions.appending(path: "1.1.0"), runningExecutables: []),
                       "fewer than two newer siblings remain")
    }

    func testRefusalNamesWhyAVersionIsKept() throws {
        let versions = home.appending(path: ".tool/versions")
        let oldest = try makeVersion(versions, "1.0.0")
        try makeVersion(versions, "1.1.0")
        try makeVersion(versions, "1.2.0")
        let cases: [(name: String, url: URL, executables: [String]?, refusal: VersionSiblingRefusal?)] = [
            ("reclaimable", oldest, [], nil),
            ("previous is kept", versions.appending(path: "1.1.0"), [], .fewerNewerVersions),
            ("no snapshot", oldest, nil, .processListUnavailable),
            ("running", oldest, [oldest.appending(path: "bin/tool").path], .runningFrom),
            ("not a member", home.appending(path: "Documents/MyApp-1.0.0"), [], .outsidePolicy),
        ]
        for testCase in cases {
            let refusal = ScanPolicy.versionSiblingRefusal(testCase.url, runningExecutables: testCase.executables, customRoots: [])
            XCTAssertEqual(refusal, testCase.refusal, testCase.name)
        }
        XCTAssertEqual(VersionSiblingRefusal.fewerNewerVersions.reason, "fewer than 2 newer versions")
    }

    // MARK: - Staged (dot-prefixed) copies

    func testStagedNameJoinsItsVersionFamily() {
        let live = VersionedName("2026.09.18-9a7762b")
        let staged = VersionedName(".2026.10.05-bbbb")
        XCTAssertEqual(staged?.isStaged, true)
        XCTAssertEqual(live?.isStaged, false)
        XCTAssertEqual(staged?.groupKey, live?.groupKey)
        XCTAssertEqual(staged?.token, "2026.10.05-bbbb")
    }

    func testStagedCopiesAreOfferedButNeverKept() async throws {
        let cases: [(name: String, folders: [(String, Bool)], running: [String], offered: Set<String>)] = [
            ("live and newest kept, staged offered",
             [("2026.09.18-9a7762b", true), ("2026.10.01-aaaa", true), (".2026.10.05-bbbb", true), (".2026.08.01-cccc", true)],
             [], [".2026.10.05-bbbb", ".2026.08.01-cccc"]),
            ("single live version, staged offered",
             [("2026.09.18-9a7762b", true), (".2026.10.05-bbbb", true), (".2026.08.01-cccc", true)],
             [], [".2026.10.05-bbbb", ".2026.08.01-cccc"]),
            ("dot-only set offers nothing",
             [(".1.0.0", true), (".1.1.0", true), (".1.2.0", true)], [], []),
            ("staged copy with no program is not offered",
             [("2026.09.18-9a7762b", true), (".2026.10.05-bbbb", false), (".2026.08.01-cccc", true)],
             [], [".2026.08.01-cccc"]),
            ("running staged copy is kept",
             [("2026.09.18-9a7762b", true), (".2026.10.05-bbbb", true), (".2026.08.01-cccc", true)],
             [".2026.08.01-cccc/bin/tool"], [".2026.10.05-bbbb"]),
            ("staged copies do not count as newer kept versions",
             [("1.0.0", true), ("1.1.0", true), (".1.2.0", true), (".1.3.0", true)],
             [], [".1.2.0", ".1.3.0"]),
        ]
        for testCase in cases {
            try? FileManager.default.removeItem(at: home.appending(path: ".local"))
            let versions = home.appending(path: ".local/share/cursor-agent/versions")
            for (name, machO) in testCase.folders {
                try makeVersion(versions, name, machO: machO)
            }
            let running = testCase.running.map { versions.appending(path: $0).path }

            let findings = await rule(StubExecutables(running)).customScan(environment: environment()) ?? []

            XCTAssertEqual(Set(findings.map(\.path)), Set(testCase.offered.map { versions.appending(path: $0).path }), testCase.name)
            XCTAssertTrue(findings.allSatisfy { $0.riskLevel == .safe }, testCase.name)
        }
    }

    func testCurrentSymlinkTargetIsKeptBesideTheNewestTwo() async throws {
        let cases: [(name: String, link: String?, linkTarget: String?, offered: Set<String>)] = [
            ("current target kept even if old", "current", "3000.10.0", ["3000.11.0"]),
            ("latest target kept", "latest", "3000.11.0", ["3000.10.0"]),
            ("no link keeps the newest two", nil, nil, ["3000.10.0", "3000.11.0"]),
            ("broken current offers nothing", "current", "3000.99.0", []),
            ("current outside the group offers nothing", "current", "_download", []),
        ]
        for testCase in cases {
            try? FileManager.default.removeItem(at: home.appending(path: ".local"))
            let versions = home.appending(path: ".local/share/devin/cli/_versions")
            for version in ["3000.10.0", "3000.11.0", "3000.15.0", "3000.16.16"] {
                try makeVersion(versions, version)
            }
            try makeVersion(versions, "_download")
            if let link = testCase.link, let target = testCase.linkTarget {
                try FileManager.default.createSymbolicLink(atPath: versions.appending(path: link).path, withDestinationPath: target)
            }

            let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []

            let expected = Set(testCase.offered.map { versions.appending(path: $0).path })
            XCTAssertEqual(Set(findings.map(\.path)), expected, testCase.name)
            for version in ["3000.10.0", "3000.11.0", "3000.15.0", "3000.16.16"] {
                let url = versions.appending(path: version)
                XCTAssertEqual(ScanPolicy.isReclaimableVersionSibling(url, runningExecutables: [], customRoots: []),
                               expected.contains(url.path), "\(testCase.name): \(version)")
            }
        }
    }

    func testStagedCopyRefusalAtCleanupTime() throws {
        let versions = home.appending(path: ".local/share/cursor-agent/versions")
        let live = try makeVersion(versions, "2026.09.18-9a7762b")
        let staged = try makeVersion(versions, ".2026.10.05-bbbb")
        try makeVersion(versions, ".2026.08.01-cccc")
        let dotOnly = home.appending(path: ".other/versions")
        let dotOnlyOldest = try makeVersion(dotOnly, ".1.0.0")
        try makeVersion(dotOnly, ".1.1.0")
        try makeVersion(dotOnly, ".1.2.0")
        let mixed = home.appending(path: ".mixed/versions")
        let mixedOldest = try makeVersion(mixed, "1.0.0")
        try makeVersion(mixed, "1.1.0")
        try makeVersion(mixed, ".1.2.0")
        let cases: [(name: String, url: URL, executables: [String]?, refusal: VersionSiblingRefusal?)] = [
            ("staged beside a live version", staged, [], nil),
            ("live version is kept", live, [], .fewerNewerVersions),
            ("running staged copy", staged, [staged.appending(path: "bin/tool").path], .runningFrom),
            ("no snapshot", staged, nil, .processListUnavailable),
            ("dot-only set", dotOnlyOldest, [], .fewerNewerVersions),
            ("staged copy is not a newer kept version", mixedOldest, [], .fewerNewerVersions),
        ]
        for testCase in cases {
            let refusal = ScanPolicy.versionSiblingRefusal(testCase.url, runningExecutables: testCase.executables, customRoots: [])
            XCTAssertEqual(refusal, testCase.refusal, testCase.name)
        }
    }

    func testShrunkGroupIsRecognisedOnlyBelowTheMinimum() throws {
        let versions = home.appending(path: ".tool/versions")
        let oldest = try makeVersion(versions, "1.0.0")
        try makeVersion(versions, "1.1.0")
        let newest = try makeVersion(versions, "1.2.0")
        XCTAssertFalse(ScanPolicy.isShrunkVersionSiblingGroup(newest), "a full group goes through the gate itself")

        try FileManager.default.removeItem(at: oldest)
        XCTAssertTrue(ScanPolicy.isShrunkVersionSiblingGroup(newest))
        XCTAssertFalse(ScanPolicy.isShrunkVersionSiblingGroup(oldest), "a folder that is gone is not a sibling")

        let nvm = try makeVersion(home.appending(path: ".nvm/versions/node"), "v18.0.0")
        XCTAssertFalse(ScanPolicy.isShrunkVersionSiblingGroup(nvm), "excluded trees are never version siblings")
    }

    func testNeverCleanVersionSiblingsAreNeverReclaimable() throws {
        let tool = home.appending(path: ".gotool")
        let oldest = try makeVersion(tool.appending(path: "versions"), "1.0.0")
        try makeVersion(tool.appending(path: "versions"), "1.1.0")
        try makeVersion(tool.appending(path: "versions"), "1.2.0")

        XCTAssertTrue(ScanPolicy.isReclaimableVersionSibling(oldest, runningExecutables: [], customRoots: []), "control")
        XCTAssertEqual(ScanPolicy.versionSiblingRefusal(oldest, runningExecutables: [], customRoots: [tool]), .outsidePolicy)
        XCTAssertFalse(ScanPolicy.isReclaimableVersionSibling(oldest, runningExecutables: [], customRoots: [tool]))
    }

    func testExcludedTreeIsNeverReclaimable() throws {
        let versions = home.appending(path: ".nvm/versions/node")
        for version in ["v18.0.0", "v19.0.0", "v20.0.0"] {
            try makeVersion(versions, version)
        }

        XCTAssertFalse(ScanPolicy.isVersionSiblingMember(versions.appending(path: "v18.0.0")))
        XCTAssertFalse(ScanPolicy.isReclaimableVersionSibling(versions.appending(path: "v18.0.0"), runningExecutables: []))
    }

    func testCleanupEngineOnlyPassesVersionSiblingsThroughTheirOwnGate() async throws {
        let versions = home.appending(path: ".tool/versions")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try makeVersion(versions, version)
        }
        let oldest = versions.appending(path: "1.0.0")
        let newest = versions.appending(path: "1.2.0")

        let ok = try await engine(StubExecutables([])).clean(findings: [finding(oldest), finding(newest)], profileName: "test")
        XCTAssertEqual(ok.succeeded.map(\.originalPath), [oldest.path], "\(ok.skipped.map(\.reason))")
        XCTAssertEqual(ok.skipped.map(\.path), [newest.path])
        guard case .some(.versionKept(_, let reason)) = ok.skipped.first?.error else {
            return XCTFail("expected .versionKept, got \(ok.skipped.map(\.reason))")
        }
        XCTAssertEqual(reason, "fewer than 2 newer versions")

        let middle = versions.appending(path: "1.1.0")
        try makeVersion(versions, "1.3.0")
        try makeVersion(versions, "1.4.0")
        let failed = try await engine(StubExecutables(nil)).clean(findings: [finding(middle)], profileName: "test")
        XCTAssertTrue(failed.succeeded.isEmpty, "no process snapshot means no cleanup")
        XCTAssertTrue(FileManager.default.fileExists(atPath: middle.path))
    }

    // MARK: - Install evidence

    func testVersionedUserDataIsNeverOffered() async throws {
        // Prism Launcher names instances after the Minecraft version; each holds the user's worlds.
        let instances = home.appending(path: "Library/Application Support/PrismLauncher/instances")
        for version in ["1.20.1", "1.19.2", "1.18.2"] {
            let instance = try makeVersion(instances, version, machO: true)
            try FileManager.default.createDirectory(at: instance.appending(path: ".minecraft/saves/World"),
                                                    withIntermediateDirectories: true)
            try Data("level".utf8).write(to: instance.appending(path: ".minecraft/saves/World/level.dat"))
        }
        let oldest = instances.appending(path: "1.18.2")

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []
        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
        XCTAssertEqual(ScanPolicy.versionSiblingRefusal(oldest, runningExecutables: [], customRoots: []), .notAnAppInstall)

        let result = try await engine(StubExecutables([])).clean(findings: [finding(oldest)], profileName: "test")
        XCTAssertTrue(result.succeeded.isEmpty)
        guard case .some(.versionKept(_, let reason)) = result.skipped.first?.error else {
            return XCTFail("expected .versionKept, got \(result.skipped.map(\.reason))")
        }
        XCTAssertEqual(reason, "not an app install")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.appending(path: ".minecraft/saves/World/level.dat").path))
    }

    func testInstallEvidence() throws {
        let cases: [(name: String, parent: String, layout: (URL) throws -> Void, install: Bool)] = [
            ("releases parent alone", ".tool/releases", { _ in }, false),
            ("versions parent alone", ".tool/versions", { _ in }, false),
            ("builds parent alone", ".tool/builds", { _ in }, false),
            ("toolchains parent alone", ".tool/toolchains", { _ in }, false),
            ("parent alone, any case", ".tool/Releases", { _ in }, false),
            ("Mach-O under a versions parent", ".tool/versions", { try self.writeMachO($0.appending(path: "bin/tool")) }, true),
            ("Mach-O executable", ".tool/daemon", { try self.writeMachO($0.appending(path: "bin/tool")) }, true),
            ("universal executable", ".tool/daemon", { try self.writeMachO($0.appending(path: "tool"), fat: true) }, true),
            ("real app bundle", ".tool/daemon", {
                try self.writeMachO($0.appending(path: "Tool.app/Contents/MacOS/Tool"))
            }, true),
            ("bare .app folder", ".tool/daemon", {
                try FileManager.default.createDirectory(at: $0.appending(path: "assets/Demo.app"), withIntermediateDirectories: true)
            }, false),
            ("bundle without Contents/MacOS", ".tool/daemon", {
                try FileManager.default.createDirectory(at: $0.appending(path: "Tool.app/Contents"), withIntermediateDirectories: true)
            }, false),
            ("bundle whose MacOS holds no executable", ".tool/daemon", {
                let file = $0.appending(path: "Tool.app/Contents/MacOS/Tool")
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(count: 64).write(to: file)
            }, false),
            ("world folder beside the program", ".game/versions", {
                try self.writeMachO($0.appending(path: "bin/tool"))
                try FileManager.default.createDirectory(at: $0.appending(path: "world"), withIntermediateDirectories: true)
            }, false),
            ("package.json in the folder", ".tool/daemon", {
                try self.writeMachO($0.appending(path: "bin/tool"))
                try Data("{}".utf8).write(to: $0.appending(path: "package.json"))
            }, false),
            ("no program", ".tool/daemon", { _ in }, false),
            ("script launcher under a versions parent", ".tool/versions", {
                try self.writeExecutable($0.appending(path: "bin/launch"), Array("#!/bin/sh\n".utf8))
            }, false),
            ("Mach-O below the inspected depth", ".tool/toolchains", {
                try self.writeMachO($0.appending(path: "usr/local/bin/tool"))
            }, false),
            ("Mach-O without the exec bit", ".tool/daemon", {
                try self.writeMachO($0.appending(path: "bin/tool"), permissions: 0o644)
            }, false),
            ("dylib, not an executable", ".tool/daemon", {
                try self.writeMachO($0.appending(path: "lib/libtool.dylib"), fileType: 6)
            }, false),
            ("Java class file", ".tool/daemon", {
                try self.writeExecutable($0.appending(path: "Tool.class"), [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52])
            }, false),
            ("database beside the program", ".tool/versions", {
                try self.writeMachO($0.appending(path: "bin/tool"))
                try Data().write(to: $0.appending(path: "state.sqlite"))
            }, false),
            ("saves beside the program", ".game/versions", {
                try self.writeMachO($0.appending(path: "bin/tool"))
                try FileManager.default.createDirectory(at: $0.appending(path: "saves"), withIntermediateDirectories: true)
            }, false),
            ("profiles above it", "Library/Application Support/Game/Profiles", {
                try self.writeMachO($0.appending(path: "bin/tool"))
            }, false),
        ]
        for testCase in cases {
            let member = try makeVersion(home.appending(path: "\(UUID().uuidString)/\(testCase.parent)"), "1.0.0", machO: false)
            try testCase.layout(member)
            XCTAssertEqual(ScanPolicy.isVersionInstall(member), testCase.install, testCase.name)
        }
    }

    func testWorktreeAndRepoVersionFoldersAreRefusedEverywhere() async throws {
        let worktrees = home.appending(path: ".worktrees")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            let member = try makeVersion(worktrees, "myapp-\(version)")
            // A linked worktree has a `.git` file, not a directory.
            try Data("gitdir: /elsewhere/.git/worktrees/x\n".utf8).write(to: member.appending(path: ".git"))
        }
        let oldest = worktrees.appending(path: "myapp-1.0.0")
        XCTAssertFalse(ScanPolicy.isVersionInstall(oldest))
        XCTAssertEqual(ScanPolicy.versionSiblingRefusal(oldest, runningExecutables: [], customRoots: []), .notAnAppInstall)
        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []
        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")

        let result = try await engine(StubExecutables([])).clean(findings: [finding(oldest)], profileName: "test")
        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.appending(path: "bin/tool").path))
    }

    func testAncestorWithGitMarkerRefusesButHomeDoesNot() throws {
        let inRepo = try makeVersion(home.appending(path: ".tool/repo/builds"), "1.0.0")
        try FileManager.default.createDirectory(at: home.appending(path: ".tool/repo/.git"), withIntermediateDirectories: true)
        XCTAssertFalse(ScanPolicy.isVersionInstall(inRepo))

        // A dotfiles repo at home itself is not project evidence.
        let loose = try makeVersion(home.appending(path: ".other/versions"), "1.0.0")
        try FileManager.default.createDirectory(at: home.appending(path: ".git"), withIntermediateDirectories: true)
        XCTAssertTrue(ScanPolicy.isVersionInstall(loose))
    }

    func testNewerFoldersWithNoProgramDoNotCountAsKeptInstalls() async throws {
        let daemon = home.appending(path: ".tool/daemon")
        try makeVersion(daemon, "1.0.0")
        try makeVersion(daemon, "1.1.0")
        try makeVersion(daemon, "1.2.0", machO: false)
        try makeVersion(daemon, "1.3.0", machO: false)

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []
        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
        XCTAssertEqual(
            ScanPolicy.versionSiblingRefusal(daemon.appending(path: "1.0.0"), runningExecutables: [], customRoots: []),
            .fewerNewerVersions)
    }

    func testUnreadableSubfolderFailsClosed() throws {
        let member = try makeVersion(home.appending(path: ".tool/daemon"), "1.0.0")
        let locked = member.appending(path: "private")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        try XCTSkipIf(getuid() == 0, "root reads every folder")
        XCTAssertFalse(ScanPolicy.isVersionInstall(member))
    }

    func testDocsUnderAReleasesFolderAreNeverOffered() async throws {
        // A plugin repo's git-tracked release notes: same shape as installs, nothing to run.
        let releases = home.appending(path: ".claude/plugins/marketplaces/some-plugin/docs/releases")
        for version in ["2.1.0", "2.0.0", "2.0.0-rc.1", "1.10.0", "1.8.0"] {
            let notes = releases.appending(path: version)
            try FileManager.default.createDirectory(at: notes.appending(path: "assets"), withIntermediateDirectories: true)
            try Data("# Release notes".utf8).write(to: notes.appending(path: "release-notes.md"))
            try Data(repeating: 0x42, count: 4096).write(to: notes.appending(path: "assets/demo.mp4"))
        }
        let oldest = releases.appending(path: "1.8.0")

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []
        XCTAssertTrue(findings.isEmpty, "\(findings.map(\.path))")
        XCTAssertEqual(ScanPolicy.versionSiblingRefusal(oldest, runningExecutables: [], customRoots: []), .notAnAppInstall)

        let result = try await engine(StubExecutables([])).clean(findings: [finding(oldest)], profileName: "test")
        XCTAssertTrue(result.succeeded.isEmpty)
        guard case .some(.versionKept(_, let reason)) = result.skipped.first?.error else {
            return XCTFail("expected .versionKept, got \(result.skipped.map(\.reason))")
        }
        XCTAssertEqual(reason, "not an app install")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.appending(path: "assets/demo.mp4").path))
    }

    func testExecutableUnderAPlainParentIsStillOffered() async throws {
        let daemon = home.appending(path: ".tool/daemon")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try makeVersion(daemon, version, machO: true)
        }
        try makeVersion(home.appending(path: ".notes/drafts"), "1.0.0", machO: false)
        try makeVersion(home.appending(path: ".notes/drafts"), "1.1.0", machO: false)
        try makeVersion(home.appending(path: ".notes/drafts"), "1.2.0", machO: false)

        let findings = await rule(StubExecutables([])).customScan(environment: environment()) ?? []

        XCTAssertEqual(findings.map(\.path), [daemon.appending(path: "1.0.0").path], "a folder with no program is not offered")
    }

    // MARK: - Process snapshot

    func testOpenFileCheckUnavailableKeepsVersions() async throws {
        let versions = home.appending(path: ".tool/versions")
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try makeVersion(versions, version)
        }
        let oldest = versions.appending(path: "1.0.0")

        let result = try await engine(StubExecutables([]), openFiles: CountingSnapshotProvider(snapshot: nil))
            .clean(findings: [finding(oldest)], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        guard case .some(.inUse) = result.skipped.first?.error else {
            return XCTFail("expected .inUse, got \(result.skipped.map(\.reason))")
        }
        XCTAssertTrue(result.inUseCheckUnavailable)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.path))
    }

    func testLibprocProviderKeepsAbsolutePathsAndFailsClosed() async {
        let canned: [pid_t: String] = [1: "/usr/libexec/a", 2: "/usr/libexec/a", 3: "node", 5: "/opt/x/bin/x"]
        let cases: [(name: String, pids: [pid_t]?, expected: [String]?)] = [
            ("paths, deduplicated", [1, 2, 3, 4, 5], ["/opt/x/bin/x", "/usr/libexec/a"]),
            ("no path at all", [3, 4], nil),
            ("pid listing failed", nil, nil),
        ]
        for testCase in cases {
            let provider = LibprocRunningExecutablesProvider(listPIDs: { testCase.pids }, pathForPID: { canned[$0] })
            let paths = await provider.runningExecutablePaths()
            XCTAssertEqual(paths, testCase.expected, testCase.name)
        }
    }

    func testLibprocProviderSeesARunningProcessByItsRealPath() async throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["10"]
        try sleeper.run()
        defer { sleeper.terminate() }

        let paths = await LibprocRunningExecutablesProvider().runningExecutablePaths()

        XCTAssertTrue(paths?.contains("/bin/sleep") == true, "\(paths ?? [])")
    }

    // MARK: - Helpers

    private func environment() -> ScanEnvironment {
        ScanEnvironment(homeDirectory: home, tempDirectory: root.appending(path: "tmp"), systemApplicationDirectories: [])
    }

    private func rule(_ executables: StubExecutables) -> VersionSiblingsRule {
        VersionSiblingsRule(runningExecutables: executables)
    }

    func testSiblingsOutsideTheRuleRootsAreNeverReclaimable() throws {
        for tree in ["Documents/Releases", "Desktop/Builds", "Library/Mobile Documents/com~apple~CloudDocs/.app", "Projects/app/.cache"] {
            let parent = home.appending(path: tree)
            let oldest = try makeVersion(parent, "MyApp-1.0.0")
            try makeVersion(parent, "MyApp-1.1.0")
            try makeVersion(parent, "MyApp-1.2.0")

            XCTAssertFalse(ScanPolicy.isReclaimableVersionSibling(oldest, runningExecutables: []), tree)
        }
        let allowed = home.appending(path: ".tool/versions")
        let oldest = try makeVersion(allowed, "MyApp-1.0.0")
        try makeVersion(allowed, "MyApp-1.1.0")
        try makeVersion(allowed, "MyApp-1.2.0")
        XCTAssertTrue(ScanPolicy.isReclaimableVersionSibling(oldest, runningExecutables: []), "control: inside a home dot directory")
    }

    /// `machO: false` leaves `bin/tool` as plain data, so the folder shows no program.
    @discardableResult
    private func makeVersion(_ parent: URL, _ name: String, machO: Bool = true) throws -> URL {
        let dir = parent.appending(path: name)
        try FileManager.default.createDirectory(at: dir.appending(path: "bin"), withIntermediateDirectories: true)
        if machO {
            try writeMachO(dir.appending(path: "bin/tool"))
        } else {
            try Data(repeating: 0x42, count: 4096).write(to: dir.appending(path: "bin/tool"))
        }
        return URL(fileURLWithPath: dir.path)
    }

    private func writeMachO(_ url: URL, fileType: UInt32 = 2, fat: Bool = false, permissions: Int = 0o755) throws {
        let thin = MachOFixture.header(fileType: fileType)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (fat ? MachOFixture.universal(slice: thin) : thin).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    private func writeExecutable(_ url: URL, _ bytes: [UInt8]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (Data(bytes) + Data(count: 64)).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func finding(_ url: URL) -> ScanFinding {
        ScanFinding(category: .applications, riskLevel: .safe, reason: "old version", path: url.path,
                    sizeBytes: 4096, lastUsed: nil, confidence: 1.0)
    }

    private func engine(
        _ executables: StubExecutables,
        openFiles: any OpenFileSnapshotProviding = CountingSnapshotProvider(snapshot: .nothingOpen)
    ) -> CleanupEngine {
        let trash = root.appending(path: "Trash")
        try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        return CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: root.appending(path: "store")),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { url in
                let destination = trash.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            openFiles: openFiles,
            runningExecutables: executables
        )
    }
}

/// Canned running-executable paths (nil = snapshot unavailable), counting calls.
private final class StubExecutables: RunningExecutablesProviding, @unchecked Sendable {
    private let paths: [String]?
    private let lock = NSLock()
    private var count = 0

    init(_ paths: [String]?) {
        self.paths = paths
    }

    var calls: Int { lock.withLock { count } }

    func runningExecutablePaths() async -> [String]? {
        recordCall()
        return paths
    }

    private func recordCall() {
        lock.withLock { count += 1 }
    }
}

/// Mach-O headers for fixtures: a thin arm64 image of any file type, or a universal wrapper around one.
enum MachOFixture {
    static func header(fileType: UInt32, cpuType: UInt32 = 0x0100_000C, cpuSubtype: UInt32 = 0) -> Data {
        var data = Data([0xCF, 0xFA, 0xED, 0xFE])
        for word in [cpuType, cpuSubtype, fileType] {
            withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
        }
        return data + Data(count: 4096 - data.count)
    }

    static func universal(slice: Data) -> Data {
        let sliceOffset: UInt32 = 4096
        var data = Data([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 1, 0x01, 0x00, 0x00, 0x0C, 0, 0, 0, 0])
        for word in [sliceOffset, UInt32(slice.count), 14] {
            withUnsafeBytes(of: word.bigEndian) { data.append(contentsOf: $0) }
        }
        return data + Data(count: Int(sliceOffset) - data.count) + slice
    }
}
