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
    static func snapshot(room wanted: String?) async -> WidgetNowPlaying {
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
        for g in groups { playing.append(await state(g.host) == "PLAYING") }
        let choices = zip(groups, playing).map { WidgetRoomChoice.Group(id: $0.0.coord, members: $0.0.members, isPlaying: $0.1) }
        let defaults = UserDefaults.standard   // the widget's own storage; the app can't see it
        let index = WidgetRoomChoice.choose(choices, pinned: wanted,
                                            lastShown: defaults.string(forKey: "widgetLastShown"),
                                            lastPlaying: defaults.stringArray(forKey: "widgetLastPlaying") ?? []) ?? 0
        let chosen = groups[index]
        defaults.set(chosen.coord, forKey: "widgetLastShown")
        defaults.set(choices.filter(\.isPlaying).map(\.id), forKey: "widgetLastPlaying")
        var np = await nowPlaying(host: chosen.host, room: chosen.coord)
        np.room = chosen.name
        return np
    }

    private static func state(_ host: String) async -> String {
        (try? await SOAPClient(host: host).call(.avTransport, "GetTransportInfo", [("InstanceID", "0")]))?["CurrentTransportState"] ?? ""
    }

    static func nowPlaying(host: String, room: String = "") async -> WidgetNowPlaying {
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
        let source = DIDLParser.parse(media?["CurrentURIMetaData"] ?? "").first
        let track = DIDLParser.parse(position?["TrackMetaData"] ?? "").first
        if np.isQueue {
            // Same rule as the app: the track on top, the playlist Channel's name under it
            // (else the service). The widget learns the Channel from the app via the App Group.
            np.title = track?.title ?? ""
            let trackURI = position?["TrackURI"] ?? ""
            np.subtitle = ChannelMemory.subtitle(channel: ChannelMemory.channel(inRoom: room, trackURI: trackURI),
                                                 title: np.title,
                                                 service: SonosServices.label(SonosServices.name(ofURI: trackURI) ?? "Other"))
        } else {
            // Radio: the station's name on top, the current song (when it sends one) below.
            np.title = [source?.title, track?.title].compactMap { $0 }.first(where: isName) ?? "Radio"
            let song = track?.streamContent ?? ""
            np.subtitle = isName(song) ? song : ""
        }
        if np.title.isEmpty { np.title = "Nothing playing" }
        np.artwork = await artwork(track?.albumArtURI ?? source?.albumArtURI, host: host)
        return np
    }

    private static func isName(_ text: String?) -> Bool {
        guard let t = text?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return false }
        return !t.hasPrefix("x-") && !t.hasPrefix("ZPSTR_") && !t.contains("://")
    }

    /// A small copy of the cover art (widgets have little memory to spare).
    private static func artwork(_ path: String?, host: String) async -> UIImage? {
        guard let path, !path.isEmpty,
              let url = URL(string: path.hasPrefix("http") ? path : "http://\(host):1400\(path.hasPrefix("/") ? "" : "/")\(path)"),
              let download = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: download.0) else { return nil }
        let side: CGFloat = 120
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
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: .now, state: WidgetNowPlaying(room: "Living Room", title: "Sonos Driver", subtitle: "Now playing", isPlaying: true))
    }

    func snapshot(for configuration: NowPlayingWidgetConfiguration, in context: Context) async -> NowPlayingEntry {
        context.isPreview ? placeholder(in: context)
                          : NowPlayingEntry(date: .now, state: await WidgetSonos.snapshot(room: configuration.room))
    }

    func timeline(for configuration: NowPlayingWidgetConfiguration, in context: Context) async -> Timeline<NowPlayingEntry> {
        // Right after a button press: show its predicted look, and check the speakers when the hold ends.
        if let held = WidgetCache.held(forRoom: configuration.room) {
            return Timeline(entries: [NowPlayingEntry(date: .now, state: held.state)], policy: .after(held.until))
        }
        let state = await WidgetSonos.snapshot(room: configuration.room)
        if !state.host.isEmpty {
            WidgetCache.setHost(state.host, forRoom: configuration.room)
            WidgetCache.save(state)
        }
        return Timeline(entries: [NowPlayingEntry(date: .now, state: state)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }
}

// MARK: Views

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NowPlayingWidget", intent: NowPlayingWidgetConfiguration.self,
                               provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(state: entry.state)
                .containerBackground(for: .widget) { Color.black.opacity(0.85) }
                .widgetURL(NowPlayingLiveActivity.openAppURL)
        }
        .configurationDisplayName("Now Playing")
        .description("What's playing on Sonos, with play/pause, skip, shuffle, repeat, and volume.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let state: WidgetNowPlaying

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 4) {
            HStack(alignment: .top, spacing: 10) {
                art.frame(width: family == .systemSmall ? 40 : 44, height: family == .systemSmall ? 40 : 44)
                if family != .systemSmall { titles }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    // Shuffle is medium only; the small widget has no room for it.
                    if state.isQueue, !state.host.isEmpty, family != .systemSmall { shuffleButton }
                    if state.isQueue, !state.host.isEmpty { repeatButton }
                    // Medium: the Lock Screen's refresh and open-the-app buttons too.
                    if family != .systemSmall {
                        Button(intent: WidgetControlIntent(.refresh, host: state.host)) {
                            Image(systemName: "arrow.clockwise")
                                .font(.body.weight(.semibold))
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        Link(destination: NowPlayingLiveActivity.openAppURL) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.title3)
                                .frame(width: 30, height: 30)
                        }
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
                }
            }
            // Straight to the speaker from the widget, play and pause both. (1.15 sent play through
            // the app to start the Lock Screen, but iOS opened the app instead and nothing played.)
            Button(intent: WidgetControlIntent(.playPause, host: state.host)) {
                icon(state.isPlaying ? "pause.fill" : "play.fill", .title2)
            }
            Spacer()
            if state.isQueue {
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
            Text("\(state.volume)")
                .font(.caption.monospacedDigit())
                .frame(width: 24, alignment: .trailing)
        }
        .buttonStyle(.plain)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white.opacity(0.85))
    }

    private func icon(_ name: String, _ font: Font) -> some View {
        Image(systemName: name).font(font).frame(minWidth: 30, minHeight: 30)
    }
}
