import Foundation
import ClampedSafety
import ClampedSystem

// clamped-helper: runs as root (LaunchDaemon). Its only powers:
//   1. switch `pmset disablesleep` on/off, 2. put the Mac to sleep.
// Safety rules live in ClampedSafety.HelperSafety (pure, unit-tested).
// It resets sleep to normal on start, on stop, and whenever the service goes quiet for 30 s.

let version = ClampedVersion.current
var allowedUID: uid_t? = nil
var socketPath = HelperConstants.socketPath
var dryRun = false   // --dry-run: log pmset calls instead of running them (for testing without root)

var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    switch a {
    case "--allowed-uid": if let v = it.next(), let n = UInt32(v) { allowedUID = n }
    case "--socket": if let v = it.next() { socketPath = v }
    case "--dry-run": dryRun = true
    default: break
    }
}
guard let allowedUID else { FileHandle.standardError.write(Data("usage: clamped-helper --allowed-uid <uid>\n".utf8)); exit(2) }

func hlog(_ s: String) { print("\(ISO8601DateFormatter().string(from: Date())) \(s)"); fflush(stdout) }

final class HelperState {
    let lock = NSLock()
    var lastHeartbeat: Date?
    var holdRequested = false
    var disabled = false
    var lastForcedSleep: Date?
}
let state = HelperState()

/// Callers hold state.lock (except at startup, before any other thread exists).
func setDisabled(_ on: Bool) {
    if dryRun { hlog("[dry-run] pmset -a disablesleep \(on ? 1 : 0)"); state.disabled = on; return }
    Pmset.setSleepDisabled(on)
    // Trust what macOS reports, not what we asked for: if pmset failed, the next check tries again.
    let actual = Pmset.sleepDisabled()
    if actual != on { hlog("pmset readback mismatch: wanted disablesleep \(on ? 1 : 0), got \(actual ? 1 : 0)") }
    state.disabled = actual
}
/// Callers hold state.lock.
func sleepNow(_ reason: String) {
    // Normal sleep is restored every time, with no cooldown. Only the "sleep now" command is rate-limited.
    if state.disabled { setDisabled(false) }
    state.holdRequested = false
    state.lastHeartbeat = nil
    if let last = state.lastForcedSleep, Date().timeIntervalSince(last) < 60 { return }
    state.lastForcedSleep = Date()
    hlog("sleeping now: \(reason)")
    if dryRun { hlog("[dry-run] pmset sleepnow") } else { Pmset.sleepNow() }
}
func currentDisabled() -> Bool { state.lock.lock(); defer { state.lock.unlock() }; return state.disabled }

/// One safety check. Called every 2 s and after each request.
func check() {
    let (pct, onBattery) = Sensors.battery()
    state.lock.lock(); defer { state.lock.unlock() }
    let d = HelperSafety.decide(HelperInputs(now: Date(), lastHeartbeat: state.lastHeartbeat, holdRequested: state.holdRequested,
                                             currentlyDisabled: state.disabled, lidClosed: Sensors.lidClosed(),
                                             onBattery: onBattery, batteryPercent: pct, thermal: Sensors.thermal()))
    if d.sleepNow { sleepNow(d.reason ?? "safety"); return }
    if d.disableSleep != state.disabled {
        hlog("lid sleep \(d.disableSleep ? "held off" : "back to normal")\(d.reason.map { " (\($0))" } ?? "")")
        setDisabled(d.disableSleep)
    }
}

// Start clean, whatever a previous run left behind.
signal(SIGPIPE, SIG_IGN)
hlog("clamped-helper \(version) starting; allowed uid \(allowedUID)\(dryRun ? " (dry run)" : "")")
setDisabled(false)

let server = UnixSocketServer(path: socketPath, mode: 0o666)  // anyone may connect; only allowedUID/root is served
do {
    try server.start { data, uid in
        guard uid == allowedUID || uid == 0 else {
            return (try? JSONEncoder().encode(HelperResponse(ok: false, sleepDisabled: currentDisabled(), reason: "not allowed", version: version))) ?? Data()
        }
        guard let req = try? JSONDecoder().decode(HelperRequest.self, from: data) else {
            return (try? JSONEncoder().encode(HelperResponse(ok: false, sleepDisabled: currentDisabled(), reason: "bad request", version: version))) ?? Data()
        }
        switch req.op {
        case .heartbeat:
            state.lock.lock(); state.lastHeartbeat = Date(); state.holdRequested = req.holdLid ?? false; state.lock.unlock()
            check()
        case .sleepNow:
            state.lock.lock(); state.lastForcedSleep = nil; sleepNow("requested by service"); state.lock.unlock()
        case .status:
            break
        }
        let disabled = currentDisabled()
        return (try? JSONEncoder().encode(HelperResponse(ok: true, sleepDisabled: disabled, reason: nil, version: version))) ?? Data()
    }
} catch {
    hlog("cannot open socket: \(error)"); setDisabled(false); exit(1)
}

var keep: [DispatchSourceProtocol] = []
for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { hlog("stopping: restoring normal sleep"); state.lock.lock(); setDisabled(false); server.stop(); exit(0) }
    s.resume(); keep.append(s)
}
let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "helper.check"))
timer.schedule(deadline: .now() + 2, repeating: 2)
timer.setEventHandler { check() }
timer.resume(); keep.append(timer)
dispatchMain()
