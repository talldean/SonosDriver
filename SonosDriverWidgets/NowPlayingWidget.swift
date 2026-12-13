import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// Home Screen widget. There's no App Group (a free Personal Team can't use one), so the widget
// can't read the app's data. Instead it finds the speakers itself and asks them what's playing,
// and its buttons talk to the speaker directly. Next/previous Channel need the app's library,
// so those two buttons hand off to the app like the Lock Screen ones do.

// Which room: the one pinned with Edit Widget; otherwise the one it showed last time (it stays
// there when paused), switching only when another group starts playing. See WidgetRoomChoice.

// MARK: Configuration

struct NowPlayingWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Now Playing"
    static var description = IntentDescription("Shows what's playing on a Sonos room, with controls.")

    @Parameter(title: "Room", description: "Leave empty to show whichever room is playing.")
    var room: String?
}

enum WidgetSonos {
    /// Finds the room to show and reads what it's playing.
    /// `big`: the Large and Extra Large widgets, which also list the other rooms and show the
    /// cover at a larger size.
    static func snapshot(room wanted: String?, big: Bool = false) async -> WidgetNowPlaying {
        guard let host = await SonosDiscovery.discover(timeout: 3).first else {
            return WidgetNowPlaying(problem: "No Sonos speakers found")
        }
        guard let zones = try? await SOAPClient(host: host).call(.zoneGroupTopology, "GetZoneGroupState") else {
            return WidgetNowPlaying(problem: "Couldn't reach Sonos")
        }
        let presets = GroupPresets.all   // shared from the app through the App Group
        // (coordinator host, room name) for every group with a visible speaker.
        let groups: [(host: String, coord: String, name: String, members: [String])] = ZoneGroupParser.parse(zones["ZoneGroupState"] ?? "")
            .compactMap { group in
                let visible = group.members.filter { !$0.invisible }
                guard let coord = group.members.first(where: { $0.uuid == group.coordinator }), !visible.isEmpty else { return nil }
                let others = Set(visible.map(\.name)).subtracting([coord.name]).count
                let fallback = others == 0 ? coord.name : "\(coord.name) + \(others)"
                // Same naming as the app: a group that is exactly a preset shows the preset's name.
                let name = GroupPresets.preset(matching: visible.map(\.name), in: presets)?.name ?? fallback
                return (coord.host, coord.name, name, visible.map(\.name))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !groups.isEmpty else { return WidgetNowPlaying(problem: "No Sonos rooms found") }

        var playing: [Bool] = []
        for g in groups { playing.append(await state(g.host) == "PLAYING") }   // not TRANSITIONING: that can be a stuck stream
        let choices = zip(groups, playing).map { WidgetRoomChoice.Group(id: $0.0.coord, members: $0.0.members, isPlaying: $0.1) }
        let defaults = UserDefaults.standard   // the widget's own storage; the app can't see it
        let index = WidgetRoomChoice.choose(choices, pinned: wanted,
                                            lastShown: defaults.string(forKey: "widgetLastShown"),
                                            lastPlaying: defaults.stringArray(forKey: "widgetLastPlaying") ?? []) ?? 0
        let chosen = groups[index]
        defaults.set(chosen.coord, forKey: "widgetLastShown")
        defaults.set(choices.filter(\.isPlaying).map(\.id), forKey: "widgetLastPlaying")
        var np = await nowPlaying(host: chosen.host, room: chosen.coord, artSide: big ? 360 : 120)
        np.room = chosen.name
        // Suggestions from the app, when the two can share (App Groups); they take the rooms' place.
        // Every big widget loads the wide widget's full set (2.44): they share one saved copy per
        // speaker, so a shorter list from one would blank the other's grid after a button press.
        let picks = big ? Array(WidgetSuggestions.load().prefix(WidgetSuggestions.wideCount)) : []
        // Similar Listens for the wide widget (2.46): like what this room is playing, and never
        // one of the twelve on its right side.
        var alike: [WidgetChannel] = []
        if big {
            let catalog = WidgetCatalog.load()
            if let playing = WidgetCatalog.playing(in: catalog, sourceURI: np.sourceURI, channelName: np.isQueue ? np.subtitle : "",
                                                   started: ChannelMemory.all[chosen.coord]?.uri) {
                let onTheRight = Set(picks.dropFirst(WidgetSuggestions.count).map(\.uri))
                alike = WidgetCatalog.similar(to: playing, in: catalog, excluding: onTheRight, count: WidgetSuggestions.count)
            }
        }
        let wanted: [(uri: String, art: URL?)] = picks.map { ($0.uri, $0.art) } + alike.map { ($0.uri, $0.art) }
        let covers = await withTaskGroup(of: (Int, UIImage?).self) { group -> [Int: UIImage] in
            for (index, item) in wanted.enumerated() {
                group.addTask { (index, await artwork(item.art?.absoluteString, host: chosen.host, side: 140)) }
            }
            var found: [Int: UIImage] = [:]
            for await (index, image) in group { found[index] = image }
            return found
        }
        for (index, pick) in picks.enumerated() {
            np.suggestions.append(WidgetSuggestionTile(uri: pick.uri, title: pick.title, image: covers[index]))
        }
        for (index, channel) in alike.enumerated() {
            np.similar.append(WidgetSuggestionTile(uri: channel.uri, title: channel.title, image: covers[picks.count + index]))
        }
        // The other rooms go where suggestions leave space (2.48): none at all, or too few to
        // fill the wide widget's right side.
        if big, picks.count < WidgetSuggestions.wideCount {
            // Up to four other rooms, playing ones first: name, what's on, and whether it's playing.
            let rest = groups.indices.filter { $0 != index }.sorted { playing[$0] && !playing[$1] }.prefix(4)
            for i in rest {
                let client = SOAPClient(host: groups[i].host)
                let position = try? await client.call(.avTransport, "GetPositionInfo", [("InstanceID", "0")])
                let media = try? await client.call(.avTransport, "GetMediaInfo", [("InstanceID", "0")])
                var text = WidgetNowPlaying()
                text.setText(position: position ?? [:], media: media ?? [:], room: groups[i].coord)
                np.others.append(WidgetRoom(host: groups[i].host, name: groups[i].name,
                                            title: text.title == "Nothing playing" ? "" : text.title, isPlaying: playing[i]))
            }
        }
        return np
    }

    private static func state(_ host: String) async -> String {
        (try? await SOAPClient(host: host).call(.avTransport, "GetTransportInfo", [("InstanceID", "0")]))?["CurrentTransportState"] ?? ""
    }

    static func nowPlaying(host: String, room: String = "", artSide: CGFloat = 120) async -> WidgetNowPlaying {
        let client = SOAPClient(host: host)
        let args = [("InstanceID", "0")]
        var np = WidgetNowPlaying(host: host)
        let transport = try? await client.call(.avTransport, "GetTransportInfo", args)
        let position = try? await client.call(.avTransport, "GetPositionInfo", args)
        let media = try? await client.call(.avTransport, "GetMediaInfo", args)
        let settings = try? await client.call(.avTransport, "GetTransportSettings", args)
        guard transport != nil else { return WidgetNowPlaying(host: host, problem: "Couldn't reach Sonos") }

        let transportState = transport?["CurrentTransportState"] ?? ""
        np.isPlaying = transportState == "PLAYING" || transportState == "TRANSITIONING"
        np.isQueue = (media?["CurrentURI"] ?? "").hasPrefix("x-rincon-queue:")
        np.playMode = settings?["PlayMode"] ?? ""
        if let v = try? await client.call(.groupRenderingControl, "GetGroupVolume", args) {
            np.volume = Int(v["CurrentVolume"] ?? "") ?? 0
        }
        np.isMuted = (try? await client.call(.groupRenderingControl, "GetGroupMute", args))?["CurrentMute"] == "1"
        if let sleep = try? await client.call(.avTransport, "GetRemainingSleepTimerDuration", args) {
            np.sleepEndsAt = SleepLink.endsAt(reply: sleep["RemainingSleepTimerDuration"] ?? "")
        }
        let art = np.setText(position: position ?? [:], media: media ?? [:], room: room)
        np.artwork = await artwork(art, host: host, side: artSide)
        return np
    }

    /// A small copy of the cover art (widgets have little memory to spare).
    private static func artwork(_ path: String?, host: String, side: CGFloat) async -> UIImage? {
        guard let path, !path.isEmpty,
              let url = URL(string: path.hasPrefix("http") ? path : "http://\(host):1400\(path.hasPrefix("/") ? "" : "/")\(path)"),
              let download = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: download.0) else { return nil }
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
}

// MARK: Buttons

/// Runs in the widget: sends the command straight to the room's speaker, then the widget reloads.
struct WidgetControlIntent: AppIntent {
    static var title: LocalizedStringResource = "Control Sonos Room"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Action") var action: WidgetAction
    @Parameter(title: "Speaker") var host: String

