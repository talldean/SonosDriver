import XCTest
@testable import SonosDriver

/// Starting on the room that's playing (2.49).
final class StartRoomTests: XCTestCase {
    func testTheOnlyRoomPlayingIsChosen() {
        XCTAssertEqual(AppModel.startRoom(playing: ["Kitchen"], current: "Bedroom"), "Kitchen")
    }

    func testNothingChangesWhenTheAppIsAlreadyOnIt() {
        XCTAssertNil(AppModel.startRoom(playing: ["Bedroom"], current: "Bedroom"))
    }

    func testASoundbarOnItsTVInputDoesNotCountAsPlaying() {
        // 2.51: it reports PLAYING whenever the TV input is selected, even with the TV off.
        XCTAssertFalse(AppModel.countsAsPlaying(state: "PLAYING", trackURI: "x-sonos-htastream:RINCON_000000000000001400:spdif"))
        XCTAssertTrue(AppModel.countsAsPlaying(state: "PLAYING", trackURI: "x-sonosapi-stream:s24861?sid=254&flags=8224&sn=0"))
        XCTAssertFalse(AppModel.countsAsPlaying(state: "TRANSITIONING", trackURI: "x-sonosapi-stream:s24861?sid=254"))
        XCTAssertFalse(AppModel.countsAsPlaying(state: "PAUSED_PLAYBACK", trackURI: ""))
    }

    func testSeveralPlayingOrNoneKeepsTheRoomUsedLast() {
        XCTAssertNil(AppModel.startRoom(playing: ["Kitchen", "Office"], current: "Bedroom"))
        XCTAssertNil(AppModel.startRoom(playing: [], current: "Bedroom"))
    }
}
