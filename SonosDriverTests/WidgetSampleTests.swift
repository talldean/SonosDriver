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

    private func saved(_ count: Int) -> [WidgetSuggestion] {
        (0..<count).map { WidgetSuggestion(uri: "x-sonosapi-stream:s\($0)?sid=254", title: "Station \($0)", service: "TuneIn", art: nil) }
    }

    private func showKEXP() {
        let shown = WidgetNowPlaying(host: "192.168.4.54", room: "Office", title: "KEXP", isPlaying: true, isQueue: false,
                                     playMode: "NORMAL", volume: 12, isMuted: false)
        WidgetCache.save(shown)
        WidgetCache.setHost(shown.host, forRoom: nil)
    }

    func testWithNothingSavedTheSampleHasEverythingToDraw() {
        let np = WidgetSample.state(suggestions: [])
        XCTAssertFalse(np.host.isEmpty, "the controls only draw with a speaker")
        XCTAssertEqual(np.title, "Quiet Morning")
        XCTAssertTrue(np.isQueue)
        XCTAssertNotNil(np.artwork)
        XCTAssertNil(np.problem)
        XCTAssertEqual(np.suggestions.count, WidgetSuggestions.wideCount)
        XCTAssertEqual(np.similar.count, WidgetSuggestions.count)
        XCTAssertEqual(Set((np.suggestions + np.similar).map(\.uri)).count, WidgetSuggestions.wideCount + WidgetSuggestions.count)
        XCTAssertTrue((np.suggestions + np.similar).allSatisfy { $0.image != nil })
    }

    // Real data only when it fills the widget (Dean, 2.48); otherwise the whole sample.

    func testNoWidgetHasRunSoTheSampleShowsEvenWithSuggestions() {
        XCTAssertEqual(WidgetSample.state(needs: 4, suggestions: saved(16)).title, "Quiet Morning")
    }

    func testSmallAndMediumPreviewTheLastThingShown() {
        showKEXP()
        let np = WidgetSample.state(needs: 0, suggestions: [])
        XCTAssertEqual(np.title, "KEXP")
        XCTAssertEqual(np.room, "Office")
        XCTAssertEqual(np.volume, 12)
    }

    func testABigPreviewIsRealOnlyWithEnoughSuggestions() {
        showKEXP()
        let full = WidgetSample.state(needs: 4, suggestions: saved(4))
        XCTAssertEqual(full.title, "KEXP")
        XCTAssertEqual(full.suggestions.map(\.title), ["Station 0", "Station 1", "Station 2", "Station 3"])
        XCTAssertEqual(WidgetSample.state(needs: 4, suggestions: saved(3)).title, "Quiet Morning", "three don't fill a row of four")
    }

    func testTheWidePreviewNeedsSixteen() {
        showKEXP()
        XCTAssertEqual(WidgetSample.state(needs: 16, suggestions: saved(15)).title, "Quiet Morning")
        let full = WidgetSample.state(needs: 16, suggestions: saved(16))
        XCTAssertEqual(full.title, "KEXP")
        XCTAssertEqual(full.suggestions.count, 16)
    }
}
