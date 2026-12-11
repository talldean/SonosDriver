import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum ConnectionState: Equatable {
        case searching
        case connected
        case failed(String)
    }

    @Published var connection: ConnectionState = .searching
    @Published var groups: [SonosGroup] = []
    @Published var nowPlaying = NowPlaying()
    @Published var library = LibraryStore()
    @Published var lastError: String?

    private static let defaults = UserDefaults.standard
    @Published var selectedRoomName = UserDefaults.standard.string(forKey: "selectedRoomName") ?? "" {
        didSet { Self.defaults.set(selectedRoomName, forKey: "selectedRoomName") }
    }
    private var lastKnownHost: String {
        get { Self.defaults.string(forKey: "lastKnownHost") ?? "" }
        set { Self.defaults.set(newValue, forKey: "lastKnownHost") }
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
        connection = .searching
        Self.defaults.removeObject(forKey: "manualHost") // old manual-IP setting, no longer used
        let saved = [lastKnownHost].filter { !$0.isEmpty }
        for host in saved {
            if await tryConnect(host) { return }
        }
        let discovered = await SonosDiscovery.discover()
        for host in discovered where !saved.contains(host) {
            if await tryConnect(host) { return }
        }

        connection = .failed("Couldn't find any Sonos speakers. Make sure you're on home Wi‑Fi and Local Network access is on for this app in Settings.")
    }

    private func tryConnect(_ host: String) async -> Bool {
        guard let found = try? await SonosController.fetchGroups(via: host), !found.isEmpty else { return false }
        groups = found
        lastKnownHost = host
        if selectedRoomName.isEmpty || selectedGroup?.members.contains(where: { $0.name == selectedRoomName }) != true {
            selectedRoomName = found.first?.coordinator.name ?? ""
        }
        connection = .connected
        startPolling()
        return true
    }

    func refreshGroups() async {
        guard let host = selectedGroup?.coordinator.host ?? anyHost else { return }
        if let found = try? await SonosController.fetchGroups(via: host), !found.isEmpty {
            groups = found
        }
    }

    // MARK: Polling

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                await self?.refreshNowPlaying()
                if tick % 15 == 0 { await self?.refreshGroups() }
                tick += 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refreshNowPlaying() async {
        guard let group = selectedGroup else { return }
        guard var np = try? await SonosController.nowPlaying(group) else { return }
        bindPendingSource(np)
        // Prefer the station's name as it appears in your library.
        if let listen = currentLibraryListen(for: np.sourceURI), listen.kind == .station {
            np.title = listen.title
            if np.artist == listen.title { np.artist = "" }
            np.album = ""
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
    }

    // MARK: Controls

    func select(_ group: SonosGroup) {
        selectedRoomName = group.coordinator.name
        nowPlaying = NowPlaying()
        lastStartedListen = nil
        Task { await refreshNowPlaying() }
    }

    func togglePlay() {
        guard let group = selectedGroup else { return }
        let playing = nowPlaying.isPlaying
        nowPlaying.state = playing ? .paused : .playing
        perform {
            if playing { try await SonosController.pause(group) } else { try await SonosController.play(group) }
        }
    }

    /// Genre chosen with the home screen chips (nil = All). Lives here so the
    /// now-playing bar's favorite buttons can follow the same filter.
    @Published var genreFilter: Genre?

    /// Favorites in the order shown on the home screen, honoring the Source and genre filters.
    /// The favorite buttons on the now-playing bar step through this list.
    var favoritesInView: [Listen] {
        let source = SourceFilter(rawValue: UserDefaults.standard.string(forKey: "sourceFilter") ?? "") ?? .all
        return library.filtered(by: source).filtered(by: genreFilter).favoritesByGenre.flatMap(\.1)
    }

    /// "2 of 7" when what's playing is one of the favorites in view.
    /// The music service playing now, such as "YouTube Music" or "TuneIn Radio". Empty when unknown.
    var nowPlayingSource: String {
        guard !nowPlaying.sourceURI.isEmpty else { return "" }
        let service = library.listens.first(where: isCurrent)?.service
            ?? Listen.service(uri: nowPlaying.sourceURI, metadata: "", hint: "")
        switch service {
        case "TuneIn": return "TuneIn Radio"
        case "Other": return ""
        default: return service
        }
    }

    /// Track skip only means something for playlists; stations hide those buttons.
    var canSkipTracks: Bool { !nowPlaying.isStation }

    func next() {
        guard let group = selectedGroup else { return }
        perform { try await SonosController.next(group) }
    }

    func previous() {
        guard let group = selectedGroup else { return }
        perform { try await SonosController.previous(group) }
    }

    func nextFavorite() { stepFavorite(by: 1) }
    func previousFavorite() { stepFavorite(by: -1) }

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

    private func stepFavorite(by step: Int) {
        let favorites = favoritesInView
        guard !favorites.isEmpty else { return }
        let current = favorites.firstIndex(where: isCurrent)
        let next: Int
        if let current {
            next = (current + step + favorites.count) % favorites.count
        } else {
            next = step > 0 ? 0 : favorites.count - 1
        }
        play(favorites[next])
    }

    func setVolume(_ volume: Int) {
        guard let group = selectedGroup else { return }
        nowPlaying.volume = volume
        pendingVolumeUntil = Date().addingTimeInterval(3)
        volumeTask?.cancel()
        volumeTask = Task {
            try? await Task.sleep(for: .milliseconds(150))  // debounce slider drags
            guard !Task.isCancelled else { return }
            do { try await SonosController.setGroupVolume(group, volume) } catch { report(error) }
        }
    }

    func toggleMute() {
        guard let group = selectedGroup else { return }
        let muted = !nowPlaying.isMuted
        nowPlaying.isMuted = muted
        perform { try await SonosController.setGroupMute(group, muted) }
    }

    func play(_ listen: Listen, on target: SonosGroup? = nil) {
        guard let group = target ?? selectedGroup else { return }
        if let target { select(target) }
        recordWhenListenedTo(listen)
        pendingBind = (listen, nowPlaying.sourceURI)
        lastStartedListen = listen
        nowPlaying.sourceURI = listen.uri
        nowPlaying.title = listen.title
        nowPlaying.artist = ""
        nowPlaying.albumArtURL = listen.artURL
        nowPlaying.state = .transitioning
        perform { try await SonosController.play(listen, on: group) }
    }

    private var historyTask: Task<Void, Never>?

    // MARK: Matching what the speaker reports back to the library

    /// The speaker often reports a different URI than the one we sent (it rewrites TuneIn
    /// stations, for example). After we start something, the first new URI the speaker reports
    /// is remembered as an alias for it, so we can recognize it later, even when it was
    /// started from the Sonos app.
    private var pendingBind: (listen: Listen, previousURI: String)?
    private var lastStartedListen: Listen?
    private var sourceAliases: [String: String] = UserDefaults.standard.dictionary(forKey: "sourceAliases") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(sourceAliases, forKey: "sourceAliases") }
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
    func importSonosFavorites() async -> Int {
        guard let host = anyHost,
              let favorites = try? await SonosController.sonosFavorites(via: host) else { return 0 }
        var added = 0
        for listen in favorites where listen.kind != .other && !library.contains(listen.uri) {
            library.upsert(listen, favorite: true)
            added += 1
        }
        return added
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

    /// Adds `player` to (or removes it from) the group whose coordinator is `coordinator`.
    func setRoom(_ player: SonosPlayer, inGroupLedBy coordinator: SonosPlayer, include: Bool) {
        Task {
            do {
                if include {
                    try await SonosController.join(player, to: coordinator)
                } else {
                    try await SonosController.ungroup(player)
                }
                try? await Task.sleep(for: .milliseconds(600))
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

    private func perform(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
                checkTuneInPro()
                try? await Task.sleep(for: .milliseconds(400))
                await refreshNowPlaying()
            } catch {
                report(error)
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

    private func report(_ error: Error) {
        lastError = error.localizedDescription
    }
}
