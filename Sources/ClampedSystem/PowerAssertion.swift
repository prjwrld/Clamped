import Foundation
import IOKit.pwr_mgt

/// Holds a "don't idle-sleep" request while agents work. The display may still turn off.
public final class IdleSleepAssertion {
    private var id: IOPMAssertionID = 0
    private let lock = NSLock()
    public private(set) var isHeld = false

    public init() {}

    public func set(_ hold: Bool, reason: String) {
        lock.lock(); defer { lock.unlock() }
        if hold == isHeld { return }
        if hold {
            var newID: IOPMAssertionID = 0
            let r = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                reason as CFString, &newID)
            if r == kIOReturnSuccess { id = newID; isHeld = true }
        } else {
            IOPMAssertionRelease(id)
            id = 0
            isHeld = false
        }
    }

    deinit { if isHeld { IOPMAssertionRelease(id) } }
}
