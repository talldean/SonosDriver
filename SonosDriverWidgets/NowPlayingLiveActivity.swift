import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// Lock Screen and Dynamic Island version of the Now Playing bar.
struct NowPlayingLiveActivity: Widget {
    static let openAppURL = URL(string: "sonosdriver://open")!

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingAttributes.self) { context in
            LockScreenNowPlaying(state: context.state)
                .padding(14)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(Self.openAppURL)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Artwork(data: state.artwork).frame(width: 44, height: 44)
                }
                DynamicIslandExpandedRegion(.center) {
                    TitleBlock(state: state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TopRightButtons(state: state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        VolumeRow(state: state)
                        TransportRow(state: state)
                    }
                }
            } compactLeading: {
                Image(systemName: "hifispeaker.fill")
            } compactTrailing: {
                Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
            } minimal: {
                Image(systemName: "hifispeaker.fill")
            }
            .widgetURL(Self.openAppURL)
        }
    }
}

private struct LockScreenNowPlaying: View {
    let state: NowPlayingAttributes.ContentState

    var body: some View {
        VStack(spacing: 10) {   // even gaps: title, volume, then transport (matches the widget)
            HStack(spacing: 10) {
                Artwork(data: state.artwork).frame(width: 44, height: 44)
                TitleBlock(state: state)
                Spacer(minLength: 0)
                TopRightButtons(state: state)
            }
            VolumeRow(state: state)
            TransportRow(state: state)
        }
        .foregroundStyle(.white)
    }
}

private struct TitleBlock: View {
    let state: NowPlayingAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text([state.source, state.room].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Top right: shuffle and repeat (playlists only), refresh from the speakers now, and open the app.
private struct TopRightButtons: View {
    let state: NowPlayingAttributes.ContentState

    var body: some View {
        HStack(spacing: 4) {
            if state.canRepeat {
                Button(intent: PlaybackIntent(.toggleShuffle)) {
                    Image(systemName: "shuffle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(state.isShuffling ? Color.black : Color.white)
                        .frame(width: 30, height: 30)
                        .background(state.isShuffling ? Color.orange : Color.clear, in: Circle())
                }
                .buttonStyle(.plain)
                Button(intent: PlaybackIntent(.toggleRepeat)) {
                    Image(systemName: "repeat")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(state.isRepeating ? Color.black : Color.white)
                        .frame(width: 30, height: 30)
                        .background(state.isRepeating ? Color.orange : Color.clear, in: Circle())
                }
                .buttonStyle(.plain)
            }
            Button(intent: PlaybackIntent(.refresh)) {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 36)
            }
            .buttonStyle(.plain)
            Link(destination: NowPlayingLiveActivity.openAppURL) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.title3)
                    .frame(width: 32, height: 36)
            }
        }
    }
}

private struct TransportRow: View {
    let state: NowPlayingAttributes.ContentState

    var body: some View {
        HStack(spacing: 26) {
            control(.previousChannel, "backward.end.fill", font: .title3)
            // A station that allows skips (Pandora) gets next track only; an unseen twin on the
            // left keeps play/pause in the middle.
            let forwardOnly = !state.canSkipTracks && state.canSkipForward == true
            if state.canSkipTracks { control(.previousTrack, "backward.fill", font: .body) }
            else if forwardOnly { control(.nextTrack, "backward.fill", font: .body).hidden() }
            control(.playPause, state.isPlaying ? "pause.fill" : "play.fill", font: .title)
            if state.canSkipTracks || forwardOnly { control(.nextTrack, "forward.fill", font: .body) }
            control(.nextChannel, "forward.end.fill", font: .title3)
        }
        .frame(maxWidth: .infinity)
    }

    private func control(_ action: PlaybackAction, _ symbol: String, font: Font) -> some View {
        Button(intent: PlaybackIntent(action)) {
            Image(systemName: symbol).font(font).frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.plain)
    }
}

/// A slider can't be dragged on the Lock Screen, so volume is - and + buttons around a level bar.
private struct VolumeRow: View {
    let state: NowPlayingAttributes.ContentState

    var body: some View {
        HStack(spacing: 10) {
            Button(intent: PlaybackIntent(.toggleMute)) {
                Image(systemName: state.isMuted ? "speaker.slash.fill" : "speaker.fill")
                    .frame(width: 24, height: 24)
            }
            Button(intent: PlaybackIntent(.volumeDown)) {
                Image(systemName: "minus").frame(width: 24, height: 24)
            }
            ProgressView(value: Double(state.volume), total: 100)
                .tint(state.isMuted ? Color.mutedRed : .orange)
            Button(intent: PlaybackIntent(.volumeUp)) {
                Image(systemName: "plus").frame(width: 24, height: 24)
            }
            Text("\(state.volume)%")
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .fixedSize()   // "100%" never wraps or clips
                .frame(minWidth: 36, alignment: .trailing)
                .offset(y: -1)   // Dean: sat a touch low next to the + and the slider
            SleepIndicator(endsAt: state.sleepEndsAt)
        }
        .buttonStyle(.plain)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white.opacity(0.85))
    }
}

private struct Artwork: View {
    let data: Data?

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.15)
                    .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.7)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
