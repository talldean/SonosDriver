#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// The home screen's sections are worked out once per change, and give the same answers as
/// the library's own functions did when the screen called them directly (2.81).
final class HomeSectionsTests: SandboxedTestCase {
    private var savedGenreOrder: [Genre] = []
    private var savedSourceOrder: [SourceFilter] = []

    override func setUp() {
        super.setUp()
        savedGenreOrder = LibraryStore.genreOrder
        savedSourceOrder = LibraryStore.sourceOrder
    }

    override func tearDown() {
        LibraryStore.genreOrder = savedGenreOrder
        LibraryStore.sourceOrder = savedSourceOrder
        super.tearDown()
    }

    private let now = Fixture.date(2026, 12, 13, 9)

    /// Plays, favorites in several genres, a recent start, a new favorite, and two sources.
    private func fixtureLibrary() -> LibraryStore {
        var store = LibraryStore()
        let mornings = (1...6).map { Fixture.date(2026, 12, $0, 9) }
        store.upsert(Fixture.playlist("h1", "Soul Jazz", genre: .jazz, favorite: true, plays: mornings, lastStarted: mornings.last))
        store.upsert(Fixture.playlist("h2", "Road Rock", genre: .rock, favorite: true))
        store.upsert(Fixture.playlist("h3", "Late Jazz", genre: .jazz, favorite: true, plays: [Fixture.date(2026, 12, 12, 22)]))
        store.upsert(Fixture.station("s88001", "Rock Radio", genre: .rock, favorite: true))
        store.upsert(Fixture.station("s88002", "Jazz Radio", genre: .jazz, favorite: true))
        store.upsert(Fixture.playlist("h4", "Not A Favorite", genre: .rock, plays: mornings))
        return store
    }

    /// What HomeView worked out on each redraw before 2.81, call for call.
    private func oldAnswers(_ library: LibraryStore, source: SourceFilter, genre: Genre?, seed: UInt64?) -> HomeSections {
        let visible = library.enabledOnly()
        let bySource = visible.filtered(by: source)
        let shown = bySource.filtered(by: genre)
        var old = HomeSections()
        old.libraryIsEmpty = library.listens.isEmpty
        old.sources = [.all] + visible.filtered(by: genre).sourcesWithChannels(in: LibraryStore.sourceOrder)   // Genre narrows Source (Dec 14)
        old.kinds = [.all] + shown.kindsWithChannels   // the Kind chips follow Genre and Source (Dean, Dec 14), with no kind picked
        old.genres = visible.genres   // the top row: every genre (Dec 14)
        old.isEmpty = shown.listens.isEmpty
        if !old.isEmpty {
            old.suggested = shown.suggested(now: now, genre: genre)
            old.newChannels = shown.newChannels(now: now)
            old.recent = shown.recent
            let rows = seed.map { shown.favoritesByGenre(shuffledWith: $0) } ?? shown.favoritesByGenre
            old.favorites = rows.map { HomeSections.Row(genre: $0.0, items: $0.1) }
        }
        let hidden = library.hiddenCounts
        old.hiddenSources = hidden.sources
        old.hiddenGenres = hidden.genres
        return old
    }

    private func newAnswers(_ library: LibraryStore, source: SourceFilter, genre: Genre?, seed: UInt64?) -> HomeSections {
        HomeSections.build(library: library, source: source, genre: genre, shuffleSeed: seed, now: now,
                           disabledSources: LibraryStore.disabledSources, disabledGenres: LibraryStore.disabledGenres)
    }

    func testTheSectionsMatchWhatTheScreenUsedToWorkOut() {
        let library = fixtureLibrary()
        LibraryStore.disabledGenres = [.country]
        for source in [SourceFilter.all, .tuneIn, .youTubeMusic, .spotify] {
            for genre in [nil, Genre.jazz, .rock, .country] {
                for seed in [nil, UInt64(42)] {
                    let old = oldAnswers(library, source: source, genre: genre, seed: seed)
                    let new = newAnswers(library, source: source, genre: genre, seed: seed)
                    XCTAssertEqual(new, old, "\(source) \(String(describing: genre)) \(String(describing: seed))")
                }
            }
        }
        XCTAssertFalse(newAnswers(library, source: .all, genre: nil, seed: nil).suggested.isEmpty, "the fixture has suggestions")
    }

    func testAHiddenSourceMatchesToo() {
        let library = fixtureLibrary()
        LibraryStore.disabledSources = ["TuneIn"]
        let old = oldAnswers(library, source: .all, genre: nil, seed: nil)
        XCTAssertEqual(newAnswers(library, source: .all, genre: nil, seed: nil), old)
        XCTAssertEqual(old.hiddenSources, 1)
        XCTAssertFalse(old.sources.contains(.tuneIn))
    }

