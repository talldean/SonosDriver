import BackgroundTasks
import SwiftUI

@main
struct SonosDriverApp: App {
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearance") private var appearance = Appearance.system

    init() {
        // Lock Screen / Dynamic Island buttons run here, in the app.
        PlaybackActionHandler.perform = { action in await AppModel.shared.handle(action) }
        PlaybackActionHandler.playChannel = { uri in await AppModel.shared.playSuggestion(uri: uri) }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(appearance.colorScheme)
                // The moon on the widget and the Lock Screen opens the sleep timer choices.
                .onOpenURL { url in if SleepLink.opensSleepChoices(url) { model.showSleepOptions = true } }
                .task {
                    guard !AppInfo.isRunningTests else { return }
                    model.refreshOrdering()
                    await model.connect()
                }
                .onChange(of: scenePhase) { _, phase in
                    guard !AppInfo.isRunningTests else { return }
                    switch phase {
                    case .active:
                        model.refreshOrdering()
                        if model.connection == .connected { model.startPolling() }
                    case .background:
                        model.stopPolling()
                        model.syncWidgetSuggestions()
                        Self.scheduleBackgroundRefresh()
                    default:
                        break
                    }
                }
        }
        // iOS decides when (often every 15 minutes to a few hours, based on how much you use the app).
        .backgroundTask(.appRefresh(Self.refreshTaskID)) {
            await Self.scheduleBackgroundRefresh()
            await AppModel.shared.backgroundRefresh()
        }
    }

    static let refreshTaskID = "com.talldean.SonosDriver.refresh"

    /// Asks iOS for background time to refresh the Lock Screen controls.
    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
