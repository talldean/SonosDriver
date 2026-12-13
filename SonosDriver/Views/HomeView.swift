import SwiftUI

/// Main screen: Suggested, Recent, and Favorites (stations and playlists together, by genre).
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    /// Opens the Rooms sheet owned by ContentView (same as the speaker button).
    @Binding var showRooms: Bool
    @State private var showTuneInSearch = false
    @State private var showChannelSearch = false
    /// Settings opened from the "hidden" line at the bottom, on the sections it's about.
    @State private var hiddenSettings: SettingsFocus?
    /// Compact height means landscape on iPhone: the room name moves into the top bar to save a row.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Settings › Accessibility › Motion › Reduce Motion: no lift-and-tilt on shuffle (Dean, 2.17).
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isLandscape: Bool { verticalSizeClass == .compact }
    /// The home screen's size, to tell when an iPad is on its side.
    @State private var viewSize: CGSize = .zero
    /// iPad, wider than tall, with room for a side card (not a narrow Split View): the player
    /// goes in a card at the bottom right (Dean, 2.26, a trial). Nothing else changes.
    private var isPadLandscape: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && viewSize.width > viewSize.height && viewSize.width >= 900
    }
    /// The player sits in a card on the right: iPhone landscape (at the top) and iPad landscape (at the bottom).
    private var playerOnSide: Bool { isLandscape || isPadLandscape }
    @State private var toast: String?
    @AppStorage("sourceFilter") private var source = SourceFilter.all
    /// Stations, Playlists or Albums (Dean, TODO 18).
    @AppStorage("kindFilter") private var kind = KindFilter.all
    /// Favorites shuffle: nil = normal order; a seed = shuffled (a new seed each time it's turned on).
    @State private var shuffleSeed: UInt64?
    /// True for a moment while the Favorites cards lift and tilt during a shuffle.
    @State private var shuffling = false
    /// The floating controls panel's width in landscape.
    static let landscapePanelWidth: CGFloat = 340
    /// The iPad's card is a third larger (Dean, 2.28).
    static let padPanelWidth: CGFloat = 452

    var body: some View {
        // Attached to the scroll view itself so the last row can scroll fully above the bar.
        // Portrait: the controls sit along the bottom. Landscape (iPhone): they float in a panel
        // on the right, over the Channels (Dean liked it floating, 1.36).
        channels
            .safeAreaInset(edge: .bottom) {
                if !playerOnSide { NowPlayingBar() }
            }
            .safeAreaInset(edge: .trailing, spacing: 0) {
                if isLandscape {
                    NowPlayingBar()
                        .frame(width: Self.landscapePanelWidth)
                        // At the top, level with the filter rows beside it (Dean, 2.17).
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            // iPad on its side: the card floats over the bottom right corner and doesn't move up
            // (Dean, 2.26). It floats instead of taking a column, so the Channels and their
            // scroll bar keep the full width of the screen (2.28).
            .overlay(alignment: .bottomTrailing) {
                if isPadLandscape {
                    NowPlayingBar(roomy: true)
                        .frame(width: Self.padPanelWidth)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { viewSize = $0 }
        .toolbar {
            if isLandscape {
                ToolbarItem(placement: .principal) { compactRoomButton }
            }
            // Top bar groups (Dean, 2.22): Speaker and Sonos on the left, Alarms and Settings (both
            // in ContentView), then Search and Add. The gap sets those apart from these two; it
            // needs iOS 26, and before that the four simply stay in one row.
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showChannelSearch = true } label: { Label("Search Channels", systemImage: "magnifyingglass") }
            }
            ToolbarItem(placement: .topBarTrailing) { addMenu }
        }
        .sheet(isPresented: $showTuneInSearch) { TuneInSearchView() }
        .sheet(isPresented: $showChannelSearch) { ChannelSearchView() }
        .sheet(isPresented: Binding(get: { hiddenSettings != nil }, set: { if !$0 { hiddenSettings = nil } })) {
            SettingsView(focus: hiddenSettings)
        }
        .onChange(of: source) { _, _ in model.genreFilter = nil }
        .onChange(of: model.toastMessage) { _, message in
            guard let message else { return }
            show(message)
            model.toastMessage = nil
        }
        .onChange(of: visibleSources, initial: true) { _, sources in
            if !sources.contains(source) { source = .all }
        }
        .onChange(of: sections.kinds, initial: true) { _, kinds in
            if !kinds.contains(kind) { kind = .all }
        }
        .onChange(of: kind) { _, _ in model.syncWidgetSuggestions() }   // the widgets' first half follows it too
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.footnote)
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { self.toast = nil }
            }
        }
        .animation(.default, value: toast)
    }

    /// All, plus each source you have channels from. A source whose last channel you removed
    /// drops out (and if it was selected, the picker goes back to All).
    private var visibleSources: [SourceFilter] { sections.sources }

    /// Everything listed below, worked out once per change (2.81), not once per redraw.
    private var sections: HomeSections { model.homeSections(source: source, kind: kind, shuffleSeed: shuffleSeed) }

    /// Large-title-style room name. Tapping it opens Rooms, the same as the speaker button.
    private var roomHeader: some View {
        Button { showRooms = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.selectedGroupName ?? "Sonos")
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .accessibilityLabel("Room: \(model.selectedGroupName ?? "none")")
        .accessibilityHint("Opens Rooms")
    }

    /// The room name for the top bar in landscape. Tapping it opens Rooms, like the big header.
    private var compactRoomButton: some View {
        Button { showRooms = true } label: {
            HStack(spacing: 4) {
                Text(model.selectedGroupName ?? "Sonos")
                    .font(.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Room: \(model.selectedGroupName ?? "none")")
        .accessibilityHint("Opens Rooms")
    }

    private var addMenu: some View {
        Menu {
            Button {
                Task {
                    await addNewFromSonos()
                }
            } label: {
                Label("Add New From Sonos Favorites", systemImage: "square.and.arrow.down")
            }
            if model.libraryHasTuneIn {   // once a TuneIn Channel has been imported (Dean, 2.87)
                Button { showTuneInSearch = true } label: {
                    Label("Find a TuneIn Channel", systemImage: "antenna.radiowaves.left.and.right")
                }
            }
            Button {
                Task { show(await model.saveCurrent()) }
            } label: {
                Label("Save What's Playing", systemImage: "heart")
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuOrder(.fixed)   // keep this order even when iOS opens the menu upward
    }

    /// Pulls in anything added to Sonos Favorites since last time (from the + menu).
    /// Only adds new items; existing ones (and genres you've set) are left alone.
    private func addNewFromSonos() async {
        let result = await model.importSonosFavorites()
        show(result.added == 0 ? "No new channels in Sonos Favorites."
                               : "Added \(result.added) new \(result.added == 1 ? "channel" : "channels") from Sonos Favorites." + result.genreNote)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No channels yet", systemImage: "music.note.house")
        } description: {
            Text("Add channels from TuneIn and YouTube Music. The app learns what you play and when, and suggests it next time.")
        } actions: {
            if model.libraryHasTuneIn {
                Button("Find a TuneIn Channel") { showTuneInSearch = true }
                    .buttonStyle(.borderedProminent)
            }
            Button("Add From Sonos Favorites") {
                Task {
                    let result = await model.importSonosFavorites()
                    show(result.added == 0 ? "No channels found in Sonos Favorites."
                                           : "Added \(result.addedChannels)." + result.genreNote)
                }
            }
        }
        .padding(.top, 60)
    }

    /// All / Jazz / Rock / … — only genres you have something in (for the current source).
    /// The scrolling Channels: filters, Suggested, New, Recent and Favorites.
    private var channels: some View {
        let sections = self.sections
        let visibleSources = sections.sources
        let genre = model.genreFilter   // nil = All genres
        return ScrollView {
            VStack(alignment: .leading, spacing: isLandscape ? 16 : 28) {
                if !isLandscape {
                    roomHeader
                        .padding(.top, -10)      // closer to the top bar (Dean, 1.90)
                        .padding(.bottom, -14)   // sit as close to the Source picker as a large title would
                }

                if sections.libraryIsEmpty {
                    emptyState
                } else {
                    // Applies to every section below, in portrait and landscape (Dean, 1.84).
                    // Hidden with a single source: "All" and that source would show the same thing.
                    if visibleSources.count > 2 {
                        // Chips that swipe sideways (Dean, 1.88), so every name shows in full however
                        // many sources there are, on one shared gray track like the old segmented
                        // picker had (2.06, a trial): it reads as a single control, apart from the
                        // genre chips below.
                        // When they all fit, the sources spread across the whole track, like a
                        // segmented control, so it has no empty tail (Dean, 2.94); otherwise they scroll.
                        ViewThatFits(in: .horizontal) {
                            SpreadRow(spacing: 2) { sourceChips(visibleSources) }
                                .padding(3)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 2) { sourceChips(visibleSources) }
                                    .padding(3)
                            }
                        }
                        // 0.24 rather than the genre chips' 0.15: a touch more contrast with the page (Dean, 2.07).
                        .background(Color.secondary.opacity(0.24), in: RoundedRectangle(cornerRadius: 10))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        // Landscape: both filter rows end just before the player panel (Dean, 2.17).
                        .padding(.horizontal)
                        // The two filter rows sit a little closer together than the sections do (Dean, 1.89).
                        .padding(.bottom, sections.kinds.count > 2 || showsGenreChips(sections.genres, picked: genre) ? (isLandscape ? -6 : -12) : 0)
                        .padding(.vertical, -4)   // 4 points closer to what's above and below (Dean, 2.08)
                    }

                    // Kind chips (Dean, TODO 18): their own short row under the Source chips, in the
                    // same style. Shown once there's more than one kind of Channel to choose between.
                    if sections.kinds.count > 2 {
                        ViewThatFits(in: .horizontal) {
                            SpreadRow(spacing: 2) { kindChips(sections.kinds) }
                                .padding(3)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 2) { kindChips(sections.kinds) }
                                    .padding(3)
                            }
                        }
                        .background(Color.secondary.opacity(0.24), in: RoundedRectangle(cornerRadius: 10))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal)
                        .padding(.bottom, showsGenreChips(sections.genres, picked: genre) ? (isLandscape ? -6 : -12) : 0)
                        .padding(.vertical, -4)
                    }

                    // Genre chips, also applying to every section below.
                    // With one genre (or none) there's nothing to choose between, so no chips.
                    // They stay if a genre that's no longer listed is still picked, to get back to All.
                    let genres = sections.genres
                    if showsGenreChips(genres, picked: genre) {
                        genreChips(genres)
                    }

                    if sections.isEmpty {
                        Text(genre == nil ? "No \(kind == .all ? shownSource.rawValue : kind.rawValue.lowercased()) channels yet."
                                          : "No \(genre!.rawValue) channels yet.")
                            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                    } else {
                        row("Suggested Listens", sections.suggested)
                        row("New Channels", sections.newChannels)
                        row("Recent Plays", sections.recent)
                        favoritesByGenre(sections.favorites)
                    }
                }

                // Sources or genres turned off in Settings: say so, and a tap goes there.
                let hidden = (sources: sections.hiddenSources, genres: sections.hiddenGenres)
                if let note = LibraryStore.hiddenNote(sources: hidden.sources, genres: hidden.genres) {
                    Button(note) {
                        hiddenSettings = SettingsFocus(sources: hidden.sources > 0, genres: hidden.genres > 0)
                    }
                    .font(.footnote)
                    .frame(maxWidth: .infinity)
                    .accessibilityHint("Opens Settings to turn them back on")
                }
            }
            .padding(.vertical)
        }
        // Pull down to check iCloud for changes from your other devices.
        .refreshable { await ICloudSync.shared.syncNow() }
    }

    /// The Source filter in effect, the same in portrait and landscape.
    private var shownSource: SourceFilter { source }

    private func showsGenreChips(_ genres: [Genre], picked genre: Genre?) -> Bool {
        genres.count > 1 || (genre != nil && !genres.contains { $0 == genre })
    }

    private func genreChips(_ genres: [Genre]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                chip("All", selected: model.genreFilter == nil) { model.genreFilter = nil }
                ForEach(genres) { g in
                    chip(g.rawValue, selected: model.genreFilter == g) {
                        model.genreFilter = model.genreFilter == g ? nil : g
                    }
                }
            }
        }
        // The row ends at the screen margin on both sides, in line with the Source track above
        // (Dean, 2.15), rather than running off the right edge. Rounded ends match the chips.
        .clipShape(Capsule())
        .padding(.horizontal)
    }

    /// Favorites: stations and playlists together, one sideways row per genre.
    private func favoritesByGenre(_ rows: [HomeSections.Row]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                header("Favorites")
                Spacer()
                Button(action: toggleShuffle) {
                    Image(systemName: "shuffle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(shuffleSeed == nil ? Color.secondary : Color.white)
                        .padding(7)
                        .background(shuffleSeed == nil ? Color.clear : Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shuffleSeed == nil ? "Shuffle Favorites" : "Stop shuffling Favorites")
                .padding(.trailing)
            }
            if rows.isEmpty {
                Text("Long-press a channel and choose Add to Favorites, or use + to find TuneIn channels and add from Sonos Favorites.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            } else {
                ForEach(rows, id: \.genre) { favoriteRow in
                    let genre = favoriteRow.genre, items = favoriteRow.items
                    VStack(alignment: .leading, spacing: 8) {
                        // With a single genre its name adds nothing, so it's left off.
                        if rows.count > 1 {
                            Text(genre.rawValue)
                                .font(.headline)                       // below "Favorites" (title3 bold)
                                .foregroundStyle(.primary.opacity(0.85))
                                .padding(.horizontal)
                        }
                        tiles(items, shuffleEffect: true)
                    }
                }
            }
        }
    }

    /// Every section uses the same tile size, in a row you scroll sideways.
    static let tileWidth: CGFloat = 140

    /// Shuffle on/off: the cards lift and tilt, slide to their new places, then settle.
    private func toggleShuffle() {
        guard !shuffling else { return }
        if reduceMotion {
            // Reduce Motion: the rows just fade to their new order. Nothing lifts, tilts or slides.
            withAnimation(.easeInOut(duration: 0.25)) {
                shuffleSeed = shuffleSeed == nil ? UInt64.random(in: 1...UInt64.max) : nil
            }
            return
        }
        Task { @MainActor in
            withAnimation(.easeOut(duration: 0.15)) { shuffling = true }
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) {
                shuffleSeed = shuffleSeed == nil ? UInt64.random(in: 1...UInt64.max) : nil
            }
            try? await Task.sleep(for: .milliseconds(380))
            withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { shuffling = false }
        }
    }

    /// A small tilt per card, between -6 and 6 degrees, so the cards don't all lean the same way.
    private func shuffleTilt(_ id: String) -> Double {
        Double(id.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % 13) - 6
    }

    private func tiles(_ items: [Listen], shuffleEffect: Bool = false) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // A plain HStack lays out every tile up front, so the row is as tall as its tallest
            // tile; a lazy one sized the row from the first few and cut later two-line titles.
            HStack(alignment: .top, spacing: 14) {
                ForEach(items) { item in
                    let lifted = shuffleEffect && shuffling
                    ListenTile(listen: item, size: Self.tileWidth, onPlay: { model.play($0) })
                        .equatable()   // redrawn only when its own Channel changes (2.83)
                        .scaleEffect(lifted ? 0.9 : 1)
                        .rotationEffect(.degrees(lifted ? shuffleTilt(item.id) : 0))
                        .offset(y: lifted ? -6 : 0)
                        .shadow(color: .black.opacity(lifted ? 0.25 : 0), radius: lifted ? 8 : 0, y: lifted ? 4 : 0)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, shuffleEffect ? 6 : 0)   // room for the lift and shadow
        }
        // Reduce Motion: a new seed makes this a new row, so the old one fades out and the new
        // one fades in, instead of each card sliding to its new place.
        .id(shuffleEffect && reduceMotion ? shuffleSeed : nil)
        .transition(.opacity)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func kindChips(_ kinds: [KindFilter]) -> some View {
        ForEach(kinds) { item in
            sourceChip(item.rawValue, selected: kind == item) { kind = item }
        }
    }

    private func sourceChips(_ sources: [SourceFilter]) -> some View {
        ForEach(sources) { item in
            sourceChip(item.rawValue, selected: source == item) { source = item }
        }
    }

    /// A Source on the shared gray track: plain text, with a lighter pill behind the one that's
    /// picked (the old segmented picker's look), so the row isn't mistaken for genres.
    private func sourceChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity)   // fills its share when the row is spread (2.94)
                .background(Color.secondary.opacity(selected ? 0.5 : 0), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func row(_ title: String, _ items: [Listen]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                header(title)
                tiles(items)
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.title3.bold()).padding(.horizontal)
    }

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(message.count > 60 ? 7 : 4))   // longer notes stay longer
            if toast == message { toast = nil }
        }
    }
}

