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
    /// Raw fields from the speaker, shown under Settings → Diagnostics.
    var raw: [(String, String)] = []

    static func == (a: NowPlaying, b: NowPlaying) -> Bool {
        a.state == b.state && a.title == b.title && a.artist == b.artist && a.album == b.album
            && a.albumArtURL == b.albumArtURL && a.volume == b.volume && a.isMuted == b.isMuted
            && a.sourceURI == b.sourceURI && a.trackURI == b.trackURI && a.trackCount == b.trackCount && a.raw.map(\.1) == b.raw.map(\.1)
    }

    var isStation: Bool { Listen.kind(for: sourceURI) == .station }

    var isPlaying: Bool { state == .playing || state == .transitioning }
}
