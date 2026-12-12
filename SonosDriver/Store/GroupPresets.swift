import Foundation

/// A saved set of rooms, like "Downstairs" or "Whole house". Rooms only, no volumes.
struct GroupPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var rooms: [String]
}

/// Grouping presets, kept in UserDefaults.
enum GroupPresets {
    static let key = "groupPresets"

    static var all: [GroupPreset] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let presets = try? JSONDecoder().decode([GroupPreset].self, from: data) else { return [] }
            return presets
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Saves the rooms under a name. A preset with the same name (any case) is replaced.
    @discardableResult
    static func save(name: String, rooms: [String]) -> GroupPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let unique = rooms.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !trimmed.isEmpty, !unique.isEmpty else { return nil }
        var presets = all
        let preset = GroupPreset(name: trimmed, rooms: unique)
        if let i = presets.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            presets[i] = GroupPreset(id: presets[i].id, name: trimmed, rooms: unique)
        } else {
            presets.append(preset)
        }
        all = presets
        return presets.first { $0.name == trimmed }
    }

    static func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var presets = all
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].name = trimmed
        all = presets
    }

    static func delete(_ id: UUID) {
        all = all.filter { $0.id != id }
    }

    /// The preset whose rooms are exactly these rooms (order doesn't matter), if any.
    static func preset(matching rooms: [String], in presets: [GroupPreset]) -> GroupPreset? {
        let set = Set(rooms)
        return presets.first { Set($0.rooms) == set }
    }

    /// Which speaker should lead the preset's group, so whatever is playing keeps playing:
    /// the playing group's leader if it's in the preset, else a preset room already in the
    /// playing group, else (nothing playing, or no overlap) the first preset room.
    static func leader(for rooms: [String], playingGroup: [String]?, playingLeader: String?) -> String? {
        guard let first = rooms.first else { return nil }
        if let playingLeader, rooms.contains(playingLeader) { return playingLeader }
        if let playingGroup, let shared = rooms.first(where: playingGroup.contains) { return shared }
        return first
    }

    // MARK: Max volume for newly grouped speakers

    static let maxJoinVolumeKey = "maxJoinVolume"
    /// 0 means no limit.
    static let defaultMaxJoinVolume = 40

    static var maxJoinVolume: Int {
        UserDefaults.standard.object(forKey: maxJoinVolumeKey) as? Int ?? defaultMaxJoinVolume
    }

    /// The volume to set on a speaker that just joined a group, or nil to leave it alone.
    static func cappedVolume(current: Int, cap: Int) -> Int? {
        cap > 0 && current > cap ? cap : nil
    }
}
