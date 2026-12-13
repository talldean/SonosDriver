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
        let speakers = allPlayers.map { SpeakerChoice(kind: "speaker", key: $0.id, name: $0.name) }
        let presets = self.presets.map { SpeakerChoice(kind: "preset", key: $0.id.uuidString, name: $0.name) }
        return speakers + presets
    }

    /// A saved choice by its ID: a genre by name, a Channel from the whole library.
    func siriMusicChoice(id: String) -> MusicChoice? {
        if id.hasPrefix("genre:"), let genre = Genre(rawValue: String(id.dropFirst("genre:".count))) { return .genre(genre) }
        if id.hasPrefix("channel:"), let listen = library.listen(String(id.dropFirst("channel:".count))) { return .channel(listen) }
        return nil
    }

    /// Plays it and returns what Siri says. A genre plays one of its favorites at random
    /// (any of its Channels if none is a favorite), so the same request isn't always the same.
    /// A speaker plays by itself: it leaves its group first, and the rest of the group keeps
    /// playing (unless what they play can't be handed on, when the speakers stop it). A preset regroups the speakers first.
    func playFromSiri(music: String, place: String, volume: Int?) async -> String {
        if connection != .connected || groups.isEmpty { await connect() }
        guard connection == .connected, !groups.isEmpty else { return Messages.text(.siriNoSpeakers) }

        guard let listen = siriListen(for: music) else { return Messages.text(.siriNotFound) }

        guard let where_ = SpeakerChoice.parts(place) else { return Messages.text(.siriNotFound) }
        let target: SonosGroup
        let spokenPlace: String
        if where_.kind == "preset" {
            // By ID, then by name (a preset made again under the same name).
            guard let preset = presets.first(where: { $0.id.uuidString == where_.key }) ?? presets.first(where: { $0.name == where_.name }) else {
                return Messages.text(.siriSpeakerGone, room: where_.name)
            }
            let name = preset.name
            await applyPresetNow(preset)
            guard let group = groups.first(where: { g in preset.rooms.allSatisfy { r in g.members.contains { $0.name == r } } })
                    ?? groups.first(where: { g in g.members.contains { $0.name == preset.rooms.first } }) else {
                return Messages.text(.siriSpeakerGone, room: name)
            }
            target = group
            spokenPlace = name
        } else {
            // By the speaker's Sonos ID, then by name (a speaker replaced under the same name).
            let found = allPlayers.first { $0.id == where_.key } ?? allPlayers.first { $0.name == where_.name }
            guard let name = found?.name,
                  let group = groups.first(where: { g in g.members.contains { $0.name == name } }),
                  let alone = await standAlone(name, from: group) else {
                return Messages.text(.siriSpeakerGone, room: where_.name)
            }
            target = alone
            spokenPlace = name
        }

        // Volume first, so a morning routine doesn't start at last night's volume.
        // setGroupVolume keeps it under Max volume.
        if let volume {
            do { try await SonosController.setGroupVolume(target, min(max(volume, 0), 100)) } catch { report(error) }
        }
        play(listen, on: target)
        guard await waitForPlay() else {
            return Messages.text(.siriCouldNotPlay, room: spokenPlace, channel: listen.title)
        }
        if music.hasPrefix("genre:") {
            return Messages.text(.siriPlayingGenre, room: spokenPlace, genre: String(music.dropFirst("genre:".count)))
        }
        return Messages.text(.siriPlaying, room: spokenPlace, channel: listen.title)
    }

    /// "Skip to the next song": the next track in the room that's playing. When there's no next
    /// track to go to (a station that doesn't allow skips, a single track, nothing playing, or the
    /// speaker refuses), it goes to the next Channel instead (Dean, 3.01). Pandora skips a song.
    func siriNextTrack() async -> String {
        guard let group = await siriRoom() else { return Messages.text(.siriNoSpeakers) }
        let room = group.coordinator.name
        guard !nowPlaying.title.isEmpty, canSkipForward else { return await nextChannel(on: group) }
        do {
            try await SonosController.next(group)
        } catch {
            // A speaker that didn't answer can't play a Channel either.
            if SonosProblems.isUnreachable(error) { return Messages.text(.siriNoSpeakers) }
            return await nextChannel(on: group)
        }
        try? await Task.sleep(for: .milliseconds(400))
        await refreshNowPlaying()
        return Messages.text(.siriNextTrack, room: room)
    }

    /// "Skip to the next channel": the next favorite, as the player bar's Next Channel does.
    func siriNextChannel() async -> String {
        guard let group = await siriRoom() else { return Messages.text(.siriNoSpeakers) }
        return await nextChannel(on: group)
    }

    private func nextChannel(on group: SonosGroup) async -> String {
        let room = group.coordinator.name
        guard let listen = stepFavorite(by: 1) else { return Messages.text(.siriNoFavorites) }
        guard await waitForPlay() else { return Messages.text(.siriCouldNotPlay, room: room, channel: listen.title) }
        return Messages.text(.siriPlaying, room: room, channel: listen.title)
    }

    private enum StopOutcome: Sendable { case stopped, unreachable, refused }

    /// "Stop Sonos Driver" (Dean, 3.05): pauses the room that's playing, found the same way as the
    /// skips. When that room is quiet but other rooms are playing, it pauses all of them (3.06,
    /// Principal's design): stop is the one command where acting wide is safe.
    func siriStop() async -> String {
        guard let group = await siriRoom() else { return Messages.text(.siriNoSpeakers) }
        let room = group.coordinator.name
        if nowPlaying.isPlaying {
            do {
                try await SonosController.pauseOrStop(group)
            } catch {
                if SonosProblems.isUnreachable(error) { return Messages.text(.siriNoSpeakers) }
                return Messages.text(.siriCouldNotStop, room: room)
            }
            logStopped(room: room)
            nowPlaying.state = .paused
            await refreshNowPlaying()
            return Messages.text(.siriStopped, room: room)
        }
        let playing = Set(await playingRooms(groups))
        let targets = groups.filter { playing.contains($0.coordinator.name) }
        guard !targets.isEmpty else { return Messages.text(.siriNothingToStop, room: room) }
        // Each room's outcome, in the order of `targets`.
        let outcomes = await withTaskGroup(of: (Int, StopOutcome).self) { tasks -> [StopOutcome] in
            for (i, target) in targets.enumerated() {
                tasks.addTask {
                    do {
                        try await SonosController.pauseOrStop(target)
                        return (i, .stopped)
                    } catch {
                        return (i, SonosProblems.isUnreachable(error) ? .unreachable : .refused)
                    }
                }
            }
            var all = [StopOutcome](repeating: .refused, count: targets.count)
            for await (i, outcome) in tasks { all[i] = outcome }
            return all
        }
        let names = targets.map(\.coordinator.name)
        for (name, outcome) in zip(names, outcomes) where outcome == .stopped { logStopped(room: name) }
        guard let firstFailed = outcomes.firstIndex(where: { $0 != .stopped }) else { return Messages.text(.siriStoppedAll) }
        if outcomes.allSatisfy({ $0 == .unreachable }) { return Messages.text(.siriNoSpeakers) }
        return Messages.text(.siriCouldNotStop, room: names[firstFailed])
    }

    /// The room to act on, with what it's playing read fresh (Siri may have woken the app unseen,
    /// which skips the start-up look for the music). Siri has no room of its own, so the app's own
    /// rule applies: if the selected room isn't playing and exactly one group is, use that one and
    /// select it. With none or several playing, the selected room stays. Nil when the speakers
    /// can't be found or don't answer.
    private func siriRoom() async -> SonosGroup? {
        if connection != .connected || groups.isEmpty { await connect() }
        guard connection == .connected, selectedGroup != nil else { return nil }
        if groups.count > 1 {
            let playing = await playingRooms(groups)
            if let only = Self.startRoom(playing: playing, current: selectedGroup?.coordinator.name) {
                selectRoom(named: only)
            }
        }
        // A speaker that doesn't answer can't skip or play a Channel either.
        guard await refreshNowPlaying() else { return nil }
        return selectedGroup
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
        // Stations and playlists first; an album or song only when the genre has nothing else (Dean, TODO 18).
        let mixes = inGenre.filter { $0.kindFilter != .albums }
        let candidates = mixes.isEmpty ? inGenre : mixes
        let pool = candidates.filter(\.isFavorite).isEmpty ? candidates : candidates.filter(\.isFavorite)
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
