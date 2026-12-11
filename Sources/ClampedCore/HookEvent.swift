import Foundation

/// One Claude Code hook call, parsed from the JSON Claude writes to the hook's stdin.
public struct HookEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case sessionStart = "SessionStart", userPromptSubmit = "UserPromptSubmit"
        case preToolUse = "PreToolUse", postToolUse = "PostToolUse", postToolUseFailure = "PostToolUseFailure"
        case permissionRequest = "PermissionRequest", notification = "Notification"
        case stop = "Stop", stopFailure = "StopFailure", subagentStop = "SubagentStop"
        case preCompact = "PreCompact", sessionEnd = "SessionEnd"
    }

    public var kind: Kind
    public var sessionID: String
    public var cwd: String?
    public var toolName: String?
    /// Short human summary of what the tool will do (command, file path…). Never logged.
    public var toolSummary: String?
    public var notificationType: String?
    public var message: String?

    public var project: String {
        guard let cwd, !cwd.isEmpty else { return "Claude" }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }

    public enum ParseError: Error, Equatable { case notJSONObject, missingEventName, unknownEvent(String), missingSession }

    public static func parse(_ data: Data) throws -> HookEvent {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ParseError.notJSONObject }
        guard let name = obj["hook_event_name"] as? String else { throw ParseError.missingEventName }
        guard let kind = Kind(rawValue: name) else { throw ParseError.unknownEvent(name) }
        guard let session = obj["session_id"] as? String, !session.isEmpty else { throw ParseError.missingSession }
        let tool = obj["tool_name"] as? String
        return HookEvent(kind: kind, sessionID: session, cwd: obj["cwd"] as? String, toolName: tool,
                         toolSummary: summarize(tool: tool, input: obj["tool_input"]),
                         notificationType: obj["notification_type"] as? String,
                         message: obj["message"] as? String)
    }

    static func summarize(tool: String?, input: Any?) -> String? {
        guard let input = input as? [String: Any] else { return nil }
        let text: String?
        switch tool {
        case "Bash": text = input["command"] as? String
        case "Write", "Edit", "MultiEdit", "Read", "NotebookEdit": text = (input["file_path"] ?? input["notebook_path"]) as? String
        case "WebFetch": text = input["url"] as? String
        case "AskUserQuestion":
            let qs = input["questions"] as? [[String: Any]]
            text = qs?.compactMap { $0["question"] as? String }.joined(separator: " / ")
        default:
            if let d = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]) {
                text = String(decoding: d, as: UTF8.self)
            } else { text = nil }
        }
        guard let t = text else { return nil }
        return t.count > 300 ? String(t.prefix(300)) + "…" : t
    }

    /// Tools that change files; counted as "edits".
    public static let editTools: Set<String> = ["Write", "Edit", "MultiEdit", "NotebookEdit"]
}
