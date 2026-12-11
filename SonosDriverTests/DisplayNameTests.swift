import XCTest
@testable import SonosDriver

/// Station metadata cleanup: never show file names, promo IDs or URIs as a title.
final class DisplayNameTests: XCTestCase {
    func testRealNamesAreShown() {
        for name in ["KEXP 90.3", "WFMU", "Groove Salad", "The_Beatles Hits", "Artist - Song"] {
            XCTAssertTrue(SonosController.isDisplayName(name), name)
        }
    }

    func testIdentifiersAreHidden() {
        for junk in ["", "   ", "x-sonosapi-stream:s24861?sid=254", "ZPSTR_CONNECTING", "https://example.com/live",
                     "wrct-hi.mp3", "stream.aac?token=1", "playlist.m3u8", "bump_sonic_promo", "LIVE.AACP"] {
            XCTAssertFalse(SonosController.isDisplayName(junk), junk)
        }
    }

    func testStreamFileNames() {
        XCTAssertTrue(SonosController.looksLikeStreamName("wrct-hi.mp3"))
        XCTAssertTrue(SonosController.looksLikeStreamName("radio.pls"))
        XCTAssertTrue(SonosController.looksLikeStreamName("live.mp3?x=1"))
        XCTAssertFalse(SonosController.looksLikeStreamName("Radio.mp3 Live"), "has a space, so it's a sentence")
        XCTAssertFalse(SonosController.looksLikeStreamName("KEXP"))
    }
}

final class SonosModelsTests: XCTestCase {
    private let office = SonosPlayer(id: "RINCON_A", name: "Office", host: "1.1.1.1")
    private let officeSub = SonosPlayer(id: "RINCON_S", name: "Office", host: "1.1.1.2")
    private let kitchen = SonosPlayer(id: "RINCON_K", name: "Kitchen", host: "1.1.1.3")
    private let den = SonosPlayer(id: "RINCON_D", name: "Den", host: "1.1.1.4")

    func testGroupNameCountsOtherRoomsNotSpeakers() {
        XCTAssertEqual(SonosGroup(id: "g", coordinator: office, members: [office, officeSub]).displayName, "Office")
        XCTAssertEqual(SonosGroup(id: "g", coordinator: office, members: [office, officeSub, kitchen, den]).displayName,
                       "Office + 2")
    }

    func testRoomNamesAreDistinct() {
        XCTAssertEqual(SonosGroup(id: "g", coordinator: office, members: [office, officeSub, kitchen]).roomNames,
                       "Office, Kitchen")
    }

    func testNowPlayingFlags() {
        var np = NowPlaying()
        np.sourceURI = "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"
        XCTAssertTrue(np.isStation)
        np.sourceURI = "x-rincon-queue:RINCON_A#0"
        XCTAssertFalse(np.isStation)
        np.state = .transitioning
        XCTAssertTrue(np.isPlaying)
        np.state = .paused
        XCTAssertFalse(np.isPlaying)
    }

    // MARK: Generated artwork

    func testGeneratedArtworkInitials() {
        XCTAssertEqual(GeneratedArtwork.initials(of: "BBC Radio 1"), "BR")
        XCTAssertEqual(GeneratedArtwork.initials(of: "KEXP-FM"), "KF")
        XCTAssertEqual(GeneratedArtwork.initials(of: "dublab"), "DU")
        XCTAssertEqual(GeneratedArtwork.initials(of: "!!!"), "♪")
    }

    func testGeneratedArtworkColorIsStable() {
        XCTAssertEqual(GeneratedArtwork.hue(for: "WBGO"), GeneratedArtwork.hue(for: "wbgo"))
        XCTAssertTrue((0.0..<1.0).contains(GeneratedArtwork.hue(for: "Soul Jazz")))
    }

}
