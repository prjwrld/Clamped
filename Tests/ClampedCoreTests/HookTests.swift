import XCTest
@testable import ClampedCore

func hookJSON(_ event: String, session: String = "s1", tool: String? = nil, input: [String: Any]? = nil,
              extra: [String: Any] = [:]) -> Data {
    var o: [String: Any] = ["hook_event_name": event, "session_id": session, "cwd": "/Users/me/code/myapp"]
    if let tool { o["tool_name"] = tool }
    if let input { o["tool_input"] = input }
    for (k, v) in extra { o[k] = v }
    return try! JSONSerialization.data(withJSONObject: o)
}

final class HookEventTests: XCTestCase {
    func testParsesBashPermission() throws {
        let e = try HookEvent.parse(hookJSON("PermissionRequest", tool: "Bash", input: ["command": "npm test"]))
        XCTAssertEqual(e.kind, .permissionRequest)
        XCTAssertEqual(e.project, "myapp")
        XCTAssertEqual(e.toolSummary, "npm test")
    }
    func testRejectsBadInput() {
        XCTAssertThrowsError(try HookEvent.parse(Data("[1]".utf8)))
        XCTAssertThrowsError(try HookEvent.parse(Data("{\"session_id\":\"x\"}".utf8)))
        XCTAssertThrowsError(try HookEvent.parse(hookJSON("NoSuchEvent")))
        XCTAssertThrowsError(try HookEvent.parse(hookJSON("Stop", session: "")))
    }
    func testLongSummaryIsCut() throws {
        let e = try HookEvent.parse(hookJSON("PreToolUse", tool: "Bash", input: ["command": String(repeating: "x", count: 1000)]))
        XCTAssertEqual(e.toolSummary?.count, 301)
    }
    func testQuestionSummary() throws {
        let e = try HookEvent.parse(hookJSON("PreToolUse", tool: "AskUserQuestion", input: ["questions": [["question": "Which DB?"]]]))
        XCTAssertEqual(e.toolSummary, "Which DB?")
    }
}

final class HookReplyTests: XCTestCase {
    func obj(_ s: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any] }

    /// Shape must match Claude Code's PermissionRequest output schema exactly.
    func testAllowShape() {
        let o = obj(HookReply.permission(allow: true))
        let h = o["hookSpecificOutput"] as! [String: Any]
        XCTAssertEqual(h["hookEventName"] as? String, "PermissionRequest")
        XCTAssertEqual((h["decision"] as! [String: Any])["behavior"] as? String, "allow")
        XCTAssertNil((h["decision"] as! [String: Any])["message"])
    }
    func testDenyHasMessage() {
        let d = (obj(HookReply.permission(allow: false))["hookSpecificOutput"] as! [String: Any])["decision"] as! [String: Any]
        XCTAssertEqual(d["behavior"] as? String, "deny")
        XCTAssertNotNil(d["message"] as? String)
    }
}

final class HookInstallerTests: XCTestCase {
    let cmd = "/Users/me/.clamped/bin/clamped hook"

    func testInstallKeepsEverythingElse() {
        let before: [String: Any] = ["model": "opus", "hooks": ["Stop": [["hooks": [["type": "command", "command": "say done"]]]]]]
        let after = HookInstaller.install(into: before, command: cmd)
        XCTAssertEqual(after["model"] as? String, "opus")
        let stop = (after["hooks"] as! [String: Any])["Stop"] as! [[String: Any]]
        XCTAssertEqual(stop.count, 2, "user's own Stop hook must stay")
        XCTAssertTrue(HookInstaller.isInstalled(in: after))
    }
    func testInstallTwiceIsIdempotent() {
        let once = HookInstaller.install(into: [:], command: cmd)
        let twice = HookInstaller.install(into: once, command: cmd)
        let perm = (twice["hooks"] as! [String: Any])["PermissionRequest"] as! [[String: Any]]
        XCTAssertEqual(perm.count, 1)
        let h = (perm[0]["hooks"] as! [[String: Any]])[0]
        XCTAssertEqual(h["timeout"] as? Int, 900)
    }
    func testUninstallRemovesOnlyOurs() {
        let before: [String: Any] = ["hooks": ["Stop": [["hooks": [["type": "command", "command": "say done"]]]]]]
        let after = HookInstaller.uninstall(from: HookInstaller.install(into: before, command: cmd))
        let hooks = after["hooks"] as! [String: Any]
        XCTAssertEqual(Array(hooks.keys), ["Stop"])
        XCTAssertFalse(HookInstaller.isInstalled(in: after))
    }
    func testUninstallEmptyRemovesHooksKey() {
        XCTAssertNil(HookInstaller.uninstall(from: HookInstaller.install(into: [:], command: cmd))["hooks"])
    }
    func testSpotsOtherPermissionAnswerers() {
        let s: [String: Any] = ["hooks": ["PermissionRequest": [["hooks": [["type": "command", "command": "/x/.latte/bin/latte hook --agent claude"]]]]]]
        XCTAssertEqual(HookInstaller.otherPermissionHooks(in: HookInstaller.install(into: s, command: cmd)).count, 1)
    }
}

final class MessagesTests: XCTestCase {
    func testDuration() {
        XCTAssertEqual(Messages.duration(20), "under a minute")
        XCTAssertEqual(Messages.duration(12 * 60), "12 min")
        XCTAssertEqual(Messages.duration(125 * 60), "2 h 5 min")
    }
    func testStatusReply() {
        let t0 = Date(timeIntervalSince1970: 5_000_000)
        var r = Run(sessionID: "a", project: "Secret Santa", cwd: nil, status: .working, statusSince: t0, startedAt: t0, lastEventAt: t0)
        r.workingSeconds = 14 * 60; r.edits = 6
        let s = StatusSnapshot(enabled: true, headline: "", batteryPercent: 43, onBattery: false, lidClosed: true, thermal: .nominal,
                               away: true, helperAvailable: true, preventIdleSleep: true, holdLid: true, reasons: [], runs: [r],
                               pendingApprovals: 0, phoneConfigured: true, lidClosedOnBattery: false)
        let m = Messages.progress(s, now: t0)
        XCTAssertEqual(m.title, "Clamped: 1 session working")
        XCTAssertTrue(m.body.contains("• Secret Santa: working · 14 min · 6 edits"))
        XCTAssertTrue(m.body.contains("battery 43% charging"))
        XCTAssertTrue(Messages.isStatusCommand(" Status "))
        XCTAssertFalse(Messages.isStatusCommand("Hey, can u read this ?"))
        XCTAssertTrue(Messages.isSleepCommand("Sleep"))
        XCTAssertFalse(Messages.isSleepCommand("don't sleep"))
    }

    func testSettingsDecodeOldFileWithMissingKeys() throws {
        let s = try JSONDecoder().decode(Settings.self, from: Data("{\"batteryFloorPercent\": 40}".utf8))
        XCTAssertEqual(s.batteryFloorPercent, 40)
        XCTAssertEqual(s.bagLimitSeconds, 7200)
        XCTAssertFalse(s.lidClosedOnBattery)
    }
}
