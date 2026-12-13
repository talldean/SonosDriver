import UIKit

/// What the widgets show in the widget gallery, where iOS won't wait for the speakers (2.45;
/// Dean: the previews were a gray box with no controls).
///
/// The real thing when there is one: the last state a widget on this device showed, with the
/// app's own suggestions. Otherwise a made-up sample, so every size previews with a cover, a
/// title, its controls, volume and suggestions.
enum WidgetSample {
    static let host = "sample"   // not a speaker; it only makes the controls draw

    static let channels = ["Morning Coffee", "Deep Focus", "Classic Rock Radio", "Soul Jazz", "Dinner Party", "Road Trip",
                           "Chill Mix", "News Hour", "Blues Radio", "Indie Mix", "Solo Piano", "Country Radio",
                           "90s Hits", "Reggae Radio", "Ambient", "Latin Mix"]

    /// - room: the room a widget is pinned to, if any.
    static func state(room: String? = nil, suggestions saved: [WidgetSuggestion] = WidgetSuggestions.load()) -> WidgetNowPlaying {
        var np = lastShown(room: room) ?? made()
        // A small widget's saved state has no suggestions; the big previews still want a full set.
        if np.suggestions.count < WidgetSuggestions.wideCount {
            let have = Set(np.suggestions.map(\.uri))
            let names: [(uri: String, title: String)] = saved.isEmpty
                ? channels.enumerated().map { ("sample:\($0.offset)", $0.element) }
                : saved.map { ($0.uri, $0.title) }
            for (index, name) in names.enumerated() where np.suggestions.count < WidgetSuggestions.wideCount && !have.contains(name.uri) {
                np.suggestions.append(WidgetSuggestionTile(uri: name.uri, title: name.title, image: cover(index: index, side: 140)))
            }
        }
        return np
    }

    /// The last thing a widget really showed here, if any widget has run.
    static func lastShown(room: String?) -> WidgetNowPlaying? {
        guard let host = WidgetCache.host(forRoom: room) ?? WidgetCache.host(forRoom: nil),
              let shown = WidgetCache.load(host: host)?.0, !shown.title.isEmpty else { return nil }
        return shown
    }

    /// A made-up playlist, playing, with every control showing.
    static func made() -> WidgetNowPlaying {
        var np = WidgetNowPlaying(host: host, room: "Living Room", title: "Quiet Morning", subtitle: "Morning Coffee",
                                  isPlaying: true, isQueue: true, playMode: "NORMAL", volume: 30, isMuted: false,
                                  artwork: cover(index: 0, side: 360))
        np.canSkipForward = true
        return np
    }

    /// A plain colored cover with a music note, a different color for each index.
    static func cover(index: Int, side: CGFloat) -> UIImage {
        let hue = CGFloat((index * 47) % 360) / 360
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(hue: hue, saturation: 0.55, brightness: 0.75, alpha: 1).cgColor,
                          UIColor(hue: hue, saturation: 0.75, brightness: 0.35, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
            }
            let symbol = UIImage(systemName: "music.note",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .semibold))?
                .withTintColor(UIColor.white.withAlphaComponent(0.85), renderingMode: .alwaysOriginal)
            if let symbol {
                symbol.draw(at: CGPoint(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2))
            }
        }
    }
}
