import XCTest
@testable import PareCore

final class PipeLineReaderTests: XCTestCase {

    /// One quiet command must not hold back what another one prints.
    func testAQuietCommandDoesNotDelayAnotherOnesOutput() async throws {
        let runner = SystemProcessRunner()
        let quiet = Task {
            for try await _ in runner.streamLines(executablePath: "/bin/sleep", arguments: ["60"], environment: nil) {}
        }
        defer { quiet.cancel() }
        try await Task.sleep(nanoseconds: 300_000_000)

        let started = Date()
        let lines = runner.streamLines(
            executablePath: "/bin/sh", arguments: ["-c", "echo ready; sleep 60"], environment: nil
        )
        for try await line in lines {
            XCTAssertEqual(line.text, "ready")
            break
        }

        XCTAssertLessThan(Date().timeIntervalSince(started), 30)
    }

    /// More than a pipe holds, on both pipes: neither may block the child.
    func testLargeOutputOnBothPipesArrivesWhole() async throws {
        let script = "i=0; while [ $i -lt 5000 ]; do echo \"out line number $i\"; echo \"err line number $i\" >&2; i=$((i+1)); done"
        var output = 0
        var errors = 0
        for try await line in SystemProcessRunner().streamLines(
            executablePath: "/bin/sh", arguments: ["-c", script], environment: nil
        ) {
            switch line {
            case .stdout: output += 1
            case .stderr: errors += 1
            }
        }

        XCTAssertEqual(output, 5000)
        XCTAssertEqual(errors, 5000)
    }

    func testLineSplitter() {
        let cases: [(name: String, chunks: [[UInt8]], expected: [String])] = [
            ("line feeds", [Array("a\nb\n".utf8)], ["a", "b"]),
            ("progress with carriage returns", [Array("10%\r20%\r\ndone".utf8)], ["10%", "20%", "done"]),
            ("blank lines", [Array("a\n\n\nb".utf8)], ["a", "b"]),
            ("line cut between reads", [Array("hel".utf8), Array("lo\n".utf8)], ["hello"]),
            ("character cut between reads", [[0xC3], [0xA9, 0x0A]], ["é"]),
            ("nothing", [], []),
        ]
        for testCase in cases {
            var splitter = LineSplitter()
            let lines = testCase.chunks.flatMap { splitter.append($0[...]) }
            XCTAssertEqual(lines + [splitter.finish()].compactMap { $0 }, testCase.expected, testCase.name)
        }
    }
}
