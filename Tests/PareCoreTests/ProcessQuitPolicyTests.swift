import XCTest
@testable import PareCore

final class ProcessQuitPolicyTests: XCTestCase {

    private let pareApp = "/Applications/Pare.app"
    private let paseoApp = "/Applications/Paseo.app"

    private func context(pare: Int32 = 500, supervisor: Int32? = nil) -> ProcessQuitContext {
        let ids = [pareApp: ProcessQuitContext.pareBundleIdentifier, paseoApp: PaseoDeepLink.appBundleIdentifier]
        return ProcessQuitContext(pareProcessID: pare, paseoSupervisorPID: supervisor, bundleIdentifier: { ids[$0] })
    }

    private func node(_ pid: Int32, _ path: String?, agent: UUID? = nil, children: [ProcessNode] = []) -> ProcessNode {
        ProcessNode(
            id: ProcessID(pid: pid, startMicros: 1), name: "p\(pid)", executableName: "p\(pid)", executablePath: path,
            footprintBytes: 1, residentBytes: 1, cpuPercent: nil, branchFootprintBytes: 1, branchResidentBytes: 1,
            branchCPUPercent: nil, descendantCount: children.count,
            paseoAgent: agent.map { PaseoAgentInfo(id: $0, cwd: nil, lastStatus: nil, lastActivityAt: nil) },
            children: children
        )
    }

    private func eligibility(_ roots: [ProcessNode], _ context: ProcessQuitContext? = nil) -> [Int32: ProcessQuitEligibility] {
        let result = ProcessQuitPolicy.eligibility(in: ProcessTree(roots: roots), context: context ?? self.context())
        return Dictionary(uniqueKeysWithValues: result.map { ($0.key.pid, $0.value) })
    }

    func testSystemPathsByComponentAfterCanonicalising() {
        for path in ["/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", "/usr/libexec/trustd", "/usr/sbin/cfprefsd",
                     "/sbin/launchd", "/usr/local/../libexec/x", "/SYSTEM/Library/x", "/Library/Apple/System/x",
                     "/System/Volumes/Data/../../usr/sbin/x"] {
            XCTAssertTrue(ScanPolicy.isSystemExecutablePath(path), path)
        }
        for path in ["/usr/local/bin/node", "/Systemic/x", "/usr/sbinx/y", "/opt/homebrew/bin/claude",
                     "/System/Volumes/Data/Users/u/bin/tool", "/private/var/folders/x/tool", "/bin/zsh"] {
            XCTAssertFalse(ScanPolicy.isSystemExecutablePath(path), path)
        }
    }

    func testOutermostAppPath() {
        XCTAssertEqual(ProcessQuitPolicy.outermostAppPath("/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/Contents/MacOS/Foo Helper"), "/Applications/Foo.app")
        XCTAssertEqual(ProcessQuitPolicy.outermostAppPath("/Applications/Bar.APP/Contents/MacOS/Bar"), "/Applications/Bar.APP")
        XCTAssertNil(ProcessQuitPolicy.outermostAppPath("/usr/local/bin/node"))
    }

    func testStaticBlocks() {
        let context = self.context()
        XCTAssertEqual(ProcessQuitPolicy.block(pid: 0, executablePath: "/usr/local/bin/x", context: context), .systemProcess)
        XCTAssertEqual(ProcessQuitPolicy.block(pid: 1, executablePath: "/sbin/launchd", context: context), .systemProcess)
        XCTAssertEqual(ProcessQuitPolicy.block(pid: 500, executablePath: "/tmp/anything", context: context), .pare)
        XCTAssertEqual(ProcessQuitPolicy.block(pid: 9, executablePath: pareApp + "/Contents/MacOS/PareApp", context: context), .pare)
        XCTAssertEqual(ProcessQuitPolicy.block(pid: 9, executablePath: nil, context: context), .unknownExecutable)
        XCTAssertEqual(ProcessQuitPolicy.block(pid: 9, executablePath: "relative/x", context: context), .unknownExecutable)
        XCTAssertEqual(ProcessQuitPolicy.block(pid: 9, executablePath: "/usr/libexec/x", context: context), .systemProcess)
        XCTAssertNil(ProcessQuitPolicy.block(pid: 9, executablePath: "/Applications/Slack.app/Contents/MacOS/Slack", context: context))
    }

    func testPaseoAgentsAndEverythingUnderThemCloseInPaseo() {
        let agent = UUID()
        let tree = [node(10, paseoApp + "/Contents/MacOS/Paseo", children: [
            node(20, "/opt/homebrew/bin/claude", agent: agent, children: [node(30, "/usr/local/bin/node")]),
            node(40, "/bin/zsh")
        ])]

        let result = eligibility(tree)

        XCTAssertEqual(result[10], .viaPaseo(agentID: nil))
        XCTAssertEqual(result[20], .viaPaseo(agentID: agent))
        XCTAssertEqual(result[30], .viaPaseo(agentID: agent), "an MCP server is not quittable on its own")
        XCTAssertEqual(result[40], .viaPaseo(agentID: nil))
    }

    func testPaseoSupervisorPidIsPaseoWhateverItsPath() {
        let result = eligibility([node(77, "/usr/local/bin/node")], context(supervisor: 77))
        XCTAssertEqual(result[77], .viaPaseo(agentID: nil))
    }

    func testAgentOutsidePaseoBlocksItsParents() {
        let tree = [node(10, "/opt/homebrew/bin/tmux", children: [node(20, "/opt/homebrew/bin/claude", agent: UUID())])]
        XCTAssertEqual(eligibility(tree)[10], .blocked(.runsPaseoAgents))
    }

    func testPareItsAncestorsAndChildrenAreBlocked() {
        let tree = [node(10, "/Applications/iTerm.app/Contents/MacOS/iTerm2", children: [
            node(500, "/Users/u/pare/.build/PareApp", children: [node(600, "/usr/bin/git")])
        ]), node(700, "/Applications/Slack.app/Contents/MacOS/Slack")]

        let result = eligibility(tree)

        XCTAssertEqual(result[10], .blocked(.runsPare))
        XCTAssertEqual(result[500], .blocked(.pare))
        XCTAssertEqual(result[600], .blocked(.startedByPare))
        XCTAssertEqual(result[700], .allowed)
    }

    func testReadsPaseoSupervisorPidFromJSON() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pare_pid_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"pid":28819,"startedAt":"2026-12-04T08:07:58.230Z"}"#.utf8).write(to: file)
        XCTAssertEqual(ProcessQuitContext.readPaseoSupervisorPID(file: file), 28819)

        try Data(#"{"pid":1}"#.utf8).write(to: file)
        XCTAssertNil(ProcessQuitContext.readPaseoSupervisorPID(file: file))
        try Data("28819".utf8).write(to: file)
        XCTAssertNil(ProcessQuitContext.readPaseoSupervisorPID(file: file))
    }
}
