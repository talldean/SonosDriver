import XCTest
@testable import SonosDriver

/// The sleep timer (2.09): the times sent to and read from the speaker, the countdown, and the
/// fade's decisions at each look at the room.
final class SleepTimerTests: XCTestCase {
    private func fade(fades: Bool = true, start: Int? = nil, last: Int? = nil) -> SleepTimer.Fade {
        SleepTimer.Fade(room: "Bedroom", fades: fades, startVolume: start, lastSet: last)
    }

    func testClockIsWhatTheSpeakerWants() {
        XCTAssertEqual(SleepTimer.clock(15 * 60), "00:15:00")
        XCTAssertEqual(SleepTimer.clock(60 * 60), "01:00:00")
        XCTAssertEqual(SleepTimer.clock(205), "00:03:25")
        XCTAssertEqual(SleepTimer.clock(-5), "00:00:00")
    }

    func testRemainingReadsTheSpeakersAnswer() {
        XCTAssertEqual(SleepTimer.remaining("0:29:58"), 1798)
        XCTAssertEqual(SleepTimer.remaining("00:00:07"), 7)
        XCTAssertNil(SleepTimer.remaining(""))
        XCTAssertNil(SleepTimer.remaining("0:00:00"))
        XCTAssertNil(SleepTimer.remaining("NOT_IMPLEMENTED"))
    }

    func testSecondsLeftInATrack() {
        XCTAssertEqual(SleepTimer.secondsLeft(position: "0:01:00", duration: "0:03:25"), 145)
        XCTAssertEqual(SleepTimer.secondsLeft(position: "0:03:30", duration: "0:03:25"), 0)
        XCTAssertNil(SleepTimer.secondsLeft(position: "0:10:00", duration: "0:00:00"))   // radio
        XCTAssertNil(SleepTimer.secondsLeft(position: "", duration: "NOT_IMPLEMENTED"))
    }

    func testCountdownText() {
        XCTAssertEqual(SleepTimer.countdown(1781), "29:41")
        XCTAssertEqual(SleepTimer.countdown(3600), "60:00")
        XCTAssertEqual(SleepTimer.countdown(5), "0:05")
        XCTAssertEqual(SleepTimer.countdown(-3), "0:00")
        XCTAssertEqual(SleepTimer.countdown(2 * 3600 + 5 * 60), "2h 05m")
    }

    func testVolumeHoldsUntilTheLastMinutesThenComesDown() {
        XCTAssertEqual(SleepTimer.fadedVolume(start: 30, remaining: 600), 30)
        XCTAssertEqual(SleepTimer.fadedVolume(start: 30, remaining: 180), 30)
        XCTAssertEqual(SleepTimer.fadedVolume(start: 30, remaining: 60), 12)   // a third left: 40% of 30
        XCTAssertEqual(SleepTimer.fadedVolume(start: 30, remaining: 0), 3)
        XCTAssertEqual(SleepTimer.fadedVolume(start: 4, remaining: 0), 1)      // never silent
        XCTAssertEqual(SleepTimer.fadedVolume(start: 1, remaining: 0), 1)
        XCTAssertEqual(SleepTimer.fadedVolume(start: 0, remaining: 0), 0)
    }

    func testNothingHappensBeforeTheFadeBegins() {
        let step = SleepTimer.step(fade(), remaining: 900, volume: 30, isPlaying: true)
        XCTAssertEqual(step.fade, fade())
        XCTAssertNil(step.send)
    }

    func testFadeRemembersTheStartingVolumeAndStepsDown() {
        let step = SleepTimer.step(fade(), remaining: 60, volume: 30, isPlaying: true)
        XCTAssertEqual(step.send, 12)
        XCTAssertEqual(step.fade, fade(start: 30, last: 12))
        let later = SleepTimer.step(step.fade!, remaining: 0, volume: 12, isPlaying: true)
        XCTAssertEqual(later.send, 3)
        XCTAssertEqual(later.fade?.startVolume, 30)
    }

