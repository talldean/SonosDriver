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

/// The Home Screen widget's play/pause. It's a toggle, so iOS flips the icon the moment it's
/// tapped, and a LiveActivityIntent, so it runs in the app, which lets starting playback also
/// bring up the Lock Screen controls (a widget can't start a Live Activity itself).
struct WidgetPlayPauseIntent: SetValueIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Play or Pause Sonos Room"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Playing") var value: Bool
    @Parameter(title: "Speaker") var host: String

    init() {}
    init(host: String) { self.host = host }

    func perform() async throws -> some IntentResult {
        let client = SOAPClient(host: host)
        let args = [("InstanceID", "0")]
        func isPlaying() async -> Bool? {
            guard let state = (try? await client.call(.avTransport, "GetTransportInfo", args))?["CurrentTransportState"] else { return nil }
            return state == "PLAYING" || state == "TRANSITIONING"
        }
        // Go by what the speaker is really doing, not the toggle's value (1.12 trusted the value,
        // and play stopped working from the widget). Only if the speaker can't be read, use the value.
        let play = await isPlaying().map { !$0 } ?? value
        for attempt in 0..<2 {
            if play {
                try? await client.call(.avTransport, "Play", args + [("Speed", "1")])
            } else {
                try? await client.call(.avTransport, "Pause", args)
            }
            // Wait (up to about 4 s) for the speaker to report it, so the widget doesn't flip back.
            var done = false
            for _ in 0..<8 {
                if await isPlaying() == play { done = true; break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            if done || attempt == 1 { break }
        }
        if play {
            await MainActor.run { PlaybackActionHandler.widgetHost = host }
            await PlaybackActionHandler.run(.startedFromWidget)
        }
        return .result()
    }
}
