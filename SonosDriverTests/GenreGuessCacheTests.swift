import XCTest
@testable import SonosDriver

/// Genre guesses are remembered by their text (2.71), so the screens don't work them out again
/// on every redraw. Remembering must never change an answer.
final class GenreGuessCacheTests: XCTestCase {
    override func setUp() {
        super.setUp()
        GenreGuessCache.clear()
    }

    func testARememberedGuessIsTheSameAsAFreshOne() {
        let texts = ["Smooth Jazz Evenings", "Christmas Jazz", "Classic Rock Hits", "Warehouse Memories",
                     "Morning News and Jazz", "Nothing To Go On", ""]
        let fresh = texts.map { Genre.guess(from: $0) }
        XCTAssertEqual(fresh, [.jazz, .other, .rock, .mixed, .mixed, .mixed, .mixed])
        XCTAssertEqual(texts.map { Genre.guess(from: $0) }, fresh)     // now from memory
        GenreGuessCache.clear()
        XCTAssertEqual(texts.map { Genre.guess(from: $0) }, fresh)     // and worked out again
    }

    func testTheSeasonalWordIsRememberedIncludingNone() {
        XCTAssertEqual(Genre.otherWord(in: "Christmas Classics"), "christmas")
        XCTAssertEqual(Genre.otherWord(in: "Christmas Classics"), "christmas")
        XCTAssertNil(Genre.otherWord(in: "Billie Holiday"))
        XCTAssertNil(Genre.otherWord(in: "Billie Holiday"))
    }

    func testWholeWordsStillOnly() {
        XCTAssertTrue(Genre.containsWord("pop", in: "pop hits"))
        XCTAssertFalse(Genre.containsWord("pop", in: "popular songs"))
        XCTAssertFalse(Genre.containsWord("house", in: "warehouse"))
        XCTAssertTrue(Genre.containsWord(" rap ", in: "old school rap"))
        XCTAssertFalse(Genre.containsWord("rap", in: "trap"))
    }
}
