import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var showRooms = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            Group {
                switch model.connection {
                case .searching:
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("Looking for your Sonos…").foregroundStyle(.secondary)
                    }
                case .failed(let message):
                    ContentUnavailableView {
                        Label("No Sonos found", systemImage: "hifispeaker.slash")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try Again") { Task { await model.connect() } }
                            .buttonStyle(.borderedProminent)
                    }
                case .notOnWiFi:
                    ContentUnavailableView {
                        Label("You're not on your home Wi‑Fi", systemImage: "wifi.slash")
                    } description: {
                        Text("Your Sonos speakers are only reachable on your home Wi‑Fi. This will reconnect automatically when you're back on your home Wi‑Fi.")
                    } actions: {
                        Button("Try Again") { Task { await model.connect() } }
                            .buttonStyle(.borderedProminent)
                    }
                case .localNetworkDenied:
                    ContentUnavailableView {
                        Label("Local Network is off", systemImage: "lock.shield")
                    } description: {
                        Text("iPhone is blocking SonosDriver from finding your speakers. In Settings, turn on Local Network for SonosDriver, then come back.")
                    } actions: {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Try Again") { Task { await model.connect() } }
                    }
                case .connected:
                    // HomeView draws the room name itself, as a big tappable header that opens Rooms.
                    HomeView(showRooms: $showRooms)
                }
            }
            .navigationTitle(model.connection == .connected ? "" : "Sonos")
            .navigationBarTitleDisplayMode(model.connection == .connected ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showRooms = true } label: {
                        Label("Rooms", systemImage: "hifispeaker.2")
                    }
                    .disabled(model.connection != .connected)
                }
                // Sonos first, then Settings (Dean, 0.79); Search and + follow from HomeView.
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { model.openSonosApp() } label: { SonosAppGlyph() }
                        .accessibilityLabel("Open Sonos App")
                    Button { showSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .sheet(isPresented: $showRooms) { RoomsView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .alert("TuneIn Pro needs attention", isPresented: $model.showTuneInReauthorize) {
            Button("Open Sonos App") { model.openSonosApp() }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Your TuneIn (New) account on Sonos needs to be reauthorized, so this channel is playing through free TuneIn, with ads. In the Sonos app, play any TuneIn station and tap Reauthorize when it asks. After that, TuneIn channels here play through your Pro account.")
        }
        .alert("This Channel Won't Play", isPresented: Binding(
            get: { model.unplayable != nil },
            set: { if !$0 { model.unplayable = nil } }
        ), presenting: model.unplayable) { listen in
            Button("Open Sonos App") { model.openSonosApp() }
            Button("Remove From SonosDriver", role: .destructive) { model.remove(listen) }
            Button("Keep It", role: .cancel) {}
        } message: { listen in
            if listen.isArtist {
                Text("Sonos won't play the artist “\(listen.title)” directly from here.\n\nIn the Sonos app, open the artist, add their Top Songs playlist to Sonos Favorites, then use + › Add New From Sonos Favorites. You can remove the artist here.")
            } else if listen.isDiscontinued {
                Text("“\(listen.title)” is from \(listen.service.replacingOccurrences(of: " (discontinued)", with: "")), which has shut down, so it can't play anymore.\n\nYou can remove it here.")
            } else {
                Text("\(listen.service) wouldn't play “\(listen.title)”. It may have been removed or made private, or it may belong to a different account linked to your Sonos.\n\nIf it doesn't play in the Sonos app either, it's gone and you can remove it here.")
            }
        }
        .alert(Text(model.signInNeeded.map { "\($0.service) needs you to sign in again" } ?? ""), isPresented: Binding(
            get: { model.signInNeeded != nil },
            set: { if !$0 { model.signInNeeded = nil } }
        ), presenting: model.signInNeeded) { _ in
            Button("Open Sonos App") { model.openSonosApp() }
            Button("Cancel", role: .cancel) {}
        } message: { listen in
            Text("Sonos couldn't play “\(listen.title)” because your \(listen.service) sign‑in on Sonos has expired.\n\nIn the Sonos app, play anything from \(listen.service) and sign in when it asks. Then try again here.")
        }
        .alert("Sonos", isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.lastError ?? "")
        }
    }
}
