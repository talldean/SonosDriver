#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// The Next / Previous channel buttons on the now-playing bar.
/// A pretend speaker at 127.0.0.1 makes play() run without any real speaker; the command
/// just fails quietly, and we check which channel the app chose.
final class FavoriteStepTests: SandboxedTestCase {
    private let jazzA = Fixture.station("s1111", "Jazz A", genre: .jazz, favorite: true)
    private let jazzB = Fixture.station("s2222", "Jazz B", genre: .jazz, favorite: true)
    private let rockC = Fixture.station("s3333", "Rock C", genre: .rock, favorite: true)
    private let jazzMix = Fixture.playlist("jm", "Jazz Mix", genre: .jazz, favorite: true)

    @MainActor
    private func withModel(_ listens: [Listen], _ body: (AppModel) -> Void) {
        let model = AppModel()
        XCTAssertTrue(model.library.listens.isEmpty, "sandbox should start with an empty library")
        for listen in listens { model.library.upsert(listen) }
        let speaker = SonosPlayer(id: "RINCON_TEST", name: "Test Room", host: "127.0.0.1")
        model.groups = [SonosGroup(id: "test", coordinator: speaker, members: [speaker])]
        body(model)
        // Stop the 15-second play-history timer from saving anything after the test.
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testNextWalksTheScreenOrderAndWraps() {
        withModel([rockC, jazzB, jazzA]) { model in
            model.nowPlaying.sourceURI = jazzA.uri
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, rockC.uri)
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri)
        }
    }

    @MainActor
    func testNextStaysInsideTheGenreFilter() {
        withModel([jazzA, jazzB, rockC]) { model in
            model.genreFilter = .jazz
            model.nowPlaying.sourceURI = jazzA.uri
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri, "wraps without visiting Rock C")
        }
    }

    @MainActor
    func testPreviousStaysInsideTheGenreFilter() {
        withModel([jazzA, jazzB, rockC]) { model in
            model.genreFilter = .jazz
            model.nowPlaying.sourceURI = jazzA.uri
            model.previousFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
        }
    }

    @MainActor
    func testFromOutsideTheFilterNextStartsAtFirstAndPreviousAtLast() {
        withModel([jazzA, jazzB, rockC]) { model in
            model.genreFilter = .jazz
            model.nowPlaying.sourceURI = rockC.uri
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri)
            model.nowPlaying.sourceURI = rockC.uri
            model.previousFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
        }
    }

    @MainActor
    func testSourceFilterApplies() {
        withModel([jazzA, jazzMix]) { model in
            UserDefaults.standard.set(SourceFilter.tuneIn.rawValue, forKey: "sourceFilter")
            XCTAssertEqual(model.favoritesInView.map(\.title), ["Jazz A"])
            UserDefaults.standard.set(SourceFilter.youTubeMusic.rawValue, forKey: "sourceFilter")
            XCTAssertEqual(model.favoritesInView.map(\.title), ["Jazz Mix"])
        }
    }

    @MainActor
    func testStationIsRecognizedAfterTheSpeakerRewritesItsURI() {
        withModel([jazzA, jazzB]) { model in
            model.nowPlaying.sourceURI = "x-sonosapi-stream:s1111?sid=303&flags=8300&sn=4"
            XCTAssertTrue(model.isCurrent(jazzA))
            XCTAssertEqual(model.favoritePosition, "1 of 2")
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
        }
    }

    @MainActor
    func testPlaylistIsRecognizedWhileTheQueuePlays() {
        withModel([jazzA, jazzMix, jazzB]) { model in
            model.play(jazzMix)
            model.nowPlaying.sourceURI = "x-rincon-queue:RINCON_TEST#0"   // what the speaker reports
            XCTAssertTrue(model.isCurrent(jazzMix))
            model.nextFavorite()
            // Jazz row is Jazz A, Jazz B, Jazz Mix; from the last one, Next wraps to the first.
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri)
            model.previousFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzMix.uri)
        }
    }

    @MainActor
    func testNoPositionWhenNothingInViewIsPlaying() {
        withModel([jazzA, rockC]) { model in
            model.genreFilter = .jazz
            model.nowPlaying.sourceURI = rockC.uri
            XCTAssertNil(model.favoritePosition)
        }
    }

    // MARK: Filters are remembered from when the channel started

    @MainActor
    func testNextKeepsTheGenreFromWhenPlaybackStarted() {
        withModel([jazzA, jazzB, rockC]) { model in
            model.genreFilter = .jazz
            model.play(jazzA)
            model.genreFilter = nil   // filter cleared after the channel started
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri, "still wraps without visiting Rock C")
        }
    }

    @MainActor
    func testChangingGenreAfterStartDoesNotChangeTheCycle() {
        withModel([jazzA, jazzB, rockC]) { model in
            model.genreFilter = .jazz
            model.play(jazzB)
            model.genreFilter = .rock
            model.previousFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri)
        }
    }

    @MainActor
    func testNoGenreAtStartCyclesAllFavoritesEvenIfAFilterIsAddedLater() {
        withModel([rockC, jazzB, jazzA]) { model in
            model.play(jazzA)
            model.genreFilter = .jazz
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, rockC.uri)
        }
    }

    @MainActor
    func testSourceIsRememberedFromWhenPlaybackStarted() {
        withModel([jazzA, jazzB, jazzMix]) { model in
            UserDefaults.standard.set(SourceFilter.tuneIn.rawValue, forKey: "sourceFilter")
            model.play(jazzA)
            UserDefaults.standard.set(SourceFilter.all.rawValue, forKey: "sourceFilter")
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzB.uri)
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri, "skips the YouTube Music playlist")
        }
    }

    @MainActor
    func testANewChannelFromHomeTakesTheNewFilters() {
        withModel([jazzA, jazzB, rockC]) { model in
            model.genreFilter = .jazz
            model.play(jazzA)
            model.genreFilter = nil
            model.play(jazzB)   // started again from the home screen, now with no filter
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, rockC.uri)
        }
    }

    @MainActor
    func testUnrecognizedSpeakerSourceContinuesFromTheLastStartedChannel() {
        withModel([jazzA, jazzB, rockC]) { model in
            model.genreFilter = .jazz
            model.play(jazzB)
            // The speaker reports something the app can't match to any channel.
            model.nowPlaying.sourceURI = "x-sonosapi-hls:unknown-stream?sid=999"
            XCTAssertEqual(model.favoritePosition, "2 of 2")
            model.nextFavorite()
            XCTAssertEqual(model.nowPlaying.sourceURI, jazzA.uri, "continues from Jazz B, not from the start")
        }
    }

    // MARK: Source under the title

    @MainActor
    func testSourceShowsForAPlaylistTheAppDidNotStart() {
        withModel([]) { model in
            model.nowPlaying.sourceURI = "x-rincon-queue:RINCON_TEST#0"
            model.nowPlaying.trackURI = "x-sonosapi-hls-static:ABC123?sid=284&flags=8&sn=32"
            XCTAssertEqual(model.nowPlayingSource, "YouTube Music")
        }
    }

    @MainActor
    func testSourceShowsForARewrittenStation() {
        withModel([]) { model in
            model.nowPlaying.sourceURI = "x-sonosapi-stream:s1111?sid=303&flags=8300&sn=4"
            XCTAssertEqual(model.nowPlayingSource, "TuneIn Radio")
            XCTAssertEqual(model.nowPlayingSubtitle, "TuneIn Radio", "a station's title is already its name")
        }
    }

    @MainActor
    func testUnknownPlaylistFallsBackToTheService() {
        withModel([]) { model in
            model.nowPlaying.sourceURI = "x-rincon-queue:RINCON_TEST#0"
            model.nowPlaying.trackURI = "x-sonosapi-hls-static:ABC123?sid=284&flags=8&sn=32"
            model.nowPlaying.title = "Sleep Is Sacrament (Mixed)"
            XCTAssertEqual(model.nowPlayingSubtitle, "YouTube Music")
        }
    }
}
#endif

/// The line under a playlist's track: the Channel's name (TODO #10).
final class ChannelSubtitleTests: XCTestCase {
    func testShowsTheChannelUnderTheTrack() {
        XCTAssertEqual(AppModel.channelName("Soul Jazz", title: "Sleep Is Sacrament (Mixed)"), "Soul Jazz")
    }

    func testSkipsANameThatOnlyRepeatsTheTitle() {
        XCTAssertNil(AppModel.channelName("Deep Mix", title: "deep mix"))
        XCTAssertNil(AppModel.channelName("  ", title: "Track"))
        XCTAssertNil(AppModel.channelName(nil, title: "Track"))
    }
}
