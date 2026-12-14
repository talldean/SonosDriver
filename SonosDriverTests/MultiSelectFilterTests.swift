#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// The Source, Kind and Genre rows pick several pills at once (Dean, Dec 14, build 448).
/// Written from what the rows should do, not from how they were built.
final class MultiSelectFilterTests: PretendSonosTestCase {
    private var savedGenreOrder: [Genre] = []
    private var savedSourceOrder: [SourceFilter] = []
    private var savedKind: Any?

    override func setUp() {
        super.setUp()
        savedGenreOrder = LibraryStore.genreOrder
        savedSourceOrder = LibraryStore.sourceOrder
        savedKind = UserDefaults.standard.object(forKey: "kindFilter")
        UserDefaults.standard.removeObject(forKey: "kindFilter")
    }

    override func tearDown() {
        LibraryStore.genreOrder = savedGenreOrder
        LibraryStore.sourceOrder = savedSourceOrder
        if let savedKind { UserDefaults.standard.set(savedKind, forKey: "kindFilter") }
        else { UserDefaults.standard.removeObject(forKey: "kindFilter") }
        super.tearDown()
    }

    // MARK: Tapping pills (rules 1–4). An empty pick means All is lit.

    private let row: [KindFilter] = [.stations, .playlists, .albums]

    func testTappingAllWhenOffTurnsEverythingElseOff() {
        XCTAssertEqual(FilterPick.tap(nil, picked: [KindFilter.stations, .albums], shown: row), [])
    }

    func testTappingAllWhenOnDoesNothing() {
        XCTAssertEqual(FilterPick.tap(nil, picked: Set<KindFilter>(), shown: row), [])
    }

    func testTappingAPillWhileAllIsOnPicksJustThatPill() {
        XCTAssertEqual(FilterPick.tap(KindFilter.playlists, picked: [], shown: row), [.playlists])
    }

    func testTappingAnotherPillAddsIt() {
        XCTAssertEqual(FilterPick.tap(KindFilter.albums, picked: [.stations], shown: row), [.stations, .albums])
    }

    func testTappingALitPillTurnsItOff() {
        XCTAssertEqual(FilterPick.tap(KindFilter.stations, picked: [.stations, .albums], shown: row), [.albums])
    }

    func testTurningOffTheLastLitPillBringsAllBack() {
        XCTAssertEqual(FilterPick.tap(KindFilter.stations, picked: [.stations], shown: row), [])
    }

    func testPickingEveryPillCollapsesToAll() {
        XCTAssertEqual(FilterPick.tap(KindFilter.albums, picked: [.stations, .playlists], shown: row), [])
        let genres: [Genre] = [.jazz, .rock]
        XCTAssertEqual(FilterPick.tap(Genre.rock, picked: [.jazz], shown: genres), [])
        let sources: [SourceFilter] = [.tuneIn, .youTubeMusic, .spotify]
        XCTAssertEqual(FilterPick.tap(SourceFilter.spotify, picked: [.tuneIn, .youTubeMusic], shown: sources), [])
    }

    func testTheSameRulesInTheGenreAndSourceRows() {
        let genres: [Genre] = [.jazz, .rock, .classical]
        XCTAssertEqual(FilterPick.tap(Genre.jazz, picked: [], shown: genres), [.jazz])
        XCTAssertEqual(FilterPick.tap(Genre.rock, picked: [.jazz], shown: genres), [.jazz, .rock])
        XCTAssertEqual(FilterPick.tap(Genre.jazz, picked: [.jazz], shown: genres), [])
        XCTAssertEqual(FilterPick.tap(nil, picked: [Genre.jazz], shown: genres), [])
        let sources: [SourceFilter] = [.tuneIn, .youTubeMusic, .spotify]
        XCTAssertEqual(FilterPick.tap(SourceFilter.tuneIn, picked: [], shown: sources), [.tuneIn])
        XCTAssertEqual(FilterPick.tap(SourceFilter.tuneIn, picked: [.tuneIn, .spotify], shown: sources), [.spotify])
    }

    // MARK: Channels for the tests

