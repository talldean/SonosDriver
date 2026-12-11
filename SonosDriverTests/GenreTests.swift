import XCTest
@testable import SonosDriver

final class GenreTests: XCTestCase {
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

    func testTalkWinsOverMusicWords() {
        XCTAssertEqual(Genre.guess(from: "Jazz Talk Podcast"), .talk)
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
        XCTAssertEqual(order.first, .chill)
        XCTAssertEqual(Array(order.suffix(2)), [.talk, .mixed])
        XCTAssertEqual(Array(order.dropLast(2)), Genre.alphabetical.filter { $0 != .talk && $0 != .mixed })
    }

    func testMostListenedGenresComeFirstButTalkAndMixedStayLast() {
        let order = Genre.ranked(by: [.rock: 5, .jazz: 9, .mixed: 100, .talk: 50, .pop: 5])
        XCTAssertEqual(Array(order.prefix(3)), [.jazz, .pop, .rock], "ties are A–Z")
        XCTAssertEqual(Array(order.suffix(2)), [.talk, .mixed])
        XCTAssertEqual(order.count, Genre.allCases.count)
    }

    func testSourcesRankByListeningThenAlphabetically() {
        XCTAssertEqual(SourceFilter.ranked(by: [:]), [.soundCloud, .tuneIn, .youTubeMusic])
        XCTAssertEqual(SourceFilter.ranked(by: ["YouTube Music": 3, "TuneIn": 1]), [.youTubeMusic, .tuneIn, .soundCloud])
    }
}
