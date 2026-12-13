import Foundation

/// High-level Sonos commands over the local UPnP API.
/// Transport and group volume commands go to the group's coordinator.
struct SonosController {

    // MARK: Topology

    static func fetchGroups(via host: String) async throws -> [SonosGroup] {
        let result = try await SOAPClient(host: host).call(.zoneGroupTopology, "GetZoneGroupState")
        let raw = ZoneGroupParser.parse(result["ZoneGroupState"] ?? "")
        return raw.compactMap { group -> SonosGroup? in
            let visible = group.members.filter { !$0.invisible }
            guard let coord = group.members.first(where: { $0.uuid == group.coordinator }) else { return nil }
            let members = visible.map { SonosPlayer(id: $0.uuid, name: $0.name, host: $0.host) }
            guard !members.isEmpty else { return nil }  // e.g. a lone Sub or Boost
            return SonosGroup(id: group.id,
                              coordinator: SonosPlayer(id: coord.uuid, name: coord.name, host: coord.host),
                              members: members)
        }
        .sorted { $0.coordinator.name.localizedCaseInsensitiveCompare($1.coordinator.name) == .orderedAscending }
    }

    // MARK: Transport

    static func play(_ group: SonosGroup) async throws {
        try await SOAPClient(host: group.coordinator.host).call(.avTransport, "Play", [("InstanceID", "0"), ("Speed", "1")])
    }

    static func pause(_ group: SonosGroup) async throws {
        try await SOAPClient(host: group.coordinator.host).call(.avTransport, "Pause", [("InstanceID", "0")])
    }

    /// For sources that can't pause (TV, line-in): stopping works where pausing doesn't.
    static func stop(_ group: SonosGroup) async throws {
        try await SOAPClient(host: group.coordinator.host).call(.avTransport, "Stop", [("InstanceID", "0")])
    }

    /// Pause, or Stop when the speaker refuses to pause (Siri's stop, 3.06).
    static func pauseOrStop(_ group: SonosGroup) async throws {
        do {
            try await pause(group)
        } catch let error where !SonosProblems.isUnreachable(error) {
            try await stop(group)
        }
    }

    static func next(_ group: SonosGroup) async throws {
        try await SOAPClient(host: group.coordinator.host).call(.avTransport, "Next", [("InstanceID", "0")])
    }

    static func previous(_ group: SonosGroup) async throws {
        try await SOAPClient(host: group.coordinator.host).call(.avTransport, "Previous", [("InstanceID", "0")])
    }

    static func setPlayMode(_ group: SonosGroup, _ mode: String) async throws {
        try await SOAPClient(host: group.coordinator.host).call(.avTransport, "SetPlayMode",
                                                                 [("InstanceID", "0"), ("NewPlayMode", mode)])
    }

    // MARK: Sleep timer

    /// Seconds left on the group's own sleep timer; nil when none is set.
    static func sleepTimerRemaining(_ group: SonosGroup) async throws -> Int? {
        let reply = try await SOAPClient(host: group.coordinator.host)
            .call(.avTransport, "GetRemainingSleepTimerDuration", [("InstanceID", "0")])
        return SleepTimer.remaining(reply["RemainingSleepTimerDuration"] ?? "")
    }

    /// One poll's sleep-timer read, for the room it was read in.
    struct SleepTimerRead {
        var room: String
        var result: Result<Int?, Error>
        /// When the speaker answered: the countdown is worked out from this, not from when the
        /// rest of the poll finished.
        var at = Date()
    }

    /// Reads the timer without throwing, so the poll can start it alongside the rest. nil group: nothing read.
    static func sleepTimerRead(_ group: SonosGroup?) async -> SleepTimerRead? {
        guard let group else { return nil }
        do {
            let remaining = try await sleepTimerRemaining(group)
            return SleepTimerRead(room: group.coordinator.name, result: .success(remaining), at: Date())
        } catch {
            return SleepTimerRead(room: group.coordinator.name, result: .failure(error), at: Date())
        }
    }

    /// Sets the group's sleep timer: the speaker pauses itself when it runs out. nil turns it off.
    static func setSleepTimer(_ group: SonosGroup, seconds: Int?) async throws {
        try await SOAPClient(host: group.coordinator.host)
            .call(.avTransport, "ConfigureSleepTimer",
                  [("InstanceID", "0"), ("NewSleepTimerDuration", seconds.map(SleepTimer.clock) ?? "")])
    }

