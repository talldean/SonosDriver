import Foundation

/// The source picker at the top of the home screen.
enum SourceFilter: String, CaseIterable, Identifiable {
    // All first, then alphabetical; the picker shows them in this order.
    case all = "All"
    case amazonMusic = "Amazon Music"
    case audible = "Audible"
    case mixcloud = "Mixcloud"
    case pandora = "Pandora"
    case sonosRadio = "Sonos Radio"
    case soundCloud = "SoundCloud"
    case spotify = "Spotify"
    case tuneIn = "TuneIn"
    case youTubeMusic = "YouTube Music"

    var id: String { rawValue }

    /// Most listened first, A–Z for ties and when there's no history. "All" isn't included.
    static func ranked(by plays: [String: Int]) -> [SourceFilter] {
        allCases.filter { $0 != .all }.sorted {
            (-(plays[$0.rawValue] ?? 0), $0.rawValue.lowercased()) < (-(plays[$1.rawValue] ?? 0), $1.rawValue.lowercased())
        }
    }
}

/// The app's own library of stations and playlists, with play history. Stored on the phone.
struct LibraryStore {
    /// Each Sonos system has its own library file (see Household).
    private static var fileURL: URL { URL.documentsDirectory.appendingPathComponent(Household.fileName("library")) }
    private(set) var listens: [Listen] = []
    /// The list as last written to the file (2.75). Saving compares against it, so the file is
    /// never read back, and a change that changes nothing writes nothing.
    private var saved: [Listen] = []
    /// A filtered copy for the screen (filtered(by:), enabledOnly). It must never write: it
    /// holds only part of the library.
    private var isView = false
    /// How many times the library file has been written. For tests.
    private(set) static var writeCount = 0

    init() {
        // Only the first system's library says whether this install is from before 2.76.
        if !AppInfo.isRunningTests, Household.isPrimary {
            TuneIn.keepEarlierProAccount(hadLibrary: FileManager.default.fileExists(atPath: Self.fileURL.path))
        }
        if let data = try? Data(contentsOf: Self.fileURL),
           let decoded = try? JSONDecoder().decode([Listen].self, from: data) {
            listens = decoded
            saved = decoded   // before the fix-ups below, so they are recorded as changes
            // "Google Play Music Station" → "Google Play Music (discontinued)".
            for i in listens.indices { listens[i].service = Listen.cleanService(listens[i].service) }
            var changed = relabelSources()
            changed = mergeDuplicates() > 0 || changed
            // 0.68: "podcast" no longer means News & Talk. TuneIn genres saved as News & Talk
            // before then may have come from that word, so those stations ask TuneIn again.
            // 0.98: ask TuneIn again once, to keep its genre name for "why this genre".
            if !UserDefaults.standard.bool(forKey: Household.key("relookedTuneInNames")) {
                for i in listens.indices where listens[i].kind == .station && listens[i].tuneInGenreName == nil {
                    listens[i].tuneInLookedUp = nil
                    changed = true
                }
                UserDefaults.standard.set(true, forKey: Household.key("relookedTuneInNames"))
            }
            if !UserDefaults.standard.bool(forKey: Household.key("relookedTalkGenres")) {
                for i in listens.indices where listens[i].tuneInGenre == .talk {
                    listens[i].tuneInGenre = nil
                    listens[i].tuneInLookedUp = nil
                    changed = true
                }
                UserDefaults.standard.set(true, forKey: Household.key("relookedTalkGenres"))
            }
            if changed { save() }
        }
    }

    private init(listens: [Listen]) { self.listens = listens; isView = true }

    /// Re-works out each channel's source and kind with the app's current knowledge. A channel
    /// saved before a source was known (an Audible book saved as "Other" before 0.81) moves to
    /// its real source, so it shows up in the picker and gets that source's genre. The old name
    /// is kept as a hint. Returns whether anything changed.
    mutating func relabelSources() -> Bool {
        var changed = false
        for i in listens.indices {
            let l = listens[i]
            let service = Listen.service(uri: l.uri, metadata: l.metadata, hint: l.service)
            // 0.92 could save an artist as radio that plays nothing: put its container link back.
            if l.isArtist, l.uri.hasPrefix("x-sonosapi-radio:"),
               let container = l.artistVariants.first(where: { $0.uri.contains("&flags=8300&") && $0.uri.hasPrefix("x-rincon-cpcontainer:10050044") }) {
                listens[i].uri = container.uri
                listens[i].kind = .playlist
                changed = true
                continue
            }
            let kind = l.kind == .other ? Listen.kind(for: l.uri) : l.kind
            if service != l.service || kind != l.kind {
                listens[i].service = service
                listens[i].kind = kind
                changed = true
            }
        }
        return changed
    }

    /// A read-only view of the library limited to one source. Every home section is computed
    /// from `listens`, so filtering here filters them all. Never saved.
    func filtered(by source: SourceFilter) -> LibraryStore {
        source == .all ? self : LibraryStore(listens: listens.filter { $0.service == source.rawValue })
    }

