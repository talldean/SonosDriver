import Foundation

/// Works out a channel's genre from its artists (for services with no genres of their own), using Apple's public iTunes Search API
/// (no account or key; only the artist's name is sent). Each artist is looked up once and
/// remembered on the phone.
enum ArtistGenres {
    private static let cacheKey = "artistGenres"   // artist (lowercased) → Apple genre name, "" = unknown

    /// The genre most of these artists share, or nil if there's no clear answer. A playlist needs
    /// two artists to agree; a single track (one or two artists) can go with one vote.
    static func genre(forArtists artists: [String], minimumVotes: Int = 2) async -> Genre? {
        var votes: [Genre: Int] = [:]
        for artist in Set(artists.map { $0.trimmingCharacters(in: .whitespaces) }).prefix(10) where !artist.isEmpty {
            if let name = await appleGenre(of: artist), let genre = Genre.fromCategory(name) {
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

    private static func appleGenre(of artist: String) async -> String? {
        let key = artist.lowercased()
        var cache = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] ?? [:]
        if let known = cache[key] { return known.isEmpty ? nil : known }

        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: artist),
            URLQueryItem(name: "entity", value: "musicArtist"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        struct Response: Decodable {
            struct Result: Decodable { let primaryGenreName: String? }
            let results: [Result]
        }
        try? await Task.sleep(for: .milliseconds(300))   // be gentle with Apple's free API
        guard let data = try? await URLSession.shared.data(from: comps.url!).0,
              let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }   // retry next time
        let name = response.results.first?.primaryGenreName ?? ""
        cache[key] = name
        UserDefaults.standard.set(cache, forKey: cacheKey)
        return name.isEmpty ? nil : name
    }
}
