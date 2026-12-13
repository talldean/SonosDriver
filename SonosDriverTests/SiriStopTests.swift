import XCTest
@testable import SonosDriver

/// Siri stop (3.05): "Stop Sonos Driver" (or pause / turn off the music, the speakers, Sonos)
/// pauses the room that's playing, picked the way the skips pick it. Checked against the
/// pretend home in SiriPlayTests.swift.
final class SiriStopTests: PretendSonosTestCase {
    private var home: PretendHome!
    private let jazzA = Fixture.playlist("jza", "Jazz Mornings", genre: .jazz, favorite: true)

    override func setUp() {
        super.setUp()
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id, den.id], [office.id]])
    }

    /// The app on the Kitchen, reading the home this test set up.
    @MainActor
    private func model() async throws -> AppModel {
        let home = self.home!
        PretendSonos.answer { home.answer($0) }
        let model = AppModel()
        model.library.upsert(jazzA)
        model.groups = try await SonosController.fetchGroups(via: kitchen.host)
        model.connection = .connected
        model.selectedRoomName = kitchen.name
        PretendSonos.reset()
        PretendSonos.answer { home.answer($0) }
        return model
    }

    private func separateRooms() {
        home = PretendHome(players: [kitchen, den, office], groups: [[kitchen.id], [den.id], [office.id]])
    }

    /// Anything that would start, change or stop the music.
    private var musicCommands: [PretendSonos.Request] {
        PretendSonos.requests.filter { ["Pause", "Stop", "Play", "Next", "AddURIToQueue"].contains($0.action) }
    }

    @MainActor
    func testStopPausesTheRoomThatIsPlaying() async throws {
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriStopped, room: "Kitchen"))
        XCTAssertEqual(PretendSonos.requests("Pause").map(\.host), [kitchen.host], "to the Kitchen, which leads the Den")
        XCTAssertEqual(musicCommands.map(\.action), ["Pause"], "paused, nothing else")
        XCTAssertFalse(model.nowPlaying.isPlaying)
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testWhenOnlyAnotherRoomIsPlayingThatOneIsPausedAndTheAppFollows() async throws {
        separateRooms()
        home.playingHosts = [office.host]
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriStopped, room: "Office"))
        XCTAssertEqual(PretendSonos.requests("Pause").map(\.host), [office.host])
        XCTAssertEqual(model.selectedGroup?.coordinator.name, "Office", "the app switched to that room")
        model.nowPlaying = NowPlaying()
    }

    /// 3.06 rule (Dean may still change it): with the app's room quiet and several others
    /// playing, stop pauses every one of them.
    @MainActor
    func testWhenSeveralOtherRoomsArePlayingTheyAreAllStopped() async throws {
        separateRooms()
        home.playingHosts = [den.host, office.host]
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriStoppedAll))
        XCTAssertEqual(said, "Stopped the music everywhere.")
        XCTAssertEqual(Set(PretendSonos.requests("Pause").map(\.host)), [den.host, office.host], "both playing rooms")
        XCTAssertFalse(PretendSonos.requests.contains { $0.host == kitchen.host && ["Pause", "Stop"].contains($0.action) },
                       "the quiet Kitchen is left alone")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNothingPlayingSaysSoAndSendsNothing() async throws {
        home.playing = false
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriNothingToStop, room: "Kitchen"))
        XCTAssertEqual(said, "Nothing is playing on Kitchen.")
        XCTAssertTrue(musicCommands.isEmpty)
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testSpeakersThatCantBeReached() async throws {
        let model = try await model()
        home.unreachable = true
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriNoSpeakers))
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNoSpeakersFound() async {
        home.empty = true
        let home = self.home!
        PretendSonos.answer { home.answer($0) }
        let model = AppModel()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriNoSpeakers))
        XCTAssertTrue(musicCommands.isEmpty)
        model.nowPlaying = NowPlaying()
    }

    /// A TV or line-in can't pause, so the app sends Stop instead.
    @MainActor
    func testASpeakerThatRefusesPauseIsStopped() async throws {
        home.refusePause = "701"
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriStopped, room: "Kitchen"))
        XCTAssertEqual(PretendSonos.requests("Stop").map(\.host), [kitchen.host])
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testASpeakerThatRefusesPauseAndStop() async throws {
        home.refusePause = "701"
        home.refuseStop = "701"
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriCouldNotStop, room: "Kitchen"))
        XCTAssertEqual(said, "I couldn't stop the music on Kitchen. Open Sonos Driver to see why.")
        model.nowPlaying = NowPlaying()
    }

    // MARK: 3.07

    @MainActor
    func testWhenOneOfSeveralPlayingRoomsWontStopSiriNamesIt() async throws {
        separateRooms()
        home.playingHosts = [den.host, office.host]
        home.refuseStoppingHosts = [office.host]
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriCouldNotStop, room: "Office"))
        XCTAssertEqual(said, "I couldn't stop the music on Office. Open Sonos Driver to see why.")
        XCTAssertTrue(PretendSonos.requests("Pause").contains { $0.host == den.host }, "the Den was still paused")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testWhenNoneOfThePlayingRoomsAnswerSiriCantFindThem() async throws {
        separateRooms()
        home.playingHosts = [den.host, office.host]
        home.stoppingUnanswered = true
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriNoSpeakers))
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testWhenTheAppsRoomDoesntAnswerSiriCantFindIt() async throws {
        home.stoppingUnanswered = true
        let model = try await model()
        let said = await model.siriStop()
        XCTAssertEqual(said, Messages.text(.siriNoSpeakers))
        model.nowPlaying = NowPlaying()
    }
}
