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
        XCTAssertEqual(mine["maxVolume"]?.modified, .distantPast)
        let shared = ["maxVolume": SyncedSetting(value: SyncedSettings.encode(70), modified: Date())]
        XCTAssertTrue(SyncedSettings.apply(SyncedSettings.merge(mine, shared)))
        XCTAssertEqual(GroupPresets.maxVolume, 70)
    }

    func testAChangeHereIsDatedNowAfterTheFirstSync() {
        SyncedSettings.apply([:])   // has synced once
        AppGroup.defaults.set(50, forKey: GroupPresets.maxVolumeKey)
        let now = Date()
        XCTAssertEqual(SyncedSettings.local(now: now)["maxVolume"]?.modified, now)
    }

    func testFirstSyncCombinesPresets() throws {
        let mine = [GroupPreset(name: "Upstairs", rooms: ["Bedroom"])]
        let theirs = [GroupPreset(name: "Downstairs", rooms: ["Kitchen"])]
        let a = [SyncedSettings.presetsName: SyncedSetting(value: SyncedSettings.encode(try JSONEncoder().encode(mine)), modified: .distantPast)]
        let b = [SyncedSettings.presetsName: SyncedSetting(value: SyncedSettings.encode(try JSONEncoder().encode(theirs)), modified: Date())]
        // A first sync: iCloud's settings first, then the newcomer's.
        SyncedSettings.apply(SyncedSettings.merge(b, a, combiningPresets: true))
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
        // Times with a fraction of a second, as real plays have: they must come back exactly,
        // or the same play would count twice after a sync.
        let played = Date(timeIntervalSinceReferenceDate: 818_000_000.123456)
        let line = SyncLogFixture.line("KEXP", at: played, seconds: 600)
        let file = SyncFile(savedAt: played.addingTimeInterval(5), savedBy: "Dean's iPad",
                            library: SyncSnapshot(listens: [Fixture.playlist("jm", "Jazz Mix", plays: [played], lastStarted: played)],
                                                  logsCleared: played.addingTimeInterval(-60)),
                            settings: ["maxVolume": SyncedSetting(value: SyncedSettings.encode(60), modified: played)],
                            household: "Sonos_home",
                            playLog: [line],
                            weatherLog: [WeatherLogEntry(playID: line.id, at: played, temperatureF: 41.5)])
        let back = try SyncFile.decode(file.encoded())
        XCTAssertEqual(back, file)
        XCTAssertEqual(back.version, SyncFile.currentVersion)
        XCTAssertEqual(back.library.listens.first?.plays, [played])
    }

    func testAFileFromBeforeTheLogsSyncedStillLoads() throws {
        let old = """
        {"version":1,"savedAt":818000000,"savedBy":"Dean's iPhone","library":{"listens":[],"modified":{},"removed":{}},"settings":{}}
        """
        let file = try SyncFile.decode(Data(old.utf8))
        XCTAssertNil(file.playLog)
        XCTAssertNil(file.household)
        XCTAssertNil(file.library.logsCleared)
    }
}

enum SyncLogFixture {
    /// A listening-log line. seconds nil = still playing.
    static func line(_ title: String, at start: Date, seconds: Int?) -> PlayLogEntry {
        var entry = PlayLogEntry(title: title, genre: "Jazz", service: "TuneIn", kind: "station",
                                 startedAt: start, startedFrom: .app, lastSeenPlaying: start)
        entry.seconds = seconds
        entry.stopReason = seconds == nil ? nil : .stopped
        return entry
    }
}

/// The listening and weather logs in the sync file.
final class SyncLogTests: XCTestCase {
    private let day = Fixture.date(2026, 12, 1, 9)
    private func t(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }

