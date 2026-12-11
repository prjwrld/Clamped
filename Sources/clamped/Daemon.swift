import Foundation
import ClampedCore
import ClampedSystem
import ClampedSafety

func log(_ s: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardOutput.write(Data("\(ts) \(s)\n".utf8))
}

/// The background service (`clamped daemon`). Runs as a LaunchAgent in your login session.
final class Daemon {
    private let lock = NSLock()
    private let tracker = RunTracker()
    private var guards = GuardState()
    private var settings = Paths.loadSettings()
    private var plan = Plan()
    private var mac = MacState(batteryPercent: nil, onBattery: false, lidClosed: false, thermal: .nominal, screenLocked: false, idleSeconds: 0)
    private var helperAvailable = false
    private var helperVersion: String?
    private let assertion = IdleSleepAssertion()
    private var lastSleepRequest: Date?
    /// You asked for sleep (phone or menu): hold nothing until you're back at the Mac, even if Claude is working.
    private var pausedByUser = false
    private var pausedAt: Date?
    /// Every check runs on this one queue, so checks never overlap.
    private let tickQueue = DispatchQueue(label: "clamped.tick")

    private final class Pending { let session: String; let project: String; var allow: Bool?; var movedOn = false; let sem = DispatchSemaphore(value: 0)
        init(session: String, project: String) { self.session = session; self.project = project } }
    private var pending: [String: Pending] = [:]
    private var seenMessageIDs = Set<String>()
    private var stream: NtfyStream?
    private var streamKey = ""
    private var lastCommandReply: Date?

