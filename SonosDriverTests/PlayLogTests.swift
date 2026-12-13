import XCTest
@testable import SonosDriver

/// The listening log (1.95): what gets written for starts, stops, skips, errors and things
/// done outside the app, and that nothing is kept past a year.
final class PlayLogTests: XCTestCase {
    private let kexp = PlayLog.Channel(title: "KEXP", genre: "Rock", service: "TuneIn", kind: "station")
    private let mix = PlayLog.Channel(title: "Claude Mix", genre: "Electronic", service: "YouTube Music", kind: "playlist")
    private let office = PlayLog.Place(room: "Office", speakers: ["Office", "Kitchen"], preset: "Downstairs", systemName: "Sonos_abc", deviceName: "iPhone",
                                       deviceID: "ABCD1234-0000", deviceModel: "iPhone (iPhone18,1)", localIP: "192.168.4.20")
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// Looks at the room every 2 seconds from `from` to `to`, as the app's polling does.
    private func watch(_ log: inout PlayLog, _ channel: PlayLog.Channel?, playing: Bool = true, from: TimeInterval, to: TimeInterval,
                       percent: Int? = nil, lastTrack: Bool = false) {
        var at = from
        while at <= to {
            log.observe(office, channel: channel, isPlaying: playing, trackPercent: percent, onLastTrack: lastTrack, at: t(at))
            at += 2
        }
    }

