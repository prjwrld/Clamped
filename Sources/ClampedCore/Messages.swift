import Foundation

/// Phone message text, kept in one place so it is easy to read and test.
public struct PhoneMessage: Equatable, Sendable {
    public var title: String
    public var body: String
    public var priority: Int     // ntfy: 1 min … 5 max
    public var tags: [String]    // ntfy turns some tags into emoji
}

public enum Messages {
    public static func duration(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        if m < 1 { return "under a minute" }
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h \(m % 60) min"
    }

    public static func finished(project: String, turnSeconds: Double, edits: Int) -> PhoneMessage {
        PhoneMessage(title: "\(project): done",
                     body: "Claude finished after \(duration(turnSeconds)) · \(edits) edit\(edits == 1 ? "" : "s") so far.",
                     priority: 3, tags: ["white_check_mark"])
    }

    public static func permission(project: String, tool: String?, summary: String?) -> PhoneMessage {
        var body = "Claude wants to use \(tool ?? "a tool")"
        if let s = summary, !s.isEmpty { body += ":\n\(s)" }
        return PhoneMessage(title: "\(project): needs your OK", body: body, priority: 4, tags: ["raising_hand"])
    }

    public static func question(project: String, summary: String?) -> PhoneMessage {
        PhoneMessage(title: "\(project): Claude is asking you something",
                     body: (summary.map { "\($0)\n\n" } ?? "") + "Answer at the Mac. The Mac stays awake for a few minutes.",
                     priority: 4, tags: ["question"])
    }

    /// Replaces an approval alert once it's settled, so its buttons disappear.
    public static func answered(_ original: PhoneMessage, allow: Bool) -> PhoneMessage {
        PhoneMessage(title: allow ? "Approved: \(original.title.replacingOccurrences(of: ": needs your OK", with: ""))"
                                  : "Denied: \(original.title.replacingOccurrences(of: ": needs your OK", with: ""))",
                     body: original.body, priority: 2, tags: [allow ? "white_check_mark" : "no_entry"])
    }

    /// The session moved on (you answered at the Mac, or it ended) before the phone was tapped.
    public static func movedOn(_ original: PhoneMessage) -> PhoneMessage {
        PhoneMessage(title: "Handled: \(original.title.replacingOccurrences(of: ": needs your OK", with: ""))",
                     body: "Answered at the Mac or the session ended.\n\n\(original.body)", priority: 2, tags: ["heavy_check_mark"])
    }

    public static func expired(_ original: PhoneMessage) -> PhoneMessage {
        PhoneMessage(title: "Expired: \(original.title.replacingOccurrences(of: ": needs your OK", with: ""))",
                     body: "No answer in time. The question is waiting at the Mac.\n\n\(original.body)",
                     priority: 2, tags: ["hourglass"])
    }

    public static func sleeping(_ reason: SleepReason) -> PhoneMessage {
        let critical = reason != .workDone && reason != .user && reason != .unanswered
        return PhoneMessage(title: "Mac going to sleep", body: "Reason: \(reason.rawValue).",
                            priority: critical ? 5 : 3, tags: [critical ? "warning" : "zzz"])
    }

    public static func isSleepCommand(_ cmd: String) -> Bool {
        ["sleep", "sleep now", "sleepnow", "zzz"].contains(cmd.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public static func isStatusCommand(_ cmd: String) -> Bool {
        ["status", "progress", "update", "?", "s"].contains(cmd.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Reply to "status" from the phone: what each recent Claude session is doing, and how the Mac is.
    public static func progress(_ s: StatusSnapshot, now: Date = Date()) -> PhoneMessage {
        let active = s.runs.filter { $0.status == .working || $0.status == .waiting }
        let recent = s.runs.filter { ($0.status == .idle || $0.status == .ended) && now.timeIntervalSince($0.lastEventAt) < 3 * 3600 }
        var lines: [String] = []
        for r in (active + recent).prefix(6) {
            let state: String
            switch r.status {
            case .working: state = "working"
            case .waiting: state = "needs you"
            case .idle: state = "finished \(duration(now.timeIntervalSince(r.lastEventAt))) ago"
            case .ended: state = "closed"
            }
            lines.append("• \(r.project): \(state) · \(duration(r.workedSeconds(now: now))) · \(r.edits) edit\(r.edits == 1 ? "" : "s")")
        }
        if lines.isEmpty { lines.append("No Claude sessions in the last few hours.") }
        let battery = s.batteryPercent.map { "\($0)%\(s.onBattery ? "" : " charging")" } ?? "on power"
        lines.append("")
        lines.append("Mac: \(s.preventIdleSleep ? "awake" : "can sleep") · battery \(battery) · \(s.thermal) · lid \(s.lidClosed ? "closed" : "open")")
        if let trip = s.reasons.first(where: { $0.hasPrefix("stopped:") }) { lines.append(trip) }
        let title = active.isEmpty ? "Clamped: nothing running"
            : "Clamped: \(active.count) session\(active.count == 1 ? "" : "s") \(active.contains { $0.status == .waiting } ? "need you" : "working")"
        return PhoneMessage(title: title, body: lines.joined(separator: "\n"), priority: 3, tags: ["bar_chart"])
    }

    public static func help(unknown: Bool) -> PhoneMessage {
        PhoneMessage(title: "Clamped",
                     body: (unknown ? "I can't chat with Claude yet. " : "")
                        + "Send \"status\" to see progress, or \"sleep\" to put the Mac to sleep now (Claude pauses until you're back). When Claude needs your OK while you're away, Approve/Deny buttons appear here.",
                     priority: 2, tags: ["information_source"])
    }

    public static func test() -> PhoneMessage {
        PhoneMessage(title: "Clamped test", body: "Alerts reach your phone.", priority: 3, tags: ["tada"])
    }
}
