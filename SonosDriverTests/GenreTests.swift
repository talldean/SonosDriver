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
}
