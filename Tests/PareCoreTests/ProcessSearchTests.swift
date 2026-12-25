import XCTest
@testable import PareCore

final class ProcessSearchTests: XCTestCase {
    private typealias Fixture = ProcessTreeFixture

    private let tree = ProcessTreeBuilder.build([
        ProcessTreeFixture.input(10, name: "Paseo Daemon", executable: "Paseo Helper", mb: 100),
        ProcessTreeFixture.input(11, parent: 10, name: "Claude Code", executable: "claude", mb: 200,
                                 cwd: "/Users/dev/Projects/acme/Storefront"),
        ProcessTreeFixture.input(12, parent: 11, name: "gitnexus mcp", executable: "node",
                                 path: "/opt/tools/bin/node", mb: 50),
        ProcessTreeFixture.input(13, parent: 10, name: "zsh", executable: "zsh", mb: 30),
        ProcessTreeFixture.input(20, name: "Café Notes", executable: "Cafe Notes", mb: 400)
    ])

    private func matched(_ query: String) -> Set<Int32> {
        Set(ProcessSearch.filter(tree, query: query).matches.map(\.pid))
    }

    func testEmptyQueryChangesNothing() {
        for query in ["", "   "] {
            let result = ProcessSearch.filter(tree, query: query)
            XCTAssertEqual(result.roots, tree.roots)
            XCTAssertTrue(result.matches.isEmpty)
            XCTAssertTrue(result.opened.isEmpty)
            XCTAssertEqual(result.matchedFootprintBytes, 0)
        }
    }

    func testMatchesNameExecutableAndProject() {
        XCTAssertEqual(matched("daemon"), [10])
        XCTAssertEqual(matched("node"), [12])
        XCTAssertEqual(matched("storefront"), [11])
    }

    func testCaseAndAccentsAreIgnored() {
        XCTAssertEqual(matched("CAFE"), [20])
        XCTAssertEqual(matched("café"), [20])
        XCTAssertEqual(matched("cláude"), [11])
    }

    func testEveryWordMustMatchTheSameProcess() {
        XCTAssertEqual(matched("claude store"), [11])
        XCTAssertTrue(matched("daemon zsh").isEmpty)
    }

    func testNothingOutsideTheThreeFieldsMatches() {
        for query in ["/opt/tools", "bin", "acme", "dev", "Projects", "running", "12"] {
            XCTAssertTrue(matched(query).isEmpty, query)
            XCTAssertTrue(ProcessSearch.filter(tree, query: query).roots.isEmpty, query)
        }
    }

    func testAncestorsStayOpenedWithTheirTrueTotals() {
        let result = ProcessSearch.filter(tree, query: "gitnexus")

        XCTAssertEqual(Fixture.pids(result.roots), [10, 11, 12])
        XCTAssertEqual(result.opened, [Fixture.id(10), Fixture.id(11)])
        XCTAssertEqual(result.roots.first?.branchFootprintBytes, 380 << 20)
        XCTAssertEqual(result.roots.first?.descendantCount, 3)
        XCTAssertEqual(result.matchedFootprintBytes, 50 << 20)
    }

    func testAMatchKeepsItsSubtreeAndStaysClosed() {
        let result = ProcessSearch.filter(tree, query: "daemon")

        XCTAssertEqual(result.roots, tree.roots.filter { $0.id == Fixture.id(10) })
        XCTAssertTrue(result.opened.isEmpty)
    }

    func testPickingShowsOnlyTheNamedProcessesAndTheirAncestors() {
        let result = ProcessSearch.picking([Fixture.id(12), Fixture.id(20), Fixture.id(99)], in: tree)

        XCTAssertEqual(result.matches, [Fixture.id(12), Fixture.id(20)], "99 is not in the tree")
        XCTAssertEqual(Set(Fixture.pids(result.roots)), [10, 11, 12, 20])
        XCTAssertEqual(result.opened, [Fixture.id(10), Fixture.id(11)])
        XCTAssertEqual(result.matchedFootprintBytes, 450 << 20)
        XCTAssertTrue(ProcessSearch.picking([], in: tree).roots.isEmpty)
    }

    func testAPickedProcessUnderAPickedOneIsNotHidden() {
        let result = ProcessSearch.picking([Fixture.id(10), Fixture.id(13)], in: tree)

        XCTAssertEqual(Fixture.pids(result.roots), [10, 13], "Claude Code was not asked for")
        XCTAssertEqual(result.opened, [Fixture.id(10)])
        XCTAssertEqual(result.roots.first?.branchFootprintBytes, 380 << 20)
        XCTAssertEqual(result.matchedFootprintBytes, 380 << 20, "counted once")
        XCTAssertEqual(Fixture.pids(ProcessSearch.picking([Fixture.id(11)], in: tree).roots), [10, 11, 12], "a pick keeps its subtree")
    }

    func testAMatchInsideAMatchIsCountedOnce() {
        // "a" matches the daemon and, under it, Claude Code.
        let result = ProcessSearch.filter(tree, query: "a")

        XCTAssertTrue(result.matches.isSuperset(of: [Fixture.id(10), Fixture.id(11), Fixture.id(20)]))
        XCTAssertEqual(result.matchedFootprintBytes, 780 << 20)
        XCTAssertFalse(result.opened.contains(Fixture.id(10)))
    }
}
