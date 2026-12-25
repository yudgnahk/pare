import AppKit
import XCTest
import PareCore
@testable import PareApp

/// What the quit bar says and offers in every state, and which buttons a key can press.
final class ProcessQuitBarModelTests: XCTestCase {
    private typealias Model = ProcessQuitBarModel

    private func targets(_ names: [String]) -> [ProcessQuitRequest.Target] {
        names.enumerated().map { .init(id: ProcessID(pid: Int32($0.offset + 10), startMicros: 1), name: $0.element) }
    }

    private func request(
        _ names: [String], mb: UInt64 = 2_048, residentMB: UInt64 = 1_024, hasChildren: Bool = false
    ) -> ProcessQuitRequest {
        ProcessQuitRequest(
            targets: targets(names), memoryBytes: mb << 20, residentBytes: residentMB << 20, hasChildren: hasChildren
        )
    }

    private func result(_ entries: [(String, ProcessQuitProblem?)], freed: UInt64? = nil) -> ProcessQuitResult {
        let named = targets(entries.map { $0.0 })
        return ProcessQuitResult().adding(
            zip(named, entries).map { .init(target: $0, problem: $1.1) }, freedBytes: freed
        )
    }

    private func titles(_ model: Model) -> [String] { model.buttons.map(\.title) }

    // MARK: - States

    func testSelectedNamesTheTickedProcesses() {
        let model = Model(.selected(names: ["Xcode", "Figma"], memoryBytes: 2_048 << 20))
        XCTAssertEqual(model.title, "2 selected · \(ProcessFormat.memory(2_048 << 20))")
        XCTAssertEqual(model.amount, ProcessFormat.memory(2_048 << 20))
        XCTAssertEqual(model.names, "Xcode, Figma")
        XCTAssertEqual(titles(model), ["Clear", "Quit…"])
        XCTAssertTrue(model.buttons.allSatisfy(\.isEnabled))
    }

    func testFiveNamesThenACount() {
        let names = (1...7).map { "p\($0)" }
        XCTAssertEqual(Model(.selected(names: names, memoryBytes: 0)).names, "p1, p2, p3, p4, p5, and 2 more")
        let question = Model(.ask(request(names)))
        XCTAssertEqual(question.names, "p1, p2, p3, p4, p5, and 2 more")
        XCTAssertEqual(question.help, names.joined(separator: ", "), "the tooltip names them all")
    }

    func testTheQuestionNamesOneOrTwoInItsTitle() {
        let one = Model(.ask(request(["Xcode"])))
        XCTAssertEqual(one.title, "Quit Xcode?")
        XCTAssertNil(one.names)
        XCTAssertEqual(titles(one), ["Cancel", "Quit"])

        let two = Model(.ask(request(["Xcode", "Figma"])))
        XCTAssertEqual(two.title, "Quit Xcode and Figma?")
        XCTAssertEqual(titles(two), ["Cancel", "Quit 2"])

        let same = Model(.ask(request(["node", "node"])))
        XCTAssertEqual(same.title, "Quit 2 processes?")
        XCTAssertEqual(same.names, "node, node")

        let three = Model(.ask(request(["Xcode", "Figma", "Slack"])))
        XCTAssertEqual(three.title, "Quit 3 processes?")
        XCTAssertEqual(three.names, "Xcode, Figma, Slack")
        XCTAssertEqual(titles(three), ["Cancel", "Quit 3"])
    }

    func testEveryQuitQuestionWarnsAndSaysWhatIsInRAM() {
        let all = ProcessFormat.memory(2_048 << 20)
        let inRAM = ProcessFormat.memory(1_024 << 20)
        for names in [["Xcode"], ["Xcode", "Figma"], ["Xcode", "Figma", "Slack"]] {
            XCTAssertEqual(
                Model(.ask(request(names))).detail, "Unsaved work may be lost. Frees up to \(all), \(inRAM) of it in RAM now."
            )
        }
        XCTAssertEqual(
            Model(.ask(request(["Xcode"], residentMB: 3_000))).detail,
            "Unsaved work may be lost. Frees up to \(all), mostly in RAM now.",
            "resident memory counts shared pages, so it can pass the total"
        )
    }

    func testAParentSaysThatItsChildrenMayStop() {
        XCTAssertEqual(
            Model(.ask(request(["Xcode"], hasChildren: true))).help, "Xcode\nChild processes may stop too. Their memory is counted."
        )
        XCTAssertEqual(Model(.ask(request(["Xcode"]))).help, "Xcode")
    }

    func testForceQuitAsksInReviewTint() {
        let one = Model(.askForce(request(["Figma"])))
        XCTAssertEqual(one.title, "Figma didn't quit")
        XCTAssertEqual(one.detail, "Force quit loses its unsaved work.")
        XCTAssertEqual(one.tone, .review)
        XCTAssertEqual(titles(one), ["Cancel", "Force Quit"])

        let two = Model(.askForce(request(["Figma", "Slack"])))
        XCTAssertEqual(two.title, "2 didn't quit")
        XCTAssertEqual(two.names, "Figma, Slack")
        XCTAssertEqual(two.detail, "Force quit loses their unsaved work.")
    }

