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
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(appearance.colorScheme)
                .task {
                    guard !AppInfo.isRunningTests else { return }
                    model.refreshOrdering()
                    model.startICloudSync()
                    await ICloudSync.shared.syncNow()   // catch changes from other devices
                    await model.connect()
                }
                .onChange(of: scenePhase) { _, phase in
                    guard !AppInfo.isRunningTests else { return }
                    switch phase {
                    case .active:
                        model.refreshOrdering()
                        Task { await ICloudSync.shared.syncNow() }   // woke up: read other devices' changes
                        if model.connection == .connected { model.startPolling() }
                    case .background:
                        model.stopPolling()
                        Task { await ICloudSync.shared.syncNow() }   // save anything not yet written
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
