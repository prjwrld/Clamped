import Foundation

/// What a PermissionRequest hook prints so Claude Code applies a phone answer.
/// Shape checked against Claude Code 2.1.322's own hook-output schema:
/// hookSpecificOutput { hookEventName: "PermissionRequest",
///   decision: { behavior: "allow" } | { behavior: "deny", message?, interrupt? } }
public enum HookReply {
    public static func permission(allow: Bool, message: String? = nil) -> String {
        var decision: [String: Any] = ["behavior": allow ? "allow" : "deny"]
        if !allow { decision["message"] = message ?? "Denied from your phone via Clamped." }
        let obj: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
