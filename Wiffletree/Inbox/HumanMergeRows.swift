import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// The Inbox's "Only you can merge" (design call 23), as `HumanMergeList` words it, with the way
/// to what it leaves out. Nothing is called ready, so nothing is green and no button offers to
/// merge.
struct HumanMergeRows: View {
    let list: HumanMergeList
    let ask: (HumanMergeList.Row) -> Void
    let showLeftOut: () -> Void

    var body: some View {
        if let note = list.note {
            Text(note)
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .padding(.horizontal, 4)
                .pullRequestListRow(spaceAbove: 10)
        }
        if !list.rows.isEmpty {
            let title = Text(HumanMergeList.title).font(.headline).foregroundStyle(Tidal.text)
            Text("\(title)  \(Text(list.rows.count, format: .number).font(.subheadline))")
                .foregroundStyle(Tidal.subtle)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
                .pullRequestListRow(spaceAbove: 14)
            ForEach(list.rows) { row in
                PullRequestCard(row: row, ask: ask)
                    .pullRequestListRow(spaceAbove: 4)
            }
        }
        Button(action: showLeftOut) {
            Text(HumanMergeList.leftOutTitle)
                .underline()
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pullRequestListRow(spaceAbove: 4)
    }
}

extension View {
    fileprivate func pullRequestListRow(spaceAbove: CGFloat) -> some View {
        // A list row offers its content a height, and text given less than it needs is cut.
        fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: spaceAbove, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// "What this list leaves out": what the list shows, what it doesn't, and why a check can't be
/// used.
struct LeftOutSheet: View {
    @Environment(\.dismiss) private var dismiss
    let sections: [HumanMergeList.Section]

    var body: some View {
        NavigationStack {
            ScrollView {
                LeftOutText(sections: sections)
            }
            .background(Tidal.base)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// The sheet's words. The title is among them, as a navigation bar would cut it at large sizes.
struct LeftOutText: View {
    let sections: [HumanMergeList.Section]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(HumanMergeList.leftOutTitle)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            ForEach(sections, id: \.title) { section in
                VStack(alignment: .leading, spacing: 10) {
                    Text(section.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                        // Verbatim: a failed check's answer is text from outside, never markup.
                        Text(verbatim: line)
                            .font(.subheadline)
                    }
                }
            }
        }
        .foregroundStyle(Tidal.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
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
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(row.facts)
            }
            .font(.subheadline)
            .foregroundStyle(Tidal.subtle)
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
                    Text("GitHub \(Text(Image(systemName: "arrow.up.right")).font(.caption.weight(.semibold)))")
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
