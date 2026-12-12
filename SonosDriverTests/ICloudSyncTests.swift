import XCTest
@testable import SonosDriver

/// "Sync and backup via iCloud": merging two devices' files.
final class SyncMergeTests: XCTestCase {
    private let day = Fixture.date(2026, 12, 1, 9)
    private func t(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }

    private func snapshot(_ listens: [Listen], modified: [String: Date] = [:], removed: [String: Date] = [:],
                          cleared: Date? = nil) -> SyncSnapshot {
        SyncSnapshot(listens: listens, modified: modified, removed: removed, historyCleared: cleared)
    }

    func testANewChannelOnEitherDeviceShowsUpOnBoth() {
        let jazz = Fixture.playlist("jm", "Jazz Mix")
        let kexp = Fixture.station("s24861", "KEXP")
        let merged = SyncMerge.merge(snapshot([jazz], modified: [jazz.id: t(1)]),
                                     snapshot([kexp], modified: [kexp.id: t(2)]), now: t(3))
        XCTAssertEqual(Set(merged.listens.map(\.title)), ["Jazz Mix", "KEXP"])
    }

    func testTheNewerGenreWins() {
        var here = Fixture.playlist("jm", "Jazz Mix", genre: .jazz)
        var there = here
        there.genre = .electronic
        var merged = SyncMerge.merge(snapshot([here], modified: [here.id: t(1)]),
                                     snapshot([there], modified: [there.id: t(2)]), now: t(3))
        XCTAssertEqual(merged.listens.first?.genre, .electronic)
        here.genre = .rock
        merged = SyncMerge.merge(snapshot([here], modified: [here.id: t(4)]),
                                 snapshot([there], modified: [there.id: t(2)]), now: t(5))
        XCTAssertEqual(merged.listens.first?.genre, .rock)
    }

    func testPlaysFromBothDevicesAreKept() {
        let here = Fixture.playlist("jm", "Jazz Mix", plays: [t(1)])
        let there = Fixture.playlist("jm", "Jazz Mix", plays: [t(1), t(2)])
        let merged = SyncMerge.merge(snapshot([here]), snapshot([there]), now: t(3))
        XCTAssertEqual(merged.listens.first?.plays, [t(1), t(2)])
    }

    func testARemovedChannelStaysRemoved() {
        let jazz = Fixture.playlist("jm", "Jazz Mix")
        let merged = SyncMerge.merge(snapshot([jazz], modified: [jazz.id: t(1)]),
                                     snapshot([], removed: [jazz.id: t(2)]), now: t(3))
        XCTAssertTrue(merged.listens.isEmpty)
        XCTAssertEqual(merged.removed[jazz.id], t(2), "the removal is passed on to other devices")
    }

    func testAChannelAddedBackAfterItsRemovalComesBack() {
        let jazz = Fixture.playlist("jm", "Jazz Mix")
        let merged = SyncMerge.merge(snapshot([jazz], modified: [jazz.id: t(5)]),
                                     snapshot([], removed: [jazz.id: t(2)]), now: t(6))
        XCTAssertEqual(merged.listens.map(\.title), ["Jazz Mix"])
        XCTAssertNil(merged.removed[jazz.id])
    }

    func testOldRemovalsAreForgotten() {
        let merged = SyncMerge.merge(snapshot([], removed: ["gone": t(0)]), snapshot([]),
                                     now: t(24 * 91))
        XCTAssertTrue(merged.removed.isEmpty)
    }

    func testClearPlayHistoryReachesOtherDevices() {
        let here = Fixture.playlist("jm", "Jazz Mix", favorite: true, plays: [t(1)], lastStarted: t(1))
        let merged = SyncMerge.merge(snapshot([here]), snapshot([], cleared: t(2)), now: t(3))
        XCTAssertEqual(merged.listens.first?.plays, [])
        XCTAssertNil(merged.listens.first?.lastStarted)
    }
}

/// Settings in the sync file: newest wins, and a device's first sync doesn't overwrite what's shared.
final class SyncedSettingsTests: SandboxedTestCase {
    func testNewerSettingWins() {
        let old = SyncedSetting(value: SyncedSettings.encode(40), modified: Date(timeIntervalSince1970: 100))
        let new = SyncedSetting(value: SyncedSettings.encode(60), modified: Date(timeIntervalSince1970: 200))
        let merged = SyncedSettings.merge(["maxVolume": old], ["maxVolume": new])
        XCTAssertEqual(merged["maxVolume"], new)
    }

    func testFirstSyncTakesTheSharedSettings() {
        AppGroup.defaults.set(30, forKey: GroupPresets.maxVolumeKey)
        let mine = SyncedSettings.local()
        XCTAssertEqual(mine[GroupPresets.maxVolumeKey]?.modified, .distantPast)
        let shared = ["maxVolume": SyncedSetting(value: SyncedSettings.encode(70), modified: Date())]
        XCTAssertTrue(SyncedSettings.apply(SyncedSettings.merge(mine, shared)))
        XCTAssertEqual(GroupPresets.maxVolume, 70)
    }

    func testAChangeHereIsDatedNowAfterTheFirstSync() {
        SyncedSettings.apply([:])   // has synced once
        AppGroup.defaults.set(50, forKey: GroupPresets.maxVolumeKey)
        let now = Date()
        XCTAssertEqual(SyncedSettings.local(now: now)[GroupPresets.maxVolumeKey]?.modified, now)
    }

    func testFirstSyncCombinesPresets() throws {
        let mine = [GroupPreset(name: "Upstairs", rooms: ["Bedroom"])]
        let theirs = [GroupPreset(name: "Downstairs", rooms: ["Kitchen"])]
        let a = [GroupPresets.key: SyncedSetting(value: SyncedSettings.encode(try JSONEncoder().encode(mine)), modified: .distantPast)]
        let b = [GroupPresets.key: SyncedSetting(value: SyncedSettings.encode(try JSONEncoder().encode(theirs)), modified: Date())]
        SyncedSettings.apply(SyncedSettings.merge(a, b))
        XCTAssertEqual(Set(GroupPresets.all.map(\.name)), ["Upstairs", "Downstairs"])
    }

    func testSetsCompareInAnyOrder() {
        XCTAssertEqual(SyncedSettings.encode(["TuneIn", "Audible"]), SyncedSettings.encode(["Audible", "TuneIn"]))
    }
}

/// The library notes what changed on this device, for the merge.
final class SyncLedgerTests: SandboxedTestCase {
    func testChangesAndRemovalsAreDated() {
        let jazz = Fixture.playlist("jm", "Jazz Mix")
        var changed = jazz
        changed.genre = .jazz
        let now = Date()
        var state = SyncLedger.recording(.init(), from: [jazz], to: [changed], now: now)
        XCTAssertEqual(state.modified[jazz.id], now)
        state = SyncLedger.recording(state, from: [changed], to: [], now: now.addingTimeInterval(1))
        XCTAssertNil(state.modified[jazz.id])
        XCTAssertEqual(state.removed[jazz.id], now.addingTimeInterval(1))
    }

    func testTheSyncFileRoundTrips() throws {
        let file = SyncFile(savedAt: Fixture.date(2026, 12, 12, 9, 14), savedBy: "Dean's iPad",
                            library: SyncSnapshot(listens: [Fixture.station("s24861", "KEXP")]),
                            settings: ["maxVolume": SyncedSetting(value: SyncedSettings.encode(60), modified: Fixture.date(2026, 12, 12, 9))])
        let back = try SyncFile.decode(file.encoded())
        XCTAssertEqual(back, file)
        XCTAssertEqual(back.version, SyncFile.currentVersion)
    }
}
