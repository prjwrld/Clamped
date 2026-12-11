import Foundation
import ClampedSafety

/// All user settings. Defaults: MEASURED = Latte 0.5.6 default, TARGET = our own choice.
public struct Settings: Codable, Equatable, Sendable {
    public var enabled = true
    /// Keep the Mac running with the lid closed on battery (backpack mode). Off by default for safety.
    public var lidClosedOnBattery = false
    /// On battery, stop holding at this level. MEASURED 25. Never below the helper's hard floor (7).
    public var batteryFloorPercent = 25
    /// Lid closed on battery: max time we keep it awake. TARGET 2 h (your trips are < 2 h).
    public var bagLimitSeconds: Double = 7200
    /// Lid closed on charger: sleep if this hot for `thermalSleepAfter`. MEASURED serious ("Hot").
    public var maxThermal: Thermal = .serious
    /// Lid closed on battery: stricter heat level. TARGET fair ("Warm").
    public var maxThermalOnBattery: Thermal = .fair
    /// MEASURED 600 s.
    public var thermalSleepAfter: Double = 600
    /// When Claude finishes and you're away, put the Mac to sleep. With the lid closed this is immediate.
    public var sleepWhenDone = true
    /// Lid open but you're away: wait this long after the last work before sleeping (Claude may continue). TARGET 120 s.
    public var sleepWhenDoneDelay: Double = 120
    /// Keep awake this long while a permission question waits for you. MEASURED 300 s.
    public var waitForYouSeconds: Double = 300
    /// You count as away after this much idle time. MEASURED 120 s.
    public var awayAfterIdle: Double = 120
    /// Forget a silent run after this long (no tool running). MEASURED 1200 s.
    public var staleAfter: Double = 1200
    /// …or this long when a tool was still running. MEASURED 7200 s.
    public var staleAfterInFlight: Double = 7200

    // Phone (ntfy)
    public var phoneApprovals = true
    public var notifyOnFinish = true
    /// Only send "finished" for turns longer than this. MEASURED 60 s.
    public var finishMinSeconds: Double = 60
    /// Phone approval expires after this. MEASURED 600 s (hook timeout is 900 s).
    public var approvalTimeout: Double = 600
    public var ntfy = NtfySettings()

    public init() {}

    /// The floor actually used: never below the helper's hard floor.
    public var effectiveBatteryFloor: Int { max(batteryFloorPercent, HelperConstants.hardBatteryFloor) }

    // Missing keys fall back to defaults, so old config files keep working.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil ?? def }
        enabled = v(.enabled, d.enabled)
        lidClosedOnBattery = v(.lidClosedOnBattery, d.lidClosedOnBattery)
        batteryFloorPercent = v(.batteryFloorPercent, d.batteryFloorPercent)
        bagLimitSeconds = v(.bagLimitSeconds, d.bagLimitSeconds)
        maxThermal = v(.maxThermal, d.maxThermal)
        maxThermalOnBattery = v(.maxThermalOnBattery, d.maxThermalOnBattery)
        thermalSleepAfter = v(.thermalSleepAfter, d.thermalSleepAfter)
        sleepWhenDone = v(.sleepWhenDone, d.sleepWhenDone)
        sleepWhenDoneDelay = v(.sleepWhenDoneDelay, d.sleepWhenDoneDelay)
        waitForYouSeconds = v(.waitForYouSeconds, d.waitForYouSeconds)
        awayAfterIdle = v(.awayAfterIdle, d.awayAfterIdle)
        staleAfter = v(.staleAfter, d.staleAfter)
        staleAfterInFlight = v(.staleAfterInFlight, d.staleAfterInFlight)
        phoneApprovals = v(.phoneApprovals, d.phoneApprovals)
        notifyOnFinish = v(.notifyOnFinish, d.notifyOnFinish)
        finishMinSeconds = v(.finishMinSeconds, d.finishMinSeconds)
        approvalTimeout = v(.approvalTimeout, d.approvalTimeout)
        ntfy = v(.ntfy, d.ntfy)
    }
}

public struct NtfySettings: Codable, Equatable, Sendable {
    public var server = "https://ntfy.sh"
    /// Topic your phone subscribes to. Empty = phone off.
    public var alertTopic = ""
    /// Topic the Approve/Deny buttons post to; only Clamped reads it.
    public var replyTopic = ""
    public init() {}
    public var isConfigured: Bool { !alertTopic.isEmpty && !replyTopic.isEmpty }
}