    /// Several sources at once (any of them); empty means all (Dean, Dec 14).
    func filtered(by sources: Set<SourceFilter>) -> LibraryStore {
        let names = Set(sources.filter { $0 != .all }.map(\.rawValue))
        return names.isEmpty ? self : LibraryStore(listens: listens.filter { names.contains($0.service) })
    }

    /// Several kinds at once; empty means all.
    func filtered(by kinds: Set<KindFilter>) -> LibraryStore {
        let picked = kinds.subtracting([.all])
        return picked.isEmpty ? self : LibraryStore(listens: listens.filter { picked.contains($0.kindFilter) })
    }

    /// Several genres at once; empty means all.
    func filtered(by genres: Set<Genre>) -> LibraryStore {
        genres.isEmpty ? self : LibraryStore(listens: listens.filter { genres.contains($0.effectiveGenre) })
    }

    /// Same idea for the Kind chips (TODO 18).
    func filtered(by kind: KindFilter) -> LibraryStore {
        kind == .all ? self : LibraryStore(listens: listens.filter { $0.kindFilter == kind })
    }

    /// The kinds (in chip order) that have at least one channel in this library.
    var kindsWithChannels: [KindFilter] {
        let present = Set(listens.map(\.kindFilter))
        return KindFilter.allCases.filter { $0 != .all && present.contains($0) }
    }

    /// The library without channels from sources you turned off in Settings › Sources. Never
    /// saved, so turning a source back on brings everything back as it was.
    /// Genres turned off in Settings › Genres hide their channels the same way.
    func enabledOnly(disabled: Set<String> = LibraryStore.disabledSources,
                     disabledGenres: Set<Genre> = LibraryStore.disabledGenres) -> LibraryStore {
        if disabled.isEmpty && disabledGenres.isEmpty { return self }
        return LibraryStore(listens: listens.filter {
            !disabled.contains($0.service) && !disabledGenres.contains($0.effectiveGenre)
        })
    }

    /// Genres turned off in Settings › Genres.
    static var disabledGenres: Set<Genre> {
        get { Set((UserDefaults.standard.stringArray(forKey: Household.key("disabledGenres")) ?? []).compactMap(Genre.init(rawValue:))) }
        set { UserDefaults.standard.set(newValue.map(\.rawValue).sorted(), forKey: Household.key("disabledGenres")) }
    }

    /// The genres for Settings › Genres: every genre you have a channel in, plus any you turned
    /// off, in the Genre menu's order (A–Z, News & Talk and Mixed last).
    func allGenres(disabled: Set<Genre> = LibraryStore.disabledGenres) -> [Genre] {
        let present = Set(listens.map(\.effectiveGenre)).union(disabled)
        return Genre.pickerOrder.filter(present.contains)
    }

    /// Sources turned off in Settings that have channels, and the same for genres.
    var hiddenCounts: (sources: Int, genres: Int) {
        (Set(listens.map(\.service)).intersection(LibraryStore.disabledSources).filter { !$0.isEmpty }.count,
         Set(listens.map(\.effectiveGenre)).intersection(LibraryStore.disabledGenres).count)
    }

