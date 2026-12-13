#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// Siri and Shortcuts (TODO 13, 2.99): what it offers, and which Channel a genre plays.
final class SiriTests: SandboxedTestCase {
    private let jazzA = Fixture.station("s1111", "Jazz A", genre: .jazz, favorite: true)
    private let jazzB = Fixture.station("s2222", "Jazz B", genre: .jazz, favorite: true)
    private let jazzC = Fixture.station("s3333", "Jazz C", genre: .jazz)
    private let rockD = Fixture.station("s4444", "Rock D", genre: .rock)

    @MainActor
    private func model(_ listens: [Listen]) -> AppModel {
        let model = AppModel()
        for listen in listens { model.library.upsert(listen) }
        return model
    }

    @MainActor
    func testSiriOffersYourGenresAndFavoriteChannels() {
        let model = model([jazzA, jazzB, jazzC, rockD])
        let heard = model.siriMusicChoices(includeEveryChannel: false)
        XCTAssertEqual(heard.prefix(2).map(\.name), ["Jazz", "Rock"], "genres first, in the app's order")
        XCTAssertEqual(Set(heard.dropFirst(2).map(\.name)), ["Jazz A", "Jazz B"], "then favorites only")
        XCTAssertEqual(heard.first?.id, "genre:Jazz")
        let typed = model.siriMusicChoices(includeEveryChannel: true)
        XCTAssertTrue(typed.contains { $0.name == "Rock D" }, "picking in Shortcuts offers every Channel")
    }

    @MainActor
    func testAGenrePlaysOneOfItsFavorites() {
        let model = model([jazzA, jazzB, jazzC, rockD])
        let first = model.siriListen(for: "genre:Jazz", random: { _ in 0 })
        let last = model.siriListen(for: "genre:Jazz", random: { $0 - 1 })
        XCTAssertEqual(Set([first?.title, last?.title]), ["Jazz A", "Jazz B"], "never Jazz C, which isn't a favorite")
    }

    @MainActor
    func testAGenreWithNoFavoritesPlaysAnyOfItsChannels() {
        let model = model([jazzA, rockD])
        XCTAssertEqual(model.siriListen(for: "genre:Rock")?.title, "Rock D")
        XCTAssertNil(model.siriListen(for: "genre:Classical"))
    }

    @MainActor
    func testAChannelPlaysThatChannel() {
        let model = model([jazzA, rockD])
        XCTAssertEqual(model.siriListen(for: "channel:" + rockD.uri)?.title, "Rock D")
        XCTAssertNil(model.siriListen(for: "channel:nothing-here"))
    }
}
#endif
