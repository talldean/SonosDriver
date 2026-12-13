import XCTest
@testable import SonosDriver

/// Siri (3.00), Dean's rules:
/// - A genre request answers "Playing <genre> on <room>."; a Channel request names the Channel.
/// - "Next track" / "next song" skip to the next song in the room the app is on. When that isn't
///   possible (a radio stream, nothing playing, or the speaker refuses), they go to the next
///   favorite Channel instead (Dean, 3.01).
/// - "Next channel" / "next station" go to the next favorite Channel, or say there are none.
/// Checked against the pretend home in SiriPlayTests.swift.
final class SiriSkipTests: PretendSonosTestCase {
    private var home: PretendHome!
    private let jazzA = Fixture.playlist("jza", "Jazz Mornings", genre: .jazz, favorite: true)
    private let jazzB = Fixture.playlist("jzb", "Late Jazz", genre: .jazz, favorite: true)
    private let kexp = Fixture.station("s24861", "KEXP", genre: .rock, favorite: true)
    private let notFavorite = Fixture.playlist("nf", "Tried Once", genre: .rock)

    override func setUp() {
        super.setUp()
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id, den.id], [office.id]])
        let home = self.home!
        PretendSonos.answer { home.answer($0) }
    }

    /// The app on the Kitchen (leading the Den), with these Channels.
    @MainActor
    private func model(_ listens: [Listen]? = nil) async throws -> AppModel {
        // The home a test set up, which may not be the one from setUp.
        let home = self.home!
        PretendSonos.answer { home.answer($0) }
        let model = AppModel()
        for listen in listens ?? [jazzA, jazzB, kexp, notFavorite] { model.library.upsert(listen) }
        model.groups = try await SonosController.fetchGroups(via: kitchen.host)
        model.connection = .connected
        model.selectedRoomName = kitchen.name
        PretendSonos.reset()
        PretendSonos.answer { home.answer($0) }
        return model
    }

    /// Requests that start a different Channel (rather than a different song).
    private var channelChanges: [PretendSonos.Request] {
        PretendSonos.requests.filter { r in
            r.action == "AddURIToQueue" || (r.action == "SetAVTransportURI" && !(r.arg("CurrentURI") ?? "").hasPrefix("x-rincon:")
                && !(r.arg("CurrentURI") ?? "").hasPrefix("x-rincon-queue:"))
        }
    }

    private var startedChannel: String? {
        channelChanges.last.flatMap { $0.arg("EnqueuedURI") ?? $0.arg("CurrentURI") }
    }

    private func favoriteTitle(_ uri: String?) -> String? {
        [jazzA, jazzB, kexp].first { l in
            guard let uri else { return false }
            if l.uri == uri { return true }
            if let id = TuneIn.guideID(in: l.uri) { return uri.contains(id) }
            return false
        }?.title
    }

    // MARK: What a play request says

    @MainActor
    func testAGenreRequestNamesTheGenre() async throws {
        let model = try await model()
        let said = await model.playFromSiri(music: "genre:Jazz", place: "speaker:\(office.id)|Office", volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlayingGenre, room: "Office", genre: "Jazz"))
        XCTAssertEqual(said, "Playing Jazz on Office.")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testAChannelRequestNamesTheChannel() async throws {
        let model = try await model()
        let said = await model.playFromSiri(music: "channel:" + jazzB.uri, place: "speaker:\(office.id)|Office", volume: nil)
        XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Office", channel: "Late Jazz"))
        XCTAssertTrue(said.contains("Late Jazz"))
        model.nowPlaying = NowPlaying()
    }

    // MARK: Next track / next song

    @MainActor
    func testNextSongSkipsTheSongInTheRoomTheAppIsOn() async throws {
        let model = try await model()
        let said = await model.siriNextTrack()
        XCTAssertEqual(said, Messages.text(.siriNextTrack, room: "Kitchen"))
        XCTAssertEqual(PretendSonos.requests("Next").map(\.host), [kitchen.host], "to the Kitchen, which leads the room")
        XCTAssertTrue(channelChanges.isEmpty, "the same Channel keeps playing")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextSongOnARadioStreamGoesToTheNextChannel() async throws {
        home.station = kexp.uri
        let model = try await model()
        let said = await model.siriNextTrack()
        XCTAssertTrue(PretendSonos.requests("Next").isEmpty, "a radio stream has no next song")
        let started = favoriteTitle(startedChannel)
        XCTAssertNotNil(started, "a favorite Channel started instead (got \(startedChannel ?? "nothing"))")
        XCTAssertNotEqual(started, "KEXP", "the next one, not the station already playing")
        if let started { XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Kitchen", channel: started)) }
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextSongOnAStationThatSkipsSongsSkipsTheSong() async throws {
        let pandora = Listen(title: "Thumbprint Radio", uri: "x-sonosapi-radio:ST%3a1234?sid=236&flags=8300&sn=1", metadata: "", artURL: nil)
        home.station = pandora.uri
        let model = try await model([jazzA, jazzB, pandora])
        let said = await model.siriNextTrack()
        XCTAssertTrue(channelChanges.isEmpty, "Pandora can skip a song, so the station stays on")
        XCTAssertEqual(PretendSonos.requests("Next").map(\.host), [kitchen.host], "the song is skipped")
        XCTAssertEqual(said, Messages.text(.siriNextTrack, room: "Kitchen"))
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextSongWithNothingPlayingGoesToTheNextChannel() async throws {
        home.playing = false
        let model = try await model()
        let said = await model.siriNextTrack()
        let started = favoriteTitle(startedChannel)
        XCTAssertNotNil(started, "a favorite Channel started (got \(startedChannel ?? "nothing"))")
        XCTAssertEqual(PretendSonos.requests("Play").last?.host, kitchen.host)
        if let started { XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Kitchen", channel: started)) }
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextSongTheSpeakerRefusesGoesToTheNextChannel() async throws {
        home.refuseNext = "711"
        let model = try await model()
        let said = await model.siriNextTrack()
        let started = favoriteTitle(startedChannel)
        XCTAssertNotNil(started, "a favorite Channel started after the speaker refused to skip (got \(startedChannel ?? "nothing"))")
        if let started { XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Kitchen", channel: started)) }
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextSongWithNoSpeakers() async {
        home.empty = true
        let model = AppModel()
        let said = await model.siriNextTrack()
        XCTAssertEqual(said, Messages.text(.siriNoSpeakers))
        model.nowPlaying = NowPlaying()
    }

    // MARK: Next channel / next station

    @MainActor
    func testNextChannelPlaysAnotherFavoriteInTheRoomTheAppIsOn() async throws {
        let model = try await model()
        let said = await model.siriNextChannel()
        let started = favoriteTitle(startedChannel)
        XCTAssertNotNil(started, "a favorite Channel started (got \(startedChannel ?? "nothing"))")
        XCTAssertNotEqual(startedChannel, notFavorite.uri, "only favorites")
        XCTAssertEqual(PretendSonos.requests("Play").last?.host, kitchen.host)
        XCTAssertTrue(PretendSonos.requests("Next").isEmpty, "a new Channel, not the next song")
        if let started { XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Kitchen", channel: started)) }
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextChannelWalksThroughTheFavorites() async throws {
        home.station = kexp.uri
        let model = try await model()
        var heard: [String] = []
        for _ in 0..<3 {
            _ = await model.siriNextChannel()
            if let title = favoriteTitle(startedChannel) { heard.append(title) }
            home.station = startedChannel   // the room now plays what was started
            PretendSonos.reset()
            let home = self.home!
            PretendSonos.answer { home.answer($0) }
        }
        XCTAssertEqual(heard.count, 3)
        XCTAssertEqual(Set(heard), ["Jazz Mornings", "Late Jazz", "KEXP"], "three skips visit each favorite once: \(heard)")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextChannelWithNoFavoritesSaysSo() async throws {
        let model = try await model([notFavorite])
        let said = await model.siriNextChannel()
        XCTAssertEqual(said, Messages.text(.siriNoFavorites))
        XCTAssertTrue(channelChanges.isEmpty)
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextChannelWithNoSpeakers() async {
        home.empty = true
        let model = AppModel()
        model.library.upsert(jazzA)
        let said = await model.siriNextChannel()
        XCTAssertEqual(said, Messages.text(.siriNoSpeakers))
        model.nowPlaying = NowPlaying()
    }

    // MARK: 3.02

    @MainActor
    func testNextSongOnASingleTrackChannelGoesToTheNextChannel() async throws {
        let oneSong = Listen(title: "One Long Mix", uri: "x-sonos-http:ytm%3atrack%3aABC.mp4?sid=284&flags=8232&sn=32",
                             metadata: "", artURL: nil)
        var favorite = oneSong
        favorite.isFavorite = true
        home.singleTrack = true
        let model = try await model([favorite, jazzA, jazzB])
        let said = await model.siriNextTrack()
        XCTAssertTrue(PretendSonos.requests("Next").isEmpty, "one song has no next song")
        let started = [favorite, jazzA, jazzB].first { $0.uri == startedChannel }?.title
        XCTAssertNotNil(started, "a favorite Channel started (got \(startedChannel ?? "nothing"))")
        if let started { XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Kitchen", channel: started)) }
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testASpeakerThatCantBeReachedStartsNothing() async throws {
        let model = try await model()
        home.unreachable = true
        let track = await model.siriNextTrack()
        XCTAssertEqual(track, Messages.text(.siriNoSpeakers))
        let channel = await model.siriNextChannel()
        XCTAssertEqual(channel, Messages.text(.siriNoSpeakers))
        XCTAssertTrue(channelChanges.isEmpty, "no Channel was even tried on a speaker that isn't answering")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testWhenOnlyAnotherRoomIsPlayingSiriActsThereAndTheAppFollows() async throws {
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id], [den.id], [office.id]])
        home.playingHosts = [office.host]
        let model = try await model()
        let said = await model.siriNextTrack()
        XCTAssertEqual(PretendSonos.requests("Next").map(\.host), [office.host], "the song skipped where the music is")
        XCTAssertEqual(said, Messages.text(.siriNextTrack, room: "Office"))
        XCTAssertEqual(model.selectedGroup?.coordinator.name, "Office", "the app switched to that room")
        XCTAssertTrue(channelChanges.isEmpty)
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testWhenSeveralOtherRoomsArePlayingTheAppsRoomStays() async throws {
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id], [den.id], [office.id]])
        home.playingHosts = [den.host, office.host]
        let model = try await model()
        _ = await model.siriNextTrack()
        XCTAssertEqual(model.selectedGroup?.coordinator.name, "Kitchen", "no single room to follow")
        XCTAssertTrue(PretendSonos.requests.filter { ["Next", "Play", "AddURIToQueue"].contains($0.action) }
                        .allSatisfy { $0.host == kitchen.host }, "the playing rooms were left alone")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testWhenNoRoomIsPlayingTheAppsRoomStays() async throws {
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id], [den.id], [office.id]])
        home.playing = false
        let model = try await model()
        let said = await model.siriNextTrack()
        XCTAssertEqual(model.selectedGroup?.coordinator.name, "Kitchen")
        XCTAssertEqual(PretendSonos.requests("Play").last?.host, kitchen.host, "the next Channel starts in the app's room")
        if let started = favoriteTitle(startedChannel) {
            XCTAssertEqual(said, Messages.text(.siriPlaying, room: "Kitchen", channel: started))
        } else {
            XCTFail("a favorite Channel should have started in the Kitchen")
        }
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextChannelAlsoFollowsTheOnlyRoomPlaying() async throws {
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id], [den.id], [office.id]])
        home.playingHosts = [office.host]
        let model = try await model()
        _ = await model.siriNextChannel()
        XCTAssertEqual(model.selectedGroup?.coordinator.name, "Office")
        XCTAssertEqual(PretendSonos.requests("Play").last?.host, office.host)
        model.nowPlaying = NowPlaying()
    }
}