    /// Seconds until the current track ends; nil for radio.
    static func secondsLeftInTrack(_ group: SonosGroup) async throws -> Int? {
        let position = try await SOAPClient(host: group.coordinator.host)
            .call(.avTransport, "GetPositionInfo", [("InstanceID", "0")])
        return SleepTimer.secondsLeft(position: position["RelTime"] ?? "", duration: position["TrackDuration"] ?? "")
    }

    // MARK: Volume (whole group)

    static func groupVolume(_ group: SonosGroup) async throws -> (Int, Bool) {
        let client = SOAPClient(host: group.coordinator.host)
        let vol = try await client.call(.groupRenderingControl, "GetGroupVolume", [("InstanceID", "0")])
        let mute = try await client.call(.groupRenderingControl, "GetGroupMute", [("InstanceID", "0")])
        return (Int(vol["CurrentVolume"] ?? "") ?? 0, mute["CurrentMute"] == "1")
    }

    static func setGroupVolume(_ group: SonosGroup, _ volume: Int) async throws {
        let client = SOAPClient(host: group.coordinator.host)
        // Snapshot keeps the relative balance between rooms when changing group volume.
        try await client.call(.groupRenderingControl, "SnapshotGroupVolume", [("InstanceID", "0")])
        try await client.call(.groupRenderingControl, "SetGroupVolume",
                              [("InstanceID", "0"), ("DesiredVolume", String(GroupPresets.limited(volume)))])
    }

    // MARK: Volume (one speaker)

    static func playerVolume(_ player: SonosPlayer) async throws -> (Int, Bool) {
        let client = SOAPClient(host: player.host)
        let vol = try await client.call(.renderingControl, "GetVolume", [("InstanceID", "0"), ("Channel", "Master")])
        let mute = try await client.call(.renderingControl, "GetMute", [("InstanceID", "0"), ("Channel", "Master")])
        return (Int(vol["CurrentVolume"] ?? "") ?? 0, mute["CurrentMute"] == "1")
    }

    static func playerMuted(_ player: SonosPlayer) async throws -> Bool {
        let mute = try await SOAPClient(host: player.host).call(.renderingControl, "GetMute", [("InstanceID", "0"), ("Channel", "Master")])
        return mute["CurrentMute"] == "1"
    }

    static func setPlayerVolume(_ player: SonosPlayer, _ volume: Int) async throws {
        try await SOAPClient(host: player.host).call(.renderingControl, "SetVolume", [
            ("InstanceID", "0"), ("Channel", "Master"), ("DesiredVolume", String(GroupPresets.limited(volume))),
        ])
    }

    static func setPlayerMute(_ player: SonosPlayer, _ muted: Bool) async throws {
        try await SOAPClient(host: player.host).call(.renderingControl, "SetMute", [
            ("InstanceID", "0"), ("Channel", "Master"), ("DesiredMute", muted ? "1" : "0"),
        ])
    }

    static func setGroupMute(_ group: SonosGroup, _ muted: Bool) async throws {
        try await SOAPClient(host: group.coordinator.host).call(.groupRenderingControl, "SetGroupMute",
                                                                 [("InstanceID", "0"), ("DesiredMute", muted ? "1" : "0")])
    }

    // MARK: Now playing

    /// One poll's reads, all sent at once (2.97, code-health finding 5): the poll takes as long as
    /// the slowest call, not all of them added up. GetTransportInfo and GetPositionInfo are
    /// required (they decide whether the room is reachable); the rest are best effort.
    static func nowPlaying(_ group: SonosGroup) async throws -> NowPlaying {
        let client = SOAPClient(host: group.coordinator.host)
        async let transportReply = client.call(.avTransport, "GetTransportInfo", [("InstanceID", "0")])
        async let positionReply = client.call(.avTransport, "GetPositionInfo", [("InstanceID", "0")])
        async let mediaReply = client.call(.avTransport, "GetMediaInfo", [("InstanceID", "0")])
        async let settingsReply = client.call(.avTransport, "GetTransportSettings", [("InstanceID", "0")])
        async let volumeReply = groupVolume(group)
        // Like the Sonos app, the main bar shows muted only when every speaker in the group is muted.
        async let everyMemberMuted = membersMuted(group)
        let transport = try await transportReply
        let position = try await positionReply
        let media = try? await mediaReply
        let playMode = (try? await settingsReply)?["PlayMode"] ?? ""
        var np = describe(transport: transport, position: position, media: media ?? [:], playMode: playMode,
                          host: group.coordinator.host)
        if let volume = try? await volumeReply {
            np.volume = volume.0
            np.isMuted = volume.1
        }
        if let muted = await everyMemberMuted { np.isMuted = muted }
        return np
    }