    init() {}
    init(_ action: WidgetAction, host: String) {
        self.action = action
        self.host = host
    }

    func perform() async throws -> some IntentResult {
        let client = SOAPClient(host: host)
        let args = [("InstanceID", "0")]
        // Show the press at once: the widget redraws from this when perform returns.
        let shown = WidgetCache.recordPress(action, host: host)
        switch action {
        case .refresh:
            return .result()   // the widget re-reads the speakers after any button
        case .playPause:
            // Go by what the speaker is really doing; the widget's memory only if it can't be read.
            let state = (try? await client.call(.avTransport, "GetTransportInfo", args))?["CurrentTransportState"]
            if state.map({ $0 == "PLAYING" || $0 == "TRANSITIONING" }) ?? shown?.isPlaying ?? false {
                try await client.call(.avTransport, "Pause", args)
            } else {
                try await client.call(.avTransport, "Play", args + [("Speed", "1")])
            }
        case .nextTrack:
            try await client.call(.avTransport, "Next", args)
        case .previousTrack:
            try await client.call(.avTransport, "Previous", args)
        case .toggleRepeat:
            let mode = (try? await client.call(.avTransport, "GetTransportSettings", args))?["PlayMode"] ?? ""
            try await client.call(.avTransport, "SetPlayMode", args + [("NewPlayMode", PlayMode.togglingRepeat(mode))])
        case .toggleShuffle:
            let mode = (try? await client.call(.avTransport, "GetTransportSettings", args))?["PlayMode"] ?? ""
            try await client.call(.avTransport, "SetPlayMode", args + [("NewPlayMode", PlayMode.togglingShuffle(mode))])
        case .volumeUp, .volumeDown:
            let current = Int((try? await client.call(.groupRenderingControl, "GetGroupVolume", args))?["CurrentVolume"] ?? "") ?? 0
            let target = GroupPresets.limited(current + (action == .volumeUp ? 5 : -5))   // the app's Max volume
            try await client.call(.groupRenderingControl, "SnapshotGroupVolume", args)   // keeps the rooms' balance
            try await client.call(.groupRenderingControl, "SetGroupVolume", args + [("DesiredVolume", String(target))])
        case .toggleMute:
            let muted = (try? await client.call(.groupRenderingControl, "GetGroupMute", args))?["CurrentMute"] == "1"
            try await client.call(.groupRenderingControl, "SetGroupMute", args + [("DesiredMute", muted ? "0" : "1")])
        }
        return .result()
    }
}

// MARK: Timeline

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let state: WidgetNowPlaying
}

