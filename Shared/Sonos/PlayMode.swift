import Foundation

/// Sonos packs shuffle and repeat into one PlayMode value.
enum PlayMode {
    static func shuffles(_ mode: String) -> Bool { mode.hasPrefix("SHUFFLE") }
    static func repeats(_ mode: String) -> Bool { ["REPEAT_ALL", "REPEAT_ONE", "SHUFFLE", "SHUFFLE_REPEAT_ONE"].contains(mode) }

    /// The PlayMode for these settings. Turning repeat on means repeat the whole playlist.
    static func mode(shuffle: Bool, repeat: Bool) -> String {
        switch (shuffle, `repeat`) {
        case (false, false): return "NORMAL"
        case (false, true): return "REPEAT_ALL"
        case (true, false): return "SHUFFLE_NOREPEAT"
        case (true, true): return "SHUFFLE"
        }
    }

    /// Repeat flipped, shuffle kept as it was.
    static func togglingRepeat(_ mode: String) -> String {
        Self.mode(shuffle: shuffles(mode), repeat: !repeats(mode))
    }

    /// Shuffle flipped, repeat kept as it was.
    static func togglingShuffle(_ mode: String) -> String {
        Self.mode(shuffle: !shuffles(mode), repeat: repeats(mode))
    }
}
