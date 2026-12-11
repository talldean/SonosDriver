import SwiftUI

struct NowPlayingBar: View {
    @EnvironmentObject var model: AppModel
    @State private var dragVolume: Double?
    @State private var volumeAtTouch: Double?
    @State private var showSpeakerVolumes = false

    var body: some View {
        let np = model.nowPlaying
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ArtworkView(url: np.albumArtURL)
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(np.title.isEmpty ? "Nothing playing" : np.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(model.nowPlayingSource)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                // Outer pair: previous/next favorite (playlists and stations, in home-screen order).
                // Inner pair: previous/next track, shown only for playlists.
                Button { model.previousFavorite() } label: {
                    Image(systemName: "backward.end.fill")
                        .frame(width: 30, height: 36)
                        .contentShape(Rectangle())
                }
                if model.canSkipTracks {
                    Button { model.previous() } label: {
                        Image(systemName: "backward.fill")
                            .font(.footnote)
                            .frame(width: 26, height: 36)
                            .contentShape(Rectangle())
                    }
                }
                Button { model.togglePlay() } label: {
                    Image(systemName: np.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 36)
                }
                if model.canSkipTracks {
                    Button { model.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.footnote)
                            .frame(width: 26, height: 36)
                            .contentShape(Rectangle())
                    }
                }
                Button { model.nextFavorite() } label: {
                    Image(systemName: "forward.end.fill")
                        .frame(width: 30, height: 36)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            // Swipe left/right anywhere on the bar for next/previous favorite.
            .gesture(DragGesture(minimumDistance: 30).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                if value.translation.width < 0 { model.nextFavorite() } else { model.previousFavorite() }
            })

            HStack(spacing: 10) {
                Button { model.toggleMute() } label: {
                    Image(systemName: np.isMuted ? "speaker.slash.fill" : "speaker.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                Slider(
                    value: Binding(
                        get: { dragVolume ?? Double(np.volume) },
                        set: { dragVolume = $0; model.setVolume(Int($0.rounded())) }
                    ),
                    in: 0...100,
                    onEditingChanged: { editing in
                        if editing {
                            volumeAtTouch = Double(np.volume)
                        } else {
                            // A tap on the knob without sliding opens per-speaker volumes (groups only).
                            let moved = dragVolume.map { abs($0 - (volumeAtTouch ?? $0)) >= 1 } ?? false
                            if !moved, (model.selectedGroup?.members.count ?? 0) > 1 { showSpeakerVolumes = true }
                            dragVolume = nil
                            volumeAtTouch = nil
                        }
                    }
                )
                Text("\(Int((dragVolume ?? Double(np.volume)).rounded()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .trailing)
            }
        }
        .padding(14)
        .sheet(isPresented: $showSpeakerVolumes) { SpeakerVolumesView() }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal)
        .padding(.bottom, 4)
    }
}
