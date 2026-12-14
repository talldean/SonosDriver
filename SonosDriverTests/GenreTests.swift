import XCTest
@testable import SonosDriver

final class GenreTests: XCTestCase {
    // Other (1.82): one genre, but only wanted when picked, such as Christmas music.

    func testSeasonalNamesAreOther() {
        XCTAssertEqual(Genre.guess(from: "Christmas Classics"), .other)
        XCTAssertEqual(Genre.guess(from: "Christmas Jazz"), .other, "the seasonal word wins: not Jazz, not Mixed")
        XCTAssertEqual(Genre.guess(from: "Halloween Party Hits"), .other)
        XCTAssertEqual(Genre.guess(from: "Billie Holiday Radio"), .mixed, "a singer's name, not the season")
        XCTAssertEqual(Genre.fromCategory("Holiday"), .other, "TuneIn's and Apple's name for it")
    }

    func testASeasonalPlaylistStaysOtherWhateverItsArtistsAre() {
        var carols = Fixture.playlist("xmas", "Christmas Classics")
        carols.artistGenre = .pop
        XCTAssertEqual(carols.effectiveGenre, .other)
        XCTAssertEqual(carols.genreReason, "Guessed from the word “christmas” in its name or description")
        carols.genre = .pop
        XCTAssertEqual(carols.effectiveGenre, .pop, "the genre you pick still wins")
    }

    func testTheHomeScreenSaysWhatIsHidden() {
        XCTAssertNil(LibraryStore.hiddenNote(sources: 0, genres: 0))
        XCTAssertEqual(LibraryStore.hiddenNote(sources: 1, genres: 0), "1 source hidden")
        XCTAssertEqual(LibraryStore.hiddenNote(sources: 2, genres: 0), "2 sources hidden")
        XCTAssertEqual(LibraryStore.hiddenNote(sources: 0, genres: 1), "1 genre hidden")
        XCTAssertEqual(LibraryStore.hiddenNote(sources: 2, genres: 3), "2 sources and 3 genres hidden")
    }

    func testGuesses() {
        let cases: [(String, Genre)] = [
            ("KEXP 90.3 Seattle", .rock),
            ("Classic Rock Hits", .rock),
            ("WBGO Jazz 88.3", .jazz),
            ("NPR News", .talk),
            ("WQXR", .classical),
            ("Lofi Beats to Study To", .chill),
            ("Deep House Mix", .electronic),
            ("Top 40 Hits", .pop),
            ("Classic Soul", .rnb),
            ("Bluegrass Breakdown", .country),
            ("Rap Caviar", .hipHop),
            ("Reggaeton Hits", .latin),
            ("Something Random", .mixed),
        ]
        for (text, genre) in cases {
            XCTAssertEqual(Genre.guess(from: text), genre, text)
        }
    }

    func testCaseDoesNotMatter() {
        XCTAssertEqual(Genre.guess(from: "JAZZ CAFE"), .jazz)
    }

    func testSeveralGenresMeanMixed() {
        XCTAssertEqual(Genre.guess(from: "Jazz Talk Podcast"), .mixed, "jazz and talk")
        XCTAssertEqual(Genre.guess(from: "BBC Radio 1: the best new pop, dance and folk"), .mixed)
        XCTAssertEqual(Genre.guess(from: "Classic Rock Hits"), .rock, "chart words don't count against another genre")
        XCTAssertEqual(Genre.guess(from: "Reggaeton Hits"), .latin)
        var radio1 = Fixture.station("s24939", "BBC Radio 1")
        radio1.subtitle = "New pop, dance and folk"
        XCTAssertEqual(radio1.effectiveGenre, .mixed)
        XCTAssertEqual(radio1.genreReason, "Matched several genres: Electronic (“dance”), Country (“folk”), Pop (“pop”), so Mixed")
        radio1.genre = .pop
        XCTAssertEqual(radio1.effectiveGenre, .pop, "your pick still wins")
    }

