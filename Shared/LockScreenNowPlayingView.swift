import AppIntents
import SwiftUI
import UIKit

// The Lock Screen and Dynamic Island views (Dec 15, TODO 18): in Shared so the app's tests can
// draw them. Only the widget extension shows them; NowPlayingLiveActivity puts them together.

struct LockScreenNowPlaying: View {
    let state: NowPlayingAttributes.ContentState

    var body: some View {
        VStack(spacing: 10) {   // even gaps: title, volume, then transport (matches the widget)
            HStack(spacing: 10) {
                LockScreenArtwork(data: state.artwork).frame(width: 44, height: 44)
                LockScreenTitleBlock(state: state)
                Spacer(minLength: 0)
                LockScreenTopButtons(state: state)
            }
            LockScreenVolumeRow(state: state)
            LockScreenTransportRow(state: state)
        }
        .foregroundStyle(.white)
    }
}

struct LockScreenTitleBlock: View {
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

/// Top right: shuffle and repeat (playlists only). Nothing else, so it is empty for stations.
struct LockScreenTopButtons: View {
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
            // No open-app icon (2.64) and no refresh icon (2.66) here, same as the widgets (Dean).
            // Tapping the controller anywhere outside a button still opens the app.
        }
    }
}

struct LockScreenTransportRow: View {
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
struct LockScreenVolumeRow: View {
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

struct LockScreenArtwork: View {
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
