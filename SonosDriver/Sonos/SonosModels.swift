import Foundation

struct SonosPlayer: Identifiable, Hashable {
    let id: String      // RINCON_xxx
    let name: String    // room name
    let host: String
}

struct SonosGroup: Identifiable, Hashable {
    let id: String
    let coordinator: SonosPlayer
    let members: [SonosPlayer]

    /// "Kitchen" or "Kitchen + 2"
    var displayName: String {
        let others = members.filter { $0.id != coordinator.id }
        let distinct = Set(others.map(\.name)).subtracting([coordinator.name])
        return distinct.isEmpty ? coordinator.name : "\(coordinator.name) + \(distinct.count)"
    }

    var roomNames: String {
        var seen = Set<String>()
        return members.map(\.name).filter { seen.insert($0).inserted }.joined(separator: ", ")
    }
}

enum PlaybackState: String {
    case playing = "PLAYING", paused = "PAUSED_PLAYBACK", stopped = "STOPPED", transitioning = "TRANSITIONING", unknown
}

struct NowPlaying: Equatable {
    var state: PlaybackState = .unknown
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var albumArtURL: URL?
    var volume: Int = 0
    var isMuted = false
    var sourceURI = ""   // what the room is playing: a station URI, or the queue
    var trackURI = ""    // the current track; for a queue this still says which service it's from
    var trackCount = 0   // tracks in what's playing (GetMediaInfo NrTracks); 0 = unknown
    var playMode = ""    // GetTransportSettings PlayMode, e.g. NORMAL, REPEAT_ALL, SHUFFLE
    /// Raw fields from the speaker, shown under Settings → Diagnostics.
    var raw: [(String, String)] = []

    static func == (a: NowPlaying, b: NowPlaying) -> Bool {
        a.state == b.state && a.title == b.title && a.artist == b.artist && a.album == b.album
            && a.albumArtURL == b.albumArtURL && a.volume == b.volume && a.isMuted == b.isMuted
            && a.sourceURI == b.sourceURI && a.trackURI == b.trackURI && a.trackCount == b.trackCount && a.playMode == b.playMode && a.raw.map(\.1) == b.raw.map(\.1)
    }

    var isStation: Bool { Listen.kind(for: sourceURI) == .station }

    var isPlaying: Bool { state == .playing || state == .transitioning }

    var isRepeating: Bool { PlayMode.repeats(playMode) }
    /// Playing from the Sonos queue (playlists, albums, songs), the only thing repeat applies to.
    var isQueue: Bool { sourceURI.hasPrefix("x-rincon-queue:") }
}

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
}
