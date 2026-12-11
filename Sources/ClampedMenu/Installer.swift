import Foundation
import AppKit
import ServiceManagement
import ClampedCore
import ClampedSystem
import ClampedSafety

/// Puts Clamped's parts in place, from inside the app. Same layout as scripts/install.sh, so either works:
///   ~/.clamped/bin/clamped           CLI, hook and background service (Claude's hooks point here)
///   ~/.clamped/bin/clamped-helper    copied to /Library/PrivilegedHelperTools by the admin step
enum Installer {
    enum Failure: Error, LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let binDir = home.appendingPathComponent(".clamped/bin")
    static var cli: URL { binDir.appendingPathComponent("clamped") }
    static var bundledPrograms: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers") }
    static var isRunningFromBundle: Bool {
        FileManager.default.fileExists(atPath: bundledPrograms.appendingPathComponent("clamped").path)
    }
    static var agentPlist: URL { home.appendingPathComponent("Library/LaunchAgents/dev.clamped.daemon.plist") }
    static var logFolder: URL { home.appendingPathComponent("Library/Logs/Clamped") }

    // MARK: what's done already (quick file checks, safe to call at launch)

    static var serviceInstalled: Bool {
        FileManager.default.fileExists(atPath: cli.path) && FileManager.default.fileExists(atPath: agentPlist.path)
    }
    static var claudeSettings: [String: Any] {
        guard let d = try? Data(contentsOf: Paths.claudeSettings),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }
    static var hooksConnected: Bool { HookInstaller.isInstalled(in: claudeSettings) }
    static var otherAnswerers: [String] { HookInstaller.otherPermissionHooks(in: claudeSettings) }
    static var latteCLI: URL? {
        let u = home.appendingPathComponent(".latte/bin/latte")
        return FileManager.default.isExecutableFile(atPath: u.path) ? u : nil
    }
    static var isFullySetUp: Bool { serviceInstalled && hooksConnected && HelperClient.isInstalled }

    // MARK: steps

    /// Copies the programs out of the app (so the app can be moved or updated freely) and starts the service.
    static func installService() throws {
        try copyPrograms()
        try runCLI(["service", "install"])
    }

    static func connectClaude() throws {
        guard FileManager.default.fileExists(atPath: cli.path) else { throw Failure.message("Install the background service first.") }
        try runCLI(["install-hooks"])
    }

    static func disconnectClaude() throws { try runCLI(["uninstall-hooks"]) }

    static func disconnectLatte() throws {
        guard let latte = latteCLI else { return }
        let r = Shell.run(latte.path, ["uninstall", "claude"])
        if r.status != 0 { throw Failure.message(r.output) }
    }

    /// Asks for the admin password (macOS's own dialog) and installs the lid helper.
    @MainActor
    static func installHelper() throws {
        if !FileManager.default.fileExists(atPath: binDir.appendingPathComponent("clamped-helper").path) { try copyPrograms() }
        guard let script = Bundle.main.url(forResource: "install-helper", withExtension: "sh") else {
            throw Failure.message("install-helper.sh is missing from the app.")
        }
        let helper = binDir.appendingPathComponent("clamped-helper").path
        try runAsAdmin("/bin/bash \(q(script.path)) \(getuid()) \(q(helper))",
                       prompt: "Clamped needs your password once so your Mac can keep working with the lid closed.")
    }

    /// Removes everything Clamped added. Your settings file is kept unless `forgetSettings`.
    @MainActor
    static func uninstallEverything(forgetSettings: Bool) throws {
        if FileManager.default.fileExists(atPath: cli.path) {
            Shell.run(cli.path, ["uninstall-hooks"])
            Shell.run(cli.path, ["service", "uninstall"])
        }
        if HelperClient.isInstalled, let script = Bundle.main.url(forResource: "uninstall-helper", withExtension: "sh") {
            try runAsAdmin("/bin/bash \(q(script.path))", prompt: "Clamped needs your password to remove its lid helper.")
        }
        try? FileManager.default.removeItem(at: home.appendingPathComponent(".clamped"))
        if forgetSettings { try? FileManager.default.removeItem(at: Paths.home) }
        try? SMAppService.mainApp.unregister()
    }

    /// After the app is updated, refresh the copied programs and restart the service. Returns true if it did.
    static func syncIfOutdated() -> Bool {
        guard isRunningFromBundle, serviceInstalled else { return false }
        let installed = Shell.run(cli.path, ["version"])
        if installed.status == 0, installed.output.trimmingCharacters(in: .whitespacesAndNewlines) == ClampedVersion.current { return false }
        do { try copyPrograms(); try runCLI(["service", "install"]) } catch { return false }
        return true
    }

    // MARK: open at login

    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    static func setOpensAtLogin(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    // MARK: plumbing

    static func copyPrograms() throws {
        guard isRunningFromBundle else {
            throw Failure.message("Open Clamped.app (the built app), not the bare program, to install.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        for name in ["clamped", "clamped-helper"] {
            let src = bundledPrograms.appendingPathComponent(name)
            let dst = binDir.appendingPathComponent(name)
            let tmp = binDir.appendingPathComponent(name + ".new")
            try? fm.removeItem(at: tmp)
            try fm.copyItem(at: src, to: tmp)
            // Atomic swap: a Claude hook running right now keeps using the old file safely.
            if rename(tmp.path, dst.path) != 0 { throw Failure.message("Couldn't update \(dst.path)") }
        }
    }

    @discardableResult
    static func runCLI(_ args: [String]) throws -> String {
        let r = Shell.run(cli.path, args)
        if r.status != 0 { throw Failure.message(r.output.isEmpty ? "clamped \(args.joined(separator: " ")) failed" : r.output) }
        return r.output
    }

    @MainActor
    static func runAsAdmin(_ command: String, prompt: String) throws {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let source = "do shell script \"\(esc(command))\" with prompt \"\(esc(prompt))\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err {
            if (err[NSAppleScript.errorNumber] as? Int) == -128 { throw Failure.message("Cancelled.") }
            throw Failure.message(err[NSAppleScript.errorMessage] as? String ?? "The admin step failed.")
        }
    }

    /// Single-quotes a path for /bin/sh.
    static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
