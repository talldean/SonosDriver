import Foundation

/// The sleep timer (2.09): the moon button in the player. The timer itself lives on the speaker
/// (Sonos's own sleep timer), so it still stops the music if the phone is locked, dead or gone.
/// The app adds the countdown and, while it's awake, a slow fade over the last few minutes.
enum SleepTimer {
    /// The choices in the "How long until sleep?" menu, in minutes.
    static let choices = [15, 30, 45, 60]
    /// What "add time" adds, in minutes.
    static let extraMinutes = 15
    /// The volume comes down over this many seconds before the music stops.
    static let fadeSeconds = 180
    /// The fade ends at this share of the starting volume, so the stop isn't a sudden silence.
    static let fadeFloor = 0.1

    /// 1800 → "00:30:00", the form the speaker wants.
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }

    /// The speaker's answer ("0:29:58", or empty when no timer is set) as seconds; nil = no timer.
    static func remaining(_ reply: String) -> Int? {
        guard let seconds = NowPlaying.seconds(reply.trimmingCharacters(in: .whitespaces)), seconds > 0 else { return nil }
        return seconds
    }

    /// Seconds until the current track ends; nil when it has no length (radio).
    static func secondsLeft(position: String, duration: String) -> Int? {
        guard let at = NowPlaying.seconds(position), let length = NowPlaying.seconds(duration), length > 0 else { return nil }
        return max(0, length - at)
    }

    /// The countdown on the button: "29:41", and "2h 05m" once it's too long for minutes.
    static func countdown(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 100 * 60 { return String(format: "%dh %02dm", s / 3600, (s / 60) % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The volume to be at with `remaining` seconds to go: the starting volume until the fade
    /// begins, then a straight line down to a tenth of it. Never below 1, never above the start.
    static func fadedVolume(start: Int, remaining: Int, fade: Int = fadeSeconds) -> Int {
        guard start > 1, fade > 0, remaining < fade else { return start }
        let share = fadeFloor + (1 - fadeFloor) * Double(max(0, remaining)) / Double(fade)
        return min(start, max(1, Int((Double(start) * share).rounded())))
    }

    /// What the app remembers about a timer it set, so it can fade and then put the volume back,
    /// even if that has to wait until the next time the app is opened.
    struct Fade: Codable, Equatable {
        /// The room (the group's main speaker) the timer was set in.
        var room: String
        /// False for "end of this track" and after the volume is changed by hand: no fade.
        var fades: Bool
        /// The volume before the fade began; nil until it begins.
        var startVolume: Int?
        /// The last volume the fade set, to tell whether someone has changed it since.
        var lastSet: Int?

        static var key: String { Household.key("sleepFade") }

        static func load(from defaults: UserDefaults = .standard) -> Fade? {
            guard let data = defaults.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Fade.self, from: data)
        }

        static func save(_ fade: Fade?, to defaults: UserDefaults = .standard) {
            if let fade, let data = try? JSONEncoder().encode(fade) { defaults.set(data, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }

    /// How far a volume read back from the speakers may be from what the fade set and still
    /// count as untouched (a group's volume is an average, so it can come back a point off).
    static let untouchedMargin = 2

    /// One look at the room (every 2 seconds while the app is awake): what to remember next, and
    /// a volume to send, if any.
    /// - While the timer's last minutes run and music plays: step the volume down.
    /// - Volume changed by someone else mid-fade: stop fading and leave their volume alone.
    /// - Timer finished, turned off, pushed back out, or music paused: put the volume back, but
    ///   only if it's still where the fade left it.
    static func step(_ fade: Fade, remaining: Int?, volume: Int, isPlaying: Bool) -> (fade: Fade?, send: Int?) {
        var next = fade
        if let last = next.lastSet, next.startVolume != nil, abs(volume - last) > untouchedMargin {
            next.fades = false
            next.startVolume = nil
            next.lastSet = nil
            return (remaining == nil ? nil : next, nil)
        }
        if let remaining, next.fades, isPlaying, remaining < fadeSeconds {
            let start = next.startVolume ?? volume
            let target = fadedVolume(start: start, remaining: remaining)
            next.startVolume = start
            guard target < volume else {
                if next.lastSet == nil { next.lastSet = volume }
                return (next, nil)
            }
            next.lastSet = target
            return (next, target)
        }
        let start = next.startVolume
        next.startVolume = nil
        next.lastSet = nil
        let send = start.flatMap { $0 > volume ? $0 : nil }
        return (remaining == nil ? nil : next, send)
    }
}