    func testLinesFromBothDevicesAreKeptOnce() {
        let phone = SyncLogFixture.line("KEXP", at: t(1), seconds: 600)
        let pad = SyncLogFixture.line("Jazz Mix", at: t(2), seconds: 300)
        let merged = SyncFile.mergeLogs([phone, pad], [pad], cleared: nil, now: t(3))
        XCTAssertEqual(merged.map(\.title), ["KEXP", "Jazz Mix"])
    }

    func testALineStillPlayingStaysOnItsOwnDevice() {
        let playing = SyncLogFixture.line("KEXP", at: t(1), seconds: nil)
        XCTAssertTrue(SyncFile.mergeLogs([playing], [], cleared: nil, now: t(2)).isEmpty)
    }

    func testClearAllHistoryAndLogsReachesOtherDevices() {
        let before = SyncLogFixture.line("KEXP", at: t(1), seconds: 600)
        let after = SyncLogFixture.line("Jazz Mix", at: t(3), seconds: 300)
        let merged = SyncFile.mergeLogs([before, after], [], cleared: t(2), now: t(4))
        XCTAssertEqual(merged.map(\.title), ["Jazz Mix"])

        let weather = [WeatherLogEntry(playID: before.id, at: before.startedAt), WeatherLogEntry(playID: after.id, at: after.startedAt)]
        XCTAssertEqual(SyncFile.mergeLogs(weather, weather, cleared: t(2), now: t(4)).map(\.playID), [after.id])
    }

    func testTheNewestClearWinsWhenFilesMerge() {
        let a = SyncSnapshot(logsCleared: t(1))
        let b = SyncSnapshot(logsCleared: t(2))
        XCTAssertEqual(SyncMerge.merge(a, b, now: t(3)).logsCleared, t(2))
        XCTAssertEqual(SyncMerge.merge(a, SyncSnapshot(), now: t(3)).logsCleared, t(1))
    }

    func testLinesOlderThanAYearAreLeftOut() {
        let old = SyncLogFixture.line("KEXP", at: t(0), seconds: 600)
        XCTAssertTrue(SyncFile.mergeLogs([old], [], cleared: nil, now: t(24 * 366)).isEmpty)
    }

    func testMergingWholeFilesCarriesTheLogs() {
        let phoneLine = SyncLogFixture.line("KEXP", at: t(1), seconds: 600)
        let padLine = SyncLogFixture.line("Jazz Mix", at: t(2), seconds: 300)
        let phone = SyncFile(savedAt: t(3), savedBy: "iPhone", library: SyncSnapshot(), settings: [:],
                             household: "Sonos_home", playLog: [phoneLine], weatherLog: [])
        let pad = SyncFile(savedAt: t(4), savedBy: "iPad", library: SyncSnapshot(logsCleared: t(1.5)), settings: [:],
                           household: "Sonos_home", playLog: [padLine], weatherLog: [])
        let merged = SyncFile.merge(phone, pad)
        XCTAssertEqual(merged.playLog?.map(\.title), ["Jazz Mix"], "the iPad cleared the logs after the phone's line")
        XCTAssertEqual(merged.household, "Sonos_home")
        XCTAssertEqual(merged.savedBy, "iPad")
    }
}

/// A device's first sync with a system: a new install, or the next launch after Reset App.
final class SyncFirstTimeTests: XCTestCase {
    private let day = Fixture.date(2026, 12, 1, 9)
    private func t(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }

    private func file(_ listens: [Listen], modified: [String: Date] = [:], removed: [String: Date] = [:], by device: String) -> SyncFile {
        SyncFile(savedAt: t(10), savedBy: device,
                 library: SyncSnapshot(listens: listens, modified: modified, removed: removed), settings: [:],
                 household: "Sonos_home", playLog: [], weatherLog: [])
    }

    func testAResetDeviceTakesEverythingBackFromICloud() {
        let jazz = Fixture.playlist("jm", "Jazz Mix", genre: .jazz, favorite: true, plays: [t(1)])
        let kexp = Fixture.station("s24861", "KEXP", favorite: true)
        let cloud = file([jazz, kexp], modified: [jazz.id: t(1), kexp.id: t(2)], by: "iPad")
        let merged = SyncFile.merge(mine: file([], by: "iPhone"), remote: cloud, firstSync: true)
        XCTAssertEqual(merged.library.listens, [jazz, kexp])
    }

