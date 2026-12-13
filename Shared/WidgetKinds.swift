import WidgetKit

/// The Home Screen widgets, by the names WidgetKit knows them by.
enum WidgetKinds {
    /// Small, Medium, Large and Extra Large.
    static let nowPlaying = "NowPlayingWidget"
    /// Extra Large only: the Large layout on the left, more suggestions on the right (2.44).
    static let nowPlayingWide = "NowPlayingWideWidget"

    /// Asks iOS to redraw every Now Playing widget.
    static func reloadNowPlaying() {
        WidgetCenter.shared.reloadTimelines(ofKind: nowPlaying)
        WidgetCenter.shared.reloadTimelines(ofKind: nowPlayingWide)
    }
}