struct NowPlayingProvider: AppIntentTimelineProvider {
    static func isBig(_ family: WidgetFamily) -> Bool { family == .systemLarge || family == .systemExtraLarge }

    /// The second Extra Large widget, which shows sixteen suggestions.
    var wide = false

    /// How many suggestions this widget has room for, so a preview knows what "full" means.
    private func room(in family: WidgetFamily) -> Int {
        wide ? WidgetSuggestions.wideCount : (Self.isBig(family) ? WidgetSuggestions.count : 0)
    }

    /// Also the widget gallery's preview: real data when it fills the widget, else a full sample (2.48).
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: .now, state: WidgetSample.state(needs: room(in: context.family)))
    }

    func snapshot(for configuration: NowPlayingWidgetConfiguration, in context: Context) async -> NowPlayingEntry {
        context.isPreview ? NowPlayingEntry(date: .now, state: WidgetSample.state(room: configuration.room, needs: room(in: context.family)))
                          : NowPlayingEntry(date: .now, state: await WidgetSonos.snapshot(room: configuration.room, big: Self.isBig(context.family)))
    }

    func timeline(for configuration: NowPlayingWidgetConfiguration, in context: Context) async -> Timeline<NowPlayingEntry> {
        // Right after a button press: show its predicted look, and check the speakers when the hold ends.
        if let held = WidgetCache.held(forRoom: configuration.room) {
            return Timeline(entries: [NowPlayingEntry(date: .now, state: held.state)], policy: .after(held.until))
        }
        let state = await WidgetSonos.snapshot(room: configuration.room, big: Self.isBig(context.family))
        if !state.host.isEmpty {
            WidgetCache.setHost(state.host, forRoom: configuration.room)
            WidgetCache.save(state)
        }
        // Look again in 15 minutes, or just after a sleep timer runs out, whichever comes first.
        var next = Date.now.addingTimeInterval(15 * 60)
        if let ends = state.sleepEndsAt, ends > .now { next = min(next, ends.addingTimeInterval(5)) }
        return Timeline(entries: [NowPlayingEntry(date: .now, state: state)], policy: .after(next))
    }
}

