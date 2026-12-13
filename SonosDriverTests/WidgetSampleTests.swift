import XCTest
@testable import SonosDriver

/// The widget gallery's previews (2.45): a full sample, or the last real state when there is one.
final class WidgetSampleTests: XCTestCase {
    private var scratch: UserDefaults!
    private let suite = "WidgetSampleTests"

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

    func testWithNothingSavedTheSampleHasEverythingToDraw() {
        let np = WidgetSample.state(suggestions: [])
        XCTAssertFalse(np.host.isEmpty, "the controls only draw with a speaker")
        XCTAssertEqual(np.title, "Quiet Morning")
        XCTAssertTrue(np.isQueue)
        XCTAssertNotNil(np.artwork)
        XCTAssertNil(np.problem)
        XCTAssertEqual(np.suggestions.count, WidgetSuggestions.wideCount)
        XCTAssertEqual(Set(np.suggestions.map(\.uri)).count, WidgetSuggestions.wideCount)
        XCTAssertTrue(np.suggestions.allSatisfy { $0.image != nil })
    }

    func testTheAppsOwnSuggestionsAreUsedWhenItHasSome() {
        let saved = [WidgetSuggestion(uri: "x-sonosapi-stream:s1?sid=254", title: "KEXP", service: "TuneIn", art: nil)]
        let np = WidgetSample.state(suggestions: saved)
        XCTAssertEqual(np.suggestions.map(\.title), ["KEXP"])
    }

    func testTheLastThingAWidgetShowedIsPreferred() {
        let shown = WidgetNowPlaying(host: "192.168.4.54", room: "Office", title: "KEXP", isPlaying: true, isQueue: false,
                                     playMode: "NORMAL", volume: 12, isMuted: false)
        WidgetCache.save(shown)
        WidgetCache.setHost(shown.host, forRoom: nil)
        let np = WidgetSample.state(suggestions: [])
        XCTAssertEqual(np.title, "KEXP")
        XCTAssertEqual(np.room, "Office")
        XCTAssertEqual(np.volume, 12)
        XCTAssertEqual(np.suggestions.count, WidgetSuggestions.wideCount, "topped up for the big previews")
    }
}