    private let now = Fixture.date(2026, 12, 13, 9)
    private let mornings = (1...6).map { Fixture.date(2026, 12, $0, 9) }

    private func station(_ id: String, _ title: String, _ genre: Genre, plays: [Date] = []) -> Listen {
        var listen = Fixture.station(id, title, genre: genre, favorite: true)
        listen.plays = plays
        listen.lastStarted = plays.last
        return listen
    }

    private func playlist(_ id: String, _ title: String, _ genre: Genre, plays: [Date] = []) -> Listen {
        Fixture.playlist(id, title, genre: genre, favorite: true, plays: plays, lastStarted: plays.last)
    }

    /// A YouTube Music album (its container ID starts with 1004).
    private func album(_ id: String, _ title: String, _ genre: Genre, plays: [Date] = []) -> Listen {
        var listen = Listen(title: title, uri: "x-rincon-cpcontainer:1004006c\(id)?sid=284&flags=108&sn=32",
                            metadata: "", artURL: nil)
        listen.genre = genre
        listen.isFavorite = true
        listen.plays = plays
        listen.lastStarted = plays.last
        return listen
    }

    private lazy var jazzRadio = station("s7001", "Jazz Radio", .jazz, plays: mornings)
    private lazy var rockRadio = station("s7002", "Rock Radio", .rock, plays: mornings)
    private lazy var classicalRadio = station("s7003", "Classical Radio", .classical)
    private lazy var jazzMix = playlist("pl70", "Jazz Mix", .jazz, plays: mornings)
    private lazy var rockMix = playlist("pl71", "Rock Mix", .rock)
    private lazy var classicalMix = playlist("pl72", "Classical Mix", .classical, plays: mornings)
    private lazy var jazzAlbum = album("al70", "Kind of Blue", .jazz, plays: mornings)
    private lazy var rockAlbum = album("al71", "Rumours", .rock)

    private var everything: [Listen] {
        [jazzRadio, rockRadio, classicalRadio, jazzMix, rockMix, classicalMix, jazzAlbum, rockAlbum]
    }

    /// In memory: LibraryStore() reads the saved library and upsert saves it, so clear the
    /// file first. The sandbox puts the real one back afterwards.
    private func store(_ listens: [Listen]) -> LibraryStore {
        try? FileManager.default.removeItem(at: SandboxedState.libraryURL)
        var store = LibraryStore()
        XCTAssertTrue(store.listens.isEmpty, "starts empty")
        // merge, not upsert: upsert rebuilds a new TuneIn station and drops its play history.
        store.merge(listens)
        return store
    }

    private func sections(_ library: LibraryStore, sources: Set<SourceFilter> = [], kinds: Set<KindFilter> = [],
                          genres: Set<Genre> = []) -> HomeSections {
        HomeSections.build(library: library, sources: sources, kinds: kinds, genres: genres, shuffleSeed: nil,
                           now: now, disabledSources: [], disabledGenres: [])
    }

    private func favorites(_ shown: HomeSections) -> Set<String> {
        Set(shown.favorites.flatMap(\.items).map(\.title))
    }

    /// Every Channel the home screen shows, from every section.
    private func everyChannel(_ shown: HomeSections) -> [Listen] {
        shown.suggested + shown.newChannels + shown.recent + shown.favorites.flatMap(\.items)
    }

    // MARK: Any pill within a row, every row across them (rule 5)

    func testWithinARowAChannelMatchesAnyPickedPill() {
        let library = store(everything)
        XCTAssertEqual(favorites(sections(library, kinds: [.stations, .albums])),
                       ["Jazz Radio", "Rock Radio", "Classical Radio", "Kind of Blue", "Rumours"])
        XCTAssertEqual(favorites(sections(library, genres: [.jazz, .classical])),
                       ["Jazz Radio", "Classical Radio", "Jazz Mix", "Classical Mix", "Kind of Blue"])
        XCTAssertEqual(favorites(sections(library, sources: [.tuneIn, .youTubeMusic])), Set(everything.map(\.title)))
    }

