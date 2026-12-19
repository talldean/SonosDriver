import AppIntents
import Foundation
import UIKit

// The Home Screen widget's state and memory. In Shared/ so the app's unit tests can cover it.

// MARK: What the widget shows

/// A suggested Channel as the widget draws it: the app's suggestion plus its downloaded cover.
struct WidgetSuggestionTile: Identifiable {
    var uri: String
    var title: String
    var image: UIImage?
    var id: String { uri }
}

struct WidgetNowPlaying {
    var host = ""            // the group coordinator the buttons talk to
    var room = ""
    var title = ""
    var subtitle = ""
    var isPlaying = false
    var isQueue = false      // playlists: track buttons and repeat
    var playMode = ""
    var volume = 0
    var isMuted = false
    var artwork: UIImage?
    var problem: String?     // shown instead of a title when the speakers can't be reached
    /// Set when the speakers can't be reached but the widget remembers what it last showed: why
    /// (the problem's words). The view shows that last look dimmed, with this line on it, instead of
    /// a big empty widget (Dean, Dec 19). Never saved in the cache.
    var offline: String?
    var canSkipForward = false   // next track: playlists, and stations that allow a skip (Pandora)
    var sleepEndsAt: Date?       // when the room's sleep timer runs out; nil when none is set
    var suggestions: [WidgetSuggestionTile] = []   // from the app, when the shared store works; for the Large and Extra Large widgets
    /// Channels like the one playing, for the wide Extra Large widget (2.46). Empty when the
    /// widget can't tell which Channel is playing.
    var similar: [WidgetSuggestionTile] = []
    /// What the speaker says it's playing (a station's link, or the queue); set by setText.
    var sourceURI = ""

    var isRepeating: Bool { PlayMode.repeats(playMode) }
    var isShuffling: Bool { PlayMode.shuffles(playMode) }

    /// What a button press should show right away (nil for presses we can't predict, like skips).
    func predicted(after action: WidgetAction) -> WidgetNowPlaying? {
        var np = self
        switch action {
        case .playPause: np.isPlaying.toggle()
        case .toggleRepeat: np.playMode = PlayMode.togglingRepeat(playMode)
        case .toggleShuffle: np.playMode = PlayMode.togglingShuffle(playMode)
        case .toggleMute: np.isMuted.toggle()
        case .volumeUp: np.volume = GroupPresets.limited(volume + 5)
        case .volumeDown: np.volume = max(0, volume - 5)
        case .nextTrack, .previousTrack, .refresh: return nil
        }
        return np
    }
}

extension WidgetNowPlaying {
    /// Sets the title and the line under it from the speaker's replies (GetPositionInfo and
    /// GetMediaInfo), and whether it's a playlist. Returns the cover art's path, if any.
    /// Here, not in the widget, so the app's unit tests can feed it captured replies.
    @discardableResult
    mutating func setText(position: [String: String], media: [String: String], room: String) -> String? {
        sourceURI = media["CurrentURI"] ?? ""
        isQueue = sourceURI.hasPrefix("x-rincon-queue:")
        canSkipForward = isQueue || SonosServices.stationAllowsSkip(media["CurrentURI"] ?? "")
        let source = DIDLParser.parse(media["CurrentURIMetaData"] ?? "").first
        let track = DIDLParser.parse(position["TrackMetaData"] ?? "").first
        // The same words as the app (Shared/PlayingText): the same junk filter for station
        // names and songs, and "Nothing playing" when nothing is loaded.
        let lines = PlayingText.lines(sourceURI: media["CurrentURI"] ?? "", source: source, track: track)
        title = lines.title
        if isQueue {
            // The track on top, the playlist Channel's name under it (else the service).
            // The widget learns the Channel from the app via the App Group.
            let trackURI = position["TrackURI"] ?? ""
            subtitle = ChannelMemory.subtitle(channel: ChannelMemory.channel(inRoom: room, trackURI: trackURI),
                                              title: title,
                                              service: SonosServices.label(SonosServices.name(ofURI: trackURI) ?? "Other"))
        } else {
            // Radio: the station's name on top and its service below ("TuneIn Radio"), the same as
            // the app and the Lock Screen (Dean, 2.42; it was the current song before).
            // Pandora and Amazon Music: the song is on top, so the station's name goes below,
            // like a playlist's Channel.
            subtitle = lines.station.isEmpty
                ? ChannelMemory.stationService(inRoom: room, stationURI: media["CurrentURI"] ?? "")
                : lines.station
        }
        if title.isEmpty { title = "Nothing playing" }
        return track?.albumArtURI ?? source?.albumArtURI
    }
}

