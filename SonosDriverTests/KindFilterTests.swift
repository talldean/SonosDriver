#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// The Kind chips under Source (TODO 18, build 441): All, Stations, Playlists, Albums.
/// Written from what the chips should do, not from how they were built.
final class KindFilterTests: PretendSonosTestCase {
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

    private let now = Fixture.date(2026, 12, 13, 9)

    // MARK: Channels of each kind

    private func youTube(_ title: String, uri: String, metadata: String = "", genre: Genre? = nil,
                         favorite: Bool = false, plays: [Date] = []) -> Listen {
        var listen = Listen(title: title, uri: uri, metadata: metadata, artURL: nil)
        listen.genre = genre
        listen.isFavorite = favorite
        listen.plays = plays
        listen.lastStarted = plays.last
        return listen
    }

    /// A YouTube Music album: its container ID starts with 1004.
    private func album(_ id: String, _ title: String, genre: Genre? = nil, favorite: Bool = false, plays: [Date] = []) -> Listen {
        youTube(title, uri: "x-rincon-cpcontainer:1004006c\(id)?sid=284&flags=108&sn=32", genre: genre, favorite: favorite, plays: plays)
    }

    /// One song, as a single-track link.
    private func song(_ id: String, _ title: String, genre: Genre? = nil, favorite: Bool = false) -> Listen {
        youTube(title, uri: "x-sonos-http:\(id).mp4?sid=284&flags=8232&sn=32", genre: genre, favorite: favorite)
    }

    /// A favorite artist.
    private func artist(_ id: String, _ title: String, genre: Genre? = nil) -> Listen {
        youTube(title, uri: "x-rincon-cpcontainer:10050044\(id)?sid=284&flags=8300&sn=32",
                metadata: "<upnp:class>object.container.person.musicArtist</upnp:class>", genre: genre, favorite: true)
    }

    private func audibleBook(_ title: String) -> Listen {
        var book = Listen(title: title, uri: "x-rincon-cpcontainer:abc\(title.count)?sid=239&flags=1&sn=2",
                          metadata: "", artURL: nil, serviceHint: "Audible")
        book.isFavorite = true
        return book
    }

    private func station(_ id: String, _ title: String, genre: Genre? = nil, favorite: Bool = false, plays: [Date] = []) -> Listen {
        var listen = Fixture.station(id, title, genre: genre, favorite: favorite)
        listen.plays = plays
        listen.lastStarted = plays.last
        return listen
    }

    private func playlist(_ id: String, _ title: String, genre: Genre? = nil, favorite: Bool = false, plays: [Date] = []) -> Listen {
        Fixture.playlist(id, title, genre: genre, favorite: favorite, plays: plays, lastStarted: plays.last)
    }

    // MARK: Which chip a Channel falls under

    func testTuneInStationsAreStations() {
        XCTAssertEqual(station("s1111", "Jazz Radio").kindFilter, .stations)
    }

    func testPlaylistsAreListsOfTracks() {
        XCTAssertEqual(playlist("pl1", "Road Rock").kindFilter, .playlists)
    }

    func testAlbumsSongsArtistsAndAudibleBooksAreAlbums() {
        XCTAssertEqual(album("al1", "Kind of Blue").kindFilter, .albums, "a 1004… container is an album")
        let saved = youTube("Blue Train", uri: "x-rincon-cpcontainer:0fffffffal2?sid=284&flags=108&sn=32",
                            metadata: "<upnp:class>object.container.album.musicAlbum</upnp:class>")
        XCTAssertEqual(saved.kindFilter, .albums, "Sonos saved it with the album class")
        XCTAssertEqual(song("t1", "So What").kindFilter, .albums, "a single song")
        let savedTrack = youTube("Naima", uri: "x-rincon-cpcontainer:0fffffffnaima?sid=284&flags=108&sn=32",
                                 metadata: "<upnp:class>object.item.audioItem.musicTrack</upnp:class>")
        XCTAssertEqual(savedTrack.kindFilter, .albums, "a favorite saved as a track")
        XCTAssertEqual(artist("ar1", "Miles Davis").kindFilter, .albums, "a favorite artist")
        XCTAssertEqual(audibleBook("The Martian").kindFilter, .albums, "an Audible book")
    }