    func testAFreshCopyOfAChannelDoesntUndoWhatICloudKnows() {
        let cloudJazz = Fixture.playlist("jm", "Jazz Mix", genre: .jazz, favorite: true, plays: [t(1)])
        // The reset device just imported the same playlist again from Sonos Favorites: no genre yet, dated now.
        let fresh = Fixture.playlist("jm", "Jazz Mix", favorite: true)
        let onlyHere = Fixture.station("s24861", "KEXP")
        let mine = file([fresh, onlyHere], modified: [fresh.id: t(9), onlyHere.id: t(9)], by: "iPhone")
        let cloud = file([cloudJazz], modified: [cloudJazz.id: t(1)], by: "iPad")

        let merged = SyncFile.merge(mine: mine, remote: cloud, firstSync: true)
        XCTAssertEqual(merged.library.listens.first { $0.id == fresh.id }?.genre, .jazz)
        XCTAssertEqual(merged.library.listens.first { $0.id == fresh.id }?.plays, [t(1)])
        XCTAssertEqual(merged.library.listens.map(\.title), ["Jazz Mix", "KEXP"], "a Channel only this device has is added")

        // After the first sync the usual rule is back: the newer change wins.
        let later = SyncFile.merge(mine: mine, remote: cloud, firstSync: false)
        XCTAssertNil(later.library.listens.first { $0.id == fresh.id }?.genre)
    }

    func testAChannelRemovedElsewhereStaysRemovedOnAFirstSync() {
        let jazz = Fixture.playlist("jm", "Jazz Mix")
        let mine = file([jazz], modified: [jazz.id: Date()], by: "iPhone")
        let cloud = file([], removed: [jazz.id: Date().addingTimeInterval(-3600)], by: "iPad")
        XCTAssertTrue(SyncFile.merge(mine: mine, remote: cloud, firstSync: true).library.listens.isEmpty)
    }

    func testWithNoFileYetTheFirstDeviceKeepsItsOwnDates() {
        let jazz = Fixture.playlist("jm", "Jazz Mix")
        let mine = file([jazz], modified: [jazz.id: t(1)], by: "iPhone")
        XCTAssertEqual(SyncFile.merge(mine: mine, remote: nil, firstSync: true), mine)
    }
}

