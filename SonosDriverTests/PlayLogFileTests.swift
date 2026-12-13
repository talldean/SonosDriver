import XCTest
@testable import SonosDriver

/// The listening log's file (2.91): one entry per line, changes added at the end, the last
/// line for an entry wins, a torn line is skipped, and a launch tidies it to one line each.
final class PlayLogFileTests: XCTestCase {
    private let kexp = PlayLog.Channel(title: "KEXP", genre: "Rock", service: "TuneIn", kind: "station")
    private let mix = PlayLog.Channel(title: "Claude Mix", genre: "Electronic", service: "YouTube Music", kind: "playlist")
    private let office = PlayLog.Place(room: "Office", speakers: ["Office"], systemName: "Sonos_abc")
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private var url: URL!

    override func setUp() {
        super.setUp()
        url = FileManager.default.temporaryDirectory.appendingPathComponent("playlog-file-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    private func text() -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    private func lineCount() -> Int { text().split(separator: "\n").count }

    func testOldArrayFileLoadsAndIsRewrittenAsLines() throws {
        var old = PlayLog(fileURL: nil)
        old.started(kexp, in: office, from: .app, at: t0)
        old.stopped(room: "Office", .stopped, from: .app, at: t(60))
        old.started(mix, in: office, from: .app, at: t(100))
        try JSONEncoder().encode(old.entries).write(to: url)

        let log = PlayLog(fileURL: url, now: t(120))
        XCTAssertEqual(log.entries, old.entries)
        XCTAssertFalse(text().hasPrefix("["), "rewritten in the new form")
        XCTAssertEqual(lineCount(), 2)
        XCTAssertEqual(PlayLog(fileURL: url, now: t(130)).entries, old.entries)
    }

    func testStartThenStopIsOneEntryOnReload() {
        var log = PlayLog(fileURL: url, now: t0)
        log.started(kexp, in: office, from: .app, at: t0)
        log.stopped(room: "Office", .stopped, from: .app, at: t(60))
        XCTAssertEqual(lineCount(), 2, "the stop was added as a line, not a rewrite")
        let again = PlayLog(fileURL: url, now: t(120))
        XCTAssertEqual(again.entries.count, 1)
        XCTAssertEqual(again.entries, log.entries, "the last line for the entry wins")
        XCTAssertEqual(again.entries[0].stopReason, .stopped)
    }

    func testATornLastLineIsSkippedAndTheNextLineSurvives() throws {
        var log = PlayLog(fileURL: url, now: t0)
        log.started(kexp, in: office, from: .app, at: t0)
        log.stopped(room: "Office", .stopped, from: .app, at: t(60))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"id\":\"1234".utf8))   // killed mid-write: no newline
        try handle.close()

        var again = PlayLog(fileURL: url, now: t(100))
        XCTAssertEqual(again.entries, log.entries)
        again.started(mix, in: office, from: .app, at: t(110))
        let third = PlayLog(fileURL: url, now: t(120))
        XCTAssertEqual(third.entries.map(\.title), ["KEXP", "Claude Mix"])
    }

    func testATornLineLeftInTheFileDoesNotTakeTheNextLineWithIt() throws {
        var log = PlayLog(fileURL: url, now: t0)
        log.started(kexp, in: office, from: .app, at: t0)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"id\":".utf8))
        try handle.close()
        log.stopped(room: "Office", .stopped, from: .app, at: t(60))   // same log, still running
        let again = PlayLog(fileURL: url, now: t(100))
        XCTAssertEqual(again.entries, log.entries)
        XCTAssertEqual(again.entries[0].stopReason, .stopped)
    }

    func testManyUpdatesAreTidiedToOneLinePerEntryAtLaunch() {
        var log = PlayLog(fileURL: url, now: t0)
        log.started(mix, in: office, from: .app, at: t0)
        // An update is saved at most once a minute while it plays; 500 of them.
        for n in 1...500 {
            log.observe(office, channel: mix, isPlaying: true, trackPercent: n % 100, onLastTrack: false, at: t(Double(n) * 61))
        }
        XCTAssertGreaterThan(lineCount(), 400)
        let again = PlayLog(fileURL: url, now: t(501 * 61))
        XCTAssertEqual(again.entries, log.entries)
        XCTAssertEqual(lineCount(), 1, "tidied at launch")
        XCTAssertEqual(PlayLog(fileURL: url, now: t(502 * 61)).entries, log.entries)
    }

    func testClearEmptiesTheFile() {
        var log = PlayLog(fileURL: url, now: t0)
        log.started(kexp, in: office, from: .app, at: t0)
        log.clear()
        XCTAssertEqual(lineCount(), 0)
        XCTAssertTrue(PlayLog(fileURL: url, now: t(10)).entries.isEmpty)
    }

    func testAMergeSurvivesAReload() {
        var other = PlayLog(fileURL: nil)
        other.started(mix, in: office, from: .app, at: t(-500))
        other.stopped(room: "Office", .stopped, from: .app, at: t(-400))
        var log = PlayLog(fileURL: url, now: t0)
        log.started(kexp, in: office, from: .app, at: t0)
        XCTAssertEqual(log.merge(other.entries, now: t(10)), 1)
        XCTAssertEqual(lineCount(), 2)
        let again = PlayLog(fileURL: url, now: t(20))
        XCTAssertEqual(again.entries.map(\.title), ["Claude Mix", "KEXP"])
        XCTAssertEqual(again.entries, log.entries)
    }

    func testOnlyLinesThisLogStartedCountAsNew() {
        var log = PlayLog(fileURL: url, now: t0)
        XCTAssertNil(log.newestStartedID)
        log.started(kexp, in: office, from: .app, at: t0)
        XCTAssertEqual(log.newestStartedID, log.entries.last?.id)
        XCTAssertNil(PlayLog(fileURL: url, now: t(10)).newestStartedID, "a loaded line isn't new")
        var other = PlayLog(fileURL: nil)
        other.started(mix, in: office, from: .app, at: t(5))
        let before = log.newestStartedID
        log.merge(other.entries, now: t(10))
        XCTAssertEqual(log.newestStartedID, before, "a merged line isn't new")
    }
}
