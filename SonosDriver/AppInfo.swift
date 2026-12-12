import Foundation

/// Shown in Settings › Diagnostics so Dean can confirm which build is running.
enum AppInfo {
    /// True while Xcode runs the unit tests inside the app. The app then skips its launch work
    /// (finding speakers, watching the network, polling), which can hang the test runner.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static let build = "1.73 · Dec 12 · Speaker switches flip at once"
}