    func testAcrossRowsAChannelMustMatchEveryRow() {
        let library = store(everything)
        XCTAssertEqual(favorites(sections(library, kinds: [.playlists, .albums], genres: [.rock])),
                       ["Rock Mix", "Rumours"])
        XCTAssertEqual(favorites(sections(library, sources: [.tuneIn], kinds: [.stations], genres: [.jazz, .rock])),
                       ["Jazz Radio", "Rock Radio"])
        XCTAssertEqual(favorites(sections(library, sources: [.youTubeMusic], genres: [.classical])), ["Classical Mix"])
        XCTAssertTrue(sections(library, sources: [.tuneIn], kinds: [.albums]).isEmpty, "TuneIn has no albums")
    }

    func testEverySectionFollowsTheCombinedPick() {
        let library = store(everything)
        let kinds: Set<KindFilter> = [.stations, .playlists], genres: Set<Genre> = [.jazz, .classical]
        let shown = sections(library, kinds: kinds, genres: genres)
        XCTAssertFalse(shown.suggested.isEmpty, "the fixture has suggestions at 9 AM")
        for listen in everyChannel(shown) {
            XCTAssertTrue(kinds.contains(listen.kindFilter), "\(listen.title) is a station or playlist")
            XCTAssertTrue(genres.contains(listen.effectiveGenre), "\(listen.title) is jazz or classical")
        }
        XCTAssertFalse(shown.suggested.contains { $0.title == "Kind of Blue" }, "the album is left out of Suggested")
    }

    func testNoPicksMeansEverything() {
        let library = store(everything)
        XCTAssertEqual(favorites(sections(library)), Set(everything.map(\.title)))
        XCTAssertEqual(favorites(sections(library, sources: [.all], kinds: [.all])), Set(everything.map(\.title)),
                       "All in a set is the same as nothing picked")
    }

    // MARK: Pills another row takes away (rule 6)

    func testTheKindRowShowsOnlyKindsInThePickedSources() {
        let library = store(everything)
        XCTAssertEqual(sections(library, sources: [.tuneIn]).kinds, [.all, .stations])
        XCTAssertEqual(sections(library, sources: [.youTubeMusic]).kinds, [.all, .playlists, .albums])
        XCTAssertEqual(sections(library, sources: [.tuneIn, .youTubeMusic]).kinds, [.all, .stations, .playlists, .albums])
    }

    // MARK: Genre, then Source, then Kind (build 462)

    func testPickingAKindDoesntChangeTheGenreRow() {
        let library = store(everything)
        let every = Set(sections(library).genres)
        XCTAssertEqual(every, [.jazz, .rock, .classical])
        XCTAssertEqual(Set(sections(library, kinds: [.albums]).genres), every, "albums are only jazz and rock, but every genre stays")
        XCTAssertEqual(Set(sections(library, kinds: [.stations, .albums]).genres), every)
    }

    func testTheGenreRowListsEveryGenreWhateverElseIsPicked() {
        // Build 467: Genre is the top row, so nothing below it shrinks it.
        let library = store([station("s7101", "Jazz Radio", .jazz), playlist("pl7101", "Rock Mix", .rock),
                             playlist("pl7102", "Classical Mix", .classical)])
        let every: Set<Genre> = [.jazz, .rock, .classical]
        XCTAssertEqual(Set(sections(library).genres), every)
        XCTAssertEqual(Set(sections(library, sources: [.tuneIn]).genres), every, "TuneIn is only jazz")
        XCTAssertEqual(Set(sections(library, sources: [.youTubeMusic]).genres), every)
        XCTAssertEqual(Set(sections(library, sources: [.tuneIn], kinds: [.stations]).genres), every)
    }

