import SwiftUI

struct RoomsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The group whose speakers are being edited (by coordinator, since group IDs change when regrouping).
    @State private var editing: SonosPlayer?

    var body: some View {
        NavigationStack {
            List {
                Section("Control") {
                    ForEach(model.groups) { group in
                        let isSelected = group.id == model.selectedGroup?.id
                        HStack {
                            // Tap the row to control this room or group.
                            Button {
                                model.select(group)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(group.displayName)
                                        .fontWeight(isSelected ? .semibold : .regular)
                                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                    if group.members.count > 1 {
                                        Text(group.roomNames).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            // Tap the icon to add or remove speakers in this group.
                            Button {
                                editing = group.coordinator
                            } label: {
                                Image(systemName: "hifispeaker.2")
                                    .font(.title3)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 40, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Group speakers with \(group.coordinator.name)")
                        }
                    }
                }
            }
            .navigationTitle("Rooms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .refreshable { await model.refreshGroups() }
            .sheet(item: $editing) { coordinator in
                GroupSpeakersView(coordinator: coordinator)
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

/// Every speaker, with a switch to add it to or remove it from the group. The group's primary
/// speaker is listed first and can be switched off too: another speaker in the group takes over.
struct GroupSpeakersView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The group's primary speaker. Changes when the primary is switched off.
    @State private var leader: SonosPlayer

    init(coordinator: SonosPlayer) {
        _leader = State(initialValue: coordinator)
    }

    /// The group being edited. Found by membership, so it still shows while a handoff finishes.
    private var group: SonosGroup? {
        model.groups.first { $0.coordinator.id == leader.id }
            ?? model.groups.first { $0.members.contains { $0.id == leader.id } }
    }

    private var primary: SonosPlayer { group?.coordinator ?? leader }

    /// One row per room, primary first.
    private var rows: [SonosPlayer] {
        var seen = Set<String>()
        let others = model.allPlayers.filter { $0.name != primary.name && seen.insert($0.name).inserted }
        return [primary] + others
    }

    private func isIn(_ player: SonosPlayer) -> Bool {
        group?.members.contains { $0.name == player.name } ?? (player.name == primary.name)
    }

    private var primaryIsAlone: Bool {
        !(group?.members.contains { $0.name != primary.name } ?? false)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows) { player in
                        let isPrimary = player.name == primary.name
                        Toggle(isOn: Binding(
                            get: { isIn(player) },
                            set: { on in
                                if isPrimary {
                                    guard !on, let current = group, let heir = model.removePrimary(of: current) else { return }
                                    leader = heir
                                } else {
                                    model.setRoom(player, inGroupLedBy: primary, include: on)
                                }
                            }
                        )) {
                            VStack(alignment: .leading) {
                                Text(player.name)
                                if isPrimary {
                                    Text("Primary").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(isPrimary && primaryIsAlone)
                    }
                } header: {
                    Text("Speakers in this group")
                } footer: {
                    if primaryIsAlone {
                        Text("Add another speaker before turning off \(primary.name).")
                    }
                }
            }
            .navigationTitle(group?.displayName ?? primary.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
