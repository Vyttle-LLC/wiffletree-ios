import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// A coordinator's Markdown, drawn block by block as `MarkdownBlock` reads it, with inline
/// emphasis, code and links. A table of up to three columns is a grid; a wider one is a card per
/// row, which fits a phone better than scrolling sideways.
struct MarkdownText: View {
    let source: String

    var body: some View {
        MarkdownBlocks(blocks: MarkdownBlock.parse(source))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

private struct MarkdownBlocks: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let text):
            inline(text)
        case .heading(let text):
            inline(text).font(.headline)
        case .item(let marker, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).foregroundStyle(Tidal.subtle).monospacedDigit()
                inline(text)
            }
            .padding(.leading, 4 + 16 * CGFloat(depth))
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text).font(.footnote.monospaced())
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tidal.overlay, in: .rect(cornerRadius: 8))
        case .quote(let blocks):
            MarkdownBlocks(blocks: blocks)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Tidal.edge).frame(width: 3)
                }
        case .rule:
            Rectangle().fill(Tidal.edge).frame(height: 0.5).padding(.vertical, 4)
        case .table(let table) where table.isGrid:
            TableGrid(table: table)
        case .table(let table):
            TableCards(table: table)
        }
    }
}

/// A narrow table as a grid: a bold header row over a thin line, with cells that wrap.
private struct TableGrid: View {
    let table: MarkdownTable

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                ForEach(Array(table.header.enumerated()), id: \.offset) { _, cell in
                    inline(cell).bold()
                }
            }
            Rectangle().fill(Tidal.edge).frame(height: 0.5)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        inline(cell)
                    }
                }
            }
        }
    }
}

/// A wide table as a card per row: its first cell as the title, then "Header: value" lines.
private struct TableCards: View {
    let table: MarkdownTable

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 4) {
                    inline(row.first ?? "").font(.headline)
                    ForEach(Array(table.fields(of: row).enumerated()), id: \.offset) { _, field in
                        Text("\(inline(field.header + ":").foregroundStyle(Tidal.subtle)) \(inline(field.value))")
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tidal.surface, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Tidal.edge, lineWidth: 0.5))
            }
        }
    }
}

private func inline(_ text: String) -> Text {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    let attributed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    return Text(attributed)
}
