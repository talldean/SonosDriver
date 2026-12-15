#if canImport(UIKit)
import SwiftUI
import WidgetKit
import XCTest
@testable import SonosDriver

/// TODO 18 (build 482): a light smoke set for the widgets and the Lock Screen. Each view is
/// drawn once for each state that matters, and the button choices are checked by name.
final class WidgetViewSmokeTests: XCTestCase {
    // Drawing a widget must never write widgetCache.* keys into the app's own UserDefaults.
    private var scratch: UserDefaults!
    private let suite = "WidgetViewSmokeTests"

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

    // MARK: States

    private var playingPlaylist: WidgetNowPlaying { WidgetSample.made() }

    private var paused: WidgetNowPlaying {
        var np = WidgetSample.made()
        np.isPlaying = false
        return np
    }

    private var nothingPlaying: WidgetNowPlaying {
        var np = WidgetNowPlaying(host: "sample", room: "Living Room", title: "Nothing playing", isPlaying: false,
                                  isQueue: false, playMode: "NORMAL", volume: 20, isMuted: false)
        np.suggestions = []
        return np
    }

    private var problem: WidgetNowPlaying {
        var np = WidgetNowPlaying()
        np.problem = "Can't reach the speakers."
        return np
    }

    private func station(skips: Bool = false, sleeping: Bool = false) -> WidgetNowPlaying {
        var np = WidgetNowPlaying(host: "sample", room: "Kitchen", title: "Jazz Radio", subtitle: "TuneIn Radio", isPlaying: true,
                                  isQueue: false, playMode: "NORMAL", volume: 20, isMuted: false)
        np.canSkipForward = skips
        if sleeping { np.sleepEndsAt = Date().addingTimeInterval(1800) }
        return np
    }

    private func playlist(sleeping: Bool = false) -> WidgetNowPlaying {
        var np = WidgetSample.made()
        np.sleepEndsAt = sleeping ? Date().addingTimeInterval(1800) : nil
        return np
    }

    // MARK: Drawing

    @MainActor
    private func draw<V: View>(_ view: V, width: CGFloat, height: CGFloat, _ what: String) {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        renderer.scale = 1
        XCTAssertNotNil(renderer.uiImage, "\(what) draws")
    }

    private let sizes: [(WidgetFamily, CGFloat, CGFloat)] = [
        (.systemSmall, 170, 170), (.systemMedium, 364, 170), (.systemLarge, 364, 382), (.systemExtraLarge, 715, 382),
    ]

    @MainActor
    func testTheWidgetDrawsAtEverySizeForEveryState() {
        let states: [(String, WidgetNowPlaying)] = [
            ("playing", playingPlaylist), ("paused", paused), ("nothing playing", nothingPlaying), ("a problem", problem),
            ("a station", station()), ("a sleep timer", playlist(sleeping: true)),
        ]
        for (family, width, height) in sizes {
            for (name, state) in states {
                draw(NowPlayingWidgetView(family: family, state: state), width: width, height: height, "\(family) \(name)")
            }
        }
    }

    @MainActor
    func testTheWideExtraLargeWidgetDraws() {
        for (name, state) in [("playing", playingPlaylist), ("paused", paused), ("nothing playing", nothingPlaying), ("a problem", problem)] {
            draw(NowPlayingWidgetView(family: .systemExtraLarge, state: state, wide: true), width: 715, height: 382, "wide \(name)")
        }
    }

    private func lockScreen(playing: Bool, sleeping: Bool = false, playlist: Bool = true) -> NowPlayingAttributes.ContentState {
        NowPlayingAttributes.ContentState(title: "Quiet Morning", source: "Morning Coffee", room: "Bedroom + 1", isPlaying: playing,
                                          canSkipTracks: playlist, canSkipForward: playlist, canRepeat: playlist,
                                          isRepeating: false, isShuffling: false, volume: 25, isMuted: false, artwork: nil,
                                          sleepEndsAt: sleeping ? Date().addingTimeInterval(1800) : nil)
    }

    @MainActor
    func testTheLockScreenDraws() {
        let states: [(String, NowPlayingAttributes.ContentState)] = [
            ("playing", lockScreen(playing: true)), ("paused", lockScreen(playing: false)),
            ("a sleep timer", lockScreen(playing: true, sleeping: true)), ("a station", lockScreen(playing: true, playlist: false)),
        ]
        for (name, state) in states {
            draw(LockScreenNowPlaying(state: state), width: 364, height: 160, "Lock Screen \(name)")
        }
    }

    @MainActor
    func testDrawingWritesNothingToTheAppsOwnDefaults() {
        let before = Set(UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("widgetCache.") })
        for (family, width, height) in sizes {
            draw(NowPlayingWidgetView(family: family, state: playingPlaylist), width: width, height: height, "\(family)")
        }
        let after = Set(UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("widgetCache.") })
        XCTAssertEqual(after, before, "no widgetCache keys added to the app's UserDefaults")
    }

    // MARK: The top-right corner

    func testAPlaylistShowsShuffleAndRepeat() {
        XCTAssertEqual(WidgetButtons.corner(playlist()), [.shuffle, .repeatMode])
    }

    func testASleepTimerSwapsRepeatForTheMoon() {
        XCTAssertEqual(WidgetButtons.corner(playlist(sleeping: true)), [.shuffle, .moon])
    }

    func testAStationShowsNothingOrOnlyTheMoon() {
        XCTAssertEqual(WidgetButtons.corner(station()), [])
        XCTAssertEqual(WidgetButtons.corner(station(sleeping: true)), [.moon])
    }

    func testATimerThatRanOutShowsNoMoon() {
        var np = playlist()
        np.sleepEndsAt = Date().addingTimeInterval(-60)
        XCTAssertEqual(WidgetButtons.corner(np), [.shuffle, .repeatMode])
    }

    // MARK: The transport row

    func testSmallPlaylistIsPlayPauseAndNextSong() {
        XCTAssertEqual(WidgetButtons.transport(playlist(), small: true), [.playPause, .nextTrack])
    }

    func testSmallStationIsPlayPauseAndNextChannel() {
        XCTAssertEqual(WidgetButtons.transport(station(), small: true), [.playPause, .nextChannel])
        XCTAssertEqual(WidgetButtons.transport(station(skips: true), small: true), [.playPause, .nextChannel], "Pandora too")
    }

    func testOtherSizesPlaylistHasTheFullRow() {
        XCTAssertEqual(WidgetButtons.transport(playlist(), small: false),
                       [.previousChannel, .previousTrack, .playPause, .nextTrack, .nextChannel])
    }

    func testOtherSizesStationHasNoSongButtons() {
        XCTAssertEqual(WidgetButtons.transport(station(), small: false), [.previousChannel, .playPause, .nextChannel])
    }

    func testOtherSizesPandoraKeepsPlayPauseCentered() {
        // Next song works but previous doesn't, so an unseen space stands in for previous song.
        XCTAssertEqual(WidgetButtons.transport(station(skips: true), small: false),
                       [.previousChannel, .previousTrackSpace, .playPause, .nextTrack, .nextChannel])
    }
}
#endif