    func testTheSourceRowListsOnlySourcesWithChannelsInThePickedGenres() {
        let library = store([station("s7101", "Jazz Radio", .jazz), playlist("pl7101", "Rock Mix", .rock),
                             playlist("pl7102", "Jazz Mix", .jazz)])
        XCTAssertEqual(Set(sections(library).sources), [.all, .tuneIn, .youTubeMusic])
        XCTAssertEqual(Set(sections(library, genres: [.jazz]).sources), [.all, .tuneIn, .youTubeMusic])
        XCTAssertEqual(sections(library, genres: [.rock]).sources, [.all, .youTubeMusic], "no rock on TuneIn")
        XCTAssertEqual(Set(sections(library, genres: [.rock, .jazz]).sources), [.all, .tuneIn, .youTubeMusic])
    }

    func testTheSourceRowHidesWhenOneSourceIsLeft() {
        let library = store([station("s7101", "Jazz Radio", .jazz), playlist("pl7101", "Rock Mix", .rock)])
        let oneSource = sections(library, genres: [.rock])
        XCTAssertEqual(oneSource.sources, [.all, .youTubeMusic])
        XCTAssertLessThanOrEqual(oneSource.sources.count, 2, "so the row hides")
        XCTAssertGreaterThan(sections(library).sources.count, 2, "two sources, so the row shows")
    }

    func testTheKindRowListsKindsLeftAfterGenreAndSource() {
        let library = store(everything)
        // Classical is a station and a playlist, no album.
        XCTAssertEqual(sections(library, genres: [.classical]).kinds, [.all, .stations, .playlists])
        XCTAssertEqual(sections(library, genres: [.jazz, .rock]).kinds, [.all, .stations, .playlists, .albums])
        XCTAssertEqual(sections(library, sources: [.youTubeMusic], genres: [.rock]).kinds, [.all, .playlists, .albums])
    }

    func testTheKindRowHidesWhenOneKindIsLeft() {
        // TODO 20 (Dean): the row hides with one kind left and shows with two or more.
        let library = store(everything)
        let oneKind = sections(library, sources: [.youTubeMusic], genres: [.classical])
        XCTAssertEqual(oneKind.kinds, [.all, .playlists], "only Classical Mix is left")
        XCTAssertLessThanOrEqual(oneKind.kinds.count, 2, "so the row hides")
        XCTAssertEqual(sections(library, sources: [.tuneIn], genres: [.jazz]).kinds, [.all, .stations], "TuneIn is only stations")
        XCTAssertGreaterThan(sections(library, sources: [.youTubeMusic], genres: [.jazz]).kinds.count, 2,
                             "Jazz Mix and Kind of Blue are two kinds, so the row shows")
    }

    func testAKindPickDoesntChangeTheSourceRow() {
        let library = store(everything)
        let every = sections(library).sources
        XCTAssertEqual(Set(every), [.all, .tuneIn, .youTubeMusic])
        XCTAssertEqual(sections(library, kinds: [.albums]).sources, every, "TuneIn has no albums, but Kind is below Source")
        XCTAssertEqual(Set(sections(library, genres: [.classical]).sources), [.all, .tuneIn, .youTubeMusic],
                       "classical is on both")
    }

    func testAKindPickDropsWhenAGenrePickTakesItAway() {
        // Albums picked, then Classical picked above it: no classical albums, so Albums drops
        // and the Kind row is back to All.
        let library = store(everything)
        let after = sections(library, kinds: [.albums], genres: [.classical])
        XCTAssertFalse(after.kinds.contains(.albums))
        XCTAssertEqual(FilterPick.keep(picked: [KindFilter.albums], shown: Array(after.kinds.dropFirst())), [])
        let mixed = FilterPick.keep(picked: [KindFilter.albums, .stations], shown: Array(after.kinds.dropFirst()))
        XCTAssertEqual(mixed, [.stations], "a pick that's still listed stays")
        XCTAssertEqual(favorites(sections(library, kinds: [], genres: [.classical])), ["Classical Radio", "Classical Mix"])
    }

