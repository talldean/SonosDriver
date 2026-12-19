import AppIntents
import Foundation
import SwiftUI
import UIKit
import WidgetKit

// The Home Screen widget's speaker reads and its buttons (Dec 15, TODO 18: in Shared so the
// widget's view, which uses them, can be drawn in the app's tests). They run only in the widget
// extension: the widget calls snapshot, and WidgetControlIntent is a plain AppIntent, which iOS
// runs in the extension that shows the button. It's hidden from Shortcuts (isDiscoverable false).

/// Where a tap on the widget or the Lock Screen opens the app.
enum WidgetLinks {
    static let openApp = URL(string: "sonosdriver://open")!
}

enum WidgetSonos {
    /// Finds the room to show and reads what it's playing.
    /// `big`: the Large and Extra Large widgets, which show suggestions and the cover at a larger size.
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
        // Suggestions from the app, when the two can share (App Groups).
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
/// It compiles into the app too (Shared), but iOS runs a plain AppIntent "in the same process as
/// the widget extension" (Apple, Adding interactivity to widgets and Live Activities), so it keeps
/// the extension's WidgetCache. Never give it openAppWhenRun, or AudioPlaybackIntent,
/// ForegroundContinuableIntent, LiveActivityIntent or PushToTalkTransmissionIntent: any of those
/// moves it into the app's process.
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
