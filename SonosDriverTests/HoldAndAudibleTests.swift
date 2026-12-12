import XCTest
@testable import SonosDriver

/// The Home Screen widget's memory: a press shows its result at once and holds it for 8 seconds.
final class WidgetCacheTests: XCTestCase {
    private var scratch: UserDefaults!
    private let suite = "WidgetCacheTests"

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

    private let host = "192.168.4.54"
    private func shown(playing: Bool = true) -> WidgetNowPlaying {
        WidgetNowPlaying(host: host, room: "Office", title: "KEXP", isPlaying: playing, isQueue: true,
                         playMode: "NORMAL", volume: 30, isMuted: false)
    }
    private func remember(_ np: WidgetNowPlaying) {
        WidgetCache.setHost(np.host, forRoom: nil)
        WidgetCache.save(np)
    }

    func testPressShowsItsResultAndHoldsForEightSeconds() {
        remember(shown(playing: true))
        let now = Date()
        let before = WidgetCache.recordPress(.playPause, host: host, now: now)
        XCTAssertEqual(before?.isPlaying, true, "returns what the icon showed")
        let held = WidgetCache.held(forRoom: nil, now: now.addingTimeInterval(1))
        XCTAssertEqual(held?.state.isPlaying, false, "shows paused right away")
        XCTAssertEqual(held?.until, now.addingTimeInterval(8))
        XCTAssertNil(WidgetCache.held(forRoom: nil, now: now.addingTimeInterval(8.1)), "after 8 s, read the speakers again")
    }

    func testRepeatMuteAndVolumeArePredicted() {
        remember(shown())
        WidgetCache.recordPress(.toggleRepeat, host: host)
        XCTAssertEqual(WidgetCache.held(forRoom: nil)?.state.isRepeating, true)
        WidgetCache.recordPress(.toggleMute, host: host)
        XCTAssertEqual(WidgetCache.held(forRoom: nil)?.state.isMuted, true)
        XCTAssertEqual(WidgetCache.held(forRoom: nil)?.state.isRepeating, true, "presses build on each other")
        WidgetCache.recordPress(.volumeUp, host: host)
        XCTAssertEqual(WidgetCache.held(forRoom: nil)?.state.volume, 35)
    }

    func testSkipsAndRefreshClearTheHold() {
        remember(shown())
        WidgetCache.recordPress(.playPause, host: host)
        XCTAssertNotNil(WidgetCache.held(forRoom: nil))
        WidgetCache.recordPress(.nextTrack, host: host)
        XCTAssertNil(WidgetCache.held(forRoom: nil), "a skip can't be predicted, so re-read the speakers")
        WidgetCache.recordPress(.toggleMute, host: host)
        WidgetCache.recordPress(.refresh, host: host)
        XCTAssertNil(WidgetCache.held(forRoom: nil))
    }

    func testNothingRememberedMeansNoHold() {
        XCTAssertNil(WidgetCache.recordPress(.playPause, host: host))
        XCTAssertNil(WidgetCache.held(forRoom: nil))
    }

    func testProblemsAreNotRemembered() {
        WidgetCache.setHost(host, forRoom: nil)
        WidgetCache.save(WidgetNowPlaying(host: host, problem: "Couldn't reach Sonos"))
        XCTAssertNil(WidgetCache.load(host: host))
    }

    func testEachPinnedRoomRemembersItsOwnSpeaker() {
        WidgetCache.setHost("10.0.0.1", forRoom: "Kitchen")
        WidgetCache.setHost("10.0.0.2", forRoom: nil)
        XCTAssertEqual(WidgetCache.host(forRoom: "Kitchen"), "10.0.0.1")
        XCTAssertEqual(WidgetCache.host(forRoom: nil), "10.0.0.2")
    }
}

/// Lock Screen buttons: the pressed look stays during the hold, and play/pause acts on the icon.
final class LockScreenHoldTests: XCTestCase {
    func testHoldLastsUntilItsTime() {
        let now = Date()
        XCTAssertFalse(AppModel.isHeld(nil, now: now))
        XCTAssertTrue(AppModel.isHeld(now.addingTimeInterval(8), now: now))
        XCTAssertFalse(AppModel.isHeld(now.addingTimeInterval(-0.1), now: now), "over")
    }

    func testPlayPauseActsOnWhatTheIconShowed() {
        var shown = NowPlaying()
        shown.title = "KEXP"
        shown.state = .playing
        var speaker = shown
        speaker.state = .paused   // the speaker hasn't caught up, or differs
        let predicted = AppModel.optimistic(shown, after: .playPause)
        XCTAssertEqual(AppModel.commandBase(shown: shown, predicted: predicted, current: speaker).isPlaying, true,
                       "icon showed playing, so the press pauses")
    }

    func testUnpredictablePressesUseTheSpeakersState() {
        var shown = NowPlaying()
        shown.volume = 10
        var speaker = NowPlaying()
        speaker.volume = 40
        XCTAssertEqual(AppModel.commandBase(shown: shown, predicted: nil, current: speaker).volume, 40)
    }
}

/// Audible books seen playing are added once, never after you remove them, and go in Audiobooks.
final class AudibleAutoAddTests: SandboxedTestCase {
    private let bookURI = "x-rincon-cpcontainer:101340c8reftitle%3aB004G7VN04_com?sid=239&flags=16584&sn=13"
    private var book: Listen { Listen(title: "Guns, Germs, and Steel", uri: bookURI, metadata: "", artURL: nil) }

    func testANewBookIsWanted() {
        XCTAssertTrue(LibraryStore().wantsAudibleBook(bookURI))
    }

