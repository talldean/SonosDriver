import Foundation

/// The Kind chips on the home screen (Dean, TODO 18): everything, or one kind of Channel.
enum KindFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case stations = "Stations"
    case playlists = "Playlists"
    case albums = "Albums"

    var id: String { rawValue }
}

/// The unit of listening in this app: a radio station or a playlist.
/// A TuneIn station and a YouTube Music playlist are treated the same way.
struct Listen: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case station, playlist, other }

    var id: String { uri }
    var title: String
    var subtitle: String = ""
    var uri: String
    var metadata: String
    var artURL: URL?
    var kind: Kind
    var service: String
    var isFavorite = false
    var plays: [Date] = []
    var genre: Genre?      // set by you; otherwise guessed (see Genre.swift)
    var lastStarted: Date? // when you last tapped play on it (drives Recent)
    /// Where the favorite came from: true = imported from Sonos Favorites, false = added in this
    /// app (TuneIn search, Save What's Playing, the heart). nil = saved before this was tracked.
    var fromSonos: Bool?
    /// TuneIn's own genre for a station, mapped onto ours. Used when you haven't set one.
    var tuneInGenre: Genre?
    /// TuneIn's own genre name for the station ("Top 40 & Pop"), shown in the Genre menu.
    var tuneInGenreName: String?
    /// When the app last asked TuneIn about this station (logo and genre), so it asks only once.
    var tuneInLookedUp: Date?
    /// For playlists: the most common genre among its artists (Apple's artist genres). See ArtistGenres.
    var artistGenre: Genre?
    /// When the app last worked that out, so it does it only once.
    var artistGenreChecked: Date?
    /// For radio from services with no genres of their own (Sonos Radio): how many songs heard on
    /// this station were by artists of each genre. Builds up over time; see LibraryStore.addAirplayVote.
    var airplayVotes: [Genre: Int]?
    /// When this became a favorite channel (for New Channels). nil for channels from before 0.95
    /// and for ones brought back by Clear and Reload.
    var addedAt: Date?

    var lastPlayed: Date? { plays.last }

    /// Containers (playlists, albums) go through the queue; streams play directly.
    /// Single tracks (a SoundCloud mix, a YouTube Music song) also go through the queue.
    var needsQueue: Bool { Self.kind(for: uri) == .playlist }

    /// Containers the Sonos app plays directly rather than through the queue: Audible books
    /// (seen on Dean's speakers: CurrentURI x-rincon-cpcontainer:101340c8reftitle%3a…?sid=239).
    var playsDirectly: Bool { service == "Audible" && uri.hasPrefix("x-rincon-cpcontainer:") }

    /// An Audible book link, as the speaker reports it while one plays.
    static func isAudibleBook(_ uri: String) -> Bool {
        uri.hasPrefix("x-rincon-cpcontainer:") && LibraryStore.queryValue("sid", in: uri) == "239"
    }

    /// Single-track URI forms. SoundCloud favorites are usually one long track or mix.
    static let trackPrefixes = ["x-sonos-http:", "x-sonosapi-hls-static:", "x-sonos-spotify:"]

    init(title: String, subtitle: String = "", uri: String, metadata: String, artURL: URL?, serviceHint: String = "") {
        self.title = title
        self.subtitle = subtitle
        self.uri = uri
        self.metadata = metadata
        self.artURL = artURL
        self.kind = Self.kind(for: uri)
        self.service = Self.service(uri: uri, metadata: metadata, hint: serviceHint)
    }

    /// Services whose own API already says each channel's genre (TuneIn). Everything else learns
    /// a genre from its artists the first time it plays. Add a service here when we read its genres.
    /// Audible is always Audiobooks (see effectiveGenre), so it never needs a lookup.
    static let servicesWithGenres: Set<String> = ["TuneIn", "Audible"]

    /// Whether this channel's genre is learned from its artists (see ArtistGenres). Playlists and
    /// single tracks from any service without genres of its own: YouTube Music, SoundCloud, and
    /// future ones automatically.
    /// Playlists and tracks learn once, the first time they play. Radio stations from such
    /// services (Sonos Radio) learn over time instead, from the artists they play (airplay votes).
    var learnsGenreFromArtists: Bool {
        !Self.servicesWithGenres.contains(service) && !isDiscontinued && kind != .other
    }

    /// A favorite artist (Cafe Music BGM channel), saved as a container built from its ID.
    var isArtist: Bool { metadata.contains("musicArtist") }

    /// Other links to try for a favorite artist when the speaker refuses its container (YouTube
    /// Music answered 802 for "x-rincon-cpcontainer:10050044<id>?…&flags=8300"): the container
    /// the artist container itself, with playlist-style flags, the ID read as a playlist, and artist radio.
    var artistVariants: [Listen] {
        guard isArtist, let sid = LibraryStore.queryValue("sid", in: uri),
              let sn = LibraryStore.queryValue("sn", in: uri) else { return [] }
        let full: String, bare: String
        if uri.hasPrefix("x-rincon-cpcontainer:") {
            full = String(uri.dropFirst("x-rincon-cpcontainer:".count).prefix { $0 != "?" })
            bare = full.count > 8 ? String(full.dropFirst(8)) : full   // without Sonos's 8-character prefix
        } else if uri.hasPrefix("x-sonosapi-radio:") {
            // 0.92 could save an artist as radio that then played nothing; rebuild from its ID.
            bare = String(uri.dropFirst("x-sonosapi-radio:".count).prefix { $0 != "?" })
            full = "10050044" + bare
        } else { return [] }
        let links = [
            "x-rincon-cpcontainer:\(full)?sid=\(sid)&flags=8300&sn=\(sn)",
            "x-rincon-cpcontainer:\(full)?sid=\(sid)&flags=76&sn=\(sn)",
            "x-rincon-cpcontainer:\(full)?sid=\(sid)&flags=108&sn=\(sn)",
            "x-rincon-cpcontainer:1006004c\(bare)?sid=\(sid)&flags=76&sn=\(sn)",
            "x-sonosapi-radio:\(bare)?sid=\(sid)&flags=8300&sn=\(sn)",
            "x-sonosapi-radio:\(full)?sid=\(sid)&flags=8300&sn=\(sn)",
        ]
        return links.filter { $0 != uri }.map { link in
            var variant = self
            variant.uri = link
            variant.kind = Self.kind(for: link)
            return variant
        }
    }

    var isSingleTrack: Bool { Self.trackPrefixes.contains(where: uri.hasPrefix) }

    /// One song (Dean, 3.1x): a single-track link, or a favorite Sonos saved as a track.
    /// Radio (audioBroadcast) is an audioItem too, so stations are ruled out first.
    var isSong: Bool {
        kind != .station && (isSingleTrack || metadata.contains("object.item.audioItem.musicTrack"))
    }

    /// An album: Sonos saves it with the album class, or its container ID starts with 1004
    /// (YouTube Music and other services: 1004… album, 1005… artist, 1006… playlist).
    var isAlbum: Bool {
        // The album class itself, not "object.container.albumlist" (a list of albums).
        if metadata.contains("object.container.album.musicAlbum") { return true }
        if metadata.contains("object.container.playlistContainer") { return false }
        guard uri.hasPrefix("x-rincon-cpcontainer:") else { return false }
        return uri.dropFirst("x-rincon-cpcontainer:".count).hasPrefix("1004")
    }

    /// Which Kind chip it falls under (Dean, TODO 18): stations stream live and can't skip
    /// ahead (all of TuneIn); playlists go forward and back a track; albums are usually one
    /// artist or group, and single songs, favorite artists and Audible books go with them.
    var kindFilter: KindFilter {
        if kind == .station { return .stations }
        if isAlbum || isSong || isArtist || service == "Audible" { return .albums }
        return .playlists
    }

    /// Artists named in a title like "Sam Feldt - Winterdromen (Mixtape)" or "A & B - Live Set":
    /// the part before the first dash, split on "&", " x ", "feat." and commas. Empty if there's no dash.
    static func artists(inTitle title: String) -> [String] {
        guard let dash = [" - ", " – ", " — "].compactMap({ title.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound })
        else { return [] }
        return splitArtists(String(title[..<dash.lowerBound]))
    }

    /// "A & B", "A x B", "A feat. B", "A, B" → ["A", "B"].
    static func splitArtists(_ text: String) -> [String] {
        var names = [text]
        for separator in [" & ", " x ", " X ", " feat. ", " ft. ", " featuring ", ", "] {
            names = names.flatMap { $0.components(separatedBy: separator) }
        }
        return names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func kind(for uri: String) -> Kind {
        if PlayingText.isStation(uri) { return .station }
        if uri.hasPrefix("x-rincon-cpcontainer:") || uri.hasPrefix("x-rincon-playlist:")
            || uri.hasPrefix("file:///jffs/settings/savedqueues")
            || trackPrefixes.contains(where: uri.hasPrefix) { return .playlist }
        // Any other link from a music service (it names a service id), such as an Audible book:
        // try it through the queue, which takes most service links.
        if uri.hasPrefix("x-sonosapi-") || uri.hasPrefix("x-rincon-cpcontainer") || uri.contains("sid=") { return .playlist }
        return .other
    }

    /// Sonos music service IDs (sid). Confirmed against Dean's speakers, except Amazon Music (201),
    /// which he doesn't have: that one is Sonos's published ID, untested here (1.86).
    /// Pandora (236) is also Sonos's published ID (1.94); Dean linked Pandora on Dec 12.
    static let knownServiceIDs: [String: String] = SonosServices.byID

    /// Services that no longer exist. Their Sonos Favorites can't play (Sonos answers error 701).
    static let discontinuedServices = ["google play": "Google Play Music (discontinued)"]

    /// True for a channel from a service that has shut down, such as Google Play Music.
    var isDiscontinued: Bool { service.hasSuffix("(discontinued)") }

    /// Cleans up a stored service name, for channels saved before a service was known to be gone.
    static func cleanService(_ name: String) -> String {
        let lower = name.lowercased()
        for (key, label) in discontinuedServices where lower.contains(key) { return label }
        return name
    }

    /// Which service a Channel is from. In order (2.78):
    /// 1. a service that has shut down, named by Sonos or in the link's details;
    /// 2. a TuneIn guide ID in a station link;
    /// 3. the link's service ID (sid), when the app knows it; with no sid in the link, the one
    ///    in the account token of its details;
    /// 4. a service the app knows, named by Sonos (`hint`);
    /// 5. a service the app knows, named in the link or its details;
    /// 6. the name Sonos gave, as it is ("Deezer"), else "Other".
    /// The Channel's title never counts: "Pandora's Box" on Apple Music is Apple Music.
    static func service(uri: String, metadata: String, hint: String) -> String {
        // Asked on every redraw with no details while nothing from the library plays: skip the search then.
        let details = metadata.isEmpty ? "" : metadata.replacingOccurrences(
            of: #"(?s)<dc:title>.*?</dc:title>"#, with: "", options: [.regularExpression, .caseInsensitive])
        let described = (hint + " " + details).lowercased()
        for (key, label) in discontinuedServices where described.contains(key) { return label }
        // TuneIn stations come back from the speaker as sid 303, so a TuneIn guide ID wins.
        // Both the stream and HLS forms carry it ("x-sonosapi-hls:station%3as24861?sid=303").
        if uri.hasPrefix("x-sonosapi-stream:") || uri.hasPrefix("x-sonosapi-hls:"),
           TuneIn.guideID(in: uri) != nil { return "TuneIn" }
        if let sid = LibraryStore.queryValue("sid", in: uri), let name = knownServiceIDs[sid] { return name }
        // No service ID in the link: the account token in its details carries one
        // ("SA_RINCON72711_…" is service 72711 / 256 = 284, YouTube Music).
        if LibraryStore.queryValue("sid", in: uri) == nil, let sid = serviceID(inToken: details),
           let name = knownServiceIDs[sid] { return name }
        if uri.hasPrefix("x-sonosapi-stream:s") { return "TuneIn" }
        // What Sonos calls the service. "Other" is this app's own word for not knowing.
        // It can be a bare kind ("Artist"), so a known service found anywhere wins over it (2.80).
        let named = hint == "Other" ? "" : hint
        if let known = serviceNamed(in: named.lowercased()) { return known }
        if let known = serviceNamed(in: (uri + " " + details).lowercased()) { return known }
        return named.isEmpty ? "Other" : named
    }

    /// The service ID inside an account token: "SA_RINCON65031_" is 254 (65031 / 256).
    static func serviceID(inToken text: String) -> String? {
        guard let r = text.range(of: #"(?<=SA_RINCON)\d+"#, options: .regularExpression),
              let number = Int(text[r]) else { return nil }
        return String(number / 256)
    }

    /// A service the app knows, if this text names one.
    private static func serviceNamed(in text: String) -> String? {
        if text.contains("tunein") { return "TuneIn" }
        if text.contains("youtube") { return "YouTube Music" }
        if text.contains("sirius") { return "SiriusXM" }
        if text.contains("soma") { return "SomaFM" }
        if text.contains("soundcloud") { return "SoundCloud" }
        if text.contains("audible") { return "Audible" }
        if text.contains("mixcloud") { return "Mixcloud" }
        if text.contains("sonos radio") { return "Sonos Radio" }
        // Not just "amazon": plenty of artwork links from other services sit on amazonaws.com.
        if text.contains("amazon music") { return "Amazon Music" }
        if text.contains("pandora") { return "Pandora" }
        if text.contains("spotify") { return "Spotify" }
        return nil
    }
}

/// Remembers what was worked out from a link: its TuneIn guide ID and its identity. Both come
/// from the link's text alone, so an answer never goes stale. Finding the playing Channel asks
/// for them for every Channel in the library, on every poll and every redraw (2.74).
enum LinkCache {
    private static let lock = NSLock()
    private static var guideIDs: [String: String?] = [:]
    private static var identities: [String: String] = [:]
    private static var computed = 0
    /// Far more links than a library holds; past this it starts over rather than grow without end.
    private static let limit = 5000

    /// nil: not worked out yet. Otherwise the ID found, which may itself be nil (not a TuneIn link).
    static func guideID(for uri: String) -> String?? {
        lock.lock(); defer { lock.unlock() }
        return guideIDs[uri]
    }

    static func setGuideID(_ id: String?, for uri: String) {
        lock.lock(); defer { lock.unlock() }
        if guideIDs.count >= limit { guideIDs.removeAll() }
        guideIDs.updateValue(id, forKey: uri)
        computed += 1
    }

    static func identity(for uri: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return identities[uri]
    }

    static func setIdentity(_ identity: String, for uri: String) {
        lock.lock(); defer { lock.unlock() }
        if identities.count >= limit { identities.removeAll() }
        identities[uri] = identity
    }

    /// How many guide IDs have been worked out rather than remembered. For tests.
    static var guideIDComputations: Int {
        lock.lock(); defer { lock.unlock() }
        return computed
    }

    /// For tests.
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        guideIDs.removeAll()
        identities.removeAll()
        computed = 0
    }
}

enum TuneIn {
    /// Builds a playable TuneIn station from its guide ID (e.g. "s24861").
    /// Uses classic TuneIn (sid 254), which plays anonymously. Tested on Dean's speakers:
    /// KEXP and s24861 played this way, while "TuneIn (New)" (sid 333) URIs were rejected with UPnP error 402.
    static func station(guideID: String, title: String, subtitle: String, artURL: URL?) -> Listen {
        let uri = "x-sonosapi-stream:\(guideID)?sid=254&flags=8224&sn=0"
        let meta = """
        <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" \
        xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">\
        <item id="F00092020\(guideID)" parentID="L" restricted="true"><dc:title>\(title.xmlEscaped)</dc:title>\
        <upnp:class>object.item.audioItem.audioBroadcast</upnp:class>\
        <desc id="cdudn" nameSpace="urn:schemas-rinconnetworks-com:metadata-1-0/">SA_RINCON65031_</desc></item></DIDL-Lite>
        """
        var listen = Listen(title: title, subtitle: subtitle, uri: uri, metadata: meta, artURL: artURL, serviceHint: "TuneIn")
        listen.kind = .station
        return listen
    }

    /// The TuneIn guide ID in a station URI, e.g. "s24861". The speaker rewrites station URIs
    /// (to a Sonos Radio form), so we compare stations by this ID rather than by the whole URI.
    /// Remembered by link (LinkCache): the app asks this for every Channel on every poll.
    static func guideID(in uri: String) -> String? {
        if let known = LinkCache.guideID(for: uri) { return known }
        var id: String?
        if let r = uri.range(of: #"(?<=stream:|%3a|:)s\d{3,}"#, options: .regularExpression) { id = String(uri[r]) }
        LinkCache.setGuideID(id, for: uri)
        return id
    }

    /// This Sonos system's TuneIn account ("TuneIn (New)", service 333), learned from any
    /// TuneIn (New) favorite it imports. Playing through it avoids TuneIn's ads. Nil when the
    /// system has shown no such account (2.76): then stations play through free TuneIn and
    /// nothing is said about reauthorizing.
    static var proAccountSerial: String? {
        get { UserDefaults.standard.string(forKey: Household.key("tuneInProSN")) }
        set { UserDefaults.standard.set(newValue, forKey: Household.key("tuneInProSN")) }
    }

    /// Before 2.76 every system was assumed to have the account seen on the first system this
    /// app ran on (serial 26, Dec 7 test). An install from before then keeps that for its first
    /// system, once, so it doesn't lose ad-free TuneIn; a new install assumes nothing.
    static func keepEarlierProAccount(hadLibrary: Bool) {
        let decided = "tuneInProDecided"
        guard !UserDefaults.standard.bool(forKey: decided) else { return }
        UserDefaults.standard.set(true, forKey: decided)
        if hadLibrary, UserDefaults.standard.string(forKey: "tuneInProSN") == nil {
            UserDefaults.standard.set("26", forKey: "tuneInProSN")
        }
    }

    /// The same station, addressed through your TuneIn Pro account instead of anonymous TuneIn.
    static func proVersion(of listen: Listen) -> Listen? {
        guard listen.kind == .station, let id = guideID(in: listen.uri), let serial = proAccountSerial,
              listen.uri.hasPrefix("x-sonosapi-stream:") else { return nil }
        var pro = listen
        pro.uri = "x-sonosapi-stream:\(id)?sid=333&flags=8224&sn=\(serial)"
        pro.metadata = listen.metadata.replacingOccurrences(
            of: #"SA_RINCON\d+_[^<]*"#, with: "SA_RINCON85255_X_#Svc85255-0-Token", options: .regularExpression)
        return pro
    }

    /// Stores every TuneIn station in one canonical form (classic TuneIn), so a station is never in the
    /// library twice. Playback upgrades it to your Pro account when possible (see SonosController.play).
    static func normalized(_ listen: Listen) -> Listen {
        if listen.uri.contains("sid=333"), let sn = URLComponents(string: listen.uri.replacingOccurrences(of: ":", with: "/"))?
            .queryItems?.first(where: { $0.name == "sn" })?.value {
            proAccountSerial = sn
        }
        guard listen.service == "TuneIn" || listen.uri.contains("sid=333"),
              let id = guideID(in: listen.uri) else { return listen }
        // Only the link and what goes with it change; plays, dates and learned genres are kept
        // (Test, Dec 14: a new station used to lose its play history here).
        let station = TuneIn.station(guideID: id, title: listen.title, subtitle: listen.subtitle, artURL: listen.artURL)
        var kept = listen
        kept.uri = station.uri
        kept.metadata = station.metadata
        kept.kind = station.kind
        kept.service = station.service
        kept.title = station.title
        kept.subtitle = station.subtitle
        kept.artURL = station.artURL
        return kept
    }

    struct SearchResult: Identifiable {
        let id: String      // guide ID
        let title: String
        let subtitle: String
        let artURL: URL?
    }

    /// TuneIn's public directory search (no account needed).
    /// What TuneIn's directory says about a station: its logo and its genre name.
    struct Details {
        var logo: URL?
        var genreName: String?
    }

    static func describe(guideID: String) async -> Details? {
        var comps = URLComponents(string: "https://opml.radiotime.com/Describe.ashx")!
        comps.queryItems = [URLQueryItem(name: "id", value: guideID), URLQueryItem(name: "render", value: "json")]
        struct Response: Decodable {
            struct Item: Decodable {
                let logo: String?
                let genre_id: String?
                let genre_name: String?
            }
            let body: [Item]
        }
        guard let data = try? await URLSession.shared.data(from: comps.url!).0,
              let item = (try? JSONDecoder().decode(Response.self, from: data))?.body.first else { return nil }
        var genreName = item.genre_name
        if genreName?.isEmpty != false, let id = item.genre_id {
            genreName = await genreNames()[id]
        }
        return Details(logo: item.logo.flatMap { $0.isEmpty ? nil : URL(string: $0) }, genreName: genreName)
    }

    /// TuneIn's genre list ("g26" → "Jazz"), fetched once per launch.
    private static var cachedGenreNames: [String: String]?

    static func genreNames() async -> [String: String] {
        if let cachedGenreNames { return cachedGenreNames }
        struct Response: Decodable {
            struct Item: Decodable { let guide_id: String?; let text: String? }
            let body: [Item]
        }
        let url = URL(string: "https://opml.radiotime.com/Describe.ashx?c=genres&render=json")!
        var names: [String: String] = [:]
        if let data = try? await URLSession.shared.data(from: url).0,
           let response = try? JSONDecoder().decode(Response.self, from: data) {
            for item in response.body { if let id = item.guide_id, let text = item.text { names[id] = text } }
        }
        cachedGenreNames = names
        return names
    }

    static func search(_ query: String) async throws -> [SearchResult] {
        var comps = URLComponents(string: "https://opml.radiotime.com/Search.ashx")!
        comps.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "types", value: "station"),
            URLQueryItem(name: "render", value: "json"),
        ]
        let (data, _) = try await URLSession.shared.data(from: comps.url!)
        struct Response: Decodable {
            struct Item: Decodable {
                let type: String?
                let item: String?
                let text: String?
                let subtext: String?
                let image: String?
                let guide_id: String?
            }
            let body: [Item]
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return response.body.compactMap { item in
            guard item.item == "station", let id = item.guide_id, let title = item.text else { return nil }
            return SearchResult(id: id, title: title, subtitle: item.subtext ?? "",
                                artURL: item.image.flatMap(URL.init(string:)))
        }
    }
}
