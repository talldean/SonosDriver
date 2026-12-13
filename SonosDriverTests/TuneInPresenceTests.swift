import XCTest
@testable import SonosDriver

/// TuneIn shows only on a system where the app has seen it (Dean, 2.86).
final class TuneInPresenceTests: SandboxedTestCase {
    func testEachSignOnItsOwnSaysYesWithItsReason() {
        XCTAssertEqual(TuneInPresence.decide(serial: true, favorites: false, heard: false, library: false).reason,
                       "yes (TuneIn account seen in Sonos Favorites)")
        XCTAssertEqual(TuneInPresence.decide(serial: false, favorites: true, heard: false, library: false).reason,
                       "yes (seen in Sonos Favorites)")
        XCTAssertEqual(TuneInPresence.decide(serial: false, favorites: false, heard: true, library: false).reason,
                       "yes (heard playing)")
        XCTAssertEqual(TuneInPresence.decide(serial: false, favorites: false, heard: false, library: true).reason,
                       "yes (TuneIn Channel in the library)")
        let none = TuneInPresence.decide(serial: false, favorites: false, heard: false, library: false)
        XCTAssertFalse(none.hasTuneIn)
        XCTAssertEqual(none.reason, "no (not seen on this system yet)")
    }

    func testWhatCountsAsATuneInLink() {
        XCTAssertTrue(TuneInPresence.isTuneIn("x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"))
        XCTAssertTrue(TuneInPresence.isTuneIn("x-sonosapi-stream:s24861?sid=333&flags=8224&sn=26"))
        XCTAssertTrue(TuneInPresence.isTuneIn("x-sonosapi-hls:station%3as24861?sid=303"), "a TuneIn station the speaker rewrote")
        XCTAssertFalse(TuneInPresence.isTuneIn("x-sonosapi-hls:station%3aSR-ABC?sid=303"), "Sonos Radio alone is not TuneIn")
        XCTAssertFalse(TuneInPresence.isTuneIn("x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32"))
    }

    func testFavoritesAreRememberedAndStayRemembered() {
        let library = { false }
        XCTAssertFalse(TuneInPresence.current(library: library).hasTuneIn, "a new system starts with no TuneIn")
        TuneInPresence.noteFavorites(["x-rincon-cpcontainer:1006004cabc?sid=284"])
        XCTAssertFalse(TuneInPresence.current(library: library).hasTuneIn)
        TuneInPresence.noteFavorites(["x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"])
        XCTAssertTrue(TuneInPresence.current(library: library).hasTuneIn)
        TuneInPresence.noteFavorites([])
        XCTAssertTrue(TuneInPresence.current(library: library).hasTuneIn, "stays yes when the favorite is gone")
    }

    func testHearingTuneInPlayingCounts() {
        TuneInPresence.noteHeard("x-sonosapi-hls:station%3aSR-ABC?sid=303")
        XCTAssertFalse(TuneInPresence.current(library: { false }).hasTuneIn, "Sonos Radio doesn't count")
        TuneInPresence.noteHeard("x-sonosapi-hls:station%3as24861?sid=303")
        XCTAssertEqual(TuneInPresence.current(library: { false }).reason, "yes (heard playing)")
    }

    func testALibraryWithATuneInChannelSaysYes() {
        XCTAssertTrue(TuneInPresence.current(library: { true }).hasTuneIn)
    }
}
