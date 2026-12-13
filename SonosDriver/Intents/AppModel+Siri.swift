import AppIntents
import Foundation

/// What Siri and the Shortcuts app see and do (TODO 13, 2.99). See SiriIntents.swift.
extension AppModel {
    /// Your genres (those with a Channel, not turned off in Settings) and your Channels:
    /// favorites only for what Siri listens for, every Channel when you type or pick one.
    func siriMusicChoices(includeEveryChannel: Bool) -> [MusicChoice] {
        let playable = visibleLibrary.listens.filter { !$0.isDiscontinued && !$0.isArtist }
        let present = Set(playable.map { genre(of: $0) })
        let genres = Genre.allCases.filter { present.contains($0) && !LibraryStore.disabledGenres.contains($0) }
        let channels = includeEveryChannel ? playable : playable.filter(\.isFavorite)
        return genres.map(MusicChoice.genre) + channels.map(MusicChoice.channel)
    }

    /// Every speaker, then every preset. Looks for the speakers first if the app hasn't yet.
    func siriSpeakerChoices() async -> [SpeakerChoice] {
        if connection != .connected || groups.isEmpty { await connect() }
        let speakers = allPlayers.map { SpeakerChoice(id: "speaker:" + $0.name, name: $0.name, detail: "Speaker") }
        let presets = self.presets.map { SpeakerChoice(id: "preset:" + $0.name, name: $0.name, detail: "Preset") }
        return speakers + presets
    }

    /// Plays it and returns what Siri says. A genre plays one of its favorites at random
    /// (any of its Channels if none is a favorite), so the same request isn't always the same.
    /// A speaker plays by itself: it leaves its group first, and the rest of the group keeps
    /// playing. A preset regroups the speakers first.
    func playFromSiri(music: String, place: String, volume: Int?) async -> String {
        if connection != .connected || groups.isEmpty { await connect() }
        guard connection == .connected, !groups.isEmpty else { return Messages.text(.siriNoSpeakers) }

        guard let listen = siriListen(for: music) else { return Messages.text(.siriNotFound) }

        let target: SonosGroup
        let spokenPlace: String
        if place.hasPrefix("preset:") {
            let name = String(place.dropFirst("preset:".count))
            guard let preset = presets.first(where: { $0.name == name }) else { return Messages.text(.siriSpeakerGone, room: name) }
            await applyPresetNow(preset)
            guard let group = groups.first(where: { g in preset.rooms.allSatisfy { r in g.members.contains { $0.name == r } } })
                    ?? groups.first(where: { g in g.members.contains { $0.name == preset.rooms.first } }) else {
                return Messages.text(.siriSpeakerGone, room: name)
            }
            target = group
            spokenPlace = name
        } else {
            let name = String(place.dropFirst("speaker:".count))
            guard let group = groups.first(where: { g in g.members.contains { $0.name == name } }),
                  let alone = await standAlone(name, from: group) else {
                return Messages.text(.siriSpeakerGone, room: name)
            }
            target = alone
            spokenPlace = name
        }

        unplayable = nil
        play(listen, on: target)
        await waitForPlay()
        if unplayable != nil || signInNeeded?.uri == listen.uri || spotifyRefused?.uri == listen.uri
            || unreachableRoom == target.coordinator.name {
            return Messages.text(.siriCouldNotPlay, room: spokenPlace, channel: listen.title)
        }
        if let volume {
            do { try await SonosController.setGroupVolume(target, min(max(volume, 0), 100)) } catch { report(error) }
        }
        return Messages.text(.siriPlaying, room: spokenPlace, channel: listen.title)
    }

    /// Takes the speaker out of its group, so it plays alone; the rest keep playing what they
    /// were. A speaker already on its own is left as it is. Returns its own group.
    func standAlone(_ name: String, from group: SonosGroup) async -> SonosGroup? {
        let others = group.members.filter { $0.name != name }   // a stereo pair or Sub shares the name
        guard !others.isEmpty, let player = group.members.first(where: { $0.name == name }) else { return group }
        noteOwnRegroup()
        do {
            if group.coordinator.name == name {
                // The leader hands the group to another speaker and drops out of it.
                try await SonosController.handOff(from: group.coordinator, to: others[0])
            } else {
                try await SonosController.ungroup(player)
            }
        } catch {
            report(error)
            return nil
        }
        try? await Task.sleep(for: .milliseconds(800))   // let the speakers settle, as presets do
        await refreshGroups()
        return groups.first { $0.coordinator.name == name } ?? groups.first { g in g.members.contains { $0.name == name } }
    }

    /// The Channel for a MusicChoice id: that Channel, or one from that genre.
    func siriListen(for music: String, random: (Int) -> Int = { Int.random(in: 0..<$0) }) -> Listen? {
        let playable = visibleLibrary.listens.filter { !$0.isDiscontinued && !$0.isArtist }
        if music.hasPrefix("channel:") {
            let uri = String(music.dropFirst("channel:".count))
            return library.listen(uri)
        }
        guard music.hasPrefix("genre:"), let genre = Genre(rawValue: String(music.dropFirst("genre:".count))) else { return nil }
        let inGenre = playable.filter { self.genre(of: $0) == genre }
        let pool = inGenre.filter(\.isFavorite).isEmpty ? inGenre : inGenre.filter(\.isFavorite)
        guard !pool.isEmpty else { return nil }
        return pool[random(pool.count)]
    }

    /// Siri learns your genres, favorite Channels, speakers and presets by name: tell it when
    /// those names change (not on every play, which also changes the library).
    func updateSiriNames() {
        let names = siriMusicChoices(includeEveryChannel: false).map(\.id) + presets.map(\.name) + allPlayers.map(\.name)
        guard names != Self.siriNamesSent else { return }
        Self.siriNamesSent = names
        SonosDriverShortcuts.updateAppShortcutParameters()
    }

    private static var siriNamesSent: [String] = []
}