    /// For a group of two or more: true unless a speaker says it isn't muted. One that doesn't
    /// answer doesn't count against it. All asked at once. nil for a single speaker.
    static func membersMuted(_ group: SonosGroup) async -> Bool? {
        guard group.members.count > 1 else { return nil }
        return await withTaskGroup(of: Bool?.self) { asks in
            for player in group.members { asks.addTask { try? await playerMuted(player) } }
            var all = true
            for await muted in asks where muted == false { all = false }
            return all
        }
    }

    /// What's playing, worked out from the speaker's replies (GetTransportInfo, GetPositionInfo,
    /// GetMediaInfo): the title and the lines under it, for a playlist or a radio station.
    /// Split from the network calls so tests can feed it captured replies.
    static func describe(transport: [String: String], position: [String: String], media: [String: String],
                         playMode: String, host: String) -> NowPlaying {
        var np = NowPlaying()
        np.state = PlaybackState(rawValue: transport["CurrentTransportState"] ?? "") ?? .unknown
        np.sourceURI = media["CurrentURI"] ?? ""
        np.trackURI = position["TrackURI"] ?? ""
        np.trackCount = Int(media["NrTracks"] ?? "") ?? 0
        np.playMode = playMode
        np.trackNumber = Int(position["Track"] ?? "") ?? 0
        np.trackPercent = NowPlaying.percent(position: position["RelTime"] ?? "", duration: position["TrackDuration"] ?? "")
        let source = DIDLParser.parse(media["CurrentURIMetaData"] ?? "").first   // the station / container
        let track = DIDLParser.parse(position["TrackMetaData"] ?? "").first
        let streamContent = track?.streamContent ?? ""
        np.raw = [
            ("Source URI", np.sourceURI),
            ("Source title", source?.title ?? ""),
            ("Track URI", position["TrackURI"] ?? ""),
            ("Track title", track?.title ?? ""),
            ("Track artist", track?.creator ?? ""),
            ("Track album", track?.album ?? ""),
            ("Stream content", streamContent),
            ("Duration", position["TrackDuration"] ?? ""),
            ("Play mode", np.playMode),
            ("TuneIn route", lastTuneInRoute),
        ]

        // The words are worked out in Shared/PlayingText, the same way the widget does.
        let lines = PlayingText.lines(sourceURI: np.sourceURI, source: source, track: track)
        np.title = lines.title
        np.artist = lines.artist
        np.album = lines.album
        np.station = lines.station
        if lines.isRadio {
            np.albumArtURL = absoluteURL(source?.albumArtURI ?? track?.albumArtURI, host: host)
        } else if let track {
            np.albumArtURL = absoluteURL(track.albumArtURI ?? source?.albumArtURI, host: host)
        }
        return np
    }

    /// The ID of the Sonos system this speaker belongs to ("Sonos_abc…"), which every speaker in
    /// it shares. Asked two ways, since older speakers answer only the second. nil if neither works.
    static func householdID(via host: String) async -> String? {
        if let id = try? await SOAPClient(host: host).call(.deviceProperties, "GetHouseholdID")["CurrentHouseholdID"],
           !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return id.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let url = URL(string: "http://\(host):1400/status/zp") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.httpMethod = "GET"
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let body = String(data: data, encoding: .utf8) else { return nil }
        return householdID(inStatusPage: body)
    }