/// The widget's memory of what it last showed, per speaker, in its own UserDefaults (the intent
/// and the timeline both run in the widget extension, so they share it). A button press saves its
/// predicted look here with a hold time; until then the widget shows that instead of asking the
/// speakers, which can take a few seconds to report the change.
enum WidgetCache {
    static let hold: TimeInterval = 8

    private struct Stored: Codable {
        var host, room, title, subtitle, playMode: String
        var isPlaying, isQueue, isMuted: Bool
        var volume: Int
        var artwork: Data?
        var heldUntil: Date?
        var canSkipForward: Bool?   // 1.98; missing in what older builds saved
        var sleepEndsAt: Date?      // 2.10
        // 2.27's "others" (Other Rooms, removed Dec 15) may still be in an old cache; decoding skips it.
        var suggestions: [StoredTile]?   // 2.29
        var similar: [StoredTile]?       // 2.46
    }

    private struct StoredTile: Codable {
        var uri, title: String
        var art: Data?
    }

    /// The widget extension's own UserDefaults; tests swap in a scratch suite.
    static var defaults: UserDefaults = .standard

    static func save(_ np: WidgetNowPlaying, heldUntil: Date? = nil) {
        guard !np.host.isEmpty, np.problem == nil else { return }
        let stored = Stored(host: np.host, room: np.room, title: np.title, subtitle: np.subtitle, playMode: np.playMode,
                            isPlaying: np.isPlaying, isQueue: np.isQueue, isMuted: np.isMuted, volume: np.volume,
                            artwork: np.artwork?.jpegData(compressionQuality: 0.8), heldUntil: heldUntil,
                            canSkipForward: np.canSkipForward, sleepEndsAt: np.sleepEndsAt,
                            suggestions: np.suggestions.isEmpty ? nil : np.suggestions.map {
                                StoredTile(uri: $0.uri, title: $0.title, art: $0.image?.jpegData(compressionQuality: 0.8))
                            },
                            similar: np.similar.isEmpty ? nil : np.similar.map {
                                StoredTile(uri: $0.uri, title: $0.title, art: $0.image?.jpegData(compressionQuality: 0.8))
                            })
        defaults.set(try? JSONEncoder().encode(stored), forKey: "widgetCache." + np.host)
    }

    /// The last thing shown for this speaker, and until when a button press's look should stay.
    static func load(host: String) -> (WidgetNowPlaying, heldUntil: Date?)? {
        guard let data = defaults.data(forKey: "widgetCache." + host),
              let s = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        var np = WidgetNowPlaying(host: s.host, room: s.room, title: s.title, subtitle: s.subtitle, isPlaying: s.isPlaying,
                                  isQueue: s.isQueue, playMode: s.playMode, volume: s.volume, isMuted: s.isMuted,
                                  artwork: s.artwork.flatMap(UIImage.init(data:)))
        np.canSkipForward = s.canSkipForward ?? s.isQueue
        np.sleepEndsAt = s.sleepEndsAt
        np.suggestions = (s.suggestions ?? []).map {
            WidgetSuggestionTile(uri: $0.uri, title: $0.title, image: $0.art.flatMap(UIImage.init(data:)))
        }
        np.similar = (s.similar ?? []).map {
            WidgetSuggestionTile(uri: $0.uri, title: $0.title, image: $0.art.flatMap(UIImage.init(data:)))
        }
        return (np, s.heldUntil)
    }