    /// The home screen's line about them: "2 sources hidden", "1 genre hidden",
    /// "2 sources and 1 genre hidden". Nil when nothing is hidden.
    static func hiddenNote(sources: Int, genres: Int) -> String? {
        var parts: [String] = []
        if sources > 0 { parts.append(sources == 1 ? "1 source" : "\(sources) sources") }
        if genres > 0 { parts.append(genres == 1 ? "1 genre" : "\(genres) genres") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ") + " hidden"
    }

    /// How many channels are in each genre.
    var channelsByGenre: [Genre: Int] {
        listens.reduce(into: [:]) { $0[$1.effectiveGenre, default: 0] += 1 }
    }

    /// Sources (service names, like "SoundCloud") turned off in Settings › Sources.
    static var disabledSources: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Household.key("disabledSources")) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Household.key("disabledSources")) }
    }

    /// The sources for Settings › Sources: every source you have at least one channel from, plus
    /// any you turned off (so you can turn it back on), A–Z.
    func allSources(disabled: Set<String> = LibraryStore.disabledSources) -> [String] {
        Set(listens.map(\.service) + disabled).filter { !$0.isEmpty }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The sources (in the given order) that have at least one channel in this library.
    func sourcesWithChannels(in order: [SourceFilter]) -> [SourceFilter] {
        let present = Set(listens.map(\.service))
        return order.filter { $0 != .all && present.contains($0.rawValue) }
    }

    /// How many channels come from each source.
    var channelsBySource: [String: Int] {
        listens.reduce(into: [:]) { $0[$1.service, default: 0] += 1 }
    }

    /// Same idea for the genre chips; nil means all genres.
    func filtered(by genre: Genre?) -> LibraryStore {
        guard let genre else { return self }
        return LibraryStore(listens: listens.filter { $0.effectiveGenre == genre })
    }

    func contains(_ uri: String) -> Bool { listen(uri) != nil }

    func listen(_ uri: String) -> Listen? { index(of: uri).map { listens[$0] } }

    /// Where a channel is in the library, matched the same loose way everywhere (lookups and
    /// updates alike), so an update can never add a second copy of something already here.
    private func index(of uri: String) -> Int? {
        if let exact = listens.firstIndex(where: { $0.uri == uri }) { return exact }
        // Stations match by TuneIn ID, since the speaker and old favorites use other URI forms.
        if let id = TuneIn.guideID(in: uri) {
            return listens.firstIndex { $0.kind == .station && TuneIn.guideID(in: $0.uri) == id }
        }
        // Same item, other account link or flags (YouTube Music sn=21 vs sn=32): match by the
        // part before "?" plus the service, so an import never adds it a second time.
        let key = Self.identity(of: uri)
        return listens.firstIndex { Self.identity(of: $0.uri) == key }
    }

    /// The key two copies of the same channel share. Used to merge duplicates.
    static func matchKey(of listen: Listen) -> String {
        if listen.kind == .station, let id = TuneIn.guideID(in: listen.uri) { return "tunein|" + id }
        return identity(of: listen.uri)
    }

    /// Same service and same title, ignoring extra spacing. Sonos Favorites can hold the same
    /// thing twice under two different links (a SoundCloud mix saved twice, for example), and
    /// those two links share nothing else.
    static func titleKey(of listen: Listen) -> String {
        // Case counts: "Retro Cocktail Party" and "Retro cocktail party" are two different
        // YouTube Music playlists in Dean's Sonos Favorites (0.88). Extra spaces don't count.
        let words = listen.title.split(whereSeparator: { $0.isWhitespace })
        return listen.service + "|" + words.joined(separator: " ")
    }

    /// Sonos Favorites with repeats dropped: the same item under another account link or flags,
    /// or the same title from the same service. The first one wins.
    static func withoutDuplicates(_ favorites: [Listen]) -> [Listen] {
        splitDuplicates(favorites).kept
    }

    /// The same, also giving the repeats that were dropped (an exact copy counts too).
    static func splitDuplicates(_ favorites: [Listen]) -> (kept: [Listen], dropped: [Listen]) {
        var seen = Set<String>()
        var kept: [Listen] = [], dropped: [Listen] = []
        for l in favorites {
            let keys = [matchKey(of: TuneIn.normalized(l)), "title|" + titleKey(of: l)]
            if keys.contains(where: seen.contains) {
                dropped.append(l)
            } else {
                seen.formUnion(keys)
                kept.append(l)
            }
        }
        return (kept, dropped)
    }

    /// Whether the library already has a favorite with this service and title.
    func hasFavorite(titled listen: Listen) -> Bool {
        let key = Self.titleKey(of: listen)
        return listens.contains { $0.isFavorite && Self.titleKey(of: $0) == key }
    }

    /// A URI without the account-specific parts of its query: "x-rincon-cpcontainer:1004004cABC|284".
    /// Remembered by link (LinkCache).
    static func identity(of uri: String) -> String {
        if let known = LinkCache.identity(for: uri) { return known }
        var base = uri.split(separator: "?", maxSplits: 1).first.map(String.init) ?? uri
        // "track%3a123" and "track%3A123" and "track:123" are the same thing.
        base = base.removingPercentEncoding ?? base
        let identity = base + "|" + (queryValue("sid", in: uri) ?? "")
        LinkCache.setIdentity(identity, for: uri)
        return identity
    }

    /// Adds or updates a listen. Keeps history and favorite flag if it already exists.
    /// `fromSonos` records where a favorite came from; when it's left out and this call turns a
    /// non-favorite into a favorite, the favorite counts as added in this app.
    /// `markNew: false` keeps a channel out of New Channels (Clear and Reload uses it).
    mutating func upsert(_ incoming: Listen, favorite: Bool? = nil, fromSonos: Bool? = nil, markNew: Bool = true) {
        put(incoming, favorite: favorite, fromSonos: fromSonos, markNew: markNew)
        save()
    }

    /// upsert without the save, for actions that change more than one thing and save once at
    /// the end (a play, an import, a reload).
    private mutating func put(_ incoming: Listen, favorite: Bool? = nil, fromSonos: Bool? = nil, markNew: Bool = true) {
        let listen = TuneIn.normalized(incoming)
        func applyOrigin(_ l: inout Listen, wasFavorite: Bool) {
            if let fromSonos { l.fromSonos = fromSonos }
            else if favorite == true && !wasFavorite { l.fromSonos = false }
            if markNew && favorite == true && !wasFavorite { l.addedAt = Date() }
        }
        if let i = index(of: listen.uri) {
            var existing = listens[i]
            let wasFavorite = existing.isFavorite
            existing.title = listen.title
            existing.metadata = listen.metadata
            existing.artURL = listen.artURL ?? existing.artURL
            if let favorite { existing.isFavorite = favorite }
            applyOrigin(&existing, wasFavorite: wasFavorite)
            listens[i] = existing
        } else {
            var new = listen
            if let favorite { new.isFavorite = favorite }
            applyOrigin(&new, wasFavorite: false)
            listens.append(new)
        }
    }

    /// Brings in channels from a backup. A channel already here is combined with the backup's
    /// copy (favorite if either is, play history joined); new ones are added as they were.
    /// Returns how many were new.
    @discardableResult
    mutating func merge(_ incoming: [Listen]) -> Int {
        var added = 0
        for listen in incoming {
            if let i = index(of: listen.uri) {
                var combined = Self.combine(listens[i], listen)
                combined.plays = Array(Set(listens[i].plays + listen.plays).sorted().suffix(200))   // no repeats if restored twice
                listens[i] = combined
            } else {
                listens.append(listen)
                added += 1
            }
        }
        _ = mergeDuplicates()
        save()
        return added
    }

    mutating func recordPlay(_ incoming: Listen) {
        let listen = TuneIn.normalized(incoming)
        put(listen)
        guard let i = index(of: listen.uri) else { return }
        listens[i].plays.append(Date())
        listens[i].addedAt = nil   // played, so no longer new
        if listens[i].plays.count > 200 { listens[i].plays.removeFirst(listens[i].plays.count - 200) }
        save()
    }

    mutating func toggleFavorite(_ listen: Listen) {
        upsert(listen, favorite: !(self.listen(listen.uri)?.isFavorite ?? false))
    }

    /// Fills in a picture for a channel that has none. Never replaces one it already has.
    mutating func setArtworkIfMissing(_ url: URL, for uri: String) {
        guard let i = index(of: uri), listens[i].artURL == nil else { return }
        listens[i].artURL = url
        save()
    }

    /// Records what TuneIn said about a station (genre, and a logo if it has none).
    mutating func setTuneInDetails(genre: Genre?, logo: URL?, for uri: String, genreName: String? = nil) {
        setTuneInDetails([StationDetails(uri: uri, genre: genre, genreName: genreName, logo: logo)])
    }

    /// What TuneIn said about one station.
    struct StationDetails {
        var uri: String
        var genre: Genre?
        var genreName: String?
        var logo: URL?
    }

    /// The same for several stations at once, saved once (the launch lookup, 2.75).
    mutating func setTuneInDetails(_ batch: [StationDetails]) {
        for details in batch {
            guard let i = index(of: details.uri) else { continue }
            listens[i].tuneInGenre = details.genre
            listens[i].tuneInGenreName = details.genreName ?? ""
            listens[i].tuneInLookedUp = Date()
            if listens[i].artURL == nil, let logo = details.logo { listens[i].artURL = logo }
        }
        save()
    }

    /// Songs a station must play by artists of one genre before that becomes its genre.
    static let airplayVotesNeeded = 5

    /// Counts one song heard on a station, by an artist of `genre`. Once one genre has at least
    /// `airplayVotesNeeded` songs and at least 40% of all of them (with no tie), it becomes the
    /// station's learned genre, and keeps being re-decided as more songs are heard. A genre you
    /// set yourself still wins (see effectiveGenre).
    mutating func addAirplayVote(_ genre: Genre, for uri: String) {
        guard let i = index(of: uri) else { return }
        var votes = listens[i].airplayVotes ?? [:]
        votes[genre, default: 0] += 1
        listens[i].airplayVotes = votes
        if let winner = Self.airplayWinner(votes) { listens[i].artistGenre = winner }
        listens[i].artistGenreChecked = Date()
        save()
    }

    static func airplayWinner(_ votes: [Genre: Int]) -> Genre? {
        let total = votes.values.reduce(0, +)
        guard let top = ArtistGenres.winner(of: votes, minimumVotes: airplayVotesNeeded),
              Double(votes[top] ?? 0) >= 0.4 * Double(total) else { return nil }
        return top
    }

    mutating func setArtistGenre(_ genre: Genre?, for uri: String) {
        guard let i = index(of: uri) else { return }
        listens[i].artistGenre = genre
        listens[i].artistGenreChecked = Date()
        save()
    }

    /// "Clear Play History": forgets every play and Recent. Channels that are only here because
    /// you played them (not a favorite, no genre you set) go too. Favorites and genres stay.
    mutating func clearPlayHistory() {
        SyncLedger.noteHistoryCleared()   // so synced devices drop their old plays too
        listens.removeAll { !$0.isFavorite && $0.genre == nil }
        for i in listens.indices {
            listens[i].plays = []
            listens[i].lastStarted = nil
        }
        save()
    }

    mutating func setGenre(_ genre: Genre?, for incoming: Listen) {
        let listen = TuneIn.normalized(incoming)
        put(listen)
        guard let i = index(of: listen.uri) else { return }
        listens[i].genre = genre
        save()
    }

    /// Audible books you removed, so playing one again in the Sonos app doesn't bring it back.
    static var removedAudibleBooks: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Household.key("removedAudibleBooks")) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Household.key("removedAudibleBooks")) }
    }

    /// An Audible book seen playing should be added: it's a book, not here yet, and not one you removed.
    func wantsAudibleBook(_ uri: String) -> Bool {
        Listen.isAudibleBook(uri) && !contains(uri) && !Self.removedAudibleBooks.contains(uri)
    }

    mutating func remove(_ listen: Listen) {
        if Listen.isAudibleBook(listen.uri) { Self.removedAudibleBooks.insert(listen.uri) }
        let key = Self.matchKey(of: listen)
        listens.removeAll { $0.uri == listen.uri || Self.matchKey(of: $0) == key }
        save()
    }

    /// "Clear All Favorites and Reload" in Settings: forgets every favorite (and the genres that
    /// were set on them), then makes exactly the given Sonos Favorites the favorites. Channels with
    /// play history stay in the library as non-favorites so Recent and Suggested keep working.
    /// Returns how many favorites there are afterwards.
    @discardableResult
    mutating func replaceFavorites(with sonosFavorites: [Listen]) -> Int {
        reload(sonosFavorites, keep: { _ in false })
    }

    /// "Clear Sonos Favorites and Reload": the same, except favorites added in this app are kept,
    /// with their genres. Favorites saved before origins were tracked count as from Sonos when
    /// they match one of the given Sonos Favorites, and as added in this app otherwise.
    @discardableResult
    mutating func replaceSonosFavorites(with sonosFavorites: [Listen]) -> Int {
        let sonos = LibraryStore(listens: sonosFavorites.map(TuneIn.normalized))
        return reload(sonosFavorites, keep: { l in
            switch l.fromSonos {
            case true?: return false
            case false?: return true
            case nil: return !sonos.contains(l.uri)
            }
        })
    }

    private mutating func reload(_ sonosFavorites: [Listen], keep: (Listen) -> Bool) -> Int {
        listens.removeAll { $0.isFavorite && !keep($0) && $0.plays.isEmpty && $0.lastStarted == nil }
        for i in listens.indices where listens[i].isFavorite && !keep(listens[i]) {
            listens[i].isFavorite = false
            // Start fresh: drop the genre you set and the ones learned later (TuneIn, artists),
            // so they're learned again after the reload.
            listens[i].genre = nil
            listens[i].tuneInGenre = nil
            listens[i].tuneInLookedUp = nil
            listens[i].artistGenre = nil
            listens[i].artistGenreChecked = nil
            listens[i].airplayVotes = nil
        }
        for incoming in Self.withoutDuplicates(sonosFavorites) where incoming.kind != .other && !incoming.isDiscontinued {
            // Reuse an existing entry (matched by TuneIn ID too) so history isn't duplicated.
            let existing = listen(incoming.uri)
            if let existing, existing.isFavorite { continue }   // a kept favorite stays as it is
            if existing == nil && hasFavorite(titled: incoming) { continue }   // same title, other link
            put(existing ?? incoming, favorite: true, fromSonos: true, markNew: false)
        }
        save()
        return listens.filter(\.isFavorite).count
    }

    // MARK: Music service accounts

    /// A value from a Sonos URI's query, such as "sn" (which linked account) or "sid" (which service).
    static func queryValue(_ name: String, in uri: String) -> String? {
        guard let query = uri.split(separator: "?", maxSplits: 1).dropFirst().first else { return nil }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == name { return String(parts[1]) }
        }
        return nil
    }

    /// Copies of `listen` pointed at the other accounts of the same service that this household
    /// uses (learned from the library and `others`, most used first). A favorite saved under an
    /// old or other account link (YouTube Music "sn=21" vs "sn=32") plays under one of these.
    func accountVariants(of listen: Listen, also others: [Listen] = [], limit: Int = 3) -> [Listen] {
        guard let sid = Self.queryValue("sid", in: listen.uri),
              let sn = Self.queryValue("sn", in: listen.uri) else { return [] }
        var counts: [String: Int] = [:]
        for other in listens + others where Self.queryValue("sid", in: other.uri) == sid {
            if let otherSN = Self.queryValue("sn", in: other.uri), otherSN != sn { counts[otherSN, default: 0] += 1 }
        }
        let ranked = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit)
        return ranked.map { candidate in
            var variant = listen
            variant.uri = listen.uri.replacingOccurrences(of: "sn=\(sn)", with: "sn=\(candidate.key)")
            return variant
        }
    }

    /// After a variant plays, remember it so next time plays first try. Keeps history, favorite and genre.
    mutating func replaceURI(of old: Listen, with new: Listen) {
        guard let i = index(of: old.uri),
              !listens.contains(where: { $0.uri == new.uri }) else { return }
        listens[i].uri = new.uri
        listens[i].metadata = new.metadata
        listens[i].kind = Listen.kind(for: new.uri)   // an artist may end up as radio
        save()
    }

    /// Folds copies of the same channel (same TuneIn ID, or same item under another account
    /// link or flags) into one. Older builds could add a copy when a play was recorded under a
    /// slightly different URI. Keeps the favorite copy's URI (else the first), every play, the favorite, and any
    /// genre you set. Returns how many copies were removed.
    @discardableResult
    mutating func mergeDuplicates() -> Int {
        var merged: [Listen] = []
        var position: [String: Int] = [:]
        for l in listens {
            let key = Self.matchKey(of: l)
            guard let i = position[key] else {
                position[key] = merged.count
                merged.append(l)
                continue
            }
            merged[i] = Self.combine(merged[i], l)
        }
        // Second pass: two favorites from Sonos Favorites with the same service and title are the
        // same thing saved twice there under different links. Favorites you added here are left alone.
        var byTitle: [Listen] = []
        var titlePosition: [String: Int] = [:]
        for l in merged {
            guard l.isFavorite, l.fromSonos != false else { byTitle.append(l); continue }
            let key = Self.titleKey(of: l)
            guard let i = titlePosition[key] else {
                titlePosition[key] = byTitle.count
                byTitle.append(l)
                continue
            }
            byTitle[i] = Self.combine(byTitle[i], l)
        }
        let removed = listens.count - byTitle.count
        listens = byTitle
        return removed
    }

    /// Two copies of one channel as one: the favorite's URI and title (else the first's), every
    /// play, the latest start, and the first genre, picture and lookups either one has.
    private static func combine(_ first: Listen, _ l: Listen) -> Listen {
        var keep = first
        if l.isFavorite && !keep.isFavorite {
            keep.uri = l.uri; keep.metadata = l.metadata; keep.title = l.title
            keep.fromSonos = l.fromSonos
        }
        keep.isFavorite = keep.isFavorite || l.isFavorite
        keep.plays = Array((keep.plays + l.plays).sorted().suffix(200))
        keep.lastStarted = [keep.lastStarted, l.lastStarted].compactMap { $0 }.max()
        keep.genre = keep.genre ?? l.genre
        keep.artURL = keep.artURL ?? l.artURL
        keep.tuneInGenre = keep.tuneInGenre ?? l.tuneInGenre
        keep.tuneInLookedUp = keep.tuneInLookedUp ?? l.tuneInLookedUp
        keep.artistGenre = keep.artistGenre ?? l.artistGenre
        keep.artistGenreChecked = keep.artistGenreChecked ?? l.artistGenreChecked
        keep.addedAt = [keep.addedAt, l.addedAt].compactMap { $0 }.min()
        return keep
    }

    /// Writes the library and notes what changed since the last save, for iCloud sync
    /// (SyncLedger). Each action saves once, at its end. Nothing changed (the order counts
    /// too): nothing is written.
    private mutating func save() {
        guard !isView else {
            // A bug if it ever happens: stop in a developer build, but let a test check that nothing is written.
            if !AppInfo.isRunningTests { assertionFailure("a filtered copy of the library must never be saved") }
            return
        }
        guard listens != saved else { return }
        SyncLedger.record(from: saved, to: listens)
        // A write that failed leaves `saved` as it was, so the next save tries again.
        guard let data = try? JSONEncoder().encode(listens),
              (try? data.write(to: Self.fileURL, options: .atomic)) != nil else { return }
        Self.writeCount += 1
        saved = listens
    }

    // MARK: iCloud sync

    /// This device's library and change record, to merge with iCloud's copy.
    var syncSnapshot: SyncSnapshot {
        let ledger = SyncLedger.load()
        return SyncSnapshot(listens: listens, modified: ledger.modified, removed: ledger.removed,
                            historyCleared: ledger.historyCleared, logsCleared: ledger.logsCleared)
    }

    /// Takes the merged library from a sync as it is. Its change dates come from the merge,
    /// not from now, so this device doesn't claim other devices' changes as its own.
    mutating func applySync(_ merged: SyncSnapshot) {
        listens = merged.listens
        if let data = try? JSONEncoder().encode(listens),
           (try? data.write(to: Self.fileURL, options: .atomic)) != nil {
            Self.writeCount += 1
        }
        // Set even if the write failed: the dates come from the merge, and a later save must
        // not date these Channels as changed here.
        saved = listens
        SyncLedger.save(SyncLedger.State(modified: merged.modified, removed: merged.removed,
                                         historyCleared: merged.historyCleared, logsCleared: merged.logsCleared))
    }

    // MARK: Home screen sections

    /// The last five things you listened to for at least 15 seconds, newest first.
    /// (The play history behind Suggested waits 30 seconds.)
    var recent: [Listen] {
        listens.compactMap { l in (l.lastStarted ?? l.lastPlayed).map { (l, $0) } }
            .sorted { $0.1 > $1.1 }
            .prefix(5).map(\.0)
    }

    /// New Channels: up to five favorites added in the last 48 hours and never played, newest
    /// first. Playing one (even briefly, so it shows in Recent) takes it out.
    func newChannels(now: Date = Date()) -> [Listen] {
        listens.enumerated().compactMap { i, l -> (Listen, Date, Int)? in
            guard l.isFavorite, let added = l.addedAt, now.timeIntervalSince(added) <= 48 * 3600,
                  l.plays.isEmpty, l.lastStarted == nil else { return nil }
            return (l, added, i)
        }
        .sorted { ($0.1, $0.2) > ($1.1, $1.2) }   // ties (one import): the later-added first
        .prefix(5).map(\.0)
    }

    mutating func markStarted(_ incoming: Listen) {
        let listen = TuneIn.normalized(incoming)
        put(listen)
        guard let i = index(of: listen.uri) else { return }
        listens[i].lastStarted = Date()
        listens[i].addedAt = nil   // played, so no longer new
        save()
    }

    /// Favorite stations in the order they appear on screen (genre row, then title),
    /// so Next flips through them left to right, top to bottom.
    var favoriteStations: [Listen] {
        favoritesByGenre.flatMap(\.1).filter { $0.kind == .station }
    }

    var favoritePlaylists: [Listen] {
        listens.filter { $0.isFavorite && $0.kind != .station }.sorted(by: Self.byTitle)
    }

    /// What you tend to play at this time of day and day of week, weighted toward recent habits.
    /// Leaves out the first three items in Recent, so nothing shows up twice on screen.
    /// - limit: how many at most. fill: top up with favorites until there are that many (the wide
    ///   widget wants a full grid); otherwise the top-up only happens when history gives fewer than four.
    /// - recentIfEmpty: when skipping Recent leaves nothing, let Recent back in (Dean, Dec 14: the
    ///   widget's filtered half shouldn't come up empty). The home screen doesn't need it: its Recent row is right there.
    func suggested(now: Date = Date(), genre: Genre? = nil, genres: Set<Genre> = [], limit: Int = 8, fill: Bool = false,
                   recentIfEmpty: Bool = false) -> [Listen] {
        let picked = genre.map { genres.union([$0]) } ?? genres
        let cal = Calendar.current
        let nowMinutes = Double(cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now))
        let isWeekend = cal.isDateInWeekend(now)
        let inRecent = Set(recent.prefix(3).map(\.uri))

        func score(_ listen: Listen) -> Double {
            var total = 0.0
            for play in listen.plays {
                let mins = Double(cal.component(.hour, from: play) * 60 + cal.component(.minute, from: play))
                var diff = abs(mins - nowMinutes)
                diff = min(diff, 1440 - diff)                       // wrap around midnight
                let timeMatch = exp(-pow(diff / 90, 2))             // within ~1.5 hours counts most
                let dayMatch = cal.isDateInWeekend(play) == isWeekend ? 1.0 : 0.5
                let ageDays = now.timeIntervalSince(play) / 86_400
                let freshness = pow(0.5, ageDays / 30)              // habits fade over a month
                total += timeMatch * dayMatch * freshness
            }
            return total + (listen.isFavorite ? 0.05 : 0)
        }

        // Other (Christmas music, say) is only suggested when that genre is the one picked.
        let pool = listens.filter { picked.isEmpty ? $0.effectiveGenre != .other : picked.contains($0.effectiveGenre) }
        let scored = pool.filter { !inRecent.contains($0.uri) }
            .map { ($0, score($0)) }
            .filter { $0.1 > 0.05 }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
        // Not enough history: top up with favorites (then anything) in this genre.
        if scored.count >= (fill ? limit : 4) { return scored }
        let extras = pool.sorted { ($0.isFavorite ? 0 : 1, $0.title) < ($1.isFavorite ? 0 : 1, $1.title) }
            .filter { l in !inRecent.contains(l.uri) && !scored.contains { $0.uri == l.uri } }
        let picks = Array((scored + extras).prefix(limit))
        if picks.isEmpty && recentIfEmpty {
            return Array(recent.prefix(3).filter { l in pool.contains { $0.uri == l.uri } }.prefix(limit))
        }
        return picks
    }

    /// Suggestions for the Large and Extra Large widgets (Dean, 2.29). Call it on the visible
    /// library, so nothing from a source or genre hidden in Settings is ever suggested.
    /// With a Source or genre filter set in the app, the first half follow the filter and the
    /// rest go wider (you may have forgotten the filter is on). With no filter they're simply
    /// the top suggestions.
    func widgetSuggestions(source: SourceFilter, kind: KindFilter = .all, genre: Genre?, count: Int, now: Date = Date()) -> [Listen] {
        widgetSuggestions(sources: [source], kinds: [kind], genres: genre.map { [$0] } ?? [], count: count, now: now)
    }

    func widgetSuggestions(sources: Set<SourceFilter>, kinds: Set<KindFilter>, genres: Set<Genre>, count: Int, now: Date = Date()) -> [Listen] {
        let sources = sources.subtracting([.all]), kinds = kinds.subtracting([.all])
        // More than the usual eight (the wide widget, 2.44): ask for that many and fill the list.
        let limit = max(8, count), fill = count > 8
        let wide = suggested(now: now, limit: limit, fill: fill)
        guard !sources.isEmpty || !kinds.isEmpty || !genres.isEmpty else { return Array(wide.prefix(count)) }
        let narrow = filtered(by: sources).filtered(by: kinds).filtered(by: genres).suggested(now: now, genres: genres, limit: limit, fill: fill, recentIfEmpty: true)
        var picks = Array(narrow.prefix((count + 1) / 2))
        // The wider half; then, if that still leaves gaps, more from inside the filter.
        for listen in wide + narrow where picks.count < count && !picks.contains(where: { $0.uri == listen.uri }) {
            picks.append(listen)
        }
        return picks
    }

    /// Genres you actually have something in, in a stable order, for the Suggested chips.
    /// The order genres appear in everywhere (chips, Favorites rows, the genre menu). The app
    /// recomputes it on launch and when it comes to the foreground, so it doesn't shift while
    /// you're tapping around.
    static var genreOrder = Genre.defaultOrder
    /// Same for sources in the Source picker (after All).
    static var sourceOrder = SourceFilter.ranked(by: [:])

    /// Plays per genre and per source, for those orders.
    var playsByGenre: [Genre: Int] { listens.reduce(into: [:]) { $0[$1.effectiveGenre, default: 0] += $1.plays.count } }
    var playsBySource: [String: Int] { listens.reduce(into: [:]) { $0[$1.service, default: 0] += $1.plays.count } }

    var genres: [Genre] {
        let present = Set(listens.map(\.effectiveGenre))
        return Self.genreOrder.filter(present.contains)
    }

    /// All favorites, stations and playlists together, one row per genre.
    var favoritesByGenre: [(Genre, [Listen])] {
        let favorites = listens.filter(\.isFavorite).sorted(by: Self.byTitle)
        let groups = Dictionary(grouping: favorites, by: \.effectiveGenre)
        return Self.genreOrder.compactMap { g in groups[g].map { (g, $0) } }
    }

    /// Favorites rows with each row's channels in a random order. The same seed always gives
    /// the same order, so the 2-second refresh doesn't keep reshuffling; a new seed reshuffles.
    func favoritesByGenre(shuffledWith seed: UInt64) -> [(Genre, [Listen])] {
        favoritesByGenre.map { genre, items in (genre, Self.shuffled(items, seed: seed)) }
    }

    static func shuffled(_ items: [Listen], seed: UInt64) -> [Listen] {
        items.sorted { a, b in
            let ka = shuffleKey(a.id, seed), kb = shuffleKey(b.id, seed)
            return ka != kb ? ka < kb : a.id < b.id
        }
    }

    /// FNV-1a of the id mixed with the seed (stable across launches, unlike hashValue).
    private static func shuffleKey(_ id: String, _ seed: UInt64) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325 ^ seed
        for byte in id.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33   // spread the bits
        return h
    }

    private static func byTitle(_ a: Listen, _ b: Listen) -> Bool {
        a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }
}

