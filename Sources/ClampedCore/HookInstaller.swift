import Foundation

/// Adds or removes Clamped's hooks in Claude Code's settings JSON. Pure: works on a dictionary.
/// Everything else in the file is left exactly as it was.
public enum HookInstaller {
    /// Event → hook timeout in seconds. PermissionRequest waits for a phone answer (approval timeout 600 s).
    public static let events: [(String, Int)] = [
        ("SessionStart", 10), ("UserPromptSubmit", 10), ("PreToolUse", 10), ("PostToolUse", 10),
        ("PostToolUseFailure", 10), ("PermissionRequest", 900), ("Notification", 10), ("Stop", 10),
        ("StopFailure", 10), ("SubagentStop", 10), ("PreCompact", 10), ("SessionEnd", 10),
    ]

    /// Marker used to recognise our own entries.
    public static func isOurs(_ command: String) -> Bool { command.contains("clamped") && command.hasSuffix(" hook") }

    public static func install(into settings: [String: Any], command: String) -> [String: Any] {
        var s = uninstall(from: settings)
        var hooks = s["hooks"] as? [String: Any] ?? [:]
        for (event, timeout) in events {
            var groups = hooks[event] as? [[String: Any]] ?? []
            groups.append(["hooks": [["type": "command", "command": command, "timeout": timeout]]])
            hooks[event] = groups
        }
        s["hooks"] = hooks
        return s
    }

    public static func uninstall(from settings: [String: Any]) -> [String: Any] {
        var s = settings
        guard var hooks = s["hooks"] as? [String: Any] else { return s }
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            var kept: [[String: Any]] = []
            for var g in groups {
                if let list = g["hooks"] as? [[String: Any]] {
                    let filtered = list.filter { !isOurs(($0["command"] as? String) ?? "") }
                    if filtered.isEmpty && !list.isEmpty { continue }
                    g["hooks"] = filtered
                }
                kept.append(g)
            }
            if kept.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = kept }
        }
        if hooks.isEmpty { s.removeValue(forKey: "hooks") } else { s["hooks"] = hooks }
        return s
    }

    public static func isInstalled(in settings: [String: Any]) -> Bool {
        guard let hooks = settings["hooks"] as? [String: Any],
              let groups = hooks["PermissionRequest"] as? [[String: Any]] else { return false }
        return groups.contains { g in ((g["hooks"] as? [[String: Any]]) ?? []).contains { isOurs(($0["command"] as? String) ?? "") } }
    }

    /// Other tools that also answer permission prompts (two answerers would race).
    public static func otherPermissionHooks(in settings: [String: Any]) -> [String] {
        guard let hooks = settings["hooks"] as? [String: Any],
              let groups = hooks["PermissionRequest"] as? [[String: Any]] else { return [] }
        return groups.flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
            .compactMap { $0["command"] as? String }.filter { !isOurs($0) }
    }
}
