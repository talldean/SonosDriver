import AppIntents
import Foundation

// Siri and Shortcuts (TODO 13, Dean, Dec 13): play a genre or a Channel, on a speaker or a
// preset. "Hey Siri, play Jazz on Sonos Driver" asks where; the Shortcuts app offers the same
// action with every choice (and a volume) for a morning routine. Apple lets each spoken phrase
// carry one choice, so the other is asked for. Next track and next Channel (3.00) need no choice.

/// What to play: one of your genres, or one of your Channels.
struct MusicChoice: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Music"
    static var defaultQuery = MusicChoiceQuery()

    /// "genre:Jazz" or "channel:<the Channel's link>".
    var id: String
    var name: String
    var detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }

    static func genre(_ genre: Genre) -> MusicChoice {
        MusicChoice(id: "genre:" + genre.rawValue, name: genre.rawValue, detail: "Genre")
    }

    static func channel(_ listen: Listen) -> MusicChoice {
        MusicChoice(id: "channel:" + listen.uri, name: listen.title, detail: listen.service)
    }
}

struct MusicChoiceQuery: EntityStringQuery {
    /// A saved Shortcut's choice, looked up in the whole library (as playing it does).
    func entities(for identifiers: [String]) async throws -> [MusicChoice] {
        await MainActor.run { identifiers.compactMap(AppModel.shared.siriMusicChoice(id:)) }
    }

    func entities(matching string: String) async throws -> [MusicChoice] {
        await MainActor.run {
            AppModel.shared.siriMusicChoices(includeEveryChannel: true)
                .filter { $0.name.localizedCaseInsensitiveContains(string) }
        }
    }

    /// What Siri listens for: your genres and your favorite Channels.
    func suggestedEntities() async throws -> [MusicChoice] {
        await MainActor.run { AppModel.shared.siriMusicChoices(includeEveryChannel: false) }
    }
}

/// Where to play: one speaker, or one of your presets.
struct SpeakerChoice: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Speaker or Preset"
    static var defaultQuery = SpeakerChoiceQuery()

    /// "speaker:<Sonos player ID>|Kitchen" or "preset:<preset ID>|Downstairs". Found by the ID,
    /// so renaming a speaker or preset doesn't break a saved Shortcut; the name is only for show
    /// (and to read without asking the speakers).
    var id: String
    var name: String
    var detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }

    init(kind: String, key: String, name: String) {
        id = kind + ":" + key + "|" + name
        self.name = name
        detail = kind == "preset" ? "Preset" : "Speaker"
    }

    init?(id: String) {
        guard let parts = SpeakerChoice.parts(id) else { return nil }
        self.init(kind: parts.kind, key: parts.key, name: parts.name)
    }

    /// "speaker:RINCON_…|Kitchen" → ("speaker", "RINCON_…", "Kitchen").
    static func parts(_ id: String) -> (kind: String, key: String, name: String)? {
        guard let colon = id.firstIndex(of: ":"), let bar = id.firstIndex(of: "|"), colon < bar else { return nil }
        let kind = String(id[..<colon])
        guard kind == "speaker" || kind == "preset" else { return nil }
        return (kind, String(id[id.index(after: colon)..<bar]), String(id[id.index(after: bar)...]))
    }
}

struct SpeakerChoiceQuery: EntityStringQuery {
    /// Read from the IDs alone: no network, so a saved Shortcut keeps its "Where" even away from home.
    func entities(for identifiers: [String]) async throws -> [SpeakerChoice] {
        identifiers.compactMap(SpeakerChoice.init(id:))
    }

    func entities(matching string: String) async throws -> [SpeakerChoice] {
        await AppModel.shared.siriSpeakerChoices().filter { $0.name.localizedCaseInsensitiveContains(string) }
    }

    func suggestedEntities() async throws -> [SpeakerChoice] {
        await AppModel.shared.siriSpeakerChoices()
    }
}

struct PlayOnSonosIntent: AppIntent {
    static var title: LocalizedStringResource = "Play on Sonos"
    static var description = IntentDescription("Plays a genre or one of your Channels on a speaker or a preset.")
    static var openAppWhenRun = false

    @Parameter(title: "Music", requestValueDialog: "What should I play?")
    var music: MusicChoice

    @Parameter(title: "Where", requestValueDialog: "Where should I play it?")
    var place: SpeakerChoice

    @Parameter(title: "Volume", description: "0 to 100, never above Max volume in Settings. Overrides a preset's saved volumes. Leave empty to keep the speakers' volume.")
    var volume: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$music) on \(\.$place)") {
            \.$volume
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await AppModel.shared.playFromSiri(music: music.id, place: place.id, volume: volume)
        return .result(dialog: "\(outcome)")
    }
}

/// "Skip to the next song on Sonos Driver" (Dean, 3.00): the next track in the room the app is on.
struct NextTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Track on Sonos"
    static var description = IntentDescription("Skips to the next track in the room Sonos Driver is on.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await AppModel.shared.siriNextTrack()
        return .result(dialog: "\(outcome)")
    }
}

/// "Skip to the next channel on Sonos Driver" (Dean, 3.00): the next favorite Channel, as the
/// player bar's Next Channel does. "Station" counts as a Channel here.
struct NextChannelIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Channel on Sonos"
    static var description = IntentDescription("Plays your next favorite Channel in the room Sonos Driver is on.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await AppModel.shared.siriNextChannel()
        return .result(dialog: "\(outcome)")
    }
}

