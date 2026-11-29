import Foundation
internal import GhosttyVt

extension Terminal {
    /// The bytes for a key, empty when it sends nothing.
    public func key(_ input: KeyInput) throws -> Data {
        // The engine sends no ESC for Ctrl-[. Ctrl-X stands in for it, so that its modes and the
        // other modifiers still decide, and where that is a control character, ESC takes its place.
        if input.isControlBracket {
            var standIn = input
            (standIn.key, standIn.text, standIn.unshifted) = (.character("x"), "x", "x")
            var bytes = try encode(standIn)
            if bytes.popLast() == 0x18 { return bytes + [0x1b] }
        }
        return try encode(input)
    }

    private func encode(_ input: KeyInput) throws -> Data {
        let (encoder, event) = (engine.encoders.key, engine.encoders.keyEvent)
        // The engine wants typed text only; a control character comes from the key itself.
        let hasControl = input.text.unicodeScalars.contains {
            $0.properties.generalCategory == .control
        }
        var text = hasControl ? "" : input.text
        ghostty_key_encoder_set_from_terminal(encoder, engine.raw)
        try check(ghostty_key_event_set_action(event, input.action.code))
        try check(ghostty_key_event_set_key(event, input.key?.code ?? GHOSTTY_KEY_UNIDENTIFIED))
        try check(ghostty_key_event_set_mods(event, input.modifiers.rawValue))
        try check(ghostty_key_event_set_consumed_mods(event, input.consumed.rawValue))
        try check(
            ghostty_key_event_set_unshifted_codepoint(event, input.unshifted?.value ?? 0))
        try check(ghostty_key_event_set_composing(event, input.composing))
        // The event borrows the text, so it is encoded while the text is in place.
        return try text.withUTF8 { utf8 in
            let string = GhosttyString(ptr: utf8.baseAddress, len: utf8.count)
            try check(ghostty_key_event_set_utf8(event, string))
            return try encoded { ghostty_key_encoder_encode(encoder, event, $0, $1, $2) }
        }
    }

    /// The bytes for a mouse event, empty when the program does not want it.
    public func mouse(_ input: MouseInput) throws -> Data {
        let (encoder, event) = (engine.encoders.mouse, engine.encoders.mouseEvent)
        ghostty_mouse_encoder_set_from_terminal(encoder, engine.raw)
        var held = input.held
        ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &held)
        try check(ghostty_mouse_event_set_action(event, input.action.code))
        if let button = input.button {
            try check(ghostty_mouse_event_set_button(event, button.code))
        } else {
            try check(ghostty_mouse_event_clear_button(event))
        }
        try check(ghostty_mouse_event_set_mods(event, input.modifiers.rawValue))
        let position = GhosttyMousePosition(x: Float(bounded(input.x)), y: Float(bounded(input.y)))
        try check(ghostty_mouse_event_set_position(event, position))
        return try encoded { ghostty_mouse_encoder_encode(encoder, event, $0, $1, $2) }
    }

    /// The bytes that tell the program its terminal gained or lost focus, empty when it did not ask.
    public func focus(gained: Bool) throws -> Data {
        guard try engine.mode(.focusEvents) else { return Data() }
        let event = gained ? GHOSTTY_FOCUS_GAINED : GHOSTTY_FOCUS_LOST
        return try encoded { ghostty_focus_encode(event, $0, $1, $2) }
    }
}

extension KeyInput {
    fileprivate var isControlBracket: Bool {
        modifiers.contains(.control) && (key == .character("[") || text == "[")
    }
}

/// The engine's encoders and the event values they are given, reused for every event.
final class Encoders {
    private(set) var key: GhosttyKeyEncoder?
    private(set) var keyEvent: GhosttyKeyEvent?
    private(set) var mouse: GhosttyMouseEncoder?
    private(set) var mouseEvent: GhosttyMouseEvent?

    init() throws {
        try check(ghostty_key_encoder_new(nil, &key))
        try check(ghostty_key_event_new(nil, &keyEvent))
        try check(ghostty_mouse_encoder_new(nil, &mouse))
        try check(ghostty_mouse_event_new(nil, &mouseEvent))
        var oncePerCell = true
        ghostty_mouse_encoder_set(mouse, GHOSTTY_MOUSE_ENCODER_OPT_TRACK_LAST_CELL, &oncePerCell)
    }

    deinit {
        ghostty_mouse_event_free(mouseEvent)
        ghostty_mouse_encoder_free(mouse)
        ghostty_key_event_free(keyEvent)
        ghostty_key_encoder_free(key)
    }

    func resize(_ size: Terminal.Size) {
        var value = GhosttyMouseEncoderSize()
        value.size = MemoryLayout.size(ofValue: value)
        value.screen_width = UInt32(size.columns * size.cellWidth)
        value.screen_height = UInt32(size.rows * size.cellHeight)
        value.cell_width = UInt32(size.cellWidth)
        value.cell_height = UInt32(size.cellHeight)
        ghostty_mouse_encoder_set(mouse, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &value)
    }
}

