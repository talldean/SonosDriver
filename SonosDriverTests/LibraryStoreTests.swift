import XCTest
@testable import SonosDriver

final class LibraryStoreTests: SandboxedTestCase {
    private func store(_ listens: [Listen]) -> LibraryStore {
        var store = LibraryStore()
        XCTAssertTrue(store.listens.isEmpty, "sandbox should start with an empty library")
        for listen in listens { store.upsert(listen) }
        return store
    }

    // MARK: Other genre (1.82)

    func testOtherIsOnlySuggestedWhenPicked() {
        let store = store([Fixture.playlist("a", "Morning Mix", favorite: true),
                           Fixture.playlist("x", "Christmas Classics", favorite: true)])
        XCTAssertEqual(store.suggested().map(\.title), ["Morning Mix"], "not suggested by default")
        XCTAssertEqual(store.suggested(genre: .other).map(\.title), ["Christmas Classics"], "suggested once Other is picked")
        XCTAssertEqual(store.favoritesByGenre.last?.0, .other, "still in Favorites, as the last row")
    }

    // MARK: Adding without duplicates

    func testSameStationTwiceIsOneEntry() {
        var store = store([Fixture.station("s24861", "KEXP")])
        store.upsert(Fixture.station("s24861", "KEXP 90.3"))
        XCTAssertEqual(store.listens.count, 1)
        XCTAssertEqual(store.listens.first?.title, "KEXP 90.3", "title is updated")
    }

    func testTuneInNewAndClassicAreTheSameStation() {
        var store = store([Fixture.station("s24861", "KEXP")])
        store.upsert(Listen(title: "KEXP", uri: "x-sonosapi-stream:s24861?sid=333&flags=8224&sn=26", metadata: "", artURL: nil))
        XCTAssertEqual(store.listens.count, 1)
        XCTAssertTrue(store.contains("x-sonosapi-stream:s24861?sid=303&flags=8300&sn=4"),
                      "the speaker's rewritten URI still finds the station")
    }

    func testUpdateKeepsFavoriteUnlessAsked() {
        var store = store([])
        store.upsert(Fixture.playlist("abc", "Mix"), favorite: true)
        store.upsert(Fixture.playlist("abc", "Mix renamed"))
        XCTAssertEqual(store.listens.first?.isFavorite, true)
        store.upsert(Fixture.playlist("abc", "Mix"), favorite: false)
        XCTAssertEqual(store.listens.first?.isFavorite, false)
    }

    // MARK: Duplicate SoundCloud track (TODO: duplicate channels)

    private static let soundCloudFav = "x-sonos-http:track%3a1234567.mp3?sid=160&flags=8224&sn=7"
    private static let soundCloudOther = "x-sonos-http:track%3A1234567.mp3?sid=160&flags=8232&sn=9"

    /// A play recorded under another account link or flags (after a recovery remapped the URI,
    /// or the speaker reported its own form) updates the channel instead of adding a copy.
    func testPlayUnderOtherURIFormDoesNotAddCopy() {
        var store = store([])
        store.upsert(Listen(title: "Sam Feldt - Winterdromen (Mixtape)", uri: Self.soundCloudFav, metadata: "", artURL: nil),
                     favorite: true, fromSonos: true)
        let other = Listen(title: "Sam Feldt - Winterdromen (Mixtape)", uri: Self.soundCloudOther, metadata: "", artURL: nil)
        store.markStarted(other)
        store.recordPlay(other)
        XCTAssertEqual(store.listens.count, 1)
        XCTAssertEqual(store.listens.first?.plays.count, 1)
        XCTAssertEqual(store.listens.first?.isFavorite, true)
    }

    /// Copies saved by older builds are merged on launch, keeping plays, favorite and your genre.
    func testExistingDuplicatesAreMergedOnLaunch() throws {
        var fav = Listen(title: "Sam Feldt - Winterdromen (Mixtape)", uri: Self.soundCloudFav, metadata: "", artURL: nil)
        fav.isFavorite = true
        fav.plays = [Fixture.date(2026, 12, 1, 9)]
        var copy = Listen(title: "Sam Feldt - Winterdromen (Mixtape)", uri: Self.soundCloudOther, metadata: "", artURL: nil)
        copy.plays = [Fixture.date(2026, 12, 2, 9)]
        copy.genre = .electronic
        let other = Fixture.playlist("abc", "Something else")
        try JSONEncoder().encode([copy, fav, other]).write(to: SandboxedState.libraryURL)

        let store = LibraryStore()
        XCTAssertEqual(store.listens.count, 2)
        let merged = try XCTUnwrap(store.listen(Self.soundCloudFav))
        XCTAssertTrue(merged.isFavorite)
        XCTAssertEqual(merged.uri, Self.soundCloudFav, "the favorite's URI is kept")
        XCTAssertEqual(merged.plays.count, 2)
        XCTAssertEqual(merged.genre, .electronic)
        XCTAssertEqual(LibraryStore().listens.count, 2, "the merge was saved")
    }

