import SwiftUI

struct TuneInSearchView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [TuneIn.SearchResult] = []
    @State private var searching = false
    @State private var error: String?
    /// A plain field we focus ourselves: in a sheet on iOS 26, `.searchable`
    /// moved to the toolbar and tapping it brought up no keyboard (2.90).
    @FocusState private var fieldFocused: Bool

    /// `initialQuery` starts a search right away (from Search Channels).
    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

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
            .safeAreaInset(edge: .top, spacing: 0) { searchField }
            .task {
                if !query.isEmpty { await search(); return }
                // Give the sheet a moment to finish presenting, or the focus is dropped.
                try? await Task.sleep(for: .milliseconds(350))
                fieldFocused = true
            }
            .navigationTitle("Find a TuneIn Channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Channel name, genre, or city", text: $query)
                .focused($fieldFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { Task { await search() } }
            if !query.isEmpty {
                Button { query = ""; fieldFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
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
