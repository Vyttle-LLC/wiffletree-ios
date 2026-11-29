import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// The Inbox's "Only you can merge" (design call 23): each block a list row, as `HumanMergeList`
/// words it. Nothing is called ready, so nothing is green and no button offers to merge.
struct HumanMergeRows: View {
    let list: HumanMergeList
    let ask: (HumanMergeList.Row) -> Void

    var body: some View {
        ForEach(Array(list.blocks.enumerated()), id: \.offset) { _, block in
            HumanMergeBlock(block: block, ask: ask)
                // A list row offers its content a height, and text given less than it needs is cut.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowInsets(EdgeInsets(top: block.spaceAbove, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }
}

private struct HumanMergeBlock: View {
    let block: HumanMergeList.Block
    let ask: (HumanMergeList.Row) -> Void

    var body: some View {
        switch block {
        case .heading(let title, let note):
            let heading = Text(title).font(.headline).foregroundStyle(Tidal.text)
            (note.map { Text("\(heading)  \(Text($0).font(.subheadline))") } ?? heading)
                .foregroundStyle(Tidal.subtle)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
        case .note(let text), .foot(let text):
            Text(text)
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .padding(.horizontal, 4)
        case .line(let glyph, let text):
            GlyphLine(glyph: glyph, text: text)
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .padding(.horizontal, 4)
        case .box(let glyph, let title, let text):
            NoticeBox(systemImage: glyph.systemImage, title: title, text: text)
        case .row(let row):
            PullRequestCard(row: row, ask: ask)
        }
    }
}

private struct GlyphLine: View {
    let glyph: HumanMergeList.Glyph
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: glyph.systemImage)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(text)
        }
    }
}

/// A yellow notice, such as a check that failed or a host that isn't connected.
struct NoticeBox: View {
    let systemImage: String
    let title: String
    let text: String
    /// "Try again", when there is something to try.
    var retry: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(Tidal.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.subheadline)
                if let retry {
                    Button(action: retry) { Text("Try again").underline() }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                }
            }
            .foregroundStyle(Tidal.text)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Tidal.tintYellow, in: .rect(cornerRadius: 14))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A pull request only the human can merge: its ticket's title, where it is, what is known.
private struct PullRequestCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let row: HumanMergeList.Row
    let ask: (HumanMergeList.Row) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Tidal.text)
            Text(row.place)
                .font(.subheadline)
                .foregroundStyle(Tidal.subtle)
                .padding(.top, 2)
            GlyphLine(glyph: row.glyph, text: row.facts)
                .font(.subheadline)
                .foregroundStyle(row.isStale ? Tidal.yellow : Tidal.subtle)
                .padding(.top, 6)
            if row.canAsk || row.url != nil {
                buttons
                    .padding(.top, 10)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    private var buttons: some View {
        // Side by side, accessibility sizes break a title in the middle of its word.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if row.canAsk {
                Button("Ask coordinator") { ask(row) }
                    .buttonStyle(PullRequestButtonStyle(foreground: Tidal.text, background: Tidal.overlay))
                    .accessibilityHint("Puts a question about #\(row.number) in the project's chat, unsent")
            }
            if let url = row.url {
                Link(destination: url) {
                    Text("\(row.githubTitle) \(Text(Image(systemName: "arrow.up.right")).font(.caption.weight(.semibold)))")
                }
                .buttonStyle(PullRequestButtonStyle(foreground: Tidal.accent, background: Tidal.tintAccent))
                .accessibilityLabel("#\(row.number) on GitHub")
            }
        }
    }
}

private struct PullRequestButtonStyle: ButtonStyle {
    let foreground: Color
    let background: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(foreground)
            .background(background, in: .rect(cornerRadius: 17))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension HumanMergeList.Block {
    fileprivate var spaceAbove: CGFloat {
        if case .heading = self { 14 } else { 4 }
    }
}

extension HumanMergeList.Glyph {
    fileprivate var systemImage: String {
        switch self {
        case .clock: "clock"
        case .question: "questionmark.circle"
        case .warning: "exclamationmark.triangle"
        }
    }
}
