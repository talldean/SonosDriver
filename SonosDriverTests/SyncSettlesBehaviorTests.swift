import XCTest
@testable import SonosDriver

/// Two devices syncing through iCloud must settle: once each has seen the other's copy, neither
/// writes the file again until something really changes, and both end up the same.
final class SyncSettlesBehaviorTests: XCTestCase {
    private let household = "Sonos_SettleTest"
    private let start = Fixture.date(2026, 12, 10, 9)

    private func device(_ name: String, _ listens: [Listen]) -> SyncFile {
        SyncFile(savedAt: start, savedBy: name, library: SyncSnapshot(listens: listens), settings: [:], household: household)
    }

    /// One device's sync, as "Sync and backup via iCloud" describes it: read iCloud's copy,
    /// merge in what this device has, write only when that changes the file, then take the
    /// result as this device's own.
    @discardableResult
    private func sync(_ mine: inout SyncFile, with cloud: inout SyncFile?, at time: Date) -> Bool {
        let merged = SyncFile.merge(mine: mine, remote: cloud, firstSync: false)
        if let cloud, merged.sameContent(as: cloud) {
            mine.library = cloud.library
            return false
        }
        var out = merged
        out.savedAt = time
        out.savedBy = mine.savedBy
        cloud = out
        mine.library = out.library
        return true
    }

    func testTheSameChannelsInADifferentOrderSettleAfterOneRoundEach() {
        let channels = [Fixture.station("s1001", "KEXP"), Fixture.playlist("a", "Morning Mix"),
                        Fixture.station("s1002", "WFMU"), Fixture.playlist("b", "Focus")]
        var phone = device("iPhone", channels)
        var iPad = device("iPad", Array(channels.reversed()))
        var cloud: SyncFile?

        sync(&phone, with: &cloud, at: start.addingTimeInterval(1))   // the first device writes the file
        sync(&iPad, with: &cloud, at: start.addingTimeInterval(2))

        var writes: [String] = []
        for round in 0..<3 {
            let t = start.addingTimeInterval(Double(10 + round * 10))
            if sync(&phone, with: &cloud, at: t) { writes.append("iPhone, round \(round + 2)") }
            if sync(&iPad, with: &cloud, at: t.addingTimeInterval(5)) { writes.append("iPad, round \(round + 2)") }
        }
        XCTAssertEqual(writes, [], "after one round each, nothing changed, so nobody should write iCloud's file again")
        XCTAssertEqual(phone.library.listens.map(\.id), iPad.library.listens.map(\.id), "both show the Channels in the same order")
        XCTAssertEqual(Set(phone.library.listens.map(\.id)), Set(channels.map(\.id)), "and nothing was lost")
    }

    func testARealChangeIsWrittenOnceAndThenSettles() {
        let channels = [Fixture.station("s1001", "KEXP"), Fixture.playlist("a", "Morning Mix")]
        var phone = device("iPhone", channels)
        var iPad = device("iPad", channels)
        var cloud: SyncFile?
        sync(&phone, with: &cloud, at: start.addingTimeInterval(1))
        sync(&iPad, with: &cloud, at: start.addingTimeInterval(2))

        // A genre set on the phone.
        let changedAt = start.addingTimeInterval(100)
        phone.library.listens[1].genre = .jazz
        phone.library.modified[phone.library.listens[1].id] = changedAt
        XCTAssertTrue(sync(&phone, with: &cloud, at: changedAt.addingTimeInterval(1)), "the change is written")
        sync(&iPad, with: &cloud, at: changedAt.addingTimeInterval(2))
        XCTAssertEqual(iPad.library.listens.first { $0.title == "Morning Mix" }?.genre, .jazz, "and reaches the iPad")

        XCTAssertFalse(sync(&phone, with: &cloud, at: changedAt.addingTimeInterval(10)))
        XCTAssertFalse(sync(&iPad, with: &cloud, at: changedAt.addingTimeInterval(11)))
    }
}

/// The listening log grows by a line each time something plays, for a year. Adding a line
/// shouldn't cost more as the log gets longer, which it would if every new line rewrote the
/// whole log.
final class PlayLogGrowthTests: XCTestCase {
    private let mix = PlayLog.Channel(title: "Morning Mix", genre: "Jazz", service: "YouTube Music", kind: "playlist")
    private let office = PlayLog.Place(room: "Office", speakers: ["Office"], preset: "", systemName: "Sonos_abc", deviceName: "iPhone",
                                       deviceID: "TEST-DEVICE", deviceModel: "iPhone", localIP: "10.0.0.2")
    private var files: [URL] = []

    override func tearDown() {
        for file in files { try? FileManager.default.removeItem(at: file) }
        super.tearDown()
    }

    /// A saved log of `lines` finished plays from the last few months.
    private func savedLog(lines: Int) throws -> URL {
        var log = PlayLog(fileURL: nil)
        let begin = Date().addingTimeInterval(-150 * 86_400)
        for n in 0..<lines {
            let at = begin.addingTimeInterval(Double(n) * 600)
            log.started(mix, in: office, from: .app, at: at)
            log.stopped(room: "Office", .stopped, from: .app, at: at.addingTimeInterval(300))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("playlog-growth-\(UUID().uuidString).json")
        try JSONEncoder().encode(log.entries).write(to: file)
        files.append(file)
        return file
    }

    /// Seconds to log 20 plays (start and stop) onto a saved log of `lines` lines.
    private func timeToAdd(to lines: Int) throws -> TimeInterval {
        var log = PlayLog(fileURL: try savedLog(lines: lines))
        XCTAssertEqual(log.entries.count, lines)
        let begin = Date()
        for n in 0..<20 {
            let at = Date().addingTimeInterval(Double(n))
            log.started(mix, in: office, from: .app, at: at)
            log.stopped(room: "Office", .stopped, from: .app, at: at.addingTimeInterval(0.5))
        }
        let time = Date().timeIntervalSince(begin)
        XCTAssertEqual(log.entries.count, lines + 20)
        XCTAssertEqual(PlayLog(fileURL: files.last).entries.count, lines + 20, "every new line is on disk")
        return time
    }

    func testAddingToALongLogCostsAboutTheSameAsAddingToAShortOne() throws {
        let short = try timeToAdd(to: 20)
        let long = try timeToAdd(to: 5_000)
        XCTAssertLessThan(long, max(short * 5, 0.05),
                          "20 plays took \(long) s on a 5,000-line log, \(short) s on a 20-line one")
    }
}
