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
    /// One genre, but one you only want when you pick it: Christmas music, say (Dean, 1.82).
    /// Left out of Suggested Listens unless the Other chip is picked.
    case other = "Other"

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
        if ["holiday", "christmas"].contains(where: n.contains) { return .other }
        if ["variety", "soundtrack", "christian", "children", "vocal", "fitness"].contains(where: n.contains) { return nil }
        let extra: [(Genre, [String])] = [
            (.hipHop, ["hip-hop/rap", "rap"]),
            (.rnb, ["r&b/soul"]),
            (.country, ["singer/songwriter"]),
            (.audiobooks, ["audiobook", "audiobooks", "spoken word", "books"]),
            (.talk, ["public radio", "news", "talk", "sports", "comedy", "religion", "spoken"]),
            (.rock, ["adult alternative", "aaa", "college"]),
            (.pop, ["adult contemporary", "top 40", "classic hits", "oldies", "adult hits", "contemporary hit"]),
            (.latin, ["world", "international", "caribbean", "african", "celtic", "asian"]),
            (.chill, ["easy listening", "lounge", "new age"]),
        ]
        for (genre, words) in extra where words.contains(where: { containsWord($0, in: n) }) { return genre }
        let guess = Genre.guess(from: name)
        return guess == .mixed ? nil : guess
    }

    /// A–Z, except News & Talk, Mixed and Other always come last, in that order.
    static var defaultOrder: [Genre] { ranked(by: [:]) }

    /// The long-press Genre menu: always defaultOrder, never listening order (Dean, 0.72).
    static var pickerOrder: [Genre] { defaultOrder }

    /// Most listened first (plays per genre), A–Z for ties and for genres never played, with
    /// News & Talk, Mixed and Other last (in that order) no matter how much they're played.
    static func ranked(by plays: [Genre: Int]) -> [Genre] {
        let pinned: [Genre] = [.talk, .mixed, .other]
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
        (.audiobooks, ["audiobook", "audiobooks", "audio book", "audio books", "audible", "chapter", "narrated", "unabridged", "abridged"]),
        (.talk, ["news", "talk", "npr", "sports", "espn", "bbc world", "c-span"]),
        (.classical, ["classical", "symphony", "orchestra", "baroque", "opera", "piano sonata", "wqxr"]),
        (.jazz, ["jazz", "jazzy", "bebop", "swing", "blue note", "bossa", "blues"]),
        (.electronic, ["electronic", "edm", "house", "techno", "trance", "dubstep", "drum and bass", "dnb",
                       "synthwave", "electro", "electronica", "rave", "club", "dance", "dancing"]),
        (.chill, ["chill", "chillout", "chillhop", "lofi", "lo-fi", "ambient", "relax", "sleep", "study", "focus", "downtempo", "groove salad"]),
        (.hipHop, ["hip hop", "hip-hop", "hiphop", " rap ", " rap,", "trap"]),
        (.rnb, ["r&b", "rnb", "soul", "soulful", "motown", "funk", "funky", "neo soul"]),
        (.rock, ["rock", "metal", "punk", "grunge", "indie", "alternative", "alt ", "classic rock", "emo", "kexp", "rocks"]),
        (.country, ["country", "folk", "americana", "bluegrass", "acoustic", "singer-songwriter"]),
        (.latin, ["latin", "reggaeton", "salsa", "cumbia", "afrobeat", "reggae", "k-pop", "world", "bollywood"]),
        (.pop, ["pop", "hits", "top 40", "chart", "80s", "90s", "00s"]),
    ]

    /// Words that mean Other: seasonal music you only want when you pick it. Not a bare
    /// "holiday", which is also a singer's name.
    private static let otherWords = ["christmas", "xmas", "hanukkah", "halloween", "carols", "holiday music",
                                     "holiday hits", "holiday classics", "holiday favorites", "happy holidays"]

    /// The word that makes this Other ("christmas"), if any. It wins over every other word:
    /// "Christmas Jazz" is Other, not Jazz and not Mixed.
    static func otherWord(in text: String) -> String? {
        if let known = GenreGuessCache.otherWord(for: text) { return known }
        let t = text.lowercased()
        let word = otherWords.first { containsWord($0, in: t) }
        GenreGuessCache.setOtherWord(word, for: text)
        return word
    }

    /// Best guess from text: the one genre its words point to. Nothing, or words from more than
    /// one genre (BBC Radio 1's description mentions several), means Mixed (Dean, 0.99).
    /// A seasonal word such as "christmas" means Other whatever else is there.
    ///
    /// The answer for a given text never changes, and the screens ask for it for every Channel
    /// every time they redraw, so it's remembered (2.71). Working it out afresh each time made
    /// the app slow on older devices.
    static func guess(from text: String) -> Genre {
        if let known = GenreGuessCache.guess(for: text) { return known }
        let genre: Genre
        if otherWord(in: text) != nil { genre = .other }
        else {
            let hits = matchedKeywords(in: text)
            genre = hits.count == 1 ? hits[0].0 : .mixed
        }
        GenreGuessCache.setGuess(genre, for: text)
        return genre
    }

    /// Generic chart words. They count toward Pop only when no other genre is mentioned, so
    /// "Classic Rock Hits" is still Rock and "Reggaeton Hits" still Latin & World.
    private static let weakPopWords: Set<String> = ["hits", "chart", "top 40", "80s", "90s", "00s"]

    /// Every genre whose words appear in `text`, each with the first word that matched, in
    /// keyword order.
    static func matchedKeywords(in text: String) -> [(Genre, String)] {
        let t = text.lowercased()
        var hits: [(Genre, String)] = []
        var popOnlyWeak = false
        for (genre, words) in keywords {
            let found = words.filter { containsWord($0, in: t) }
            guard let first = found.first else { continue }
            if genre == .pop { popOnlyWeak = found.allSatisfy(weakPopWords.contains) }
            hits.append((genre, first.trimmingCharacters(in: .whitespaces)))
        }
        if hits.count > 1 && popOnlyWeak { hits.removeAll { $0.0 == .pop } }
        return hits
    }

    /// The genre and the word that decided it, when exactly one genre matched.
    static func matchedKeyword(in text: String) -> (Genre, String)? {
        let hits = matchedKeywords(in: text)
        return hits.count == 1 ? hits[0] : nil
    }

    /// Whole words only (0.98): "emo" used to match "memories", "pop" matched "popular",
    /// "house" matched "warehouse" and "rave" matched "travel".
    static func containsWord(_ keyword: String, in text: String) -> Bool {
        let word = keyword.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        guard !word.isEmpty else { return false }
        // Most words aren't in the text at all: a plain look first skips the slower whole-word check (2.71).
        guard text.contains(word) else { return false }
        let pattern = "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: word) + "(?![a-z0-9])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Remembers genre guesses by the text they were made from (2.71). Safe from any thread.
enum GenreGuessCache {
    private static let lock = NSLock()
    private static var guesses: [String: Genre] = [:]
    private static var otherWords: [String: String?] = [:]
    /// Far more than a library holds; past this it starts over rather than grow without end.
    private static let limit = 5000

    static func guess(for text: String) -> Genre? {
        lock.lock(); defer { lock.unlock() }
        return guesses[text]
    }

    static func setGuess(_ genre: Genre, for text: String) {
        lock.lock(); defer { lock.unlock() }
        if guesses.count >= limit { guesses.removeAll() }
        guesses[text] = genre
    }

    /// nil: not worked out yet. Otherwise the word found, which may itself be nil (no seasonal word).
    static func otherWord(for text: String) -> String?? {
        lock.lock(); defer { lock.unlock() }
        return otherWords[text]
    }

    static func setOtherWord(_ word: String?, for text: String) {
        lock.lock(); defer { lock.unlock() }
        if otherWords.count >= limit { otherWords.removeAll() }
        otherWords.updateValue(word, forKey: text)
    }

    /// For tests.
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        guesses.removeAll()
        otherWords.removeAll()
    }
}

