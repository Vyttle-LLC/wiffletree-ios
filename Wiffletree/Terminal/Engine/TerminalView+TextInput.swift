import UIKit

/// The text an input method is composing: all the document there is. What was typed is the shell's,
/// so the keyboard is given nothing of it to learn from or correct.
struct MarkedText {
    var text = ""
    var selection = NSRange(location: 0, length: 0)

    var length: Int { (text as NSString).length }
}

final class TerminalTextPosition: UITextPosition {
    let offset: Int
    init(_ offset: Int) { self.offset = offset }
}

final class TerminalTextRange: UITextRange {
    let range: NSRange
    init(_ range: NSRange) { self.range = range }
    override var start: UITextPosition { TerminalTextPosition(range.location) }
    override var end: UITextPosition { TerminalTextPosition(NSMaxRange(range)) }
    override var isEmpty: Bool { range.length == 0 }
}

extension TerminalView: @MainActor UITextInput {
    // MARK: What no keyboard may do with it

    var autocorrectionType: UITextAutocorrectionType { get { .no } set {} }
    var autocapitalizationType: UITextAutocapitalizationType { get { .none } set {} }
    var spellCheckingType: UITextSpellCheckingType { get { .no } set {} }
    var smartQuotesType: UITextSmartQuotesType { get { .no } set {} }
    var smartDashesType: UITextSmartDashesType { get { .no } set {} }
    var smartInsertDeleteType: UITextSmartInsertDeleteType { get { .no } set {} }
    var inlinePredictionType: UITextInlinePredictionType { get { .no } set {} }
    var writingToolsBehavior: UIWritingToolsBehavior { get { .none } set {} }
    var keyboardAppearance: UIKeyboardAppearance { get { .dark } set {} }
    var keyboardType: UIKeyboardType { get { .default } set {} }
    var returnKeyType: UIReturnKeyType { get { .default } set {} }

    /// Dictation is not taken: what is said may leave this iPhone and be kept.
    func insertDictationResult(_ dictationResult: [UIDictationPhrase]) {}

    // MARK: Typing

    /// Backspace is the shell's to judge, however much was typed.
    var hasText: Bool { true }

    func insertText(_ text: String) {
        clearMarked()
        model.keys.type(text)
    }

    func deleteBackward() {
        if marked.text.isEmpty {
            model.keys.press(.backspace)
        } else {
            clearMarked()
        }
    }

    // MARK: Composing

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        marked = MarkedText(text: markedText ?? "", selection: selectedRange)
        placeComposing()
    }

    /// What was composed is typed.
    func unmarkText() {
        let text = marked.text
        guard !text.isEmpty else { return }
        clearMarked()
        model.keys.type(text)
    }

    func clearMarked() {
        guard !marked.text.isEmpty else { return }
        marked = MarkedText()
        placeComposing()
    }

    /// Shown at the cursor, over the cells it will take.
    func placeComposing() {
        composing.isHidden = marked.text.isEmpty
        guard !marked.text.isEmpty else { return composing.attributedText = nil }
        composing.attributedText = NSAttributedString(
            string: marked.text, attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue])
        composing.sizeToFit()
        let caret = caret
        composing.frame = CGRect(
            x: max(min(caret.minX, bounds.width - composing.bounds.width), 0), y: caret.minY,
            width: composing.bounds.width, height: painter.cell.height)
    }

    private var caret: CGRect {
        guard let cursor = surface.frame?.screen.cursor else { return CGRect(origin: .zero, size: painter.cell) }
        return painter.rect(row: cursor.row, columns: cursor.column..<(cursor.column + 1))
    }

    // MARK: The document, which is what is being composed

    var markedTextRange: UITextRange? {
        marked.text.isEmpty ? nil : TerminalTextRange(NSRange(location: 0, length: marked.length))
    }

    var selectedTextRange: UITextRange? {
        get { TerminalTextRange(clamped(marked.selection)) }
        set { marked.selection = (newValue as? TerminalTextRange).map { clamped($0.range) } ?? NSRange(location: marked.length, length: 0) }
    }

    var beginningOfDocument: UITextPosition { TerminalTextPosition(0) }
    var endOfDocument: UITextPosition { TerminalTextPosition(marked.length) }

    func text(in range: UITextRange) -> String? {
        guard let range = range as? TerminalTextRange else { return nil }
        return (marked.text as NSString).substring(with: clamped(range.range))
    }

    func replace(_ range: UITextRange, withText text: String) {
        insertText(text)
    }

    func textRange(from start: UITextPosition, to end: UITextPosition) -> UITextRange? {
        guard let start = start as? TerminalTextPosition, let end = end as? TerminalTextPosition else { return nil }
        return TerminalTextRange(NSRange(location: min(start.offset, end.offset), length: abs(end.offset - start.offset)))
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let position = position as? TerminalTextPosition else { return nil }
        let (moved, overflow) = position.offset.addingReportingOverflow(offset)
        return !overflow && (0...marked.length).contains(moved) ? TerminalTextPosition(moved) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        self.position(from: position, offset: direction == .left || direction == .up ? -offset : offset)
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        guard let position = position as? TerminalTextPosition, let other = other as? TerminalTextPosition else { return .orderedSame }
        return position.offset < other.offset ? .orderedAscending : position.offset > other.offset ? .orderedDescending : .orderedSame
    }

    func offset(from: UITextPosition, to: UITextPosition) -> Int {
        guard let from = from as? TerminalTextPosition, let to = to as? TerminalTextPosition else { return 0 }
        return to.offset - from.offset
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        direction == .left || direction == .up ? range.start : range.end
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let next = self.position(from: position, in: direction, offset: 1) else { return nil }
        return textRange(from: position, to: next)
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .leftToRight }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    func firstRect(for range: UITextRange) -> CGRect { marked.text.isEmpty ? caret : composing.frame }
    func caretRect(for position: UITextPosition) -> CGRect { marked.text.isEmpty ? caret : composing.frame }
    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
    func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }

    private func clamped(_ range: NSRange) -> NSRange {
        NSIntersectionRange(range, NSRange(location: 0, length: marked.length)).length == range.length && NSMaxRange(range) <= marked.length
            ? range : NSRange(location: marked.length, length: 0)
    }
}
