import Foundation
import ClampedSafety

/// One line of JSON from the CLI, hook or menu app to the background service.
public struct DaemonRequest: Codable, Sendable {
    public enum Op: String, Codable, Sendable { case hook, status, setEnabled, sleepNow, testPhone, testApproval, reloadSettings }
    public var op: Op
    /// For `hook`: the raw JSON Claude Code gave the hook, as a string.
    public var payload: String?
    public var flag: Bool?
    public init(op: Op, payload: String? = nil, flag: Bool? = nil) { self.op = op; self.payload = payload; self.flag = flag }
}

public struct DaemonResponse: Codable, Sendable {
    public var ok: Bool
    public var error: String?
    /// For `hook`: text the hook must print to stdout (a permission decision), if any.
    public var hookOutput: String?
    public var status: StatusSnapshot?
    public init(ok: Bool, error: String? = nil, hookOutput: String? = nil, status: StatusSnapshot? = nil) {
        self.ok = ok; self.error = error; self.hookOutput = hookOutput; self.status = status
    }
}

public struct StatusSnapshot: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var headline: String
    public var batteryPercent: Int?
    public var onBattery: Bool
    public var lidClosed: Bool
    public var thermal: Thermal
    public var away: Bool
    public var helperAvailable: Bool
    public var preventIdleSleep: Bool
    public var holdLid: Bool
    public var reasons: [String]
    public var runs: [Run]
    public var pendingApprovals: Int
    public var phoneConfigured: Bool
    public var lidClosedOnBattery: Bool
    public var helperVersion: String?

    public init(enabled: Bool, headline: String, batteryPercent: Int?, onBattery: Bool, lidClosed: Bool, thermal: Thermal,
                away: Bool, helperAvailable: Bool, preventIdleSleep: Bool, holdLid: Bool, reasons: [String], runs: [Run],
                pendingApprovals: Int, phoneConfigured: Bool, lidClosedOnBattery: Bool, helperVersion: String? = nil) {
        self.enabled = enabled; self.headline = headline; self.batteryPercent = batteryPercent; self.onBattery = onBattery
        self.lidClosed = lidClosed; self.thermal = thermal; self.away = away; self.helperAvailable = helperAvailable
        self.preventIdleSleep = preventIdleSleep; self.holdLid = holdLid; self.reasons = reasons; self.runs = runs
        self.pendingApprovals = pendingApprovals; self.phoneConfigured = phoneConfigured; self.lidClosedOnBattery = lidClosedOnBattery
        self.helperVersion = helperVersion
    }
}
