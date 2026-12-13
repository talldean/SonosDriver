import Foundation

/// Shown in Settings › Diagnostics so Dean can confirm which build is running.
enum AppInfo {
    /// True while Xcode runs the unit tests inside the app. The app then skips its launch work
    /// (finding speakers, watching the network, polling), which can hang the test runner.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// The version people see. It changes only on a stable release (Dean, Dec 13): a normal stable
    /// bumps the minor (3.1 → 3.2), a major stable bumps the major (3.x → 4.0). Tagged v3.1, etc.
    static let version = "3.1"

    /// What this change is, updated with every app change as "Mon D · short label".
    static let change = "Dec 13 · Filters heading, every filter row as pills"

    /// The build number: how many commits main has, set by deploy.sh and testflight.sh, so it goes
    /// up by one with every change and never resets. A plain Xcode build shows 1.
    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    /// "Version 3.1 (build 437) · Dec 13 · new version numbers", for Settings › Diagnostics.
    static var build: String { "Version \(version) (build \(buildNumber)) · \(change)" }
}
