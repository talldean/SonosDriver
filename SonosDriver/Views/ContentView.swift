import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var sync = ICloudSync.shared
    @State private var showRooms = false
    @State private var showSettings = false
    @State private var showAlarms = false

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
                        Label(Messages.text(.noSonosTitle), systemImage: "hifispeaker.slash")
                    } description: {
                        Text(message)
                    } actions: {
                        Button(Messages.text(.tryAgain)) { Task { await model.connect() } }
                            .buttonStyle(.borderedProminent)
                    }
                case .notOnWiFi:
                    ContentUnavailableView {
                        Label(Messages.text(.wifiTitle), systemImage: "wifi.slash")
                    } description: {
                        Text(Messages.text(.wifiBody))
                    } actions: {
                        Button(Messages.text(.tryAgain)) { Task { await model.connect() } }
                            .buttonStyle(.borderedProminent)
                    }
                case .localNetworkDenied:
                    ContentUnavailableView {
                        Label(Messages.text(.localNetworkTitle), systemImage: "lock.shield")
                    } description: {
                        Text(Messages.text(.localNetworkBody))
                    } actions: {
                        Button(Messages.text(.openSettings)) {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(.borderedProminent)
                        Button(Messages.text(.tryAgain)) { Task { await model.connect() } }
                    }
                case .connected:
                    // HomeView draws the room name itself, as a big tappable header that opens Rooms.
                    HomeView(showRooms: $showRooms)
                }
            }
            // First launch with data already in iCloud: say it's on its way, at the very top of
            // the app, under the buttons (Dean, 2.55; it was in the player card in 2.54).
            .safeAreaInset(edge: .top, spacing: 0) {
                if sync.isLoadingFromICloud {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(Messages.text(.syncLoading))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                    .background(.bar)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: sync.isLoadingFromICloud)
            .navigationTitle(model.connection == .connected ? "" : "Sonos")
            .navigationBarTitleDisplayMode(model.connection == .connected ? .inline : .large)
            .toolbar {
                // Three groups (Dean, 2.22): Speaker and Sonos on the left, then Alarms and Settings,
                // then Search and Add (those two, and the gap before them, come from HomeView).
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { showRooms = true } label: {
                        Label("Rooms", systemImage: "hifispeaker.2")
                    }
                    .disabled(model.connection != .connected)
                    Button { model.openSonosApp() } label: { SonosAppGlyph() }
                        .accessibilityLabel("Open Sonos App")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showAlarms = true } label: {
                        Label("Alarms", systemImage: "alarm")
                    }
                    .disabled(model.connection != .connected)
                    Button { showSettings = true } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .sheet(isPresented: $showRooms) { RoomsView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showAlarms) { AlarmsView() }
        .alert(Messages.text(.tuneInTitle), isPresented: $model.showTuneInReauthorize) {
            Button(Messages.text(.openSonosApp)) { model.openSonosApp() }
            Button(Messages.text(.notNow), role: .cancel) {}
        } message: {
            Text(Messages.text(.tuneInBody))
        }
        .alert(Messages.text(.wontPlayTitle), isPresented: Binding(
            get: { model.unplayable != nil },
            set: { if !$0 { model.unplayable = nil } }
        ), presenting: model.unplayable) { listen in
            Button(Messages.text(.openSonosApp)) { model.openSonosApp() }
            Button(Messages.text(.remove), role: .destructive) { model.remove(listen) }
            Button(Messages.text(.keep), role: .cancel) {}
        } message: { listen in
            if listen.isArtist {
                Text(Messages.text(.wontPlayArtist, channel: listen.title))
            } else if listen.isDiscontinued {
                Text(Messages.text(.wontPlayShutDown, channel: listen.title, service: listen.service.replacingOccurrences(of: " (discontinued)", with: "")))
            } else {
                Text(Messages.text(.wontPlayOther, channel: listen.title, service: listen.service))
            }
        }
        .alert(Messages.text(.wontPlayTitle), isPresented: Binding(
            get: { model.spotifyRefused != nil },
            set: { if !$0 { model.spotifyRefused = nil } }
        ), presenting: model.spotifyRefused) { _ in
            Button(Messages.text(.hideSpotify)) { model.hideSpotify() }
            Button(Messages.text(.clearSpotifyFavorites), role: .destructive) { model.clearSpotifyChannels() }
            Button(Messages.text(.keep), role: .cancel) {}
        } message: { listen in
            Text(Messages.text(.wontPlaySpotifyFree, channel: listen.title))
        }
        .alert(Text(model.signInNeeded.map { Messages.text(.signInTitle, service: $0.service) } ?? ""), isPresented: Binding(
            get: { model.signInNeeded != nil },
            set: { if !$0 { model.signInNeeded = nil } }
        ), presenting: model.signInNeeded) { _ in
            Button(Messages.text(.openSonosApp)) { model.openSonosApp() }
            Button(Messages.text(.cancel), role: .cancel) {}
        } message: { listen in
            Text(Messages.text(.signInBody, channel: listen.title, service: listen.service))
        }
        .alert(Messages.text(.alertTitle), isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button(Messages.text(.ok), role: .cancel) {}
        } message: {
            Text(model.lastError ?? "")
        }
        // iCloud storage is full (Dean, 2.35): shown at most once a day while it stays full.
        .alert(Messages.text(.syncFullTitle), isPresented: $sync.showFullWarning) {
            Button(Messages.text(.ok), role: .cancel) {}
        } message: {
            Text(Messages.text(.syncFullBody))
        }
    }
}
