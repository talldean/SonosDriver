#if canImport(UIKit)
import XCTest
@testable import SonosDriver

/// Find a TuneIn Channel shows once a TuneIn Channel is in the library (Dean, 2.87).
final class TuneInPresenceTests: SandboxedTestCase {
    func testWhatCountsAsATuneInLink() {
        XCTAssertTrue(TuneInPresence.isTuneIn("x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"))
        XCTAssertTrue(TuneInPresence.isTuneIn("x-sonosapi-stream:s24861?sid=333&flags=8224&sn=26"))
        XCTAssertTrue(TuneInPresence.isTuneIn("x-sonosapi-hls:station%3as24861?sid=303"), "a TuneIn station the speaker rewrote")
        XCTAssertFalse(TuneInPresence.isTuneIn("x-sonosapi-hls:station%3aSR-ABC?sid=303"), "Sonos Radio alone is not TuneIn")
        XCTAssertFalse(TuneInPresence.isTuneIn("x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32"))
    }

    @MainActor
    func testFindATuneInChannelWaitsForATuneInChannel() {
        let model = AppModel()
        XCTAssertFalse(model.libraryHasTuneIn, "an empty library")
        model.library.upsert(Fixture.playlist("tp1", "Jazz Mix"))
        XCTAssertFalse(model.libraryHasTuneIn, "only YouTube Music")
        model.library.upsert(Fixture.station("s24861", "KEXP"))
        XCTAssertTrue(model.libraryHasTuneIn, "a TuneIn Channel was added")
        model.library.remove(Fixture.station("s24861", "KEXP"))
        XCTAssertFalse(model.libraryHasTuneIn, "and removed again")
    }
}
#endif