/// The "iCloud Storage Is Full" popup comes up once a day while iCloud stays full.
final class SyncFullWarningTests: XCTestCase {
    func testWarnsAtOnceThenOnceADay() {
        let first = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(SyncFullWarning.isDue(lastWarned: nil, now: first), "first noticed: warn now")
        XCTAssertFalse(SyncFullWarning.isDue(lastWarned: first, now: first.addingTimeInterval(3600)))
        XCTAssertFalse(SyncFullWarning.isDue(lastWarned: first, now: first.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(SyncFullWarning.isDue(lastWarned: first, now: first.addingTimeInterval(24 * 3600)))
    }
}

/// Each Sonos system syncs on its own: its own file, its own settings, its own change record.
final class SyncHouseholdTests: SandboxedTestCase {
    private var savedIDs: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in [Household.currentKey, Household.primaryKey, Household.knownKey] {
            if let value = Household.defaults.object(forKey: key) { savedIDs[key] = value }
            Household.defaults.removeObject(forKey: key)
        }
        Household.adopt("Sonos_home")
    }

    override func tearDown() {
        for name in ["maxVolume", "iCloudSyncLastSettings"] {
            AppGroup.defaults.removeObject(forKey: name + "@Sonos_cabin")
            UserDefaults.standard.removeObject(forKey: name + "@Sonos_cabin")
        }
        Household.using("Sonos_cabin") { try? FileManager.default.removeItem(at: SyncLedger.fileURL) }
        for key in [Household.currentKey, Household.primaryKey, Household.knownKey] {
            if let value = savedIDs[key] { Household.defaults.set(value, forKey: key) } else { Household.defaults.removeObject(forKey: key) }
        }
        savedIDs = [:]
        super.tearDown()
    }

    func testEachSystemHasItsOwnFileWithTheSameNameOnEveryDevice() {
        XCTAssertEqual(SyncFile.fileName(for: "Sonos_home"), "Sonos Driver Sync Sonos_home.json")
        XCTAssertNotEqual(SyncFile.fileName(for: "Sonos_home"), SyncFile.fileName(for: "Sonos_cabin"))
        XCTAssertTrue(SyncFile.fileName(for: "Sonos/odd id").hasPrefix(SyncFile.filePrefix))
        XCTAssertFalse(SyncFile.fileName(for: "Sonos/odd id").contains("/"))
    }

    func testSettingsGoByPlainNamesInTheFileOnEverySystem() {
        AppGroup.defaults.set(30, forKey: GroupPresets.maxVolumeKey)
        XCTAssertNotNil(SyncedSettings.local()["maxVolume"])
        Household.using("Sonos_cabin") {
            XCTAssertNil(SyncedSettings.local()["maxVolume"], "the cabin has no cap of its own yet")
            AppGroup.defaults.set(55, forKey: GroupPresets.maxVolumeKey)
            XCTAssertEqual(SyncedSettings.local()["maxVolume"]?.value, SyncedSettings.encode(55))
        }
    }

    func testAnotherSystemsFileLeavesThisSystemsSettingsAlone() {
        AppGroup.defaults.set(30, forKey: GroupPresets.maxVolumeKey)
        Household.using("Sonos_cabin") {
            let cabinFile = ["maxVolume": SyncedSetting(value: SyncedSettings.encode(80), modified: Date())]
            XCTAssertTrue(SyncedSettings.apply(cabinFile))
            XCTAssertEqual(GroupPresets.maxVolume, 80)
        }
        XCTAssertEqual(GroupPresets.maxVolume, 30)
    }

    func testEachSystemKeepsItsOwnChangeRecord() {
        SyncLedger.noteLogsCleared(now: Date(timeIntervalSince1970: 100))
        Household.using("Sonos_cabin") {
            XCTAssertNil(SyncLedger.load().logsCleared)
            XCTAssertNotEqual(SyncLedger.fileURL.lastPathComponent, "sync.json")
        }
        XCTAssertEqual(SyncLedger.fileURL.lastPathComponent, "sync.json")
        XCTAssertEqual(SyncLedger.load().logsCleared, Date(timeIntervalSince1970: 100))
    }

    func testPresetVolumesSurviveASync() throws {
        let mine = [GroupPreset(name: "Upstairs", rooms: ["Bedroom"], volumes: ["Bedroom": 25])]
        let theirs = [GroupPreset(name: "Downstairs", rooms: ["Kitchen", "Den"], volumes: ["Kitchen": 40, "Den": 35])]
        let a = ["groupPresets": SyncedSetting(value: SyncedSettings.encode(try JSONEncoder().encode(mine)), modified: .distantPast)]
        let b = ["groupPresets": SyncedSetting(value: SyncedSettings.encode(try JSONEncoder().encode(theirs)), modified: Date())]
        SyncedSettings.apply(SyncedSettings.merge(b, a, combiningPresets: true))
        let saved = Dictionary(uniqueKeysWithValues: GroupPresets.all.map { ($0.name, $0.volumes) })
        XCTAssertEqual(saved["Upstairs"], ["Bedroom": 25])
        XCTAssertEqual(saved["Downstairs"], ["Kitchen": 40, "Den": 35])
    }
}

/// The list of devices in the sync file (2.60): how the app knows a clear reaches other devices.
final class SyncDevicesTests: XCTestCase {
    private let now = Fixture.date(2026, 12, 13, 9)
    private func days(_ n: Double) -> Date { now.addingTimeInterval(-n * 24 * 3600) }

