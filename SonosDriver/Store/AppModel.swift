import Foundation
import Network
import SwiftUI
import UIKit
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
    /// The app's one model. Live Activity buttons reach it here, even when iOS starts the app
    /// in the background without showing any screen.
    static let shared = AppModel()

    enum ConnectionState: Equatable {
        case searching
        case connected
        case failed(String)
        /// On cellular, or no network at all: the speakers are only on your home Wi‑Fi.
        case notOnWiFi
        /// iOS is blocking the app from the speakers: Local Network is off for it in Settings.
        case localNetworkDenied
    }

    @Published var connection: ConnectionState = .searching
    @Published var groups: [SonosGroup] = []
    @Published var nowPlaying = NowPlaying()
    @Published var library = LibraryStore() {
        didSet {
            libraryVersion &+= 1              // the playing Channel is worked out afresh (2.74)
            ICloudSync.shared.requestSync()   // any Channel, genre or play change
            scheduleWidgetSync()              // and the widgets' suggestions follow the library (2.53)
        }
    }

    /// Re-sends the suggestions to the widgets a moment after the library changes, however it
    /// changed: an iCloud merge, an import from Sonos Favorites, a play. Before 2.53 that only
    /// happened on launch and when the app came forward or left, so after Reset App the widgets
    /// sat on Other Rooms even once the Channels were back (Dean).
    private var widgetSyncTask: Task<Void, Never>?
    private func scheduleWidgetSync() {
        guard !AppInfo.isRunningTests else { return }
        widgetSyncTask?.cancel()
        widgetSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))   // a burst of changes is sent once
            guard !Task.isCancelled else { return }
            self?.syncWidgetSuggestions()
            self?.updateSiriNames()   // and Siri hears new genres and favorites (2.99)
        }
    }

    /// At least one TuneIn Channel is in this system's library. Dean (2.87): "In the + menu,
    /// hide 'find a tunein channel' until they have imported at least one tunein channel."
    /// Remembered until the library changes (2.88): the + menu asks on every redraw.
    var libraryHasTuneIn: Bool {
        if let memo = tuneInMemo, memo.library == libraryVersion { return memo.has }
        let has = library.listens.contains { TuneInPresence.isTuneIn($0.uri) }
        tuneInMemo = (libraryVersion, has)
        return has
    }
    private var tuneInMemo: (library: Int, has: Bool)?

    /// What the app shows and steps through: the library minus sources turned off in Settings.
    /// Remembered until the library or either turned-off set changes (2.81): the player bar
    /// and the poll ask on every redraw.
    var visibleLibrary: LibraryStore {
        let key = VisibleKey(library: libraryVersion, disabledSources: LibraryStore.disabledSources,
                             disabledGenres: LibraryStore.disabledGenres)
        if let memo = visibleMemo, memo.key == key { return memo.library }
        let visible = library.enabledOnly(disabled: key.disabledSources, disabledGenres: key.disabledGenres)
        visibleMemo = (key, visible)
        return visible
    }
    private struct VisibleKey: Equatable {
        var library: Int
        var disabledSources: Set<String>
        var disabledGenres: Set<Genre>
    }
    private var visibleMemo: (key: VisibleKey, library: LibraryStore)?

    // MARK: Home screen sections (2.81)

    /// What the home screen's sections depend on. The values themselves, apart from the library
    /// (a version number): there is then no version anyone can forget to bump.
    private struct HomeKey: Equatable {
        var library: Int
        var sources: Set<SourceFilter>
        var kinds: Set<KindFilter>
        var genres: Set<Genre>
        var disabledSources: Set<String>
        var disabledGenres: Set<Genre>
        var genreOrder: [Genre]
        var sourceOrder: [SourceFilter]
        var shuffleSeed: UInt64?
        /// Suggested depends on the time of day; five minutes is fine-grained enough for it.
        var timeSlot: Int
    }
    private var homeMemo: (key: HomeKey, sections: HomeSections)?
    /// How many times the home screen's sections were worked out. For tests.
    private(set) var homeSectionBuilds = 0

    /// The home screen's sections for the picked source (the screen passes its own value) and
    /// the genre filter. Worked out once per change, not once per redraw. Not published.
    func homeSections(source: SourceFilter, kind: KindFilter = .all, shuffleSeed: UInt64?, now: Date = Date()) -> HomeSections {
        homeSections(sources: [source], kinds: [kind], shuffleSeed: shuffleSeed, now: now)
    }

    /// The same with several picks per row (Dean, Dec 14); empty means All.
    func homeSections(sources: Set<SourceFilter>, kinds: Set<KindFilter>, shuffleSeed: UInt64?, now: Date = Date()) -> HomeSections {
        let sources = sources.subtracting([.all]), kinds = kinds.subtracting([.all])
        let key = HomeKey(library: libraryVersion, sources: sources, kinds: kinds, genres: genreFilters,
                          disabledSources: LibraryStore.disabledSources, disabledGenres: LibraryStore.disabledGenres,
                          genreOrder: LibraryStore.genreOrder, sourceOrder: LibraryStore.sourceOrder,
                          shuffleSeed: shuffleSeed, timeSlot: Int(now.timeIntervalSince1970 / 300))
        if let memo = homeMemo, memo.key == key { return memo.sections }
        homeSectionBuilds += 1
        let sections = HomeSections.build(library: library, sources: sources, kinds: kinds, genres: genreFilters, shuffleSeed: shuffleSeed,
                                          now: now, disabledSources: key.disabledSources, disabledGenres: key.disabledGenres)
        homeMemo = (key, sections)
        return sections
    }

    func isSourceEnabled(_ service: String) -> Bool { !LibraryStore.disabledSources.contains(service) }

    /// Turns a source on or off (Settings › Sources). Off hides its channels everywhere; nothing is deleted.
    func setSource(_ service: String, enabled: Bool) {
        objectWillChange.send()
        defer { ICloudSync.shared.requestSync() }
        if enabled { LibraryStore.disabledSources.remove(service) }
        else {
            LibraryStore.disabledSources.insert(service)
            // Don't leave the home screen filtered to a source that's now hidden.
            var picked = FilterPick.decode(UserDefaults.standard.string(forKey: "sourceFilter") ?? "")
            if picked.remove(service) != nil {
                UserDefaults.standard.set(picked.isEmpty ? SourceFilter.all.rawValue : FilterPick.encode(picked), forKey: "sourceFilter")
            }
        }
    }

    func isGenreEnabled(_ genre: Genre) -> Bool { !LibraryStore.disabledGenres.contains(genre) }

    /// Turns a genre on or off (Settings › Genres). Off hides its channels everywhere; nothing is deleted.
    func setGenre(_ genre: Genre, enabled: Bool) {
        objectWillChange.send()
        defer { ICloudSync.shared.requestSync() }
        if enabled { LibraryStore.disabledGenres.remove(genre) }
        else {
            LibraryStore.disabledGenres.insert(genre)
            if genreFilters.contains(genre) { genreFilters.remove(genre) }   // empty is back to all genres
        }
    }
    @Published var lastError: String?
    /// A short message for the home screen's toast, from work the model did on its own.
    @Published var toastMessage: String?

    private static let defaults = UserDefaults.standard
    // Both are kept per Sonos system (see Household).
    @Published var selectedRoomName = UserDefaults.standard.string(forKey: Household.key("selectedRoomName")) ?? "" {
        didSet { Self.defaults.set(selectedRoomName, forKey: Household.key("selectedRoomName")) }
    }
    private var lastKnownHost: String {
        get { Self.defaults.string(forKey: Household.key("lastKnownHost")) ?? "" }
        set { Self.defaults.set(newValue, forKey: Household.key("lastKnownHost")) }
    }

    private var pollTask: Task<Void, Never>?
    private var volumeTask: Task<Void, Never>?
    private var pendingVolumeUntil = Date.distantPast

    /// The room the user is controlling. Remembered by room name, since group IDs change when regrouping.
    var selectedGroup: SonosGroup? {
        groups.first { $0.members.contains { $0.name == selectedRoomName } } ?? groups.first
    }

    var anyHost: String? { groups.first?.coordinator.host }

    // MARK: Connecting

    func connect() async {
        startWatchingNetwork()
        connection = .searching
        Self.defaults.removeObject(forKey: "manualHost") // old manual-IP setting, no longer used
        if networkKnown && !onWiFi { connection = .notOnWiFi; return }
        let saved = [lastKnownHost].filter { !$0.isEmpty }
        for host in saved {
            if await tryConnect(host) { return }
        }
        let search = await SonosDiscovery.search()
        for host in search.hosts where !saved.contains(host) {
            if await tryConnect(host) { return }
        }
        if search.localNetworkDenied { connection = .localNetworkDenied; return }
        if networkKnown && !onWiFi { connection = .notOnWiFi; return }
        connection = .failed(Messages.text(.noSonosBody))
    }

    // MARK: Network (error states)

    /// Whether this iPhone is on Wi‑Fi (or wired). Unknown until the first network report.
    @Published private(set) var onWiFi = true
    private var networkKnown = false
    private var pathMonitor: NWPathMonitor?

    /// Watches the network: leaving Wi‑Fi shows "not on Wi‑Fi"; coming back reconnects by itself.
    private func startWatchingNetwork() {
        guard pathMonitor == nil, !AppInfo.isRunningTests else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let wifi = path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            Task { @MainActor in AppModel.shared.networkChanged(onWiFi: wifi) }
        }
        monitor.start(queue: DispatchQueue(label: "network.monitor"))
        pathMonitor = monitor
    }

    private func networkChanged(onWiFi wifi: Bool) {
        let first = !networkKnown
        networkKnown = true
        guard wifi != onWiFi || first else { return }
        onWiFi = wifi
        if !wifi {
            if connection == .connected || connection == .searching {
                stopPolling()
                connection = .notOnWiFi
            }
        } else if !first, connection != .connected, connection != .searching {
            Task { await connect() }   // back on Wi‑Fi: try again by itself
        }
    }

    /// Speakers that stopped answering: "Can't reach Upstairs" above the controls.
    @Published var unreachableRoom: String?
    private var missedPolls = 0

    /// Notes a poll or command that got no answer. Three in a row shows the banner.
    private func noteUnreachable(_ group: SonosGroup, immediately: Bool = false) {
        missedPolls = immediately ? max(missedPolls, 3) : missedPolls + 1
        if missedPolls >= 3 { unreachableRoom = name(of: group) }
    }

    private func noteReachable() {
        if Date() < previewBannerUntil { return }   // a preview stays up until Retry or 15 s
        missedPolls = 0
        if unreachableRoom != nil { unreachableRoom = nil }
    }

    // MARK: Previewing the error screens (Settings › Diagnostics)

    enum ErrorPreview: String, CaseIterable, Identifiable {
        case offWiFi = "Not on Home Wi‑Fi"
        case localNetwork = "Local Network Off"
        case unreachable = "Can't Reach Banner"
        case regrouped = "Room Regrouped Note"
        case signIn = "Expired Sign‑In Alert"
        case playError = "Plain‑English Error"
        case iCloudFull = "iCloud Storage Is Full"
        var id: String { rawValue }
    }

    private var previewBannerUntil = Date.distantPast

    /// Shows one error state with made‑up details, so it can be seen without breaking anything.
    /// Each goes away the normal way: Try Again, Retry, OK or Cancel.
    func preview(_ kind: ErrorPreview) {
        let room = selectedGroup.map(name(of:)) ?? "Upstairs"
        switch kind {
        case .offWiFi:
            stopPolling()
            connection = .notOnWiFi
        case .localNetwork:
            stopPolling()
            connection = .localNetworkDenied
        case .unreachable:
            previewBannerUntil = Date().addingTimeInterval(15)
            unreachableRoom = room
        case .regrouped:
            let other = groups.first { $0.id != selectedGroup?.id }.map(name(of:)) ?? "Living Room + 2"
            toastMessage = Messages.text(.noteRegrouped, room: selectedRoomName.isEmpty ? "Upstairs" : selectedRoomName, group: other)
        case .signIn:
            signInNeeded = library.listens.first { $0.service == "YouTube Music" } ?? library.listens.first
                ?? Listen(title: "Soul Jazz", uri: "x-rincon-cpcontainer:1006004cpreview?sid=284&flags=76&sn=32", metadata: "", artURL: nil)
        case .playError:
            lastError = SonosProblems.plainEnglish(SonosError.badResponse(500, "<errorCode>701</errorCode>"))
        case .iCloudFull:
            // The real popup (ContentView), without touching the once-a-day record (Dean, 2.59).
            ICloudSync.shared.showFullWarning = true
        }
    }

    /// The banner's Retry: look for the speakers again.
    func retryReach() async {
        previewBannerUntil = .distantPast
        await refreshGroups()
        await refreshNowPlaying()
        if unreachableRoom != nil { await connect() }
    }

    /// Groups this app just changed itself (presets, Rooms) don't get the "now part of" note.
    private var ownRegroupUntil = Date.distantPast
    func noteOwnRegroup() { ownRegroupUntil = Date().addingTimeInterval(20) }

    /// A music service whose sign‑in on Sonos expired (alert with Open Sonos App).
    @Published var signInNeeded: Listen?
    /// The last error's technical details, for Settings › Diagnostics.
    @Published var lastErrorDetail = ""

    private func tryConnect(_ host: String) async -> Bool {
        guard let found = try? await SonosController.fetchGroups(via: host), !found.isEmpty else { return false }
        // Which Sonos system is this? A different one from last time swaps in its own Channels,
        // presets and settings before anything else is touched. If the speaker won't say, carry on as we were.
        if let id = await SonosController.householdID(via: host) {
            systemName = id
            if Household.adopt(id) { loadCurrentHousehold() }
            loadLogsIfSystemChanged()
            // This system's own file (each system has one). At once: on a first launch the
            // library is waiting on it.
            ICloudSync.shared.requestSync(after: .milliseconds(100))
        }
        groups = found
        lastKnownHost = host
        if !AppInfo.isRunningTests { updateSiriNames() }   // speaker names for Siri (2.99)
        if selectedRoomName.isEmpty || selectedGroup?.members.contains(where: { $0.name == selectedRoomName }) != true {
            selectedRoomName = found.first?.coordinator.name ?? ""
        }
        await followTheMusicAtStart(found)
        connection = .connected
        startPolling()
        Task { await lookUpStationsOnTuneIn() }
        return true
    }

    // MARK: Start on the room that's playing (Dean, 2.49)

    /// Done once per launch, the first time the speakers answer.
    private var choseStartRoom = false

    /// When the app starts and exactly one group or speaker is playing, the app starts on it.
    /// With several playing, or none, it stays on the room you used last: there's no telling
    /// which one you mean. Only when the app is opened on screen; a Lock Screen or widget
    /// button can also launch it (unseen), and those must keep acting on their own room.
    private func followTheMusicAtStart(_ found: [SonosGroup]) async {
        guard !choseStartRoom, !AppInfo.isRunningTests, UIApplication.shared.applicationState != .background else { return }
        choseStartRoom = true
        await followTheMusic(found)
    }

    /// The same when you come back to the app from somewhere else (2.50): for most people that
    /// is "starting the app", since iOS keeps it in memory for days.
    func followTheMusicOnReturn() async {
        guard !AppInfo.isRunningTests, connection == .connected, wasInBackground else { return }
        wasInBackground = false
        await refreshGroups()
        await followTheMusic(groups)
    }

    /// Set when the app leaves the screen, so only a real return counts (not a glance at
    /// Control Center, which never sends the app to the background).
    var wasInBackground = false

    /// What the last look found, for Settings › Diagnostics.
    private(set) var startRoomNote = "Not checked yet"

    private func followTheMusic(_ found: [SonosGroup]) async {
        guard found.count > 1 else { startRoomNote = "One group only"; return }
        let playing = await playingRooms(found)
        let current = selectedGroup?.coordinator.name
        let room = Self.startRoom(playing: playing, current: current)
        startRoomNote = "Playing: \(playing.isEmpty ? "none" : playing.sorted().joined(separator: ", ")). Was on \(current ?? "none"). "
            + (room.map { "Switched to \($0)." } ?? "Stayed.")
        if let room { selectRoom(named: room) }
    }

    /// The leaders of the groups that are really playing, asked all at once.
    func playingRooms(_ found: [SonosGroup]) async -> [String] {
        await withTaskGroup(of: String?.self) { tasks -> [String] in
            for group in found {
                let host = group.coordinator.host, name = group.coordinator.name
                tasks.addTask {
                    let client = SOAPClient(host: host), args = [("InstanceID", "0")]
                    let state = (try? await client.call(.avTransport, "GetTransportInfo", args))?["CurrentTransportState"] ?? ""
                    guard state == "PLAYING" else { return nil }
                    let source = (try? await client.call(.avTransport, "GetPositionInfo", args))?["TrackURI"] ?? ""
                    return AppModel.countsAsPlaying(state: state, trackURI: source) ? name : nil
                }
            }
            var names: [String] = []
            for await name in tasks { if let name { names.append(name) } }
            return names
        }
    }

    /// Whether a group counts as playing music for the start-up pick.
    /// PLAYING only: TRANSITIONING can be a stream that's stuck. And not a soundbar on its TV
    /// input, which says PLAYING all day whether or not the TV is on (2.51).
    nonisolated static func countsAsPlaying(state: String, trackURI: String) -> Bool {
        state == "PLAYING" && !trackURI.hasPrefix("x-sonos-htastream:")
    }

    /// The room to switch to at launch: the only one playing, unless the app is on it already.
    /// - playing: the leading speaker of every group that's playing.
    /// - current: the leading speaker of the group the app is on.
    nonisolated static func startRoom(playing: [String], current: String?) -> String? {
        guard playing.count == 1, let only = playing.first, only != current else { return nil }
        return only
    }

    /// The app has just found itself on a different Sonos system (a home, then a cabin): load that
    /// system's own library, presets, room and settings, and forget what was on screen. Nothing is
    /// shared between systems (Dean, 2.02).
    private func loadCurrentHousehold() {
        playTask?.cancel()
        historyTask?.cancel()
        library = LibraryStore()
        presets = GroupPresets.all
        sourceAliases = UserDefaults.standard.dictionary(forKey: Household.key("sourceAliases")) as? [String: String] ?? [:]
        selectedRoomName = UserDefaults.standard.string(forKey: Household.key("selectedRoomName")) ?? ""
        UserDefaults.standard.set(SourceFilter.all.rawValue, forKey: "sourceFilter")
        UserDefaults.standard.set(KindFilter.all.rawValue, forKey: "kindFilter")
        genreFilters = []
        playContext = nil
        lastStartedListen = nil
        pendingBind = nil
        nowPlaying = NowPlaying()
        sleepEndsAt = nil
        sleepFade = SleepTimer.Fade.load()
        refreshOrdering()
        toastMessage = Messages.text(.noteSystemSwitched)
    }

    func refreshGroups() async {
        guard let host = selectedGroup?.coordinator.host ?? anyHost else { return }
        if let found = try? await SonosController.fetchGroups(via: host), !found.isEmpty {
            let before = selectedGroup
            // Only when something changed: every assignment redraws every screen (2.71).
            if found != groups { groups = found }
            if Date() > ownRegroupUntil, let note = Self.regroupNote(room: selectedRoomName, before: before, after: selectedGroup,
                                           newName: selectedGroup.map(name(of:))) {
                toastMessage = note
            }
        }
    }

    /// What to say when your room changed groups outside the app (in the Sonos app, say).
    /// The app follows the room into its new group; this tells you why the screen changed.
    nonisolated static func regroupNote(room: String, before: SonosGroup?, after: SonosGroup?, newName: String?) -> String? {
        guard let before, let after, let newName, !room.isEmpty else { return nil }
        if !after.members.contains(where: { $0.name == room }) { return Messages.text(.noteRoomGone, room: room, group: newName) }
        // Your room joined someone else's group (when others join yours, the leader stays the same).
        if after.coordinator.name != room && after.coordinator.name != before.coordinator.name {
            return Messages.text(.noteRegrouped, room: room, group: newName)
        }
        return nil
    }

    // MARK: Polling

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                // The sleep timer is read alongside what's playing, not after it (2.97).
                let timerGroup = self?.unreachableRoom == nil ? self?.selectedGroup : nil
                async let timer = SonosController.sleepTimerRead(timerGroup)
                await self?.refreshNowPlaying()
                await self?.refreshSleepTimer(prefetched: await timer)
                if tick % 15 == 0 {
                    await self?.refreshGroups()
                    await self?.enforceMaxVolume()
                }
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Returns false only when the speaker didn't answer at all (Siri's skips check it, 3.03).
    @discardableResult
    func refreshNowPlaying() async -> Bool {
        guard let group = selectedGroup else { return true }
        let fetched: NowPlaying
        do {
            fetched = try await SonosController.nowPlaying(group)
        } catch {
            if SonosProblems.isUnreachable(error) { noteUnreachable(group); return false }
            return true
        }
        noteReachable()
        var np = fetched
        bindPendingSource(np)
        // Prefer the station's name as it appears in your library.
        if let listen = currentLibraryListen(for: np.sourceURI), listen.kind == .station {
            if np.station.isEmpty {
                np.title = listen.title
                if np.artist == listen.title { np.artist = "" }
                np.album = ""
            } else {
                np.station = listen.title   // Pandora: the song stays on top, your name for the station below
            }
            if np.albumArtURL == nil { np.albumArtURL = listen.artURL }
        }
        // Last line of defense: never show a file name or ID as the title.
        if !SonosController.isDisplayName(np.title) {
            np.title = currentLibraryListen(for: np.sourceURI)?.title ?? lastStartedListen?.title ?? (np.isStation ? "Radio" : "")
        }
        if !np.artist.isEmpty && !SonosController.isDisplayName(np.artist) { np.artist = "" }
        // Don't let a poll yank the slider while the user is dragging it.
        if Date() < pendingVolumeUntil { np.volume = nowPlaying.volume }
        if np != nowPlaying { nowPlaying = np }
        logObserved(fetched, on: group)
        rememberPlaylistArtwork(np)
        learnFromAirplay(np)
        addAudibleBookIfNew(np)
        await syncLiveActivity()
        return true
    }

    // MARK: Listening log

    /// Every Channel played: what, where, how long, and how it started and stopped (Dean, 1.95).
    /// On the phone only, for a year.
    private(set) var playLog = PlayLog(fileURL: AppInfo.isRunningTests ? nil : PlayLog.defaultURL) {
        didSet {
            // A new line just started (not one restored from a backup): get its weather line.
            // Never read oldValue here: it makes a copy of the whole log on every change (2.91).
            guard let id = playLog.newestStartedID, id != weatherAskedFor else { return }
            weatherAskedFor = id
            if let line = playLog.entries.last, line.id == id,
               line.isOpen, Date().timeIntervalSince(line.startedAt) < 60 {
                logWeather(for: line)
            }
        }
    }
    /// The listening-log line whose weather was last fetched.
    private var weatherAskedFor: UUID?

    /// The weather outside for every listening-log line (Dean, 2.01): same timestamp, its own file.
    private(set) var weatherLog = WeatherLog(fileURL: AppInfo.isRunningTests ? nil : WeatherLog.defaultURL)

    /// The system whose log files are loaded. The logs are one pair of files per Sonos system,
    /// named with its ID (Dean, 2.03).
    private var logsSystem = Household.current

    /// Opens the current system's log files when the system has changed, or has just become
    /// known (the first connect after 2.03, when the old un-named files become this system's).
    private func loadLogsIfSystemChanged() {
        guard logsSystem != Household.current, !AppInfo.isRunningTests else { return }
        logsSystem = Household.current
        playLog = PlayLog(fileURL: PlayLog.defaultURL)
        weatherLog = WeatherLog(fileURL: WeatherLog.defaultURL)
    }

    /// Fetched in the background (at most every 15 minutes), so playing never waits on it.
    private func logWeather(for line: PlayLogEntry) {
        guard !AppInfo.isRunningTests else { return }
        Task {
            let (reading, note) = await WeatherService.current()
            weatherLog.add(playID: line.id, at: line.startedAt, reading: reading, note: note)
        }
    }
    private var systemName = ""

    /// "Clear All History and Logs" in Settings: Recent, play counts and the listening log.
    /// For every Sonos system this phone has met, not just the one in use (Dean, 2.04: it
    /// should do what it says). Favorites and their genres are kept, as before.
    func clearHistoryAndLogs() {
        clearPlayHistory()
        playLog.clear()
        weatherLog.clear()
        SyncLedger.noteLogsCleared()   // so iCloud sync clears the logs on your other devices too
        let here = Household.current
        for id in Household.known where id != here {
            Household.using(id) {
                var other = LibraryStore()
                other.clearPlayHistory()
                SyncLedger.noteLogsCleared()
            }
        }
        // The other systems' log files, and any left from before files carried an ID.
        let mine = [PlayLog.defaultURL, WeatherLog.defaultURL]
        for file in Household.allFiles("playlog") + Household.allFiles("weatherlog") where !mine.contains(file) {
            try? FileManager.default.removeItem(at: file)
        }
        objectWillChange.send()
    }

    private func logChannel(_ listen: Listen) -> PlayLog.Channel {
        PlayLog.Channel(title: listen.title, genre: genre(of: listen).rawValue, service: listen.service, kind: listen.kind.rawValue)
    }

    /// Where a group is playing: its speakers, the preset they match (if any) and the system.
    /// The Wi‑Fi name stays empty: iOS only gives it to apps with the Access Wi‑Fi Information
    /// entitlement (paid developer account) and location permission.
    private func logPlace(_ group: SonosGroup) -> PlayLog.Place {
        var seen = Set<String>()
        let speakers = group.members.map(\.name).filter { seen.insert($0).inserted }
        return PlayLog.Place(room: group.coordinator.name, speakers: speakers,
                             preset: GroupPresets.preset(matching: group.members.map(\.name), in: presets)?.name ?? "",
                             systemName: systemName, deviceName: DeviceInfo.name,
                             deviceID: DeviceInfo.id, deviceModel: DeviceInfo.model, localIP: currentWiFiAddress())
    }

    /// The phone's Wi‑Fi address, looked up at most once a minute (the log asks on every poll).
    private var wifiAddress: (value: String, at: Date) = ("", .distantPast)
    private func currentWiFiAddress() -> String {
        if Date().timeIntervalSince(wifiAddress.at) > 60 { wifiAddress = (DeviceInfo.wifiAddress, Date()) }
        return wifiAddress.value
    }

    /// Tells the log what the room is doing now, so it notices starts and stops made elsewhere.
    private func logObserved(_ np: NowPlaying, on group: SonosGroup) {
        var current: Listen?
        if let started = lastStartedListen, isCurrent(started) { current = started }
        else { current = currentLibraryListen(for: np.sourceURI) }
        playLog.observe(logPlace(group), channel: current.map(logChannel),
                        isPlaying: np.state == .playing || np.state == .transitioning,
                        trackPercent: np.isStation ? nil : np.trackPercent,
                        onLastTrack: np.trackCount > 0 && np.trackNumber >= np.trackCount)
    }

    // MARK: Genres from artists

    /// The first time a playlist or track from a service with no genres of its own plays
    /// (YouTube Music, SoundCloud, ...), reads the artists in the queue it loaded, plus for a single
    /// track the artist in its title, and asks which genre they're in. The majority becomes the
    /// channel's genre unless you set one. Radio stations learn over time instead (learnFromAirplay).
    private func learnArtistGenre(of listen: Listen, on group: SonosGroup) async {
        guard let saved = library.listen(listen.uri), saved.learnsGenreFromArtists, saved.kind == .playlist,
              saved.artistGenreChecked == nil else { return }
        var artists = (try? await SonosController.queueArtists(group)) ?? []
        if saved.isSingleTrack { artists = Listen.artists(inTitle: saved.title) + artists }
        guard !artists.isEmpty else { return }
        let genre = await ArtistGenres.genre(forArtists: artists, minimumVotes: saved.isSingleTrack ? 1 : 2)
        library.setArtistGenre(genre, for: saved.uri)
    }

    /// Audible books checked already this session, so each is looked at once.
    private var seenAudibleBooks: Set<String> = []

    /// Until 2.25 the speakers left Audible books out of the Sonos Favorites list we read (they
    /// only list them for a Sonos controller; see SOAPClient.controllerUserAgent), so they couldn't be imported.
    /// Instead, any Audible book playing (started from the Sonos app, say) is added as a favorite
    /// channel the first time SonosDriver sees it. Removing one in SonosDriver keeps it out.
    private func addAudibleBookIfNew(_ np: NowPlaying) {
        let uri = np.sourceURI
        guard Listen.isAudibleBook(uri), !seenAudibleBooks.contains(uri), let group = selectedGroup else { return }
        seenAudibleBooks.insert(uri)
        guard library.wantsAudibleBook(uri) else { return }
        Task {
            guard let book = try? await SonosController.currentListen(group), book.uri == uri else {
                seenAudibleBooks.remove(uri)   // try again on a later poll
                return
            }
            library.upsert(book, favorite: true, fromSonos: false)
            toastMessage = "Added the Audible book “\(book.title)” to your channels."
        }
    }

    /// The artist last counted for a station, so each song is counted once, not on every poll.
    private var lastAirplayArtist = ""

    /// While a radio station from a service with no genres of its own (Sonos Radio, ...) plays,
    /// each new song's artist is looked up (cached per artist) and counted toward the station's
    /// genre. Works the same for any such station source.
    private func learnFromAirplay(_ np: NowPlaying) {
        let artist = np.artist.trimmingCharacters(in: .whitespaces)
        guard !artist.isEmpty, np.isPlaying, artist != lastAirplayArtist,
              let station = currentLibraryListen(for: np.sourceURI), station.kind == .station,
              station.learnsGenreFromArtists else { return }
        lastAirplayArtist = artist
        let uri = station.uri
        Task {
            // One vote per song, even when several artists share it.
            if let genre = await ArtistGenres.genre(forArtists: Listen.splitArtists(artist), minimumVotes: 1) {
                library.addAirplayVote(genre, for: uri)
            }
        }
    }

    func clearPlayHistory() {
        library.clearPlayHistory()
        refreshOrdering()   // back to A–Z, since nothing has been listened to
    }

    // MARK: Ordering

    /// Re-ranks genres and sources by how much you've listened. Called on launch and when the
    /// app comes to the foreground, never mid-session, so chips don't jump around.
    func refreshOrdering() {
        LibraryStore.genreOrder = Genre.ranked(by: library.playsByGenre)
        LibraryStore.sourceOrder = SourceFilter.ranked(by: library.playsBySource)
        objectWillChange.send()
        syncWidgetSuggestions()
    }

    // MARK: Widget suggestions

    /// Leaves the current suggestions where the Large and Extra Large widgets look for them
    /// (2.29): on launch, when the app comes forward or goes to the background, and when the
    /// genre or Source filter changes. Artists and shut-down services are left out, since a
    /// tap on those can't play.
    func syncWidgetSuggestions() {
        guard !AppInfo.isRunningTests else { return }
        let filters = currentFilters
        let picks = visibleLibrary.widgetSuggestions(sources: filters.sources, kinds: filters.kinds, genres: filters.genres, count: WidgetSuggestions.wideCount + 2)
            .filter { !$0.isArtist && !$0.isDiscontinued }
            .prefix(WidgetSuggestions.wideCount)
            .map { WidgetSuggestion(uri: $0.uri, title: $0.title, service: $0.service, art: $0.artURL) }
        // Every visible Channel, most played first, so the wide widget can find ones like
        // what's playing (2.46).
        let catalog = visibleLibrary.listens
            .filter { !$0.isArtist && !$0.isDiscontinued }
            .sorted { ($0.plays.count, $1.title.lowercased()) > ($1.plays.count, $0.title.lowercased()) }
            .prefix(WidgetCatalog.limit)
            .map { WidgetChannel(uri: $0.uri, title: $0.title, service: $0.service, genre: $0.effectiveGenre.rawValue, art: $0.artURL) }
        let listChanged = WidgetSuggestions.save(Array(picks))
        let catalogChanged = WidgetCatalog.save(Array(catalog))
        if listChanged || catalogChanged { WidgetKinds.reloadNowPlaying() }
    }

    /// A suggestion tapped on a widget: plays it in the room the app is on.
    func playSuggestion(uri: String) async {
        if connection != .connected || selectedGroup == nil { await connect() }
        guard let listen = library.listen(uri) else { return }
        play(listen, from: .widget)
    }

    // MARK: Pictures for channels saved without one

    /// A playlist saved without a picture borrows the cover of the first song we see it play.
    private func rememberPlaylistArtwork(_ np: NowPlaying) {
        guard let art = np.albumArtURL, let playing = lastStartedListen, playing.needsQueue,
              isCurrent(playing), library.listen(playing.uri)?.artURL == nil else { return }
        library.setArtworkIfMissing(art, for: playing.uri)
    }

    private var lookedUpLogos = false

    /// Asks TuneIn about each station once, ever: its genre (mapped onto ours) and, if it has
    /// none, its logo. Runs after connecting; stations already looked up are skipped.
    func lookUpStationsOnTuneIn() async {
        guard !lookedUpLogos else { return }
        lookedUpLogos = true
        let todo = library.listens.filter { $0.kind == .station && $0.tuneInLookedUp == nil }.prefix(60)
        var changed = false
        // Applied ten at a time: each time redraws the screens and saves the library (2.75).
        var found: [LibraryStore.StationDetails] = []
        for station in todo {
            guard let id = TuneIn.guideID(in: station.uri),
                  let details = await TuneIn.describe(guideID: id) else { continue }
            found.append(.init(uri: station.uri, genre: details.genreName.flatMap(Genre.fromTuneIn),
                               genreName: details.genreName, logo: details.logo))
            if found.count == 10 {
                library.setTuneInDetails(found)
                found = []
            }
            changed = true
        }
        if !found.isEmpty { library.setTuneInDetails(found) }
        if changed { refreshOrdering() }
    }

    // MARK: Live Activity (Lock Screen and Dynamic Island)

    private lazy var liveActivity = LiveActivityController()
    private var lastWidgetKey = ""
    /// True while a LiveActivityIntent from the widget runs; iOS lets those start a Live Activity.
    private var startLiveActivityInBackground = false

    /// Sends what's playing to the Live Activity. Starts one when something is playing and the
    /// app is in the foreground (iOS only allows starting one from there).
    func syncLiveActivity() async {
        let np = nowPlaying
        let subtitle = nowPlayingSubtitle   // worked out once for both uses below
        await syncLockScreenWake(subtitle: subtitle)
        if Self.isHeld(liveActivityHeldUntil, now: Date()) { return }   // a just-pressed button is still showing
        // The Home Screen widget reads the speakers itself; nudge it when what's playing changes.
        let widgetKey = [np.title, np.artist, np.sourceURI, np.playMode, np.isPlaying ? "1" : "0"].joined(separator: "|")
        if widgetKey != lastWidgetKey {
            lastWidgetKey = widgetKey
            WidgetKinds.reloadNowPlaying()
        }
        guard !np.title.isEmpty || np.isPlaying else { return }
        let state = NowPlayingAttributes.ContentState(
            title: np.title.isEmpty ? "Nothing playing" : np.title,
            source: subtitle,
            room: selectedGroupName ?? "",
            isPlaying: np.isPlaying,
            canSkipTracks: canSkipTracks,
            canSkipForward: canSkipForward,
            canRepeat: canRepeat,
            isRepeating: np.isRepeating,
            isShuffling: np.isShuffling,
            volume: np.volume,
            isMuted: np.isMuted,
            artwork: nil,
            sleepEndsAt: sleepEndsAt
        )
        let foreground = UIApplication.shared.applicationState == .active
        await liveActivity.update(state, artURL: np.albumArtURL, canStart: (foreground || startLiveActivityInBackground) && np.isPlaying)
    }

    /// Lock Screen Turn-On Time (2.36): keeps the next turn-on scheduled. The controller comes up
    /// paused, showing the last thing known here; pressing a button brings it up to date.
    func syncLockScreenWake(subtitle: String? = nil) async {
        guard !AppInfo.isRunningTests else { return }
        let np = nowPlaying
        let state = NowPlayingAttributes.ContentState(
            title: np.title.isEmpty ? "Sonos Driver" : np.title,
            source: subtitle ?? nowPlayingSubtitle,
            room: selectedGroupName ?? "",
            isPlaying: false,
            canSkipTracks: canSkipTracks,
            canSkipForward: canSkipForward,
            canRepeat: canRepeat,
            isRepeating: np.isRepeating,
            isShuffling: np.isShuffling,
            volume: np.volume,
            isMuted: np.isMuted,
            artwork: nil,
            sleepEndsAt: nil
        )
        await liveActivity.syncWake(state)
    }

    /// How long a tapped Lock Screen button keeps its new look before the speakers' real state
    /// replaces it (speakers can take a few seconds to report the change).
    static let optimisticHold: Duration = .seconds(8)
    private var liveActivityHeldUntil: Date?

    /// The state a button press should show right away, or nil when there's nothing to predict.
    nonisolated static func optimistic(_ np: NowPlaying, after action: PlaybackAction) -> NowPlaying? {
        var np = np
        switch action {
        case .playPause: np.state = np.isPlaying ? .paused : .playing
        case .toggleMute: np.isMuted.toggle()
        case .toggleRepeat: np.playMode = PlayMode.togglingRepeat(np.playMode)
        case .toggleShuffle: np.playMode = PlayMode.togglingShuffle(np.playMode)
        case .volumeUp: np.volume = GroupPresets.limited(np.volume + 5)
        case .volumeDown: np.volume = max(0, np.volume - 5)
        case .nextTrack, .previousTrack, .nextChannel, .previousChannel, .refresh, .startedFromWidget: return nil
        }
        return np
    }

    /// True while a just-pressed Lock Screen button's look should stay on screen.
    nonisolated static func isHeld(_ until: Date?, now: Date) -> Bool {
        guard let until else { return false }
        return until > now
    }

    /// What a Lock Screen press acts on: what the Lock Screen showed when the look was predicted
    /// (so play/pause does what its icon said), otherwise the speaker's state just read.
    nonisolated static func commandBase(shown: NowPlaying, predicted: NowPlaying?, current: NowPlaying) -> NowPlaying {
        predicted == nil ? current : shown
    }

    /// Runs a Live Activity button. Waits for the speaker each step, because iOS may suspend
    /// the app again as soon as this returns.
    func handle(_ action: PlaybackAction) async {
        if action == .startedFromWidget { await showLiveActivityForWidget(); return }
        // Show the press right away from what the Lock Screen was showing, then act on that.
        let shown = nowPlaying
        let predicted = shown.title.isEmpty ? nil : Self.optimistic(shown, after: action)
        if let predicted {
            nowPlaying = predicted
            liveActivityHeldUntil = nil
            await syncLiveActivity()
            liveActivityHeldUntil = Date().addingTimeInterval(8)   // matches optimisticHold
        }
        if connection != .connected || selectedGroup == nil { await connect() }
        guard let group = selectedGroup else { return }
        if predicted == nil { await refreshNowPlaying() }   // the app may have been asleep; start from the real state
        let base = Self.commandBase(shown: shown, predicted: predicted, current: nowPlaying)
        do {
            switch action {
            case .playPause:
                if base.isPlaying {
                    playLog.stopped(room: group.coordinator.name, .stopped, from: .lockScreen)
                    try await SonosController.pause(group)
                } else {
                    playLog.expectChange(room: group.coordinator.name, from: .lockScreen)
                    try await SonosController.play(group)
                }
            case .nextTrack:
                try await SonosController.next(group)
            case .previousTrack:
                try await SonosController.previous(group)
            case .nextChannel, .previousChannel:
                stepFavorite(by: action == .nextChannel ? 1 : -1, from: .lockScreen)
                try? await Task.sleep(for: .seconds(1.5))   // play() finishes in the background
            case .volumeUp, .volumeDown:
                let step = action == .volumeUp ? 5 : -5
                try await SonosController.setGroupVolume(group, min(100, max(0, base.volume + step)))
                if action == .volumeUp { await enforceMaxVolume() }
            case .toggleMute:
                try await SonosController.setGroupMute(group, !base.isMuted)
            case .toggleRepeat:
                if canRepeat { try await SonosController.setPlayMode(group, PlayMode.togglingRepeat(base.playMode)) }
            case .toggleShuffle:
                if canRepeat { try await SonosController.setPlayMode(group, PlayMode.togglingShuffle(base.playMode)) }
            case .refresh, .startedFromWidget:
                break   // the refresh below is the whole job (startedFromWidget returns earlier)
            }
        } catch {
            // Nothing to show on the Lock Screen; the refresh below shows the real state.
        }
        if predicted != nil {
            try? await Task.sleep(for: Self.optimisticHold)   // keep the new look, then check the speakers
            liveActivityHeldUntil = nil
        } else {
            try? await Task.sleep(for: .milliseconds(400))
        }
        await refreshNowPlaying()
        stopPollingIfInBackground()
    }

    /// The widget started playback: follow its room and bring up the Lock Screen controls.
    private func showLiveActivityForWidget() async {
        if connection != .connected || selectedGroup == nil { await connect() }
        if let host = PlaybackActionHandler.widgetHost,
           let group = groups.first(where: { $0.coordinator.host == host }),
           group.coordinator.name != selectedGroup?.coordinator.name {
            selectedRoomName = group.coordinator.name
            lastStartedListen = nil
            playContext = nil
        }
        PlaybackActionHandler.widgetHost = nil
        if let room = selectedGroup?.coordinator.name { playLog.expectChange(room: room, from: .widget) }
        liveActivityHeldUntil = nil
        startLiveActivityInBackground = true
        await refreshNowPlaying()
        startLiveActivityInBackground = false
        stopPollingIfInBackground()
    }

    /// Called when iOS gives the app background time: brings the Live Activity up to date.
    func backgroundRefresh() async {
        guard liveActivity.isActive else { return }
        if connection != .connected || selectedGroup == nil { await connect() }
        await refreshNowPlaying()
        stopPollingIfInBackground()
    }

    /// connect() starts polling; in the background that only burns the little time iOS gives us.
    private func stopPollingIfInBackground() {
        if UIApplication.shared.applicationState == .background { stopPolling() }
    }

    // MARK: Controls

    func select(_ group: SonosGroup) {
        noteOwnRegroup()
        selectedRoomName = group.coordinator.name
        nowPlaying = NowPlaying()
        sleepEndsAt = nil
        lastStartedListen = nil
        playContext = nil
        Task { await refreshNowPlaying() }
    }

    /// The listening log's note that a room was stopped, for Siri's stop (3.06; playLog's setter is private).
    func logStopped(room: String) {
        playLog.stopped(room: room, .stopped, from: .app)
    }

    func togglePlay() {
        guard let group = selectedGroup else { return }
        let playing = nowPlaying.isPlaying
        nowPlaying.state = playing ? .paused : .playing
        if playing { playLog.stopped(room: group.coordinator.name, .stopped, from: .app) }
        else { playLog.expectChange(room: group.coordinator.name, from: .app) }
        perform {
            if playing { try await SonosController.pause(group) } else { try await SonosController.play(group) }
        }
    }

    /// Genres picked with the home screen chips (empty = All; several at once since Dec 14).
    /// Lives here so the now-playing bar's favorite buttons can follow the same filter.
    @Published var genreFilters: Set<Genre> = [] {
        didSet { if genreFilters != oldValue { syncWidgetSuggestions() } }   // the widgets' first half follows the filters
    }

    /// One genre, for older callers: nil when All or several are picked; setting it picks just that one.
    var genreFilter: Genre? {
        get { genreFilters.count == 1 ? genreFilters.first : nil }
        set { genreFilters = newValue.map { [$0] } ?? [] }
    }

    /// The Source, Kind and genre filters at a moment in time. Empty sets mean All.
    struct PlayContext: Hashable {
        var sources: Set<SourceFilter> = []
        var kinds: Set<KindFilter> = []
        var genres: Set<Genre> = []

        init(sources: Set<SourceFilter>, kinds: Set<KindFilter>, genres: Set<Genre>) {
            self.sources = sources.subtracting([.all])
            self.kinds = kinds.subtracting([.all])
            self.genres = genres
        }

        /// One pick per row (All for none).
        init(source: SourceFilter, kind: KindFilter = .all, genre: Genre?) {
            self.init(sources: [source], kinds: [kind], genres: genre.map { [$0] } ?? [])
        }
    }

    /// The filters that were on when the current channel was started from the app. Next and
    /// Previous channel stay inside these, even if the filters on the home screen change later.
    /// nil when nothing has been started from the app for this room yet.
    @Published private(set) var playContext: PlayContext?

    /// The filters on the home screen right now.
    var currentFilters: PlayContext {
        PlayContext(sources: FilterPick.sources(UserDefaults.standard.string(forKey: "sourceFilter") ?? ""),
                    kinds: FilterPick.kinds(UserDefaults.standard.string(forKey: "kindFilter") ?? ""),
                    genres: genreFilters)
    }

    /// Favorites in home screen order for the given filters.
    /// Remembered per set of filters until the library, a turned-off set or the genre order
    /// changes (2.81): Next, Previous and "2 of 7" ask on every redraw.
    func favorites(in context: PlayContext) -> [Listen] {
        let key = FavoritesKey(library: libraryVersion, disabledSources: LibraryStore.disabledSources,
                               disabledGenres: LibraryStore.disabledGenres, genreOrder: LibraryStore.genreOrder)
        if favoritesMemo.key != key { favoritesMemo = (key, [:]) }
        if let known = favoritesMemo.lists[context] { return known }
        let list = visibleLibrary.filtered(by: context.sources).filtered(by: context.kinds).filtered(by: context.genres).favoritesByGenre.flatMap(\.1)
        favoritesMemo.lists[context] = list
        return list
    }
    private struct FavoritesKey: Equatable {
        var library = -1
        var disabledSources: Set<String> = []
        var disabledGenres: Set<Genre> = []
        var genreOrder: [Genre] = []
    }
    private var favoritesMemo: (key: FavoritesKey, lists: [PlayContext: [Listen]]) = (FavoritesKey(), [:])

    /// Favorites in the order shown on the home screen, honoring the current Source and genre filters.
    var favoritesInView: [Listen] { favorites(in: currentFilters) }

    /// The favorites Next and Previous channel step through: the filters from when the current
    /// channel started, or the current filters if nothing was started from the app.
    var favoritesToStep: [Listen] { favorites(in: playContext ?? currentFilters) }

    /// Index of what's playing in `favorites`. If the speaker reports a source the app can't
    /// match to any channel (a rewritten URI, a queue), falls back to the channel the app
    /// last started, so stepping carries on from there instead of jumping to the start.
    private func currentIndex(in favorites: [Listen]) -> Int? {
        // Favorites come from the library, so when no Channel in it is playing, none of them is.
        if currentLibraryChannel != nil { return favorites.firstIndex(where: isCurrent) }
        guard let last = lastStartedListen else { return nil }
        return favorites.firstIndex { $0.uri == last.uri }
    }

    /// "2 of 7" when what's playing is one of the favorites Next and Previous step through.
    var favoritePosition: String? {
        let favorites = favoritesToStep
        guard let index = currentIndex(in: favorites) else { return nil }
        return "\(index + 1) of \(favorites.count)"
    }

    /// The line under the title in Now Playing, on the Lock Screen and in the widget (one rule,
    /// ChannelMemory.subtitle). For a playlist, whose title is the current track, it's the
    /// Channel's name ("Soul Jazz"). For a station (the title is already its name), or a
    /// Channel the app didn't start, it's the service ("TuneIn Radio").
    var nowPlayingSubtitle: String {
        // A station showing its song on top (Pandora) names itself below, like a playlist's Channel.
        if !nowPlaying.station.isEmpty { return nowPlaying.station }
        return ChannelMemory.subtitle(channel: nowPlayingChannel, title: nowPlaying.title, service: nowPlayingSource)
    }

    /// The playlist Channel playing now, or nil for a station or one the app can't name.
    /// The queue doesn't say which playlist filled it, so this is the Channel the app started in
    /// this room (remembered across restarts and room switches).
    var nowPlayingChannel: String? {
        guard !nowPlaying.isStation, !nowPlaying.sourceURI.isEmpty else { return nil }
        if let listen = currentLibraryChannel, listen.kind != .station { return listen.title }
        guard nowPlaying.isQueue, let room = selectedGroup?.coordinator.name else { return nil }
        return ChannelMemory.channel(inRoom: room, trackURI: nowPlaying.trackURI)
    }

    /// The music service playing now, such as "YouTube Music" or "TuneIn Radio". Empty when unknown.
    var nowPlayingSource: String {
        guard !nowPlaying.sourceURI.isEmpty else { return "" }
        var service = currentLibraryChannel?.service
            ?? Listen.service(uri: nowPlaying.sourceURI, metadata: "", hint: "")
        // A playlist plays from the queue, which names no service (for example after the app
        // restarts, when it no longer knows what it started). The current track still does.
        if service == "Other", !nowPlaying.trackURI.isEmpty {
            service = Listen.service(uri: nowPlaying.trackURI, metadata: "", hint: "")
        }
        return SonosServices.label(service)
    }

    /// Track skip only means something for playlists; stations hide those buttons.
    /// A single track (most SoundCloud channels) gets station-style controls too.
    var canSkipTracks: Bool {
        guard !nowPlaying.isStation, nowPlaying.trackCount != 1 else { return false }
        if let playing = lastStartedListen, isCurrent(playing),
           Listen.trackPrefixes.contains(where: playing.uri.hasPrefix) { return false }
        return true
    }

    /// Next track shows for playlists, and for stations that allow a skip (Pandora, 1.98).
    var canSkipForward: Bool { canSkipTracks || SonosServices.stationAllowsSkip(nowPlaying.sourceURI) }

    func next() {
        guard let group = selectedGroup else { return }
        if !canSkipTracks && canSkipForward { skipStationSong(on: group); return }
        perform { try await SonosController.next(group) }
    }

    /// Skips a song on a station. Pandora allows only so many skips an hour; past that it
    /// refuses or simply carries on, so instead of an error alert a short note says why.
    private func skipStationSong(on group: SonosGroup) {
        let before = nowPlaying.trackURI
        let service = SonosServices.name(ofURI: nowPlaying.sourceURI) ?? "Pandora"
        Task {
            do {
                try await SonosController.next(group)
            } catch {
                lastErrorDetail = SonosProblems.detail(error)
                if SonosProblems.isUnreachable(error) { noteUnreachable(group, immediately: true) }
                else { toastMessage = Messages.text(.noteSkipLimit, service: service) }
                await refreshNowPlaying()
                return
            }
            try? await Task.sleep(for: .seconds(3))
            await refreshNowPlaying()
            if !before.isEmpty, nowPlaying.trackURI == before, selectedGroup?.id == group.id {
                toastMessage = Messages.text(.noteSkipLimit, service: service)
            }
        }
    }

    func previous() {
        guard let group = selectedGroup else { return }
        perform { try await SonosController.previous(group) }
    }

    func nextFavorite() { stepFavorite(by: 1) }
    func previousFavorite() { stepFavorite(by: -1) }

    /// What decides which Channel is playing. While none of it changes, the answer can't either.
    private struct CurrentKey: Equatable {
        var source: String
        var started: String?
        var library: Int
        var aliases: Int
    }
    private var libraryVersion = 0
    private var aliasesVersion = 0
    private var currentMemo: (key: CurrentKey, channel: Listen?)?
    /// How many times the library was searched for the playing Channel. For tests.
    private(set) var currentChannelSearches = 0

    /// The first Channel in the library that is what the room is playing, or nil. Worked out once
    /// per change (2.74): the screens, the Lock Screen and Next/Previous all ask this on every
    /// redraw and every poll, and each ask used to walk the whole library. Not published, so
    /// remembering the answer while a screen draws is safe.
    private var currentLibraryChannel: Listen? {
        let key = CurrentKey(source: nowPlaying.sourceURI, started: lastStartedListen?.uri,
                             library: libraryVersion, aliases: aliasesVersion)
        if let memo = currentMemo, memo.key == key { return memo.channel }
        currentChannelSearches += 1
        let channel = library.listens.first(where: isCurrent)
        currentMemo = (key, channel)
        return channel
    }

    /// Whether this is what the room is playing. Stations compare by TuneIn ID because the
    /// speaker rewrites station URIs after they start.
    func isCurrent(_ listen: Listen) -> Bool {
        if listen.uri == nowPlaying.sourceURI { return true }
        if listen.needsQueue, nowPlaying.sourceURI.hasPrefix("x-rincon-queue:"),
           lastStartedListen?.uri == listen.uri { return true }
        if sourceAliases[nowPlaying.sourceURI] == listen.uri { return true }
        guard let id = TuneIn.guideID(in: listen.uri) else { return false }
        return TuneIn.guideID(in: nowPlaying.sourceURI) == id
    }

    @discardableResult
    func stepFavorite(by step: Int, from surface: PlayLogEntry.Surface = .app) -> Listen? {
        let favorites = favoritesToStep
        guard !favorites.isEmpty else { return nil }
        let current = currentIndex(in: favorites)
        let next: Int
        if let current {
            next = (current + step + favorites.count) % favorites.count
        } else {
            next = step > 0 ? 0 : favorites.count - 1
        }
        play(favorites[next], keepContext: true, from: surface, replacing: .fastForward)
        return favorites[next]
    }

    /// The volume slider. A drag sends many values; only the latest is sent, one request at a time
    /// (cancelling a request mid-flight is what made 1.45–1.48 show "Sonos couldn't do that").
    /// A failure is retried quietly for a few seconds; if the speakers still don't take it, the
    /// slider goes back to their real volume. Volume never shows an alert.
    func setVolume(_ volume: Int) {
        guard let group = selectedGroup else { return }
        stopSleepFade()   // a volume set by hand wins over the fade
        nowPlaying.volume = volume
        pendingVolumeUntil = Date().addingTimeInterval(3)
        desiredVolume = volume
        guard volumeTask == nil else { return }   // the running sender picks up the new value
        volumeTask = Task { [weak self] in
            await self?.sendVolumes(to: group)
            self?.volumeTask = nil
        }
    }

    private var desiredVolume: Int?

    private func sendVolumes(to group: SonosGroup) async {
        try? await Task.sleep(for: .milliseconds(120))   // let a drag settle a little
        var failures = 0
        while let volume = desiredVolume {
            desiredVolume = nil
            do {
                try await SonosController.setGroupVolume(group, volume)
                failures = 0
            } catch {
                if Self.isCancellation(error) { return }
                lastErrorDetail = "Volume: " + SonosProblems.detail(error)
                failures += 1
                if failures >= 4 {   // about 3 seconds of trying
                    if SonosProblems.isUnreachable(error) { noteUnreachable(group, immediately: true) }
                    pendingVolumeUntil = .distantPast   // let the next poll put the slider back
                    await refreshNowPlaying()
                    return
                }
                if desiredVolume == nil { desiredVolume = volume }   // try again unless a newer value came in
                try? await Task.sleep(for: .milliseconds(700))
                pendingVolumeUntil = Date().addingTimeInterval(3)
            }
        }
    }

    // MARK: Alarms

    /// The system's alarms as last read (the Alarms screen reads them each time it opens).
    @Published private(set) var alarms: [SonosAlarm] = []

    /// Any speaker can list and change the system's alarms.
    private var alarmHost: String? { selectedGroup?.coordinator.host ?? allPlayers.first?.host }

    func refreshAlarms() async throws {
        guard let host = alarmHost else { throw SonosError.noSpeakers }
        alarms = try await SonosController.alarms(via: host)
    }

    func saveAlarm(_ alarm: SonosAlarm) async throws {
        guard let host = alarmHost else { throw SonosError.noSpeakers }
        try await SonosController.save(alarm, via: host)
        try await refreshAlarms()
    }

    func deleteAlarm(_ alarm: SonosAlarm) async throws {
        guard let host = alarmHost else { throw SonosError.noSpeakers }
        try await SonosController.delete(alarm, via: host)
        try await refreshAlarms()
    }

    /// A fresh alarm: 7:00 every day in the room on screen, at a gentle volume, playing what's
    /// on now if that's one of your Channels (else Sonos's chime, until one is picked).
    func newAlarm() -> SonosAlarm {
        var alarm = SonosAlarm()
        alarm.roomUUID = selectedGroup?.coordinator.id ?? allPlayers.first?.id ?? ""
        alarm.volume = GroupPresets.limited(20)
        if let listen = currentLibraryListen(for: nowPlaying.sourceURI) ?? lastStartedListen, !listen.playsDirectly {
            alarm.programURI = listen.uri
            alarm.programMetaData = listen.metadata
        }
        return alarm
    }

    /// What an alarm plays, in words: your Channel's name, else what the Sonos app saved with it.
    func channelTitle(of alarm: SonosAlarm) -> String {
        if alarm.isChime { return "Sonos Chime" }
        if let listen = library.listen(alarm.programURI) { return listen.title }
        let title = DIDLParser.parse(alarm.programMetaData).first?.title ?? ""
        return title.isEmpty ? "Music from Sonos" : title
    }

    /// Where an alarm plays: "Bedroom", or "Bedroom + grouped" when it takes its group along.
    func speakersText(of alarm: SonosAlarm) -> String {
        let room = groups.flatMap(\.members).first { $0.id == alarm.roomUUID }?.name ?? "Unknown speaker"
        return alarm.includeLinkedZones ? room + " + grouped" : room
    }

    // MARK: Sleep timer

    /// When the room's sleep timer runs out; nil when none is set. The timer is the speaker's
    /// own, so one set in the Sonos app shows here too, and it works with the phone locked.
    @Published private(set) var sleepEndsAt: Date? {
        didSet {
            // The widget and the Lock Screen show the timer too (2.10).
            guard sleepEndsAt != oldValue, !AppInfo.isRunningTests else { return }
            WidgetKinds.reloadNowPlaying()
            Task { await syncLiveActivity() }
        }
    }

    /// True to bring up the sleep choices: set when the moon on the widget or the Lock Screen
    /// is tapped (a menu can't be opened from code, so those get the same choices as a dialog).
    @Published var showSleepOptions = false

    /// What's remembered about a timer set here, for the fade and for putting the volume back.
    private var sleepFade: SleepTimer.Fade? = AppInfo.isRunningTests ? nil : SleepTimer.Fade.load() {
        didSet { if !AppInfo.isRunningTests { SleepTimer.Fade.save(sleepFade) } }
    }

    /// "End of this track" only makes sense for something with tracks of a known length.
    var canSleepAtEndOfTrack: Bool { !nowPlaying.isStation && nowPlaying.trackPercent != nil }

    func setSleepTimer(minutes: Int) {
        guard let group = selectedGroup else { return }
        startSleepTimer(on: group, fades: true) { minutes * 60 }
    }

    /// More time on a running timer.
    func addToSleepTimer(minutes: Int = SleepTimer.extraMinutes) {
        guard let group = selectedGroup else { return }
        startSleepTimer(on: group, fades: true) {
            (try await SonosController.sleepTimerRemaining(group) ?? 0) + minutes * 60
        }
    }

    /// Stops when the track that's playing ends. No fade: it would talk over the end of the song.
    func sleepAtEndOfTrack() {
        guard let group = selectedGroup else { return }
        startSleepTimer(on: group, fades: false) {
            try await SonosController.secondsLeftInTrack(group).map { max(1, $0) }
        }
    }

    func cancelSleepTimer() {
        guard let group = selectedGroup else { return }
        sleepEndsAt = nil
        Task {
            do {
                try await SonosController.setSleepTimer(group, seconds: nil)
                await refreshSleepTimer()   // puts the volume back if the fade had begun
            } catch {
                report(error)
            }
        }
    }

    private func startSleepTimer(on group: SonosGroup, fades: Bool, length: @escaping () async throws -> Int?) {
        Task {
            do {
                guard let seconds = try await length(), seconds > 0 else { return }
                try await SonosController.setSleepTimer(group, seconds: seconds)
                let room = group.coordinator.name
                // Keep what an earlier fade in this room remembered, so its volume still gets put back.
                var fade = sleepFade?.room == room ? sleepFade : nil
                fade = SleepTimer.Fade(room: room, fades: fades, startVolume: fade?.startVolume, lastSet: fade?.lastSet)
                sleepFade = fade
                if group.coordinator.name == selectedGroup?.coordinator.name {
                    sleepEndsAt = Date().addingTimeInterval(TimeInterval(seconds))
                }
                await refreshSleepTimer()
            } catch {
                report(error)
            }
        }
    }

    /// The slider was moved by hand: no more fading, and nothing to put back.
    private func stopSleepFade() {
        guard var fade = sleepFade, fade.fades || fade.startVolume != nil else { return }
        fade.fades = false
        fade.startVolume = nil
        fade.lastSet = nil
        sleepFade = fade
    }

    /// Every 2 seconds while the app is on screen: reads the speaker's timer for the countdown,
    /// and fades or restores the volume (see SleepTimer.step).
    /// `prefetched`: the poll's read, made while it read what's playing. Used only if it's for
    /// the room still selected; otherwise the timer is read here.
    func refreshSleepTimer(prefetched: SonosController.SleepTimerRead? = nil) async {
        guard let group = selectedGroup, unreachableRoom == nil else { return }
        let remaining: Int?
        var readAt = Date()
        if let prefetched, prefetched.room == group.coordinator.name {
            guard case .success(let value) = prefetched.result else { return }
            remaining = value
            readAt = prefetched.at
        } else {
            do { remaining = try await SonosController.sleepTimerRemaining(group) } catch { return }
            readAt = Date()
        }
        guard group.coordinator.name == selectedGroup?.coordinator.name else { return }
        let ends = remaining.map { readAt.addingTimeInterval(TimeInterval($0)) }
        switch (ends, sleepEndsAt) {
        case (nil, nil): break
        case let (new?, old?) where abs(new.timeIntervalSince(old)) < 3: break   // same timer: don't redraw
        default: sleepEndsAt = ends
        }
        guard let fade = sleepFade, fade.room == group.coordinator.name, Date() >= pendingVolumeUntil else { return }
        let step = SleepTimer.step(fade, remaining: remaining, volume: nowPlaying.volume, isPlaying: nowPlaying.isPlaying)
        if step.fade != sleepFade { sleepFade = step.fade }
        if let volume = step.send, (try? await SonosController.setGroupVolume(group, volume)) != nil {
            nowPlaying.volume = volume
        }
    }

    /// A request we stopped ourselves (a newer tap replaced it): never an error to show.
    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    /// Repeat only applies to the queue (playlists), not radio or books played directly.
    var canRepeat: Bool { nowPlaying.isQueue && !nowPlaying.isStation }

    /// Turns repeat-all on or off, keeping shuffle as it is.
    func toggleRepeat() {
        guard let group = selectedGroup, canRepeat else { return }
        let mode = PlayMode.togglingRepeat(nowPlaying.playMode)
        nowPlaying.playMode = mode
        perform(quietly: true) { try await SonosController.setPlayMode(group, mode) }
    }

    /// Turns shuffle of the playing playlist on or off, keeping repeat as it is.
    func toggleShuffle() {
        guard let group = selectedGroup, canRepeat else { return }
        let mode = PlayMode.togglingShuffle(nowPlaying.playMode)
        nowPlaying.playMode = mode
        perform(quietly: true) { try await SonosController.setPlayMode(group, mode) }
    }

    func toggleMute() {
        guard let group = selectedGroup else { return }
        let muted = !nowPlaying.isMuted
        nowPlaying.isMuted = muted
        perform(quietly: true) { try await SonosController.setGroupMute(group, muted) }
    }

    /// Starts a channel. Remembers the current Source and genre filters so Next and Previous
    /// channel stay inside them; stepping itself passes keepContext so the original filters stick.
    /// `surface` and `reason` are for the listening log: where the tap came from, and why
    /// whatever was playing ended (.fastForward for next/previous Channel).
    func play(_ listen: Listen, on target: SonosGroup? = nil, keepContext: Bool = false,
              from surface: PlayLogEntry.Surface = .app, replacing reason: PlayLogEntry.StopReason = .somethingElse) {
        playAttempt = nil   // a play that stops here has no attempt for Siri to wait on
        guard let group = target ?? selectedGroup else { return }
        let room = group.coordinator.name
        if listen.isDiscontinued { unplayable = listen; return }   // e.g. Google Play Music: no point asking Sonos
        // A favorite artist (Cafe Music BGM channel): every link form failed on Dean's speakers
        // (0.90–0.93), so explain the Top Songs workaround right away instead of retrying.
        if listen.isArtist { unplayable = listen; return }
        if let target { select(target) }
        playLog.started(logChannel(listen), in: logPlace(group), from: surface, replacing: reason)
        if !keepContext || playContext == nil { playContext = currentFilters }
        ChannelMemory.remember(title: listen.title, service: listen.service, room: group.coordinator.name, uri: listen.uri)
        recordWhenListenedTo(listen)
        pendingBind = (listen, nowPlaying.sourceURI)
        lastStartedListen = listen
        nowPlaying.sourceURI = listen.uri
        nowPlaying.title = listen.title
        nowPlaying.artist = ""
        nowPlaying.station = ""
        nowPlaying.albumArtURL = listen.artURL
        nowPlaying.state = .transitioning
        playTask?.cancel()   // a second tap replaces the first, so their retries don't mix (its handler cancels its attempt)
        playGeneration += 1
        let generation = playGeneration
        // The speaker's part on its own, so Siri can wait for just that (2.99), not for the
        // refresh and genre lookup after it.
        let attempt = Task { () -> Result<Void, Error> in
            do { try await playWithRecovery(listen, on: group, generation: generation); return .success(()) }
            catch { return .failure(error) }
        }
        playAttempt = attempt
        playTask = Task {
            do {
                try await withTaskCancellationHandler {
                    try await attempt.value.get()
                } onCancel: {
                    attempt.cancel()
                }
                guard generation == playGeneration else { return }
                checkTuneInPro()
                try? await Task.sleep(for: .milliseconds(400))
                await refreshNowPlaying()
                await learnArtistGenre(of: listen, on: group)
            } catch {
                guard generation == playGeneration, !Task.isCancelled else { return }   // replaced by a newer play
                playLog.stopped(room: room, .error, from: surface)
                let code = (error as? SonosError)?.upnpCode.map { " (error \($0))" } ?? ""
                let tried = recoveryLog.isEmpty ? "" : "\nTried: " + recoveryLog.joined(separator: ", ")
                lastPlayFailure = "\(listen.title)\(code)\n\(listen.uri)\n\(error.localizedDescription)\(tried)"
                // The speaker didn't answer: that's the speaker, not the Channel ("Can't reach" banner).
                if SonosProblems.isUnreachable(error) { noteUnreachable(group, immediately: true); return }
                await refreshNowPlaying()
                if SonosProblems.isSignInProblem(error) { signInNeeded = listen; return }
                // Spotify Free: the speaker refuses to queue it (error 804). Its own alert (2.24).
                if Self.isSpotifyFreeRefusal(error, for: listen) { spotifyRefused = listen; return }
                unplayable = listen   // explained in plain English, never a raw Sonos error
            }
        }
    }

    private var historyTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?
    private var playAttempt: Task<Result<Void, Error>, Never>?

    /// Waits for the play started last to reach the speaker, or fail (Siri runs with the app
    /// unseen and answers only after this, 2.99). False if it failed or never started.
    func waitForPlay() async -> Bool {
        guard let attempt = playAttempt else { return false }
        if case .success = await attempt.value { return true }
        return false
    }
    private var playGeneration = 0

    // MARK: Playlists that won't play

    /// A playlist the speaker refused; ContentView explains and offers to remove it.
    @Published var unplayable: Listen?

    /// The Spotify Channel the speaker just refused with error 804, which usually means a free
    /// Spotify account: those can't be played from here (Dean's system, Dec 13). Drives an alert
    /// with Hide Spotify and Clear Spotify Favorites.
    @Published var spotifyRefused: Listen?

    nonisolated static func isSpotifyFreeRefusal(_ error: Error, for listen: Listen) -> Bool {
        listen.service == SourceFilter.spotify.rawValue && (error as? SonosError)?.upnpCode == "804"
    }

    /// Turns Spotify off under Settings › Sources. Nothing is deleted.
    func hideSpotify() { setSource(SourceFilter.spotify.rawValue, enabled: false) }

    /// Takes every Spotify Channel out of this app's library. Sonos Favorites are left alone.
    func clearSpotifyChannels() {
        for listen in library.listens where listen.service == SourceFilter.spotify.rawValue { library.remove(listen) }
    }
    /// The last failed play, with its URI and the speaker's error, for Settings › Diagnostics.
    @Published var lastPlayFailure = ""

    /// Plays, falling back through PlayRecovery's steps when the speaker refuses. Whatever plays
    /// is remembered. Throws the first error if nothing works, and lists every attempt in
    /// Settings › Diagnostics.
    private func playWithRecovery(_ listen: Listen, on group: SonosGroup, generation: Int) async throws {
        recoveryLog = []
        let recovery = PlayRecovery(
            play: { try await SonosController.play($0, on: group) },
            playDirectly: { try await SonosController.playDirectly($0, on: group) },
            startedPlaying: { await SonosController.startedPlaying(group) },
            favorites: { [self] in
                guard let host = anyHost else { return [] }
                return (try? await SonosController.sonosFavorites(via: host)) ?? []
            },
            accountVariants: { [self] listen, favorites in library.accountVariants(of: listen, also: favorites) }
        )
        let outcome = try await recovery.run(listen) { [self] line in
            if generation == playGeneration { recoveryLog.append(line) }   // not a replaced play's lines
        }
        switch outcome {
        case .asSaved:
            break
        case .favoriteCopy(let fresh):
            library.replaceURI(of: listen, with: fresh)
        case .otherLink(let variant):
            library.replaceURI(of: listen, with: variant)
            lastStartedListen = variant
        }
    }

    /// What playWithRecovery tried on the last play, for Settings › Diagnostics.
    private var recoveryLog: [String] = []

    // MARK: Matching what the speaker reports back to the library

    /// The speaker often reports a different URI than the one we sent (it rewrites TuneIn
    /// stations, for example). After we start something, the first new URI the speaker reports
    /// is remembered as an alias for it, so we can recognize it later, even when it was
    /// started from the Sonos app.
    private var pendingBind: (listen: Listen, previousURI: String)?
    private var lastStartedListen: Listen?
    private var sourceAliases: [String: String] = UserDefaults.standard.dictionary(forKey: Household.key("sourceAliases")) as? [String: String] ?? [:] {
        didSet {
            aliasesVersion &+= 1
            UserDefaults.standard.set(sourceAliases, forKey: Household.key("sourceAliases"))
        }
    }

    private func bindPendingSource(_ np: NowPlaying) {
        guard let pending = pendingBind, !np.sourceURI.isEmpty else { return }
        guard np.sourceURI != pending.previousURI || np.sourceURI == pending.listen.uri else { return }
        pendingBind = nil
        // Queues are shared by every playlist, so only alias direct streams.
        guard !np.sourceURI.hasPrefix("x-rincon-queue:"), np.sourceURI != pending.listen.uri else { return }
        sourceAliases[np.sourceURI] = TuneIn.normalized(pending.listen).uri
    }

    func currentLibraryListen(for sourceURI: String) -> Listen? {
        library.listen(sourceURI) ?? sourceAliases[sourceURI].flatMap { library.listen($0) }
    }

    /// Recent counts a play after 15 seconds; Suggested learns from it after 30 seconds.
    /// Both skip things you flipped past, so quick station-skipping doesn't clutter either.
    private func recordWhenListenedTo(_ listen: Listen) {
        library.upsert(listen)
        historyTask?.cancel()
        historyTask = Task {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, stillPlaying(listen) else { return }
            library.markStarted(listen)

            try? await Task.sleep(for: .seconds(15))  // 30s total
            guard !Task.isCancelled, stillPlaying(listen) else { return }
            library.recordPlay(listen)
        }
    }

    private func stillPlaying(_ listen: Listen) -> Bool {
        let on = isCurrent(listen) || (listen.needsQueue && nowPlaying.sourceURI.hasPrefix("x-rincon-queue:"))
        return on && nowPlaying.isPlaying
    }

    func toggleFavorite(_ listen: Listen) { library.toggleFavorite(listen) }

    func remove(_ listen: Listen) { library.remove(listen) }

    func setGenre(_ genre: Genre?, for listen: Listen) { library.setGenre(genre, for: listen) }

    func genreReason(of listen: Listen) -> String { (library.listen(listen.uri) ?? listen).genreReason }

    func genre(of listen: Listen) -> Genre { library.listen(listen.uri)?.effectiveGenre ?? listen.effectiveGenre }

    func isFavorite(_ listen: Listen) -> Bool { library.listen(listen.uri)?.isFavorite ?? false }

    // MARK: Adding to the library

    /// Saves whatever the current room is playing as a favorite. Returns a message for the user.
    func saveCurrent() async -> String {
        guard let group = selectedGroup else { return "No room selected." }
        do {
            guard let listen = try await SonosController.currentListen(group) else {
                return "This room is playing a queue, for example a playlist started in the Sonos app, and Sonos doesn't say which one it came from, so it can't be saved as a channel. TuneIn channels can be saved this way."
            }
            library.upsert(listen, favorite: true)
            return "Saved \(listen.title) as a favorite channel."
        } catch {
            return error.localizedDescription
        }
    }

    /// One-time import of stations and playlists from Sonos Favorites. Returns how many were added.
    /// How many channels an import added, and how many of them learn their genre from their
    /// artists (whose genre is only a first guess until they play once).
    struct ImportResult {
        var added = 0
        var awaitingGenre = 0

        /// The note to add after "Added N channels." when it applies.
        var genreNote: String { awaitingGenre == 0 ? "" : "\n\n" + ImportResult.genreImprovesNote }

        /// "1 channel" / "3 channels".
        var addedChannels: String { added == 1 ? "1 channel" : "\(added) channels" }

        static let genreImprovesNote = "Mixed genres get more accurate over time. Once you play a Channel the first time, genres may improve based on what it's streaming."
    }

    /// Favorites still waiting for their first play to learn a genre from their artists
    /// (and with no genre you set). Used by the reload buttons in Settings.
    var favoritesAwaitingGenre: Int {
        library.listens.filter {
            $0.isFavorite && $0.learnsGenreFromArtists && $0.kind == .playlist && $0.artistGenreChecked == nil && $0.genre == nil
        }.count
    }

    func importSonosFavorites() async -> ImportResult {
        var result = ImportResult()
        guard let host = anyHost,
              let favorites = try? await SonosController.sonosFavorites(via: host) else { return result }
        let imported = library.importFavorites(favorites)
        result.added = imported.added
        result.awaitingGenre = imported.awaitingGenre
        SonosController.lastSkippedFavorites += imported.notes
        return result
    }

    /// Clears the app's favorites and reloads them from Sonos Favorites. Fetches first, so a
    /// failure leaves the library untouched. Returns the new favorite count, or nil on failure.
    func clearFavoritesAndReload() async -> Int? {
        guard let host = anyHost,
              let favorites = try? await SonosController.sonosFavorites(via: host) else { return nil }
        let count = library.replaceFavorites(with: favorites)
        await relearnAfterReload()
        return count
    }

    /// After a reload, look stations up on TuneIn again (their learned genres were cleared).
    private func relearnAfterReload() async {
        lookedUpLogos = false
        await lookUpStationsOnTuneIn()
    }

    /// Same, but keeps favorites that were added in this app (and their genres).
    func clearSonosFavoritesAndReload() async -> Int? {
        guard let host = anyHost,
              let favorites = try? await SonosController.sonosFavorites(via: host) else { return nil }
        let count = library.replaceSonosFavorites(with: favorites)
        await relearnAfterReload()
        return count
    }

    // MARK: Grouping

    var allPlayers: [SonosPlayer] {
        var seen = Set<String>()
        return groups.flatMap(\.members)
            .filter { seen.insert($0.name).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func setRoom(_ player: SonosPlayer, inSelectedGroup include: Bool) {
        guard let group = selectedGroup else { return }
        setRoom(player, inGroupLedBy: group.coordinator, include: include)
    }

    /// Grouping changes still being sent to the speakers (Rooms shows a spinner while above 0).
    @Published private(set) var regroupsInFlight = 0
    private var regroupChain: Task<Void, Never>?

    /// Runs grouping changes one after another, in the order they were tapped. Two at once can
    /// undo each other (a speaker starting a new group drops whoever just joined it), and each
    /// one needs the groups as the one before left them. They keep running after the screen
    /// that started them closes.
    private func enqueueRegroup(_ work: @escaping @MainActor () async -> Void) {
        noteOwnRegroup()
        regroupsInFlight += 1
        let previous = regroupChain
        regroupChain = Task {
            await previous?.value
            noteOwnRegroup()
            await work()
            regroupsInFlight -= 1
        }
    }

    /// Controls this room (and whatever group it's in, or is about to be in).
    func selectRoom(named room: String) {
        guard room != selectedRoomName else { return }
        noteOwnRegroup()
        selectedRoomName = room
        nowPlaying = NowPlaying()
        lastStartedListen = nil
        playContext = nil
        Task { await refreshNowPlaying() }
    }

    /// Adds `player` to (or removes it from) the group whose coordinator is `coordinator`.
    func setRoom(_ player: SonosPlayer, inGroupLedBy coordinator: SonosPlayer, include: Bool) {
        enqueueRegroup { [self] in
            do {
                if include {
                    // A speaker inside another group leaves it first, to lead a new group.
                    if !groups.contains(where: { $0.coordinator.name == coordinator.name }) {
                        try await SonosController.ungroup(coordinator)
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    try await SonosController.join(player, to: coordinator)
                    await capJoinVolume(player)
                } else {
                    try await SonosController.ungroup(player)
                }
                try? await Task.sleep(for: .milliseconds(600))
                await refreshGroups()
            } catch { report(error) }
        }
    }

    /// A speaker that just joined a group is turned down to the "max volume when joining" setting.
    private func capJoinVolume(_ player: SonosPlayer) async {
        guard let current = try? await SonosController.playerVolume(player),
              let capped = GroupPresets.cappedVolume(current: current.0, cap: GroupPresets.maxJoinVolume) else { return }
        try? await SonosController.setPlayerVolume(player, capped)
    }

    /// Turns down any speaker in the selected group that's above the max volume (for example,
    /// raised from the widget or the Sonos app). Runs every 30 seconds while the app is open.
    func enforceMaxVolume() async {
        let cap = GroupPresets.maxVolume
        guard cap < 100, let group = selectedGroup else { return }
        for player in group.members {
            if let current = try? await SonosController.playerVolume(player), current.0 > cap {
                try? await SonosController.setPlayerVolume(player, cap)
            }
        }
    }

    // MARK: iCloud sync

    /// Connects "Sync and backup via iCloud" to the library and settings. Called once at launch.
    func startICloudSync() {
        let sync = ICloudSync.shared
        sync.local = { [unowned self] in
            ICloudSync.Local(library: self.library.syncSnapshot,
                             playLog: self.playLog.entries, weatherLog: self.weatherLog.entries)
        }
        sync.apply = { [unowned self] merged, settingsChanged in
            self.library.applySync(merged.library)
            // The logs: drop what another device cleared, then add the lines this one lacks.
            if let cleared = merged.library.logsCleared {
                self.playLog.removeFinished(through: cleared)
                self.weatherLog.remove(through: cleared)
            }
            self.playLog.merge(merged.playLog ?? [])
            self.weatherLog.merge(merged.weatherLog ?? [])
            if settingsChanged { self.presets = GroupPresets.all; self.objectWillChange.send() }
            self.refreshOrdering()
        }
        sync.start()
    }

    // MARK: Backup

    /// Everything worth keeping, as a file to save in Files (iCloud Drive, for example).
    func makeBackup() -> (BackupDocument, String)? {
        var backup = Backup.current(library)
        backup.playLog = playLog.entries
        backup.weatherLog = weatherLog.entries
        guard let data = try? backup.encoded() else { return nil }
        return (BackupDocument(data: data), backup.fileName)
    }

    /// Restores a backup file, merging it in. Returns a short note for the screen.
    func restoreBackup(from url: URL) -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let backup = try? Backup.decode(data) else {
            return "That file isn't a SonosDriver backup."
        }
        if backup.isFromAnotherSystem { return Messages.text(.noteBackupOtherSystem) }
        let added = backup.restore(into: &library)
        playLog.merge(backup.playLog ?? [])
        weatherLog.merge(backup.weatherLog ?? [])
        presets = GroupPresets.all
        refreshOrdering()
        return "Restored \(backup.listens.count) channels (\(added) new) and \(backup.presets.count) presets."
    }

    // MARK: Grouping presets

    /// A group's name: the preset's name when the group is exactly a preset's rooms
    /// ("Downstairs"), otherwise "Kitchen + 2".
    func name(of group: SonosGroup) -> String {
        GroupPresets.preset(matching: group.members.map(\.name), in: presets)?.name ?? group.displayName
    }

    /// The preset the selected group exactly matches, if any (highlighted in Rooms).
    var activePreset: GroupPreset? {
        selectedGroup.flatMap { GroupPresets.preset(matching: $0.members.map(\.name), in: presets) }
    }

    /// The selected group's name, or nil when nothing is selected.
    var selectedGroupName: String? { selectedGroup.map(name(of:)) }

    @Published var presets: [GroupPreset] = GroupPresets.all {
        didSet {
            ICloudSync.shared.requestSync()
            if !AppInfo.isRunningTests { updateSiriNames() }   // Siri hears preset names too (2.99)
        }
    }

    /// Saves the selected group's rooms as a preset, with each room's volume right now.
    func savePreset(named name: String, group: SonosGroup? = nil) {
        guard let group = group ?? selectedGroup else { return }
        let rooms = [group.coordinator.name] + group.members.map(\.name).filter { $0 != group.coordinator.name }
        Task {
            var volumes: [String: Int] = [:]
            for player in group.members where volumes[player.name] == nil {
                if let volume = try? await SonosController.playerVolume(player) { volumes[player.name] = volume.0 }
            }
            // A speaker that didn't answer has no saved volume; the preset leaves it alone.
            GroupPresets.save(name: name, rooms: rooms, volumes: volumes.isEmpty ? nil : volumes)
            presets = GroupPresets.all
        }
    }

    func renamePreset(_ preset: GroupPreset, to name: String) {
        GroupPresets.rename(preset.id, to: name)
        presets = GroupPresets.all
    }

    func updatePreset(_ preset: GroupPreset, name: String, rooms: [String], volumes: [String: Int]) {
        GroupPresets.update(preset.id, name: name, rooms: rooms, volumes: volumes)
        presets = GroupPresets.all
    }

    func deletePreset(_ preset: GroupPreset) {
        GroupPresets.delete(preset.id)
        presets = GroupPresets.all
    }

    /// Regroups the speakers to match the preset. Whatever the selected group is playing moves
    /// along with them; if nothing is playing, it only regroups (it never starts music).
    /// Each room goes back to the volume saved with the preset (never above Max volume); a
    /// preset saved without volumes leaves them alone, apart from the usual joining cap.
    func applyPreset(_ preset: GroupPreset) {
        Task { await applyPresetNow(preset) }
    }

    /// The same, finishing once the speakers are regrouped (Siri waits on it before playing, 2.99).
    func applyPresetNow(_ preset: GroupPreset) async {
        noteOwnRegroup()
        await refreshGroups()
        let players = allPlayers
        func player(_ name: String) -> SonosPlayer? { players.first { $0.name == name } }
        let current = groups.map { group in [group.coordinator.name] + group.members.map(\.name).filter { $0 != group.coordinator.name } }
        let playing = nowPlaying.isPlaying ? groups.firstIndex { $0.id == selectedGroup?.id } : nil
        guard let plan = GroupPresets.plan(rooms: preset.rooms, groups: current, playing: playing) else { return }
        // Volumes first, so a loud speaker is already turned down when it joins.
        for p in players {
            if let volume = preset.volume(for: p.name) { try? await SonosController.setPlayerVolume(p, volume) }
        }
        do {
            for step in plan.steps {
                switch step {
                case .join(let room, let leader):
                    guard let p = player(room), let l = player(leader) else { continue }
                    try await SonosController.join(p, to: l)
                    if preset.volume(for: room) == nil { await capJoinVolume(p) }
                case .handOff(let from, let to):
                    guard let f = player(from), let t = player(to) else { continue }
                    try? await Task.sleep(for: .milliseconds(600))   // let a just-joined leader settle
                    try await SonosController.handOff(from: f, to: t)
                    try? await Task.sleep(for: .milliseconds(800))
                case .ungroup(let room):
                    guard let p = player(room) else { continue }
                    try await SonosController.ungroup(p)
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            selectedRoomName = plan.leader
            try? await Task.sleep(for: .milliseconds(800))
            await refreshGroups()
            await refreshNowPlaying()
        } catch { report(error) }
    }

    /// Takes `old`, a group's primary speaker, out of its group and makes `heir` the primary, so
    /// the music keeps playing. Queued behind any joins still running, so the heir may be a
    /// speaker that was only just switched on.
    func handOffPrimary(from old: SonosPlayer, to heir: SonosPlayer) {
        if selectedRoomName == old.name { selectedRoomName = heir.name }   // keep controlling this group
        enqueueRegroup { [self] in
            do {
                do {
                    try await SonosController.handOff(from: old, to: heir)
                } catch {
                    try await SonosController.ungroup(old)   // fallback if the speaker refuses the handoff
                }
                try? await Task.sleep(for: .milliseconds(800))
                await refreshGroups()
            } catch { report(error) }
        }
    }

    /// Takes the group's primary speaker out of the group. Another speaker in the group becomes
    /// the primary first, so the music keeps playing. Returns the new primary, or nil when the
    /// primary is the only speaker in the group (it can't be turned off then).
    @discardableResult
    func removePrimary(of group: SonosGroup) -> SonosPlayer? {
        let old = group.coordinator
        // Skip parts of the same room (stereo pair, Sub), which share the room name.
        guard let heir = group.members.first(where: { $0.name != old.name }) else { return nil }
        if selectedRoomName == old.name { selectedRoomName = heir.name }   // keep controlling this group
        Task {
            do {
                do {
                    try await SonosController.handOff(from: old, to: heir)
                } catch {
                    try await SonosController.ungroup(old)   // fallback if the speaker refuses the handoff
                }
                try? await Task.sleep(for: .milliseconds(800))
                await refreshGroups()
            } catch { report(error) }
        }
        return heir
    }

    // MARK: Helpers

    /// Runs a control. Quiet controls (mute, repeat: things you tap quickly and can see) retry
    /// once and then just show the speakers' real state again, with no alert.
    private func perform(quietly: Bool = false, _ action: @escaping () async throws -> Void) {
        Task {
            do {
                do {
                    try await action()
                } catch let error where quietly && !Self.isCancellation(error) {
                    try? await Task.sleep(for: .milliseconds(800))
                    try await action()
                }
                checkTuneInPro()
                try? await Task.sleep(for: .milliseconds(400))
                await refreshNowPlaying()
            } catch {
                if quietly {
                    lastErrorDetail = SonosProblems.detail(error)
                    if SonosProblems.isUnreachable(error), let group = selectedGroup { noteUnreachable(group, immediately: true) }
                    await refreshNowPlaying()
                } else {
                    report(error)
                }
            }
        }
    }

    // MARK: TuneIn Pro account

    /// True when the alert asking you to reauthorize TuneIn in the Sonos app should show.
    @Published var showTuneInReauthorize = false
    private var tuneInAlertShown = false

    /// Third-party apps can't reauthorize a Sonos music service account: Sonos keeps those
    /// logins on the speakers and only its own app can renew them. So when the speaker refuses
    /// your Pro account, the station still plays through free TuneIn (with ads), and we explain
    /// how to fix it, once per launch.
    private func checkTuneInPro() {
        guard SonosController.tuneInProRefused, !tuneInAlertShown else { return }
        tuneInAlertShown = true
        showTuneInReauthorize = true
    }

    /// Opens the Sonos app, or its App Store page if this iPhone can't open it directly.
    func openSonosApp() {
        let candidates = ["sonos://", "sonos2://"].compactMap(URL.init(string:))
        if let url = candidates.first(where: { UIApplication.shared.canOpenURL($0) }) {
            UIApplication.shared.open(url)
        } else if let store = URL(string: "https://apps.apple.com/app/id1488977981") {
            UIApplication.shared.open(store)
        }
    }

    /// A control that failed after a tap: the banner if the speakers didn't answer, otherwise a
    /// plain‑English alert. The technical details go to Diagnostics.
    func report(_ error: Error) {
        if Self.isCancellation(error) { return }   // replaced by a newer tap; nothing went wrong
        lastErrorDetail = SonosProblems.detail(error)
        if SonosProblems.isUnreachable(error), let group = selectedGroup {
            noteUnreachable(group, immediately: true)
            return
        }
        lastError = SonosProblems.plainEnglish(error)
    }
}
