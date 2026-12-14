import Foundation

/// Music services by their Sonos service ID (the sid in a link).
enum SonosServices {
    static let byID: [String: String] = ["254": "TuneIn", "333": "TuneIn", "284": "YouTube Music", "303": "Sonos Radio", "160": "SoundCloud", "239": "Audible", "201": "Amazon Music", "236": "Pandora", "181": "Mixcloud",
                                         // Spotify is 9 in the US and 12 elsewhere (2.23; not yet seen on Dean's speakers).
                                         "9": "Spotify", "12": "Spotify"]

    /// The service a link belongs to, from its sid ("…?sid=284&…" is YouTube Music).
    static func name(ofURI uri: String) -> String? {
        guard let query = uri.split(separator: "?", maxSplits: 1).last, uri.contains("?") else { return nil }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == "sid" { return byID[String(parts[1])] }
        }
        return nil
    }

    /// Services whose stations play real tracks, one after another: Pandora (1.98) and Amazon
    /// Music (2.41, whose stations and shuffle-only playlists arrive as radio).
    static let trackStations: Set<String> = ["Pandora", "Amazon Music"]

    /// Radio that lets you skip to the next song while staying on the station, and that shows
    /// the song on top with the station's name below. Forward only, and the services limit how
    /// many skips an hour on free accounts.
    static func stationAllowsSkip(_ uri: String) -> Bool {
        guard PlayingText.isStation(uri), let name = name(ofURI: uri) else { return false }
        return trackStations.contains(name)
    }

    /// How a service is named under the title.
    static func label(_ service: String) -> String {
        switch service {
        case "TuneIn": return "TuneIn Radio"
        case "Other": return ""
        default: return service
        }
    }
}

/// Which Channel the app last started in each room, so the line under a playlist's track can
/// name the Channel even after the app restarts or you look at another room. Kept in the App
/// Group store, so the widget can read it once the app is signed with the paid team.
enum ChannelMemory {
    struct Entry: Codable, Equatable {
        var title: String
        var service: String
        /// The Channel's link (2.42), so the widget can tell a station it's looking at is this one.
        /// Optional: entries saved by older builds have none.
        var uri: String?
    }

    /// Per Sonos system (see Household).
    static var key: String { Household.key("startedChannels") }

    /// Room (the group's leading speaker) → the Channel last started there.
    static var all: [String: Entry] {
        get {
            guard let data = AppGroup.defaults.data(forKey: key),
                  let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
            return entries
        }
        set { AppGroup.defaults.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    static func remember(title: String, service: String, room: String, uri: String? = nil) {
        guard !room.isEmpty, !title.isEmpty else { return }
        var entries = all
        entries[room] = Entry(title: title, service: service, uri: uri)
        all = entries
    }

    /// The part of a link that names the station itself ("s24861"), without the scheme or the
    /// service numbers after the "?". Speakers rewrite those numbers (a TuneIn station can come
    /// back under Sonos Radio's), but this part stays.
    static func stationID(in uri: String) -> String? {
        guard let colon = uri.firstIndex(of: ":") else { return nil }
        let rest = uri[uri.index(after: colon)...]
        let id = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return id.isEmpty ? nil : (id.removingPercentEncoding ?? id).lowercased()
    }

    /// The service of the station playing in a room: what the app said when it started this
    /// very station there, else whatever the link names. Empty when neither is known.
    static func stationService(inRoom room: String, stationURI: String) -> String {
        if let entry = all[room], let started = entry.uri, PlayingText.isStation(started),
           let a = stationID(in: started), a == stationID(in: stationURI) {
            return SonosServices.label(entry.service)
        }
        return SonosServices.label(SonosServices.name(ofURI: stationURI) ?? "Other")
    }

    /// The Channel playing from a room's queue, if the app started it and the current track is
    /// still from the same service (if not, something else, like the Sonos app, replaced the queue).
    static func channel(inRoom room: String, trackURI: String) -> String? {
        guard let entry = all[room] else { return nil }
        if let service = SonosServices.name(ofURI: trackURI), service != entry.service { return nil }
        return entry.title
    }

    /// The line under the title, the same everywhere (Now Playing, Lock Screen, widget):
    /// a playlist's Channel name when it's known and isn't just the title again,
    /// otherwise the service ("YouTube Music", "TuneIn Radio").
    static func subtitle(channel: String?, title: String, service: String) -> String {
        if let channel = channel?.trimmingCharacters(in: .whitespaces), !channel.isEmpty,
           channel.localizedCaseInsensitiveCompare(title) != .orderedSame {
            return channel
        }
        return service
    }
}
