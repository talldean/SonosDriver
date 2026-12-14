import Foundation

/// Everything the home screen lists, worked out in one go (2.81). The screen used to work each
/// part out again on every redraw, and it redraws every time anything in the app changes.
/// AppModel.homeSections keeps the last answer until something it depends on changes.
struct HomeSections: Equatable {
    /// One Favorites row: a genre and its Channels.
    struct Row: Equatable {
        var genre: Genre
        var items: [Listen]
    }

    /// Nothing in the library at all (shows the welcome text).
    var libraryIsEmpty = true
    /// The Source chips: All first, then each source with Channels.
    var sources: [SourceFilter] = [.all]
    /// The Kind chips: All, then each kind with Channels left after the Genre and Source picks.
    var kinds: [KindFilter] = [.all]
    /// The genre chips for the picked sources (Kind picks don't narrow them).
    var genres: [Genre] = []
    /// Nothing matches the picked source and genre.
    var isEmpty = true
    var suggested: [Listen] = []
    var newChannels: [Listen] = []
    var recent: [Listen] = []
    var favorites: [Row] = []
    /// Sources and genres turned off in Settings that have Channels.
    var hiddenSources = 0
    var hiddenGenres = 0

    /// Calls the library's own functions exactly as the home screen did before 2.81. The two
    /// turned-off sets are read once by the caller and passed down, so what is built can't
    /// disagree with what the caller remembers it by.
    static func build(library: LibraryStore, source: SourceFilter, kind: KindFilter = .all, genre: Genre?, shuffleSeed: UInt64?,
                      now: Date, disabledSources: Set<String>, disabledGenres: Set<Genre>) -> HomeSections {
        build(library: library, sources: [source], kinds: [kind], genres: genre.map { [$0] } ?? [], shuffleSeed: shuffleSeed,
              now: now, disabledSources: disabledSources, disabledGenres: disabledGenres)
    }

    /// Several picks per row (Dean, Dec 14): any of a row's picks, and every row. Empty = All.
    static func build(library: LibraryStore, sources: Set<SourceFilter>, kinds: Set<KindFilter>, genres: Set<Genre>, shuffleSeed: UInt64?,
                      now: Date, disabledSources: Set<String>, disabledGenres: Set<Genre>) -> HomeSections {
        var sections = HomeSections()
        let visible = library.enabledOnly(disabled: disabledSources, disabledGenres: disabledGenres)
        // Dean, Dec 14 ("Follow Genre and Source"): the Source picks narrow the Genre pills, and
        // the Source and Genre picks together narrow the Kind pills. Kind picks narrow neither.
        // The Source pills always list every visible source.
        let bySource = visible.filtered(by: sources)
        let byGenre = bySource.filtered(by: genres)
        let shown = byGenre.filtered(by: kinds)
        sections.libraryIsEmpty = library.listens.isEmpty
        sections.sources = [.all] + visible.sourcesWithChannels(in: LibraryStore.sourceOrder)
        sections.kinds = [.all] + byGenre.kindsWithChannels
        sections.genres = bySource.genres
        sections.isEmpty = shown.listens.isEmpty
        if !sections.isEmpty {
            sections.suggested = shown.suggested(now: now, genres: genres)
            sections.newChannels = shown.newChannels(now: now)
            sections.recent = shown.recent
            let rows = shuffleSeed.map { shown.favoritesByGenre(shuffledWith: $0) } ?? shown.favoritesByGenre
            sections.favorites = rows.map { Row(genre: $0.0, items: $0.1) }
        }
        sections.hiddenSources = Set(library.listens.map(\.service)).intersection(disabledSources).filter { !$0.isEmpty }.count
        sections.hiddenGenres = Set(library.listens.map(\.effectiveGenre)).intersection(disabledGenres).count
        return sections
    }
}
