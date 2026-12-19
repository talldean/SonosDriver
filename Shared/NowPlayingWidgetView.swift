import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// The Home Screen widget's view, every size (Dec 15, TODO 18): in Shared so the app's tests can
// draw it. Only the widget extension shows it.

struct NowPlayingWidgetView: View {
    /// The widget's size, passed in (not read from the environment) so tests can set it.
    let family: WidgetFamily
    let state: WidgetNowPlaying
    /// The second Extra Large widget (2.44).
    var wide = false

    var body: some View {
        if let offline = state.offline {
            // The speakers can't be reached: the last look, grayed and dimmed, buttons off, with the
            // reason on top (Dean, Dec 19). A tap still opens the app.
            layout
                .saturation(0)
                .opacity(0.4)
                .disabled(true)
                .overlay(alignment: .top) {
                    Text(offline)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.6), in: Capsule())
                }
        } else {
            layout
        }
    }

    @ViewBuilder
    private var layout: some View {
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
    /// Never filler (Dean, 2.48): only the rows that have something, and one line of help when
    /// there'd be nothing at all. No Other Rooms list (Dean, Dec 15: removed).
    @ViewBuilder
    private var moreSuggestions: some View {
        let more = Array(state.suggestions.dropFirst(WidgetSuggestions.count).prefix(WidgetSuggestions.moreCount))
        let rows = (more.count + 3) / 4
        if more.isEmpty {
            addChannelsHint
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
                    // keep their natural size.
                    .frame(maxHeight: rows == 3 ? .infinity : nil, alignment: .top)
                }
                if rows < 3 { Spacer(minLength: 0) }
            }
        }
    }

    /// Shown where there are no suggestions (wording approved by Dean, 2.48).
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

    /// Large: a big cover with the title beside it, volume, the full row of buttons, and suggestions.
    private var large: some View { largeLayout(similar: false) }

    /// - similar: the wide widget, whose row of four is Similar Listens when the widget knows
    ///   which Channel is playing (Dean, 2.46). Otherwise the row is the first four suggestions.
    private func largeLayout(similar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Link(destination: WidgetLinks.openApp) {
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
            } else {
                addChannelsHint
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }

    /// Extra Large (iPad): the cover fills the left side; the right side has the title, volume,
    /// buttons, and suggestions.
    private var extraLarge: some View {
        HStack(alignment: .top, spacing: 16) {
            Link(destination: WidgetLinks.openApp) {
                art.aspectRatio(1, contentMode: .fit)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Link(destination: WidgetLinks.openApp) {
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
            let corner = WidgetButtons.corner(state)
            if corner.contains(.shuffle) { shuffleButton }
            if corner.contains(.moon) {
                SleepIndicator(endsAt: state.sleepEndsAt, showsTime: false)
            } else if corner.contains(.repeatMode) {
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

    // MARK: Small and Medium

    private var compact: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 4) {
            HStack(alignment: .top, spacing: 10) {
                if family == .systemSmall {
                    art.frame(width: 40, height: 40)
                } else {
                    // Medium: the cover, title and the line under it open the app (Dean, 2.12;
                    // this replaced the open-the-app icon).
                    Link(destination: WidgetLinks.openApp) {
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
                    let corner = WidgetButtons.corner(state)
                    if corner.contains(.shuffle) { shuffleButton }
                    // While a sleep timer runs, an orange moon takes repeat's place (Dean, 2.14):
                    // nobody changes repeat once they've said they're going to sleep. Stations
                    // have no repeat button, so the moon sits alone in the same corner.
                    // No refresh button (Dean, 2.13): keeping the widget fresh waits for App Groups.
                    if corner.contains(.moon) {
                        SleepIndicator(endsAt: state.sleepEndsAt, showsTime: false)
                    } else if corner.contains(.repeatMode) {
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
        let shown = WidgetButtons.transport(state, small: family == .systemSmall)
        return HStack {
            if shown.contains(.previousChannel) {
                Button(intent: PlaybackIntent(.previousChannel)) { icon("backward.end.fill", .title3) }
                Spacer()
                if shown.contains(.previousTrack) {
                    Button(intent: WidgetControlIntent(.previousTrack, host: state.host)) { icon("backward.fill", .body) }
                    Spacer()
                } else if shown.contains(.previousTrackSpace) {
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
            if shown.contains(.nextTrack) {
                Button(intent: WidgetControlIntent(.nextTrack, host: state.host)) { icon("forward.fill", .body) }
                if family != .systemSmall { Spacer() }
            }
            if shown.contains(.nextChannel) {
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

/// Which buttons the widget shows (Dec 15, TODO 18): the choices the views make, as plain
/// functions the tests can call.
enum WidgetButtons {
    /// The top-right corner: shuffle and repeat for playlists; the orange moon takes repeat's
    /// place while a sleep timer runs (Dean, 2.14), and sits alone for a station.
    enum Corner: Equatable { case shuffle, repeatMode, moon }

    static func corner(_ state: WidgetNowPlaying) -> [Corner] {
        let playlist = state.isQueue && !state.host.isEmpty
        var shown: [Corner] = playlist ? [.shuffle] : []
        if SleepIndicator.isOn(state.sleepEndsAt) { shown.append(.moon) } else if playlist { shown.append(.repeatMode) }
        return shown
    }

    /// The transport row, left to right. previousTrackSpace is an unseen twin that keeps
    /// play/pause in the middle when only next works (Pandora).
    enum Transport: Equatable { case previousChannel, previousTrack, previousTrackSpace, playPause, nextTrack, nextChannel }

    /// Small: play/pause and next (next song for a playlist, else next Channel). The other sizes:
    /// the full row, like the Now Playing bar.
    static func transport(_ state: WidgetNowPlaying, small: Bool) -> [Transport] {
        var shown: [Transport] = []
        if !small {
            shown.append(.previousChannel)
            if state.isQueue { shown.append(.previousTrack) } else if state.canSkipForward { shown.append(.previousTrackSpace) }
        }
        shown.append(.playPause)
        if state.isQueue || (!small && state.canSkipForward) { shown.append(.nextTrack) }
        if !small || !state.isQueue { shown.append(.nextChannel) }
        return shown
    }
}
