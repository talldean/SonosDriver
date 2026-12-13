import SwiftUI

/// The search box at the top of Search Channels and Find a TuneIn Channel (2.92). A plain
/// focused field instead of `.searchable`: in a sheet on iOS 26, `.searchable` moved into the
/// toolbar, hid the title and Done, and tapping it brought up no keyboard (Dean, 2.90).
/// Put it in `.safeAreaInset(edge: .top)`.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    /// Brings the keyboard up by itself once the sheet has finished opening.
    var focusOnAppear = true
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    init(prompt: String, text: Binding<String>, focusOnAppear: Bool = true, onSubmit: @escaping () -> Void = {}) {
        self.prompt = prompt
        _text = text
        self.focusOnAppear = focusOnAppear
        self.onSubmit = onSubmit
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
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
        .task {
            guard focusOnAppear else { return }
            // Give the sheet a moment to finish presenting, or the focus is dropped.
            try? await Task.sleep(for: .milliseconds(350))
            focused = true
        }
    }
}
