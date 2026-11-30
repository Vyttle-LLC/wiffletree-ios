import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// Text that includes agents' words, under the app's own line saying so and beside an edge. To
/// VoiceOver it is one element whose label is that line, so nothing in the text can stand for
/// what comes before or after it.
struct MarkedWords: View {
    let marked: ApprovalText.Marked

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: marked.label)
                .font(.footnote)
                .foregroundStyle(Tidal.magenta)
            Text(verbatim: marked.text)
                .font(.subheadline)
                .foregroundStyle(Tidal.text)
                // Accents piled on a letter must not reach the label.
                .clipped()
        }
        .fixedSize(horizontal: false, vertical: true)
        .markedEdge(fill: Tidal.base)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: marked.label))
        .accessibilityValue(Text(verbatim: marked.text))
    }
}

extension View {
    /// The edge and background only a marked block has.
    func markedEdge(fill: Color) -> some View {
        padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill)
            .overlay(alignment: .leading) { Tidal.magenta.frame(width: 3) }
            .clipShape(.rect(cornerRadius: 4))
    }
}