/// A pointer position the engine can convert to an integer: the release library does not check.
func bounded(_ position: Double) -> Double {
    position.isNaN ? 0 : position.clamped(to: -1_000_000...1_000_000)
}

/// Runs an encoder with a buffer that fits nearly everything, and again with the size it asks for.
private func encoded<Byte>(
    _ encode: (UnsafeMutablePointer<Byte>?, Int, UnsafeMutablePointer<Int>) -> GhosttyResult
) throws -> Data {
    var capacity = 128
    while true {
        let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: capacity)
        defer { buffer.deallocate() }
        var length = 0
        let result = encode(buffer.baseAddress, capacity, &length)
        if result == GHOSTTY_OUT_OF_SPACE, length > capacity {
            capacity = length
            continue
        }
        try check(result)
        return Data(bytes: buffer.baseAddress!, count: length)
    }
}

extension Key {
    /// Nil for a key the engine does not know.
    fileprivate var code: GhosttyKey? {
        switch self {
        case .backspace: GHOSTTY_KEY_BACKSPACE
        case .delete: GHOSTTY_KEY_DELETE
        case .end: GHOSTTY_KEY_END
        case .enter: GHOSTTY_KEY_ENTER
        case .escape: GHOSTTY_KEY_ESCAPE
        case .home: GHOSTTY_KEY_HOME
        case .insert: GHOSTTY_KEY_INSERT
        case .pageDown: GHOSTTY_KEY_PAGE_DOWN
        case .pageUp: GHOSTTY_KEY_PAGE_UP
        case .space: GHOSTTY_KEY_SPACE
        case .tab: GHOSTTY_KEY_TAB
        case .up: GHOSTTY_KEY_ARROW_UP
        case .down: GHOSTTY_KEY_ARROW_DOWN
        case .left: GHOSTTY_KEY_ARROW_LEFT
        case .right: GHOSTTY_KEY_ARROW_RIGHT
        case .function(let number):
            (1...20).contains(number) ? GHOSTTY_KEY_F1.advanced(by: number - 1) : nil
        case .character(let character): Self.code(of: character)
        }
    }

    private static func code(of character: Unicode.Scalar) -> GhosttyKey? {
        switch character {
        case "a"..."z": GHOSTTY_KEY_A.advanced(by: Int(character.value - 97))
        case "0"..."9": GHOSTTY_KEY_DIGIT_0.advanced(by: Int(character.value - 48))
        case " ": GHOSTTY_KEY_SPACE
        case "`": GHOSTTY_KEY_BACKQUOTE
        case "\\": GHOSTTY_KEY_BACKSLASH
        case "[": GHOSTTY_KEY_BRACKET_LEFT
        case "]": GHOSTTY_KEY_BRACKET_RIGHT
        case ",": GHOSTTY_KEY_COMMA
        case "=": GHOSTTY_KEY_EQUAL
        case "-": GHOSTTY_KEY_MINUS
        case ".": GHOSTTY_KEY_PERIOD
        case "'": GHOSTTY_KEY_QUOTE
        case ";": GHOSTTY_KEY_SEMICOLON
        case "/": GHOSTTY_KEY_SLASH
        default: nil
        }
    }
}

extension GhosttyKey {
    /// The engine numbers letters, digits and function keys in order.
    fileprivate func advanced(by count: Int) -> GhosttyKey {
        GhosttyKey(rawValue: rawValue + RawValue(count))
    }
}

extension KeyInput.Action {
    fileprivate var code: GhosttyKeyAction {
        switch self {
        case .press: GHOSTTY_KEY_ACTION_PRESS
        case .repeat: GHOSTTY_KEY_ACTION_REPEAT
        case .release: GHOSTTY_KEY_ACTION_RELEASE
        }
    }
}

extension MouseInput.Action {
    fileprivate var code: GhosttyMouseAction {
        switch self {
        case .press: GHOSTTY_MOUSE_ACTION_PRESS
        case .release: GHOSTTY_MOUSE_ACTION_RELEASE
        case .move: GHOSTTY_MOUSE_ACTION_MOTION
        }
    }
}

extension MouseInput.Button {
    fileprivate var code: GhosttyMouseButton {
        switch self {
        case .left: GHOSTTY_MOUSE_BUTTON_LEFT
        case .right: GHOSTTY_MOUSE_BUTTON_RIGHT
        case .middle: GHOSTTY_MOUSE_BUTTON_MIDDLE
        case .wheelUp: GHOSTTY_MOUSE_BUTTON_FOUR
        case .wheelDown: GHOSTTY_MOUSE_BUTTON_FIVE
        case .wheelLeft: GHOSTTY_MOUSE_BUTTON_SIX
        case .wheelRight: GHOSTTY_MOUSE_BUTTON_SEVEN
        }
    }
}
