import XCTest
@testable import SonosDriver

/// Large and Extra Large widgets (build 480): no Other Rooms list. With no suggestions they
/// say so, and Edit Widget's room choice still picks which room a widget shows.
/// The empty-state text lives in the widget's own view, which these tests can't draw.
final class WidgetNoOtherRoomsTests: XCTestCase {
    private var scratch: UserDefaults!
    private let suite = "WidgetNoOtherRoomsTests"

    override func setUp() {
        super.setUp()
        scratch = UserDefaults(suiteName: suite)
        scratch.removePersistentDomain(forName: suite)
        WidgetCache.defaults = scratch
    }

    override func tearDown() {
        scratch.removePersistentDomain(forName: suite)
        WidgetCache.defaults = .standard
        super.tearDown()
    }

    func testTheWidgetStateHasNoOtherRooms() {
        let np = WidgetNowPlaying(host: "10.0.0.11", room: "Kitchen", title: "Jazz Radio", isPlaying: true, isQueue: false,
                                  playMode: "NORMAL", volume: 20, isMuted: false)
        let labels = Mirror(reflecting: np).children.compactMap(\.label).map { $0.lowercased() }
        XCTAssertFalse(labels.contains { $0.contains("other") }, "nothing for an Other Rooms list: \(labels)")
    }

    func testAnOlderCacheWithOtherRoomsStillLoads() throws {
        // What 2.27–479 saved: the same fields plus "others", a list of other rooms.
        let old: [String: Any] = [
            "host": "10.0.0.11", "room": "Kitchen", "title": "Jazz Radio", "subtitle": "TuneIn Radio", "playMode": "NORMAL",
            "isPlaying": true, "isQueue": false, "isMuted": false, "volume": 20, "canSkipForward": false,
            "others": [["room": "Den", "title": "Rock Radio", "host": "10.0.0.12", "isPlaying": true]],
            "suggestions": [["uri": "x-sonosapi-stream:s1?sid=254", "title": "Jazz Radio"]],
        ]
        scratch.set(try JSONSerialization.data(withJSONObject: old), forKey: "widgetCache.10.0.0.11")
        let loaded = try XCTUnwrap(WidgetCache.load(host: "10.0.0.11"), "an old cache still loads")
        XCTAssertEqual(loaded.0.room, "Kitchen")
        XCTAssertEqual(loaded.0.title, "Jazz Radio")
        XCTAssertEqual(loaded.0.suggestions.map(\.title), ["Jazz Radio"], "suggestions survive")
    }

    func testWithNoSuggestionsNothingElseFillsTheSpace() {
        var np = WidgetNowPlaying(host: "10.0.0.11", room: "Kitchen", title: "Jazz Radio", isPlaying: true, isQueue: false,
                                  playMode: "NORMAL", volume: 20, isMuted: false)
        np.suggestions = []
        WidgetCache.save(np)
        let loaded = WidgetCache.load(host: "10.0.0.11")?.0
        XCTAssertEqual(loaded?.suggestions.count, 0, "an empty list stays empty; the widget shows its Add Channels line")
    }

    func testEachWidgetKeepsItsOwnRoom() {
        // Edit Widget's room choice: a widget pinned to a room shows that room's speaker.
        WidgetCache.setHost("10.0.0.11", forRoom: "Kitchen")
        WidgetCache.setHost("10.0.0.12", forRoom: "Den")
        WidgetCache.setHost("10.0.0.13", forRoom: nil)
        XCTAssertEqual(WidgetCache.host(forRoom: "Kitchen"), "10.0.0.11")
        XCTAssertEqual(WidgetCache.host(forRoom: "Den"), "10.0.0.12")
        XCTAssertEqual(WidgetCache.host(forRoom: nil), "10.0.0.13", "a widget with no room picked")
        XCTAssertNil(WidgetCache.host(forRoom: "Office"))
    }

    func testAHeldPressBelongsToItsOwnRoom() {
        let kitchen = WidgetNowPlaying(host: "10.0.0.11", room: "Kitchen", title: "Jazz Radio", isPlaying: true, isQueue: false,
                                       playMode: "NORMAL", volume: 20, isMuted: false)
        WidgetCache.save(kitchen)
        WidgetCache.setHost(kitchen.host, forRoom: "Kitchen")
        let now = Date()
        WidgetCache.recordPress(.playPause, host: kitchen.host, now: now)
        XCTAssertEqual(WidgetCache.held(forRoom: "Kitchen", now: now)?.state.room, "Kitchen")
        XCTAssertNil(WidgetCache.held(forRoom: "Den", now: now), "the Den widget isn't held by a Kitchen press")
    }
}
