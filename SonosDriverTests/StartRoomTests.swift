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

    func testSeveralPlayingOrNoneKeepsTheRoomUsedLast() {
        XCTAssertNil(AppModel.startRoom(playing: ["Kitchen", "Office"], current: "Bedroom"))
        XCTAssertNil(AppModel.startRoom(playing: [], current: "Bedroom"))
    }
}
