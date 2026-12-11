import Foundation
import ClampedCore
import ClampedSystem
import ClampedSafety

let usage = """
clamped — keep Claude Code working with the lid closed

  clamped status [--json]           what is running and why the Mac is awake
  clamped on | off                  turn Clamped on or off
  clamped sleep-now                 put the Mac to sleep now
  clamped install-hooks             connect Claude Code (backs up ~/.claude/settings.json first)
  clamped uninstall-hooks           disconnect Claude Code
  clamped phone setup [server]      make secret ntfy topics and print what to subscribe to
  clamped phone test                send a test alert
  clamped phone test-approve        send an Approve/Deny alert and wait for your tap
  clamped phone off                 stop phone alerts
  clamped config                    show settings
  clamped config set <key> <value>  keys: lid-on-battery on|off, battery-floor N, bag-limit-min N,
                                    approvals on|off, finish-alerts on|off
  clamped service install|uninstall|restart   start/stop the background service at login
  clamped version                   print the version
  clamped daemon                    run the background service (normally started by launchd)
  clamped hook                      used by Claude Code; reads the hook event on stdin
"""

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

func ask(_ op: DaemonRequest.Op, flag: Bool? = nil, timeout: TimeInterval = 15) -> DaemonResponse? {
    guard let body = try? JSONEncoder().encode(DaemonRequest(op: op, flag: flag)),
          let data = try? UnixSocketClient.send(body, to: Paths.socket, timeout: timeout) else { return nil }
    return try? JSONDecoder().decode(DaemonResponse.self, from: data)
}

func printStatus(_ s: StatusSnapshot) {
    print(s.headline)
    let batt = s.batteryPercent.map { "\($0)%\(s.onBattery ? "" : " charging")" } ?? "no battery"
    print("  battery \(batt) · \(s.thermal) · lid \(s.lidClosed ? "closed" : "open") · \(s.away ? "you're away" : "you're here")")
    print("  lid helper \(s.helperAvailable ? "installed" : "not installed") · phone \(s.phoneConfigured ? "on" : "off") · lid on battery \(s.lidClosedOnBattery ? "on" : "off")")
    print("  holding: idle sleep \(s.preventIdleSleep ? "yes" : "no"), lid sleep \(s.holdLid ? "yes" : "no")")
    for r in s.reasons { print("  - \(r)") }
    if !s.runs.isEmpty { print("Agents:") }
    for r in s.runs.prefix(10) {
        print("  \(r.project) · \(r.status.rawValue) · \(r.toolCount) tools · \(r.edits) edits · \(Messages.duration(r.workedSeconds(now: Date()))) worked")
    }
}

func readClaudeSettings() -> [String: Any] {
    let url = Paths.claudeSettings
    guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
    guard let d = try? Data(contentsOf: url), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
        fail("\(url.path) isn't valid JSON. Fix it first; Clamped left it untouched.")
    }
    return obj
}

func writeClaudeSettings(_ obj: [String: Any]) {
    let url = Paths.claudeSettings
    if FileManager.default.fileExists(atPath: url.path) {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.deletingLastPathComponent().appendingPathComponent("settings.json.clamped-backup-\(stamp)")
        do { try FileManager.default.copyItem(at: url, to: backup) } catch { fail("couldn't back up settings: \(error)") }
        print("Backup: \(backup.path)")
    }
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let d = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        try d.write(to: url, options: .atomic)
    } catch { fail("couldn't write \(url.path): \(error)") }
}