    func testAPlaylistSavedAsAPlaylistIsntAnAlbum() {
        let listen = youTube("Jazz Essentials", uri: "x-rincon-cpcontainer:1004006cxyz?sid=284&flags=108&sn=32",
                             metadata: "<upnp:class>object.container.playlistContainer</upnp:class>")
        XCTAssertEqual(listen.kindFilter, .playlists)
    }

    func testSearchLabelsSongsAndAlbums() {
        XCTAssertTrue(song("t2", "Freddie Freeloader").isSong)
        XCTAssertFalse(song("t2", "Freddie Freeloader").isAlbum)
        XCTAssertTrue(album("al3", "Giant Steps").isAlbum)
        XCTAssertFalse(album("al3", "Giant Steps").isSong)
        XCTAssertFalse(playlist("pl2", "Jazz Mix").isSong)
        XCTAssertFalse(playlist("pl2", "Jazz Mix").isAlbum)
        XCTAssertFalse(station("s2222", "Jazz Radio").isSong, "radio is an audio item too, but not a song")
        XCTAssertFalse(station("s2222", "Jazz Radio").isAlbum)
    }

    // MARK: The chip row

    private func sections(_ library: LibraryStore, source: SourceFilter = .all, kind: KindFilter = .all,
                          genre: Genre? = nil) -> HomeSections {
        HomeSections.build(library: library, source: source, kind: kind, genre: genre, shuffleSeed: nil, now: now,
                           disabledSources: [], disabledGenres: [])
    }

    /// LibraryStore() reads the saved library and upsert saves it, so the saved file is cleared
    /// first; otherwise each library would pick up the ones built before it. The sandbox puts
    /// the real file back afterwards.
    private func store(_ listens: [Listen]) -> LibraryStore {
        try? FileManager.default.removeItem(at: SandboxedState.libraryURL)
        var store = LibraryStore()
        XCTAssertTrue(store.listens.isEmpty, "starts empty")
        for listen in listens { store.upsert(listen) }
        return store
    }

    /// Mornings at 9, so Suggested has something to offer at 9 AM.
    private let mornings = (1...6).map { Fixture.date(2026, 12, $0, 9) }

    private func everyKind() -> LibraryStore {
        store([
            station("s1001", "Jazz Radio", genre: .jazz, favorite: true, plays: mornings),
            station("s1002", "Rock Radio", genre: .rock, favorite: true),
            playlist("pl10", "Soul Jazz", genre: .jazz, favorite: true, plays: mornings),
            playlist("pl11", "Road Rock", genre: .rock, favorite: true),
            album("al10", "Moonlight Sonatas", genre: .classical, favorite: true, plays: mornings),
            song("t10", "Clair de Lune", genre: .classical, favorite: true),
        ])
    }

    func testOnlyKindsWithChannelsGetAChip() {
        XCTAssertEqual(sections(everyKind()).kinds, [.all, .stations, .playlists, .albums])
        let noAlbums = store([station("s1", "A", favorite: true), playlist("p1", "B", favorite: true)])
        XCTAssertEqual(sections(noAlbums).kinds, [.all, .stations, .playlists])
        let noPlaylists = store([station("s1", "A", favorite: true), album("a1", "C", favorite: true)])
        XCTAssertEqual(sections(noPlaylists).kinds, [.all, .stations, .albums])
    }

    func testTheRowHidesWithOnlyOneKind() {
        // The row shows only with at least two kinds, so All plus one kind means no row.
        let stationsOnly = store([station("s1", "A", favorite: true), station("s2", "B", favorite: true)])
        XCTAssertEqual(sections(stationsOnly).kinds, [.all, .stations])
        XCTAssertLessThanOrEqual(sections(stationsOnly).kinds.count, 2)
        XCTAssertEqual(sections(store([])).kinds, [.all], "an empty library has no kinds")
        XCTAssertGreaterThan(sections(everyKind()).kinds.count, 2)
    }

    func testTheKindChipsFollowThePickedSource() {
        XCTAssertEqual(sections(everyKind(), source: .tuneIn).kinds, [.all, .stations], "TuneIn is all stations")
        XCTAssertEqual(sections(everyKind(), source: .youTubeMusic).kinds, [.all, .playlists, .albums])
    }

