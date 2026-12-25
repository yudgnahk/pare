import XCTest
@testable import PareCore

/// Explain-only diagnostics: space Pare can see but must never delete — it only says what to do instead.
final class DiagnosticsFindingsTests: XCTestCase {

    private static let megabyte: Int64 = 1024 * 1024

    /// node holds two deleted files (one via two fds), postgres shares one of them plus a tiny file,
    /// WindowServer maps one deleted region.
    private static let lsofOutput = """
    p100
    cnode
    f12
    D0x1000010
    i555
    s52428800
    n/Users/u/app/logs/big.log
    f13
    D0x1000010
    i555
    s52428800
    n/Users/u/app/logs/big.log
    p101
    cnode
    f9
    D0x1000010
    i556
    s20971520
    n/Users/u/app/tmp/blob
    p200
    cpostgres
    f4
    D0x1000010
    i555
    s52428800
    n/Users/u/app/logs/big.log
    f5
    D0x1000010
    i700
    s1024
    n/Users/u/tiny
    p300
    cWindowServer
    ftxt
    D0x1000011
    i900
    s16777216
    n/private/var/folders/x/shm-region
    """

    // MARK: - Deleted-but-open files

    func testDeletedOpenFilesAreSummedPerHolderAndDedupedByInode() throws {
        let findings = DeletedOpenFilesRule.findings(fromLsofOutput: Self.lsofOutput)

        XCTAssertEqual(findings.map(\.sizeBytes), [70 * Self.megabyte, 16 * Self.megabyte])
        let node = try XCTUnwrap(findings.first)
        XCTAssertEqual(node.path, "/Users/u/app/logs/big.log", "largest deleted file names the finding")
        XCTAssertTrue(node.reason.contains("restart node"), node.reason)
        XCTAssertTrue(node.reason.contains("also held by postgres"), node.reason)
        XCTAssertEqual(findings.last?.path, "/private/var/folders/x/shm-region")
        XCTAssertFalse(findings.contains { $0.reason.contains("restart postgres") }, "postgres keeps only 1 KB of its own")
    }

    func testDeletedOpenFindingsAreExplainOnlyDiagnostics() throws {
        let finding = try XCTUnwrap(DeletedOpenFilesRule.findings(fromLsofOutput: Self.lsofOutput).first)

        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        let brief = assertBrief(finding, kind: .deletedOpenFiles)
        XCTAssertEqual(brief?.title, "Restart node to free space")
        XCTAssertEqual(brief?.fact, ScanReportPresenter.formatBytes(finding.sizeBytes))
        XCTAssertEqual(finding.annotationsWithoutBrief, [
            .explainOnly(action: "Restart node"),
            .deletedFilesHolder(DeletedFilesHolder(command: "node", displayName: "node", pids: [100, 101], isSystem: false)),
            .noteAction(.showProcesses(pids: [100, 101])),
        ])
    }

    func testSystemHoldersGetNoButtonAndAppsUseTheirBundleName() throws {
        let paths: [Int32: String] = [
            100: "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/node",
            300: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer",
        ]
        let findings = DeletedOpenFilesRule.findings(fromLsofOutput: Self.lsofOutput, executablePath: { paths[$0] })

        let app = try XCTUnwrap(findings.first)
        XCTAssertTrue(app.reason.contains("restart Example"), app.reason)
        XCTAssertTrue(app.annotations.contains(.deletedFilesHolder(DeletedFilesHolder(
            command: "node", displayName: "Example", pids: [100, 101], isSystem: false
        ))))
        let system = try XCTUnwrap(findings.last)
        XCTAssertTrue(system.annotations.contains(.deletedFilesHolder(DeletedFilesHolder(
            command: "WindowServer", displayName: "WindowServer", pids: [300], isSystem: true
        ))))
        XCTAssertFalse(system.annotations.contains { if case .noteAction = $0 { return true }; return false })
    }

