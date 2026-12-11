import Foundation

/// Works out a channel's genre from its artists (for services with no genres of their own).
/// Each artist is looked up once and remembered on the phone, misses included. Only the
/// artist's name is sent, with no account, key or personal details. Sources, in order:
/// 1. Apple's public iTunes Search API (the artist's primary genre).
/// 2. MusicBrainz, the open music encyclopedia (the artist's tags, most voted first).
/// 3. Wikidata (the artist's "genre" statements).
/// A source only counts when its artist name matches exactly (ignoring case), so a different
/// artist with a similar name isn't used.
enum ArtistGenres {
    /// artist (lowercased) → a genre name from whichever source answered, "" = nobody knew.
    /// ("artistGenres" held Apple-only answers before 0.70; its hits are reused.)
    private static let cacheKey = "artistCategories"
    private static let oldCacheKey = "artistGenres"

    /// Sent to MusicBrainz and Wikidata, which ask apps to name themselves.
    private static let userAgent = "SonosDriver/1.0 (iOS app)"

    /// The genre most of these artists share, or nil if there's no clear answer. A playlist needs
    /// two artists to agree; a single track (one or two artists) can go with one vote.
    static func genre(forArtists artists: [String], minimumVotes: Int = 2) async -> Genre? {
        var votes: [Genre: Int] = [:]
        for artist in Set(artists.map { $0.trimmingCharacters(in: .whitespaces) }).prefix(10) where !artist.isEmpty {
            if let name = await category(of: artist), let genre = Genre.fromCategory(name) {
                votes[genre, default: 0] += 1
            }
        }
        return winner(of: votes, minimumVotes: minimumVotes)
    }

    /// The top vote, if it got enough votes (two by default) and no other genre tied it.
    static func winner(of votes: [Genre: Int], minimumVotes: Int = 2) -> Genre? {
        let sorted = votes.sorted { $0.value > $1.value }
        guard let top = sorted.first, top.value >= minimumVotes else { return nil }
        if sorted.count > 1, sorted[1].value == top.value { return nil }
        return top.key
    }

    /// The first of `names` that maps onto one of our genres.
    static func firstUsable(_ names: [String]) -> String? {
        names.first { Genre.fromCategory($0) != nil }
    }

    // MARK: Lookup with cache

    private static func category(of artist: String) async -> String? {
        let key = artist.lowercased()
        var cache = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] ?? [:]
        if let known = cache[key] { return known.isEmpty ? nil : known }
        let old = UserDefaults.standard.dictionary(forKey: oldCacheKey) as? [String: String] ?? [:]
        if let hit = old[key], Genre.fromCategory(hit) != nil { return hit }

