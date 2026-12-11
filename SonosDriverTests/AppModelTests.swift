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
}
#endif
