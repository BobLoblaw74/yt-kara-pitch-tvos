import SwiftUI

/// The blocked words on the TV: videos with any of them in the title are left out of every
/// search. "Add a word" opens the keyboard; Select on a word asks to stop blocking it.
struct BlockedWordsSheet: View {
    let blocklist: BlocklistStore
    /// Called on closing when the list changed, so the results shown can be searched again.
    let onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var terms: [String] = []
    @State private var draft = ""
    @State private var error: String?
    @State private var changed = false
    @State private var removing: String?

    private enum Focus: Hashable { case add, term(String), done }
    @FocusState private var focus: Focus?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("BLOCKED WORDS").font(.system(size: 28, weight: .bold)).kerning(4).foregroundStyle(Theme.pink)
            Text("Search results with any of these words in the title are hidden, here and on every phone.")
                .font(.system(size: 30)).foregroundStyle(Theme.textDim).padding(.top, 12)

            // Select opens the tvOS keyboard; submitting adds the word.
            TextField("Add a word", text: $draft)
                .submitLabel(.done)
                .onSubmit(add)
                .focused($focus, equals: .add)
                .frame(width: 600)
                .padding(.top, 40)
            if let error {
                Text(error).font(.system(size: 28)).foregroundStyle(Theme.pink).padding(.top, 16)
            }

            if terms.isEmpty {
                Text("No blocked words yet.").font(.system(size: 30)).foregroundStyle(Theme.textDim).padding(.top, 40)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 24)], alignment: .leading, spacing: 24) {
                        ForEach(terms, id: \.self) { term in
                            Button { removing = term } label: {
                                HStack(spacing: 16) {
                                    Text(term).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "xmark").foregroundStyle(Theme.textDim)
                                }
                            }
                            .focused($focus, equals: .term(term))
                        }
                    }
                    .padding(.vertical, 24)
                }
                .scrollClipDisabled()
                .frame(maxHeight: 420)
                .padding(.top, 16)
            }

            Button("Done") { dismiss() }
                .focused($focus, equals: .done)
                .padding(.top, 32)
        }
        .padding(64)
        .frame(width: 1200, alignment: .leading)
        .defaultFocus($focus, .add)
        .task { terms = await blocklist.terms }
        .onDisappear { if changed { onChange() } }
        .confirmationDialog(
            "Stop blocking “\(removing ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Stop blocking", role: .destructive) {
                guard let term = removing else { return }
                Task {
                    terms = await blocklist.remove(term)
                    changed = true
                    focus = terms.isEmpty ? .add : nil
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func add() {
        let term = draft
        Task {
            do {
                terms = try await blocklist.add(term)
                draft = ""
                error = nil
                changed = true
            } catch {
                self.error = String(describing: error)
            }
        }
    }
}
