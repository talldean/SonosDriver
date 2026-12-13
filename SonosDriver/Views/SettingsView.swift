import MessageUI
import SwiftUI
import UniformTypeIdentifiers

/// Sections Settings can open straight to (from the home screen's "hidden" line).
struct SettingsFocus: Equatable {
    var sources = false
    var genres = false
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    /// Opens with these sections unfolded and scrolled into view.
    var focus: SettingsFocus?

    init(focus: SettingsFocus? = nil) { self.focus = focus }
    // Sections that fold shut (Dean, 1.40). Start folded; remembered between visits.
    @State private var reportingProblem = false
    @State private var noMail = false
    @State private var shareFile: URL?
    /// The last report link handed to iOS, shown in Diagnostics (to see why a wrong app opened).
    @State private var lastReportLink = ""
    @AppStorage("settingsOpen.speakers") private var speakersOpen = false
    @AppStorage("settingsOpen.sources") private var sourcesOpen = false
    @AppStorage("settingsOpen.genres") private var genresOpen = false
    @AppStorage("settingsOpen.diagnostics") private var diagnosticsOpen = false
    @AppStorage("settingsOpen.volume") private var volumeOpen = false
    @AppStorage("settingsOpen.privacy") private var privacyOpen = false
    @AppStorage("settingsOpen.developer") private var developerOpen = false
    @AppStorage("settingsOpen.notifications") private var notificationsOpen = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage(LockScreenWake.onKey) private var lockScreenWakeOn = false
    @AppStorage(LockScreenWake.minutesKey) private var lockScreenWakeMinutes = LockScreenWake.defaultMinutes
    @State private var confirmReload = false
    @State private var confirmSonosReload = false
    @State private var confirmClearHistory = false
    @State private var confirmResetApp = false
    @State private var reloading = false
    @State private var reloadResult: String?

    @State private var copiedDiagnostics = false
    @AppStorage(GroupPresets.maxJoinVolumeKey, store: AppGroup.defaults) private var maxJoinVolume = GroupPresets.defaultMaxJoinVolume
    @AppStorage(GroupPresets.maxVolumeKey, store: AppGroup.defaults) private var maxVolume = GroupPresets.defaultMaxVolume
    @ObservedObject private var sync = ICloudSync.shared