    func testPodcastAloneIsNotTalk() {
        XCTAssertNotEqual(Genre.guess(from: "Rinse FM Podcast"), .talk)
        XCTAssertEqual(Genre.guess(from: "Deep House Podcast"), .electronic)
    }

    func testKeywordsMatchWholeWordsOnly() {
        XCTAssertEqual(Genre.guess(from: "Memories of Paris"), .mixed, "emo isn't in memories")
        XCTAssertEqual(Genre.guess(from: "Popular Science"), .mixed, "pop isn't in popular")
        XCTAssertEqual(Genre.guess(from: "Warehouse Sessions"), .mixed, "house isn't in warehouse")
        XCTAssertEqual(Genre.guess(from: "Travel Talk"), .talk)
        XCTAssertEqual(Genre.guess(from: "Electronica Mix"), .electronic)
        let (genre, word) = Genre.matchedKeyword(in: "WBGO Jazz 88.3")!
        XCTAssertEqual(genre, .jazz)
        XCTAssertEqual(word, "jazz")
    }

    func testGenreReasonSaysWhereItCameFrom() {
        var station = Fixture.station("s24939", "BBC Radio 1")
        station.tuneInGenre = .pop
        station.tuneInGenreName = "Top 40 & Pop"
        XCTAssertEqual(station.genreReason, "TuneIn lists it as “Top 40 & Pop”")
        station.genre = .rock
        XCTAssertEqual(station.genreReason, "You picked this genre")
        XCTAssertEqual(Fixture.station("s1", "WBGO Jazz").genreReason, "Guessed from the word “jazz” in its name or description")
    }

    func testRapNeedsToBeAWord() {
        XCTAssertNotEqual(Genre.guess(from: "Rapture Radio"), .hipHop)
    }

    func testYourGenreBeatsTheGuess() {
        var listen = Fixture.station("s1234", "NPR News")
        XCTAssertEqual(listen.effectiveGenre, .talk)
        listen.genre = .jazz
        XCTAssertEqual(listen.effectiveGenre, .jazz)
    }

    func testSubtitleCountsToo() {
        var listen = Fixture.playlist("abc", "Morning")
        listen.subtitle = "PLAYLISTS:jazz"
        XCTAssertEqual(listen.effectiveGenre, .jazz)
    }

    // MARK: Order

    func testDefaultOrderIsAlphabeticalWithTalkAndMixedLast() {
        let order = Genre.defaultOrder
        XCTAssertEqual(order.first, .audiobooks, "A–Z: Audiobooks comes before Chill")
        XCTAssertEqual(Array(order.suffix(3)), [.talk, .mixed, .other])
        XCTAssertEqual(Array(order.dropLast(3)), Genre.alphabetical.filter { $0 != .talk && $0 != .mixed && $0 != .other })
    }

    func testMostListenedGenresComeFirstButTalkAndMixedStayLast() {
        let order = Genre.ranked(by: [.rock: 5, .jazz: 9, .mixed: 100, .talk: 50, .pop: 5, .other: 200])
        XCTAssertEqual(Array(order.prefix(3)), [.jazz, .pop, .rock], "ties are A–Z")
        XCTAssertEqual(Array(order.suffix(3)), [.talk, .mixed, .other])
        XCTAssertEqual(order.count, Genre.allCases.count)
    }

    func testSourcesRankByListeningThenAlphabetically() {
        XCTAssertEqual(SourceFilter.ranked(by: [:]), [.amazonMusic, .audible, .mixcloud, .pandora, .sonosRadio, .soundCloud, .spotify, .tuneIn, .youTubeMusic])
        XCTAssertEqual(SourceFilter.ranked(by: ["YouTube Music": 3, "TuneIn": 1]), [.youTubeMusic, .tuneIn, .amazonMusic, .audible, .mixcloud, .pandora, .sonosRadio, .soundCloud, .spotify])
    }

    // MARK: Renames and TuneIn genres