extension LibraryStore {
    /// Adds what was read from Sonos Favorites, new ones only. Returns how many were added, how
    /// many of those still learn their genre from a first play, and a note per favorite saying
    /// what happened to it (shown in Settings › Diagnostics).
    mutating func importFavorites(_ favorites: [Listen]) -> (added: Int, awaitingGenre: Int, notes: [String]) {
        var added = 0, awaitingGenre = 0
        var notes: [String] = []
        func note(_ l: Listen, _ outcome: String) {
            let sid = LibraryStore.queryValue("sid", in: l.uri) ?? "?"
            notes.append("\(l.title) — \(outcome)\n  sid \(sid), \(l.service), \(l.kind.rawValue)\n  uri: \(l.uri)")
        }
        let (unique, repeats) = LibraryStore.splitDuplicates(favorites)
        for listen in repeats { note(listen, "skipped: saved twice in Sonos Favorites") }
        for listen in unique {
            if listen.kind == .other || listen.isDiscontinued { continue }   // already noted when read
            if let existing = self.listen(listen.uri) {
                if existing.isFavorite {
                    note(listen, "already a favorite: \(existing.title) (\(existing.service), \(existing.effectiveGenre.rawValue))")
                    continue
                }
                // Already here from playing it (Recent), but not a favorite yet: make it one,
                // keeping its history. Before 0.84 these were skipped as "not new".
                self.put(existing, favorite: true, fromSonos: true)
                note(listen, "promoted: was here from playing it, now a favorite")
            } else if self.hasFavorite(titled: listen) {
                note(listen, "already a favorite with the same title and source")
                continue
            } else {
                self.put(listen, favorite: true, fromSonos: true)
                note(listen, "added")
            }
            added += 1
            if listen.learnsGenreFromArtists && listen.kind == .playlist { awaitingGenre += 1 }
        }
        save()   // once for the whole import (2.75)
        return (added, awaitingGenre, notes)
    }
}
