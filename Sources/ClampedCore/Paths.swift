import Foundation

/// Where Clamped keeps its files. `CLAMPED_HOME` overrides the folder (used by tests).
public enum Paths {
    public static var home: URL {
        if let o = ProcessInfo.processInfo.environment["CLAMPED_HOME"], !o.isEmpty { return URL(fileURLWithPath: o) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Clamped")
    }
    public static var config: URL { home.appendingPathComponent("config.json") }
    public static var socket: String { home.appendingPathComponent("clampedd.sock").path }
    public static var claudeSettings: URL {
        if let o = ProcessInfo.processInfo.environment["CLAMPED_CLAUDE_SETTINGS"], !o.isEmpty { return URL(fileURLWithPath: o) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }

    public static func ensureHome() {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
    }

    public static func loadSettings() -> Settings {
        guard let d = try? Data(contentsOf: config), let s = try? JSONDecoder().decode(Settings.self, from: d) else { return Settings() }
        return s
    }

    public static func saveSettings(_ s: Settings) throws {
        ensureHome()
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(s).write(to: config, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
    }
}