    /// The same mix saved twice in Sonos Favorites, under two unrelated links.
    private static let savedTwice = [
        Listen(title: "Sam Feldt - Winterdromen (Mixtape)", uri: "x-sonos-http:track%3a111.mp3?sid=160&flags=8224&sn=7", metadata: "", artURL: nil),
        Listen(title: "Sam Feldt -  Winterdromen (Mixtape)", uri: "x-sonos-http:track%3a222.mp3?sid=160&flags=8224&sn=7", metadata: "", artURL: nil),
    ]

    func testSonosFavoritesSavedTwiceImportOnce() {
        XCTAssertEqual(LibraryStore.withoutDuplicates(Self.savedTwice).count, 1)
        var store = store([])
        XCTAssertEqual(importFavorites(Self.savedTwice, into: &store), 1)
        XCTAssertEqual(importFavorites(Self.savedTwice, into: &store), 0, "a second import adds nothing")
        XCTAssertEqual(store.replaceFavorites(with: Self.savedTwice), 1)
        XCTAssertEqual(store.replaceSonosFavorites(with: Self.savedTwice), 1)
        XCTAssertEqual(store.listens.count, 1)
    }

    func testTitlesThatDifferOnlyInCaseAreDifferentPlaylists() {
        let a = Fixture.playlist("AAA", "Retro Cocktail Party"), b = Fixture.playlist("BBB", "Retro cocktail party")
        XCTAssertEqual(LibraryStore.withoutDuplicates([a, b]).count, 2)
    }

    func testSameTitleFromDifferentServicesIsKept() {
        let other = Listen(title: "Sam Feldt - Winterdromen (Mixtape)", uri: "x-sonosapi-hls-static:abc?sid=284&flags=8&sn=32", metadata: "", artURL: nil)
        XCTAssertEqual(LibraryStore.withoutDuplicates([Self.savedTwice[0], other]).count, 2)
    }

    func testFavoritesSavedTwiceAreMergedOnLaunch() throws {
        var a = Self.savedTwice[0], b = Self.savedTwice[1]
        a.isFavorite = true; a.fromSonos = true
        b.isFavorite = true; b.fromSonos = true
        b.plays = [Fixture.date(2026, 12, 2, 9)]
        try JSONEncoder().encode([a, b]).write(to: SandboxedState.libraryURL)
        let store = LibraryStore()
        XCTAssertEqual(store.listens.count, 1)
        XCTAssertEqual(store.listens.first?.plays.count, 1, "plays from the copy are kept")
    }

    // MARK: Settings › Sources

    func testTurnedOffSourceIsHiddenNotDeleted() {
        let cloud = Listen(title: "Sam Feldt - Winterdromen", uri: "x-sonos-http:track%3a1.mp3?sid=160&flags=8224&sn=5", metadata: "", artURL: nil)
        var store = store([Fixture.station("s24861", "KEXP", favorite: true), Fixture.playlist("abc", "Mix", favorite: true)])
        store.upsert(cloud, favorite: true)
        XCTAssertEqual(store.enabledOnly(disabled: ["SoundCloud"]).listens.count, 2)
        XCTAssertFalse(store.enabledOnly(disabled: ["SoundCloud"]).listens.contains { $0.service == "SoundCloud" })
        XCTAssertEqual(store.listens.count, 3, "nothing is deleted")

        LibraryStore.disabledSources = ["SoundCloud", "TuneIn"]
        XCTAssertEqual(store.enabledOnly().listens.map(\.service), ["YouTube Music"])
        LibraryStore.disabledSources = []
        XCTAssertEqual(store.enabledOnly().listens.count, 3, "turning it back on brings everything back")
    }

    // MARK: Settings › Genres

    func testTurnedOffGenreIsHiddenNotDeleted() {
        let store = store([Fixture.station("s1", "KEXP", genre: .rock), Fixture.playlist("abc", "Soul Jazz", genre: .jazz)])
        XCTAssertEqual(store.enabledOnly(disabled: [], disabledGenres: [.rock]).listens.map(\.title), ["Soul Jazz"])
        LibraryStore.disabledGenres = [.jazz]
        XCTAssertEqual(store.enabledOnly().listens.map(\.title), ["KEXP"])
        XCTAssertEqual(LibraryStore.disabledGenres, [.jazz], "saved")
        LibraryStore.disabledGenres = []
        XCTAssertEqual(store.enabledOnly().listens.count, 2, "turning it back on brings everything back")
        XCTAssertEqual(store.listens.count, 2, "nothing is deleted")
    }

    func testGenresListShowsGenresWithChannelsPlusTurnedOffInMenuOrder() {
        let store = store([Fixture.station("s1", "KEXP", genre: .rock), Fixture.playlist("abc", "Soul Jazz", genre: .jazz)])
        XCTAssertEqual(store.allGenres(disabled: []), [.jazz, .rock])
        XCTAssertEqual(store.allGenres(disabled: [.mixed, .chill]), [.chill, .jazz, .rock, .mixed])
        XCTAssertEqual(store.channelsByGenre[.rock], 1)
    }