    func testASourcePickDropsWhenAGenrePickTakesItAway() {
        // TuneIn picked, then Rock picked above it: no rock on TuneIn, so TuneIn drops and the
        // Source row is back to All. The Rock pick stays.
        let library = store([station("s7101", "Jazz Radio", .jazz), playlist("pl7101", "Rock Mix", .rock)])
        let after = sections(library, sources: [.tuneIn], genres: [.rock])
        XCTAssertFalse(after.sources.contains(.tuneIn))
        XCTAssertEqual(FilterPick.keep(picked: [SourceFilter.tuneIn], shown: Array(after.sources.dropFirst())), [])
        XCTAssertTrue(after.genres.contains(.rock), "a Genre pick is never dropped")
        XCTAssertEqual(FilterPick.keep(picked: [Genre.rock], shown: after.genres), [.rock])
        XCTAssertEqual(favorites(sections(library, sources: [], genres: [.rock])), ["Rock Mix"])
    }

    func testAGenrePickIsNeverDroppedByALowerRow() {
        let library = store(everything)
        // Tapping a Source or a Kind never removes a Genre pill or drops a Genre pick (build 467).
        let lower: [(Set<SourceFilter>, Set<KindFilter>)] = [([.tuneIn], []), ([], [.albums]), ([.youTubeMusic], [.albums]), ([.tuneIn], [.albums])]
        for (sources, kinds) in lower {
            let shown = sections(library, sources: sources, kinds: kinds, genres: [.classical])
            XCTAssertTrue(shown.genres.contains(.classical), "\(sources) \(kinds)")
            XCTAssertEqual(Set(shown.genres), [.jazz, .rock, .classical], "no Genre pill goes away")
            XCTAssertEqual(FilterPick.keep(picked: [Genre.classical], shown: shown.genres), [.classical])
        }
    }

    @MainActor
    func testTurningASourceOffLeavesTheOtherPicksAlone() {
        withModel(everything) { model in
            UserDefaults.standard.set(FilterPick.encode(["TuneIn", "YouTube Music", "Spotify"]), forKey: "sourceFilter")
            model.setSource("TuneIn", enabled: false)
            XCTAssertEqual(model.currentFilters.sources, [.youTubeMusic, .spotify])
            model.setSource("TuneIn", enabled: true)
            XCTAssertEqual(model.currentFilters.sources, [.youTubeMusic, .spotify], "turning it back on doesn't re-pick it")
            UserDefaults.standard.set("YouTube Music", forKey: "sourceFilter")
            model.setSource("TuneIn", enabled: false)
            XCTAssertEqual(model.currentFilters.sources, [.youTubeMusic], "turning off a source that wasn't picked changes nothing")
            model.setSource("TuneIn", enabled: true)
        }
    }

    @MainActor
    func testTurningASourceOffInSettingsDropsItsPill() {
        withModel(everything) { model in
            UserDefaults.standard.set("TuneIn|YouTube Music", forKey: "sourceFilter")
            model.setSource("TuneIn", enabled: false)
            XCTAssertEqual(model.currentFilters.sources, [.youTubeMusic])
            model.setSource("TuneIn", enabled: true)
            UserDefaults.standard.set("TuneIn", forKey: "sourceFilter")
            model.setSource("TuneIn", enabled: false)
            XCTAssertEqual(model.currentFilters.sources, [], "an empty row goes back to All")
            model.setSource("TuneIn", enabled: true)
        }
    }

    @MainActor
    func testTurningAGenreOffInSettingsDropsItsPill() {
        withModel(everything) { model in
            model.genreFilters = [.jazz, .rock]
            model.setGenre(.rock, enabled: false)
            XCTAssertEqual(model.genreFilters, [.jazz])
            model.setGenre(.jazz, enabled: false)
            XCTAssertEqual(model.genreFilters, [], "an empty row goes back to All")
        }
    }

    // MARK: Kept across relaunches (rule 7: sources and kinds yes, genres no)

    @MainActor
    private func withModel(_ listens: [Listen], _ body: (AppModel) -> Void) {
        let model = AppModel()
        XCTAssertTrue(model.library.listens.isEmpty, "sandbox should start with an empty library")
        for listen in listens { model.library.upsert(listen) }
        model.groups = [officeAlone]
        body(model)
        model.nowPlaying = NowPlaying()   // keep the play-history timer from saving after the test
    }

