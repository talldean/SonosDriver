#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// Adding a new TuneIn station keeps what it already knows (build 457): only its link and the
/// fields that go with the link are rewritten to the app's usual form.
final class TuneInUpsertTests: SandboxedTestCase {
    private let mornings = (1...3).map { Fixture.date(2026, 12, $0, 9) }

    /// The same station as the speaker reports it while playing (HLS form, sid 303).
    private func stationWithHistory() -> Listen {
        var listen = Listen(title: "Jazz Radio", uri: "x-sonosapi-hls:station%3as24861?sid=303&flags=8224&sn=4",
                            metadata: "", artURL: nil)
        listen.isFavorite = true
        listen.plays = mornings
        listen.lastStarted = mornings.last
        listen.genre = .jazz
        listen.tuneInGenre = .jazz
        listen.tuneInGenreName = "Smooth Jazz"
        listen.tuneInLookedUp = mornings.first
        listen.addedAt = mornings.first
        listen.fromSonos = true
        return listen
    }

    private func emptyStore() -> LibraryStore {
        try? FileManager.default.removeItem(at: SandboxedState.libraryURL)
        let store = LibraryStore()
        XCTAssertTrue(store.listens.isEmpty, "starts empty")
        return store
    }

    func testANewStationKeepsItsPlaysDatesAndGenres() {
        var store = emptyStore()
        store.upsert(stationWithHistory())
        XCTAssertEqual(store.listens.count, 1)
        guard let saved = store.listens.first else { return }
        XCTAssertEqual(saved.plays, mornings, "plays")
        XCTAssertEqual(saved.lastStarted, mornings.last, "last started")
        XCTAssertEqual(saved.addedAt, mornings.first, "added")
        XCTAssertEqual(saved.genre, .jazz, "your genre")
        XCTAssertEqual(saved.tuneInGenre, .jazz, "TuneIn's genre")
        XCTAssertEqual(saved.tuneInGenreName, "Smooth Jazz")
        XCTAssertEqual(saved.tuneInLookedUp, mornings.first, "so TuneIn isn't asked again")
        XCTAssertTrue(saved.isFavorite)
        XCTAssertEqual(saved.fromSonos, true)
    }

    func testOnlyTheLinkIsRewritten() {
        var store = emptyStore()
        store.upsert(stationWithHistory())
        let usual = Fixture.station("s24861", "Jazz Radio")
        guard let saved = store.listens.first else { return XCTFail("nothing saved") }
        XCTAssertEqual(saved.uri, usual.uri, "the app's usual TuneIn link")
        XCTAssertEqual(saved.metadata, usual.metadata)
        XCTAssertEqual(saved.kind, .station)
        XCTAssertEqual(saved.service, "TuneIn")
        XCTAssertEqual(saved.title, "Jazz Radio")
    }

    func testTheStationShowsInRecentAndSuggestedHistory() {
        var store = emptyStore()
        store.upsert(stationWithHistory())
        XCTAssertEqual(store.recent.map(\.title), ["Jazz Radio"], "Recent is driven by last started")
        XCTAssertEqual(store.listens.first?.lastPlayed, mornings.last)
    }

    func testAddingItAgainInTheOtherFormIsStillOneChannel() {
        var store = emptyStore()
        store.upsert(Fixture.station("s24861", "Jazz Radio", genre: .jazz, favorite: true))
        store.upsert(stationWithHistory())
        XCTAssertEqual(store.listens.count, 1, "both links are the same station")
    }
}
#endif
