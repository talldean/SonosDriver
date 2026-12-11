import Foundation

/// High-level genres used to slice Suggested and Favorite Playlists.
enum Genre: String, Codable, CaseIterable, Identifiable {
    case audiobooks = "Audiobooks"
    case jazz = "Jazz"
    case rock = "Rock"
    case electronic = "Electronic"
    case hipHop = "Hip-Hop"
    case pop = "Pop"
    case rnb = "R&B & Soul"
    case classical = "Classical"
    case country = "Country"
    case latin = "Latin & World"
    case chill = "Chill"
    case talk = "News & Talk"
    case mixed = "Mixed"

    var id: String { rawValue }

    /// Reads saved genres, including longer names from older builds (0.55 to 0.66).
    init(from decoder: Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        switch name {
        case "Electronic & Dance": self = .electronic
        case "Country & Folk": self = .country
        default: self = Genre(rawValue: name) ?? .mixed
        }
    }

    /// Maps one of TuneIn's genre names ("Adult Alternative", "Public Radio", "Smooth Jazz") onto
    /// these genres. nil when it doesn't say much ("Variety"), so the name-based guess is used.
    static func fromTuneIn(_ name: String) -> Genre? { fromCategory(name) }

    /// Maps an outside genre name (TuneIn's, or Apple's for an artist: "Hip-Hop/Rap", "R&B/Soul",
    /// "Singer/Songwriter") onto these genres. nil when it doesn't say much.
    static func fromCategory(_ name: String) -> Genre? {
        let n = name.lowercased()
        if ["variety", "holiday", "soundtrack", "christian", "children", "vocal", "fitness"].contains(where: n.contains) { return nil }
        let extra: [(Genre, [String])] = [
            (.hipHop, ["hip-hop/rap", "rap"]),
            (.rnb, ["r&b/soul"]),
            (.country, ["singer/songwriter"]),
            (.audiobooks, ["audiobook", "spoken word", "books"]),
            (.talk, ["public radio", "news", "talk", "sports", "comedy", "religion", "spoken"]),
            (.rock, ["adult alternative", "aaa", "college"]),
            (.pop, ["adult contemporary", "top 40", "classic hits", "oldies", "adult hits", "contemporary hit"]),
            (.latin, ["world", "international", "caribbean", "african", "celtic", "asian"]),
            (.chill, ["easy listening", "lounge", "new age"]),
        ]
        for (genre, words) in extra where words.contains(where: n.contains) { return genre }
        let guess = Genre.guess(from: name)
        return guess == .mixed ? nil : guess
    }

    /// A–Z, except News & Talk is always next to last and Mixed always last.
    static var defaultOrder: [Genre] { ranked(by: [:]) }

    /// The long-press Genre menu: always defaultOrder, never listening order (Dean, 0.72).
    static var pickerOrder: [Genre] { defaultOrder }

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
        // Not "podcast": plenty of podcasts on SoundCloud and Mixcloud are DJ mixes (Dean, 0.68).
        (.audiobooks, ["audiobook", "audio book", "audible", "chapter", "narrated", "unabridged", "abridged"]),
        (.talk, ["news", "talk", "npr", "sports", "espn", "bbc world", "c-span"]),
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
    /// The genre you set; else TuneIn's genre for a station; else a guess from the title and description.
    /// Audible channels are audiobooks unless you say otherwise.
    var effectiveGenre: Genre {
        genre ?? tuneInGenre ?? artistGenre ?? (service == "Audible" ? .audiobooks : Genre.guess(from: title + " " + subtitle))
    }
}
