import XCTest
import ClampedSafety

/// The root helper's rules. These are the tests that protect the hardware.
final class HelperSafetyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func inputs(heartbeatAgo: Double?, hold: Bool = true, disabled: Bool = true, lid: Bool = true,
                battery: Bool = false, pct: Int? = 80, thermal: Thermal = .nominal) -> HelperInputs {
        HelperInputs(now: t0, lastHeartbeat: heartbeatAgo.map { t0.addingTimeInterval(-$0) }, holdRequested: hold,
                     currentlyDisabled: disabled, lidClosed: lid, onBattery: battery, batteryPercent: pct, thermal: thermal)
    }

    func testFreshHeartbeatHoldsLid() {
        let d = HelperSafety.decide(inputs(heartbeatAgo: 5))
        XCTAssertTrue(d.disableSleep); XCTAssertFalse(d.sleepNow)
    }

    func testFreshHeartbeatWithoutHoldReleases() {
        XCTAssertFalse(HelperSafety.decide(inputs(heartbeatAgo: 5, hold: false)).disableSleep)
    }

    func testWatchdogReleasesAndSleepsClosedMacAfter30s() {
        let d = HelperSafety.decide(inputs(heartbeatAgo: 31))
        XCTAssertFalse(d.disableSleep)
        XCTAssertTrue(d.sleepNow, "a closed Mac we were holding must go to sleep when the service goes quiet")
        XCTAssertEqual(d.reason, "watchdog: no heartbeat")
    }

    func testWatchdogBoundaryAt30sStillHolds() {
        XCTAssertTrue(HelperSafety.decide(inputs(heartbeatAgo: 30)).disableSleep)
    }

    func testWatchdogDoesNotSleepAnOpenMac() {
        let d = HelperSafety.decide(inputs(heartbeatAgo: 120, lid: false))
        XCTAssertFalse(d.disableSleep); XCTAssertFalse(d.sleepNow)
    }

    func testHeartbeatFromTheFutureIsNotFresh() {
        // Clock jumps must not keep the hold alive.
        XCTAssertFalse(HelperSafety.decide(inputs(heartbeatAgo: -100)).disableSleep)
    }

    func testNeverHeardFromServiceDoesNothingDrastic() {
        let d = HelperSafety.decide(inputs(heartbeatAgo: nil, disabled: false))
        XCTAssertFalse(d.disableSleep); XCTAssertFalse(d.sleepNow)
    }

    func testHardBatteryFloorOverridesFreshHeartbeat() {
        let d = HelperSafety.decide(inputs(heartbeatAgo: 1, battery: true, pct: 7))
        XCTAssertFalse(d.disableSleep); XCTAssertTrue(d.sleepNow)
    }

    func testLowBatteryOnChargerIsFine() {
        XCTAssertTrue(HelperSafety.decide(inputs(heartbeatAgo: 1, battery: false, pct: 5)).disableSleep)
    }

    func testCriticalHeatOverridesEverything() {
        let d = HelperSafety.decide(inputs(heartbeatAgo: 1, thermal: .critical))
        XCTAssertFalse(d.disableSleep); XCTAssertTrue(d.sleepNow)
    }
}