    func testPickingAKindFiltersEverySection() {
        let library = everyKind()
        for kind in [KindFilter.stations, .playlists, .albums] {
            let shown = sections(library, kind: kind)
            let everything = shown.suggested + shown.newChannels + shown.recent + shown.favorites.flatMap(\.items)
            XCTAssertFalse(shown.favorites.isEmpty, "\(kind) has favorites")
            for listen in everything {
                XCTAssertEqual(listen.kindFilter, kind, "\(listen.title) shows under \(kind)")
            }
        }
        let playlists = sections(library, kind: .playlists)
        XCTAssertEqual(Set(playlists.favorites.flatMap(\.items).map(\.title)), ["Soul Jazz", "Road Rock"])
        XCTAssertEqual(playlists.recent.map(\.title), ["Soul Jazz"])
        XCTAssertFalse(sections(library).suggested.isEmpty, "the fixture has suggestions")
    }

    func testAllShowsEveryKind() {
        let all = sections(everyKind(), kind: .all)
        XCTAssertEqual(Set(all.favorites.flatMap(\.items).map(\.kindFilter)), [.stations, .playlists, .albums])
    }

    func testPickingAKindLeavesTheGenreChipsAlone() {
        // Build 462: Genre sits above Kind, so picking a kind doesn't change which genres show.
        let library = everyKind()
        let every: Set<Genre> = [.jazz, .rock, .classical]
        XCTAssertEqual(Set(sections(library).genres), every)
        for kind in [KindFilter.stations, .playlists, .albums] {
            XCTAssertEqual(Set(sections(library, kind: kind).genres), every, "\(kind)")
        }
    }

    func testTheKindChipsFollowThePickedGenre() {
        let library = everyKind()
        XCTAssertEqual(sections(library, genre: .classical).kinds, [.all, .albums], "only albums are classical")
        XCTAssertEqual(sections(library, genre: .jazz).kinds, [.all, .stations, .playlists])
    }

    func testKindAndGenreTogether() {
        let shown = sections(everyKind(), kind: .stations, genre: .jazz)
        XCTAssertEqual(shown.favorites.flatMap(\.items).map(\.title), ["Jazz Radio"])
    }

    func testTheChipGoesAwayWithTheLastChannelOfItsKind() {
        // HomeView returns to All when the picked kind leaves the row.
        var library = everyKind()
        for listen in library.listens where listen.kindFilter == .albums { library.remove(listen) }
        XCTAssertFalse(sections(library).kinds.contains(.albums))
        XCTAssertEqual(sections(library).kinds, [.all, .stations, .playlists])
    }

    // MARK: Next and Previous Channel

    private let jazzRadio = Fixture.station("s5001", "Jazz Radio", genre: .jazz, favorite: true)
    private let rockRadio = Fixture.station("s5002", "Rock Radio", genre: .rock, favorite: true)
    private let jazzMix = Fixture.playlist("pl50", "Jazz Mix", genre: .jazz, favorite: true)
    private let rockMix = Fixture.playlist("pl51", "Rock Mix", genre: .rock, favorite: true)

    @MainActor
    private func withModel(_ listens: [Listen], _ body: (AppModel) -> Void) {
        let model = AppModel()
        XCTAssertTrue(model.library.listens.isEmpty, "sandbox should start with an empty library")
        for listen in listens { model.library.upsert(listen) }
        model.groups = [officeAlone]
        body(model)
        model.nowPlaying = NowPlaying()   // keep the play-history timer from saving after the test
    }

    private func pick(_ kind: KindFilter) {
        UserDefaults.standard.set(kind.rawValue, forKey: "kindFilter")
    }

    @MainActor
    func testFavoritesInViewFollowTheKindChip() {
        withModel([jazzRadio, rockRadio, jazzMix, rockMix]) { model in
            pick(.stations)
            XCTAssertEqual(Set(model.favoritesInView.map(\.title)), ["Jazz Radio", "Rock Radio"])
            pick(.playlists)
            XCTAssertEqual(Set(model.favoritesInView.map(\.title)), ["Jazz Mix", "Rock Mix"])
            pick(.all)
            XCTAssertEqual(model.favoritesInView.count, 4)
        }
    }