// MARK: Views

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKinds.nowPlaying, intent: NowPlayingWidgetConfiguration.self,
                               provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(state: entry.state)
                .containerBackground(for: .widget) { Color.black.opacity(0.85) }
                .widgetURL(NowPlayingLiveActivity.openAppURL)
        }
        .configurationDisplayName("Now Playing")
        .description("What's playing on Sonos, with play/pause, skip, shuffle, repeat, and volume. The larger sizes add Suggested Listens or your other rooms.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

/// A second Extra Large widget (Dean, 2.44): the Large widget's layout on the left half, and
/// more suggestions on the right.
struct NowPlayingWideWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKinds.nowPlayingWide, intent: NowPlayingWidgetConfiguration.self,
                               provider: NowPlayingProvider(wide: true)) { entry in
            NowPlayingWidgetView(state: entry.state, wide: true)
                .containerBackground(for: .widget) { Color.black.opacity(0.85) }
                .widgetURL(NowPlayingLiveActivity.openAppURL)
        }
        .configurationDisplayName("Now Playing and Suggestions")
        .description("What's playing on Sonos with its controls, beside a larger set of Suggested Listens to start with a tap.")
        .supportedFamilies([.systemExtraLarge])
    }
}

private struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let state: WidgetNowPlaying
    /// The second Extra Large widget (2.44).
    var wide = false

    var body: some View {
        if wide {
            wideLayout
        } else {
            switch family {
            case .systemLarge: large
            case .systemExtraLarge: extraLarge
            default: compact
            }
        }
    }

    // MARK: Extra Large with more suggestions (2.44)

    private var wideLayout: some View {
        HStack(alignment: .top, spacing: 18) {
            largeLayout(similar: true).frame(maxWidth: .infinity, alignment: .leading)
            moreSuggestions.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(.white)
    }

    /// The right half: the suggestions after the first row's four, in rows of four.
    /// Never filler (Dean, 2.48): only the rows that have something, the other rooms below
    /// when that leaves space, and one line of help when there'd be nothing at all.
    @ViewBuilder
    private var moreSuggestions: some View {
        let more = Array(state.suggestions.dropFirst(WidgetSuggestions.count).prefix(WidgetSuggestions.moreCount))
        let rows = (more.count + 3) / 4
        if more.isEmpty {
            if !state.others.isEmpty { otherRooms(upTo: 4) } else { addChannelsHint }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("More Suggested Listens")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))
                ForEach(0..<rows, id: \.self) { row in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(0..<4, id: \.self) { column in
                            let index = row * 4 + column
                            if index < more.count {
                                suggestionTile(more[index])
                            } else {
                                Color.clear.frame(maxWidth: .infinity)   // keeps the columns lined up
                            }
                        }
                    }
                    // Three rows share the height (covers shrink a little to fit); one or two
                    // keep their natural size and leave the space below for the other rooms.
                    .frame(maxHeight: rows == 3 ? .infinity : nil, alignment: .top)
                }
                if rows < 3, !state.others.isEmpty {
                    otherRooms(upTo: rows == 1 ? 4 : 2).padding(.top, 6)
                }
                if rows < 3 { Spacer(minLength: 0) }
            }
        }
    }

    /// Shown where suggestions and other rooms would both be missing (wording approved by Dean, 2.48).
    @ViewBuilder
    private var addChannelsHint: some View {
        if state.problem == nil {
            Text("Add Channels in Sonos Driver to see suggestions here.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A suggested Channel: its cover with the name under it. A tap plays it in the app's current room.
    private func suggestionTile(_ tile: WidgetSuggestionTile) -> some View {
        Button(intent: PlayChannelIntent(uri: tile.uri)) {
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if let image = tile.image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        // No picture: the app's own stand-in, initials on a color (Dean, 2.47).
                        GeneratedArtwork(title: tile.title)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(tile.title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    // MARK: Large and Extra Large (2.27)

    /// Large: a big cover with the title beside it, volume, the full row of buttons, and up to
    /// three other rooms with their own play/pause.
    private var large: some View { largeLayout(similar: false) }

    /// - similar: the wide widget, whose row of four is Similar Listens when the widget knows
    ///   which Channel is playing (Dean, 2.46). Otherwise the row is the first four suggestions.
    private func largeLayout(similar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Link(destination: NowPlayingLiveActivity.openAppURL) {
                HStack(alignment: .top, spacing: 12) {
                    art.frame(width: 120, height: 120)
                    bigTitles
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            if !state.host.isEmpty {
                HStack(spacing: 10) {
                    volumeRow
                    topIcons
                }
                controls
            }
            if similar, !state.similar.isEmpty {
                tilesRow("Similar Listens", state.similar)
            } else if !state.suggestions.isEmpty {
                suggestionsRow
            } else if !state.others.isEmpty {
                otherRooms(upTo: 3)
            } else {
                addChannelsHint
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }

    /// Extra Large (iPad): the cover fills the left side; the right side has the title, volume,
    /// buttons, and up to four other rooms.
    private var extraLarge: some View {
        HStack(alignment: .top, spacing: 16) {
            Link(destination: NowPlayingLiveActivity.openAppURL) {
                art.aspectRatio(1, contentMode: .fit)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Link(destination: NowPlayingLiveActivity.openAppURL) {
                        bigTitles.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    topIcons
                }
                if !state.host.isEmpty {
                    volumeRow
                    controls
                }
                if !state.suggestions.isEmpty {
                    suggestionsRow
                } else if !state.others.isEmpty {
                    otherRooms(upTo: 4)
                } else {
                    addChannelsHint
                }
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(.white)
    }

    private var bigTitles: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(state.problem ?? state.title)
                .font(.headline)
                .lineLimit(2)
            if !state.subtitle.isEmpty {
                Text(state.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            if !state.room.isEmpty {
                Text(state.room)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
        }
    }

    /// Shuffle and repeat for playlists; the orange moon takes repeat's place while a sleep timer runs.
    private var topIcons: some View {
        HStack(spacing: 4) {
            if state.isQueue, !state.host.isEmpty { shuffleButton }
            if SleepIndicator.isOn(state.sleepEndsAt) {
                SleepIndicator(endsAt: state.sleepEndsAt, showsTime: false)
            } else if state.isQueue, !state.host.isEmpty {
                repeatButton
            }
        }
    }

    /// Four Channels the app suggests; a tap plays one in the app's current room (Dean, 2.29).
    private var suggestionsRow: some View { tilesRow("Suggested Listens", state.suggestions) }

    /// A titled row of up to four Channels.
    private func tilesRow(_ title: String, _ tiles: [WidgetSuggestionTile]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(tiles.prefix(WidgetSuggestions.count))) { tile in
                    suggestionTile(tile)
                }
                // Fewer than four: empty slots keep the covers the usual size.
                ForEach(0..<max(0, WidgetSuggestions.count - tiles.count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// The system's other rooms: what each is playing, with a play/pause button that talks
    /// straight to that room's speaker.
    private func otherRooms(upTo count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Other Rooms")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
            ForEach(Array(state.others.prefix(count))) { room in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(room.name)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(room.title.isEmpty ? "Nothing playing" : room.title)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button(intent: WidgetControlIntent(.playPause, host: room.host)) {
                        Image(systemName: room.isPlaying ? "pause.fill" : "play.fill")
                            .font(.footnote)
                            .frame(width: 36, height: 28)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Small and Medium

    private var compact: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 4) {
            HStack(alignment: .top, spacing: 10) {
                if family == .systemSmall {
                    art.frame(width: 40, height: 40)
                } else {
                    // Medium: the cover, title and the line under it open the app (Dean, 2.12;
                    // this replaced the open-the-app icon).
                    Link(destination: NowPlayingLiveActivity.openAppURL) {
                        HStack(alignment: .top, spacing: 10) {
                            art.frame(width: 44, height: 44)
                            titles
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    // Shuffle and repeat on both sizes (small got shuffle in 2.19, to match medium).
                    if state.isQueue, !state.host.isEmpty { shuffleButton }
                    // While a sleep timer runs, an orange moon takes repeat's place (Dean, 2.14):
                    // nobody changes repeat once they've said they're going to sleep. Stations
                    // have no repeat button, so the moon sits alone in the same corner.
                    // No refresh button (Dean, 2.13): keeping the widget fresh waits for App Groups.
                    if SleepIndicator.isOn(state.sleepEndsAt) {
                        SleepIndicator(endsAt: state.sleepEndsAt, showsTime: false)
                    } else if state.isQueue, !state.host.isEmpty {
                        repeatButton
                    }
                }
            }
            if family == .systemSmall { titles }
            Spacer(minLength: 0)
            // Medium: volume in the middle, transport at the bottom, evenly spaced.
            if !state.host.isEmpty, family != .systemSmall {
                volumeRow
                Spacer(minLength: 0)
            }
            if !state.host.isEmpty { controls }
        }
        .foregroundStyle(.white)
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.problem ?? state.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(family == .systemSmall ? 2 : 1)
            Text([state.subtitle, state.room].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
    }

    private var art: some View {
        Group {
            if let image = state.artwork {
                Image(uiImage: image).resizable().scaledToFill()
            } else if state.problem == nil, !state.host.isEmpty, !state.title.isEmpty, state.title != "Nothing playing" {
                // Something is playing but has no cover: initials on a color, as in the app (2.47).
                GeneratedArtwork(title: state.title)
            } else {
                Color.white.opacity(0.15)
                    .overlay(Image(systemName: "hifispeaker.fill").foregroundStyle(.white.opacity(0.7)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var shuffleButton: some View {
        Button(intent: WidgetControlIntent(.toggleShuffle, host: state.host)) {
            Image(systemName: "shuffle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(state.isShuffling ? Color.black : Color.white)
                .frame(width: 26, height: 26)
                .background(state.isShuffling ? Color.orange : Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private var repeatButton: some View {
        Button(intent: WidgetControlIntent(.toggleRepeat, host: state.host)) {
            Image(systemName: "repeat")
                .font(.caption.weight(.semibold))
                .foregroundStyle(state.isRepeating ? Color.black : Color.white)
                .frame(width: 26, height: 26)
                .background(state.isRepeating ? Color.orange : Color.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
    }

    /// Small: play/pause and next. Medium: the full row, like the Now Playing bar.
    private var controls: some View {
        HStack {
            if family != .systemSmall {
                Button(intent: PlaybackIntent(.previousChannel)) { icon("backward.end.fill", .title3) }
                Spacer()
                if state.isQueue {
                    Button(intent: WidgetControlIntent(.previousTrack, host: state.host)) { icon("backward.fill", .body) }
                    Spacer()
                } else if state.canSkipForward {
                    // Pandora: next song only. An unseen twin keeps play/pause in the middle.
                    icon("backward.fill", .body).hidden()
                    Spacer()
                }
            }
            // Straight to the speaker from the widget, play and pause both. (1.15 sent play through
            // the app to start the Lock Screen, but iOS opened the app instead and nothing played.)
            Button(intent: WidgetControlIntent(.playPause, host: state.host)) {
                icon(state.isPlaying ? "pause.fill" : "play.fill", .title2)
            }
            Spacer()
            if state.isQueue || (family != .systemSmall && state.canSkipForward) {
                Button(intent: WidgetControlIntent(.nextTrack, host: state.host)) { icon("forward.fill", .body) }
                if family != .systemSmall { Spacer() }
            }
            if family != .systemSmall {
                Button(intent: PlaybackIntent(.nextChannel)) { icon("forward.end.fill", .title3) }
            } else if !state.isQueue {
                Button(intent: PlaybackIntent(.nextChannel)) { icon("forward.end.fill", .title3) }
            }
        }
        .buttonStyle(.plain)
    }

    /// Like the Lock Screen: mute, − and + around a level bar (widgets can't hold a slider).
    private var volumeRow: some View {
        HStack(spacing: 10) {
            Button(intent: WidgetControlIntent(.toggleMute, host: state.host)) {
                Image(systemName: state.isMuted ? "speaker.slash.fill" : "speaker.fill").frame(width: 22, height: 22)
            }
            Button(intent: WidgetControlIntent(.volumeDown, host: state.host)) {
                Image(systemName: "minus").frame(width: 22, height: 22)
            }
            ProgressView(value: Double(state.volume), total: 100)
                .tint(state.isMuted ? Color.mutedRed : .orange)
            Button(intent: WidgetControlIntent(.volumeUp, host: state.host)) {
                Image(systemName: "plus").frame(width: 22, height: 22)
            }
            Text("\(state.volume)%")
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .fixedSize()   // "100%" never wraps or clips
                .frame(minWidth: 34, alignment: .trailing)
                .offset(y: -1)   // Dean: sat a touch low next to the + and the slider
        }
        .buttonStyle(.plain)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white.opacity(0.85))
    }

    private func icon(_ name: String, _ font: Font) -> some View {
        Image(systemName: name).font(font).frame(minWidth: 30, minHeight: 30)
    }
}