    func testSourcesListShowsOnlySourcesWithChannelsPlusTurnedOff() {
        var store = store([Fixture.playlist("abc", "Mix"), Fixture.station("s24861", "KEXP")])
        XCTAssertEqual(store.allSources(disabled: []), ["TuneIn", "YouTube Music"], "no SoundCloud or Spotify without channels")
        XCTAssertEqual(store.allSources(disabled: ["SoundCloud"]), ["SoundCloud", "TuneIn", "YouTube Music"],
                       "a turned-off source stays listed so it can be turned back on")
        store.upsert(Listen(title: "Hits", uri: "x-sonosapi-radio:abc?sid=303&flags=8300&sn=1", metadata: "", artURL: nil))
        let sources = store.allSources(disabled: [])
        XCTAssertEqual(sources, sources.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        XCTAssertEqual(store.channelsBySource["TuneIn"], 1)
    }

    // MARK: Radio genres from airplay (Sonos Radio)

    private static let radioURI = "x-sonosapi-radio:sonos%3aRADIO%3asss?sid=303&flags=8300&sn=4"

    func testAirplayVotesSetGenreOnlyOnceThereAreEnough() {
        var store = store([Listen(title: "Sonos Sound System", uri: Self.radioURI, metadata: "", artURL: nil)])
        for _ in 0..<4 { store.addAirplayVote(.hipHop, for: Self.radioURI) }
        XCTAssertNil(store.listen(Self.radioURI)?.artistGenre, "4 songs isn't enough")
        store.addAirplayVote(.hipHop, for: Self.radioURI)
        XCTAssertEqual(store.listen(Self.radioURI)?.effectiveGenre, .hipHop)
        for _ in 0..<7 { store.addAirplayVote(.rnb, for: Self.radioURI) }
        XCTAssertEqual(store.listen(Self.radioURI)?.effectiveGenre, .rnb, "keeps updating as songs add up")
        XCTAssertEqual(store.listen(Self.radioURI)?.airplayVotes?[.hipHop], 5)
    }

    func testAirplayNeedsAClearMajorityAndNeverBeatsYourPick() {
        XCTAssertNil(LibraryStore.airplayWinner([.rock: 5, .pop: 4, .jazz: 4]), "5 of 13 is under 40%")
        XCTAssertEqual(LibraryStore.airplayWinner([.rock: 6, .pop: 4, .jazz: 4]), .rock)
        var store = store([Listen(title: "Sonos Sound System", uri: Self.radioURI, metadata: "", artURL: nil)])
        let station = store.listens[0]
        store.setGenre(.jazz, for: station)
        for _ in 0..<6 { store.addAirplayVote(.rock, for: Self.radioURI) }
        XCTAssertEqual(store.listen(Self.radioURI)?.effectiveGenre, .jazz)
    }

    func testAirplayVotesSurviveSaving() throws {
        var store = store([Listen(title: "Sonos Sound System", uri: Self.radioURI, metadata: "", artURL: nil)])
        store.addAirplayVote(.chill, for: Self.radioURI)
        XCTAssertEqual(LibraryStore().listen(Self.radioURI)?.airplayVotes, [.chill: 1])
    }

    func testSourceWithNoChannelsLeftDropsOutOfThePicker() {
        let radio = Listen(title: "Dinner Party", uri: "x-sonosapi-radio:sonos%3aRADIO%3adp?sid=303&flags=8300&sn=4", metadata: "", artURL: nil)
        var store = store([Fixture.station("s24861", "KEXP"), radio])
        let order = SourceFilter.ranked(by: [:])
        XCTAssertEqual(store.sourcesWithChannels(in: order), [.sonosRadio, .tuneIn])
        store.remove(radio)
        XCTAssertEqual(store.sourcesWithChannels(in: order), [.tuneIn])
    }

    func testBookSavedBeforeAudibleWasKnownMovesToAudible() throws {
        var book = Listen(title: "Guns, Germs, and Steel", uri: "x-rincon-cpcontainer:101340c8reftitle%3aB004G7VN04_com?sid=239&flags=16584&sn=13",
                          metadata: "", artURL: nil)
        book.service = "Other"
        try JSONEncoder().encode([book]).write(to: SandboxedState.libraryURL)
        let store = LibraryStore()
        XCTAssertEqual(store.listens.first?.service, "Audible")
        XCTAssertEqual(store.listens.first?.effectiveGenre, .audiobooks)
        XCTAssertEqual(store.sourcesWithChannels(in: SourceFilter.ranked(by: [:])), [.audible])
    }

    func testArtistSavedAsRadioGetsItsContainerBackOnLaunch() throws {
        var artist = Listen(title: "Cafe Music BGM channel", uri: "x-sonosapi-radio:ALkSOiABC?sid=284&flags=8300&sn=32",
                            metadata: "<upnp:class>object.container.person.musicArtist.#ARTIST</upnp:class>", artURL: nil)
        artist.isFavorite = true
        try JSONEncoder().encode([artist]).write(to: SandboxedState.libraryURL)
        let store = LibraryStore()
        XCTAssertEqual(store.listens.first?.uri, "x-rincon-cpcontainer:10050044ALkSOiABC?sid=284&flags=8300&sn=32")
        XCTAssertEqual(store.listens.first?.kind, .playlist)
    }

    // MARK: New Channels

    func testNewChannelsAreRecentUnplayedFavoritesNewestFirst() {
        var store = store([])
        for n in 1...7 { store.upsert(Fixture.playlist("p\(n)", "Mix \(n)"), favorite: true) }
        store.upsert(Fixture.playlist("x", "Just played"))   // not a favorite
        let new = store.newChannels()
        XCTAssertEqual(new.count, 5, "at most five")
        XCTAssertEqual(new.first?.title, "Mix 7", "newest first")

        store.markStarted(Fixture.playlist("p7", "Mix 7"))
        XCTAssertFalse(store.newChannels().contains { $0.title == "Mix 7" }, "played falls out")
        store.clearPlayHistory()
        XCTAssertFalse(store.newChannels().contains { $0.title == "Mix 7" }, "and stays out")

        XCTAssertTrue(store.newChannels(now: Date().addingTimeInterval(49 * 3600)).isEmpty, "older than 48 hours falls out")
    }

    func testReloadDoesNotMakeEverythingNew() {
        var store = store([])
        XCTAssertEqual(store.replaceFavorites(with: [Fixture.playlist("a", "A"), Fixture.station("s1", "KEXP")]), 2)
        XCTAssertTrue(store.newChannels().isEmpty)
    }

    /// Mirrors AppModel.importSonosFavorites ("Add New From Sonos Favorites"), which needs a speaker to run.
    private func importFavorites(_ favorites: [Listen], into store: inout LibraryStore) -> Int {
        var added = 0
        for listen in LibraryStore.withoutDuplicates(favorites)
        where listen.kind != .other && !store.contains(listen.uri) && !store.hasFavorite(titled: listen) {
            store.upsert(listen, favorite: true)
            added += 1
        }
        return added
    }

    func testImportAddsOnlyNewOnes() {
        var store = store([Fixture.station("s24861", "KEXP")])
        let favorites = [
            Listen(title: "KEXP", uri: "x-sonosapi-stream:s24861?sid=333&flags=8224&sn=26", metadata: "", artURL: nil),
            Fixture.playlist("abc", "Jazz Mix"),
            Listen(title: "A file", uri: "x-file-cifs://nas/music/song.mp3", metadata: "", artURL: nil),
        ]
        XCTAssertEqual(importFavorites(favorites, into: &store), 1, "only the playlist is new; local files are skipped")
        XCTAssertEqual(importFavorites(favorites, into: &store), 0, "running it again adds nothing")
        XCTAssertEqual(store.listens.count, 2)
    }

    func testToggleFavoriteAndRemove() {
        var store = store([Fixture.station("s24861", "KEXP")])
        store.toggleFavorite(Fixture.station("s24861", "KEXP"))
        XCTAssertEqual(store.listens.first?.isFavorite, true)
        store.toggleFavorite(Fixture.station("s24861", "KEXP"))
        XCTAssertEqual(store.listens.first?.isFavorite, false)
        store.remove(Fixture.station("s24861", "KEXP"))
        XCTAssertTrue(store.listens.isEmpty)
    }

    func testLibraryIsSavedToDisk() {
        var store = store([])
        store.upsert(Fixture.station("s24861", "KEXP"), favorite: true)
        let reloaded = LibraryStore()
        XCTAssertEqual(reloaded.listens.map(\.title), ["KEXP"])
        XCTAssertEqual(reloaded.listens.first?.isFavorite, true)
    }

    func testSetGenre() {
        var store = store([Fixture.station("s24861", "KEXP")])
        store.setGenre(.jazz, for: Fixture.station("s24861", "KEXP"))
        XCTAssertEqual(store.listens.first?.effectiveGenre, .jazz)
        store.setGenre(nil, for: Fixture.station("s24861", "KEXP"))
        XCTAssertEqual(store.listens.first?.effectiveGenre, .rock, "back to the guess (KEXP is rock)")
    }

    // MARK: Recent

    func testRecentIsFiveNewestFirst() {
        let now = Date()
        let listens = (1...7).map { i in
            Fixture.playlist("p\(i)", "P\(i)", lastStarted: now.addingTimeInterval(Double(-i * 60)))
        }
        let store = store(listens + [Fixture.playlist("never", "Never played")])
        XCTAssertEqual(store.recent.map(\.title), ["P1", "P2", "P3", "P4", "P5"])
    }

    func testRecentUsesLastStartedOverLastPlay() {
        let now = Date()
        let store = store([
            Fixture.playlist("a", "A", plays: [now.addingTimeInterval(-10)], lastStarted: now.addingTimeInterval(-3600)),
            Fixture.playlist("b", "B", plays: [now.addingTimeInterval(-600)]),
        ])
        XCTAssertEqual(store.recent.map(\.title), ["B", "A"])
    }

    func testMarkStartedAndRecordPlay() {
        var store = store([Fixture.station("s1111", "Old", favorite: true), Fixture.station("s2222", "New")])
        store.markStarted(Fixture.station("s1111", "Old"))
        store.markStarted(Fixture.station("s2222", "New"))
        XCTAssertEqual(store.recent.map(\.title), ["New", "Old"])
        store.recordPlay(Fixture.station("s2222", "New"))
        XCTAssertEqual(store.listen("x-sonosapi-stream:s2222?sid=254&flags=8224&sn=0")?.plays.count, 1)
        XCTAssertEqual(store.listens.count, 2)
    }

    // MARK: Suggested

    func testSuggestedLeavesOutTheFirstThreeRecent() {
        let now = Date()
        let listens = (1...5).map { i in
            Fixture.playlist("p\(i)", "P\(i)", lastStarted: now.addingTimeInterval(Double(-i * 60)))
        }
        let suggested = store(listens).suggested(now: now).map(\.title)
        XCTAssertFalse(suggested.contains("P1"))
        XCTAssertFalse(suggested.contains("P2"))
        XCTAssertFalse(suggested.contains("P3"))
        XCTAssertEqual(Set(suggested), ["P4", "P5"])
    }

    func testSuggestedPrefersWhatYouPlayAtThisTimeOfDay() {
        let now = Fixture.date(2026, 12, 9, 8, 5)  // Wednesday morning
        let morning = Fixture.playlist("m", "Morning Show",
                                       plays: [Fixture.date(2026, 12, 7, 8), Fixture.date(2026, 12, 8, 8)])
        let evening = Fixture.playlist("e", "Evening Show",
                                       plays: [Fixture.date(2026, 12, 7, 20), Fixture.date(2026, 12, 8, 20)])
        // Three things played more recently fill the top of Recent, so neither show is hidden.
        let fillers = (1...3).map { i in
            Fixture.playlist("f\(i)", "Filler \(i)", lastStarted: Fixture.date(2026, 12, 9, 7, i))
        }
        let suggested = store([evening, morning] + fillers).suggested(now: now).map(\.title)
        XCTAssertEqual(suggested.first, "Morning Show")
        XCTAssertFalse(suggested.contains { $0.hasPrefix("Filler") })
    }

    func testSuggestedTopsUpWithFavoritesFirst() {
        let suggested = store([
            Fixture.playlist("a", "Alpha"),
            Fixture.playlist("z", "Zed", favorite: true),
        ]).suggested().map(\.title)
        XCTAssertEqual(suggested, ["Zed", "Alpha"])
    }

    func testSuggestedHasAtMostEight() {
        let store = store((1...12).map { Fixture.playlist("p\($0)", "P\($0)") })
        XCTAssertEqual(store.suggested().count, 8)
    }

    func testSuggestedHonorsGenre() {
        let store = store([
            Fixture.playlist("a", "A", genre: .jazz),
            Fixture.playlist("b", "B", genre: .rock),
        ])
        XCTAssertEqual(store.suggested(genre: .jazz).map(\.title), ["A"])
    }

    // MARK: Widget suggestions (2.29)

    private func jazzAndRock() -> [Listen] {
        (1...4).map { Fixture.playlist("j\($0)", "J\($0)", genre: .jazz) } + (1...4).map { Fixture.playlist("r\($0)", "R\($0)", genre: .rock) }
    }

    func testWidgetSuggestionsWithNoFilterAreTheTopSuggestions() {
        let picks = store(jazzAndRock()).widgetSuggestions(source: .all, genre: nil, count: 4)
        XCTAssertEqual(picks.map(\.title), ["J1", "J2", "J3", "J4"])
    }

    func testFirstHalfOfWidgetSuggestionsFollowsTheGenreFilterAndTheRestGoWider() {
        let picks = store(jazzAndRock()).widgetSuggestions(source: .all, genre: .rock, count: 4)
        XCTAssertEqual(picks.map(\.title), ["R1", "R2", "J1", "J2"])
    }

    func testFirstHalfOfWidgetSuggestionsFollowsTheSourceFilter() {
        let library = store(jazzAndRock() + [Fixture.station("s24861", "KEXP", genre: .rock), Fixture.station("s1111", "WBGO", genre: .jazz)])
        let picks = library.widgetSuggestions(source: .tuneIn, genre: nil, count: 4)
        XCTAssertEqual(picks.map(\.title), ["KEXP", "WBGO", "J1", "J2"])
    }

    func testWidgetSuggestionsFillUpWhenTheFilterHasFew() {
        let library = store(jazzAndRock() + [Fixture.playlist("p1", "Pop One", genre: .pop)])
        let picks = library.widgetSuggestions(source: .all, genre: .pop, count: 4)
        XCTAssertEqual(picks.map(\.title), ["Pop One", "J1", "J2", "J3"])
    }

    func testTheWideWidgetGetsSixteenWithTheFirstHalfFollowingTheFilter() {
        // 2.44: the second Extra Large widget shows 16. Same rule: the first half follow the filter.
        let listens = (1...12).map { Fixture.playlist("j\($0)", "J\($0)", genre: .jazz) }
            + (1...12).map { Fixture.playlist("r\($0)", "R\($0)", genre: .rock) }
        let picks = store(listens).widgetSuggestions(source: .all, genre: .rock, count: WidgetSuggestions.wideCount)
        XCTAssertEqual(picks.count, 16)
        XCTAssertEqual(Set(picks.map(\.uri)).count, 16, "no Channel twice")
        XCTAssertTrue(picks.prefix(8).allSatisfy { $0.title.hasPrefix("R") }, "the first half is Rock")
        XCTAssertTrue(picks.suffix(8).contains { $0.title.hasPrefix("J") }, "the rest go wider")
    }

    func testTheWideWidgetGetsWhatThereIsWhenTheLibraryIsSmall() {
        let picks = store(jazzAndRock()).widgetSuggestions(source: .all, genre: nil, count: WidgetSuggestions.wideCount)
        XCTAssertEqual(picks.count, 8)
    }

    func testTheHomeScreenStillSuggestsEightAtMost() {
        let listens = (1...12).map { Fixture.playlist("j\($0)", "J\($0)", genre: .jazz) }
        XCTAssertEqual(store(listens).suggested().count, 8)
    }

    func testWidgetSuggestionsNeverComeFromAHiddenGenreOrSource() {
        let library = store(jazzAndRock() + [Fixture.station("s24861", "KEXP", genre: .rock)])
        let visible = library.enabledOnly(disabled: ["TuneIn"], disabledGenres: [.jazz])
        let picks = visible.widgetSuggestions(source: .all, genre: nil, count: 4)
        XCTAssertEqual(picks.map(\.title), ["R1", "R2", "R3", "R4"])
        // Even with the filter left on a genre that has since been hidden.
        XCTAssertEqual(visible.widgetSuggestions(source: .all, genre: .jazz, count: 4).map(\.title), ["R1", "R2", "R3", "R4"])
    }

    func testWidgetSuggestionsAreSavedForTheWidgetOnlyWhenTheyChange() {
        let suite = "LibraryStoreTests.widgetSuggestions"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let list = [WidgetSuggestion(uri: "x-sonosapi-stream:s1?sid=254", title: "KEXP", service: "TuneIn", art: URL(string: "https://example.com/a.png"))]
        XCTAssertTrue(WidgetSuggestions.save(list, to: defaults))
        XCTAssertFalse(WidgetSuggestions.save(list, to: defaults), "the same list again isn't a change")
        XCTAssertEqual(WidgetSuggestions.load(from: defaults), list)
        XCTAssertTrue(WidgetSuggestions.save([], to: defaults))
        XCTAssertTrue(WidgetSuggestions.load(from: defaults).isEmpty)
    }

    // MARK: Filters and favorites

    func testSourceFilter() {
        let store = store([Fixture.station("s24861", "KEXP"), Fixture.playlist("abc", "Mix")])
        XCTAssertEqual(store.filtered(by: SourceFilter.all).listens.count, 2)
        XCTAssertEqual(store.filtered(by: SourceFilter.tuneIn).listens.map(\.title), ["KEXP"])
        XCTAssertEqual(store.filtered(by: SourceFilter.youTubeMusic).listens.map(\.title), ["Mix"])
    }

    func testGenreFilter() {
        let store = store([
            Fixture.station("s1111", "A", genre: .jazz),
            Fixture.station("s2222", "B", genre: .rock),
        ])
        XCTAssertEqual(store.filtered(by: Genre?.none).listens.count, 2)
        XCTAssertEqual(store.filtered(by: Genre.jazz).listens.map(\.title), ["A"])
    }

    func testFavoritesByGenreOrder() {
        let store = store([
            Fixture.station("s1111", "rock b", genre: .rock, favorite: true),
            Fixture.playlist("x", "Rock A", genre: .rock, favorite: true),
            Fixture.station("s2222", "Jazz", genre: .jazz, favorite: true),
            Fixture.station("s3333", "Not a favorite", genre: .jazz),
        ])
        let rows = store.favoritesByGenre
        XCTAssertEqual(rows.map(\.0), [.jazz, .rock], "rows follow the Genre list order")
        XCTAssertEqual(rows.map { $0.1.map(\.title) }, [["Jazz"], ["Rock A", "rock b"]], "titles sorted, ignoring case")
        XCTAssertEqual(store.favoriteStations.map(\.title), ["Jazz", "rock b"])
        XCTAssertEqual(store.favoritePlaylists.map(\.title), ["Rock A"])
    }

    func testGenresOnlyListsWhatYouHave() {
        let store = store([
            Fixture.station("s1111", "A", genre: .rock),
            Fixture.station("s2222", "B", genre: .jazz),
            Fixture.station("s3333", "C", genre: .rock),
        ])
        XCTAssertEqual(store.genres, [.jazz, .rock])
    }

    // MARK: Clear All Favorites and Reload

    func testReplaceFavoritesKeepsOnlySonosFavorites() {
        var store = store([])
        store.upsert(Fixture.station("s1111", "Old Jazz", genre: .jazz), favorite: true)
        store.upsert(Fixture.playlist("keep", "Kept Mix"), favorite: true)
        store.setGenre(.rock, for: Fixture.playlist("keep", "Kept Mix"))
        let count = store.replaceFavorites(with: [Fixture.playlist("keep", "Kept Mix"), Fixture.station("s2222", "New Station")])
        XCTAssertEqual(count, 2)
        XCTAssertFalse(store.contains(Fixture.station("s1111", "Old Jazz").uri), "unplayed old favorite is gone")
        XCTAssertEqual(Set(store.listens.filter(\.isFavorite).map(\.title)), ["Kept Mix", "New Station"])
        XCTAssertNil(store.listen(Fixture.playlist("keep", "Kept Mix").uri)?.genre, "genre you set is cleared")
    }

    func testReplaceFavoritesKeepsPlayHistory() {
        var store = store([])
        let played = Fixture.station("s3333", "Played Station")
        store.upsert(played, favorite: true)
        store.recordPlay(played)
        store.replaceFavorites(with: [])
        XCTAssertEqual(store.listen(played.uri)?.isFavorite, false)
        XCTAssertEqual(store.listen(played.uri)?.plays.count, 1, "history stays for Recent and Suggested")
        store.replaceFavorites(with: [Listen(title: "Played Station", uri: "x-sonosapi-stream:s3333?sid=333&flags=8224&sn=26", metadata: "", artURL: nil)])
        XCTAssertEqual(store.listens.count, 1, "re-favorited without a duplicate")
        XCTAssertEqual(store.listens.first?.isFavorite, true)
    }

    // MARK: Clear Sonos Favorites and Reload

    func testOriginIsRecorded() {
        var store = store([])
        store.upsert(Fixture.station("s1111", "Imported"), favorite: true, fromSonos: true)
        store.upsert(Fixture.station("s2222", "Searched"))
        store.toggleFavorite(Fixture.station("s2222", "Searched"))
        XCTAssertEqual(store.listen(Fixture.station("s1111", "Imported").uri)?.fromSonos, true)
        XCTAssertEqual(store.listen(Fixture.station("s2222", "Searched").uri)?.fromSonos, false, "hearted in the app")
    }

    func testReplaceSonosFavoritesKeepsAppAddedOnesWithTheirGenres() {
        var store = store([])
        store.upsert(Fixture.station("s1111", "Old Sonos"), favorite: true, fromSonos: true)
        let mine = Fixture.station("s2222", "Mine")
        store.upsert(mine, favorite: true)            // added in the app
        store.setGenre(.jazz, for: mine)
        let count = store.replaceSonosFavorites(with: [Fixture.station("s3333", "New Sonos")])
        XCTAssertEqual(count, 2)
        XCTAssertFalse(store.contains(Fixture.station("s1111", "Old Sonos").uri))
        XCTAssertEqual(store.listen(mine.uri)?.isFavorite, true)
        XCTAssertEqual(store.listen(mine.uri)?.genre, .jazz, "genre kept")
        XCTAssertEqual(store.listen(Fixture.station("s3333", "New Sonos").uri)?.fromSonos, true)
    }

    func testOlderFavoritesCountAsSonosOnlyWhenTheyMatchASonosFavorite() {
        var store = store([
            Fixture.station("s1111", "Legacy In Sonos", favorite: true),
            Fixture.station("s2222", "Legacy Not In Sonos", favorite: true),
        ])
        store.setGenre(.rock, for: Fixture.station("s1111", "Legacy In Sonos"))
        XCTAssertNil(store.listens.first?.fromSonos, "Fixture favorites predate origin tracking")
        store.replaceSonosFavorites(with: [Fixture.station("s1111", "Legacy In Sonos")])
        let inSonos = store.listen(Fixture.station("s1111", "Legacy In Sonos").uri)
        XCTAssertEqual(inSonos?.isFavorite, true)
        XCTAssertNil(inSonos?.genre, "treated as from Sonos, so its genre is cleared")
        XCTAssertEqual(store.listen(Fixture.station("s2222", "Legacy Not In Sonos").uri)?.isFavorite, true, "kept as app-added")
    }

    func testReplaceAllFavoritesStillDropsAppAddedOnes() {
        var store = store([])
        store.upsert(Fixture.station("s2222", "Mine"), favorite: true)
        store.replaceFavorites(with: [])
        XCTAssertTrue(store.listens.isEmpty)
    }

    // MARK: Other accounts for the same service

    func testQueryValue() {
        let uri = "x-rincon-cpcontainer:1004004cABC?sid=284&flags=76&sn=21"
        XCTAssertEqual(LibraryStore.queryValue("sn", in: uri), "21")
        XCTAssertEqual(LibraryStore.queryValue("sid", in: uri), "284")
        XCTAssertNil(LibraryStore.queryValue("sn", in: "x-rincon-queue:RINCON_1#0"))
    }

    func testAccountVariantsUseTheHouseholdsOtherAccountsMostUsedFirst() {
        let store = store([
            Fixture.playlist("a", "A"), Fixture.playlist("b", "B"),                       // sn=32
            Listen(title: "C", uri: "x-rincon-cpcontainer:1006004cC?sid=284&flags=76&sn=40", metadata: "", artURL: nil),
            Fixture.station("s1111", "Station"),                                          // other service
        ])
        let stale = Listen(title: "101 Christmas Songs", uri: "x-rincon-cpcontainer:1004004cXYZ?sid=284&flags=76&sn=21",
                           metadata: "", artURL: nil)
        XCTAssertEqual(store.accountVariants(of: stale).map(\.uri), [
            "x-rincon-cpcontainer:1004004cXYZ?sid=284&flags=76&sn=32",
            "x-rincon-cpcontainer:1004004cXYZ?sid=284&flags=76&sn=40",
        ])
    }

    func testReplaceURIKeepsFavoriteGenreAndHistory() {
        var store = store([])
        let stale = Listen(title: "Xmas", uri: "x-rincon-cpcontainer:1004004cXYZ?sid=284&flags=76&sn=21", metadata: "", artURL: nil)
        store.upsert(stale, favorite: true)
        store.setGenre(.jazz, for: stale)
        store.recordPlay(stale)
        var fixed = stale
        fixed.uri = "x-rincon-cpcontainer:1004004cXYZ?sid=284&flags=76&sn=32"
        store.replaceURI(of: stale, with: fixed)
        XCTAssertEqual(store.listens.count, 1)
        let entry = store.listens.first
        XCTAssertEqual(entry?.uri, fixed.uri)
        XCTAssertEqual(entry?.isFavorite, true)
        XCTAssertEqual(entry?.genre, .jazz)
        XCTAssertEqual(entry?.plays.count, 1)
    }

    func testSetArtworkIfMissingNeverReplaces() {
        var store = store([])
        let station = Fixture.station("s1111", "No Logo")
        store.upsert(station)
        let uri = store.listens[0].uri   // as stored
        store.setArtworkIfMissing(URL(string: "https://example.com/a.png")!, for: uri)
        store.setArtworkIfMissing(URL(string: "https://example.com/b.png")!, for: uri)
        XCTAssertEqual(store.listen(uri)?.artURL?.lastPathComponent, "a.png")
    }

    func testImportDoesNotDuplicateTheSamePlaylistUnderAnotherAccount() {
        var store = store([Listen(title: "Xmas", uri: "x-rincon-cpcontainer:1004004cXYZ?sid=284&flags=76&sn=32",
                                  metadata: "", artURL: nil)])
        let sonosCopy = Listen(title: "Xmas", uri: "x-rincon-cpcontainer:1004004cXYZ?sid=284&flags=76&sn=21",
                               metadata: "", artURL: nil)
        XCTAssertEqual(importFavorites([sonosCopy], into: &store), 0)
        XCTAssertEqual(store.listens.count, 1)
    }

    func testReloadDropsLearnedGenresOnClearedChannels() {
        var store = store([])
        let played = Fixture.station("s4444", "Learned")
        store.upsert(played, favorite: true, fromSonos: true)
        store.recordPlay(played)
        let uri = store.listens[0].uri
        store.setTuneInDetails(genre: .jazz, logo: nil, for: uri)
        store.replaceSonosFavorites(with: [played])
        let entry = store.listen(uri)
        XCTAssertEqual(entry?.isFavorite, true)
        XCTAssertNil(entry?.tuneInGenre)
        XCTAssertNil(entry?.tuneInLookedUp, "looked up again after the reload")
        XCTAssertEqual(entry?.plays.count, 1, "history kept")
    }

    func testClearPlayHistoryKeepsFavoritesAndGenres() {
        var store = store([])
        let fav = Fixture.playlist("f", "Fav", favorite: true)
        let tagged = Fixture.playlist("t", "Tagged")
        let passing = Fixture.playlist("p", "Played once")
        for l in [fav, tagged, passing] { store.upsert(l); store.recordPlay(l); store.markStarted(l) }
        store.setGenre(.jazz, for: tagged)
        store.clearPlayHistory()
        XCTAssertEqual(Set(store.listens.map(\.title)), ["Fav", "Tagged"])
        XCTAssertTrue(store.recent.isEmpty)
        XCTAssertTrue(store.listens.allSatisfy { $0.plays.isEmpty && $0.lastStarted == nil })
        XCTAssertEqual(store.listen(tagged.uri)?.genre, .jazz)
    }

    // MARK: Favorites shuffle

    func testShuffleKeepsTheSameChannelsAndIsStableForASeed() {
        let items = (1...12).map { Fixture.station("s\($0)", "Station \($0)") }
        let a = LibraryStore.shuffled(items, seed: 42)
        XCTAssertEqual(Set(a.map(\.id)), Set(items.map(\.id)), "nothing added or lost")
        XCTAssertEqual(a.map(\.id), LibraryStore.shuffled(items, seed: 42).map(\.id), "same seed, same order")
        XCTAssertNotEqual(a.map(\.id), items.map(\.id), "order actually changes")
        XCTAssertNotEqual(a.map(\.id), LibraryStore.shuffled(items, seed: 7).map(\.id), "new seed, new order")
    }

    func testShuffledFavoritesKeepTheirGenreRows() {
        let store = store((1...6).map { Fixture.station("s\($0)", "Station \($0)", favorite: true) })
        let normal = store.favoritesByGenre
        let shuffled = store.favoritesByGenre(shuffledWith: 99)
        XCTAssertEqual(normal.map(\.0), shuffled.map(\.0), "same genre rows in the same order")
        for (n, s) in zip(normal, shuffled) {
            XCTAssertEqual(Set(n.1.map(\.id)), Set(s.1.map(\.id)))
        }
    }
}
