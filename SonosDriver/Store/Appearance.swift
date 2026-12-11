import SwiftUI

/// Light/dark choice in Settings. Stored with @AppStorage("appearance").
enum Appearance: String, CaseIterable, Identifiable {
    case system = "System Default"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    /// nil lets iOS decide (follows the system setting).
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
