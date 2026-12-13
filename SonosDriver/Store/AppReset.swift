import ActivityKit
import Foundation
import WidgetKit

/// "Reset App" (Dean, 2.37): returns the app to a clean install, for testing. Developer builds
/// only; the button lives under Diagnostics in Settings.
///
/// It erases what the app has saved on this device: every setting (the app's own and the store
/// shared with the widget), the Channel library, history, logs and caches. It doesn't touch the
/// iCloud copy, because erasing that would empty Dean's other devices; a reset device reads
/// iCloud again on its next launch, the same as a new install would.
///
/// Everything in memory would write itself straight back, so the app closes when it's done.
enum AppReset {
    /// The folders a fresh install starts with empty.
    static var folders: [URL] {
        let manager = FileManager.default
        var all = [URL.documentsDirectory, manager.temporaryDirectory]
        all += manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        all += manager.urls(for: .cachesDirectory, in: .userDomainMask)
        return all
    }

    /// Removes everything inside a folder and keeps the folder. Returns how many items went.
    @discardableResult
    static func empty(_ folder: URL, manager: FileManager = .default) -> Int {
        guard let items = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return 0 }
        var removed = 0
        for item in items where (try? manager.removeItem(at: item)) != nil { removed += 1 }
        return removed
    }

    /// Removes every value saved in a settings store. `domain` is the store's own name; values
    /// that iOS adds for every app (language, keyboard) aren't in it and are left alone.
    static func clear(_ defaults: UserDefaults, domain: String) {
        for key in (defaults.persistentDomain(forName: domain) ?? [:]).keys { defaults.removeObject(forKey: key) }
        defaults.removePersistentDomain(forName: domain)
        defaults.synchronize()
    }

    /// Erases everything saved on this device, then closes the app.
    @MainActor
    static func resetAndClose() async {
        // The Lock Screen controller, and the one waiting for the Turn-On Time.
        for activity in Activity<NowPlayingAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        if let bundle = Bundle.main.bundleIdentifier { clear(.standard, domain: bundle) }
        clear(AppGroup.defaults, domain: AppGroup.id)
        // The private copy from before App Groups (2.30); left in place it would be adopted again.
        if let old = AppGroup.privateCopyURL { try? FileManager.default.removeItem(at: old) }
        folders.forEach { empty($0) }
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        WidgetCenter.shared.reloadAllTimelines()
        exit(0)
    }
}