    func testStartFromTheAppRecordsWhatAndWhere() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        let entry = log.entries[0]
        XCTAssertEqual(entry.title, "KEXP")
        XCTAssertEqual(entry.genre, "Rock")
        XCTAssertEqual(entry.service, "TuneIn")
        XCTAssertEqual(entry.startedAt, t0)
        XCTAssertEqual(entry.startedFrom, .app)
        XCTAssertEqual(entry.systemName, "Sonos_abc")
        XCTAssertEqual(entry.preset, "Downstairs")
        XCTAssertEqual(entry.speakers, ["Office", "Kitchen"])
        XCTAssertEqual(entry.wifiName, "")
        XCTAssertTrue(entry.isOpen)
        XCTAssertNil(entry.seconds)
    }

    func testPauseInTheAppEndsTheLineAndResumeStartsANewOne() {
        var log = PlayLog(fileURL: nil)
        log.started(mix, in: office, from: .app, at: t0)
        watch(&log, mix, from: 2, to: 100, percent: 40)
        log.stopped(room: "Office", .stopped, from: .app, at: t(101))
        XCTAssertEqual(log.entries[0].seconds, 101)
        XCTAssertEqual(log.entries[0].stopReason, .stopped)
        XCTAssertEqual(log.entries[0].stoppedFrom, .app)
        XCTAssertEqual(log.entries[0].trackPercent, 40, "how far into the track it was")
        // The speaker still says "playing" for a moment: no new line from that.
        watch(&log, mix, from: 102, to: 104)
        XCTAssertEqual(log.entries.count, 1)
        watch(&log, mix, playing: false, from: 106, to: 200)
        // Play pressed on the Lock Screen.
        log.expectChange(room: "Office", from: .lockScreen, at: t(201))
        watch(&log, mix, from: 202, to: 210)
        XCTAssertEqual(log.entries.count, 2)
        XCTAssertEqual(log.entries[1].startedFrom, .lockScreen)
        XCTAssertTrue(log.entries[1].isOpen)
    }

    func testNextChannelIsAFastForward() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        watch(&log, kexp, from: 2, to: 30)
        log.started(mix, in: office, from: .lockScreen, replacing: .fastForward, at: t(31))
        XCTAssertEqual(log.entries[0].stopReason, .fastForward)
        XCTAssertEqual(log.entries[0].stoppedFrom, .lockScreen)
        XCTAssertEqual(log.entries[0].seconds, 31)
        XCTAssertNil(log.entries[0].trackPercent, "radio has no track length")
        XCTAssertEqual(log.entries[1].startedFrom, .lockScreen)
    }

    func testPickingSomethingElseInTheApp() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        log.started(mix, in: office, from: .app, at: t(50))
        XCTAssertEqual(log.entries[0].stopReason, .somethingElse)
        XCTAssertEqual(log.entries[0].stoppedFrom, .app)
    }

    func testTheSpeakerCatchingUpAfterAStartIsNotAStop() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        watch(&log, kexp, from: 2, to: 30)
        log.started(mix, in: office, from: .app, at: t(31))
        // For a few seconds the speaker still reports the old station, then nothing, then the mix.
        watch(&log, kexp, from: 32, to: 34)
        watch(&log, nil, playing: false, from: 36, to: 38)
        watch(&log, mix, from: 40, to: 60)
        XCTAssertEqual(log.entries.count, 2)
        XCTAssertTrue(log.entries[1].isOpen)
        XCTAssertEqual(log.entries[1].title, "Claude Mix")
    }

    func testAPlayThatFailsIsAnError() {
        var log = PlayLog(fileURL: nil)
        log.started(mix, in: office, from: .app, at: t0)
        log.stopped(room: "Office", .error, from: .app, at: t(6))
        XCTAssertEqual(log.entries[0].stopReason, .error)
        XCTAssertEqual(log.entries[0].seconds, 0, "it never played")
    }

    func testStoppedOutsideTheApp() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        watch(&log, kexp, from: 2, to: 60)
        watch(&log, kexp, playing: false, from: 62, to: 64)
        XCTAssertEqual(log.entries[0].stopReason, .stopped)
        XCTAssertEqual(log.entries[0].stoppedFrom, .outside)
        XCTAssertEqual(log.entries[0].seconds, 62)
        XCTAssertNil(log.entries[0].endIsEstimate)
    }

    func testSomethingElsePickedOutsideTheAppStartsItsOwnLine() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        watch(&log, kexp, from: 2, to: 60)
        watch(&log, mix, from: 62, to: 70)
        XCTAssertEqual(log.entries[0].stopReason, .somethingElse)
        XCTAssertEqual(log.entries[0].stoppedFrom, .outside)
        XCTAssertEqual(log.entries[1].title, "Claude Mix")
        XCTAssertEqual(log.entries[1].startedFrom, .outside)
    }

    func testSomethingTheAppDoesNotKnowEndsTheLineWithoutANewOne() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        watch(&log, kexp, from: 2, to: 60)
        watch(&log, nil, from: 62, to: 70)   // a queue filled from the Sonos app
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertEqual(log.entries[0].stopReason, .somethingElse)
    }

    func testPlaylistThatRunsToItsEndIsFinished() {
        var log = PlayLog(fileURL: nil)
        log.started(mix, in: office, from: .app, at: t0)
        watch(&log, mix, from: 2, to: 100, percent: 50)
        watch(&log, mix, from: 102, to: 200, percent: 97, lastTrack: true)
        watch(&log, mix, playing: false, from: 202, to: 204)
        XCTAssertEqual(log.entries[0].stopReason, .finished)
        XCTAssertNil(log.entries[0].trackPercent, "only kept when it didn't finish")
    }

    func testEndingWhileTheAppWasAsleepIsAnEstimate() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        watch(&log, kexp, from: 2, to: 60)
        // The app comes back two hours later and the room is silent.
        log.observe(office, channel: kexp, isPlaying: false, trackPercent: nil, onLastTrack: false, at: t(7200))
        XCTAssertEqual(log.entries[0].seconds, 60, "up to when the app last saw it playing")
        XCTAssertEqual(log.entries[0].endIsEstimate, true)
        XCTAssertEqual(log.entries[0].stopReason, .unknown)
    }

    func testNothingIsKeptPastAYear() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        log.stopped(room: "Office", .stopped, from: .app, at: t(60))
        let nextYear = t(366 * 24 * 3600)
        log.started(mix, in: office, from: .app, at: nextYear)
        XCTAssertEqual(log.entries.map(\.title), ["Claude Mix"])
        // 364 days on, it's still there.
        var recent = PlayLog(fileURL: nil)
        recent.started(kexp, in: office, from: .app, at: t0)
        recent.stopped(room: "Office", .stopped, from: .app, at: t(60))
        recent.prune(now: t(364 * 24 * 3600))
        XCTAssertEqual(recent.entries.count, 1)
    }

    func testSavedLogComesBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("playlog-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var log = PlayLog(fileURL: url, now: t0)
        log.started(kexp, in: office, from: .app, at: t0)
        log.stopped(room: "Office", .stopped, from: .app, at: t(60))
        let again = PlayLog(fileURL: url, now: t(120))
        XCTAssertEqual(again.entries, log.entries)
    }

    func testExportHasEveryColumn() {
        var log = PlayLog(fileURL: nil)
        log.started(PlayLog.Channel(title: "Say \"Hi\", Radio", genre: "Mixed", service: "Pandora", kind: "station"), in: office, from: .widget, at: t0)
        log.stopped(room: "Office", .stopped, from: .lockScreen, at: t(90))
        let lines = log.csv.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Started,Channel,Genre,Service,Seconds Played,Track Percent,Stop Reason,Started From,Stopped From,System Name,Wifi Name,Optional Preset,Speaker List,Machine Name,Device ID,Device Model,Local IP,End Estimated")
        XCTAssertTrue(lines[1].contains("\"Say \"\"Hi\"\", Radio\",\"Mixed\",\"Pandora\",20,,\"Stopped\",\"Widget\",\"Lock Screen\",\"Sonos_abc\",\"\",\"Downstairs\",\"Office; Kitchen\",\"iPhone\",\"ABCD1234-0000\",\"iPhone (iPhone18,1)\",\"192.168.4.20\","), lines[1])
    }

    func testBackupMergeAddsOnlyNewLinesAndClosesOpenOnes() {
        var other = PlayLog(fileURL: nil)
        other.started(kexp, in: office, from: .app, at: t0)
        other.stopped(room: "Office", .stopped, from: .app, at: t(60))
        other.started(mix, in: office, from: .app, at: t(100))
        watch(&other, mix, from: 102, to: 160)           // still open in the backup
        var log = PlayLog(entries: [other.entries[0]])   // this phone already has the first line
        XCTAssertEqual(log.merge(other.entries, now: t(500)), 1)
        XCTAssertEqual(log.entries.map(\.title), ["KEXP", "Claude Mix"])
        XCTAssertEqual(log.entries[1].stopReason, .unknown)
        XCTAssertEqual(log.entries[1].seconds, 60)
        XCTAssertEqual(log.merge(other.entries, now: t(500)), 0, "restoring twice adds nothing")
    }

    func testRecentLinesAreNewestFirstAndCapped() {
        var log = PlayLog(fileURL: nil)
        for i in 0..<12 {
            log.started(PlayLog.Channel(title: "Channel \(i)", genre: "Jazz", service: "TuneIn", kind: "station"), in: office, from: .app, at: t(Double(i) * 100))
        }
        let lines = log.recentLines(10)
        XCTAssertEqual(lines.count, 10)
        XCTAssertTrue(lines[0].contains("Channel 11") && lines[0].contains("still playing"), lines[0])
        XCTAssertTrue(lines[1].contains("Channel 10") && lines[1].contains("Something else picked") && lines[1].contains("Office, Kitchen [Downstairs] · iPhone (iPhone18,1) ABCD1234 192.168.4.20"), lines[1])
    }

    @MainActor
    func testDeviceInfoIsFilledIn() {
        XCTAssertFalse(DeviceInfo.hardwareCode.isEmpty)
        XCTAssertTrue(DeviceInfo.model.contains(DeviceInfo.hardwareCode))
        XCTAssertFalse(DeviceInfo.id.isEmpty)
    }

    func testClearEmptiesTheLog() {
        var log = PlayLog(fileURL: nil)
        log.started(kexp, in: office, from: .app, at: t0)
        log.clear()
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testTrackPercent() {
        XCTAssertEqual(NowPlaying.percent(position: "0:01:30", duration: "0:03:00"), 50)
        XCTAssertNil(NowPlaying.percent(position: "0:01:30", duration: "0:00:00"), "radio")
        XCTAssertNil(NowPlaying.percent(position: "NOT_IMPLEMENTED", duration: "0:03:00"))
        XCTAssertEqual(NowPlaying.seconds("1:02:03"), 3723)
    }
}