/// One Channel's tile. It doesn't watch the app model (2.83): the home screen redraws whenever
/// anything changes (what's playing, every poll), and before this every tile redrew with it.
/// Used with .equatable(), so a tile redraws only when its own Channel or size changes. The
/// whole Channel is compared, since the menu and the play action hold it too.
// Don't remove .onAppear or simplify == without running TileRedrawTests on the simulator:
// with neither (45fba40) every tile redrew on each change; with both (535739f) none did.
// Not understood yet.
struct ListenTile: View, Equatable {
    let listen: Listen
    /// Every tile's picture is exactly this square, however long the title is.
    let size: CGFloat
    let onPlay: (Listen) -> Void

    static func == (a: ListenTile, b: ListenTile) -> Bool {
        eqCalls += 1
        let same = a.size == b.size && a.listen == b.listen
        if !same {
            eqFalse += 1
            if firstDifference.isEmpty { firstDifference = difference(a, b) }
        }
        return same
    }

    /// How many times a tile was drawn, compared, found different, and put on screen. For tests
    /// (TileRedrawTests): they tell why tiles redraw.
    private(set) static var drawCount = 0
    private(set) static var eqCalls = 0
    private(set) static var eqFalse = 0
    private(set) static var appearCount = 0
    /// Which part differed the first time two tiles weren't equal.
    private(set) static var firstDifference = ""