    private func file(devices: [String: Date]?) -> SyncFile {
        SyncFile(savedAt: now, savedBy: "iPhone", library: SyncSnapshot(), settings: [:],
                 household: "Sonos_home", playLog: [], weatherLog: [], devices: devices)
    }

    func testMergingKeepsEveryDeviceWithItsLatestDate() {
        let merged = SyncFile.merge(file(devices: ["phone": days(1), "pad": days(5)]), file(devices: ["pad": days(2)]))
        XCTAssertEqual(merged.devices, ["phone": days(1), "pad": days(2)])
    }

    func testAnOlderFileWithNoDevicesStillMerges() {
        XCTAssertNil(SyncFile.merge(file(devices: nil), file(devices: nil)).devices)
        XCTAssertEqual(SyncFile.merge(file(devices: nil), file(devices: ["phone": days(1)])).devices, ["phone": days(1)])
    }

    func testOnlyDevicesSeenLatelyCount() {
        let f = file(devices: ["phone": days(0), "pad": days(30), "old phone": days(120)])
        XCTAssertEqual(f.activeDevices(now: now), 2)
        XCTAssertEqual(file(devices: nil).activeDevices(now: now), 0)
    }

    func testADeviceSignsWhenItIsMissingOrItsDateIsOld() {
        let mine = file(devices: ["phone": now])
        XCTAssertTrue(SyncFile.needsDeviceStamp(mine: mine, remote: file(devices: nil), now: now))
        XCTAssertTrue(SyncFile.needsDeviceStamp(mine: mine, remote: file(devices: ["pad": days(1)]), now: now))
        XCTAssertTrue(SyncFile.needsDeviceStamp(mine: mine, remote: file(devices: ["phone": days(10)]), now: now))
        XCTAssertFalse(SyncFile.needsDeviceStamp(mine: mine, remote: file(devices: ["phone": days(2)]), now: now))
    }

    /// Dean, 2.67: a new device that only reads from iCloud still adds itself to the file.
    func testANewDeviceThatOnlyReadsStillSignsTheFile() {
        let cloud = file(devices: ["phone": days(1)])
        let pad = file(devices: ["pad": now])
        let merged = SyncFile.merge(mine: pad, remote: cloud, firstSync: true)
        // Nothing in the data differs, so only the device list makes the pad save the file.
        XCTAssertTrue(merged.sameContent(as: cloud))
        XCTAssertTrue(SyncFile.needsDeviceStamp(mine: pad, remote: cloud, now: now))
        XCTAssertEqual(merged.devices, ["phone": days(1), "pad": now])
        XCTAssertEqual(merged.activeDevices(now: now), 2)
    }

