import Foundation

/// One Claude Code session as Clamped sees it.
public struct Run: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case working, waiting, idle, ended }
    public var sessionID: String
    public var project: String
    public var cwd: String?
    public var status: Status
    public var statusSince: Date
    public var startedAt: Date
    public var lastEventAt: Date
    public var turnStartedAt: Date?
    public var toolCount = 0
    public var edits = 0
    public var turnsCompleted = 0
    public var toolInFlight = false
    public var workingSeconds: Double = 0

    /// Time spent working so far, including the stretch that's still going on.
    public func workedSeconds(now: Date) -> Double {
        workingSeconds + (status == .working ? max(0, now.timeIntervalSince(statusSince)) : 0)
    }

    public init(sessionID: String, project: String, cwd: String?, status: Status, statusSince: Date, startedAt: Date, lastEventAt: Date) {
        self.sessionID = sessionID; self.project = project; self.cwd = cwd; self.status = status
        self.statusSince = statusSince; self.startedAt = startedAt; self.lastEventAt = lastEventAt
    }
}

/// Emitted when a turn ends, so the service can send "finished".
public struct TurnFinished: Equatable, Sendable {
    public var run: Run
    public var turnSeconds: Double
}

/// Turns the stream of hook events into per-session state. Not thread-safe: the caller locks.
public final class RunTracker {
    public private(set) var runs: [String: Run] = [:]
    public init() {}

    @discardableResult
    public func apply(_ e: HookEvent, now: Date) -> TurnFinished? {
        var r = runs[e.sessionID] ?? Run(sessionID: e.sessionID, project: e.project, cwd: e.cwd, status: .idle,
                                         statusSince: now, startedAt: now, lastEventAt: now)
        if let cwd = e.cwd { r.cwd = cwd; r.project = e.project }
        r.lastEventAt = now
        var finished: TurnFinished?

        func set(_ s: Run.Status) {
            // statusSince only moves on a change, so leaving "working" adds the whole stretch.
            if r.status == .working && s != .working { r.workingSeconds += now.timeIntervalSince(r.statusSince) }
            if r.status != s { r.status = s; r.statusSince = now }
        }

        switch e.kind {
        case .sessionStart:
            break
        case .userPromptSubmit:
            r.turnStartedAt = now
            set(.working)
        case .preToolUse:
            if r.turnStartedAt == nil { r.turnStartedAt = now }
            r.toolCount += 1
            r.toolInFlight = true
            set(.working)
        case .postToolUse, .postToolUseFailure:
            r.toolInFlight = false
            if let t = e.toolName, HookEvent.editTools.contains(t), e.kind == .postToolUse { r.edits += 1 }
            set(.working)
        case .permissionRequest:
            set(.waiting)
        case .notification:
            if e.notificationType == "idle_prompt" { set(.idle) }
            else if e.notificationType == "permission_prompt" { set(.waiting) }
        case .preCompact:
            set(.working)
        case .subagentStop:
            break
        case .stop, .stopFailure:
            let start = r.turnStartedAt ?? r.statusSince
            r.toolInFlight = false
            set(.idle)
            r.turnsCompleted += 1
            finished = TurnFinished(run: r, turnSeconds: now.timeIntervalSince(start))
            r.turnStartedAt = nil
        case .sessionEnd:
            r.toolInFlight = false
            set(.ended)
        }
        runs[e.sessionID] = r
        return finished
    }

    /// A phone or Mac answer arrived for a waiting run.
    public func markAnswered(session: String, now: Date) {
        guard var r = runs[session], r.status == .waiting else { return }
        r.status = .working; r.statusSince = now; r.lastEventAt = now
        runs[session] = r
    }

    /// Runs that should keep the Mac awake right now.
    /// `onPhone`: sessions with an approval waiting on your phone; they count as waiting until it's answered or expires.
    /// `unanswered`: sessions still asking for you after the keep-awake grace ran out.
    public func activity(now: Date, settings: Settings, onPhone: Set<String> = [])
        -> (working: [Run], waiting: [Run], unanswered: [Run]) {
        var working: [Run] = [], waiting: [Run] = [], unanswered: [Run] = []
        for r in runs.values {
            let silent = now.timeIntervalSince(r.lastEventAt)
            switch r.status {
            case .working:
                let limit = r.toolInFlight ? settings.staleAfterInFlight : settings.staleAfter
                if silent < limit { working.append(r) }
            case .waiting:
                if onPhone.contains(r.sessionID) || now.timeIntervalSince(r.statusSince) < settings.waitForYouSeconds { waiting.append(r) }
                else { unanswered.append(r) }
            case .idle, .ended:
                break
            }
        }
        return (working.sorted { $0.startedAt < $1.startedAt }, waiting.sorted { $0.startedAt < $1.startedAt }, unanswered)
    }

    /// Drop sessions that ended or went quiet more than a day ago.
    public func prune(now: Date) {
        runs = runs.filter { now.timeIntervalSince($0.value.lastEventAt) < 86_400 && !($0.value.status == .ended && now.timeIntervalSince($0.value.lastEventAt) > 3600) }
    }
}
