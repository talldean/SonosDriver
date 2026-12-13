import Foundation

/// A Channel as the widgets know it: enough to find ones like what's playing (2.46).
struct WidgetChannel: Codable, Equatable, Identifiable {
    var uri: String
    var title: String
    var service: String
    var genre: String
    var art: URL?
    var id: String { uri }
}

/// The app's Channels, handed to the widgets through the shared store, most played first.
/// Only what's visible in the app: nothing from a source or genre hidden in Settings, so a
/// widget can never suggest one. The wide Extra Large widget uses it for "Similar Listens"
/// (Dean, 2.46): Channels like the one playing now, worked out in the widget so the row keeps
/// up with the speakers while the app is closed.
enum WidgetCatalog {
    /// Plenty for picking four; keeps the shared store small.
    static let limit = 300

    /// Each Sonos system has its own (see Household).
    static var key: String { Household.key("widgetCatalog") }

    /// True when the list differs from what was saved, so widgets reload only for a real change.
    @discardableResult
    static func save(_ list: [WidgetChannel], to defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard list != load(from: defaults) else { return false }
        defaults.set(try? JSONEncoder().encode(list), forKey: key)
        return true
    }

    static func load(from defaults: UserDefaults = AppGroup.defaults) -> [WidgetChannel] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([WidgetChannel].self, from: data)) ?? []
    }

    /// Which Channel a room is playing, if it's one of the app's.
    /// - sourceURI: what the speaker says it's playing (a station's link, or the queue).
    /// - channelName: the Channel name the widget shows under a playlist's track, if any.
    /// - started: the link of the Channel the app last started in that room, if known.
    static func playing(in catalog: [WidgetChannel], sourceURI: String, channelName: String, started: String?) -> WidgetChannel? {
        if PlayingText.isStation(sourceURI) {
            if let exact = catalog.first(where: { $0.uri == sourceURI }) { return exact }
            // Speakers rewrite a station's service numbers; the station's own ID stays.
            guard let id = ChannelMemory.stationID(in: sourceURI) else { return nil }
            return catalog.first { PlayingText.isStation($0.uri) && ChannelMemory.stationID(in: $0.uri) == id }
        }
        // A playlist plays from the queue, which doesn't say which Channel filled it. The name
        // under the track is the Channel the app started, when that still holds.
        let name = channelName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        if let started, let match = catalog.first(where: { $0.uri == started }),
           match.title.localizedCaseInsensitiveCompare(name) == .orderedSame { return match }
        return catalog.first { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    /// Channels like the one playing: the same genre first, then the same service, then (so the
    /// row is never short) the most played of the rest. Never the one playing, and never one
    /// in `excluding` (what the widget already shows elsewhere).
    static func similar(to playing: WidgetChannel, in catalog: [WidgetChannel], excluding: Set<String> = [], count: Int) -> [WidgetChannel] {
        let pool = catalog.filter { $0.uri != playing.uri && !excluding.contains($0.uri) }
        let sameGenre = pool.filter { $0.genre == playing.genre }
        let sameService = pool.filter { $0.genre != playing.genre && $0.service == playing.service }
        let rest = pool.filter { $0.genre != playing.genre && $0.service != playing.service }
        return Array((sameGenre + sameService + rest).prefix(count))
    }
}
