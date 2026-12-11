import ActivityKit
import UIKit

/// Keeps the Lock Screen / Dynamic Island Live Activity in step with what's playing.
///
/// Updates only happen while the app is running: in the foreground (every poll), or briefly
/// in the background after a Live Activity button is pressed. Without a push server, changes
/// made elsewhere (a new track, the Sonos app) show up the next time either of those happens.
@MainActor
final class LiveActivityController {
    private var activity: Activity<NowPlayingAttributes>?
    private var lastState: NowPlayingAttributes.ContentState?
    private var artwork: (url: URL, data: Data?)?

    /// Whether a Live Activity is showing, so background refreshes can skip work when it isn't.
    var isActive: Bool {
        guard let activity else { return false }
        return activity.activityState == .active || activity.activityState == .stale
    }

    init() {
        // Pick up the activity from a previous launch, and close any extras.
        let existing = Activity<NowPlayingAttributes>.activities
        activity = existing.first
        for extra in existing.dropFirst() {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// - Parameter canStart: whether a new activity may be started (only allowed in the foreground).
    func update(_ state: NowPlayingAttributes.ContentState, artURL: URL?, canStart: Bool) async {
        var state = state
        state.artwork = await thumbnail(for: artURL)

        if let current = activity, current.activityState == .active || current.activityState == .stale {
            guard state != lastState else { return }
            lastState = state
            await current.update(ActivityContent(state: state, staleDate: nil))
        } else if canStart, ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(
                attributes: NowPlayingAttributes(),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            lastState = activity == nil ? nil : state
        }
    }

    /// A small JPEG for the Live Activity, which can't load images from URLs itself.
    /// ActivityKit caps the whole state at 4 KB, so the thumbnail is dropped if it's too big.
    private func thumbnail(for url: URL?) async -> Data? {
        guard let url else { return nil }
        if let artwork, artwork.url == url { return artwork.data }
        var result: Data?
        if let data = try? await URLSession.shared.data(from: url).0, let image = UIImage(data: data) {
            let size = CGSize(width: 48, height: 48)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let jpeg = small.jpegData(compressionQuality: 0.5), jpeg.count < 2000 { result = jpeg }
        }
        artwork = (url, result)
        return result
    }
}
