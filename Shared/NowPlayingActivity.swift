import ActivityKit
import AppIntents
import Foundation

// Shared by the app and the widget extension (Lock Screen / Dynamic Island Live Activity).

/// The Live Activity's data. Everything it shows lives in ContentState, which the app updates.
struct NowPlayingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var source: String          // "YouTube Music", "TuneIn Radio", or ""
        var room: String            // "Bedroom + 1"
        var isPlaying: Bool
        var canSkipTracks: Bool     // playlists only; stations hide the track buttons
        var canRepeat: Bool         // playlists from the queue only
        var isRepeating: Bool
        var volume: Int
        var isMuted: Bool
        var artwork: Data?          // a tiny JPEG thumbnail (Live Activities can't load URLs)
    }
}

/// What a Live Activity button asks the app to do.
enum PlaybackAction: String, AppEnum {
    case playPause, nextChannel, previousChannel, nextTrack, previousTrack, volumeUp, volumeDown, toggleMute, toggleRepeat, refresh, startedFromWidget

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

/// The Home Screen widget's play button (pause stays in the widget, straight to the speaker).
/// A LiveActivityIntent runs in the app, which is the only place the Lock Screen controls can be
/// started. The speaker is told to play first, then the app brings up the Lock Screen.
struct WidgetPlayIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Play Sonos Room"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Speaker") var host: String

    init() {}
    init(host: String) { self.host = host }

    func perform() async throws -> some IntentResult {
        let client = SOAPClient(host: host)
        let args = [("InstanceID", "0")]
        try? await client.call(.avTransport, "Play", args + [("Speed", "1")])
        // Give the speaker up to about 3 s to report it, so the Lock Screen starts as playing.
        for _ in 0..<6 {
            let state = (try? await client.call(.avTransport, "GetTransportInfo", args))?["CurrentTransportState"] ?? ""
            if state == "PLAYING" || state == "TRANSITIONING" { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        await MainActor.run { PlaybackActionHandler.widgetHost = host }
        await PlaybackActionHandler.run(.startedFromWidget)
        return .result()
    }
}
