import Foundation

/// High-level genres used to slice Suggested and Favorite Playlists.
enum Genre: String, Codable, CaseIterable, Identifiable {
    case jazz = "Jazz"
    case rock = "Rock"
    case electronic = "Electronic"
    case hipHop = "Hip-Hop"
    case pop = "Pop"
    case rnb = "R&B & Soul"
    case classical = "Classical"
    case country = "Country & Folk"
    case latin = "Latin & World"
    case chill = "Chill"
    case talk = "News & Talk"
    case mixed = "Mixed"

    var id: String { rawValue }

    /// A–Z, except News & Talk is always next to last and Mixed always last.
    static var defaultOrder: [Genre] { ranked(by: [:]) }

    /// Most listened first (plays per genre), A–Z for ties and for genres never played, with
    /// News & Talk next to last and Mixed last no matter how much they're played.
    static func ranked(by plays: [Genre: Int]) -> [Genre] {
        let pinned: [Genre] = [.talk, .mixed]
        let rest = alphabetical.filter { !pinned.contains($0) }
        let order = Dictionary(uniqueKeysWithValues: rest.enumerated().map { ($1, $0) })
        return rest.sorted { (-(plays[$0] ?? 0), order[$0]!) < (-(plays[$1] ?? 0), order[$1]!) } + pinned
    }

    /// All genres in A–Z order, for menus.
    static var alphabetical: [Genre] {
        allCases.sorted { $0.rawValue.localizedCaseInsensitiveCompare($1.rawValue) == .orderedAscending }
    }

    /// Words that suggest each genre, checked against a listen's title and description.
    private static let keywords: [(Genre, [String])] = [
        (.talk, ["news", "talk", "npr", "podcast", "sports", "espn", "bbc world", "c-span"]),
        (.classical, ["classical", "symphony", "orchestra", "baroque", "opera", "piano sonata", "wqxr"]),
        (.jazz, ["jazz", "bebop", "swing", "blue note", "bossa", "blues"]),
        (.electronic, ["electronic", "edm", "house", "techno", "trance", "dubstep", "drum and bass", "dnb",
                       "synthwave", "electro", "rave", "club", "dance"]),
        (.chill, ["chill", "lofi", "lo-fi", "ambient", "relax", "sleep", "study", "focus", "downtempo", "groove salad"]),
        (.hipHop, ["hip hop", "hip-hop", "hiphop", " rap ", " rap,", "trap"]),
        (.rnb, ["r&b", "rnb", "soul", "motown", "funk", "neo soul"]),
        (.rock, ["rock", "metal", "punk", "grunge", "indie", "alternative", "alt ", "classic rock", "emo", "kexp"]),
        (.country, ["country", "folk", "americana", "bluegrass", "acoustic", "singer-songwriter"]),
        (.latin, ["latin", "reggaeton", "salsa", "cumbia", "afrobeat", "reggae", "k-pop", "world", "bollywood"]),
        (.pop, ["pop", "hits", "top 40", "chart", "80s", "90s", "00s"]),
    ]

    /// Best guess from text. Returns .mixed when nothing matches.
    static func guess(from text: String) -> Genre {
        let t = " " + text.lowercased() + " "
        for (genre, words) in keywords where words.contains(where: { t.contains($0) }) {
            return genre
        }
        return .mixed
    }
}

extension Listen {
    /// The genre you set, or a guess from the title and description.
    var effectiveGenre: Genre { genre ?? Genre.guess(from: title + " " + subtitle) }
}
