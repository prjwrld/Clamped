import XCTest
import ClampedCore
import ClampedSafety

final class PolicyTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 2_000_000)

    func mac(lid: Bool = true, battery: Bool = false, pct: Int? = 80, thermal: Thermal = .nominal,
             locked: Bool = false, idle: Double = 0) -> MacState {
        MacState(batteryPercent: pct, onBattery: battery, lidClosed: lid, thermal: thermal, screenLocked: locked, idleSeconds: idle)
    }
    func run(_ name: String = "proj") -> Run {
        Run(sessionID: name, project: name, cwd: nil, status: .working, statusSince: t0, startedAt: t0, lastEventAt: t0)
    }
    func decide(_ m: MacState, settings s: Settings = Settings(), working: [Run] = [], waiting: [Run] = [],
                helper: Bool = true, g: inout GuardState, at: Date? = nil) -> Plan {
        Policy.decide(settings: s, mac: m, working: working, waiting: waiting, helperAvailable: helper, guards: &g, now: at ?? t0)
    }

    func testNothingRunningHoldsNothing() {
        var g = GuardState()
        let p = decide(mac(), g: &g)
        XCTAssertFalse(p.preventIdleSleep); XCTAssertFalse(p.holdLid); XCTAssertNil(p.sleepNow)
    }

    func testWorkingOnChargerHoldsIdleAndLid() {
        var g = GuardState()
        let p = decide(mac(), working: [run()], g: &g)
        XCTAssertTrue(p.preventIdleSleep); XCTAssertTrue(p.holdLid)
    }

    func testOnBatteryLidHoldNeedsOptIn() {
        var g = GuardState()
        XCTAssertFalse(decide(mac(battery: true), working: [run()], g: &g).holdLid)
        var s = Settings(); s.lidClosedOnBattery = true
        var g2 = GuardState()
        XCTAssertTrue(decide(mac(battery: true), settings: s, working: [run()], g: &g2).holdLid)
    }

    func testNoHelperNoLidHold() {
        var g = GuardState()
        let p = decide(mac(), working: [run()], helper: false, g: &g)
        XCTAssertTrue(p.preventIdleSleep); XCTAssertFalse(p.holdLid)
    }

    func testDisabledDoesNothing() {
        var s = Settings(); s.enabled = false
        var g = GuardState()
        XCTAssertFalse(decide(mac(), settings: s, working: [run()], g: &g).preventIdleSleep)
    }

    func testWorkDoneWithClosedLidSleepsNow() {
        var g = GuardState()
        _ = decide(mac(), working: [run()], g: &g)                 // holding
        let p = decide(mac(), g: &g, at: t0.addingTimeInterval(10)) // all done
        XCTAssertEqual(p.sleepNow, .workDone)
        XCTAssertFalse(p.holdLid)
    }

    func testWorkDoneWithOpenLidJustReleases() {
        var g = GuardState()
        _ = decide(mac(lid: false), working: [run()], g: &g)
        let p = decide(mac(lid: false), g: &g)
        XCTAssertNil(p.sleepNow); XCTAssertFalse(p.preventIdleSleep)
    }

    func testBatteryFloorStopsAndSleepsClosedMac() {
        var s = Settings(); s.lidClosedOnBattery = true
        var g = GuardState()
        let p = decide(mac(battery: true, pct: 25), settings: s, working: [run()], g: &g)
        XCTAssertEqual(p.guardTripped, .batteryFloor)
        XCTAssertEqual(p.sleepNow, .batteryFloor)
        XCTAssertFalse(p.holdLid); XCTAssertFalse(p.preventIdleSleep)
    }

    func testFloorCannotGoBelowHardFloor() {
        var s = Settings(); s.batteryFloorPercent = 2
        XCTAssertEqual(s.effectiveBatteryFloor, 7)
    }

    func testBagLimitAfterTwoHours() {
        var s = Settings(); s.lidClosedOnBattery = true
        var g = GuardState()
        XCTAssertTrue(decide(mac(battery: true), settings: s, working: [run()], g: &g).holdLid)
        let early = decide(mac(battery: true), settings: s, working: [run()], g: &g, at: t0.addingTimeInterval(7199))
        XCTAssertNil(early.guardTripped)
        let p = decide(mac(battery: true), settings: s, working: [run()], g: &g, at: t0.addingTimeInterval(7200))
        XCTAssertEqual(p.guardTripped, .bagLimit); XCTAssertEqual(p.sleepNow, .bagLimit)
    }

    func testPluggingInResetsBagClock() {
        var s = Settings(); s.lidClosedOnBattery = true
        var g = GuardState()
        _ = decide(mac(battery: true), settings: s, working: [run()], g: &g)
        _ = decide(mac(battery: false), settings: s, working: [run()], g: &g, at: t0.addingTimeInterval(3600))
        let p = decide(mac(battery: true), settings: s, working: [run()], g: &g, at: t0.addingTimeInterval(7300))
        XCTAssertNil(p.guardTripped)
    }

    func testStaysHotTenMinutesWithLidClosedSleeps() {
        var g = GuardState()
        _ = decide(mac(thermal: .serious), working: [run()], g: &g)
        XCTAssertNil(decide(mac(thermal: .serious), working: [run()], g: &g, at: t0.addingTimeInterval(599)).guardTripped)
        let p = decide(mac(thermal: .serious), working: [run()], g: &g, at: t0.addingTimeInterval(600))
        XCTAssertEqual(p.guardTripped, .tooHot)
    }

    func testOnBatteryHeatLimitIsStricter() {
        var s = Settings(); s.lidClosedOnBattery = true
        var g = GuardState()
        _ = decide(mac(battery: true, thermal: .fair), settings: s, working: [run()], g: &g)
        let p = decide(mac(battery: true, thermal: .fair), settings: s, working: [run()], g: &g, at: t0.addingTimeInterval(600))
        XCTAssertEqual(p.guardTripped, .tooHot)
    }

    func testHotWithLidOpenIsNotOurJob() {
        var g = GuardState()
        _ = decide(mac(lid: false, thermal: .serious), working: [run()], g: &g)
        XCTAssertNil(decide(mac(lid: false, thermal: .serious), working: [run()], g: &g, at: t0.addingTimeInterval(3600)).guardTripped)
    }

    func testCriticalHeatSleepsImmediately() {
        var g = GuardState()
        XCTAssertEqual(decide(mac(thermal: .critical), working: [run()], g: &g).sleepNow, .criticalHeat)
    }

    func testFinishedWhileAwayWithLidOpenSleepsAfterDelay() {
        var g = GuardState()
        _ = decide(mac(lid: false, locked: true), working: [run()], g: &g)
        XCTAssertNil(decide(mac(lid: false, locked: true), g: &g, at: t0.addingTimeInterval(119)).sleepNow)
        XCTAssertEqual(decide(mac(lid: false, locked: true), g: &g, at: t0.addingTimeInterval(120)).sleepNow, .workDone)
        XCTAssertNil(decide(mac(lid: false, locked: true), g: &g, at: t0.addingTimeInterval(200)).sleepNow, "only once")
    }

    func testFinishedWhileYouAreHereDoesNotSleep() {
        var g = GuardState()
        _ = decide(mac(lid: false), working: [run()], g: &g)
        XCTAssertNil(decide(mac(lid: false), g: &g, at: t0.addingTimeInterval(500)).sleepNow)
        // walking away later doesn't trigger it either: you saw the result
        XCTAssertNil(decide(mac(lid: false, locked: true), g: &g, at: t0.addingTimeInterval(900)).sleepNow)
    }

    func testSleepWhenDoneCanBeTurnedOff() {
        var s = Settings(); s.sleepWhenDone = false
        var g = GuardState()
        _ = decide(mac(lid: false, locked: true), settings: s, working: [run()], g: &g)
        XCTAssertNil(decide(mac(lid: false, locked: true), settings: s, g: &g, at: t0.addingTimeInterval(600)).sleepNow)
    }

    func testBatteryFloorWhileAwayWithLidOpenSleeps() {
        var g = GuardState()
        let p = decide(mac(lid: false, battery: true, pct: 20, locked: true), working: [run()], g: &g)
        XCTAssertEqual(p.sleepNow, .batteryFloor)
    }

    func testNobodyAnsweredIsNotCalledWorkDone() {
        var g = GuardState()
        _ = decide(mac(), waiting: [run()], g: &g)                          // holding the closed lid
        let p = Policy.decide(settings: Settings(), mac: mac(), working: [], waiting: [], helperAvailable: true,
                              guards: &g, now: t0.addingTimeInterval(400), unanswered: true)
        XCTAssertEqual(p.sleepNow, .unanswered)
    }

    func testAway() {
        let s = Settings()
        XCTAssertTrue(Policy.isAway(mac(lid: true), settings: s))
        XCTAssertTrue(Policy.isAway(mac(lid: false, locked: true), settings: s))
        XCTAssertTrue(Policy.isAway(mac(lid: false, idle: 120), settings: s))
        XCTAssertFalse(Policy.isAway(mac(lid: false, idle: 119), settings: s))
    }
}