    func testPicksRoundTripThroughTheirSavedForm() {
        let kinds: Set<KindFilter> = [.stations, .albums]
        let saved = FilterPick.encode(Set(kinds.map(\.rawValue)))
        XCTAssertEqual(FilterPick.kinds(saved), kinds)
        let sources: Set<SourceFilter> = [.tuneIn, .youTubeMusic]
        XCTAssertEqual(FilterPick.sources(FilterPick.encode(Set(sources.map(\.rawValue)))), sources)
    }

    func testAnOlderSingleOrAllPickStillReadsBack() {
        XCTAssertEqual(FilterPick.sources("TuneIn"), [.tuneIn], "what the app saved before multi-select")
        XCTAssertEqual(FilterPick.kinds("Albums"), [.albums])
        XCTAssertEqual(FilterPick.sources("All"), [])
        XCTAssertEqual(FilterPick.kinds(""), [])
    }

    @MainActor
    func testSourcesAndKindsAreKeptAcrossARelaunch() {
        withModel(everything) { _ in
            UserDefaults.standard.set(FilterPick.encode(["TuneIn", "YouTube Music"]), forKey: "sourceFilter")
            UserDefaults.standard.set(FilterPick.encode(["Stations", "Albums"]), forKey: "kindFilter")
        }
        let relaunched = AppModel()
        XCTAssertEqual(relaunched.currentFilters.sources, [.tuneIn, .youTubeMusic])
        XCTAssertEqual(relaunched.currentFilters.kinds, [.stations, .albums])
        relaunched.nowPlaying = NowPlaying()
    }

    @MainActor
    func testASinglePickSavedByAnOlderVersionStillApplies() {
        UserDefaults.standard.set("TuneIn", forKey: "sourceFilter")   // how builds before 448 saved it
        UserDefaults.standard.set("Stations", forKey: "kindFilter")
        withModel(everything) { model in
            XCTAssertEqual(model.currentFilters.sources, [.tuneIn])
            XCTAssertEqual(model.currentFilters.kinds, [.stations])
            XCTAssertEqual(Set(model.favoritesInView.map(\.title)), ["Jazz Radio", "Rock Radio", "Classical Radio"])
        }
        UserDefaults.standard.set("All", forKey: "sourceFilter")
        UserDefaults.standard.set("All", forKey: "kindFilter")
        try? FileManager.default.removeItem(at: SandboxedState.libraryURL)   // the first model saved its library
        withModel(everything) { model in
            XCTAssertEqual(model.favoritesInView.count, everything.count, "an older All is still All")
        }
    }

    @MainActor
    func testGenresAreNotKeptAcrossARelaunch() {
        withModel(everything) { model in model.genreFilters = [.jazz, .rock] }
        let relaunched = AppModel()
        XCTAssertEqual(relaunched.genreFilters, [])
        relaunched.nowPlaying = NowPlaying()
    }

    // MARK: Next, Previous and Suggestions follow the combined pick (rule 8)

    @MainActor
    private func nowPlaying(_ model: AppModel) -> Listen? { model.library.listen(model.nowPlaying.sourceURI) }

    @MainActor
    func testFavoritesInViewFollowTheCombinedPick() {
        withModel(everything) { model in
            UserDefaults.standard.set("Playlists|Albums", forKey: "kindFilter")
            model.genreFilters = [.rock]
            XCTAssertEqual(Set(model.favoritesInView.map(\.title)), ["Rock Mix", "Rumours"])
        }
    }

    @MainActor
    func testNextChannelStaysInsideTheCombinedPick() {
        withModel(everything) { model in
            UserDefaults.standard.set("Stations|Albums", forKey: "kindFilter")
            model.genreFilters = [.jazz, .rock]
            model.play(jazzRadio)
            var visited: Set<String> = []
            for _ in 0..<8 {
                model.nextFavorite()
                if let playing = nowPlaying(model) { visited.insert(playing.title) }
            }
            XCTAssertEqual(visited, ["Jazz Radio", "Rock Radio", "Kind of Blue", "Rumours"])
        }
    }

