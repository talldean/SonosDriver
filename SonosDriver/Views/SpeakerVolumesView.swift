import SwiftUI

/// Per-speaker volume and mute for the current group, like the Sonos app's volume pop-up.
/// Opened by tapping (not dragging) the group volume knob.
struct SpeakerVolumesView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var levels: [String: Int] = [:]     // player id → volume
    @State private var muted: [String: Bool] = [:]     // player id → muted
    @State private var pending: [String: Task<Void, Never>] = [:]

    private var players: [SonosPlayer] { model.selectedGroup?.members ?? [] }

    var body: some View {
        NavigationStack {
            List {
                ForEach(players) { player in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(player.name).font(.subheadline)
                        HStack(spacing: 12) {
                            Button { toggleMute(player) } label: {
                                Image(systemName: muted[player.id] == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .foregroundStyle(muted[player.id] == true ? Color.mutedRed : Color.primary)
                                    .frame(width: 28)
                            }
                            .buttonStyle(.plain)
                            Slider(value: Binding(
                                get: { Double(levels[player.id] ?? 0) },
                                set: { setVolume(player, Int($0.rounded())) }
                            ), in: 0...100)
                            .tint(muted[player.id] == true ? Color.mutedRed : Color.accentColor)
                            Text("\(levels[player.id] ?? 0)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(model.selectedGroup?.displayName ?? "Volume")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        for player in players {
            if let v = try? await SonosController.playerVolume(player) {
                levels[player.id] = v.0
                muted[player.id] = v.1
            }
        }
    }

    private func setVolume(_ player: SonosPlayer, _ volume: Int) {
        levels[player.id] = volume
        pending[player.id]?.cancel()
        pending[player.id] = Task {
            try? await Task.sleep(for: .milliseconds(150))   // debounce drags
            guard !Task.isCancelled else { return }
            try? await SonosController.setPlayerVolume(player, volume)
            await model.refreshNowPlaying()                   // group volume on the main bar follows
        }
    }

    private func toggleMute(_ player: SonosPlayer) {
        let newValue = !(muted[player.id] ?? false)
        muted[player.id] = newValue
        Task {
            try? await SonosController.setPlayerMute(player, newValue)
            await model.refreshNowPlaying()                   // main bar shows muted only if all are
        }
    }
}