    func run() -> Never {
        Paths.ensureHome()
        log("clampedd starting (phone \(settings.ntfy.isConfigured ? "on" : "off"))")
        // Fresh start: hold nothing until a run says otherwise.
        _ = HelperClient.send(HelperRequest(op: .heartbeat, holdLid: false))
        let server = UnixSocketServer(path: Paths.socket, mode: 0o600)
        do { try server.start { [weak self] data, uid in self?.handle(data, uid: uid) ?? Data("{}".utf8) } }
        catch { log("cannot open socket: \(error)"); exit(1) }

        signal(SIGTERM, SIG_IGN); signal(SIGINT, SIG_IGN)
        for sig in [SIGTERM, SIGINT] {
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in self?.shutdown() }
            src.resume()
            sources.append(src)
        }
        let timer = DispatchSource.makeTimerSource(queue: tickQueue)
        timer.schedule(deadline: .now(), repeating: 5)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        sources.append(timer)
        tickQueue.async { [weak self] in self?.updateStream() }
        dispatchMain()
    }
    private var sources: [DispatchSourceProtocol] = []

    private func shutdown() {
        log("clampedd stopping: releasing holds")
        assertion.set(false, reason: "")
        _ = HelperClient.send(HelperRequest(op: .heartbeat, holdLid: false))
        unlink(Paths.socket)
        exit(0)
    }

    // MARK: periodic check

    private func tick() {
        let r = Sensors.read()
        let helperReply = HelperClient.send(HelperRequest(op: .status))
        let helper = helperReply != nil
        lock.lock()
        mac = MacState(batteryPercent: r.batteryPercent, onBattery: r.onBattery, lidClosed: r.lidClosed,
                       thermal: r.thermal, screenLocked: r.screenLocked, idleSeconds: r.idleSeconds)
        helperAvailable = helper
        helperVersion = helperReply?.version
        let now = Date()
        tracker.prune(now: now)
        let act = tracker.activity(now: now, settings: settings, onPhone: Set(pending.values.map(\.session)))
        let previousTrip = plan.guardTripped
        // 30 s grace: right after you ask for sleep you're still "at the Mac" until macOS actually sleeps.
        if pausedByUser, now.timeIntervalSince(pausedAt ?? .distantPast) > 30, !Policy.isAway(mac, settings: settings) {
            pausedByUser = false
            log("you're back: Clamped resumes")
        }
        if pausedByUser {
            // A dark wake with the lid closed must not switch lid sleep back off.
            plan = Plan()
            plan.reasons = ["paused: you put the Mac to sleep"]
            guards.heldLid = false
        } else {
            plan = Policy.decide(settings: settings, mac: mac, working: act.working, waiting: act.waiting,
                                 helperAvailable: helperAvailable, guards: &guards, now: now, unanswered: !act.unanswered.isEmpty)
        }
        let p = plan
        let s = settings
        lock.unlock()

        assertion.set(p.preventIdleSleep, reason: "Clamped: " + p.reasons.joined(separator: ", "))
        if helper { _ = HelperClient.send(HelperRequest(op: .heartbeat, holdLid: p.holdLid)) }
        if let trip = p.guardTripped, trip != previousTrip { log("guard: \(trip.rawValue)") }
        if let reason = p.sleepNow { requestSleep(reason, settings: s) }
    }

    /// Sleep now because you asked, whatever Claude is doing. Runs the release on the tick queue.
    private func userSleep() {
        tickQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pausedByUser = true
            self.pausedAt = Date()
            self.guards.heldLid = false
            self.plan = Plan()
            let s = self.settings
            self.lock.unlock()
            self.assertion.set(false, reason: "")
            _ = HelperClient.send(HelperRequest(op: .heartbeat, holdLid: false))
            self.lastSleepRequest = nil
            self.requestSleep(.user, settings: s)
        }
    }

    private func requestSleep(_ reason: SleepReason, settings s: Settings) {
        if let last = lastSleepRequest, Date().timeIntervalSince(last) < 90 { return }
        lastSleepRequest = Date()
        log("sleeping: \(reason.rawValue)")
        notify(Messages.sleeping(reason), settings: s)   // synchronous, ≤10 s, so it goes out first
        if HelperClient.send(HelperRequest(op: .sleepNow)) == nil { Pmset.sleepNow() }
    }

    // MARK: requests

    private func handle(_ data: Data, uid: uid_t) -> Data {
        guard uid == getuid() else { return encode(DaemonResponse(ok: false, error: "wrong user")) }
        guard let req = try? JSONDecoder().decode(DaemonRequest.self, from: data) else {
            return encode(DaemonResponse(ok: false, error: "bad request"))
        }
        switch req.op {
        case .hook: return encode(handleHook(req.payload ?? ""))
        case .status: return encode(DaemonResponse(ok: true, status: snapshot()))
        case .setEnabled:
            lock.lock(); settings.enabled = req.flag ?? true; let s = settings; lock.unlock()
            try? Paths.saveSettings(s); tickQueue.sync { tick(); updateStream() }
            return encode(DaemonResponse(ok: true, status: snapshot()))
        case .reloadSettings:
            lock.lock(); settings = Paths.loadSettings(); lock.unlock(); tickQueue.sync { tick(); updateStream() }
            return encode(DaemonResponse(ok: true, status: snapshot()))
        case .sleepNow:
            userSleep()
            return encode(DaemonResponse(ok: true))
        case .testApproval:
            // Sends a real Approve/Deny alert and waits for the tap, like a real permission request.
            lock.lock(); let s = settings; lock.unlock()
            guard s.ntfy.isConfigured else { return encode(DaemonResponse(ok: false, error: "phone not set up: run `clamped phone setup`")) }
            let fake = #"{"hook_event_name":"PermissionRequest","session_id":"clamped-test","cwd":"/Clamped test","tool_name":"Bash","tool_input":{"command":"echo hello from Clamped (test only, nothing runs)"}}"#
            guard let e = try? HookEvent.parse(Data(fake.utf8)) else { return encode(DaemonResponse(ok: false, error: "internal")) }
            return encode(askPhone(e, settings: s))
        case .testPhone:
            lock.lock(); let s = settings; lock.unlock()
            guard s.ntfy.isConfigured else { return encode(DaemonResponse(ok: false, error: "phone not set up: run `clamped phone setup`")) }
            let sent = notify(Messages.test(), settings: s)
            return encode(DaemonResponse(ok: sent, error: sent ? nil : "could not reach \(s.ntfy.server)"))
        }
    }

    private func handleHook(_ payload: String) -> DaemonResponse {
        guard let event = try? HookEvent.parse(Data(payload.utf8)) else { return DaemonResponse(ok: false, error: "bad hook payload") }
        let now = Date()
        lock.lock()
        let finished = tracker.apply(event, now: now)
        // A new turn, a stop or the end of the session means a phone question for it is no longer needed.
        if [.userPromptSubmit, .stop, .stopFailure, .sessionEnd].contains(event.kind) {
            for p in pending.values where p.session == event.sessionID && p.allow == nil && !p.movedOn {
                p.movedOn = true
                p.sem.signal()
            }
        }
        let s = settings
        let away = Policy.isAway(mac, settings: s)
        let paused = pausedByUser
        lock.unlock()
        // Privacy: log the event kind and tool name only, never commands, paths or prompts.
        log("event \(event.kind.rawValue)\(event.toolName.map { " " + $0 } ?? "") [\(event.project)]")

        if let f = finished, s.enabled, !paused, s.notifyOnFinish, f.turnSeconds >= s.finishMinSeconds {
            notifyAsync(Messages.finished(project: f.run.project, turnSeconds: f.turnSeconds, edits: f.run.edits), settings: s)
        }
        if event.kind == .preToolUse, event.toolName == "AskUserQuestion", s.enabled, !paused, away {
            notifyAsync(Messages.question(project: event.project, summary: event.toolSummary), settings: s)
        }
        tickQueue.asyncAfter(deadline: .now() + (event.kind == .stop ? 1 : 0)) { [weak self] in self?.tick() }

        guard event.kind == .permissionRequest, s.enabled, !paused, s.phoneApprovals, s.ntfy.isConfigured, away else {
            return DaemonResponse(ok: true)
        }
        return askPhone(event, settings: s)
    }

    /// Sends Approve/Deny buttons and waits for a tap. No answer in time → let Claude show its normal prompt.
    private func askPhone(_ e: HookEvent, settings s: Settings) -> DaemonResponse {
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        let p = Pending(session: e.sessionID, project: e.project)
        lock.lock(); pending[id] = p; lock.unlock()
        defer { lock.lock(); pending[id] = nil; lock.unlock() }

        let reply = "\(s.ntfy.server)/\(s.ntfy.replyTopic)"
        let msg = Messages.permission(project: e.project, tool: e.toolName, summary: e.toolSummary)
        let actions = [NtfyClient.Action(label: "Approve", url: reply, body: "approve \(id)"),
                       NtfyClient.Action(label: "Deny", url: reply, body: "deny \(id)")]
        let seq = "approval-\(id)"
        guard notify(msg, settings: s, actions: actions, sequenceID: seq) else { return DaemonResponse(ok: true) }
        log("approval \(id) sent to phone")

        if p.sem.wait(timeout: .now() + s.approvalTimeout) == .timedOut {
            log("approval \(id) expired")
            notifyAsync(Messages.expired(msg), settings: s, sequenceID: seq)   // same alert, buttons removed
            return DaemonResponse(ok: true)
        }
        lock.lock(); let movedOn = p.movedOn; let answer = p.allow; lock.unlock()
        if movedOn {
            log("approval \(id): session moved on")
            notifyAsync(Messages.movedOn(msg), settings: s, sequenceID: seq)
            return DaemonResponse(ok: true)
        }
        let allow = answer ?? false
        log("approval \(id): \(allow ? "approved" : "denied") from phone")
        // Replace the alert on the phone with one that has no buttons, so a second tap isn't possible.
        notifyAsync(Messages.answered(msg, allow: allow), settings: s, sequenceID: seq)
        lock.lock(); tracker.markAnswered(session: e.sessionID, now: Date()); lock.unlock()
        return DaemonResponse(ok: true, hookOutput: HookReply.permission(allow: allow))
    }

    // MARK: messages from the phone

    /// (Re)opens the live ntfy connection when the phone settings change. Runs on tickQueue.
    private func updateStream() {
        lock.lock(); let s = settings; lock.unlock()
        let key = s.ntfy.isConfigured ? "\(s.ntfy.server)|\(s.ntfy.alertTopic)|\(s.ntfy.replyTopic)" : ""
        guard key != streamKey else { return }
        stream?.stop(); stream = nil; streamKey = key
        guard !key.isEmpty, let url = URL(string: s.ntfy.server) else { return }
        stream = NtfyStream(server: url, topics: [s.ntfy.alertTopic, s.ntfy.replyTopic]) { [weak self] m in self?.received(m) }
        stream?.start()
        log("listening for phone messages")
    }

    private func received(_ m: NtfyClient.Received) {
        lock.lock()
        if seenMessageIDs.count > 2000 { seenMessageIDs.removeAll() }
        guard seenMessageIDs.insert(m.id).inserted else { lock.unlock(); return }
        let s = settings
        if m.topic == s.ntfy.replyTopic {
            // An Approve/Deny tap. The first answer wins; later taps find nothing pending.
            let parts = (m.message ?? "").split(separator: " ")
            if parts.count == 2, let p = pending[String(parts[1])], p.allow == nil, !p.movedOn {
                if parts[0] == "approve" { p.allow = true } else if parts[0] == "deny" { p.allow = false } else { lock.unlock(); return }
                p.sem.signal()
            }
            lock.unlock()
            return
        }
        lock.unlock()
        // Something you typed in the ntfy app. Clamped's own messages always have a title, so they're skipped.
        guard m.topic == s.ntfy.alertTopic, (m.title ?? "").isEmpty, let text = m.message else { return }
        // Ignore old messages replayed after a long sleep; only answer what you just typed.
        guard Date().timeIntervalSince1970 - Double(m.time) < 120 else { return }
        handleCommand(text, settings: s)
    }

    /// Read-only commands from the phone. Nothing here can change the Mac or talk to Claude.
    private func handleCommand(_ text: String, settings s: Settings) {
        let now = Date()
        lock.lock()
        if let last = lastCommandReply, now.timeIntervalSince(last) < 3 { lock.unlock(); return }   // no reply storms
        lastCommandReply = now
        lock.unlock()
        let cmd = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if Messages.isSleepCommand(cmd) {
            log("phone command: sleep")
            userSleep()            // its "going to sleep" message is the reply
            return
        }
        log("phone command: \(Messages.isStatusCommand(cmd) ? "status" : "other")")
        let reply = Messages.isStatusCommand(cmd) ? Messages.progress(snapshot(), now: now)
                                                  : Messages.help(unknown: !["help", "hi", "hello"].contains(cmd))
        notifyAsync(reply, settings: s)
    }

    // MARK: phone

    @discardableResult
    private func notify(_ m: PhoneMessage, settings s: Settings, actions: [NtfyClient.Action]? = nil, sequenceID: String? = nil) -> Bool {
        guard s.ntfy.isConfigured, let url = URL(string: s.ntfy.server) else { return false }
        let ok = NtfyClient(server: url).publish(NtfyClient.Message(topic: s.ntfy.alertTopic, title: m.title, message: m.body,
                                                                     priority: m.priority, tags: m.tags, actions: actions,
                                                                     sequenceID: sequenceID))
        if !ok { log("phone message failed") }
        return ok
    }
    private func notifyAsync(_ m: PhoneMessage, settings s: Settings, sequenceID: String? = nil) {
        DispatchQueue.global().async { [weak self] in self?.notify(m, settings: s, sequenceID: sequenceID) }
    }

    // MARK: status

    private func snapshot() -> StatusSnapshot {
        lock.lock(); defer { lock.unlock() }
        let act = tracker.activity(now: Date(), settings: settings, onPhone: Set(pending.values.map(\.session)))
        let n = act.working.count + act.waiting.count
        var headline = !settings.enabled ? "Off · Mac sleeps normally"
            : n == 0 ? "No agents working · Mac sleeps normally"
            : "\(n) agent\(n == 1 ? "" : "s") \(act.waiting.isEmpty ? "working" : "need you") · awake"
        if let trip = plan.guardTripped { headline = "Stopped: \(trip.rawValue)" }
        if pausedByUser { headline = "Paused until you're back · Mac can sleep" }
        return StatusSnapshot(enabled: settings.enabled, headline: headline, batteryPercent: mac.batteryPercent,
                              onBattery: mac.onBattery, lidClosed: mac.lidClosed, thermal: mac.thermal,
                              away: Policy.isAway(mac, settings: settings), helperAvailable: helperAvailable,
                              preventIdleSleep: plan.preventIdleSleep, holdLid: plan.holdLid, reasons: plan.reasons,
                              runs: tracker.runs.values.sorted { $0.lastEventAt > $1.lastEventAt },
                              pendingApprovals: pending.count, phoneConfigured: settings.ntfy.isConfigured,
                              lidClosedOnBattery: settings.lidClosedOnBattery, helperVersion: helperVersion)
    }

    private func encode(_ r: DaemonResponse) -> Data { (try? JSONEncoder().encode(r)) ?? Data("{}".utf8) }
}