    func testTheDeviceListSurvivesARoundTripAndAnOldFileLoads() throws {
        let f = file(devices: ["phone": days(1)])
        XCTAssertEqual(try SyncFile.decode(f.encoded()).devices, ["phone": days(1)])
        XCTAssertNil(try SyncFile.decode(file(devices: nil).encoded()).devices)
    }
}

/// Two devices taking turns must come to rest (2.72): once both have synced, neither keeps
/// rewriting the iCloud file, and both hold the Channels in the same order.
final class SyncSettlesTests: XCTestCase {
    /// Three days ago, not a fixed date: a removal is only remembered for 90 days, counted
    /// from the real clock, so a fixed date would make these fail once it's that far behind.
    private let day = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate - 3 * 24 * 3600).rounded())
    private func t(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }

    private let jazz = Fixture.playlist("jm", "Jazz Mix", genre: .jazz, favorite: true)
    private let kexp = Fixture.station("s24861", "KEXP", favorite: true)
    private let news = Fixture.station("s1111", "Morning News")

    /// A device: what it holds, and how many times it has saved to iCloud.
    private struct Device {
        var name: String
        var library: SyncSnapshot
        var id: String?
        var writes = 0
    }

    /// One turn: the device syncs with iCloud's copy, saves if it must, and takes the result.
    private func sync(_ device: inout Device, with cloud: inout SyncFile?, at now: Date) {
        let mine = SyncFile(savedAt: now, savedBy: device.name, library: device.library, settings: [:],
                            household: "Sonos_home", playLog: [], weatherLog: [],
                            devices: device.id.map { [$0: now] })
        let decided = SyncFile.reconcile(mine: mine, remote: cloud, firstSync: false, now: now)
        if decided.write { cloud = decided.file; device.writes += 1 }
        device.library = decided.file.library
    }

    func testTheSameChannelsInADifferentOrderSettleAfterOneRoundEach() {
        let dates = [jazz.id: t(1), kexp.id: t(2), news.id: t(3)]
        var phone = Device(name: "iPhone", library: SyncSnapshot(listens: [jazz, kexp, news], modified: dates))
        var pad = Device(name: "iPad", library: SyncSnapshot(listens: [news, jazz, kexp], modified: dates))
        var cloud: SyncFile?

        sync(&phone, with: &cloud, at: t(10))     // the first save: iCloud takes the phone's order
        sync(&pad, with: &cloud, at: t(11))
        XCTAssertEqual(pad.writes, 0, "a different order alone is no reason to save")
        XCTAssertEqual(pad.library.listens.map(\.title), ["Jazz Mix", "KEXP", "Morning News"], "the iPad takes iCloud's order")

        for hour in stride(from: 12.0, to: 20.0, by: 2.0) {
            sync(&phone, with: &cloud, at: t(hour))
            sync(&pad, with: &cloud, at: t(hour + 1))
        }
        XCTAssertEqual(phone.writes, 1)
        XCTAssertEqual(pad.writes, 0)
        XCTAssertEqual(phone.library.listens, pad.library.listens)
    }

    func testWithTheDeviceListEachDeviceSavesOnceThenStops() {
        let dates = [jazz.id: t(1), kexp.id: t(2)]
        var phone = Device(name: "iPhone", library: SyncSnapshot(listens: [jazz, kexp], modified: dates), id: "phone")
        var pad = Device(name: "iPad", library: SyncSnapshot(listens: [kexp, jazz], modified: dates), id: "pad")
        var cloud: SyncFile?

        for hour in stride(from: 10.0, to: 20.0, by: 2.0) {
            sync(&phone, with: &cloud, at: t(hour))
            sync(&pad, with: &cloud, at: t(hour + 1))
        }
        XCTAssertEqual(phone.writes, 1, "its first save")
        XCTAssertEqual(pad.writes, 1, "only to add itself to the device list")
        XCTAssertEqual(phone.library.listens, pad.library.listens)
        XCTAssertEqual(Set(cloud?.devices?.keys.map { $0 } ?? []), ["phone", "pad"])
    }

    func testAChannelOnlyOneDeviceHasGoesAtTheEndAndThenBothAgree() {
        var phone = Device(name: "iPhone", library: SyncSnapshot(listens: [jazz, kexp], modified: [jazz.id: t(1), kexp.id: t(2)]))
        var pad = Device(name: "iPad", library: SyncSnapshot(listens: [news, kexp, jazz],
                                                              modified: [news.id: t(3), kexp.id: t(2), jazz.id: t(1)]))
        var cloud: SyncFile?

        sync(&phone, with: &cloud, at: t(10))
        sync(&pad, with: &cloud, at: t(11))
        XCTAssertEqual(pad.writes, 1, "it has a Channel iCloud lacks")
        XCTAssertEqual(pad.library.listens.map(\.title), ["Jazz Mix", "KEXP", "Morning News"])
        for hour in stride(from: 12.0, to: 18.0, by: 2.0) {
            sync(&phone, with: &cloud, at: t(hour))
            sync(&pad, with: &cloud, at: t(hour + 1))
        }
        XCTAssertEqual(phone.writes, 1)
        XCTAssertEqual(pad.writes, 1)
        XCTAssertEqual(phone.library.listens, pad.library.listens)
    }

    /// A Channel whose link changed on one device: there the old one is removed and a new one
    /// added, so the two devices' lists differ in both content and order.
    func testAChannelWhoseLinkChangedOnOneDeviceSettles() {
        let oldJazz = Fixture.playlist("old", "Jazz Mix", genre: .jazz, favorite: true)
        let newJazz = Fixture.playlist("new", "Jazz Mix", genre: .jazz, favorite: true)
        var phone = Device(name: "iPhone", library: SyncSnapshot(listens: [oldJazz, kexp, news],
                                                                  modified: [oldJazz.id: t(1), kexp.id: t(2), news.id: t(3)]))
        var pad = Device(name: "iPad", library: SyncSnapshot(listens: [newJazz, kexp, news],
                                                              modified: [newJazz.id: t(5), kexp.id: t(2), news.id: t(3)],
                                                              removed: [oldJazz.id: t(5)]))
        var cloud: SyncFile?

        for hour in stride(from: 10.0, to: 20.0, by: 2.0) {
            sync(&phone, with: &cloud, at: t(hour))
            sync(&pad, with: &cloud, at: t(hour + 1))
        }
        XCTAssertEqual(phone.writes, 1)
        XCTAssertEqual(pad.writes, 1, "once, to bring the changed link")
        XCTAssertEqual(phone.library.listens, pad.library.listens)
        XCTAssertEqual(phone.library.listens.map(\.id), [kexp.id, news.id, newJazz.id])
    }

    func testOrderAloneIsNotADifference() {
        let dates = [jazz.id: t(1), kexp.id: t(2)]
        let a = SyncSnapshot(listens: [jazz, kexp], modified: dates)
        let b = SyncSnapshot(listens: [kexp, jazz], modified: dates)
        XCTAssertTrue(SyncFile.sameChannels(a, b))
        XCTAssertNotEqual(a, b, "still different to ==, which is how a device knows to take iCloud's order")
        var changed = b
        changed.listens[0].isFavorite = false
        XCTAssertFalse(SyncFile.sameChannels(a, changed))
        XCTAssertFalse(SyncFile.sameChannels(a, SyncSnapshot(listens: [jazz], modified: dates)))
    }
}