/// "Stop Sonos Driver" (Dean, 3.05): pauses the room that's playing (the same room the skips use).
struct StopMusicIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop Sonos"
    static var description = IntentDescription("Pauses the music in the room that's playing.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await AppModel.shared.siriStop()
        return .result(dialog: "\(outcome)")
    }
}

struct SonosDriverShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayOnSonosIntent(),
            phrases: [
                "Play \(\.$music) on \(.applicationName)",
                "Play \(\.$music) with \(.applicationName)",
                "Play \(\.$music) in \(.applicationName)",
                "Play music on \(\.$place) with \(.applicationName)",
                "Play \(.applicationName) on \(\.$place)",
                "Play \(.applicationName)",
                // Dean typed "using Sonos Driver, play jazz on the bedroom speaker" (3.04).
                "Play \(\.$music) using \(.applicationName)",
                "Use \(.applicationName) to play \(\.$music)",
                "Using \(.applicationName) play \(\.$music)",
                "Play music in \(\.$place) with \(.applicationName)",
                "Play music on \(\.$place) using \(.applicationName)",
                "Use \(.applicationName) to play music on \(\.$place)",
                "Using \(.applicationName) play music on \(\.$place)",
                "Play \(.applicationName) in \(\.$place)",
            ],
            shortTitle: "Play on Sonos",
            systemImageName: "hifispeaker.2.fill"
        )
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "Next track on \(.applicationName)",
                "Forward to the next track on \(.applicationName)",
                "Forward to the next track in \(.applicationName)",
                "Skip to the next track on \(.applicationName)",
                "Skip to the next track in \(.applicationName)",
                "Jump to the next track on \(.applicationName)",
                "Jump to the next track in \(.applicationName)",
                "Go to the next track on \(.applicationName)",
                "Go to the next track in \(.applicationName)",
                "Move to the next track on \(.applicationName)",
                "Move to the next track in \(.applicationName)",
                "Next song on \(.applicationName)",
                "Forward to the next song on \(.applicationName)",
                "Forward to the next song in \(.applicationName)",
                "Skip to the next song on \(.applicationName)",
                "Skip to the next song in \(.applicationName)",
                "Jump to the next song on \(.applicationName)",
                "Jump to the next song in \(.applicationName)",
                "Go to the next song on \(.applicationName)",
                "Go to the next song in \(.applicationName)",
                "Move to the next song on \(.applicationName)",
                "Move to the next song in \(.applicationName)",
            ],
            shortTitle: "Next Track",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: NextChannelIntent(),
            phrases: [
                "Next channel on \(.applicationName)",
                "Forward to the next channel on \(.applicationName)",
                "Forward to the next channel in \(.applicationName)",
                "Skip to the next channel on \(.applicationName)",
                "Skip to the next channel in \(.applicationName)",
                "Jump to the next channel on \(.applicationName)",
                "Jump to the next channel in \(.applicationName)",
                "Go to the next channel on \(.applicationName)",
                "Go to the next channel in \(.applicationName)",
                "Move to the next channel on \(.applicationName)",
                "Move to the next channel in \(.applicationName)",
                "Next station on \(.applicationName)",
                "Forward to the next station on \(.applicationName)",
                "Forward to the next station in \(.applicationName)",
                "Skip to the next station on \(.applicationName)",
                "Skip to the next station in \(.applicationName)",
                "Jump to the next station on \(.applicationName)",
                "Jump to the next station in \(.applicationName)",
                "Go to the next station on \(.applicationName)",
                "Go to the next station in \(.applicationName)",
                "Move to the next station on \(.applicationName)",
                "Move to the next station in \(.applicationName)",
            ],
            shortTitle: "Next Channel",
            systemImageName: "forward.end.fill"
        )
        AppShortcut(
            intent: StopMusicIntent(),
            phrases: [
                "Stop \(.applicationName)",
                "Stop the music on \(.applicationName)",
                "Stop the music in \(.applicationName)",
                "Stop the music with \(.applicationName)",
                "Stop the speakers on \(.applicationName)",
                "Stop the speakers in \(.applicationName)",
                "Stop the speakers with \(.applicationName)",
                "Stop Sonos with \(.applicationName)",
                "Pause \(.applicationName)",
                "Pause the music on \(.applicationName)",
                "Pause the music in \(.applicationName)",
                "Pause the music with \(.applicationName)",
                "Pause the speakers on \(.applicationName)",
                "Pause the speakers in \(.applicationName)",
                "Pause the speakers with \(.applicationName)",
                "Pause Sonos with \(.applicationName)",
                "Turn off \(.applicationName)",
                "Turn off the music on \(.applicationName)",
                "Turn off the music in \(.applicationName)",
                "Turn off the music with \(.applicationName)",
                "Turn off the speakers on \(.applicationName)",
                "Turn off the speakers in \(.applicationName)",
                "Turn off the speakers with \(.applicationName)",
                "Turn off Sonos with \(.applicationName)",
            ],
            shortTitle: "Stop Sonos",
            systemImageName: "pause.fill"
        )
    }
}
