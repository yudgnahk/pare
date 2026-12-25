import XCTest
@testable import PareCore

extension ScanFinding {
    var brief: DiagnosticBrief? {
        annotations.lazy.compactMap { annotation -> DiagnosticBrief? in
            if case .brief(let brief) = annotation { return brief }
            return nil
        }.first
    }

    var noteButton: DiagnosticAction? {
        annotations.lazy.compactMap { annotation -> DiagnosticAction? in
            if case .noteAction(let action) = annotation { return action }
            return nil
        }.first
    }

    /// For tests that pin every other annotation exactly.
    var annotationsWithoutBrief: [FindingAnnotation] {
        annotations.filter { annotation in
            if case .brief = annotation { return false }
            return true
        }
    }
}

/// The brief every diagnostic rule must set: right kind, a short title without a period, and a complete command.
/// `namedTitle` lifts the word limit for titles that carry a name from the disk.
@discardableResult
func assertBrief(
    _ finding: ScanFinding, kind: DiagnosticKind, namedTitle: Bool = false,
    file: StaticString = #filePath, line: UInt = #line
) -> DiagnosticBrief? {
    guard let brief = finding.brief else {
        XCTFail("no brief on \(finding.reason)", file: file, line: line)
        return nil
    }
    XCTAssertEqual(brief.kind, kind, file: file, line: line)
    XCTAssertFalse(brief.title.isEmpty, file: file, line: line)
    XCTAssertFalse(brief.title.hasSuffix("."), brief.title, file: file, line: line)
    if !namedTitle {
        XCTAssertLessThanOrEqual(brief.title.split(separator: " ").count, 6, brief.title, file: file, line: line)
    }
    if case .copyCommand(let command)? = finding.noteButton {
        XCTAssertFalse(command.contains("<"), command, file: file, line: line)
        XCTAssertFalse(command.isEmpty, file: file, line: line)
    }
    XCTAssertEqual(finding.category, .diagnostics, file: file, line: line)
    XCTAssertEqual(finding.riskLevel, .advanced, file: file, line: line)
    return brief
}