    /// Reads <HouseholdControlID>Sonos_abc…</HouseholdControlID> out of a speaker's /status/zp page.
    static func householdID(inStatusPage body: String) -> String? {
        guard let start = body.range(of: "<HouseholdControlID>"),
              let end = body.range(of: "</HouseholdControlID>", range: start.upperBound..<body.endIndex) else { return nil }
        let id = body[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty ? nil : id
    }

    // MARK: Sonos Favorites (one-time import source)

    static func sonosFavorites(via host: String) async throws -> [Listen] {
        // A speaker hands out a long list in pages, however many are asked for, so keep asking
        // from where the last answer stopped until it has given them all (2.77).
        let client = SOAPClient(host: host)
        var items: [DIDLItem] = []
        var seen = Set<String>()
        var start = 0   // by the speaker's count, which can include favorites it leaves out of the answer
        var total = "?"
        for _ in 0..<50 {   // 50 pages is far more than any home has; a guard against a speaker that never finishes
            let result = try await client.call(.contentDirectory, "Browse", [
                ("ObjectID", "FV:2"),
                ("BrowseFlag", "BrowseDirectChildren"),
                ("Filter", "*"),
                ("StartingIndex", String(start)),
                ("RequestedCount", "500"),
                ("SortCriteria", ""),
            ])
            let page = DIDLParser.parse(result["Result"] ?? "")
            // Only favorites not already read (2.79): a speaker that repeats part of the list
            // must not make them look saved twice. One without an ID always counts as new.
            let fresh = page.filter { $0.id.isEmpty || seen.insert($0.id).inserted }
            items += fresh
            start += max(Int(result["NumberReturned"] ?? "") ?? 0, page.count)
            total = result["TotalMatches"] ?? total
            guard !fresh.isEmpty, let all = Int(total), start < all else { break }
        }
        let read = readFavorites(items: items, total: total, returned: String(items.count), host: host)
        lastSkippedFavorites = read.notes
        return read.listens
    }

    /// Turns the speaker's reply to "list Sonos Favorites" into channels, plus the notes shown
    /// in Settings › Diagnostics: a count line first, then one note per favorite that was
    /// skipped or needed special handling. Split from the network call so tests can cover it.
    static func readFavorites(from result: [String: String], host: String) -> (listens: [Listen], notes: [String]) {
        readFavorites(items: DIDLParser.parse(result["Result"] ?? ""), total: result["TotalMatches"] ?? "?",
                      returned: result["NumberReturned"] ?? "?", host: host)
    }

    /// The same, from favorites already read (every page of them).
    static func readFavorites(items: [DIDLItem], total: String, returned: String, host: String) -> (listens: [Listen], notes: [String]) {
        var skipped: [String] = []
        // Which account (sn) each service's favorites use, most common first, for artists below.
        var snCounts: [String: [String: Int]] = [:]
        for item in items {
            guard let uri = item.uri, let sid = LibraryStore.queryValue("sid", in: uri),
                  let sn = LibraryStore.queryValue("sn", in: uri) else { continue }
            snCounts[sid, default: [:]][sn, default: 0] += 1
        }
        let snBySid = snCounts.compactMapValues { $0.max { $0.value < $1.value }?.key }

        let listens: [Listen] = items.compactMap { item in
            let inner = DIDLParser.parse(item.resMD ?? "").first
            let describe = { (reason: String) in
                "\(item.title) — \(reason)\n  class: \(inner?.upnpClass ?? item.upnpClass ?? "?")\n  id: \(inner?.id ?? "?")\n  uri: \(item.uri ?? "none")\n  desc: \(item.description ?? "?") / \(inner?.desc ?? "?")"
            }
            var link = item.uri ?? ""
            if link.isEmpty, let inner, (inner.upnpClass ?? "").contains("musicArtist"),
               let artist = artistURI(itemID: inner.id, desc: inner.desc ?? "", snBySid: snBySid) {
                // A favorite artist (Cafe Music BGM channel): ask the speaker to queue the artist,
                // which for YouTube Music should load their top songs. Not yet confirmed on the speakers.
                link = artist
                skipped.append(describe("artist: added as its songs, \(artist)"))
            }
            guard !link.isEmpty, !item.title.isEmpty else {
                skipped.append(describe("no link to play"))
                return nil
            }
            let uri = link
            // The playlist's own metadata sometimes hints at a genre in its parent ID (e.g. "PLAYLISTS:jazz").
            let hint = [item.description, inner?.parentID].compactMap { $0 }.joined(separator: " ")
            let listen = Listen(title: item.title, subtitle: hint, uri: uri, metadata: item.resMD ?? "",
                                artURL: absoluteURL(item.albumArtURI, host: host),
                                serviceHint: item.description ?? "")
            if listen.kind == .other { skipped.append(describe("unknown kind of link")) }
            else if listen.isDiscontinued { skipped.append(describe("service discontinued")) }
            return listen
        }
        return (listens, ["Read \(returned) of \(total) Sonos Favorites (\(listens.count) with a link)"] + skipped)
    }

    /// A playable container link for a favorite artist, built from its item ID and account token
    /// the way Sonos builds playlist links: "x-rincon-cpcontainer:<id>?sid=284&flags=8300&sn=32".
    /// The service comes from the token (SA_RINCON72711_ → 72711 = 284 × 256 + 7); the account
    /// number is the one the household's other favorites from that service use.
    static func artistURI(itemID: String, desc: String, snBySid: [String: String]) -> String? {
        guard !itemID.isEmpty,
              let r = desc.range(of: #"SA_RINCON(\d+)_"#, options: .regularExpression) else { return nil }
        let digits = desc[r].dropFirst("SA_RINCON".count).dropLast()
        guard let type = Int(digits), type >= 7, (type - 7) % 256 == 0 else { return nil }
        let sid = String((type - 7) / 256)
        let encoded = itemID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: ":"))) ?? itemID
        return "x-rincon-cpcontainer:\(encoded)?sid=\(sid)&flags=8300&sn=\(snBySid[sid] ?? "0")"
    }

    /// Sonos Favorites the last read couldn't use, with their class and link, for Settings › Diagnostics.
    static var lastSkippedFavorites: [String] = []

    // MARK: Playing a station or playlist

    static func play(_ listen: Listen, on group: SonosGroup) async throws {
        let client = SOAPClient(host: group.coordinator.host)
        if listen.playsDirectly {
            // Audible books: the Sonos app hands the book itself to the speaker (not the queue),
            // which lets Audible pick up where you left off.
            try await playDirectly(listen, on: group)
            return
        }
        if listen.needsQueue {
            // Playlists: replace the queue, then play from the top.
            try await client.call(.avTransport, "RemoveAllTracksFromQueue", [("InstanceID", "0")])
            try await client.call(.avTransport, "AddURIToQueue", [
                ("InstanceID", "0"),
                ("EnqueuedURI", listen.uri),
                ("EnqueuedURIMetaData", listen.metadata),
                ("DesiredFirstTrackNumberEnqueued", "0"),
                ("EnqueueAsNext", "0"),
            ])
            try await client.call(.avTransport, "SetAVTransportURI", [
                ("InstanceID", "0"),
                ("CurrentURI", "x-rincon-queue:\(group.coordinator.id)#0"),
                ("CurrentURIMetaData", ""),
            ])
            _ = try? await client.call(.avTransport, "Seek", [("InstanceID", "0"), ("Unit", "TRACK_NR"), ("Target", "1")])
        } else {
            // TuneIn stations: try your TuneIn Pro account first (no ads). If the speaker refuses it,
            // for example while that account needs reauthorizing in the Sonos app, fall back to
            // anonymous TuneIn, which always plays but has ads.
            if let pro = TuneIn.proVersion(of: listen) {
                do {
                    try await client.call(.avTransport, "SetAVTransportURI", [
                        ("InstanceID", "0"), ("CurrentURI", pro.uri), ("CurrentURIMetaData", pro.metadata),
                    ])
                    try await play(group)
                    lastTuneInRoute = "TuneIn Pro"
                    tuneInProRefused = false
                    return
                } catch {
                    lastTuneInRoute = "Anonymous TuneIn (Pro refused: \(error.localizedDescription))"
                    tuneInProRefused = true
                }
            } else if TuneIn.guideID(in: listen.uri) != nil {
                lastTuneInRoute = TuneIn.proAccountSerial == nil
                    ? "Anonymous TuneIn (no TuneIn account seen on this system)" : "Anonymous TuneIn"
                tuneInProRefused = false
            }
            // Stations play directly.
            try await client.call(.avTransport, "SetAVTransportURI", [
                ("InstanceID", "0"),
                ("CurrentURI", listen.uri),
                ("CurrentURIMetaData", listen.metadata),
            ])
        }
        try await play(group)
    }

    /// Whether the group really started: playing, with a track, within about five seconds.
    static func startedPlaying(_ group: SonosGroup) async -> Bool {
        let client = SOAPClient(host: group.coordinator.host)
        for _ in 0..<5 {
            try? await Task.sleep(for: .seconds(1))
            let state = (try? await client.call(.avTransport, "GetTransportInfo", [("InstanceID", "0")]))?["CurrentTransportState"]
            let track = (try? await client.call(.avTransport, "GetPositionInfo", [("InstanceID", "0")]))?["TrackURI"] ?? ""
            if state == "PLAYING" && !track.isEmpty { return true }
            if state == "STOPPED" { return false }
        }
        return false
    }

    /// Last resort for a playlist the queue refused: hand the container straight to the transport.
    /// Some services accept this even when AddURIToQueue fails.
    static func playDirectly(_ listen: Listen, on group: SonosGroup) async throws {
        let client = SOAPClient(host: group.coordinator.host)
        try await client.call(.avTransport, "SetAVTransportURI", [
            ("InstanceID", "0"), ("CurrentURI", listen.uri), ("CurrentURIMetaData", listen.metadata),
        ])
        try await play(group)
    }

    /// The artists of the first tracks in the room's queue (what a playlist loaded).
    static func queueArtists(_ group: SonosGroup, count: Int = 10) async throws -> [String] {
        let result = try await SOAPClient(host: group.coordinator.host).call(.contentDirectory, "Browse", [
            ("ObjectID", "Q:0"),
            ("BrowseFlag", "BrowseDirectChildren"),
            ("Filter", "*"),
            ("StartingIndex", "0"),
            ("RequestedCount", String(count)),
            ("SortCriteria", ""),
        ])
        return DIDLParser.parse(result["Result"] ?? "").compactMap { $0.creator }.filter { !$0.isEmpty }
    }

    /// How the last TuneIn station was played, shown in Settings › Diagnostics.
    static var lastTuneInRoute = "—"
    /// Set when the speaker refused your TuneIn Pro account on the last station play.
    /// Usually means the account needs reauthorizing in the Sonos app.
    static var tuneInProRefused = false

    /// What the group is playing right now, as something we can save and replay.
    /// Works for stations. A playlist started in the Sonos app shows up as the queue,
    /// which doesn't say which playlist it came from, so that returns nil for now.
    static func currentListen(_ group: SonosGroup) async throws -> Listen? {
        let client = SOAPClient(host: group.coordinator.host)
        let media = try await client.call(.avTransport, "GetMediaInfo", [("InstanceID", "0")])
        guard let uri = media["CurrentURI"], !uri.isEmpty, !uri.hasPrefix("x-rincon-queue:"),
              !uri.hasPrefix("x-rincon:") else { return nil }
        let meta = media["CurrentURIMetaData"] ?? ""
        let item = DIDLParser.parse(meta).first
        let position = try? await client.call(.avTransport, "GetPositionInfo", [("InstanceID", "0")])
        let track = DIDLParser.parse(position?["TrackMetaData"] ?? "").first
        let title = item?.title.isEmpty == false ? item!.title : (track?.title ?? "Saved channel")
        return Listen(title: title, uri: uri, metadata: meta,
                      artURL: absoluteURL(item?.albumArtURI ?? track?.albumArtURI, host: group.coordinator.host))
    }

    // MARK: Grouping

    /// Makes `player` join the group led by `coordinator`.
    static func join(_ player: SonosPlayer, to coordinator: SonosPlayer) async throws {
        try await SOAPClient(host: player.host).call(.avTransport, "SetAVTransportURI", [
            ("InstanceID", "0"),
            ("CurrentURI", "x-rincon:\(coordinator.id)"),
            ("CurrentURIMetaData", ""),
        ])
    }

    /// Takes `player` out of its group so it plays on its own.
    static func ungroup(_ player: SonosPlayer) async throws {
        try await SOAPClient(host: player.host).call(.avTransport, "BecomeCoordinatorOfStandaloneGroup", [("InstanceID", "0")])
    }

    /// Hands the group led by `coordinator` to `newCoordinator` and drops `coordinator` from it.
    /// The music keeps playing on the rest of the group.
    static func handOff(from coordinator: SonosPlayer, to newCoordinator: SonosPlayer) async throws {
        try await SOAPClient(host: coordinator.host).call(.avTransport, "DelegateGroupCoordinationTo", [
            ("InstanceID", "0"),
            ("NewCoordinator", newCoordinator.id),
            ("RejoinGroup", "0"),
        ])
    }

    // MARK: Helpers

    /// Whether text is fit to show as a name, rather than an identifier the speaker or station leaked:
    /// URIs, file names ("wrct-hi.mp3"), promo/bumper IDs ("bump_sonic_promo"), Sonos status codes.
    static func isDisplayName(_ text: String) -> Bool { PlayingText.isDisplayName(text) }

    /// True for titles that are really a stream's file name, like "wrct-hi.mp3".
    static func looksLikeStreamName(_ title: String) -> Bool { PlayingText.looksLikeStreamName(title) }

    private static func absoluteURL(_ string: String?, host: String) -> URL? {
        guard let string, !string.isEmpty else { return nil }
        if string.hasPrefix("http") { return URL(string: string) }
        return URL(string: "http://\(host):1400\(string.hasPrefix("/") ? "" : "/")\(string)")
    }
}
