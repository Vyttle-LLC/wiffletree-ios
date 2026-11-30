import SwiftUI
import UIKit
import WiffletreeDesignSystem
import WiffletreeKit

/// The card's row that opens a publish's title and description, or the line that there are none
/// to read.
struct PublishWordsRow: View {
    let words: PublishWords
    @State private var isReading = false

    var body: some View {
        switch words {
        case .none:
            EmptyView()
        case .missing:
            Text("Your Mac didn’t send the request this item asks about, so there’s no description to read here.")
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .padding(.top, 8)
        case .words(let label, let author, let text):
            Button { isReading = true } label: {
                HStack {
                    Text(label)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Tidal.muted)
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .foregroundStyle(Tidal.accent)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .sheet(isPresented: $isReading) {
                PublishWordsSheet(label: label, author: author, text: text)
            }
        }
    }
}

/// A publish's title and description, whole and as plain text.
struct PublishWordsSheet: View {
    let label: String
    let author: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(author). Anyone who can see the repository will see them.")
                    .font(.footnote)
                    .foregroundStyle(Tidal.subtle)
                    .fixedSize(horizontal: false, vertical: true)
                PlainTextView(text: text, label: "\(label). \(author)")
                    .markedEdge(fill: Tidal.surface)
            }
            .padding(.horizontal, 16)
            .background(Tidal.base)
            .navigationTitle(label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Selectable text that scrolls at any length and opens nothing. A `Text` this long would be
/// drawn at once, and could be selected only as a whole.
private struct PlainTextView: UIViewRepresentable {
    let text: String
    let label: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.dataDetectorTypes = []
        view.backgroundColor = .clear
        view.textColor = UIColor(Tidal.text)
        view.textContainerInset = .init(top: 6, left: 0, bottom: 6, right: 0)
        view.textContainer.lineFragmentPadding = 0
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let size = UIContentSizeCategory(context.environment.dynamicTypeSize)
        view.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
        if view.text != text { view.text = text }
        view.accessibilityLabel = label
    }
}
