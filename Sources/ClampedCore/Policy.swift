import Foundation
import ClampedSafety

/// Inputs the policy needs from the Mac. Mirrors ClampedSystem.SensorReading without importing it.
public struct MacState: Equatable, Sendable {
    public var batteryPercent: Int?
    public var onBattery: Bool
    public var lidClosed: Bool
    public var thermal: Thermal
    public var screenLocked: Bool
    public var idleSeconds: Double
    public init(batteryPercent: Int?, onBattery: Bool, lidClosed: Bool, thermal: Thermal, screenLocked: Bool, idleSeconds: Double) {
        self.batteryPercent = batteryPercent; self.onBattery = onBattery; self.lidClosed = lidClosed
        self.thermal = thermal; self.screenLocked = screenLocked; self.idleSeconds = idleSeconds
    }
}

public enum SleepReason: String, Codable, Sendable {
    case workDone = "all work finished"
    case batteryFloor = "battery reached your floor"
    case criticalHeat = "critical heat"
    case tooHot = "stayed hot too long"
    case bagLimit = "lid closed on battery for too long"
    case holdReleased = "lid closed and Clamped stopped holding it awake"
    case user = "you asked"
    case unanswered = "Claude was waiting for you and nobody answered"
}

/// What the service should do right now.
public struct Plan: Equatable, Sendable {
    public var preventIdleSleep = false
    public var holdLid = false
    public var sleepNow: SleepReason?
    public var reasons: [String] = []
    /// A guard is stopping work even though agents still want to run.
    public var guardTripped: SleepReason?
    public init() {}
}

/// Memory the policy keeps between checks.
public struct GuardState: Equatable, Sendable {
    public var hotSince: Date?
    public var lidOnBatterySince: Date?
    public var heldLid = false
    /// Last time an agent was working or waiting. Cleared when you come back or after we slept.
    public var lastActiveAt: Date?
    public init() {}
}

public enum Policy {
    public static func isAway(_ m: MacState, settings: Settings) -> Bool {
        m.lidClosed || m.screenLocked || m.idleSeconds >= settings.awayAfterIdle
    }

    /// The whole keep-awake decision. Pure: same inputs, same answer.
    public static func decide(settings s: Settings, mac m: MacState, working: [Run], waiting: [Run],
                              helperAvailable: Bool, guards g: inout GuardState, now: Date, unanswered: Bool = false) -> Plan {
        var p = Plan()
        defer {
            // If we were holding a closed lid and stop, macOS won't sleep by itself: ask it to.
            if g.heldLid && !p.holdLid && m.lidClosed && p.sleepNow == nil { p.sleepNow = p.guardTripped ?? .holdReleased }
            g.heldLid = p.holdLid
        }
        guard s.enabled else { return p }

        // Clocks for the time-based guards.
        g.lidOnBatterySince = (m.lidClosed && m.onBattery) ? (g.lidOnBatterySince ?? now) : nil
        let away = isAway(m, settings: s)
        let heatLimit = (m.lidClosed && m.onBattery) ? s.maxThermalOnBattery : s.maxThermal
        // Heat only counts when nobody is at the Mac (lid closed, or you're away).
        g.hotSince = (away && m.thermal >= heatLimit) ? (g.hotSince ?? now) : nil

        let active = !working.isEmpty || !waiting.isEmpty
        if active { g.lastActiveAt = now }

        // Hard guards first. Each one stops all holding.
        if m.thermal >= .critical {
            p.guardTripped = .criticalHeat
        } else if m.onBattery, let pct = m.batteryPercent, pct <= s.effectiveBatteryFloor {
            p.guardTripped = .batteryFloor
        } else if let hot = g.hotSince, now.timeIntervalSince(hot) >= s.thermalSleepAfter {
            p.guardTripped = .tooHot
        } else if let bag = g.lidOnBatterySince, now.timeIntervalSince(bag) >= s.bagLimitSeconds {
            p.guardTripped = .bagLimit
        }
        if let tripped = p.guardTripped {
            // Sleep only if we were the reason it was awake and nobody is at the Mac.
            if active && away { p.sleepNow = tripped }
            p.reasons = ["stopped: \(tripped.rawValue)"]
            return p
        }

        guard active else {
            if g.heldLid && m.lidClosed {
                // Closed lid: macOS won't sleep by itself after we held it, so always sleep now.
                p.sleepNow = unanswered ? .unanswered : .workDone
                g.lastActiveAt = nil
            } else if let last = g.lastActiveAt {
                if !away {
                    g.lastActiveAt = nil                       // you're back: leave the Mac alone
                } else if s.sleepWhenDone && now.timeIntervalSince(last) >= s.sleepWhenDoneDelay {
                    p.sleepNow = unanswered ? .unanswered : .workDone   // finished (or stuck on you) while you were away
                    g.lastActiveAt = nil
                }
            }
            return p
        }

        p.preventIdleSleep = true
        p.reasons = working.map { "\($0.project) working" } + waiting.map { "\($0.project) waiting for you" }
        if helperAvailable && (!m.onBattery || s.lidClosedOnBattery) {
            p.holdLid = true
        } else if m.lidClosed {
            p.reasons.append(helperAvailable ? "lid closed on battery is off" : "lid helper not installed")
        }
        if g.hotSince != nil { p.reasons.append("Mac is \(m.thermal) — will sleep if it stays hot") }
        return p
    }
}
