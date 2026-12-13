import UIKit

/// What the widgets show in the widget gallery, where iOS won't wait for the speakers (2.45;
/// Dean: the previews were a gray box with no controls).
///
/// The real thing when it fills the widget: the last state a widget on this device showed, with
/// the app's own suggestions. Otherwise a made-up sample, so every size previews with a cover,
/// a title, its controls, volume and suggestions.
enum WidgetSample {
    static let host = "sample"   // not a speaker; it only makes the controls draw

    static let channels = ["Morning Coffee", "Deep Focus", "Classic Rock Radio", "Soul Jazz", "Dinner Party", "Road Trip",
                           "Chill Mix", "News Hour", "Blues Radio", "Indie Mix", "Solo Piano", "Country Radio",
                           "90s Hits", "Reggae Radio", "Ambient", "Latin Mix"]

    /// Four more, for the wide widget's Similar Listens row.
    static let similarChannels = ["Jazz Radio", "Late Night Jazz", "Bossa Nova", "Piano Bar"]

    /// - room: the room a widget is pinned to, if any.
    /// - needs: how many suggestions the widget being previewed has room for (0 for Small and
    ///   Medium, 4 for Large and Extra Large, 16 for the wide Extra Large).
    ///
    /// Real data only when it fills the widget (Dean, 2.48): a widget has shown something here
    /// and there are at least `needs` suggestions. Otherwise the whole preview is the sample,
    /// never a mix, so a preview is never sparse.
    static func state(room: String? = nil, needs: Int = WidgetSuggestions.wideCount,
                      suggestions saved: [WidgetSuggestion] = WidgetSuggestions.load()) -> WidgetNowPlaying {
        guard var np = lastShown(room: room) else { return made() }
        // A small widget's saved state has no suggestions; the app's list fills in.
        let have = Set(np.suggestions.map(\.uri))
        for pick in saved where np.suggestions.count < WidgetSuggestions.wideCount && !have.contains(pick.uri) {
            np.suggestions.append(WidgetSuggestionTile(uri: pick.uri, title: pick.title, image: nil))   // drawn as initials
        }
        return np.suggestions.count >= needs ? np : made()
    }

    /// The last thing a widget really showed here, if any widget has run.
    static func lastShown(room: String?) -> WidgetNowPlaying? {
        guard let host = WidgetCache.host(forRoom: room) ?? WidgetCache.host(forRoom: nil),
              let shown = WidgetCache.load(host: host)?.0, !shown.title.isEmpty else { return nil }
        return shown
    }

    /// A made-up playlist, playing, with every control showing and every suggestion slot filled.
    static func made() -> WidgetNowPlaying {
        var np = WidgetNowPlaying(host: host, room: "Living Room", title: "Quiet Morning", subtitle: "Morning Coffee",
                                  isPlaying: true, isQueue: true, playMode: "NORMAL", volume: 30, isMuted: false,
                                  artwork: cover(index: 0, side: 360))
        np.canSkipForward = true
        np.suggestions = channels.enumerated().map {
            WidgetSuggestionTile(uri: "sample:\($0.offset)", title: $0.element, image: cover(index: $0.offset, side: 140))
        }
        np.similar = similarChannels.enumerated().map {
            WidgetSuggestionTile(uri: "sample:similar:\($0.offset)", title: $0.element, image: cover(index: $0.offset + 20, side: 140))
        }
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
