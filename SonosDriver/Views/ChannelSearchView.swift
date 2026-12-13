import SwiftUI

/// Searches your own channels by name, source or genre. Tap one to play it.
struct ChannelSearchView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tuneInQuery: String?

    var body: some View {
        NavigationStack {
            // A plain scrolling stack, not a List (1.93): iOS 27 adds "Ask Siri" to the long-press
            // menu of List rows and has no switch for it. A trial; Dean may want the List back.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let matches = Self.matches(for: query, in: model.visibleLibrary.listens, genre: model.genre(of:))
                    if !query.isEmpty && matches.isEmpty {
                        Text("None of your channels match “\(query)”.").foregroundStyle(.secondary)
                            .padding(.horizontal).padding(.vertical, 12)
                    }
                    // Two sections rather than hearts on some rows (Dean, 1.91).
                    let favorites = matches.filter(\.isFavorite), others = matches.filter { !$0.isFavorite }
                    section("Favorites", favorites)
                    section("Other Channels", others)
                    if model.libraryHasTuneIn, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button {
                            tuneInQuery = query
                        } label: {
                            Label("Search TuneIn for “\(query)”", systemImage: "antenna.radiowaves.left.and.right")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .padding(.horizontal).padding(.vertical, 16)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { SearchField(prompt: "Name, source, or genre", text: $query) }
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

    @ViewBuilder
    private func section(_ title: String, _ listens: [Listen]) -> some View {
        if !listens.isEmpty {
            Text(title)
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                .padding(.horizontal).padding(.top, 18).padding(.bottom, 6)
            ForEach(listens) { listen in
                row(listen)
                Divider().padding(.leading, 76)
            }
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
                    Text("\(listen.service) · \(model.genre(of: listen).rawValue)\(listen.isSong ? " · Song" : listen.isAlbum ? " · Album" : "")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal).padding(.vertical, 8)
            .contentShape(Rectangle())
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