    /// Everything in the Diagnostics section as plain text, to paste into a chat.
    private var diagnosticsText: String {
        var parts = ["SonosDriver diagnostics", "Build: \(AppInfo.build)"]
        parts.append("Sonos System ID: \(Household.current.isEmpty ? "not seen yet" : Household.current)"
                     + (Household.known.count > 1 ? " (\(Household.isPrimary ? "first" : "another") of \(Household.known.count) this phone has met)" : ""))
        parts.append("Start-up room: \(model.startRoomNote)")
        parts.append("Sonos services: \(AddedServices.diagnostics)")
        parts.append(ICloudSync.shared.diagnostics)
        if !SonosController.lastSkippedFavorites.isEmpty {
            parts.append("Sonos Favorites import notes:\n" + SonosController.lastSkippedFavorites.joined(separator: "\n\n"))
        }
        if !model.lastPlayFailure.isEmpty { parts.append("Last failed play:\n" + model.lastPlayFailure) }
        if !model.lastErrorDetail.isEmpty { parts.append("Last error:\n" + model.lastErrorDetail) }
        let playing = model.nowPlaying.raw.map { "\($0.0): \($0.1.isEmpty ? "—" : $0.1)" }
        if !playing.isEmpty { parts.append("Now playing:\n" + playing.joined(separator: "\n")) }
        let log = model.playLog.recentLines(10)
        if !log.isEmpty { parts.append("Listening log (last \(log.count), newest first):\n" + log.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// A 5–100 slider in steps of 5, with the number above it; 100 (or the old 0) reads "No limit".
    private func volumeSlider(_ title: String, value: Binding<Int>, limit: Int = 100,
                              onChange: @escaping (Int) -> Void) -> some View {
        let shown = value.wrappedValue == 0 ? 100 : value.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(title, value: shown >= 100 ? "No limit" : "\(shown)")
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: Binding(
                    get: { Double(min(shown, limit)) },
                    set: { let v = min(Int($0.rounded()), limit); value.wrappedValue = v; onChange(v) }
                ), in: 5...100, step: 5)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
        }
    }

    private func reportProblem() {
        let details = ProblemReport.details(model: model, diagnostics: diagnosticsText)
        if MFMailComposeViewController.canSendMail() { reportingProblem = true; return }
        guard let link = ProblemReport.mailtoURL(details: details) else { shareOrGiveUp(details); return }
        lastReportLink = link.absoluteString
        UIApplication.shared.open(link) { opened in
            if !opened { shareOrGiveUp(details) }
        }
    }

    /// No mail app took it: offer the diagnostics file in the Share sheet. The alert shows only
    /// if even that can't be made.
    private func shareOrGiveUp(_ details: String) {
        if let file = ProblemReport.file(details: details) { shareFile = file } else { noMail = true }
    }

    /// A section header that folds its section open and shut, with a turning chevron.
    private func foldHeader(_ title: String, isOpen: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isOpen.wrappedValue.toggle() }
        } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen.wrappedValue ? "Folds this section shut" : "Opens this section")
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Section {
                    if speakersOpen {
                        ForEach(model.allPlayers) { player in
                            LabeledContent(player.name, value: player.host)
                        }
                    }
                } header: {
                    foldHeader("Speakers", isOpen: $speakersOpen)
                }

                Section {
                    if sourcesOpen {
                        let counts = model.library.channelsBySource
                        ForEach(model.library.allSources(), id: \.self) { service in
                            Toggle(isOn: Binding(
                                get: { model.isSourceEnabled(service) },
                                set: { model.setSource(service, enabled: $0) }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(service)
                                    let n = counts[service] ?? 0
                                    Text(n == 1 ? "1 channel" : "\(n) channels")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    foldHeader("Sources", isOpen: $sourcesOpen).id("sources")
                } footer: {
                    if sourcesOpen { Text("Turning off a Source hides it everywhere until you turn it back on here.") }
                }

                Section {
                    if genresOpen {
                        let counts = model.library.channelsByGenre
                        ForEach(model.library.allGenres()) { genre in
                            Toggle(isOn: Binding(
                                get: { model.isGenreEnabled(genre) },
                                set: { model.setGenre(genre, enabled: $0) }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(genre.rawValue)
                                    let n = counts[genre] ?? 0
                                    Text(n == 1 ? "1 channel" : "\(n) channels")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    foldHeader("Genres", isOpen: $genresOpen).id("genres")
                } footer: {
                    if genresOpen { Text("Turning off a Genre hides it everywhere until you turn it back on here.") }
                }

                Section {
                    if volumeOpen {
                        volumeSlider("Max volume for this app", value: $maxVolume) { new in
                            // The join cap can never be above the max.
                            let join = maxJoinVolume == 0 ? 100 : maxJoinVolume
                            if join > new { maxJoinVolume = new }
                        }
                        volumeSlider("Max volume when joining a group", value: $maxJoinVolume, limit: maxVolume) { _ in }
                    }
                } header: {
                    foldHeader("Volume Limits", isOpen: $volumeOpen)
                }
                .onChange(of: maxVolume) { ICloudSync.shared.requestSync() }
                .onChange(of: maxJoinVolume) { ICloudSync.shared.requestSync() }

                // Lock Screen Turn-On Time (Dean, 2.36). iOS 26 and later can start the controller at a set time.
                if #available(iOS 26.0, *) {
                    Section {
                        if notificationsOpen {
                            Toggle("Lock Screen Turn-On Time", isOn: $lockScreenWakeOn)
                            if lockScreenWakeOn {
                                // Quarter hours only (Dean, 2.50): :00, :15, :30, :45.
                                // A plain list of the day's quarter hours. (2.50 wrapped the UIKit time
                                // picker for this, and it came out with no size: the row was empty.)
                                Picker("Time", selection: Binding(
                                    get: { LockScreenWake.onTheQuarter(lockScreenWakeMinutes) },
                                    set: { lockScreenWakeMinutes = $0 }
                                )) {
                                    ForEach(LockScreenWake.choices, id: \.self) { minutes in
                                        Text(LockScreenWake.label(forMinutes: minutes)).tag(minutes)
                                    }
                                }
                                .pickerStyle(.menu)
                            }
                        }
                    } header: {
                        // Was "Lock Screen" until 2.62; folds since 2.63 (Dean).
                        foldHeader("Notifications", isOpen: $notificationsOpen)
                    } footer: {
                        if notificationsOpen {
                            Text("Every day, put the controller on the lock screen at this time, even if music isn't playing.  If you don't use the app for a day or more, this is skipped.")
                        }
                    }
                    .onChange(of: lockScreenWakeOn) { Task { await model.syncLockScreenWake() } }
                    .onChange(of: lockScreenWakeMinutes) { Task { await model.syncLockScreenWake() } }
                }

                // Privacy and Data (Dean, 2.56), one fold holding two groups. On top, what used to
                // be the iCloud section (2.57), moved in here in 2.61; below it, the Clear buttons
                // (near the bottom since 1.41).
                Section {
                    if privacyOpen {
                        Toggle(Messages.text(.syncToggle), isOn: $sync.isOn)
                        if sync.isOn && !sync.status.isEmpty {
                            Text(sync.status).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    foldHeader("Privacy and Data", isOpen: $privacyOpen)
                } footer: {
                    if privacyOpen {
                        Text(Messages.text(.syncFooter))
                    }
                }
                if privacyOpen {
                    Section {
                        Button("Clear Sonos Favorites and Reload") {
                            confirmSonosReload = true
                        }
                        .disabled(reloading || model.connection != .connected)
                        Button("Clear All Favorites and Reload") {
                            confirmReload = true
                        }
                        .disabled(reloading || model.connection != .connected)
                        Button("Clear All History and Logs") {
                            confirmClearHistory = true
                        }
                        .disabled(reloading)
                    } footer: {
                        // Dean's line (2.60): only with iCloud sync on and another device in the sync file.
                        if sync.reachesOtherDevices {
                            Text(Messages.text(.syncClearNote))
                        }
                    }
                }

                // Report a Problem, just above Diagnostics (Dean, 1.53). Apple Mail if it's set up,
                // else the default mail app through a mailto link, else the Share sheet (1.54).
                Section {
                    Button(Messages.text(.reportProblem), systemImage: "envelope") { reportProblem() }
                        .accentRowButton()
                } header: {
                    // A line between the settings above and the Report a Problem and Diagnostics
                    // part below (Dean, 2.65). Drawn as this section's header, so it adds no row.
                    Rectangle()
                        .fill(Color(.separator))
                        .frame(height: 1)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 10)
                        .listRowInsets(EdgeInsets())
                        .accessibilityHidden(true)
                }
                .sheet(isPresented: $reportingProblem) {
                    ReportProblemMail(details: ProblemReport.details(model: model, diagnostics: diagnosticsText))
                        .ignoresSafeArea()
                }
                .sheet(isPresented: Binding(get: { shareFile != nil }, set: { if !$0 { shareFile = nil } })) {
                    if let shareFile { ShareSheet(items: [shareFile]) }
                }
                .alert(Messages.text(.reportNoMailTitle), isPresented: $noMail) {
                    Button(Messages.text(.ok), role: .cancel) {}
                } message: {
                    Text(Messages.text(.reportNoMailBody))
                }

                Section {
                    if diagnosticsOpen {
                        HStack {
                            Button {
                                UIPasteboard.general.string = diagnosticsText
                                copiedDiagnostics = true
                            } label: {
                                Label(copiedDiagnostics ? "Copied" : "Copy Diagnostics", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            Spacer()
                            ShareLink(item: diagnosticsText) { Label("Share", systemImage: "square.and.arrow.up") }
                                .buttonStyle(.borderless)
                        }
                        LabeledContent("Build", value: AppInfo.build)
                        // Which room the app picked when it opened, and why (2.50).
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start-up room").font(.caption).foregroundStyle(.secondary)
                            Text(model.startRoomNote).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        // What iCloud sync last did (2.54), to tell "nothing in iCloud" from "couldn't reach it".
                        VStack(alignment: .leading, spacing: 2) {
                            Text("iCloud").font(.caption).foregroundStyle(.secondary)
                            Text(sync.diagnostics).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        // Which Sonos system the phone is on (2.05). Long, so it gets its own lines.
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sonos System ID").font(.caption).foregroundStyle(.secondary)
                            Text(Household.current.isEmpty ? "Not seen yet" : Household.current)
                                .font(.caption.monospaced()).textSelection(.enabled)
                        }
                        // What the speakers say this system has (2.84), to check before TuneIn is hidden on it.
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sonos services").font(.caption).foregroundStyle(.secondary)
                            Text(AddedServices.diagnostics).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        if !lastReportLink.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Last report link").font(.caption).foregroundStyle(.secondary)
                                Text(String(lastReportLink.prefix(160))).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        if !model.playLog.entries.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Listening log, last 10").font(.caption).foregroundStyle(.secondary)
                                Text(model.playLog.recentLines(10).joined(separator: "\n"))
                                    .font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        if !model.lastErrorDetail.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Last error").font(.caption).foregroundStyle(.secondary)
                                Text(model.lastErrorDetail).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        if !SonosController.lastSkippedFavorites.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Sonos Favorites import notes").font(.caption).foregroundStyle(.secondary)
                                Text(SonosController.lastSkippedFavorites.joined(separator: "\n\n"))
                                    .font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        if !model.lastPlayFailure.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Last failed play").font(.caption).foregroundStyle(.secondary)
                                Text(model.lastPlayFailure).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        ForEach(Array(model.nowPlaying.raw.enumerated()), id: \.offset) { _, field in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(field.0).font(.caption).foregroundStyle(.secondary)
                                Text(field.1.isEmpty ? "—" : field.1).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                } header: {
                    foldHeader("Diagnostics", isOpen: $diagnosticsOpen)
                }

                #if DEBUG   // developer builds only, like Preview Error Screens (Dean, 2.37)
                // Its own fold, "Developer Builds" (Dean, 2.67). The title says what the old
                // "Developer builds only." footer said.
                Section {
                    if developerOpen {
                        // Moved here from Diagnostics in 2.68 (Dean). deploy.sh builds Debug;
                        // TestFlight and the App Store never see this section.
                        Menu {
                            ForEach(AppModel.ErrorPreview.allCases) { kind in
                                Button(kind.rawValue) {
                                    dismiss()
                                    // After Settings closes, so the screen or alert shows on top.
                                    Task {
                                        try? await Task.sleep(for: .milliseconds(600))
                                        model.preview(kind)
                                    }
                                }
                            }
                        } label: {
                            Label("Preview Error Screens", systemImage: "exclamationmark.bubble")
                        }
                        .accentRowButton()
                        // The listening log's count (1.95), moved here with its exports in 2.70 (Dean).
                        LabeledContent("Listening Log", value: "\(model.playLog.entries.count) plays")
                        // The two log exports, moved here from Diagnostics in 2.69 (Dean).
                        ShareLink(item: PlayLogFile(log: model.playLog), preview: SharePreview("Sonos Driver Listening Log")) {
                            Label("Export Listening Log", systemImage: "square.and.arrow.up")
                        }
                        .accentRowButton()
                        ShareLink(item: WeatherLogFile(log: model.weatherLog), preview: SharePreview("Sonos Driver Weather Log")) {
                            Label("Export Weather Log", systemImage: "cloud.sun")
                        }
                        .accentRowButton()
                        Button("Reset App", role: .destructive) { confirmResetApp = true }
                    }
                } header: {
                    foldHeader("Developer Builds", isOpen: $developerOpen)
                }
                #endif
            }
            .task {
                // Came from the home screen's "hidden" line: open those sections and show them.
                guard let focus else { return }
                if focus.sources { sourcesOpen = true }
                if focus.genres { genresOpen = true }
                try? await Task.sleep(for: .milliseconds(350))   // after the sheet has slid up
                withAnimation { proxy.scrollTo(focus.sources ? "sources" : "genres", anchor: .top) }
            }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .alert("Clear All Favorites?", isPresented: $confirmReload) {
            Button("Clear and Reload", role: .destructive) { reload(keepAppAdded: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all of your favorite channels, then reloads fresh from Sonos Favorites.\n\nGenres that you set or were improved after loading will be lost.\n\nFavorites you added directly in SonosDriver will be lost.\n\nYour play history will be kept.")
        }
        .alert("Clear Sonos Favorites?", isPresented: $confirmSonosReload) {
            Button("Clear and Reload", role: .destructive) { reload(keepAppAdded: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all favorite channels that came from Sonos Favorites, then reloads fresh from Sonos Favorites.\n\nGenres that you set or were improved after loading will be lost.\n\nFavorites that you added directly in SonosDriver will be kept.\n\nYour play history will be kept.")
        }
        .alert("Clear All History and Logs?", isPresented: $confirmClearHistory) {
            Button("Clear", role: .destructive) {
                model.clearHistoryAndLogs()
                reloadResult = "History and logs cleared."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears Recent and all play counts.\n\nThat data is used to put things you listen to more closer to the top, so Suggestions may get worse, and Genres will return to a default order.\n\nIt also erases the listening log and the weather log.\n\nThis applies to every Sonos system this phone has used.\n\nYour favorite channels and their genres will be kept.")
        }
        .alert("Reset App?", isPresented: $confirmResetApp) {
            Button("Reset App", role: .destructive) { Task { await AppReset.resetAndClose() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This erases everything Sonos Driver has saved on this device, as if it had just been installed: favorite channels, history, logs, presets and every setting.\n\nYour iCloud copy isn't touched. If iCloud is available, the app reads it again the next time it opens.\n\nThe app will close. Open it again to start fresh.")
        }
        .alert("Favorites", isPresented: Binding(
            get: { reloadResult != nil },
            set: { if !$0 { reloadResult = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(reloadResult ?? "")
        }
        .preferredColorScheme(appearance.colorScheme)
    }

    private func reload(keepAppAdded: Bool) {
        reloading = true
        Task {
            let count = keepAppAdded ? await model.clearSonosFavoritesAndReload()
                                     : await model.clearFavoritesAndReload()
            reloading = false
            let note = model.favoritesAwaitingGenre > 0 ? "\n\n" + AppModel.ImportResult.genreImprovesNote : ""
            reloadResult = count.map { "Reloaded from Sonos Favorites. You now have \($0) favorite channels." + note }
                ?? "Couldn't read Sonos Favorites, so nothing was changed."
        }
    }
}

extension View {
    /// The app's look for a button that is a row in a list: all accent color (orange), icon and
    /// words alike, gray when it can't be used. A list row with an icon otherwise colors only
    /// the icon. Put it before `.disabled`. Destructive rows stay red and don't use this.
    func accentRowButton() -> some View { modifier(AccentRowButton()) }
}

private struct AccentRowButton: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
    }
}
