import SwiftUI

struct RoomsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The group whose speakers are being edited (by coordinator, since group IDs change when regrouping).
    @State private var editing: SonosPlayer?
    @State private var naming = false          // "Save as Preset" name prompt
    @State private var renaming: GroupPreset?
    @State private var editingPreset: GroupPreset?   // the ••• editor
    @State private var presetName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.presets) { preset in
                        presetRow(preset)
                    }
                } header: {
                    Text("Presets")
                } footer: {
                    if model.presets.isEmpty {
                        Text("Group rooms below, then save them as a preset to regroup with one tap.")
                    }
                }

                // Groups of two or more rooms right now (tap to control, icon to edit).
                let multi = model.groups.filter { Set($0.members.map(\.name)).count > 1 }
                if !multi.isEmpty {
                    Section("Current Groups") {
                        ForEach(multi) { group in
                            let selected = group.id == model.selectedGroup?.id
                            row(title: model.name(of: group), subtitle: group.roomNames,
                                selected: selected,
                                select: { model.select(group) }, edit: group.coordinator)
                                .listRowSeparator(selected && model.activePreset == nil ? .hidden : .automatic, edges: .bottom)
                            if selected, model.activePreset == nil { savePresetButton }
                        }
                    }
                }

                // Every speaker, always, even ones inside a group, so any of them can start a new group.
                Section {
                    ForEach(model.allPlayers) { player in
                        let group = model.groups.first { $0.members.contains { $0.name == player.name } }
                        let grouped = group.map { Set($0.members.map(\.name)).count > 1 } ?? false
                        let selected = !grouped && group != nil && group?.id == model.selectedGroup?.id
                        row(title: player.name, subtitle: grouped ? "In \(group.map(model.name(of:)) ?? "a group")" : nil,
                            selected: selected,
                            select: { if let group { model.select(group) } },
                            edit: player)
                            .listRowSeparator(selected && model.activePreset == nil ? .hidden : .automatic, edges: .bottom)
                        if selected, model.activePreset == nil { savePresetButton }
                    }
                } header: {
                    Text("Speakers")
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
                // Grouping changes still on their way to the speakers (they finish on their own).
                if model.regroupsInFlight > 0 {
                    ToolbarItem(placement: .cancellationAction) {
                        ProgressView().accessibilityLabel("Updating speakers")
                    }
                }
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
            .sheet(item: $editingPreset) { preset in
                PresetEditView(preset: preset)
            }
        }
    }

    /// Sits right under the speaker or group being controlled. Hidden when it already is a preset.
    private var savePresetButton: some View {
        Button {
            presetName = ""
            naming = true
        } label: {
            // Right-justified, with a ↳ arrow pointing back at the row above.
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: "arrow.turn.down.right")
                Text("Save as Preset")
            }
            .contentShape(Rectangle())
        }
        .accentRowButton()
        // One unit with the row above: no line between them, and a full-width line below
        // (a row's line otherwise starts at its first text, which here is on the right).
        .listRowSeparator(.hidden, edges: .top)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    /// A preset, laid out like the group and speaker rows: tap to apply, ••• to edit its name, speakers and volumes.
    private func presetRow(_ preset: GroupPreset) -> some View {
        let active = preset.id == model.activePreset?.id
        return HStack {
            Button {
                model.applyPreset(preset)
                dismiss()
            } label: {
                VStack(alignment: .leading) {
                    Text(preset.name)
                        .fontWeight(active ? .semibold : .regular)
                        .foregroundStyle(active ? Color.accentColor : Color.primary)
                    Text(preset.rooms.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                editingPreset = preset
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(preset.name)")
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { model.deletePreset(preset) }
            Button("Rename", systemImage: "pencil") {
                presetName = preset.name
                renaming = preset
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
    /// Switches just flipped, by room: shown the new way at once, with a spinner, while the
    /// speaker catches up (it can take a few seconds). Cleared when the speakers agree, or
    /// after `pendingHold` so a change that didn't take flips back.
    @State private var pending: [String: Bool] = [:]
    @State private var pendingStamp: [String: Date] = [:]
    private static let pendingHold: Duration = .seconds(10)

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

    /// What the speakers say right now.
    private func reallyIn(_ player: SonosPlayer) -> Bool {
        group?.members.contains { $0.name == player.name } ?? (player.name == primary.name)
    }

    private func isIn(_ player: SonosPlayer) -> Bool {
        pending[player.name] ?? reallyIn(player)
    }

    /// Shows a flipped switch right away and waits for the speakers to agree.
    private func hold(_ player: SonosPlayer, on: Bool) {
        let stamp = Date()
        pending[player.name] = on
        pendingStamp[player.name] = stamp
        Task {
            try? await Task.sleep(for: Self.pendingHold)
            // Changes run one at a time, so this one may still be waiting its turn.
            while model.regroupsInFlight > 0 { try? await Task.sleep(for: .milliseconds(500)) }
            guard pendingStamp[player.name] == stamp else { return }   // flipped again since
            pending[player.name] = nil
            pendingStamp[player.name] = nil
        }
    }

    /// Drops the holds the speakers now agree with.
    private func settlePending() {
        for player in rows where pending[player.name] == reallyIn(player) {
            pending[player.name] = nil
            pendingStamp[player.name] = nil
        }
    }

    private var primaryIsAlone: Bool {
        !(group?.members.contains { $0.name != primary.name } ?? false)
    }

    /// The other speakers whose switches are on, counting ones still catching up.
    private var othersOn: [SonosPlayer] { rows.dropFirst().filter(isIn) }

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
                                    guard !on else { return }
                                    // Every switch off (as shown, even if a speaker is still
                                    // catching up): nothing more to do, back to Rooms.
                                    let others = othersOn
                                    guard !others.isEmpty else { dismiss(); return }
                                    // The next primary: a speaker really in the group if there is one.
                                    let heir = others.first(where: reallyIn) ?? others[0]
                                    model.handOffPrimary(from: player, to: heir)
                                    hold(player, on: false)
                                    leader = heir
                                    followMembership = true
                                } else {
                                    hold(player, on: on)
                                    model.setRoom(player, inGroupLedBy: primary, include: on)
                                }
                            }
                        )) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(player.name)
                                    if isPrimary {
                                        Text("Primary").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 8)
                                if pending[player.name] != nil {
                                    ProgressView().accessibilityLabel("Waiting for \(player.name)")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Speakers in this group")
                }
                if let group, !primaryIsAlone {
                    Section {
                        Button("Save as Preset", systemImage: "plus") {
                            presetName = ""
                            naming = true
                        }
                        .accentRowButton()
                    } footer: {
                        Text("Saves these rooms: \(group.roomNames).")
                    }
                }
            }
            .onChange(of: model.groups) { settlePending() }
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
                        // You built it, so you now control it. By room, so it works while a
                        // speaker is still catching up; those changes finish on their own.
                        model.selectRoom(named: primary.name)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// The ••• on a preset: its name, which speakers are in it, and each one's saved volume.
/// Nothing here touches the speakers; the changes are kept when Done is tapped.
struct PresetEditView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let preset: GroupPreset
    @State private var name: String
    @State private var rooms: [String]
    @State private var volumes: [String: Int]
    /// The speakers' volumes right now: the starting point for a speaker with no saved volume.
    @State private var current: [String: Int] = [:]
    @State private var confirmingDelete = false

    init(preset: GroupPreset) {
        self.preset = preset
        _name = State(initialValue: preset.name)
        _rooms = State(initialValue: preset.rooms)
        _volumes = State(initialValue: preset.volumes ?? [:])
    }

    /// The preset's rooms first, in their saved order, then every other speaker found.
    private var allRooms: [String] {
        var seen = Set(preset.rooms)
        return preset.rooms + model.allPlayers.map(\.name).filter { seen.insert($0).inserted }
    }

    private var cap: Int { GroupPresets.maxVolume }

    private func volume(of room: String) -> Int {
        GroupPresets.limited(volumes[room] ?? current[room] ?? 15, max: cap)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Preset Name") {
                    TextField("Name, like Downstairs", text: $name)
                }
                Section {
                    ForEach(allRooms, id: \.self) { room in
                        let included = rooms.contains(room)
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(room, isOn: Binding(
                                get: { included },
                                set: { on in
                                    if on {
                                        rooms.append(room)
                                        volumes[room] = volume(of: room)
                                    } else {
                                        rooms.removeAll { $0 == room }
                                    }
                                }
                            ))
                            .disabled(included && rooms.count == 1)
                            if included {
                                HStack(spacing: 10) {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Slider(value: Binding(
                                        get: { Double(volume(of: room)) },
                                        set: { volumes[room] = Int($0.rounded()) }
                                    ), in: 0...Double(cap), step: 1)
                                    Text("\(volume(of: room))%")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .fixedSize()   // "100%" on one line at any text size
                                        .frame(minWidth: 50, alignment: .trailing)
                                }
                                .accessibilityLabel("Saved volume for \(room)")
                            }
                        }
                    }
                } header: {
                    Text("Speakers and Saved Volumes")
                }
                Section {
                    Button("Delete Preset", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                }
            }
            .navigationTitle("Edit Preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var saved: [String: Int] = [:]
                        for room in rooms { saved[room] = volume(of: room) }
                        model.updatePreset(preset, name: name, rooms: rooms, volumes: saved)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || rooms.isEmpty)
                }
            }
            .confirmationDialog("Delete \(preset.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete Preset", role: .destructive) {
                    model.deletePreset(preset)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .task {
                var seen = Set<String>()
                for player in model.allPlayers where seen.insert(player.name).inserted {
                    if let volume = try? await SonosController.playerVolume(player) { current[player.name] = volume.0 }
                }
            }
        }
    }
}