    @MainActor
    func testPreviousChannelStaysInsideTheCombinedPick() {
        withModel(everything) { model in
            UserDefaults.standard.set("YouTube Music", forKey: "sourceFilter")
            model.genreFilters = [.classical, .jazz]
            model.play(jazzMix)
            var visited: Set<String> = []
            for _ in 0..<8 {
                model.previousFavorite()
                if let playing = nowPlaying(model) { visited.insert(playing.title) }
            }
            XCTAssertEqual(visited, ["Jazz Mix", "Classical Mix", "Kind of Blue"])
        }
    }

    @MainActor
    func testNextKeepsThePickFromWhenTheChannelStarted() {
        withModel(everything) { model in
            UserDefaults.standard.set("Stations|Playlists", forKey: "kindFilter")
            model.genreFilters = [.rock]
            model.play(rockRadio)
            UserDefaults.standard.set("Albums", forKey: "kindFilter")   // changed after the start
            model.genreFilters = [.jazz]
            var visited: Set<String> = []
            for _ in 0..<4 {
                model.nextFavorite()
                if let playing = nowPlaying(model) { visited.insert(playing.title) }
            }
            XCTAssertEqual(visited, ["Rock Radio", "Rock Mix"])
        }
    }

    @MainActor
    func testHomeSuggestionsFollowTheCombinedPick() {
        // Suggested leaves out the top three Recent Channels, and Jazz Mix and Classical Mix are
        // both recent, so two more without plays give Suggested something to offer.
        let more = [playlist("pl73", "Jazz Essentials", .jazz), playlist("pl74", "Piano Classics", .classical)]
        withModel(everything + more) { model in
            model.genreFilters = [.jazz, .classical]
            let shown = model.homeSections(sources: [.youTubeMusic], kinds: [.playlists], shuffleSeed: nil, now: now)
            XCTAssertFalse(shown.suggested.isEmpty)
            for listen in shown.suggested {
                XCTAssertEqual(listen.kindFilter, .playlists, listen.title)
                XCTAssertTrue([Genre.jazz, .classical].contains(listen.effectiveGenre), listen.title)
            }
        }
    }

    func testWidgetSuggestionsStartInsideTheCombinedPick() {
        // Jazz Radio and Kind of Blue are recent, which Suggested leaves out, so two more jazz
        // stations without plays fill the half inside the pick.
        let more = [station("s7004", "Jazz FM", .jazz), station("s7005", "Smooth Jazz", .jazz)]
        let library = store(everything + more)
        let kinds: Set<KindFilter> = [.stations, .albums], genres: Set<Genre> = [.jazz]
        let picks = library.widgetSuggestions(sources: [], kinds: kinds, genres: genres, count: 4, now: now)
        XCTAssertGreaterThanOrEqual(picks.count, 2)
        let firstHalf = picks.prefix(2)
        XCTAssertFalse(firstHalf.isEmpty)
        for listen in firstHalf {
            XCTAssertTrue(kinds.contains(listen.kindFilter) && listen.effectiveGenre == .jazz,
                          "\(listen.title) is a jazz station or album")
        }
    }

    func testANarrowPickWhoseChannelsAreAllRecentStillLeadsTheWidget() {
        // Build 454: the only jazz stations and albums are Jazz Radio and Kind of Blue, and both
        // are among the three most recent. The widget's first half still shows them.
        let library = store(everything)
        let picks = library.widgetSuggestions(sources: [], kinds: [.stations, .albums], genres: [.jazz], count: 4, now: now)
        XCTAssertEqual(Set(picks.prefix(2).map(\.title)), ["Jazz Radio", "Kind of Blue"])
    }

    func testHomeSuggestedStillLeavesOutRecentChannels() {
        // Home's Suggested row is unchanged: with that same pick it has nothing left to offer,
        // because Recent already shows both.
        let shown = sections(store(everything), kinds: [.stations, .albums], genres: [.jazz])
        XCTAssertEqual(Set(shown.recent.map(\.title)), ["Jazz Radio", "Kind of Blue"])
        XCTAssertTrue(shown.suggested.isEmpty, "\(shown.suggested.map(\.title))")
    }
}
#endif
