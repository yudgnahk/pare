import XCTest
import PareCore
@testable import PareApp

final class ProcessRowModelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let gigabyte: UInt64 = 1 << 30

    private func node(
        _ pid: Int32 = 10, name: String = "node", path: String? = nil, bytes: UInt64 = 1 << 30, cpu: Double? = nil,
        quiet: Double? = nil, agent: PaseoAgentInfo? = nil, children: [ProcessNode] = []
    ) -> ProcessNode {
        ProcessNode(
            id: ProcessID(pid: pid, startMicros: 1), name: name, executableName: name, executablePath: path,
            footprintBytes: bytes, residentBytes: bytes, cpuPercent: cpu,
            branchFootprintBytes: bytes, branchResidentBytes: bytes, branchCPUPercent: cpu,
            descendantCount: children.count, branchQuietSeconds: quiet, paseoAgent: agent, children: children
        )
    }

    private func model(
        _ node: ProcessNode, eligibility: ProcessQuitEligibility? = .allowed, scale: ProcessBarScale? = nil
    ) -> ProcessRowModel {
        ProcessRowModel(
            ProcessRow(node: node, depth: 0, isExpanded: false),
            eligibility: eligibility,
            scale: scale ?? ProcessBarScale(tree: ProcessTree(roots: [node]), physicalBytes: 16 << 30),
            now: now
        )
    }

    func testFloorsKeepAQuietMacFromShowingFullBars() {
        let row = model(node(bytes: gigabyte, cpu: 50))
        XCTAssertEqual(row.memoryFraction, 0.5, accuracy: 0.0001, "an eighth of 16 GB is a full bar")
        XCTAssertEqual(row.cpuFraction, 0.5, accuracy: 0.0001, "one core is a full bar")
    }

    func testTheHeaviestAndBusiestBranchesSetTheScale() {
        let scale = ProcessBarScale(
            tree: ProcessTree(roots: [node(1, bytes: 4 * gigabyte, cpu: 200), node(2, bytes: gigabyte, cpu: 50)]),
            physicalBytes: 16 << 30
        )
        XCTAssertEqual(scale.memoryFraction(4 * gigabyte), 1)
        XCTAssertEqual(scale.memoryFraction(gigabyte), 0.25, accuracy: 0.0001)
        XCTAssertEqual(scale.cpuFraction(200), 1)
        XCTAssertEqual(scale.cpuFraction(50), 0.25, accuracy: 0.0001)
        XCTAssertEqual(scale.cpuFraction(nil), 0)
    }

    func testAnEmptyTreeOfUnknownMemoryDrawsNoBar() {
        XCTAssertEqual(ProcessBarScale(tree: .empty, physicalBytes: nil).memoryFraction(gigabyte), 0)
    }

    func testCPUIsHotFromOneWholeCore() {
        XCTAssertTrue(model(node(cpu: 100)).isCPUHot)
        XCTAssertFalse(model(node(cpu: 99.9)).isCPUHot)
        XCTAssertFalse(model(node()).isCPUHot)
    }

    func testAPaseoAgentShowsItsProjectBeforeAnyQuietTime() {
        func agent(_ status: String) -> PaseoAgentInfo {
            PaseoAgentInfo(id: UUID(), cwd: "/u/work/storefront", lastStatus: status, lastActivityAt: now.addingTimeInterval(-41 * 60))
        }
        XCTAssertEqual(model(node(quiet: 600, agent: agent("idle"))).context,
                       .paseo(project: "storefront", activity: .idle("idle 41 min")))
        XCTAssertEqual(model(node(quiet: 600, agent: agent("running"))).context,
                       .paseo(project: "storefront", activity: .status("running")))
        XCTAssertEqual(model(node(quiet: 600)).context, .quiet("0% CPU · 10 min"))
        XCTAssertNil(model(node(quiet: 60)).context)
    }

    func testIconComesFromTheOutermostAppAndIsNotRepeated() {
        let app = "/Applications/Browser.app/Contents/MacOS/Browser"
        let helper = "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"

        XCTAssertEqual(ProcessIconSource.make(name: "Browser", executablePath: app, parentPath: nil), .app(path: "/Applications/Browser.app"))
        XCTAssertEqual(ProcessIconSource.make(name: "Helper", executablePath: helper, parentPath: app), .sameAppAsParent)
        XCTAssertEqual(ProcessIconSource.make(name: "Helper", executablePath: helper, parentPath: "/bin/zsh"),
                       .app(path: "/Applications/Browser.app"))
        XCTAssertEqual(ProcessIconSource.make(name: "vite dev", executablePath: "/opt/homebrew/bin/node", parentPath: app), .symbol("terminal"))
        XCTAssertEqual(ProcessIconSource.make(name: "Docker", executablePath: nil, parentPath: nil), .symbol("shippingbox.fill"))
    }

    func testFlattenTellsAChildWhichPathStartedIt() {
        let child = node(11, path: "/bin/zsh")
        let parent = node(10, path: "/usr/local/bin/tool", children: [child])

        let rows = ProcessRow.flatten([parent], expanded: [parent.id])

        XCTAssertEqual(rows.map(\.parentPath), [nil, "/usr/local/bin/tool"])
    }

    func testTheLockSaysWhatThePolicySays() {
        let blocks: [ProcessQuitBlock] = [
            .systemProcess, .unknownExecutable, .notYours, .pare, .startedByPare, .runsPare, .runsPaseoAgents, .paseo
        ]
        for block in blocks {
            let row = model(node(), eligibility: .blocked(block))
            XCTAssertEqual(row.lockReason, block.reason)
            XCTAssertFalse(row.canQuit)
        }
        XCTAssertEqual(model(node(), eligibility: .viaPaseo(agentID: nil)).lockReason, "Close it in Paseo.")
        XCTAssertNil(model(node()).lockReason)
        XCTAssertTrue(model(node()).canQuit)
        XCTAssertFalse(model(node(), eligibility: nil).canQuit, "not judged yet")
    }

    func testARowHoldsNoPathBeyondItsApp() {
        let agent = PaseoAgentInfo(id: UUID(), cwd: "/Users/u/work/storefront", lastStatus: "running", lastActivityAt: nil)
        let row = model(node(path: "/Applications/Browser.app/Contents/MacOS/Browser", agent: agent))

        var dumped = ""
        dump(row, to: &dumped)

        XCTAssertTrue(dumped.contains("/Applications/Browser.app"))
        XCTAssertFalse(dumped.contains("Contents"))
        XCTAssertFalse(dumped.contains("/Users/u"))
    }

    func testTooltipNamesTheProcessAndItsBranch() {
        let leaf = model(node(cpu: 3.24))
        let size = ProcessFormat.memory(gigabyte)
        XCTAssertEqual(leaf.helpText, "node · PID 10\nThis process: \(size), \(size) resident, CPU 3.2%")
        XCTAssertNil(leaf.countText)

        let branch = model(node(cpu: 3.24, children: [node(11)]))
        XCTAssertTrue(branch.helpText.hasSuffix("\nWith its 1 child processes: \(size), \(size) resident, CPU 3.2%"))
        XCTAssertEqual(branch.countText, "2 processes")
    }

    func testAnUnchangedRowIsEqual() {
        let scale = ProcessBarScale(tree: .empty, physicalBytes: 16 << 30)
        XCTAssertEqual(model(node(cpu: 1), scale: scale), model(node(cpu: 1), scale: scale))
        XCTAssertNotEqual(model(node(cpu: 1), scale: scale), model(node(cpu: 2), scale: scale))
    }
}
