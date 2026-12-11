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
                .task { await model.connect() }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        if model.connection == .connected { model.startPolling() }
                    case .background:
                        model.stopPolling()
                    default:
                        break
                    }
                }
        }
    }
}