/// Path of this very program, wherever it was started from.
var selfPath: String { (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath().path }

let agentLabel = "dev.clamped.daemon"
var agentPlist: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist") }

func serviceInstall() {
    let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Clamped")
    try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: agentPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
    let log = logs.appendingPathComponent("clampedd.log").path
    let plist: [String: Any] = ["Label": agentLabel, "ProgramArguments": [selfPath, "daemon"], "RunAtLoad": true,
                                "KeepAlive": true, "ProcessType": "Interactive",
                                "StandardOutPath": log, "StandardErrorPath": log]
    do {
        let d = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try d.write(to: agentPlist, options: .atomic)
    } catch { fail("couldn't write \(agentPlist.path): \(error)") }
    Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(agentLabel)"])
    let r = Shell.run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", agentPlist.path])
    // bootstrap can race the bootout; one retry is enough.
    if r.status != 0 { usleep(500_000); Shell.run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", agentPlist.path]) }
    print("Background service running.")
}

func onOff(_ v: String) -> Bool {
    switch v.lowercased() { case "on", "true", "yes", "1": return true
    case "off", "false", "no", "0": return false
    default: fail("expected on or off, got \(v)") }
}

// A peer hanging up mid-write must never kill Clamped.
signal(SIGPIPE, SIG_IGN)

var args = Array(CommandLine.arguments.dropFirst())
let cmd = args.isEmpty ? "status" : args.removeFirst()

switch cmd {
case "hook":
    exit(HookCommand.run())
case "daemon":
    // Keep the service object alive for the whole run (its timers only hold weak references).
    let daemon = Daemon()
    withExtendedLifetime(daemon) { daemon.run() }
case "status":
    guard let r = ask(.status), let s = r.status else { fail("Clamped's background service isn't running. Open Clamped.app to set it up.") }
    if args.first == "--json" {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        print(String(decoding: try! enc.encode(s), as: UTF8.self))
    } else { printStatus(s) }
case "on", "off":
    guard let r = ask(.setEnabled, flag: cmd == "on"), let s = r.status else { fail("service not running") }
    printStatus(s)
case "sleep-now":
    guard ask(.sleepNow)?.ok == true else { fail("service not running") }
    print("Going to sleep.")
case "install-hooks":
    let bin = selfPath
    let settings = readClaudeSettings()
    let others = HookInstaller.otherPermissionHooks(in: settings)
    if !others.isEmpty {
        print("Note: another tool also answers permission prompts:\n  " + others.joined(separator: "\n  ")
              + "\nTwo answerers can race. Consider disconnecting it (for Latte: latte uninstall claude).")
    }
    writeClaudeSettings(HookInstaller.install(into: settings, command: "\(bin) hook"))
    print("Claude Code connected. Restart running Claude sessions so they pick up the hooks.")
case "uninstall-hooks":
    let settings = readClaudeSettings()
    guard HookInstaller.isInstalled(in: settings) || settings["hooks"] != nil else { print("Nothing to remove."); exit(0) }
    writeClaudeSettings(HookInstaller.uninstall(from: settings))
    print("Claude Code disconnected.")
case "phone":
    var s = Paths.loadSettings()
    switch args.first ?? "" {
    case "setup":
        if args.count > 1 { s.ntfy.server = args[1].hasSuffix("/") ? String(args[1].dropLast()) : args[1] }
        if s.ntfy.alertTopic.isEmpty { s.ntfy.alertTopic = NtfyClient.randomTopic() }
        if s.ntfy.replyTopic.isEmpty { s.ntfy.replyTopic = NtfyClient.randomTopic(prefix: "clamped-reply") }
        do { try Paths.saveSettings(s) } catch { fail("\(error)") }
        _ = ask(.reloadSettings)
        print("""
        1. Install the free ntfy app on your phone (iOS or Android).
        2. Tap + and subscribe to this topic (server \(s.ntfy.server)):

             \(s.ntfy.alertTopic)

        Keep it secret: anyone who knows it can read your alerts.
        3. Run: clamped phone test
        """)
    case "test":
        guard let r = ask(.testPhone) else { fail("service not running") }
        print(r.ok ? "Sent. Check your phone." : "Failed: \(r.error ?? "unknown")")
    case "test-approve":
        print("Sent an Approve/Deny alert to your phone. Tap a button (waiting up to \(Int(s.approvalTimeout / 60)) min)…")
        guard let r = ask(.testApproval, timeout: s.approvalTimeout + 30) else { fail("service not running") }
        guard r.ok else { fail("Failed: \(r.error ?? "unknown")") }
        switch r.hookOutput {
        case let out? where out.contains("\"allow\""): print("✓ You tapped Approve. The phone → Mac loop works.")
        case let out? where out.contains("\"deny\""): print("✓ You tapped Deny. The phone → Mac loop works.")
        default: print("No tap arrived in time (or the alert couldn't be sent).")
        }
    case "off":
        s.ntfy = NtfySettings()
        do { try Paths.saveSettings(s) } catch { fail("\(error)") }
        _ = ask(.reloadSettings)
        print("Phone alerts off.")
    default: fail(usage)
    }
case "config":
    var s = Paths.loadSettings()
    if args.first == "set", args.count == 3 {
        let v = args[2]
        switch args[1] {
        case "lid-on-battery": s.lidClosedOnBattery = onOff(v)
        case "battery-floor":
            guard let n = Int(v), (HelperConstants.hardBatteryFloor...90).contains(n) else { fail("battery-floor must be 7…90") }
            s.batteryFloorPercent = n
        case "bag-limit-min":
            guard let n = Double(v), (5...480).contains(n) else { fail("bag-limit-min must be 5…480") }
            s.bagLimitSeconds = n * 60
        case "approvals": s.phoneApprovals = onOff(v)
        case "finish-alerts": s.notifyOnFinish = onOff(v)
        default: fail("unknown key \(args[1])\n\n" + usage)
        }
        do { try Paths.saveSettings(s) } catch { fail("\(error)") }
        _ = ask(.reloadSettings)
    }
    var shown = s
    if !shown.ntfy.alertTopic.isEmpty { shown.ntfy.replyTopic = "(hidden)" }
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try! enc.encode(shown), as: UTF8.self))
case "version":
    print(ClampedVersion.current)
case "service":
    switch args.first ?? "" {
    case "install": serviceInstall()
    case "uninstall":
        Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(agentLabel)"])
        try? FileManager.default.removeItem(at: agentPlist)
        print("Background service stopped.")
    case "restart":
        let r = Shell.run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(agentLabel)"])
        if r.status != 0 { serviceInstall() } else { print("Background service restarted.") }
    default: fail(usage)
    }
case "help", "-h", "--help":
    print(usage)
default:
    fail(usage)
}
