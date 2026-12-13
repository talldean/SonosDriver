import SwiftUI

struct NowPlayingBar: View {
    @EnvironmentObject var model: AppModel
    @State private var dragVolume: Double?
    @State private var volumeAtTouch: Double?
    @State private var showSpeakerVolumes = false
    /// The iPad's landscape card: larger text, buttons and cover to go with its extra width (2.28).
    var roomy = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var sync = ICloudSync.shared

    init(roomy: Bool = false) { self.roomy = roomy }
    /// iPad (regular width): the title gets a larger font, since there's room (Dean, 1.39).
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isWide: Bool { UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular }

    var body: some View {
        let np = model.nowPlaying
        VStack(spacing: 10) {
            // First launch with data already in iCloud: say it's on its way (Dean, 2.54).
            if sync.isLoadingFromICloud {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(Messages.text(.syncLoading))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
            }
            // Speakers stopped answering: say so, with Retry, until they're back.
            if let room = model.unreachableRoom {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(Messages.text(.bannerCantReach, room: room))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(Messages.text(.retry)) { Task { await model.retryReach() } }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
            }
            VStack(spacing: 8) {
                // Row 1: what's playing, full width so the title has room.
                HStack(spacing: 12) {
                    ArtworkView(url: np.albumArtURL, title: np.title)
                        .frame(width: roomy ? 68 : 52, height: roomy ? 68 : 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(np.title.isEmpty ? "Nothing playing" : np.title)
                            .font(isWide ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                            .lineLimit(2)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleHeight = $0 }
                            // One line of the same text style, unseen, to tell one line from two.
                            .background(alignment: .topLeading) {
                                Text("X")
                                    .font(isWide ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .hidden()
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleLineHeight = $0 }
                            }
                        Text(model.nowPlayingSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    sleepButton
                        // Alone beside a two-line title, the moon looked too far right (Dean, 2.43).
                        .padding(.trailing, titleIsTwoLines && !model.canRepeat ? 14 : 0)
                    if model.canRepeat {
                        Button { model.toggleShuffle() } label: {
                            Image(systemName: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(np.isShuffling ? Color.white : Color.secondary)
                                .frame(width: 32, height: 32)
                                .background(np.isShuffling ? Color.accentColor : Color.clear, in: Circle())
                                .contentShape(Circle())
                        }
                        .accessibilityLabel(np.isShuffling ? "Shuffle is on" : "Shuffle is off")
                        Button { model.toggleRepeat() } label: {
                            Image(systemName: "repeat")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(np.isRepeating ? Color.white : Color.secondary)
                                .frame(width: 32, height: 32)
                                .background(np.isRepeating ? Color.accentColor : Color.clear, in: Circle())
                                .contentShape(Circle())
                        }
                        .accessibilityLabel(np.isRepeating ? "Repeat is on" : "Repeat is off")
                    }
                }

                // Row 2: transport controls.
                // Outer pair: previous/next favorite (playlists and stations, in home-screen order).
                // Inner pair: previous/next track, shown only for playlists.
                HStack(spacing: 28) {
                    Button { model.previousFavorite() } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    if model.canSkipTracks {
                        Button { model.previous() } label: {
                            Image(systemName: "backward.fill")
                                .font(.body)
                                .frame(width: 36, height: 40)
                                .contentShape(Rectangle())
                        }
                    } else if model.canSkipForward {
                        // Pandora: next song only. An empty slot keeps play/pause in the middle.
                        Color.clear.frame(width: 36, height: 40)
                    }
                    Button { model.togglePlay() } label: {
                        Image(systemName: np.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    if model.canSkipForward {
                        Button { model.next() } label: {
                            Image(systemName: "forward.fill")
                                .font(.body)
                                .frame(width: 36, height: 40)
                                .contentShape(Rectangle())
                        }
                    }
                    Button { model.nextFavorite() } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .opacity(model.unreachableRoom == nil ? 1 : 0.4)
            .contentShape(Rectangle())
            // Swipe left/right on the top two rows for next/previous favorite.
            .gesture(DragGesture(minimumDistance: 30).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                if value.translation.width < 0 { model.nextFavorite() } else { model.previousFavorite() }
            })

            // Row 3: volume.
            HStack(spacing: 10) {
                Button { model.toggleMute() } label: {
                    Image(systemName: np.isMuted ? "speaker.slash.fill" : "speaker.fill")
                        .foregroundStyle(np.isMuted ? Color.mutedRed : Color.secondary)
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
                .tint(np.isMuted ? Color.mutedRed : Color.accentColor)
                Text("\(Int((dragVolume ?? Double(np.volume)).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()   // "100%" never wraps or clips
                    .frame(minWidth: 38, alignment: .trailing)
                    .offset(y: -1)   // Dean: sat a touch low next to the + and the slider
            }
        }
        // Two text sizes up for the roomy card (never smaller than the phone's own setting).
        // Here, inside the sheet below, so the sheet keeps the normal size.
        .dynamicTypeSize(roomy ? max(typeSize, .xxLarge) : typeSize)
        .padding(roomy ? 18 : 14)
        .sheet(isPresented: $showSpeakerVolumes) { SpeakerVolumesView() }
        // Arriving from the moon on the widget or the Lock Screen: the same choices as the menu.
        .confirmationDialog("How long until sleep?", isPresented: $model.showSleepOptions, titleVisibility: .visible) {
            sleepChoices
            if model.sleepEndsAt != nil { sleepChanges }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal)
        .padding(.bottom, 4)
    }

    /// The moon, left of shuffle and repeat: a menu to set the room's sleep timer. While a timer
    /// runs it becomes the countdown, and the menu can add time or turn it off (2.09).
    @ViewBuilder private var sleepChoices: some View {
        ForEach(SleepTimer.choices, id: \.self) { minutes in
            Button("\(minutes) Minutes") { model.setSleepTimer(minutes: minutes) }
        }
        if model.canSleepAtEndOfTrack {
            Button("End of This Track") { model.sleepAtEndOfTrack() }
        }
    }

    /// For a timer that's already running.
    @ViewBuilder private var sleepChanges: some View {
        Button("Add \(SleepTimer.extraMinutes) Minutes") { model.addToSleepTimer() }
        Button("Turn Off Sleep Timer", role: .destructive) { model.cancelSleepTimer() }
    }

    /// The title's height, and one line's, both measured on screen (2.43).
    @State private var titleHeight: CGFloat = 0
    @State private var titleLineHeight: CGFloat = 0
    private var titleIsTwoLines: Bool { titleLineHeight > 0 && titleHeight > titleLineHeight * 1.5 }

    private var sleepButton: some View {
        Menu {
            Section("How long until sleep?") { sleepChoices }
            if model.sleepEndsAt != nil {
                Section { sleepChanges }
            }
        } label: {
            if let ends = model.sleepEndsAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(SleepTimer.countdown(Int(ends.timeIntervalSince(context.date).rounded())))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .frame(height: 32)
                        .background(Color.accentColor, in: Capsule())
                        .contentShape(Capsule())
                }
            } else {
                Image(systemName: "moon")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
        }
        .menuOrder(.fixed)
        .accessibilityLabel(model.sleepEndsAt == nil ? "Sleep timer" : "Sleep timer is on")
    }
}
