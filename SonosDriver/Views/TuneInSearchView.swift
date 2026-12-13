import SwiftUI

struct TuneInSearchView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [TuneIn.SearchResult] = []
    @State private var searching = false
    @State private var error: String?

    /// `initialQuery` starts a search right away (from Search Channels).
    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
        startedEmpty = initialQuery.isEmpty
    }
    /// Opened from the + menu (keyboard up), not with a search from Search Channels.
    private let startedEmpty: Bool

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.secondary) }
                ForEach(results) { result in
                    let listen = TuneIn.station(guideID: result.id, title: result.title,
                                                subtitle: result.subtitle, artURL: result.artURL)
                    HStack(spacing: 12) {
                        ArtworkView(url: result.artURL, title: result.title).frame(width: 48, height: 48)
                        VStack(alignment: .leading) {
                            Text(result.title).lineLimit(1)
                            Text(result.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button { model.play(listen) } label: { Image(systemName: "play.circle.fill").font(.title2) }
                            .buttonStyle(.plain)
                        Button { model.toggleFavorite(listen) } label: {
                            Image(systemName: model.isFavorite(listen) ? "heart.fill" : "heart").font(.title3)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .overlay { if searching { ProgressView() } }
            .safeAreaInset(edge: .top, spacing: 0) {
                SearchField(prompt: "Channel name, genre, or city", text: $query,
                            focusOnAppear: startedEmpty) { Task { await search() } }
            }
            .task { if !query.isEmpty { await search() } }
            .navigationTitle("Find a TuneIn Channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        defer { searching = false }
        do {
            results = try await TuneIn.search(q)
            error = results.isEmpty ? "No channels found." : nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
