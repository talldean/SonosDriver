import SwiftUI

struct RoomsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The group whose speakers are being edited (by coordinator, since group IDs change when regrouping).
    @State private var editing: SonosPlayer?
    @State private var naming = false          // "Save as Preset" name prompt
    @State private var renaming: GroupPreset?
    @State private var presetName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !model.presets.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.presets) { preset in
                                    // A Menu with a primary action: tap applies, long-press shows this
                                    // chip's own menu. (A .contextMenu inside a List row is taken over
                                    // by the row, so every chip showed the first preset's menu.)
                                    let active = preset.id == model.activePreset?.id
                                    Menu {
                                        Text(preset.rooms.joined(separator: ", "))
                                        Button("Rename", systemImage: "pencil") {
                                            presetName = preset.name
                                            renaming = preset
                                        }
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            model.deletePreset(preset)
                                        }
                                    } label: {
                                        Text(preset.name)
                                            .font(.subheadline.weight(.medium))
                                            .padding(.horizontal, 14).padding(.vertical, 7)
                                            .background(active ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                                            .foregroundStyle(active ? Color.white : Color.primary)
                                    } primaryAction: {
                                        model.applyPreset(preset)
                                        dismiss()
                                    }
                                    .menuStyle(.button)
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("Presets")
                } footer: {
                    Text(model.presets.isEmpty
                         ? "Group rooms below, then save them as a preset to regroup with one tap."
                         : "Tap a preset to regroup and set its volumes; what's playing moves with it. Long-press to rename or delete.")
                }

                // Groups of two or more rooms right now (tap to control, icon to edit).
                let multi = model.groups.filter { Set($0.members.map(\.name)).count > 1 }
                if !multi.isEmpty {
                    Section("Current Groups") {
                        ForEach(multi) { group in
                            row(title: model.name(of: group), subtitle: group.roomNames,
                                selected: group.id == model.selectedGroup?.id,
                                select: { model.select(group) }, edit: group.coordinator)
                        }
                        // Only when the group being controlled isn't a preset already.
                        if model.activePreset == nil, let selected = model.selectedGroup,
                           multi.contains(where: { $0.id == selected.id }) {
                            Button("Save as Preset", systemImage: "plus") {
                                presetName = ""
                                naming = true
                            }
                        }
                    }
                }

                // Every speaker, always, even ones inside a group, so any of them can start a new group.
                Section {
                    ForEach(model.allPlayers) { player in
                        let group = model.groups.first { $0.members.contains { $0.name == player.name } }
                        let grouped = group.map { Set($0.members.map(\.name)).count > 1 } ?? false
                        row(title: player.name, subtitle: grouped ? "In \(group.map(model.name(of:)) ?? "a group")" : nil,
                            selected: !grouped && group?.id == model.selectedGroup?.id,
                            select: { if let group { model.select(group) } },
                            edit: player)
                    }
                } header: {
                    Text("Speakers")
                } footer: {
                    Text("Tap to control a speaker (or the group it's in). Tap its speaker icon to build a group around it.")
                }

                Section {
                    Button("Search for More Speakers") {
                        dismiss()
                        Task { await model.connect() }
                    }
                }
            }
            .navigationTitle("Rooms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .refreshable { await model.refreshGroups() }
            .alert("Save as Preset", isPresented: $naming) {
                TextField("Name, like Downstairs", text: $presetName)
                Button("Save") { model.savePreset(named: presetName) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saves the rooms in \(model.selectedGroupName ?? "this group") and their volumes.")
            }
            .alert("Rename Preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $presetName)
                Button("Save") { if let renaming { model.renamePreset(renaming, to: presetName) } }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(item: $editing) { coordinator in
                GroupSpeakersView(coordinator: coordinator)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func row(title: String, subtitle: String?, selected: Bool,
                     select: @escaping () -> Void, edit: SonosPlayer) -> some View {
        HStack {
            Button {
                select()
                dismiss()
            } label: {
                VStack(alignment: .leading) {
                    Text(title)
                        .fontWeight(selected ? .semibold : .regular)
                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                editing = edit
            } label: {
                Image(systemName: "hifispeaker.2")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Group speakers with \(edit.name)")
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
    /// True after the primary is switched off: the group is then found by membership while the
    /// handoff finishes. Otherwise a speaker that's inside someone else's group starts a new one.
    @State private var followMembership = false
    @State private var naming = false
    @State private var presetName = ""

    init(coordinator: SonosPlayer) {
        _leader = State(initialValue: coordinator)
    }

    /// The group being edited: the one this speaker leads (nil when it's a member of another
    /// group, so switching a room on builds a new group around it).
    private var group: SonosGroup? {
        model.groups.first { $0.coordinator.id == leader.id }
            ?? (followMembership ? model.groups.first { $0.members.contains { $0.id == leader.id } } : nil)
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
                                    followMembership = true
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
                if let group, !primaryIsAlone {
                    Section {
                        Button("Save as Preset", systemImage: "plus") {
                            presetName = ""
                            naming = true
                        }
                    } footer: {
                        Text("Saves these rooms: \(group.roomNames).")
                    }
                }
            }
            .alert("Save as Preset", isPresented: $naming) {
                TextField("Name, like Downstairs", text: $presetName)
                Button("Save") { model.savePreset(named: presetName, group: group) }
                Button("Cancel", role: .cancel) {}
            }
            .navigationTitle(group.map(model.name(of:)) ?? primary.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let group, group.id != model.selectedGroup?.id { model.select(group) }   // you built it, so you now control it
                        dismiss()
                    }
                }
            }
        }
    }
}