    func testOldLongGenreNamesStillLoad() throws {
        let decoded = try JSONDecoder().decode([Genre].self, from: Data(#"["Electronic","Jazz","Electronic & Dance","Country & Folk","Country"]"#.utf8))
        XCTAssertEqual(decoded, [.electronic, .jazz, .electronic, .country, .country])
        XCTAssertEqual(Genre.electronic.rawValue, "Electronic")
        XCTAssertEqual(Genre.country.rawValue, "Country")
    }

    func testTuneInGenreNames() {
        XCTAssertEqual(Genre.fromTuneIn("Public Radio"), .talk)
        XCTAssertEqual(Genre.fromTuneIn("Adult Alternative"), .rock)
        XCTAssertEqual(Genre.fromTuneIn("Smooth Jazz"), .jazz)
        XCTAssertEqual(Genre.fromTuneIn("Dance"), .electronic)
        XCTAssertNil(Genre.fromTuneIn("Variety"))
    }

    func testYourGenreBeatsTuneInWhichBeatsTheGuess() {
        var station = Fixture.station("s1", "Jazz FM")
        XCTAssertEqual(station.effectiveGenre, .jazz)
        station.tuneInGenre = .talk
        XCTAssertEqual(station.effectiveGenre, .talk)
        station.genre = .rock
        XCTAssertEqual(station.effectiveGenre, .rock)
    }

    func testAppleArtistGenreNames() {
        XCTAssertEqual(Genre.fromCategory("Hip-Hop/Rap"), .hipHop)
        XCTAssertEqual(Genre.fromCategory("R&B/Soul"), .rnb)
        XCTAssertEqual(Genre.fromCategory("Alternative"), .rock)
        XCTAssertEqual(Genre.fromCategory("Electronic"), .electronic)
        XCTAssertEqual(Genre.fromCategory("Singer/Songwriter"), .country)
        XCTAssertEqual(Genre.fromCategory("Holiday"), .other, "seasonal music is Other (1.82)")
        XCTAssertNil(Genre.fromCategory("Soundtrack"), "says too little to pick a genre")
    }

    func testArtistVoteNeedsAClearWinner() {
        XCTAssertEqual(ArtistGenres.winner(of: [.jazz: 4, .rock: 1]), .jazz)
        XCTAssertNil(ArtistGenres.winner(of: [.jazz: 2, .rock: 2]), "tie")
        XCTAssertNil(ArtistGenres.winner(of: [.jazz: 1]), "one artist isn't enough")
    }

    func testArtistGenreSitsBetweenTuneInAndTheGuess() {
        var mix = Fixture.playlist("m", "Jazz Mix")
        mix.artistGenre = .electronic
        XCTAssertEqual(mix.effectiveGenre, .electronic)
        mix.genre = .chill
        XCTAssertEqual(mix.effectiveGenre, .chill)
    }

    // MARK: Artist genre fallbacks (Apple, MusicBrainz, Wikidata). Parsing only; no network.

    func testArtistsInDeansSoundCloudTitles() {
        XCTAssertEqual(Listen.artists(inTitle: "Alex Cruz - Deep & Sexy Podcast #21 (Playa Special)"), ["Alex Cruz"])
        XCTAssertEqual(Listen.artists(inTitle: "Sam Feldt - Winterdromen (Mixtape)"), ["Sam Feldt"])
    }

    func testAppleIgnoresOtherArtists() {
        let json = #"{"results":[{"artistName":"Alex Cruz Band","primaryGenreName":"Latin"}]}"#
        XCTAssertEqual(ArtistGenres.appleGenres(from: Data(json.utf8), artist: "Alex Cruz"), [])
    }

    func testMusicBrainzTagsMostVotedFirst() {
        let json = #"{"artists":[{"name":"Sam Feldt","score":100,"tags":[{"count":1,"name":"dutch"},{"count":3,"name":"tropical house"}]},{"name":"Sam Feldtman","score":80,"tags":[{"count":5,"name":"metal"}]}]}"#
        let tags = ArtistGenres.musicBrainzGenres(from: Data(json.utf8), artist: "sam feldt")
        XCTAssertEqual(tags, ["tropical house", "dutch"])
        XCTAssertEqual(ArtistGenres.firstUsable(tags ?? []), "tropical house")
        XCTAssertEqual(Genre.fromCategory("tropical house"), .electronic)
    }

    func testWikidataFindsTheMusicianAndGenres() {
        let search = #"{"search":[{"id":"Q1","label":"Alex Cruz","description":"American politician"},{"id":"Q2","label":"Alex Cruz","description":"Spanish DJ and record producer"}]}"#
        XCTAssertEqual(ArtistGenres.wikidataMusicianID(from: Data(search.utf8), artist: "Alex Cruz"), "Q2")
        let claims = #"{"entities":{"Q2":{"claims":{"P136":[{"mainsnak":{"datavalue":{"value":{"id":"Q11"}}}},{"mainsnak":{"datavalue":{"value":{"id":"Q12"}}}}]}}}}"#
        XCTAssertEqual(ArtistGenres.wikidataGenreIDs(from: Data(claims.utf8), id: "Q2"), ["Q11", "Q12"])
        let labels = #"{"entities":{"Q11":{"labels":{"en":{"value":"deep house"}}},"Q12":{"labels":{"en":{"value":"chillout"}}}}}"#
        let names = ArtistGenres.wikidataLabels(from: Data(labels.utf8), ids: ["Q11", "Q12"])
        XCTAssertEqual(names, ["deep house", "chillout"])
        XCTAssertEqual(ArtistGenres.firstUsable(names).flatMap(Genre.fromCategory), .electronic)
    }

    // MARK: Long-press Genre menu

    func testGenrePickerIsAlphabeticalWithTalkAndMixedLast() {
        let order = Genre.pickerOrder
        XCTAssertEqual(Set(order), Set(Genre.allCases), "every genre once")
        XCTAssertEqual(order.count, Genre.allCases.count)
        XCTAssertEqual(order.suffix(3), [.talk, .mixed, .other])
        let names = order.dropLast(3).map(\.rawValue)   // all but the three pinned last
        XCTAssertEqual(names, names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }

    func testGenrePickerIgnoresListeningOrder() {
        let saved = LibraryStore.genreOrder
        defer { LibraryStore.genreOrder = saved }
        LibraryStore.genreOrder = Genre.ranked(by: [.rock: 50, .electronic: 20, .country: 5])
        XCTAssertEqual(LibraryStore.genreOrder.first, .rock, "home screen follows listening")
        XCTAssertEqual(Genre.pickerOrder.first, Genre.alphabetical.first, "the menu doesn't")
        XCTAssertEqual(Genre.pickerOrder, Genre.defaultOrder)
    }

    // MARK: Audiobooks

    func testAudiobooks() {
        XCTAssertEqual(Genre.guess(from: "Project Hail Mary (Unabridged)"), .audiobooks)
        XCTAssertEqual(Genre.guess(from: "Chapter 3"), .audiobooks)
        XCTAssertEqual(Genre.fromCategory("Audiobooks"), .audiobooks)
        XCTAssertEqual(Genre.guess(from: "Best Audiobooks of 2026"), .audiobooks, "plural is a whole word too")
        XCTAssertEqual(Genre.fromCategory("Spoken Word"), .audiobooks)
        XCTAssertEqual(Genre.pickerOrder.first, .audiobooks, "A–Z, not pinned")
        let book = Listen(title: "The Martian", uri: "x-rincon-cpcontainer:abc?sid=239&flags=1&sn=2", metadata: "", artURL: nil, serviceHint: "Audible")
        XCTAssertEqual(book.service, "Audible")
        XCTAssertEqual(book.effectiveGenre, .audiobooks)
        let fromSid = Listen(title: "The Martian", uri: "x-rincon-cpcontainer:0004206cabc?sid=239&flags=8300&sn=3", metadata: "", artURL: nil)
        XCTAssertEqual(fromSid.service, SourceFilter.audible.rawValue, "Audible is service 239")
        XCTAssertEqual(fromSid.kind, .playlist, "books play through the queue, chapter by chapter")
        XCTAssertFalse(fromSid.learnsGenreFromArtists, "always Audiobooks, no lookup")
    }
}
