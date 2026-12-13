import Foundation

/// "Lock Screen Turn-On Time" (Dean, 2.36): at a set time every day the controller is added to
/// the Lock Screen, as a morning reminder that the music is one tap away.
///
/// iOS 26 can start a Live Activity at a date without a push server
/// (`Activity.request(…start:)`), but only one that the app asked for earlier, from the
/// foreground or from a Lock Screen button. So the app keeps the next day's one scheduled
/// whenever it runs; `LiveActivityController.syncWake` does that with the values here.
enum LockScreenWake {
    static let onKey = "lockScreenWake.on"
    static let minutesKey = "lockScreenWake.minutes"
    /// The scheduled Live Activity's ID and start time, so a later launch can find it again.
    static let activityKey = "lockScreenWake.activityID"
    static let fireDateKey = "lockScreenWake.fireDate"

    static let defaultMinutes = 7 * 60   // 7:00 AM

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: onKey)
    }

    /// The time moves in quarter hours: :00, :15, :30, :45 (Dean, 2.50).
    static let step = 15

    /// Minutes after midnight, kept inside one day and on a quarter hour.
    static func minutes(_ defaults: UserDefaults = .standard) -> Int {
        guard let stored = defaults.object(forKey: minutesKey) as? Int else { return defaultMinutes }
        return onTheQuarter(stored)
    }

    /// The nearest quarter hour, from 0:00 to 23:45.
    static func onTheQuarter(_ minutes: Int) -> Int {
        let inDay = min(max(minutes, 0), 24 * 60 - 1)
        return min((inDay + step / 2) / step * step, 24 * 60 - step)
    }

    /// The next time the clock reads `minutes` after midnight, strictly after `now`.
    static func nextFire(minutes: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        let parts = DateComponents(hour: minutes / 60, minute: minutes % 60, second: 0)
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }

    /// When the controller should next turn on; nil when the setting is off.
    static func wanted(_ defaults: UserDefaults = .standard, after now: Date, calendar: Calendar = .current) -> Date? {
        guard isOn(defaults) else { return nil }
        return nextFire(minutes: minutes(defaults), after: now, calendar: calendar)
    }

    // MARK: What's scheduled right now

    static func scheduled(_ defaults: UserDefaults = .standard) -> (id: String, fire: Date)? {
        guard let id = defaults.string(forKey: activityKey),
              let seconds = defaults.object(forKey: fireDateKey) as? Double else { return nil }
        return (id, Date(timeIntervalSince1970: seconds))
    }

    static func setScheduled(id: String, fire: Date, in defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: activityKey)
        defaults.set(fire.timeIntervalSince1970, forKey: fireDateKey)
    }

    static func clearScheduled(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: activityKey)
        defaults.removeObject(forKey: fireDateKey)
    }

    // MARK: Time picker

    /// Every quarter hour of the day, as minutes after midnight: 0, 15, … 1425.
    static let choices = Array(stride(from: 0, to: 24 * 60, by: step))

    /// "7:15 AM" (or "07:15" on a 24-hour phone).
    static func label(forMinutes minutes: Int, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.locale = locale
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        return date(forMinutes: minutes, calendar: calendar).formatted(style)
    }

    /// The setting as a time today, for the picker in Settings.
    static func date(forMinutes minutes: Int, calendar: Calendar = .current, now: Date = Date()) -> Date {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now) ?? now
    }

    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
