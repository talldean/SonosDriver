#if canImport(UIKit)
import SwiftUI
import WidgetKit
import XCTest
@testable import SonosDriver

/// Build 488: when the widget can't reach any speakers but showed something for that room
/// before, it shows that last look grayed out and dimmed, buttons off, with a short line on
/// top saying why. A room it never showed gets the old problem view.
final class WidgetOfflineTests: XCTestCase {
    private var scratch: UserDefaults!
    private let suite = "WidgetOfflineTests"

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

    private func kitchen() -> WidgetNowPlaying {
        var np = WidgetNowPlaying(host: "10.0.0.11", room: "Kitchen", title: "Jazz Radio", subtitle: "TuneIn Radio", isPlaying: true,
                                  isQueue: false, playMode: "NORMAL", volume: 20, isMuted: false)
        np.suggestions = [WidgetSuggestionTile(uri: "x-sonosapi-stream:s1?sid=254", title: "Rock Radio", image: nil)]
        return np
    }

    private func shown(_ np: WidgetNowPlaying, room: String?) {
        WidgetCache.save(np)
        WidgetCache.setHost(np.host, forRoom: room)
    }

    // MARK: What the widget remembers

    func testTheLastLookForARoomIsRemembered() throws {
        shown(kitchen(), room: "Kitchen")
        let last = try XCTUnwrap(WidgetCache.lastSeen(forRoom: "Kitchen"))
        XCTAssertEqual(last.title, "Jazz Radio")
        XCTAssertEqual(last.room, "Kitchen")
        XCTAssertEqual(last.suggestions.map(\.title), ["Rock Radio"], "the big widgets keep their suggestions too")
        XCTAssertNil(last.problem)
        XCTAssertNil(last.offline, "the remembered look isn't marked offline until the widget can't reach the speakers")
    }

    func testARoomNeverShownHasNoLastLook() {
        shown(kitchen(), room: "Kitchen")
        XCTAssertNil(WidgetCache.lastSeen(forRoom: "Den"), "so the Den widget shows the old problem view")
        XCTAssertNil(WidgetCache.lastSeen(forRoom: nil), "nor does a widget with no room picked that never showed anything")
    }

    func testEachRoomRemembersItsOwnLook() {
        shown(kitchen(), room: "Kitchen")
        var den = kitchen()
        den.host = "10.0.0.12"
        den.room = "Den"
        den.title = "Rock Radio"
        shown(den, room: "Den")
        XCTAssertEqual(WidgetCache.lastSeen(forRoom: "Kitchen")?.title, "Jazz Radio")
        XCTAssertEqual(WidgetCache.lastSeen(forRoom: "Den")?.title, "Rock Radio")
    }

    func testAProblemIsNeverSavedAsTheLastLook() {
        shown(kitchen(), room: "Kitchen")
        var problem = WidgetNowPlaying()
        problem.problem = "No Sonos speakers found"
        WidgetCache.save(problem)   // what a failed read hands back: no host, a problem
        XCTAssertEqual(WidgetCache.lastSeen(forRoom: "Kitchen")?.title, "Jazz Radio")
    }

    func testTheOfflineMarkIsNeverSaved() {
        // The dimmed look must not stick once the speakers are back.
        var dimmed = kitchen()
        dimmed.offline = "No Sonos speakers found"
        shown(dimmed, room: "Kitchen")
        XCTAssertNil(WidgetCache.lastSeen(forRoom: "Kitchen")?.offline)
        XCTAssertNil(WidgetCache.load(host: "10.0.0.11")?.0.offline)
    }

    func testAFreshReadReplacesTheLastLook() {
        shown(kitchen(), room: "Kitchen")
        var back = kitchen()
        back.title = "Late Night Jazz"
        shown(back, room: "Kitchen")
        XCTAssertEqual(WidgetCache.lastSeen(forRoom: "Kitchen")?.title, "Late Night Jazz")
    }

    // MARK: Drawing the dimmed look

    @MainActor
    private func draws<V: View>(_ view: V, width: CGFloat, height: CGFloat) -> Bool {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        renderer.scale = 1
        return renderer.uiImage != nil
    }

    @MainActor
    func testTheDimmedLookDrawsAtEverySize() {
        var dimmed = WidgetSample.made()
        dimmed.offline = "No Sonos speakers found"
        let sizes: [(WidgetFamily, CGFloat, CGFloat)] = [
            (.systemSmall, 170, 170), (.systemMedium, 364, 170), (.systemLarge, 364, 382), (.systemExtraLarge, 715, 382),
        ]
        for (family, width, height) in sizes {
            XCTAssertTrue(draws(NowPlayingWidgetView(family: family, state: dimmed), width: width, height: height), "\(family)")
        }
        XCTAssertTrue(draws(NowPlayingWidgetView(family: .systemExtraLarge, state: dimmed, wide: true), width: 715, height: 382), "wide")
    }

    @MainActor
    func testTheOldProblemViewStillDraws() {
        var problem = WidgetNowPlaying()
        problem.problem = "No Sonos speakers found"
        XCTAssertTrue(draws(NowPlayingWidgetView(family: .systemMedium, state: problem), width: 364, height: 170))
    }
}
#endif