    func testVolumeGoesBackWhenTheTimerEnds() {
        let step = SleepTimer.step(fade(start: 30, last: 3), remaining: nil, volume: 3, isPlaying: false)
        XCTAssertEqual(step.send, 30)
        XCTAssertNil(step.fade)   // the timer is over: nothing left to remember
    }

    func testVolumeGoesBackWhenTimeIsAdded() {
        let step = SleepTimer.step(fade(start: 30, last: 12), remaining: 1000, volume: 12, isPlaying: true)
        XCTAssertEqual(step.send, 30)
        XCTAssertEqual(step.fade, fade())
    }

    func testVolumeGoesBackWhenMusicIsPausedMidFade() {
        let step = SleepTimer.step(fade(start: 30, last: 12), remaining: 60, volume: 12, isPlaying: false)
        XCTAssertEqual(step.send, 30)
        XCTAssertEqual(step.fade, fade())
    }

    func testAVolumeChangedByHandIsLeftAlone() {
        // Mid-fade, someone turns it up in the Sonos app: stop fading, don't put anything back.
        let mid = SleepTimer.step(fade(start: 30, last: 12), remaining: 60, volume: 25, isPlaying: true)
        XCTAssertNil(mid.send)
        XCTAssertEqual(mid.fade, fade(fades: false))
        // Days later the app opens and the volume isn't where the fade left it: leave it.
        let later = SleepTimer.step(fade(start: 30, last: 3), remaining: nil, volume: 20, isPlaying: true)
        XCTAssertNil(later.send)
        XCTAssertNil(later.fade)
    }

    func testAPointOffStillCountsAsUntouched() {
        let step = SleepTimer.step(fade(start: 30, last: 12), remaining: 58, volume: 13, isPlaying: true)
        XCTAssertEqual(step.fade?.startVolume, 30)
        XCTAssertNotNil(step.send)
    }

    func testEndOfTrackTimerDoesNotFade() {
        let step = SleepTimer.step(fade(fades: false), remaining: 30, volume: 30, isPlaying: true)
        XCTAssertNil(step.send)
        XCTAssertEqual(step.fade, fade(fades: false))
    }

    func testATimerThatIsGoneIsForgotten() {
        let step = SleepTimer.step(fade(), remaining: nil, volume: 30, isPlaying: true)
        XCTAssertNil(step.fade)
        XCTAssertNil(step.send)
    }

    // MARK: Widget and Lock Screen (2.10)

    func testWidgetReadsWhenTheTimerEnds() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(SleepLink.endsAt(reply: "0:29:58", now: now), now.addingTimeInterval(1798))
        XCTAssertNil(SleepLink.endsAt(reply: "", now: now))
        XCTAssertNil(SleepLink.endsAt(reply: "0:00:00", now: now))
        XCTAssertNil(SleepLink.endsAt(reply: "NOT_IMPLEMENTED", now: now))
    }

    func testOnlyTheMoonsLinkOpensTheSleepChoices() {
        XCTAssertTrue(SleepLink.opensSleepChoices(SleepLink.url))
        XCTAssertFalse(SleepLink.opensSleepChoices(URL(string: "sonosdriver://open")!))
    }

    func testWidgetRemembersTheTimerBetweenLooks() {
        let saved = WidgetCache.defaults
        let suite = "SleepTimerTests.widget"
        WidgetCache.defaults = UserDefaults(suiteName: suite)!
        defer { WidgetCache.defaults.removePersistentDomain(forName: suite); WidgetCache.defaults = saved }
        let ends = Date(timeIntervalSince1970: 1_800_001_800)
        var np = WidgetNowPlaying(host: "192.168.1.20", room: "Bedroom", title: "KEXP", isPlaying: true)
        np.sleepEndsAt = ends
        WidgetCache.save(np)
        XCTAssertEqual(WidgetCache.load(host: "192.168.1.20")?.0.sleepEndsAt, ends)
        // A button press keeps it.
        XCTAssertEqual(np.predicted(after: .playPause)?.sleepEndsAt, ends)
    }
}