        var anyAnswered = false
        var found: String?
        let sources: [(String) async -> [String]?] = [apple, musicBrainz, wikidata]
        for source in sources {
            guard let names = await source(artist) else { continue }   // network trouble: try the next
            anyAnswered = true
            if let usable = firstUsable(names) { found = usable; break }
        }
        // Don't remember a miss when every source failed to answer; try again next time.
        guard found != nil || anyAnswered else { return nil }
        cache[key] = found ?? ""
        UserDefaults.standard.set(cache, forKey: cacheKey)
        return found
    }

    /// Each source returns genre names for the artist ([] if it doesn't know them), or nil if it
    /// couldn't be reached.
    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private static func url(_ base: String, _ query: [String: String]) -> URL {
        var comps = URLComponents(string: base)!
        comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return comps.url!
    }

    // MARK: Apple

    private static func apple(_ artist: String) async -> [String]? {
        try? await Task.sleep(for: .milliseconds(300))   // be gentle with Apple's free API
        guard let data = await fetch(url("https://itunes.apple.com/search",
                                         ["term": artist, "entity": "musicArtist", "limit": "3"])) else { return nil }
        return appleGenres(from: data, artist: artist)
    }

    static func appleGenres(from data: Data, artist: String) -> [String]? {
        struct Response: Decodable {
            struct Result: Decodable { let artistName: String?; let primaryGenreName: String? }
            let results: [Result]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return response.results
            .filter { $0.artistName?.lowercased() == artist.lowercased() }
            .compactMap(\.primaryGenreName)
    }

    // MARK: MusicBrainz (asks for at most one request a second)

    private static func musicBrainz(_ artist: String) async -> [String]? {
        try? await Task.sleep(for: .milliseconds(1100))
        let quoted = "artist:\"" + artist.replacingOccurrences(of: "\"", with: "") + "\""
        guard let data = await fetch(url("https://musicbrainz.org/ws/2/artist",
                                         ["query": quoted, "fmt": "json", "limit": "5"])) else { return nil }
        return musicBrainzGenres(from: data, artist: artist)
    }

    /// The tags of the best exact-name match (one with tags, if several share the name), most voted first.
    static func musicBrainzGenres(from data: Data, artist: String) -> [String]? {
        struct Response: Decodable {
            struct Artist: Decodable {
                struct Tag: Decodable { let count: Int?; let name: String }
                let name: String
                let score: Int?
                let tags: [Tag]?
            }
            let artists: [Artist]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let exact = response.artists.filter { $0.name.lowercased() == artist.lowercased() }
        guard let match = exact.first(where: { !($0.tags ?? []).isEmpty }) ?? exact.first else { return [] }
        return (match.tags ?? []).sorted { ($0.count ?? 0) > ($1.count ?? 0) }.map(\.name)
    }

    // MARK: Wikidata

    private static let wikidataAPI = "https://www.wikidata.org/w/api.php"

    private static func wikidata(_ artist: String) async -> [String]? {
        // 1. Find the artist's item: an exact label match described as a musician, DJ, band...
        guard let found = await fetch(url(wikidataAPI, ["action": "wbsearchentities", "search": artist,
                                                         "language": "en", "type": "item", "format": "json", "limit": "7"]))
        else { return nil }
        guard let id = wikidataMusicianID(from: found, artist: artist) else { return [] }
        // 2. Its genre statements (P136), as item IDs.
        guard let claims = await fetch(url(wikidataAPI, ["action": "wbgetentities", "ids": id, "props": "claims", "format": "json"]))
        else { return nil }
        let genreIDs = wikidataGenreIDs(from: claims, id: id)
        if genreIDs.isEmpty { return [] }
        // 3. Their English names.
        guard let labels = await fetch(url(wikidataAPI, ["action": "wbgetentities", "ids": genreIDs.prefix(20).joined(separator: "|"),
                                                          "props": "labels", "languages": "en", "format": "json"]))
        else { return nil }
        return wikidataLabels(from: labels, ids: Array(genreIDs.prefix(20)))
    }

    static func wikidataMusicianID(from data: Data, artist: String) -> String? {
        struct Response: Decodable {
            struct Item: Decodable { let id: String; let label: String?; let description: String? }
            let search: [Item]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let musicWords = ["musician", "dj", "disc jockey", "singer", "rapper", "band", "producer", "composer",
                          "songwriter", "duo", "group", "music", "guitarist", "pianist", "drummer"]
        return response.search.first { item in
            item.label?.lowercased() == artist.lowercased()
                && musicWords.contains { (item.description ?? "").lowercased().contains($0) }
        }?.id
    }

    static func wikidataGenreIDs(from data: Data, id: String) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entity = (json["entities"] as? [String: Any])?[id] as? [String: Any],
              let statements = (entity["claims"] as? [String: Any])?["P136"] as? [[String: Any]] else { return [] }
        return statements.compactMap {
            ((($0["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? [String: Any])?["id"] as? String
        }
    }

    static func wikidataLabels(from data: Data, ids: [String]) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entities = json["entities"] as? [String: Any] else { return [] }
        return ids.compactMap {
            (((entities[$0] as? [String: Any])?["labels"] as? [String: Any])?["en"] as? [String: Any])?["value"] as? String
        }
    }
}
