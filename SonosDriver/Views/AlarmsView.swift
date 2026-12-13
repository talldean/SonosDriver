import SwiftUI

/// Alarms (2.22): every alarm on the Sonos system, including ones made in the Sonos app. The
/// speakers keep and fire them, so the phone doesn't need to be on or nearby.
struct AlarmsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SonosAlarm?
    @State private var loaded = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if model.alarms.isEmpty {
                    Text(loaded ? "No alarms yet. Tap + to wake up to a Channel." : "Asking your speakers…")
                        .foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(model.alarms) { alarm in
                            row(alarm)
                        }
                        .onDelete { offsets in
                            let doomed = offsets.map { model.alarms[$0] }
                            Task { for alarm in doomed { await run { try await model.deleteAlarm(alarm) } } }
                        }
                    } footer: {
                        Text("Alarms live on your speakers, so they go off even when this phone is off or away.")
                    }
                }
            }
            .navigationTitle("Alarms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { editing = model.newAlarm() } label: { Label("Add Alarm", systemImage: "plus") }
                        .disabled(model.allPlayers.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .sheet(item: $editing) { alarm in
                AlarmEditView(alarm: alarm)
            }
            .alert(Messages.text(.alertTitle), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(Messages.text(.ok), role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func row(_ alarm: SonosAlarm) -> some View {
        HStack(spacing: 12) {
            Button { editing = alarm } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AlarmText.time(alarm.minutesAfterMidnight))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(alarm.isOn ? Color.primary : Color.secondary)
                    Text([SonosAlarm.daysText(alarm.days), model.channelTitle(of: alarm), model.speakersText(of: alarm)]
                        .joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("On", isOn: Binding(get: { alarm.isOn }, set: { on in
                let changed: SonosAlarm = { var copy = alarm; copy.isOn = on; return copy }()
                Task { await run { try await model.saveAlarm(changed) } }
            }))
            .labelsHidden()
        }
    }

    private func load() async {
        await run { try await model.refreshAlarms() }
        loaded = true
    }

    /// Runs a change; a failure shows in plain words here (this sheet covers the main alert).
    private func run(_ work: () async throws -> Void) async {
        do { try await work() } catch { problem = SonosProblems.plainEnglish(error) }
    }
}

/// Words for an alarm's time.
enum AlarmText {
    /// 450 → "7:30 AM" (or "07:30" on a 24-hour phone).
    static func time(_ minutesAfterMidnight: Int) -> String {
        date(minutesAfterMidnight).formatted(date: .omitted, time: .shortened)
    }

    /// Today at that time, for the time wheel.
    static func date(_ minutesAfterMidnight: Int) -> Date {
        Calendar.current.date(bySettingHour: (minutesAfterMidnight / 60) % 24, minute: minutesAfterMidnight % 60, second: 0, of: Date()) ?? Date()
    }

    static func minutes(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// 90 → "1 hour 30 minutes".
    static func length(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        let h = hours == 0 ? "" : (hours == 1 ? "1 hour" : "\(hours) hours")
        let m = rest == 0 ? "" : (rest == 1 ? "1 minute" : "\(rest) minutes")
        return [h, m].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// One alarm: when, which days, what it plays, where, how loud and for how long.
struct AlarmEditView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var alarm: SonosAlarm
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var problem: String?

    /// The Channel picker's "leave it as it is" choice, for something that isn't in the library.
    private static let keepTag = "keep"
    private let original: SonosAlarm

    init(alarm: SonosAlarm) {
        _alarm = State(initialValue: alarm)
        original = alarm
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Time", selection: Binding(
                        get: { AlarmText.date(alarm.minutesAfterMidnight) },
                        set: { alarm.minutesAfterMidnight = AlarmText.minutes(of: $0) }
                    ), displayedComponents: .hourAndMinute)
                    Toggle("On", isOn: $alarm.isOn)
                }

                Section {
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { day in
                            let picked = alarm.days.contains(day)
                            Button {
                                var days = alarm.days
                                if picked { days.remove(day) } else { days.insert(day) }
                                alarm.days = days
                            } label: {
                                Text(SonosAlarm.dayNames[day])
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .foregroundStyle(picked ? Color.white : Color.primary)
                                    .background(picked ? Color.accentColor : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("Repeat")
                } footer: {
                    Text(alarm.days.isEmpty ? "No days picked: it goes off once." : SonosAlarm.daysText(alarm.days))
                }

                Section {
                    Picker("Channel", selection: channelChoice) {
                        if model.library.listen(original.programURI) == nil, !original.isChime {
                            Text(model.channelTitle(of: original)).tag(Self.keepTag)
                        }
                        Text("Sonos Chime").tag(SonosAlarm.chimeURI)
                        ForEach(channels) { listen in
                            Text(listen.title).tag(listen.uri)
                        }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text("If the Channel can't start, Sonos plays its chime instead.")
                }

                Section {
                    Picker("Speaker", selection: $alarm.roomUUID) {
                        if !model.allPlayers.contains(where: { $0.id == alarm.roomUUID }) {
                            Text("Unknown speaker").tag(alarm.roomUUID)
                        }
                        ForEach(model.allPlayers) { player in
                            Text(player.name).tag(player.id)
                        }
                    }
                    Toggle("Include Grouped Speakers", isOn: $alarm.includeLinkedZones)
                } footer: {
                    Text("With this on, the alarm also plays on whatever speakers are grouped with that one when it goes off.")
                }

                Section("Volume") {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: Binding(get: { Double(alarm.volume) }, set: { alarm.volume = Int($0.rounded()) }),
                               in: 0...Double(GroupPresets.maxVolume))
                        Text("\(alarm.volume)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()   // "100%" never wraps or clips
                            .frame(minWidth: 38, alignment: .trailing)
                            .offset(y: -1)   // Dean: sat a touch low next to the + and the slider
                    }
                }

                Section {
                    Picker("Plays For", selection: $alarm.durationMinutes) {
                        ForEach(lengths, id: \.self) { minutes in
                            Text(AlarmText.length(minutes)).tag(minutes)
                        }
                    }
                }

                if !alarm.isNew {
                    Section {
                        Button("Delete Alarm", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(alarm.isNew ? "New Alarm" : "Edit Alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Messages.text(.cancel)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || alarm.roomUUID.isEmpty)
                }
            }
            .confirmationDialog("Delete this alarm?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Alarm", role: .destructive) { delete() }
            }
            .alert(Messages.text(.alertTitle), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(Messages.text(.ok), role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    /// Your Channels, A to Z.
    private var channels: [Listen] {
        model.visibleLibrary.listens.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// The usual lengths, plus this alarm's own if it's an unusual one set in the Sonos app.
    private var lengths: [Int] {
        Array(Set([15, 30, 45, 60, 120, alarm.durationMinutes, original.durationMinutes])).filter { $0 > 0 }.sorted()
    }

    /// What the Channel picker shows and sets: a Channel's link, the chime, or "keep what it has".
    private var channelChoice: Binding<String> {
        Binding(
            get: {
                if alarm.programURI == original.programURI, !original.isChime, model.library.listen(original.programURI) == nil {
                    return Self.keepTag
                }
                return alarm.isChime ? SonosAlarm.chimeURI : alarm.programURI
            },
            set: { choice in
                if choice == Self.keepTag {
                    alarm.programURI = original.programURI
                    alarm.programMetaData = original.programMetaData
                } else if choice == SonosAlarm.chimeURI {
                    alarm.programURI = SonosAlarm.chimeURI
                    alarm.programMetaData = ""
                } else if let listen = model.library.listen(choice) {
                    alarm.programURI = listen.uri
                    alarm.programMetaData = listen.metadata
                }
            }
        )
    }

    private func save() {
        saving = true
        Task {
            do {
                try await model.saveAlarm(alarm)
                dismiss()
            } catch {
                problem = SonosProblems.plainEnglish(error)
            }
            saving = false
        }
    }

    private func delete() {
        Task {
            do {
                try await model.deleteAlarm(alarm)
                dismiss()
            } catch {
                problem = SonosProblems.plainEnglish(error)
            }
        }
    }
}
