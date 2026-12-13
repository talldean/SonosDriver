import XCTest
@testable import SonosDriver

/// Lock Screen Turn-On Time (2.36): the setting, and working out when the controller next turns on.
final class LockScreenWakeTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()
    private var defaults: UserDefaults!
    private let suite = "LockScreenWakeTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int, second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    func testLaterTodayWhenTheTimeHasNotCome() {
        XCTAssertEqual(LockScreenWake.nextFire(minutes: 7 * 60, after: date(13, 6, 30), calendar: calendar), date(13, 7, 0))
    }

    func testTomorrowOnceTheTimeHasPassed() {
        XCTAssertEqual(LockScreenWake.nextFire(minutes: 7 * 60, after: date(13, 8, 0), calendar: calendar), date(14, 7, 0))
    }

    func testTomorrowAtTheExactTime() {
        // Just fired: the next one is a day away, not now.
        XCTAssertEqual(LockScreenWake.nextFire(minutes: 7 * 60, after: date(13, 7, 0), calendar: calendar), date(14, 7, 0))
    }

    func testMinutesPastTheHour() {
        XCTAssertEqual(LockScreenWake.nextFire(minutes: 6 * 60 + 45, after: date(13, 23, 59), calendar: calendar), date(14, 6, 45))
    }

    func testOffByDefaultAndSevenWhenTurnedOn() {
        XCTAssertFalse(LockScreenWake.isOn(defaults))
        XCTAssertNil(LockScreenWake.wanted(defaults, after: date(13, 6, 0), calendar: calendar))
        defaults.set(true, forKey: LockScreenWake.onKey)
        XCTAssertEqual(LockScreenWake.minutes(defaults), 7 * 60)
        XCTAssertEqual(LockScreenWake.wanted(defaults, after: date(13, 6, 0), calendar: calendar), date(13, 7, 0))
    }

    func testAChosenTimeIsUsedAndKeptInsideOneDay() {
        defaults.set(true, forKey: LockScreenWake.onKey)
        defaults.set(5 * 60 + 30, forKey: LockScreenWake.minutesKey)
        XCTAssertEqual(LockScreenWake.wanted(defaults, after: date(13, 6, 0), calendar: calendar), date(14, 5, 30))
        defaults.set(5000, forKey: LockScreenWake.minutesKey)
        XCTAssertEqual(LockScreenWake.minutes(defaults), 23 * 60 + 45, "the last quarter hour of the day")
        defaults.set(-3, forKey: LockScreenWake.minutesKey)
        XCTAssertEqual(LockScreenWake.minutes(defaults), 0)
    }

    func testTheTimeSitsOnAQuarterHour() {
        // 2.50 (Dean): :00, :15, :30, :45 only.
        XCTAssertEqual(LockScreenWake.onTheQuarter(7 * 60), 7 * 60)
        XCTAssertEqual(LockScreenWake.onTheQuarter(7 * 60 + 7), 7 * 60)
        XCTAssertEqual(LockScreenWake.onTheQuarter(7 * 60 + 8), 7 * 60 + 15)
        XCTAssertEqual(LockScreenWake.onTheQuarter(7 * 60 + 50), 7 * 60 + 45)
        XCTAssertEqual(LockScreenWake.onTheQuarter(23 * 60 + 59), 23 * 60 + 45)
        // A time saved by 2.36–2.49 on a single minute moves to the nearest one.
        defaults.set(6 * 60 + 52, forKey: LockScreenWake.minutesKey)
        XCTAssertEqual(LockScreenWake.minutes(defaults), 6 * 60 + 45)
    }

    func testThePickerListsEveryQuarterHour() {
        XCTAssertEqual(LockScreenWake.choices.count, 96)
        XCTAssertEqual(LockScreenWake.choices.first, 0)
        XCTAssertEqual(LockScreenWake.choices.last, 23 * 60 + 45)
        XCTAssertTrue(LockScreenWake.choices.contains(LockScreenWake.defaultMinutes))
        let label = LockScreenWake.label(forMinutes: 7 * 60 + 15, calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(label.contains("7:15"), label)
        XCTAssertTrue(label.contains("AM"), label)
    }

    func testScheduledIsRememberedAndCleared() {
        XCTAssertNil(LockScreenWake.scheduled(defaults))
        LockScreenWake.setScheduled(id: "abc", fire: date(14, 7, 0), in: defaults)
        XCTAssertEqual(LockScreenWake.scheduled(defaults)?.id, "abc")
        XCTAssertEqual(LockScreenWake.scheduled(defaults)?.fire, date(14, 7, 0))
        LockScreenWake.clearScheduled(in: defaults)
        XCTAssertNil(LockScreenWake.scheduled(defaults))
    }

    func testThePickerRoundTrips() {
        let shown = LockScreenWake.date(forMinutes: 6 * 60 + 15, calendar: calendar, now: date(13, 12, 0))
        XCTAssertEqual(shown, date(13, 6, 15))
        XCTAssertEqual(LockScreenWake.minutes(of: shown, calendar: calendar), 6 * 60 + 15)
    }
}
