import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if !model.groups.isEmpty {
                    Section("Speakers Found") {
                        ForEach(model.allPlayers) { player in
                            LabeledContent(player.name, value: player.host)
                        }
                    }
                }

                Section {
                    Button("Search for More Speakers") {
                        dismiss()
                        Task { await model.connect() }
                    }
                }

                Section("Diagnostics") {
                    LabeledContent("Build", value: AppInfo.build)
                    ForEach(Array(model.nowPlaying.raw.enumerated()), id: \.offset) { _, field in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(field.0).font(.caption).foregroundStyle(.secondary)
                            Text(field.1.isEmpty ? "—" : field.1).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .preferredColorScheme(appearance.colorScheme)
    }
}
