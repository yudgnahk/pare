import Foundation
import XCTest

/// Pare asks on the page. A modal would cover the task it is about and stop the rest of the app.
final class NoModalPresentationsTests: XCTestCase {

    private static let banned = [
        ".sheet(", ".alert(", ".confirmationDialog(", ".popover(", ".fullScreenCover(", "NSAlert(", "runModal(",
        "beginSheet(", "beginSheetModal(",
    ]
    /// System file panels only, and only `runModal(`; anything else in these files still fails.
    private static let panelFiles: Set<String> = ["FolderPicker.swift", "HistoryView.swift", "DiagnosticsExportCommands.swift"]

    private struct Hit: Equatable {
        let line: Int
        let call: String
    }

    // MARK: - The app

    func testNoViewOpensAModal() throws {
        let files = try sourceFiles()
        var found: [String] = []
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8)
            let name = file.lastPathComponent
            found += Self.hits(in: code).filter { !Self.isAllowed($0, in: name, code: code) }
                .map { "\(name):\($0.line) uses \($0.call)" }
        }
        XCTAssertEqual(found, [], "Use a task screen, a sub-page, InlineConfirm, InlineQuestionCard or a ShellNotice")
    }

    func testEveryAllowedFileStillShowsAPanel() throws {
        let files = try sourceFiles().filter { Self.panelFiles.contains($0.lastPathComponent) }
        XCTAssertEqual(Set(files.map(\.lastPathComponent)), Self.panelFiles)
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8)
            XCTAssertTrue(Self.hits(in: code).contains { $0.call == "runModal(" }, "\(file.lastPathComponent) can leave the list")
        }
    }

    // MARK: - The search itself

    func testTheSearchFindsCallsAndIgnoresComments() {
        let code = """
        // .sheet(isPresented: $a)
        view.sheet(isPresented: $a)
        /* NSAlert()
           /* nested */ .alert("x")
        */ let panel = NSAlert() // .popover(
        let link = "https://example.com"; view.popover (isPresented: $b)
        view
            .confirmationDialog("Sure?")
        scale.sheetTitle; showSheet(1)
        """
        XCTAssertEqual(Self.hits(in: code), [
            Hit(line: 2, call: ".sheet("), Hit(line: 5, call: "NSAlert("), Hit(line: 6, call: ".popover("),
            Hit(line: 8, call: ".confirmationDialog("),
        ])
    }

    func testOnlyAFilePanelMayRunModally() {
        let run = Hit(line: 1, call: "runModal(")
        XCTAssertTrue(Self.isAllowed(run, in: "HistoryView.swift", code: "NSSavePanel()"))
        XCTAssertFalse(Self.isAllowed(run, in: "HistoryView.swift", code: "NSAlert()"))
        XCTAssertFalse(Self.isAllowed(run, in: "PareApp.swift", code: "NSOpenPanel()"))
        XCTAssertFalse(Self.isAllowed(Hit(line: 1, call: ".sheet("), in: "HistoryView.swift", code: "NSSavePanel()"))
    }

    // MARK: - Helpers

    /// Skipped, never passed, where the sources did not come along with the tests.
    private func sourceFiles() throws -> [URL] {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/PareApp")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw XCTSkip("No sources at \(folder.path)")
        }
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let files = all.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100, "The folder was not read")
        return files.sorted { $0.path < $1.path }
    }

    private static func isAllowed(_ hit: Hit, in file: String, code: String) -> Bool {
        hit.call == "runModal(" && panelFiles.contains(file)
            && (code.contains("NSSavePanel()") || code.contains("NSOpenPanel()"))
    }

    private static func hits(in code: String) -> [Hit] {
        withoutComments(code).components(separatedBy: "\n").enumerated().flatMap { index, line in
            // `.sheet (` compiles too.
            let packed = line.replacingOccurrences(of: " (", with: "(")
            return banned.filter { packed.contains($0) }.map { Hit(line: index + 1, call: $0) }
        }
    }

    /// Keeps the line breaks, so the line numbers stay right. `//` in a one-line string is text.
    private static func withoutComments(_ code: String) -> String {
        let text = Array(code)
        var kept: [Character] = []
        var depth = 0, index = 0
        var inString = false, inLineComment = false
        while index < text.count {
            let character = text[index]
            let pair = index + 1 < text.count ? String([character, text[index + 1]]) : String(character)
            var step = 1
            if character == "\n" {
                (inString, inLineComment) = (false, false)
                kept.append(character)
            } else if inLineComment {
                step = 1
            } else if inString {
                if pair == "\\\n" { step = 1 } else if character == "\\" { step = 2 } else if character == "\"" { inString = false }
                kept.append(contentsOf: text[index..<min(index + step, text.count)])
            } else if pair == "/*" {
                (depth, step) = (depth + 1, 2)
            } else if depth > 0 {
                if pair == "*/" { (depth, step) = (depth - 1, 2) }
            } else if pair == "//" {
                inLineComment = true
            } else {
                if character == "\"" { inString = true }
                kept.append(character)
            }
            index += step
        }
        return String(kept)
    }
}