    func testLsofEscapedNamesAreDecoded() {
        // Real `env -i lsof +L1 -Fn` output for a deleted file named `Tiếng Việt\x41.log`.
        let cases: [(raw: String, decoded: String)] = [
            (#"/private/tmp/q/Ti\xe1\xba\xbfng Vi\xe1\xbb\x87t\\x41.log"#, #"/private/tmp/q/Tiếng Việt\x41.log"#),
            ("/Users/u/Library/Caches/plain.db", "/Users/u/Library/Caches/plain.db"),
            (#"/tmp/a\tb"#, "/tmp/a\tb"),
            (#"/tmp/bad\xff"#, #"/tmp/bad\xff"#),
            (#"/tmp/trailing\"#, #"/tmp/trailing\"#),
            (#"/tmp/short\x4"#, #"/tmp/short\x4"#),
        ]
        for testCase in cases {
            XCTAssertEqual(LsofFieldName.unescaped(testCase.raw), testCase.decoded, testCase.raw)
        }

        let output = "p42\ncTool\nf3\nD0x1\ni9\ns\(20 * Self.megabyte)\n" + #"n/private/tmp/q/Ti\xe1\xba\xbfng.log"#
        XCTAssertEqual(DeletedOpenFilesRule.findings(fromLsofOutput: output).first?.path, "/private/tmp/q/Tiếng.log")
    }

    func testDeletedOpenParserToleratesEmptyAndGarbageOutput() {
        let cases = [
            "",
            "garbage\nmore garbage",
            "p1\ncX\nf3\nn/no/size/or/inode",
            "p1\ncX\nf3\nD0x1\ni5\nsnot-a-number\nn/bad/size",
            "f3\nD0x1\ni5\ns999999999\nn/no/process",
        ]
        for output in cases {
            XCTAssertEqual(DeletedOpenFilesRule.findings(fromLsofOutput: output).count, 0, output)
        }
    }

    func testDeletedOpenRuleReportsNothingWhenLsofUnavailable() async {
        let findings = await DeletedOpenFilesRule(listing: { nil }).customScan(environment: .current())

        XCTAssertEqual(findings?.count, 0)
    }

    // MARK: - Swap

    func testKernelSwapReadAnswersPlausibly() throws {
        let swap = try XCTUnwrap(SwapUsage.current())

        XCTAssertLessThanOrEqual(swap.usedBytes, swap.totalBytes)
        XCTAssertNotNil(SwapUsage.currentUsedBytes())
    }

    func testSwapFindingOnlyFromTheSharedLimit() async throws {
        let none = await SwapUsageRule(usedBytes: { HeavySwap.limitBytes - 1 }).customScan(environment: .current()) ?? []
        let some = await SwapUsageRule(usedBytes: { HeavySwap.limitBytes }).customScan(environment: .current()) ?? []
        let unavailable = await SwapUsageRule(usedBytes: { nil }).customScan(environment: .current()) ?? []

        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(unavailable.isEmpty)
        let finding = try XCTUnwrap(some.first)
        XCTAssertEqual(some.count, 1)
        XCTAssertEqual(finding.path, SwapUsageRule.findingPath)
        XCTAssertEqual(finding.sizeBytes, HeavySwap.limitBytes)
        XCTAssertEqual(finding.category, .diagnostics)
        XCTAssertEqual(finding.riskLevel, .advanced)
        XCTAssertTrue(finding.reason.contains("close memory-heavy apps or restart"), finding.reason)
        XCTAssertEqual(finding.annotationsWithoutBrief, [.explainOnly(action: "Quit memory-heavy apps or restart"), .noteAction(.showProcesses(pids: []))])
        let brief = assertBrief(finding, kind: .swapUsage)
        XCTAssertEqual(brief?.title, "Swap is taking disk space")
        XCTAssertEqual(brief?.fact, ScanReportPresenter.formatMemory(HeavySwap.limitBytes))
    }

    // MARK: - Never reclaimable, never cleanable

    func testDiagnosticsExcludedFromReclaimableTotals() async {
        let rules: [any ScanRule] = [
            DeletedOpenFilesRule(listing: { Self.lsofOutput }),
            SwapUsageRule(usedBytes: { HeavySwap.limitBytes }),
        ]

        let report = await ScanRunner(environment: .current()).run(rules: rules)

        XCTAssertEqual(report.findings.count, 3)
        XCTAssertEqual(report.totalReclaimableBytes, 0)
    }

    func testCleanupEngineRefusesDiagnosticsEvenWhenMislabelled() async throws {
        let store = FileManager.default.temporaryDirectory.appending(path: "pare_diag_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: store) }
        let engine = CleanupEngineFixture.make(
            store: CleanupTransactionStore(directory: store),
            projectRootsProvider: { [] },
            exclusionsProvider: { .empty },
            trashItem: { url in
                XCTFail("diagnostics must never reach the Trash: \(url.path)")
                return nil
            }
        )
        let detected = DeletedOpenFilesRule.findings(fromLsofOutput: Self.lsofOutput)
        let mislabelled = ScanFinding(
            category: .diagnostics,
            riskLevel: .safe,
            reason: "mislabelled",
            path: SwapUsageRule.findingPath,
            sizeBytes: 1,
            lastUsed: nil,
            confidence: 1
        )

        let result = try await engine.clean(findings: detected + [mislabelled], profileName: "test")

        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertEqual(result.skipped.count, detected.count + 1)
        for item in result.skipped {
            guard case .advancedRiskBlocked = item.error else {
                XCTFail("expected .advancedRiskBlocked for \(item.path), got \(item.error)")
                continue
            }
        }
    }

    func testRulesAreRegisteredInUnifiedScan() {
        let ids = Set(RuleCatalog.all.map(\.id))

        XCTAssertTrue(ids.contains(DeletedOpenFilesRule().id))
        XCTAssertTrue(ids.contains(SwapUsageRule().id))
    }
}