    private static func difference(_ a: ListenTile, _ b: ListenTile) -> String {
        if a.size != b.size { return "size" }
        let x = a.listen, y = b.listen
        let checks: [(String, Bool)] = [
            ("uri", x.uri == y.uri), ("title", x.title == y.title), ("subtitle", x.subtitle == y.subtitle),
            ("metadata", x.metadata == y.metadata), ("artURL", x.artURL == y.artURL), ("kind", x.kind == y.kind),
            ("service", x.service == y.service), ("isFavorite", x.isFavorite == y.isFavorite),
            ("plays \(x.plays.count)/\(y.plays.count)", x.plays == y.plays), ("lastStarted", x.lastStarted == y.lastStarted),
            ("addedAt", x.addedAt == y.addedAt), ("genre", x.genre == y.genre), ("fromSonos", x.fromSonos == y.fromSonos),
            ("tuneInGenre", x.tuneInGenre == y.tuneInGenre && x.tuneInGenreName == y.tuneInGenreName && x.tuneInLookedUp == y.tuneInLookedUp),
            ("artistGenre", x.artistGenre == y.artistGenre && x.artistGenreChecked == y.artistGenreChecked && x.airplayVotes == y.airplayVotes),
        ]
        return checks.first { !$0.1 }?.0 ?? "listen differs in a field not listed"
    }