extension Listen {
    /// Where this channel's genre came from, in plain words, for the long-press Genre menu.
    var genreReason: String {
        if genre != nil { return "You picked this genre" }
        if let tuneInGenre {
            let name = (tuneInGenreName ?? "").isEmpty ? tuneInGenre.rawValue : tuneInGenreName!
            return "TuneIn lists it as “\(name)”"
        }
        if let word = seasonalWord { return "Guessed from the word “\(word)” in its name or description" }
        if artistGenre != nil { return kind == .station ? "From the artists it plays" : "From its artists" }
        if service == "Audible" { return "Audible is always Audiobooks" }
        if let word = Genre.otherWord(in: title + " " + subtitle) { return "Guessed from the word “\(word)” in its name or description" }
        let hits = Genre.matchedKeywords(in: title + " " + subtitle)
        if hits.count == 1 { return "Guessed from the word “\(hits[0].1)” in its name or description" }
        if hits.count > 1 {
            let list = hits.map { "\($0.0.rawValue) (“\($0.1)”)" }.joined(separator: ", ")
            return "Matched several genres: \(list), so Mixed"
        }
        if let name = tuneInGenreName, !name.isEmpty { return "TuneIn says “\(name)”, which doesn't fit a genre here" }
        return "No clues yet"
    }

    /// The genre you set; else TuneIn's genre for a station; else a guess from the title and description.
    /// Audible channels are audiobooks unless you say otherwise.
    /// A seasonal name ("Christmas Classics") makes it Other, ahead of what its artists say:
    /// Bing Crosby is Pop, but his Christmas playlist is still one you only want in December.
    var effectiveGenre: Genre {
        genre ?? tuneInGenre ?? (seasonalWord != nil ? .other : nil) ?? artistGenre
            ?? (service == "Audible" ? .audiobooks : Genre.guess(from: title + " " + subtitle))
    }

    /// The seasonal word in this channel's own name, if any (not its description, which for a
    /// playlist can be a genre hint from Sonos).
    var seasonalWord: String? { Genre.otherWord(in: title) }
}
