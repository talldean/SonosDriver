import Foundation

/// Which group the Home Screen widget shows. It can't read the app's data (no App Group), so it
/// remembers its own last choice and stays on it, even when paused, unless a group has just
/// started playing (usually because you started something there in the app).
enum WidgetRoomChoice {
    struct Group: Equatable {
        let id: String          // the group's coordinator speaker name
        let members: [String]
        let isPlaying: Bool
    }

    /// Returns the index of the group to show.
    /// - pinned: the room set with Edit Widget, if any.
    /// - lastShown: the group the widget showed last time.
    /// - lastPlaying: the groups that were playing last time.
    static func choose(_ groups: [Group], pinned: String?, lastShown: String?, lastPlaying: [String]) -> Int? {
        guard !groups.isEmpty else { return nil }
        func index(containing name: String?) -> Int? {
            guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            return groups.firstIndex { $0.id.localizedCaseInsensitiveCompare(name) == .orderedSame }
                ?? groups.firstIndex { $0.members.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame } }
        }
        if let i = index(containing: pinned) { return i }
        let previouslyPlaying = Set(lastPlaying)
        if let i = groups.firstIndex(where: { $0.isPlaying && !previouslyPlaying.contains($0.id) }) { return i }
        if let i = index(containing: lastShown) { return i }
        return groups.firstIndex(where: \.isPlaying) ?? 0
    }
}
