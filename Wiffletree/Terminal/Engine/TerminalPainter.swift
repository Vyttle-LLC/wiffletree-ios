import CoreText
import GhosttyTerminal
import UIKit

/// Draws a frame's cells in SF Mono, each at its own place, so that no glyph moves another.
struct TerminalPainter {
    let cell: CGSize
    private let fonts: [UIFont]
    private let ascent: CGFloat
    private let scale: CGFloat

    static let fontSizes: ClosedRange<CGFloat> = 10...18
    static let fontSize: CGFloat = 13

    init(fontSize: CGFloat, scale: CGFloat) {
        let regular = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let bold = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        fonts = [regular, bold, Self.italic(regular), Self.italic(bold)]
        let advance = ("M" as NSString).size(withAttributes: [.font: regular]).width
        let round = { (points: CGFloat) in max((points * scale).rounded(), 1) / scale }
        cell = CGSize(width: round(advance), height: round(regular.lineHeight * 1.15))
        ascent = round((cell.height - regular.lineHeight) / 2 + regular.ascender)
        self.scale = scale
    }

    var font: UIFont { fonts[0] }

    private static func italic(_ font: UIFont) -> UIFont {
        font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: 0) } ?? font
    }

    /// The grid that fits, within the engine's bounds, which are within the contract's 1 to 1000.
    func size(fitting bounds: CGSize) -> Terminal.Size {
        let columns = Int(max(bounds.width, 0) / cell.width), rows = Int(max(bounds.height, 0) / cell.height)
        return Terminal.Size(
            columns: min(max(columns, Limits.columns.lowerBound), Limits.columns.upperBound),
            rows: min(max(rows, Limits.rows.lowerBound), Limits.rows.upperBound),
            cellWidth: Int((cell.width * scale).rounded()), cellHeight: Int((cell.height * scale).rounded()))
    }

    func rect(row: Int, columns: Range<Int>) -> CGRect {
        CGRect(
            x: CGFloat(columns.lowerBound) * cell.width, y: CGFloat(row) * cell.height,
            width: CGFloat(columns.count) * cell.width, height: cell.height)
    }

    /// Draws the rows that touch `rect`.
    func draw(_ frame: TerminalFrame, in rect: CGRect, cursorFilled: Bool, context: CGContext) {
        let screen = frame.screen
        context.setFillColor(UIColor(screen.background).cgColor)
        context.fill(rect)
        for (index, row) in screen.rows.enumerated() where self.rect(row: index, columns: 0..<max(row.cells.count, 1)).intersects(rect) {
            let linked = frame.links.compactMap { $0.cells[index] }
            for (column, cell) in row.cells.enumerated() {
                // A wide character's second cell was drawn with its first.
                if cell.width == .spacer, column > 0, row.cells[column - 1].width == .wide { continue }
                draw(
                    cell, row: index, column: column, on: screen, isSelected: row.selected?.contains(column) == true,
                    isLink: cell.linked || linked.contains { $0.contains(column) }, context)
            }
        }
        drawCursor(screen, in: rect, isFilled: cursorFilled, context)
    }

    private func draw(
        _ cell: Snapshot.Cell, row: Int, column: Int, on screen: Snapshot, isSelected: Bool, isLink: Bool, _ context: CGContext
    ) {
        let attributes = cell.attributes
        var (ink, paper) = (UIColor(cell.foreground ?? screen.foreground), cell.background.map(UIColor.init))
        if attributes.inverse { (ink, paper) = (paper ?? UIColor(screen.background), ink) }
        if isSelected { paper = Self.selection }
        if isLink, paper == nil { paper = Self.linkTint }
        let box = rect(row: row, columns: column..<(column + (cell.width == .wide ? 2 : 1)))
        if let paper {
            context.setFillColor(paper.cgColor)
            context.fill(box)
        }
        guard cell.width != .spacer, !attributes.invisible else { return }
        if attributes.faint { ink = ink.withAlphaComponent(0.6) }
        drawText(cell, ink, box, context)
        let line = 1 / scale
        let underline = cell.underlineColor.map(UIColor.init) ?? ink
        context.setFillColor(underline.cgColor)
        let y = box.minY + min(ascent + 2 * line, self.cell.height - 2 * line)
        switch attributes.underline {
        case .none: if isLink { context.fill(CGRect(x: box.minX, y: y, width: box.width, height: line)) }
        case .single, .curly: context.fill(CGRect(x: box.minX, y: y, width: box.width, height: line * 2))
        case .double:
            context.fill(CGRect(x: box.minX, y: y - 2 * line, width: box.width, height: line))
            context.fill(CGRect(x: box.minX, y: y + line, width: box.width, height: line))
        case .dotted, .dashed: context.fill(CGRect(x: box.minX, y: y, width: box.width / 2, height: line * 2))
        }
        context.setFillColor(ink.cgColor)
        if attributes.strikethrough { context.fill(CGRect(x: box.minX, y: box.midY, width: box.width, height: line * 2)) }
        if attributes.overline { context.fill(CGRect(x: box.minX, y: box.minY, width: box.width, height: line * 2)) }
    }

    private func drawText(_ cell: Snapshot.Cell, _ ink: UIColor, _ box: CGRect, _ context: CGContext) {
        guard !cell.text.isEmpty, cell.text != " " else { return }
        let font = fonts[(cell.attributes.bold ? 1 : 0) + (cell.attributes.italic ? 2 : 0)]
        context.saveGState()
        defer { context.restoreGState() }
        // What a program prints stays in its own cells.
        context.clip(to: box)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: box.minX, y: box.minY + ascent)
        let units = Array(cell.text.utf16)
        var glyph = CGGlyph()
        if units.count == 1, CTFontGetGlyphsForCharacters(font, units, &glyph, 1) {
            context.setFillColor(ink.cgColor)
            var origin = CGPoint.zero
            context.translateBy(x: box.minX, y: box.minY + ascent)
            context.textPosition = .zero
            CTFontDrawGlyphs(font, &glyph, &origin, 1, context)
        } else {
            let text = NSAttributedString(string: cell.text, attributes: [.font: font, .foregroundColor: ink])
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
    }

    private func drawCursor(_ screen: Snapshot, in rect: CGRect, isFilled: Bool, _ context: CGContext) {
        guard let cursor = screen.cursor, screen.rows.indices.contains(cursor.row) else { return }
        let cells = screen.rows[cursor.row].cells
        let column = cursor.onWideTail ? max(cursor.column - 1, 0) : cursor.column
        let under = cells.indices.contains(column) ? cells[column] : nil
        let box = self.rect(row: cursor.row, columns: column..<(column + (under?.width == .wide ? 2 : 1)))
        guard box.intersects(rect) else { return }
        let color = UIColor(screen.cursorColor ?? screen.foreground)
        context.setFillColor(color.cgColor)
        switch isFilled ? cursor.shape : .hollowBlock {
        case .block:
            context.fill(box)
            if let under, !under.attributes.invisible { drawText(under, UIColor(screen.background), box, context) }
        case .hollowBlock:
            context.setStrokeColor(color.cgColor)
            context.stroke(box.insetBy(dx: 0.5, dy: 0.5), width: 1)
        case .bar: context.fill(CGRect(x: box.minX, y: box.minY, width: 2, height: box.height))
        case .underline: context.fill(CGRect(x: box.minX, y: box.maxY - 2, width: box.width, height: 2))
        }
    }

    private static let selection = UIColor(red: 0x86 / 255, green: 0xC1 / 255, blue: 0xBC / 255, alpha: 0.32)
    private static let linkTint = UIColor(red: 0x9A / 255, green: 0xC4 / 255, blue: 0xD8 / 255, alpha: 0.16)
}

extension UIColor {
    convenience init(_ color: RGB) {
        self.init(red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1)
    }
}
