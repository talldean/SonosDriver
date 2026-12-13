#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// Finding the playing Channel is worked out once per change, not once per ask (2.74).
final class PlayingChannelMemoTests: SandboxedTestCase {
    @MainActor
    private func model(with listens: [Listen]) -> AppModel {
        let model = AppModel()
        for listen in listens { model.library.upsert(listen) }
        return model
    }

    @MainActor
    func testAHundredAsksWithNothingMatchingWorkOutEachLinkOnce() {
        let stations = (0..<40).map { Fixture.station("s9\(1000 + $0)", "Station \($0)", favorite: true) }
        let model = model(with: stations)
        LinkCache.clear()
        model.nowPlaying.sourceURI = "x-rincon-queue:RINCON_KITCHEN01400#0"
        _ = model.nowPlayingSubtitle
        _ = model.favoritePosition
        let afterFirstPass = LinkCache.guideIDComputations
        let searches = model.currentChannelSearches
        XCTAssertGreaterThan(afterFirstPass, 0, "the first pass reads each link")
        for _ in 0..<100 {
            _ = model.nowPlayingSubtitle
            _ = model.nowPlayingChannel
            _ = model.nowPlayingSource
            _ = model.favoritePosition
        }
        XCTAssertEqual(LinkCache.guideIDComputations, afterFirstPass, "no guide ID is worked out twice")
        XCTAssertEqual(model.currentChannelSearches, searches, "the library isn't searched again while nothing changes")
        model.nowPlaying = NowPlaying()
    }

    @MainActor
    func testTheAnswerFollowsTheLibraryAndTheSpeaker() {
        let mix = Fixture.playlist("memo1", "Soul Jazz", favorite: true)
        let other = Fixture.playlist("memo2", "Morning Folk", favorite: true)
        let model = model(with: [other])
        model.nowPlaying.sourceURI = mix.uri
        XCTAssertNil(model.nowPlayingChannel, "not in the library yet")
        model.library.upsert(mix)
        XCTAssertEqual(model.nowPlayingChannel, "Soul Jazz", "adding the Channel is noticed")
        model.nowPlaying.sourceURI = other.uri
        XCTAssertEqual(model.nowPlayingChannel, "Morning Folk", "a new source is noticed")
        model.library.remove(other)
        XCTAssertNil(model.nowPlayingChannel, "removing the Channel is noticed")
        model.nowPlaying = NowPlaying()
    }

    func testARememberedLinkGivesTheSameAnswers() {
        LinkCache.clear()
        let link = "x-sonosapi-hls:station%3as24861?sid=303"
        XCTAssertEqual(TuneIn.guideID(in: link), "s24861")
        XCTAssertEqual(TuneIn.guideID(in: link), "s24861")
        XCTAssertNil(TuneIn.guideID(in: "x-rincon-cpcontainer:1006004cabc?sid=284"))
        XCTAssertNil(TuneIn.guideID(in: "x-rincon-cpcontainer:1006004cabc?sid=284"))
        XCTAssertEqual(LinkCache.guideIDComputations, 2)
        let first = LibraryStore.identity(of: "x-rincon-cpcontainer:1004004cABC?sid=284&flags=76&sn=32")
        XCTAssertEqual(first, "x-rincon-cpcontainer:1004004cABC|284")
        XCTAssertEqual(LibraryStore.identity(of: "x-rincon-cpcontainer:1004004cABC?sid=284&flags=76&sn=32"), first)
    }
}
#endif
