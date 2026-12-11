import Foundation

/// Heat levels, same four steps macOS reports (ProcessInfo.ThermalState).
/// One version for every Clamped part; the app uses it to know when installed parts are out of date.
public enum ClampedVersion { public static let current = "0.2.3" }

public enum Thermal: Int, Codable, Comparable, Sendable, CustomStringConvertible {
    case nominal = 0, fair = 1, serious = 2, critical = 3
    public static func < (a: Thermal, b: Thermal) -> Bool { a.rawValue < b.rawValue }
    public var description: String {
        switch self {
        case .nominal: return "cool"
        case .fair: return "warm"
        case .serious: return "hot"
        case .critical: return "critical"
        }
    }
}

/// Fixed paths and limits shared by the service and the root helper.
public enum HelperConstants {
    public static let label = "dev.clamped.helper"
    public static let socketPath = "/var/run/dev.clamped.helper.sock"
    /// No heartbeat for this long → the helper restores normal sleep. TARGET (Latte uses 30 s).
    public static let watchdogSeconds: TimeInterval = 30
    /// Hard battery floor the helper enforces whatever the settings say. TARGET (Latte: 7 %).
    public static let hardBatteryFloor = 7
}

/// One line of JSON sent by the service to the helper.
public struct HelperRequest: Codable, Equatable, Sendable {
    public enum Op: String, Codable, Sendable { case heartbeat, sleepNow, status }
    public var op: Op
    /// For heartbeat: whether the service wants lid sleep switched off right now.
    public var holdLid: Bool?
    public init(op: Op, holdLid: Bool? = nil) { self.op = op; self.holdLid = holdLid }
}

public struct HelperResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var sleepDisabled: Bool
    public var reason: String?
    public var version: String
    public init(ok: Bool, sleepDisabled: Bool, reason: String?, version: String) {
        self.ok = ok; self.sleepDisabled = sleepDisabled; self.reason = reason; self.version = version
    }
}

/// What the helper sees on each check.
public struct HelperInputs: Equatable, Sendable {
    public var now: Date
    public var lastHeartbeat: Date?
    public var holdRequested: Bool
    public var currentlyDisabled: Bool
    public var lidClosed: Bool
    public var onBattery: Bool
    public var batteryPercent: Int?
    public var thermal: Thermal
    public init(now: Date, lastHeartbeat: Date?, holdRequested: Bool, currentlyDisabled: Bool,
                lidClosed: Bool, onBattery: Bool, batteryPercent: Int?, thermal: Thermal) {
        self.now = now; self.lastHeartbeat = lastHeartbeat; self.holdRequested = holdRequested
        self.currentlyDisabled = currentlyDisabled; self.lidClosed = lidClosed; self.onBattery = onBattery
        self.batteryPercent = batteryPercent; self.thermal = thermal
    }
}

public struct HelperDecision: Equatable, Sendable {
    /// Whether `pmset disablesleep` should be 1.
    public var disableSleep: Bool
    /// Whether to put the Mac to sleep right now.
    public var sleepNow: Bool
    public var reason: String?
}

/// The helper's whole safety policy, as a pure function so it can be tested without root.
/// Rule order matters: hard limits first, then the watchdog, then the service's wish.
public enum HelperSafety {
    public static func decide(_ i: HelperInputs) -> HelperDecision {
        if i.thermal >= .critical {
            return HelperDecision(disableSleep: false, sleepNow: i.lidClosed, reason: "critical heat")
        }
        if i.onBattery, let pct = i.batteryPercent, pct <= HelperConstants.hardBatteryFloor {
            return HelperDecision(disableSleep: false, sleepNow: i.lidClosed, reason: "battery at hard floor")
        }
        let fresh: Bool
        if let hb = i.lastHeartbeat {
            let age = i.now.timeIntervalSince(hb)
            fresh = age >= 0 && age <= HelperConstants.watchdogSeconds
        } else {
            fresh = false
        }
        if !fresh {
            // Only force sleep if we were the ones keeping a closed Mac awake.
            return HelperDecision(disableSleep: false, sleepNow: i.lidClosed && i.currentlyDisabled,
                                  reason: i.lastHeartbeat == nil ? nil : "watchdog: no heartbeat")
        }
        return HelperDecision(disableSleep: i.holdRequested, sleepNow: false, reason: nil)
    }
}
