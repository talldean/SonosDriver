import Foundation

/// A saved set of rooms, like "Downstairs" or "Whole house", with each room's volume when it was saved.
struct GroupPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var rooms: [String]
    /// Room name to volume (0-100). Nil for presets saved before 1.59: those leave volume alone.
    var volumes: [String: Int]?

    /// The volume to set in a room when this preset is tapped, held to the app's Max volume.
    /// Nil when the preset has no saved volume for that room.
    func volume(for room: String, max cap: Int = GroupPresets.maxVolume) -> Int? {
        volumes?[room].map { GroupPresets.limited($0, max: cap) }
    }
}

/// Grouping presets, kept in the App Group store so the widget can name groups by preset.
enum GroupPresets {
    /// Per Sonos system (see Household).
    static var key: String { Household.key("groupPresets") }
    static var defaults: UserDefaults { AppGroup.defaults }

    static var all: [GroupPreset] {
        get {
            guard let data = defaults.data(forKey: key),
                  let presets = try? JSONDecoder().decode([GroupPreset].self, from: data) else { return [] }
            return presets
        }
        set {
            // Keys in order (2.82): the same presets always give the same bytes, on every
            // device, so iCloud sync never sees a difference that isn't one. Values stored
            // before 2.82 pick this up on their next edit; they are not rewritten at launch.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            defaults.set(try? encoder.encode(newValue), forKey: key)
        }
    }

    /// Saves the rooms under a name. A preset with the same name (any case) is replaced.
    @discardableResult
    static func save(name: String, rooms: [String], volumes: [String: Int]? = nil) -> GroupPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let unique = rooms.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !trimmed.isEmpty, !unique.isEmpty else { return nil }
        var presets = all
        let kept = volumes.map { $0.filter { unique.contains($0.key) } }
        let preset = GroupPreset(name: trimmed, rooms: unique, volumes: kept)
        if let i = presets.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            presets[i] = GroupPreset(id: presets[i].id, name: trimmed, rooms: unique, volumes: kept)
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

    /// Replaces a preset's name, rooms and saved volumes (the preset editor). Nothing changes
    /// when the name is blank or no rooms are left.
    static func update(_ id: UUID, name: String, rooms: [String], volumes: [String: Int]) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let unique = rooms.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var presets = all
        guard !trimmed.isEmpty, !unique.isEmpty, let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].name = trimmed
        presets[i].rooms = unique
        presets[i].volumes = volumes.filter { unique.contains($0.key) }.mapValues { limited($0, max: 100) }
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

    // MARK: Regrouping plan

    enum Step: Equatable {
        case join(String, to: String)          // room joins the group led by another room
        case handOff(from: String, to: String) // leadership moves; the old leader leaves the group
        case ungroup(String)                   // room plays on its own
    }

    /// The steps that turn the current groups into the preset's rooms. Presets may overlap
    /// ("Upstairs", "Downstairs", "Everywhere"): rooms are pulled from whatever group they're in,
    /// and rooms not in the preset are dropped from the new group but otherwise left alone.
    /// - groups: each current group's rooms, leader first.
    /// - playing: the index of the group whose music should move with it, if any.
    static func plan(rooms: [String], groups: [[String]], playing: Int?) -> (leader: String, steps: [Step])? {
        let known = Set(groups.flatMap { $0 })
        let rooms = rooms.filter(known.contains)
        let playingGroup = playing.flatMap { groups.indices.contains($0) ? groups[$0] : nil }
        guard let leader = leader(for: rooms, playingGroup: playingGroup, playingLeader: playingGroup?.first) else { return nil }
        var steps: [Step] = []
        var leaderGroup: [String]
        if let playingGroup, let oldLeader = playingGroup.first {
            leaderGroup = playingGroup
            if oldLeader != leader {
                if !leaderGroup.contains(leader) {
                    steps.append(.join(leader, to: oldLeader))
                    leaderGroup.append(leader)
                }
                steps.append(.handOff(from: oldLeader, to: leader))
                leaderGroup.removeAll { $0 == oldLeader }
            }
        } else if let current = groups.first(where: { $0.contains(leader) }), current.first != leader {
            steps.append(.ungroup(leader))
            leaderGroup = [leader]
        } else {
            leaderGroup = groups.first { $0.first == leader } ?? [leader]
        }
        for room in rooms where !leaderGroup.contains(room) {
            steps.append(.join(room, to: leader))
        }
        for room in leaderGroup where !rooms.contains(room) {
            steps.append(.ungroup(room))
        }
        return (leader, steps)
    }

    // MARK: Max volume for newly grouped speakers

    static var maxJoinVolumeKey: String { Household.key("maxJoinVolume") }
    /// 0 means no limit.
    static let defaultMaxJoinVolume = 40

    /// The join cap in effect: never above the overall max volume.
    static var maxJoinVolume: Int {
        let join = defaults.object(forKey: maxJoinVolumeKey) as? Int ?? defaultMaxJoinVolume
        return min(join == 0 ? 100 : join, maxVolume)
    }

    // MARK: Max volume (system-wide)

    static var maxVolumeKey: String { Household.key("maxVolume") }
    /// 100 means no limit.
    static let defaultMaxVolume = 100

    static var maxVolume: Int {
        let v = defaults.object(forKey: maxVolumeKey) as? Int ?? defaultMaxVolume
        return min(100, max(5, v))
    }

    /// A volume the app is about to set, held to the max.
    static func limited(_ volume: Int, max cap: Int = maxVolume) -> Int {
        Swift.max(0, Swift.min(volume, cap, 100))
    }

    /// The volume to set on a speaker that just joined a group, or nil to leave it alone.
    static func cappedVolume(current: Int, cap: Int) -> Int? {
        cap > 0 && current > cap ? cap : nil
    }
}
