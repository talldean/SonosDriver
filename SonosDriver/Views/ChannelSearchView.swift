import SwiftUI

/// Searches your own channels by name, source or genre. Tap one to play it.
struct ChannelSearchView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tuneInQuery: String?

    var body: some View {
        NavigationStack {
            List {
                let matches = Self.matches(for: query, in: model.visibleLibrary.listens, genre: model.genre(of:))
                if !query.isEmpty && matches.isEmpty {
                    Text("None of your channels match “\(query)”.").foregroundStyle(.secondary)
                }
                // Two sections rather than hearts on some rows (Dean, 1.91).
                let favorites = matches.filter(\.isFavorite), others = matches.filter { !$0.isFavorite }
                if !favorites.isEmpty {
                    Section("Favorites") { ForEach(favorites) { row($0) } }
                }
                if !others.isEmpty {
                    Section("Other Channels") { ForEach(others) { row($0) } }
                }
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        Button {
                            tuneInQuery = query
                        } label: {
                            Label("Search TuneIn for “\(query)”", systemImage: "antenna.radiowaves.left.and.right")
                        }
                        .accentRowButton()
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, source, or genre")
            .navigationTitle("Search Channels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: Binding(
                get: { tuneInQuery.map(SearchText.init) },
                set: { tuneInQuery = $0?.text }
            )) { TuneInSearchView(initialQuery: $0.text) }
        }
    }

    private func row(_ listen: Listen) -> some View {
        Button {
            model.play(listen)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                ArtworkView(url: listen.artURL, title: listen.title).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(listen.title).lineLimit(2)
                    Text("\(listen.service) · \(model.genre(of: listen).rawValue)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            ChannelMenu(listen: listen) {
                model.play(listen)
                dismiss()
            }
        }
    }

    private struct SearchText: Identifiable {
        let text: String
        var id: String { text }
    }

    /// Every channel whose name, source or genre contains each word of the query.
    /// Favorites first, then by name. An empty query lists everything.
    nonisolated static func matches(for query: String, in listens: [Listen], genre: (Listen) -> Genre) -> [Listen] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        return listens
            .filter { listen in
                let haystack = "\(listen.title) \(listen.service) \(genre(listen).rawValue)".lowercased()
                return words.allSatisfy { haystack.contains($0) }
            }
            .sorted {
                ($0.isFavorite ? 0 : 1, $0.title.lowercased()) < ($1.isFavorite ? 0 : 1, $1.title.lowercased())
            }
    }
}
