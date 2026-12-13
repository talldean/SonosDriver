import Foundation

/// The "what's playing" words, worked out one way for the app, the Lock Screen and the widget
/// (Dean, 1.81: the widget should match the app).
enum PlayingText {
    /// Links that are a live stream (radio), not something with tracks.
    static let streamPrefixes = ["x-sonosapi-stream:", "x-sonosapi-radio:", "x-rincon-mp3radio:", "x-sonosapi-hls:", "aac:", "hls-radio:"]

    static func isStation(_ uri: String) -> Bool { streamPrefixes.contains(where: uri.hasPrefix) }

    struct Lines: Equatable {
        var title = ""    // a playlist's track, or a station's name; empty when nothing is loaded
        var artist = ""   // a track's artist, or the song a station says it's playing
        var album = ""
        var isRadio = false
        /// The station's name, when the title is the song instead (Pandora, 1.99). Else empty.
        var station = ""
    }

    /// - sourceURI: what the room is playing (GetMediaInfo CurrentURI): a station, or the queue.
    /// - source: the station or container's metadata; track: the current track's metadata.
    static func lines(sourceURI: String, source: DIDLItem?, track: DIDLItem?) -> Lines {
        var lines = Lines()
        let streamContent = track?.streamContent ?? ""
        if isStation(sourceURI) || !streamContent.isEmpty {
            // Radio: the top line is always the station's name. Stations push all sorts of things into
            // the track fields (file names, promo IDs like "bump_sonic_promo"), so only real names are used.
            lines.isRadio = true
            let names = [source?.title, track?.title, track?.album].compactMap { $0 }
            lines.title = names.first(where: isDisplayName) ?? "Radio"
            // Second line: the current song, when the station sends a real one.
            var songs = [streamContent]
            if let creator = track?.creator, let title = track?.title,
               isDisplayName(creator), isDisplayName(title), creator != lines.title, title != lines.title {
                songs.append("\(creator) - \(title)")
            }
            lines.artist = songs.first { isDisplayName($0) && $0 != lines.title } ?? ""
            // Pandora and Amazon Music play real tracks: show them like a playlist (Dean, 1.99
            // and 2.41), the song on top and the station's name where a playlist's Channel name goes.
            if SonosServices.stationAllowsSkip(sourceURI), let track, let creator = track.creator,
               isDisplayName(track.title), isDisplayName(creator), track.title != lines.title {
                lines.station = lines.title
                lines.title = track.title
                lines.artist = creator
                lines.album = track.album ?? ""
            }
        } else if let track {
            lines.title = isDisplayName(track.title) ? track.title : (source?.title ?? "")
            lines.artist = track.creator ?? ""
            lines.album = track.album ?? ""
        }
        return lines
    }

    /// True for text fit to show as a name: not a link, a placeholder, a file name or an ID.
    static func isDisplayName(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.hasPrefix("x-") || t.hasPrefix("ZPSTR_") || t.contains("://") { return false }
        if looksLikeStreamName(t) { return false }
        if !t.contains(" ") && t.contains("_") { return false }   // snake_case IDs
        return true
    }

    /// True for titles that are really a stream's file name, like "wrct-hi.mp3".
    static func looksLikeStreamName(_ title: String) -> Bool {
        let lower = title.lowercased()
        guard !lower.contains(" ") else { return false }
        return [".mp3", ".aac", ".m3u", ".m3u8", ".pls", ".ogg", ".flac", ".asx", "/stream", ".aacp"]
            .contains { lower.hasSuffix($0) || lower.contains($0 + "?") }
    }
}
