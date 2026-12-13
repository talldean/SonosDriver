import Foundation

/// A Channel the app suggests, handed to the Large and Extra Large widgets (2.29). The app works
/// the list out (it has the library, the play history, the filters and the hidden sources and
/// genres) and leaves it in the store the two share. That store is only really shared once both
/// carry the App Group entitlement (paid developer account); until then the widget finds nothing
/// here and shows the other rooms instead.
struct WidgetSuggestion: Codable, Identifiable, Equatable {
    var uri: String
    var title: String
    var service: String
    var art: URL?
    var id: String { uri }
}

enum WidgetSuggestions {
    /// How many the Large and Extra Large widgets show: one row of four.
    static let count = 4
    /// The wide Extra Large widget (2.44) shows that row plus three more rows of four.
    static let moreCount = 12
    /// How many the app hands over, enough for the widest widget.
    static let wideCount = count + moreCount

    /// Each Sonos system has its own list (see Household).
    static var key: String { Household.key("widgetSuggestions") }

    /// Saves the list. True when it differs from what was there, so the widget is only
    /// reloaded for a real change.
    @discardableResult
    static func save(_ list: [WidgetSuggestion], to defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard list != load(from: defaults) else { return false }
        defaults.set(try? JSONEncoder().encode(list), forKey: key)
        return true
    }

    static func load(from defaults: UserDefaults = AppGroup.defaults) -> [WidgetSuggestion] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([WidgetSuggestion].self, from: data)) ?? []
    }
}