    func testQuittingOffersNothing() {
        let one = Model(.quitting(ProcessQuitProgress(targets: targets(["Figma"]), isForced: true)))
        XCTAssertEqual(one.title, "Force quitting Figma…")
        XCTAssertEqual(one.detail, "Waiting up to 2 seconds for it to close.")

        let two = Model(.quitting(ProcessQuitProgress(targets: targets(["Figma", "Slack"]), isForced: false)))
        XCTAssertEqual(two.title, "Quitting 2…")
        XCTAssertEqual(two.detail, "Waiting up to 5 seconds for them to close.")
        XCTAssertEqual(titles(two), ["Quitting"])
        XCTAssertFalse(two.buttons[0].isEnabled)
    }

    func testResultNamesWhatQuitAndTheFirstProblem() {
        let clean = Model(.result(result([("Xcode", nil)], freed: 1_024 << 20)))
        XCTAssertEqual(clean.title, "Quit Xcode · about \(ProcessFormat.memory(1_024 << 20)) freed")
        XCTAssertNil(clean.detail)
        XCTAssertEqual(clean.tone, .success)
        XCTAssertEqual(titles(clean), ["Done"])

        let mixed = Model(.result(result([("Xcode", nil), ("Figma", .stillRunning), ("Slack", .refusedByMacOS), ("Notes", .changed)])))
        XCTAssertEqual(mixed.title, "Quit Xcode")
        XCTAssertEqual(mixed.detail, "Figma is still running. 2 more.")
        XCTAssertEqual(mixed.tone, .warning)
        XCTAssertEqual(mixed.help, """
            Figma is still running.
            macOS refused to quit Slack.
            Notes changed while you decided. Check it again.
            Quit: Xcode
            """)

        XCTAssertEqual(Model(.result(result([("a", nil), ("b", nil), ("c", nil)]))).title, "Quit 3 processes")
    }

    func testNothingQuitNeverClaimsFreedMemory() {
        let model = Model(.result(result([("Slack", .stillRunning)], freed: 1_024 << 20)))
        XCTAssertEqual(model.title, "Nothing was quit")
        XCTAssertEqual(model.detail, "Slack is still running.")
    }

    func testWaitingForATaskSwitchesOnlyTheQuitButtonOff() {
        let waiting = "Waiting for “Upgrading 4 packages”."
        let states: [Model.State] = [
            .selected(names: ["Xcode"], memoryBytes: 1), .ask(request(["Xcode"])), .askForce(request(["Xcode"]))
        ]
        for state in states {
            let free = Model(state)
            let busy = Model(state, busyLabel: "Upgrading 4 packages")
            XCTAssertEqual(busy.note, waiting)
            XCTAssertEqual(busy.detail, free.detail, "the warning stays")
            XCTAssertEqual(busy.buttons.map(\.isEnabled), [true, false])
        }
    }

    // MARK: - Problems

    func testEveryOutcomeHasItsText() {
        let texts: [(ProcessQuitOutcome, String?)] = [
            (.signalled, nil),
            (.gone, nil),
            (.changed, "Slack changed while you decided. Check it again."),
            (.blocked(.runsPaseoAgents), "Slack: Paseo agents run under it."),
            (.notAskedFirst, "Slack was not asked to quit first."),
            (.failed(errno: EPERM), "macOS refused to quit Slack.")
        ]
        for (outcome, text) in texts {
            XCTAssertEqual(ProcessQuitProblem(outcome)?.text(for: "Slack"), text, "\(outcome)")
        }
        XCTAssertEqual(ProcessQuitProblem.stillRunning.text(for: "Slack"), "Slack is still running.")
    }

    func testALostTargetSaysWhy() {
        XCTAssertNil(ProcessQuitProblem(losing: .allowed))
        XCTAssertEqual(ProcessQuitProblem(losing: nil), .leftBefore)
        XCTAssertEqual(ProcessQuitProblem(losing: .viaPaseo(agentID: nil)), .blocked(.paseo))
        XCTAssertEqual(ProcessQuitProblem(losing: .blocked(.runsPare)), .blocked(.runsPare))
    }

    func testASurvivorOrAMissingOutcomeIsNeverReportedAsQuit() {
        let asked = targets(["Xcode", "Figma", "Slack"])
        let entries = ProcessQuitResult.entries(
            asked, outcomes: [asked[0].id: .signalled, asked[1].id: .signalled], survivors: [asked[1].id]
        )
        XCTAssertEqual(entries.map(\.problem), [nil, .stillRunning, .stillRunning])
    }

