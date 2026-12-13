import Foundation

/// Shown in Settings › Diagnostics so Dean can confirm which build is running.
enum AppInfo {
    /// True while Xcode runs the unit tests inside the app. The app then skips its launch work
    /// (finding speakers, watching the network, polling), which can hang the test runner.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static let build = "2.62 · Dec 13 · iCloud in Privacy and Data, Notifications title"
}
