import GhosttyTerminal
import UIKit
import WiffletreeKit

/// Draws a surface's latest frame and takes touches and typing. It asks the engine nothing itself
/// and waits for nothing: what it draws was finished before.
final class TerminalView: UIView {
    let model: TerminalScreenModel
    let surface: EngineSurface
    var painter: TerminalPainter
    /// What an input method is composing, which the shell is sent nothing of until it settles.
    var marked = MarkedText()
    weak var inputDelegate: (any UITextInputDelegate)?
    lazy var tokenizer: any UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    var markedTextStyle: [NSAttributedString.Key: Any]?
    let composing = UILabel()
    private var keyRepeat: Task<Void, Never>?

    private(set) var fontSize = TerminalPainter.fontSize
    private var drawnCursor: GhosttyTerminal.Snapshot.Cursor?
    private var pinchStart = TerminalPainter.fontSize
    private var scrolled: CGFloat = 0
    private var isSelecting = false
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)

    init(model: TerminalScreenModel, surface: EngineSurface) {
        self.model = model
        self.surface = surface
        painter = TerminalPainter(fontSize: TerminalPainter.fontSize, scale: 3)
        super.init(frame: .zero)
        backgroundColor = UIColor(Terminal.Theme.tidal.background)
        // The terminal is dark in either appearance.
        overrideUserInterfaceStyle = .dark
        contentMode = .topLeft
        clipsToBounds = true
        isMultipleTouchEnabled = true
        composing.isHidden = true
        composing.isAccessibilityElement = false
        composing.backgroundColor = backgroundColor
        composing.textColor = UIColor(Terminal.Theme.tidal.foreground)
        addSubview(composing)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        pan.allowedScrollTypesMask = .all
        addGestureRecognizer(pan)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
        addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(longPressed)))
        addInteraction(editMenu)
        surface.onFrame = { [weak self] in self?.show($0) }
        isHidden = model.state != .attached
        model.onState = { [weak self] in self?.isHidden = $0 != .attached }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // MARK: - Drawing

    private func show(_ frame: TerminalFrame) {
        switch frame.screen.damage {
        case .nothing: break
        case .everything: setNeedsDisplay()
        case .rows:
            for (index, row) in frame.screen.rows.enumerated() where row.changed { redraw(index) }
        }
        // The cursor is no part of the damage.
        if let drawnCursor { redraw(drawnCursor.row) }
        if let cursor = frame.screen.cursor { redraw(cursor.row) }
        drawnCursor = frame.screen.cursor
        placeComposing()
        accessibilityRows = nil
    }

    private func redraw(_ row: Int) {
        setNeedsDisplay(CGRect(x: 0, y: CGFloat(row) * painter.cell.height, width: bounds.width, height: painter.cell.height))
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        guard let frame = surface.frame else {
            context.setFillColor((backgroundColor ?? .black).cgColor)
            return context.fill(rect)
        }
        painter.draw(frame, in: rect, cursorFilled: isFirstResponder, context: context)
    }

    // MARK: - Size

    override func layoutSubviews() {
        super.layoutSubviews()
        fit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneLeaves), name: UIScene.willDeactivateNotification, object: window.windowScene)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneWentToBackground), name: UIScene.didEnterBackgroundNotification, object: window.windowScene)
        setFontSize(fontSize)
    }

    /// Before iOS suspends the app, whenever SwiftUI says it.
    @objc private func sceneWentToBackground() {
        model.appWentToBackground()
        // On screen before the app is suspended, so coming back begins with it hidden.
        CATransaction.flush()
    }

    /// A keyboard draws what is composed in a window of its own, which no cover is over.
    @objc private func sceneLeaves() {
        stopRepeating()
        editMenu.dismissMenu()
        guard !marked.text.isEmpty else { return }
        inputDelegate?.textWillChange(self)
        clearMarked()
        inputDelegate?.textDidChange(self)
    }

    func setFontSize(_ size: CGFloat) {
        let range = TerminalPainter.fontSizes
        fontSize = min(max(size.rounded(), range.lowerBound), range.upperBound)
        painter = TerminalPainter(fontSize: fontSize, scale: max(traitCollection.displayScale, 1))
        composing.font = painter.font
        setNeedsDisplay()
        fit()
    }

    private func fit() {
        // Not yet laid out: a shell is not told of a size no one will see.
        guard bounds.width > 0, bounds.height > 0 else { return }
        let size = painter.size(fitting: bounds.size)
        guard size != fitted else { return }
        fitted = size
        surface.resize(to: size)
        model.resize(to: TerminalSize(cols: size.columns, rows: size.rows))
    }

    private var fitted: Terminal.Size?

    // MARK: - Focus

    override var canBecomeFirstResponder: Bool { model.state == .attached }

    override func becomeFirstResponder() -> Bool {
        defer { setNeedsDisplay() }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { setNeedsDisplay() }
        stopRepeating()
        // Not typed yet, and whoever comes back may not be who was composing it.
        clearMarked()
        return super.resignFirstResponder()
    }

    // MARK: - Touches

    private func pixels(_ point: CGPoint) -> (x: Double, y: Double) {
        let scale = max(traitCollection.displayScale, 1)
        return (Double(point.x * scale), Double(point.y * scale))
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        _ = becomeFirstResponder()
        let point = tap.location(in: self)
        let (x, y) = pixels(point)
        model.ask(.tap(column: Int(point.x / painter.cell.width), row: Int(point.y / painter.cell.height), x: x, y: y))
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { scrolled = 0 }
        scrolled += pan.translation(in: self).y
        pan.setTranslation(.zero, in: self)
        let rows = Int(scrolled / painter.cell.height)
        guard rows != 0 else { return }
        scrolled -= CGFloat(rows) * painter.cell.height
        let (x, y) = pixels(pan.location(in: self))
        model.ask(.scroll(-rows, x: x, y: y))
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        if pinch.state == .began { pinchStart = fontSize }
        let size = (pinchStart * pinch.scale).rounded()
        if size != fontSize { setFontSize(size) }
    }

    @objc private func longPressed(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: self)
        let (x, y) = pixels(point)
        switch press.state {
        case .began:
            isSelecting = true
            model.ask(.selectWord(x: x, y: y))
        case .changed where isSelecting:
            model.ask(.extendSelection(x: x, y: y))
        case .ended, .cancelled:
            guard isSelecting else { return }
            isSelecting = false
            model.ask(.endSelection)
            editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        default: break
        }
    }

    // MARK: - Copy and paste, each only on a tap or its key

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard model.state == .attached else { return false }
        return switch action {
        case #selector(copy(_:)): surface.hasSelection
        case #selector(paste(_:)): UIPasteboard.general.hasStrings
        case #selector(selectAll(_:)): true
        default: false
        }
    }

    override func copy(_ sender: Any?) { model.ask(.copy) }
    override func selectAll(_ sender: Any?) { model.ask(.selectAll) }
    override func paste(_ sender: Any?) { model.pasteFromPasteboard() }

    // MARK: - Hardware keyboards

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: "Bigger Text", action: #selector(bigger), input: "+", modifierFlags: .command),
            UIKeyCommand(action: #selector(bigger), input: "=", modifierFlags: .command),
            UIKeyCommand(title: "Smaller Text", action: #selector(smaller), input: "-", modifierFlags: .command),
            UIKeyCommand(title: "Default Text Size", action: #selector(defaultSize), input: "0", modifierFlags: .command)
        ]
    }

    @objc private func bigger() { setFontSize(fontSize + 1) }
    @objc private func smaller() { setFontSize(fontSize - 1) }
    @objc private func defaultSize() { setFontSize(TerminalPainter.fontSize) }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var left = presses
        for press in presses {
            // While an input method composes, its keys are its own.
            guard marked.text.isEmpty, let key = press.key, let typed = HardwareKey(key) else { continue }
            left.remove(press)
            let input = model.keys.press(typed.input(.press))
            startRepeating(input)
        }
        if !left.isEmpty { super.pressesBegan(left, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        stopRepeating()
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        stopRepeating()
        super.pressesCancelled(presses, with: event)
    }

    private func startRepeating(_ input: KeyInput) {
        stopRepeating()
        var input = input
        input.action = .repeat
        keyRepeat = Task { [weak self, input] in
            try? await Task.sleep(for: .milliseconds(400))
            while !Task.isCancelled, let self, isFirstResponder, model.state == .attached {
                model.ask(.key(input))
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func stopRepeating() {
        keyRepeat?.cancel()
        keyRepeat = nil
    }

    // MARK: - VoiceOver reads the rows

    private var accessibilityRows: [UIAccessibilityElement]?

    override var isAccessibilityElement: Bool {
        get { false }
        set {}
    }

    override var accessibilityLabel: String? {
        get { "Terminal" }
        set {}
    }

    override var accessibilityContainerType: UIAccessibilityContainerType {
        get { .semanticGroup }
        set {}
    }

    override var accessibilityElements: [Any]? {
        get {
            if let accessibilityRows { return accessibilityRows }
            let rows = surface.frame?.screen.rows ?? []
            let elements: [UIAccessibilityElement] = rows.enumerated().compactMap { index, row in
                let text = row.readText
                guard !text.isEmpty else { return nil }
                let element = RowElement(accessibilityContainer: self)
                element.accessibilityLabel = text
                element.accessibilityFrameInContainerSpace = painter.rect(row: index, columns: 0..<max(row.cells.count, 1))
                element.accessibilityTraits = [.staticText, .updatesFrequently]
                element.accessibilityHint = "Shows the keyboard"
                element.accessibilityCustomActions = (surface.frame?.links ?? []).filter { $0.cells[index] != nil }.map { link in
                    UIAccessibilityCustomAction(name: "Show link") { [weak model] _ in
                        model?.link = TerminalLink(link.destination)
                        return true
                    }
                } + row.linkedRuns.map { column in
                    UIAccessibilityCustomAction(name: "Show link") { [weak model] _ in
                        model?.ask(.link(column: column, row: index))
                        return true
                    }
                }
                return element
            }
            if elements.isEmpty {
                let element = RowElement(accessibilityContainer: self)
                element.accessibilityLabel = "Terminal, empty"
                element.accessibilityHint = "Shows the keyboard"
                element.accessibilityFrameInContainerSpace = bounds
                accessibilityRows = [element]
            } else {
                accessibilityRows = elements
            }
            return accessibilityRows
        }
        set {}
    }

    private final class RowElement: UIAccessibilityElement {
        override func accessibilityActivate() -> Bool {
            (accessibilityContainer as? UIView)?.becomeFirstResponder() ?? false
        }
    }
}

extension TerminalView: UIEditMenuInteractionDelegate {}

extension GhosttyTerminal.Snapshot.Row {
    /// Where each run of cells set as links (OSC 8) begins.
    var linkedRuns: [Int] {
        cells.indices.filter { cells[$0].linked && ($0 == 0 || !cells[$0 - 1].linked) }
    }

    /// As it reads, with the blanks between words.
    var readText: String {
        var text = cells.map { $0.width == .spacer ? "" : $0.attributes.invisible || $0.text.isEmpty ? " " : $0.text }.joined()
        while text.last?.isWhitespace == true { text.removeLast() }
        return text
    }
}
