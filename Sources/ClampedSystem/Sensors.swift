import Foundation
import IOKit
import IOKit.ps
import CoreGraphics
import ClampedSafety

/// A snapshot of the Mac's state, read from public macOS APIs.
public struct SensorReading: Codable, Equatable, Sendable {
    public var batteryPercent: Int?
    public var onBattery: Bool
    public var lidClosed: Bool
    public var thermal: Thermal
    public var screenLocked: Bool
    public var idleSeconds: Double

    public init(batteryPercent: Int?, onBattery: Bool, lidClosed: Bool, thermal: Thermal,
                screenLocked: Bool, idleSeconds: Double) {
        self.batteryPercent = batteryPercent; self.onBattery = onBattery; self.lidClosed = lidClosed
        self.thermal = thermal; self.screenLocked = screenLocked; self.idleSeconds = idleSeconds
    }
}

public enum Sensors {
    public static func read() -> SensorReading {
        let (pct, onBattery) = battery()
        return SensorReading(batteryPercent: pct, onBattery: onBattery, lidClosed: lidClosed(),
                             thermal: thermal(), screenLocked: screenLocked(), idleSeconds: idleSeconds())
    }

    /// Battery percent (nil on a desktop Mac) and whether the Mac runs on battery.
    public static func battery() -> (Int?, Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, false)
        }
        let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        let onBattery = providing == kIOPSBatteryPowerValue
        for src in list {
            guard let d = IOPSGetPowerSourceDescription(info, src)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (Int((Double(cur) / Double(max) * 100).rounded()), onBattery)
        }
        return (nil, onBattery)
    }

    /// Lid state from the power-management root (AppleClamshellState).
    public static func lidClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString,
                                                    kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (value as? Bool) ?? false
    }

    public static func thermal() -> Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    /// Only meaningful in a logged-in user's session (LaunchAgent), not in the root helper.
    public static func screenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// Seconds since the last keyboard/mouse input (IOHIDSystem HIDIdleTime, in nanoseconds).
    public static func idleSeconds() -> Double {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        guard let v = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString,
                                                      kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
        else { return 0 }
        return v.doubleValue / 1_000_000_000
    }
}
