import XCTest
@testable import PareApp

/// The phase table of the task screen: who answers Esc and Return.
final class TaskKeyPlanTests: XCTestCase {

    private func primary(isDestructive: Bool, isEnabled: Bool = true) -> TaskAction {
        TaskAction(title: "Go", isDestructive: isDestructive, isEnabled: isEnabled, run: {})
    }

    private func plan(
        _ phase: TaskPhase, primary: TaskAction? = nil, hasQuestion: Bool = false, contentClaimsKeys: Bool = false
    ) -> TaskKeyPlan {
        TaskKeyPlan.plan(phase: phase, primary: primary, hasQuestion: hasQuestion, contentClaimsKeys: contentClaimsKeys)
    }

    func testReviewEscCancels() {
        XCTAssertEqual(plan(.review, primary: primary(isDestructive: true)).escape, .leave)
    }

    func testDestructivePrimaryNeverGetsReturn() {
        XCTAssertEqual(plan(.review, primary: primary(isDestructive: true)).enter, .nothing)
    }

    func testReturnGoesToAnEnabledHarmlessPrimaryOnly() {
        XCTAssertEqual(plan(.review, primary: primary(isDestructive: false)).enter, .primary)
        XCTAssertEqual(plan(.review, primary: primary(isDestructive: false, isEnabled: false)).enter, .nothing)
        XCTAssertEqual(plan(.review).enter, .nothing)
    }

    func testProgressGivesNeitherKeyToTheTask() {
        let keys = plan(.progress, primary: primary(isDestructive: false))
        XCTAssertEqual(keys, TaskKeyPlan(escape: .nothing, enter: .nothing))
    }

    func testResultLeavesOnBothKeys() {
        XCTAssertEqual(plan(.result), TaskKeyPlan(escape: .leave, enter: .leave))
    }

    func testOpenQuestionTakesBothKeysInEveryPhase() {
        for phase in [TaskPhase.review, .progress, .result] {
            let keys = plan(phase, primary: primary(isDestructive: false), hasQuestion: true, contentClaimsKeys: true)
            XCTAssertEqual(keys, TaskKeyPlan(escape: .safeAnswer, enter: .safeAnswer), "\(phase)")
        }
    }

    func testArmedConfirmTakesBothKeysFromTheFrame() {
        for phase in [TaskPhase.review, .progress, .result] {
            let keys = plan(phase, primary: primary(isDestructive: false), contentClaimsKeys: true)
            XCTAssertEqual(keys, TaskKeyPlan(escape: .content, enter: .content), "\(phase)")
        }
    }
}
