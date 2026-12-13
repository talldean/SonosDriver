import ActivityKit
import AppIntents
import Foundation

// Shared by the app and the widget extension (Lock Screen / Dynamic Island Live Activity).

/// The Live Activity's data. Everything it shows lives in ContentState, which the app updates.
struct NowPlayingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var source: String          // line under the title: a playlist's Channel name, else the service ("TuneIn Radio")
        var room: String            // "Bedroom + 1"
        var isPlaying: Bool
        var canSkipTracks: Bool     // playlists only; stations hide the track buttons
        /// Next track alone, for stations that allow a skip (Pandora). Optional so a Live
        /// Activity started by an older build still decodes.
        var canSkipForward: Bool?
        var canRepeat: Bool         // playlists from the queue only
        var isRepeating: Bool
        var isShuffling: Bool
        var volume: Int
        var isMuted: Bool
        var artwork: Data?          // a tiny JPEG thumbnail (Live Activities can't load URLs)
        /// When the room's sleep timer runs out; nil when none is set (2.10).
        var sleepEndsAt: Date?
    }
}

/// What a Live Activity button asks the app to do.
enum PlaybackAction: String, AppEnum {
    case playPause, nextChannel, previousChannel, nextTrack, previousTrack, volumeUp, volumeDown, toggleMute, toggleRepeat, toggleShuffle, refresh, startedFromWidget

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Playback Action"
    static var caseDisplayRepresentations: [PlaybackAction: DisplayRepresentation] = [
        .playPause: "Play or Pause",
        .nextChannel: "Next Channel",
        .previousChannel: "Previous Channel",
        .nextTrack: "Next Track",
        .previousTrack: "Previous Track",
        .volumeUp: "Volume Up",
        .volumeDown: "Volume Down",
        .toggleMute: "Mute or Unmute",
        .toggleRepeat: "Repeat On or Off",
        .toggleShuffle: "Shuffle On or Off",
        .refresh: "Refresh",
        .startedFromWidget: "Show Lock Screen Controls",
    ]
}

/// The app sets `perform` at launch. Live Activity intents always run in the app's process
/// (iOS launches the app in the background if needed), so the widget never calls this itself.
@MainActor
enum PlaybackActionHandler {
    static var perform: (@MainActor (PlaybackAction) async -> Void)?
    /// For startedFromWidget: the speaker (group coordinator) the widget started.
    static var widgetHost: String?

    static func run(_ action: PlaybackAction) async {
        await perform?(action)
    }

    /// Plays one of the app's Channels by its link: a suggestion tapped on a widget (2.29).
    static var playChannel: (@MainActor (String) async -> Void)?

    static func play(_ uri: String) async {
        await playChannel?(uri)
    }
}

/// A suggested Channel on the Large or Extra Large widget. Runs in the app, like the Next and
/// Previous Channel buttons, because only the app has the library.
struct PlayChannelIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Play a Suggested Channel"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Channel")
    var uri: String

    init() {}

    init(uri: String) {
        self.uri = uri
    }

    func perform() async throws -> some IntentResult {
        await PlaybackActionHandler.play(uri)
        return .result()
    }
}

/// Every button on the Live Activity runs this intent with its action.
struct PlaybackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Control Sonos"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Action")
    var action: PlaybackAction

    init() {}

    init(_ action: PlaybackAction) {
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        await PlaybackActionHandler.run(action)
        return .result()
    }
}
