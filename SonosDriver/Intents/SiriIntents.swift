import AppIntents
import Foundation

// Siri and Shortcuts (TODO 13, Dean, Dec 13): play a genre or a Channel, on a speaker or a
// preset. "Hey Siri, play Jazz on Sonos Driver" asks where; the Shortcuts app offers the same
// action with every choice (and a volume) for a morning routine. Apple lets each spoken phrase
// carry one choice, so the other is asked for.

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
            ],
            shortTitle: "Play on Sonos",
            systemImageName: "hifispeaker.2.fill"
        )
    }
}