    @MainActor
    func testNextChannelStaysInTheKindPickedWhenItStarted() {
        withModel([jazzRadio, rockRadio, jazzMix, rockMix]) { model in
            pick(.stations)
            model.play(jazzRadio)
            pick(.playlists)   // the chip changes after the Channel started
            for _ in 0..<4 {
                model.nextFavorite()
                let playing = model.library.listen(model.nowPlaying.sourceURI)
                XCTAssertEqual(playing?.kindFilter, .stations, "Next stayed with stations")
            }
        }
    }

    @MainActor
    func testPreviousChannelStaysInTheKindPickedWhenItStarted() {
        withModel([jazzRadio, rockRadio, jazzMix, rockMix]) { model in
            pick(.playlists)
            model.play(rockMix)
            pick(.stations)
            for _ in 0..<4 {
                model.previousFavorite()
                let playing = model.library.listen(model.nowPlaying.sourceURI)
                XCTAssertEqual(playing?.kindFilter, .playlists, "Previous stayed with playlists")
            }
        }
    }

    @MainActor
    func testStartingAChannelAgainPicksUpTheNewKind() {
        withModel([jazzRadio, rockRadio, jazzMix, rockMix]) { model in
            pick(.stations)
            model.play(jazzRadio)
            pick(.playlists)
            model.play(jazzMix)   // a fresh start from the app takes the chip as it is now
            model.nextFavorite()
            let playing = model.library.listen(model.nowPlaying.sourceURI)
            XCTAssertEqual(playing?.kindFilter, .playlists)
        }
    }

    // MARK: Siri "play jazz"

    @MainActor
    private func everyPick(_ model: AppModel, _ music: String) -> Set<String> {
        var titles: Set<String> = []
        for i in 0..<8 {
            if let listen = model.siriListen(for: music, random: { n in i % n }) { titles.insert(listen.title) }
        }
        return titles
    }

    @MainActor
    func testSiriPicksAStationOrPlaylistOverAnAlbum() {
        let jazzAlbum = album("al60", "Kind of Blue", genre: .jazz, favorite: true)
        let jazzSong = song("t60", "So What", genre: .jazz, favorite: true)
        let plainStation = Fixture.station("s6001", "Jazz FM", genre: .jazz)   // not a favorite
        withModel([jazzAlbum, jazzSong, plainStation]) { model in
            XCTAssertEqual(everyPick(model, "genre:Jazz"), ["Jazz FM"],
                           "a station beats a favorite album or song")
        }
    }

    @MainActor
    func testSiriPicksFavoriteStationsAndPlaylistsFirst() {
        let favoriteMix = Fixture.playlist("pl61", "Late Jazz", genre: .jazz, favorite: true)
        let favoriteStation = Fixture.station("s6101", "Jazz Radio", genre: .jazz, favorite: true)
        let plainStation = Fixture.station("s6102", "Jazz FM", genre: .jazz)
        let jazzAlbum = album("al61", "Kind of Blue", genre: .jazz, favorite: true)
        withModel([favoriteMix, favoriteStation, plainStation, jazzAlbum]) { model in
            XCTAssertEqual(everyPick(model, "genre:Jazz"), ["Late Jazz", "Jazz Radio"])
        }
    }

    @MainActor
    func testSiriPlaysAnAlbumOrSongOnlyWhenTheGenreHasNothingElse() {
        let jazzAlbum = album("al62", "Kind of Blue", genre: .jazz, favorite: true)
        let jazzSong = song("t62", "So What", genre: .jazz, favorite: true)
        let rockRadio = Fixture.station("s6201", "Rock Radio", genre: .rock, favorite: true)
        withModel([jazzAlbum, jazzSong, rockRadio]) { model in
            let picks = everyPick(model, "genre:Jazz")
            XCTAssertFalse(picks.isEmpty, "Siri still plays something")
            XCTAssertTrue(picks.isSubset(of: ["Kind of Blue", "So What"]), "\(picks)")
            XCTAssertEqual(everyPick(model, "genre:Rock"), ["Rock Radio"])
        }
    }
}
#endif