    func testAForceQuitUpdatesTheResultBeforeIt() {
        let asked = targets(["Xcode", "Figma", "Slack"])
        let first = ProcessQuitResult().adding(
            [.init(target: asked[0], problem: nil), .init(target: asked[1], problem: .stillRunning), .init(target: asked[2], problem: .changed)],
            freedBytes: 100
        )
        let second = first.adding([.init(target: asked[1], problem: nil)], freedBytes: 50)
        XCTAssertEqual(second.quitNames, ["Xcode", "Figma"])
        XCTAssertEqual(second.problems, ["Slack changed while you decided. Check it again."])
        XCTAssertEqual(second.freedBytes, 150)
        XCTAssertEqual(first.quitNames, ["Xcode"], "the earlier value is untouched")
    }

    func testFreedIsOnlyAMeasuredDrop() {
        XCTAssertEqual(ProcessQuitResult.freed(from: 300, to: 100), 200)
        XCTAssertNil(ProcessQuitResult.freed(from: 100, to: 100))
        XCTAssertNil(ProcessQuitResult.freed(from: 100, to: 300))
        XCTAssertNil(ProcessQuitResult.freed(from: nil, to: 100))
        XCTAssertNil(ProcessQuitResult.freed(from: 100, to: nil))
    }

    // MARK: - Keys

    func testADestructiveButtonNeverHasAKey() {
        let states: [Model.State] = [
            .selected(names: ["Xcode"], memoryBytes: 1), .ask(request(["Xcode"])), .ask(request(["a", "b", "c"])),
            .quitting(ProcessQuitProgress(targets: targets(["Xcode"]), isForced: false)),
            .askForce(request(["Xcode"])), .result(result([("Xcode", .stillRunning)]))
        ]
        for state in states {
            for busy in [nil, "Upgrading 4 packages"] {
                let model = Model(state, busyLabel: busy)
                for button in model.buttons where button.isDestructive {
                    XCTAssertEqual(button.keys, [], button.title)
                }
                if state.questionID != nil {
                    XCTAssertEqual(model.button(for: .returnKey)?.action, .cancel)
                    XCTAssertEqual(model.button(for: .escape)?.action, .cancel)
                    XCTAssertNil(model.button(for: .commandDelete))
                } else {
                    XCTAssertNil(model.button(for: .returnKey))
                }
            }
        }
        XCTAssertTrue(Model.Button(action: .quit, title: "").isDestructive)
        XCTAssertTrue(Model.Button(action: .forceQuit, title: "").isDestructive)
    }

    func testTheShortcutOnlyAsks() {
        let state = Model.State.selected(names: ["Xcode"], memoryBytes: 1)
        XCTAssertEqual(Model(state).button(for: .commandDelete)?.action, .ask)
        XCTAssertNil(Model(state, busyLabel: "Upgrading 4 packages").button(for: .commandDelete))
    }

    func testOnlyTheSecondClickOfADoubleClickIsDropped() throws {
        func click(_ type: NSEvent.EventType, count: Int) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: count, pressure: 1
            ))
        }
        XCTAssertFalse(ProcessQuitBarStyle.isRepeatedClick(nil))
        XCTAssertFalse(ProcessQuitBarStyle.isRepeatedClick(try click(.leftMouseUp, count: 1)))
        XCTAssertTrue(ProcessQuitBarStyle.isRepeatedClick(try click(.leftMouseUp, count: 2)))
        XCTAssertFalse(ProcessQuitBarStyle.isRepeatedClick(try click(.mouseMoved, count: 0)))
    }

    // MARK: - VoiceOver

    func testTheQuestionIsAnnouncedWithItsWarningAndDefault() {
        let question = request(["Xcode", "Figma", "Slack"])
        XCTAssertEqual(
            Model.State.ask(question).announcement?.text,
            "Quit 3 processes? Xcode, Figma, Slack. \(Model(.ask(question)).detail ?? "") Cancel is the default."
        )
        XCTAssertEqual(
            Model.State.askForce(request(["Figma"])).announcement?.text,
            "Figma didn't quit. Force quit loses its unsaved work. Cancel is the default."
        )
        XCTAssertEqual(
            Model.State.result(result([("Xcode", nil), ("Figma", .stillRunning)])).announcement?.text,
            "Quit Xcode. Figma is still running."
        )
        XCTAssertNil(Model.State.selected(names: ["Xcode"], memoryBytes: 1).announcement)
        XCTAssertNil(Model.State.quitting(ProcessQuitProgress(targets: targets(["Xcode"]), isForced: false)).announcement)
    }

    // MARK: - A click elsewhere

    @MainActor
    func testAClickIsPlacedByTheQuestionThenThePage() {
        let page = NSRect(x: 200, y: 0, width: 800, height: 600)
        let question = NSRect(x: 220, y: 20, width: 760, height: 60)
        func place(_ x: CGFloat, _ y: CGFloat, question: NSRect?) -> OutsideClickArea.Place {
            OutsideClickArea.place(of: NSPoint(x: x, y: y), page: page, question: question)
        }
        XCTAssertEqual(place(900, 40, question: question), .question)
        XCTAssertEqual(place(500, 300, question: question), .page)
        XCTAssertEqual(place(100, 300, question: question), .elsewhere, "the sidebar still works")
        XCTAssertEqual(place(900, 40, question: nil), .page)
    }
}