    var body: some View {
        let _ = Self.drawCount += 1
        Button { onPlay(listen) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkView(url: listen.artURL, title: listen.title)
                    .frame(width: size, height: size)
                    .overlay(alignment: .bottomLeading) {
                        Image(systemName: listen.kind == .station ? "antenna.radiowaves.left.and.right" : "music.note.list")
                            .font(.caption2)
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(6)
                    }
                Text(listen.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)   // a one-line title keeps its source right under it; rows are top-aligned
                    .multilineTextAlignment(.leading)
                    .frame(width: size, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)   // never squeezed to one line
                Text(listen.service)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu { ChannelMenu(listen: listen) }
        .onAppear { Self.appearCount += 1 }
    }
}

/// The long-press menu for a Channel, the same on the home screen and in search.
struct ChannelMenu: View {
    @EnvironmentObject var model: AppModel
    let listen: Listen
    /// Search adds "Play Channel" at the top (Dean, 1.92); the home screen doesn't.
    var play: (() -> Void)?

    var body: some View {
        if let play {
            Button(action: play) { Label("Play Channel", systemImage: "play") }
        }
        let favorite = model.isFavorite(listen)
        Button { model.toggleFavorite(listen) } label: {
            Label(favorite ? "Remove from Favorites" : "Add to Favorites",
                  systemImage: favorite ? "heart.slash" : "heart")
        }
        Menu("Play in…") {
            ForEach(model.groups) { group in
                Button(model.name(of: group)) { model.play(listen, on: group) }
            }
        }
        Menu("Genre: \(model.genre(of: listen).rawValue)") {
            Text(model.genreReason(of: listen))
            ForEach(Genre.pickerOrder) { genre in
                Button {
                    model.setGenre(genre, for: listen)
                } label: {
                    if model.genre(of: listen) == genre { Label(genre.rawValue, systemImage: "checkmark") }
                    else { Text(genre.rawValue) }
                }
            }
        }
        .menuOrder(.fixed)   // iOS otherwise flips the list when the menu opens upward
        Button(role: .destructive) { model.remove(listen) } label: {
            Label("Remove Channel", systemImage: "trash")
        }

    }
}

struct ArtworkView: View {
    let url: URL?
    /// The channel's name. When there's no picture, a colored tile with its initials stands in.
    var title: String = ""

    var body: some View {
        // Overlay keeps the image from changing the frame the caller set.
        Color.clear
            .overlay {
                if let url {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var placeholder: some View {
        if title.isEmpty {
            Color.secondary.opacity(0.15)
                .overlay(Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary))
        } else {
            GeneratedArtwork(title: title)
        }
    }
}


/// A small stand-in for the Sonos app's icon (a black rounded square with "SONOS" in white),
/// drawn here rather than bundling Sonos's logo. Used for the Open Sonos App button.
struct SonosAppGlyph: View {
    var size: CGFloat = 26

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(.black)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(.white.opacity(0.35), lineWidth: 0.5)   // visible on a dark bar too
            )
            .overlay(
                Text("SONOS")
                    .font(.system(size: size * 0.24, weight: .heavy))
                    .kerning(size * 0.02)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, size * 0.08)
            )
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
