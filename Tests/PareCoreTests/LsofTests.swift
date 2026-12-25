import XCTest
@testable import PareCore

/// Both `lsof -F` readers share one field iterator; only the cleanup one may turn "no fields" into "nothing is open".
final class LsofTests: XCTestCase {

    func testFieldsKeepOrderAndRawValues() {
        let cases: [(output: String, expected: [String])] = [
            ("", []),
            ("\n\n", []),
            ("p1\ncX\nf3\nn/a b\n", ["p|1", "c|X", "f|3", "n|/a b"]),
            ("p1\r\ncX", ["p|1", "c|X"]),
            ("p\nn", ["p|", "n|"]),
            (#"n/tmp/a\nb"#, [#"n|/tmp/a\nb"#]),
        ]
        for testCase in cases {
            XCTAssertEqual(Lsof.fields(in: testCase.output).map { "\($0.tag)|\($0.value)" }, testCase.expected, testCase.output)
        }
    }

    func testOnlyAProcessRecordMakesAListing() {
        let cases: [(output: String, isListing: Bool)] = [
            ("", false),
            ("\n", false),
            ("p", false),
            ("pid 42", false),
            ("p42x\nn/tmp/x", false),
            ("cX\nf3\nn/tmp/x", false),
            ("lsof: WARNING: something odd", false),
            ("lsof: WARNING: something odd\np42\n", true),
            ("p42", true),
        ]
        for testCase in cases {
            XCTAssertEqual(OpenFileSnapshot.isRecognizedFieldOutput(testCase.output), testCase.isListing, testCase.output)
        }
    }
}