    func testOnlyBooksAreWanted() {
        XCTAssertFalse(LibraryStore().wantsAudibleBook("x-rincon-cpcontainer:1006004cabc?sid=284&flags=76&sn=32"))
        XCTAssertFalse(LibraryStore().wantsAudibleBook("x-sonosapi-hls-static:refchapter%3aB004G7VN04_1?sid=239&flags=24616&sn=13"))
    }

    func testABookAlreadyHereIsNotAddedAgain() {
        var store = LibraryStore()
        store.upsert(book, favorite: true, fromSonos: false)
        XCTAssertFalse(store.wantsAudibleBook(bookURI))
        store.upsert(book, favorite: true, fromSonos: false)
        XCTAssertEqual(store.listens.count, 1)
    }

    func testARemovedBookStaysRemoved() {
        var store = LibraryStore()
        store.upsert(book, favorite: true, fromSonos: false)
        store.remove(store.listens[0])
        XCTAssertFalse(store.wantsAudibleBook(bookURI), "playing it again doesn't bring it back")
        XCTAssertFalse(LibraryStore().wantsAudibleBook(bookURI), "even after relaunch")
    }

    func testBooksGoInAudiobooksAsFavorites() {
        var store = LibraryStore()
        store.upsert(book, favorite: true, fromSonos: false)
        XCTAssertEqual(store.listens.first?.effectiveGenre, .audiobooks)
        XCTAssertEqual(store.listens.first?.isFavorite, true)
    }
}

/// Grouping presets: saving, renaming, deleting, who leads, and the join volume cap.
final class GroupPresetTests: XCTestCase {
    private var saved: Data?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.data(forKey: GroupPresets.key)
        UserDefaults.standard.removeObject(forKey: GroupPresets.key)
    }

    override func tearDown() {
        UserDefaults.standard.set(saved, forKey: GroupPresets.key)
        super.tearDown()
    }

    func testSaveRenameDelete() {
        let downstairs = GroupPresets.save(name: " Downstairs ", rooms: ["Kitchen", "Living Room", "Kitchen"])
        XCTAssertEqual(downstairs?.name, "Downstairs", "trimmed")
        XCTAssertEqual(downstairs?.rooms, ["Kitchen", "Living Room"], "no repeats, order kept")
        GroupPresets.save(name: "Whole house", rooms: ["Kitchen", "Office", "Bedroom"])
        XCTAssertEqual(GroupPresets.all.map(\.name), ["Downstairs", "Whole house"])

        GroupPresets.rename(downstairs!.id, to: "Main floor")
        XCTAssertEqual(GroupPresets.all.first?.name, "Main floor")
        XCTAssertEqual(GroupPresets.all.first?.rooms, ["Kitchen", "Living Room"], "rename keeps the rooms")

        GroupPresets.delete(downstairs!.id)
        XCTAssertEqual(GroupPresets.all.map(\.name), ["Whole house"])
    }

    func testSavingTheSameNameReplacesTheRooms() {
        GroupPresets.save(name: "Downstairs", rooms: ["Kitchen"])
        GroupPresets.save(name: "downstairs", rooms: ["Kitchen", "Den"])
        XCTAssertEqual(GroupPresets.all.count, 1)
        XCTAssertEqual(GroupPresets.all.first?.rooms, ["Kitchen", "Den"])
    }

    func testEmptyNameOrNoRoomsIsNotSaved() {
        XCTAssertNil(GroupPresets.save(name: "  ", rooms: ["Kitchen"]))
        XCTAssertNil(GroupPresets.save(name: "Nothing", rooms: []))
        XCTAssertTrue(GroupPresets.all.isEmpty)
    }

    func testThePlayingGroupKeepsItsMusic() {
        let rooms = ["Kitchen", "Office", "Den"]
        XCTAssertEqual(GroupPresets.leader(for: rooms, playingGroup: ["Office", "Bedroom"], playingLeader: "Office"), "Office",
                       "the playing leader stays leader")
        XCTAssertEqual(GroupPresets.leader(for: rooms, playingGroup: ["Bedroom", "Den"], playingLeader: "Bedroom"), "Den",
                       "a preset room already playing takes over")
        XCTAssertEqual(GroupPresets.leader(for: rooms, playingGroup: ["Bedroom"], playingLeader: "Bedroom"), "Kitchen")
        XCTAssertEqual(GroupPresets.leader(for: rooms, playingGroup: nil, playingLeader: nil), "Kitchen", "nothing playing")
    }

    func testAGroupMatchingAPresetGoesByItsName() {
        let presets = [GroupPreset(name: "Downstairs", rooms: ["Kitchen", "Living Room", "Den"]),
                       GroupPreset(name: "Upstairs", rooms: ["Office", "Bedroom"])]
        XCTAssertEqual(GroupPresets.preset(matching: ["Den", "Kitchen", "Living Room"], in: presets)?.name, "Downstairs",
                       "order doesn't matter")
        XCTAssertNil(GroupPresets.preset(matching: ["Kitchen", "Den"], in: presets), "a room short isn't a match")
        XCTAssertNil(GroupPresets.preset(matching: ["Office", "Bedroom", "Den"], in: presets), "a room extra isn't either")
    }

    func testJoinVolumeCap() {
        XCTAssertEqual(GroupPresets.cappedVolume(current: 70, cap: 40), 40)
        XCTAssertNil(GroupPresets.cappedVolume(current: 25, cap: 40), "quieter speakers are left alone")
        XCTAssertNil(GroupPresets.cappedVolume(current: 90, cap: 0), "0 means no limit")
    }
}