/// Presets in the sync file (2.73): combined only on a device's first sync, and never a reason
/// for two devices to keep saving.
final class SyncPresetsTests: XCTestCase {
    private let day = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate - 3 * 24 * 3600).rounded())
    private func t(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }

    private let upstairs = GroupPreset(name: "Upstairs", rooms: ["Bedroom", "Office"], volumes: ["Bedroom": 25, "Office": 30])
    private let downstairs = GroupPreset(name: "Downstairs", rooms: ["Kitchen", "Den"], volumes: ["Kitchen": 40, "Den": 35])

    private func setting(_ presets: [GroupPreset], _ modified: Date, sortedKeys: Bool = false) -> SyncedSetting {
        let encoder = JSONEncoder()
        if sortedKeys { encoder.outputFormatting = [.sortedKeys] }
        return SyncedSetting(value: SyncedSettings.encode(try? encoder.encode(presets)), modified: modified)
    }

    private func file(_ presets: SyncedSetting, by device: String, at now: Date) -> SyncFile {
        SyncFile(savedAt: now, savedBy: device, library: SyncSnapshot(), settings: [SyncedSettings.presetsName: presets],
                 household: "Sonos_home", playLog: [], weatherLog: [])
    }

    private func names(_ file: SyncFile) -> [String] {
        file.settings[SyncedSettings.presetsName].flatMap(SyncedSettings.presets(in:))?.map(\.name) ?? []
    }

    /// The first device's file carries never-dated presets until they're edited.
    private var firstFile: SyncFile { file(setting([upstairs, downstairs], .distantPast), by: "iPhone", at: t(1)) }

    func testADeletedPresetStaysDeleted() {
        let mine = file(setting([upstairs], t(5)), by: "iPhone", at: t(5))
        let decided = SyncFile.reconcile(mine: mine, remote: firstFile, firstSync: false, now: t(5))
        XCTAssertTrue(decided.write)
        XCTAssertEqual(names(decided.file), ["Upstairs"])
    }

    func testARenamedPresetLeavesOnePreset() {
        var renamed = downstairs
        renamed.name = "Ground Floor"
        let mine = file(setting([upstairs, renamed], t(5)), by: "iPhone", at: t(5))
        let decided = SyncFile.reconcile(mine: mine, remote: firstFile, firstSync: false, now: t(5))
        XCTAssertEqual(names(decided.file), ["Upstairs", "Ground Floor"])
    }

    func testAFirstSyncAddsOnlyThePresetsICloudLacksAndTheSharedOneWinsAName() {
        var myUpstairs = upstairs
        myUpstairs.id = UUID()
        myUpstairs.rooms = ["Bedroom"]
        let porch = GroupPreset(name: "Porch", rooms: ["Porch"])
        let mine = file(setting([myUpstairs, porch], .distantPast), by: "iPad", at: t(5))
        let decided = SyncFile.reconcile(mine: mine, remote: firstFile, firstSync: true, now: t(5))
        let presets = decided.file.settings[SyncedSettings.presetsName].flatMap(SyncedSettings.presets(in:)) ?? []
        XCTAssertEqual(presets.map(\.name), ["Upstairs", "Downstairs", "Porch"])
        XCTAssertEqual(presets.first?.rooms, ["Bedroom", "Office"], "the shared Upstairs wins")
        XCTAssertEqual(decided.file.settings[SyncedSettings.presetsName]?.modified, t(5))
        XCTAssertTrue(decided.write)
    }

    func testAFirstSyncWithNothingToAddLeavesICloudsPresetsUntouched() {
        // The same presets, saved by another device with its keys in another order.
        let mine = file(setting([upstairs, downstairs], .distantPast, sortedKeys: true), by: "iPad", at: t(5))
        // One copy of iCloud's file: encoding the same presets twice can order their keys
        // differently, so a second copy isn't byte for byte the file iCloud holds.
        let remote = firstFile
        let decided = SyncFile.reconcile(mine: mine, remote: remote, firstSync: true, now: t(5))
        XCTAssertFalse(decided.write)
        XCTAssertEqual(decided.file.settings, remote.settings)
    }

    func testTwoDevicesWithTheSamePresetsStopSavingAfterOneRoundEach() {
        var cloud: SyncFile?
        var writes = ["iPhone": 0, "iPad": 0]
        var settings = ["iPhone": setting([upstairs, downstairs], .distantPast),
                        "iPad": setting([upstairs, downstairs], .distantPast, sortedKeys: true)]
        var synced: Set<String> = []
        for round in 0..<4 {
            for device in ["iPhone", "iPad"] {
                let now = t(10 + Double(round))
                let decided = SyncFile.reconcile(mine: file(settings[device]!, by: device, at: now), remote: cloud,
                                                 firstSync: !synced.contains(device), now: now)
                if decided.write { cloud = decided.file; writes[device, default: 0] += 1 }
                // What apply does: the device takes the merged setting as its own.
                settings[device] = decided.file.settings[SyncedSettings.presetsName]
                synced.insert(device)
            }
        }
        XCTAssertEqual(writes["iPhone"], 1, "the first save")
        XCTAssertEqual(writes["iPad"], 0)
        XCTAssertEqual(settings["iPhone"], settings["iPad"])
    }
}