    @MainActor
    func testAHundredAsksWithNothingChangedBuildOnce() {
        let model = AppModel()
        for listen in fixtureLibrary().listens { model.library.upsert(listen) }
        let first = model.homeSections(source: .all, shuffleSeed: nil, now: now)
        let builds = model.homeSectionBuilds
        for _ in 0..<100 { XCTAssertEqual(model.homeSections(source: .all, shuffleSeed: nil, now: now), first) }
        XCTAssertEqual(model.homeSectionBuilds, builds)
    }

    @MainActor
    func testEachInputOnItsOwnBuildsOnceMore() {
        let model = AppModel()
        for listen in fixtureLibrary().listens { model.library.upsert(listen) }
        var source = SourceFilter.all, seed: UInt64? = nil, when = now
        func ask() -> HomeSections { model.homeSections(source: source, shuffleSeed: seed, now: when) }
        func expectOneBuild(_ what: String, _ change: () -> Void, _ check: (HomeSections) -> Void) {
            _ = ask()
            let before = model.homeSectionBuilds
            change()
            let sections = ask()
            _ = ask()
            XCTAssertEqual(model.homeSectionBuilds, before + 1, what)
            check(sections)
        }
        expectOneBuild("a new Channel", { model.library.upsert(Fixture.playlist("h9", "Brand New", genre: .jazz, favorite: true)) }) {
            XCTAssertTrue($0.favorites.flatMap(\.items).contains { $0.title == "Brand New" })
        }
        expectOneBuild("the source", { source = .tuneIn }) {
            XCTAssertTrue($0.favorites.flatMap(\.items).allSatisfy { $0.service == "TuneIn" })
        }
        expectOneBuild("the genre", { model.genreFilter = .jazz }) {
            XCTAssertTrue($0.favorites.allSatisfy { $0.genre == .jazz })
        }
        source = .all; model.genreFilter = nil; _ = ask()
        expectOneBuild("a source turned off", { LibraryStore.disabledSources = ["TuneIn"] }) {
            XCTAssertEqual($0.hiddenSources, 1)
        }
        expectOneBuild("a genre turned off", { LibraryStore.disabledGenres = [.rock] }) {
            XCTAssertEqual($0.hiddenGenres, 1)
            XCTAssertFalse($0.favorites.contains { $0.genre == .rock })
        }
        LibraryStore.disabledGenres = []; _ = ask()
        expectOneBuild("a new genre order", { LibraryStore.genreOrder = [.rock] + LibraryStore.genreOrder.filter { $0 != .rock } }) {
            XCTAssertEqual($0.favorites.first?.genre, .rock)
        }
        expectOneBuild("a shuffle", { seed = 7 }) { _ in }
        expectOneBuild("five minutes on", { when = now.addingTimeInterval(300) }) { _ in }
    }

    @MainActor
    func testANewLibraryGivesItsOwnSections() {
        // A switch to another Sonos system replaces the whole library the same way.
        let model = AppModel()
        for listen in fixtureLibrary().listens { model.library.upsert(listen) }
        XCTAssertFalse(model.homeSections(source: .all, shuffleSeed: nil, now: now).favorites.isEmpty)
        var other = model.library
        for listen in other.listens { other.remove(listen) }
        model.library = other
        let sections = model.homeSections(source: .all, shuffleSeed: nil, now: now)
        XCTAssertTrue(sections.libraryIsEmpty)
        XCTAssertTrue(sections.favorites.isEmpty)
        XCTAssertEqual(sections.sources, [.all])
    }

    @MainActor
    func testTheFavoritesToStepThroughFollowChanges() {
        let model = AppModel()
        for listen in fixtureLibrary().listens { model.library.upsert(listen) }
        let all = AppModel.PlayContext(source: .all, genre: nil)
        let rockRadio = model.favorites(in: all).first { $0.title == "Rock Radio" }
        XCTAssertNotNil(rockRadio)
        model.library.toggleFavorite(rockRadio!)
        XCTAssertFalse(model.favorites(in: all).contains { $0.title == "Rock Radio" }, "unfavorited")
        LibraryStore.disabledGenres = [.jazz]
        XCTAssertFalse(model.favorites(in: all).contains { $0.effectiveGenre == .jazz }, "a genre turned off")
        XCTAssertEqual(model.favorites(in: all).map(\.title), ["Road Rock"])
    }
}
#endif
