import XCTest
@testable import ClampedCore

final class RunTrackerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 3_000_000)
    func ev(_ name: String, tool: String? = nil, extra: [String: Any] = [:]) -> HookEvent {
        try! HookEvent.parse(hookJSON(name, tool: tool, input: tool == nil ? nil : [:], extra: extra))
    }

    func testPromptToolsAndStop() {
        let t = RunTracker()
        t.apply(ev("SessionStart"), now: t0)
        t.apply(ev("UserPromptSubmit"), now: t0)
        t.apply(ev("PreToolUse", tool: "Edit"), now: t0.addingTimeInterval(5))
        XCTAssertTrue(t.runs["s1"]!.toolInFlight)
        t.apply(ev("PostToolUse", tool: "Edit"), now: t0.addingTimeInterval(6))
        t.apply(ev("PreToolUse", tool: "Bash"), now: t0.addingTimeInterval(7))
        t.apply(ev("PostToolUse", tool: "Bash"), now: t0.addingTimeInterval(8))
        let r = t.runs["s1"]!
        XCTAssertEqual(r.status, .working); XCTAssertEqual(r.toolCount, 2); XCTAssertEqual(r.edits, 1)
        let f = t.apply(ev("Stop"), now: t0.addingTimeInterval(300))
        XCTAssertEqual(f?.turnSeconds, 300)
        XCTAssertEqual(t.runs["s1"]!.status, .idle)
        XCTAssertEqual(t.runs["s1"]!.workingSeconds, 300)
        XCTAssertEqual(t.runs["s1"]!.turnsCompleted, 1)
    }

    func testWorkingRunKeepsMacAwakeUntilStale() {
        let t = RunTracker(); let s = Settings()
        t.apply(ev("UserPromptSubmit"), now: t0)
        XCTAssertEqual(t.activity(now: t0.addingTimeInterval(1199), settings: s).working.count, 1)
        XCTAssertEqual(t.activity(now: t0.addingTimeInterval(1200), settings: s).working.count, 0)
    }

    func testToolInFlightGetsLongerStaleLimit() {
        let t = RunTracker(); let s = Settings()
        t.apply(ev("PreToolUse", tool: "Bash"), now: t0)
        XCTAssertEqual(t.activity(now: t0.addingTimeInterval(3600), settings: s).working.count, 1)
        XCTAssertEqual(t.activity(now: t0.addingTimeInterval(7200), settings: s).working.count, 0)
    }

    func testPermissionWaitsOnlyFiveMinutes() {
        let t = RunTracker(); let s = Settings()
        t.apply(ev("UserPromptSubmit"), now: t0)
        t.apply(ev("PermissionRequest", tool: "Bash"), now: t0.addingTimeInterval(10))
        XCTAssertEqual(t.activity(now: t0.addingTimeInterval(309), settings: s).waiting.count, 1)
        XCTAssertEqual(t.activity(now: t0.addingTimeInterval(310), settings: s).waiting.count, 0)
        t.markAnswered(session: "s1", now: t0.addingTimeInterval(400))
        XCTAssertEqual(t.runs["s1"]!.status, .working)
    }

    func testWorkedTimeCountsTheCurrentStretch() {
        let t = RunTracker()
        t.apply(ev("UserPromptSubmit"), now: t0)
        XCTAssertEqual(t.runs["s1"]!.workedSeconds(now: t0.addingTimeInterval(14 * 60)), 14 * 60)
    }

    func testApprovalOnPhoneKeepsWaitingPastTheGrace() {
        let t = RunTracker(); let s = Settings()
        t.apply(ev("PermissionRequest", tool: "Bash"), now: t0)
        let later = t0.addingTimeInterval(400)          // past the 5 min grace, inside the 10 min phone timeout
        XCTAssertEqual(t.activity(now: later, settings: s).unanswered.count, 1)
        XCTAssertEqual(t.activity(now: later, settings: s, onPhone: ["s1"]).waiting.count, 1)
    }

    func testIdlePromptNotificationMeansIdle() {
        let t = RunTracker()
        t.apply(ev("UserPromptSubmit"), now: t0)
        t.apply(ev("Notification", extra: ["notification_type": "idle_prompt"]), now: t0.addingTimeInterval(60))
        XCTAssertEqual(t.runs["s1"]!.status, .idle)
    }

    func testFailedToolIsNotAnEdit() {
        let t = RunTracker()
        t.apply(ev("PreToolUse", tool: "Write"), now: t0)
        t.apply(ev("PostToolUseFailure", tool: "Write"), now: t0)
        XCTAssertEqual(t.runs["s1"]!.edits, 0)
    }
}