    /// A button press: saves what it should look like for `hold` seconds, or, for presses that
    /// can't be predicted (skips, refresh), clears any hold so the widget re-reads the speakers.
    /// Returns what the widget was showing before the press.
    @discardableResult
    static func recordPress(_ action: WidgetAction, host: String, now: Date = Date()) -> WidgetNowPlaying? {
        let shown = load(host: host)?.0
        // Away from the speakers the press can't land, so don't save a predicted look (it would
        // show at full brightness and stay as the last look).
        if isOffline(host: host) { return shown }
        if let predicted = shown?.predicted(after: action) {
            save(predicted, heldUntil: now.addingTimeInterval(hold))
        } else if let shown {
            save(shown)
        }
        return shown
    }

    /// While a press is being held: what to show and until when. Nil once the hold is over.
    static func held(forRoom room: String?, now: Date = Date()) -> (state: WidgetNowPlaying, until: Date)? {
        guard let host = host(forRoom: room), !isOffline(host: host), let cached = load(host: host),
              let until = cached.heldUntil, until > now else { return nil }
        return (cached.0, until)
    }

    /// What the widget shows after a read of the speakers (Dec 19, Dean):
    /// - a good read: that read, saved as the room's last look;
    /// - a failed read with a last look for the room: that look, marked `offline` with the problem's words;
    /// - a failed read and nothing remembered: the plain problem view.
    /// While offline, button presses save nothing and nothing is held; a good read clears that.
    static func shown(after fresh: WidgetNowPlaying, forRoom room: String?) -> WidgetNowPlaying {
        if fresh.problem == nil, !fresh.host.isEmpty {
            setOffline(false, host: fresh.host)
            setHost(fresh.host, forRoom: room)
            save(fresh)
            return fresh
        }
        guard let problem = fresh.problem, var last = lastSeen(forRoom: room) else { return fresh }
        setOffline(true, host: last.host)
        last.offline = problem
        return last
    }

    /// Whether the last read of this speaker failed (set and cleared by `shown(after:forRoom:)`).
    static func isOffline(host: String) -> Bool { defaults.bool(forKey: "widgetOffline." + host) }
    static func setOffline(_ offline: Bool, host: String) {
        if offline { defaults.set(true, forKey: "widgetOffline." + host) } else { defaults.removeObject(forKey: "widgetOffline." + host) }
    }

    /// What the widget last showed for this room, for when the speakers can't be reached (Dec 19).
    static func lastSeen(forRoom room: String?) -> WidgetNowPlaying? {
        guard let host = host(forRoom: room) else { return nil }
        return load(host: host)?.0
    }

    /// Which speaker each widget (by its pinned room, "" when none) showed last.
    static func host(forRoom room: String?) -> String? { defaults.string(forKey: "widgetHost." + (room ?? "")) }
    static func setHost(_ host: String, forRoom room: String?) { defaults.set(host, forKey: "widgetHost." + (room ?? "")) }
}

enum WidgetAction: String, AppEnum {
    case playPause, nextTrack, previousTrack, toggleRepeat, toggleShuffle, volumeUp, volumeDown, toggleMute, refresh

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Widget Action"
    static var caseDisplayRepresentations: [WidgetAction: DisplayRepresentation] = [
        .playPause: "Play or Pause", .nextTrack: "Next Track",
        .previousTrack: "Previous Track", .toggleRepeat: "Repeat On or Off", .toggleShuffle: "Shuffle On or Off",
        .volumeUp: "Volume Up", .volumeDown: "Volume Down", .toggleMute: "Mute or Unmute",
        .refresh: "Refresh",
    ]
}
