import GhosttyTerminal
import UIKit

/// A key of a hardware keyboard that the terminal takes itself. What types plain text goes to the
/// text system instead, which input methods and layouts need, and ⌘ is the app's.
struct HardwareKey {
    private let key: Key
    private let modifiers: Modifiers
    private let scalar: Unicode.Scalar?

    @MainActor init?(_ key: UIKey) {
        self.init(
            code: key.keyCode, flags: key.modifierFlags, unmodified: key.charactersIgnoringModifiers)
    }

    init?(code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags, unmodified: String) {
        guard !flags.contains(.command) else { return nil }
        var modifiers: Modifiers = []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.alternate) { modifiers.insert(.option) }
        self.modifiers = modifiers
        if let named = Self.named[code] {
            (key, scalar) = (named, nil)
        } else if code.rawValue >= UIKeyboardHIDUsage.keyboardF1.rawValue, code.rawValue <= UIKeyboardHIDUsage.keyboardF12.rawValue {
            (key, scalar) = (.function(code.rawValue - UIKeyboardHIDUsage.keyboardF1.rawValue + 1), nil)
        } else if flags.contains(.control), unmodified.unicodeScalars.count == 1, let first = unmodified.unicodeScalars.first,
                  let lower = first.properties.lowercaseMapping.unicodeScalars.first {
            (key, scalar) = (.character(lower), lower)
        } else {
            return nil
        }
    }

    func input(_ action: KeyInput.Action) -> KeyInput {
        KeyInput(key, action: action, modifiers: modifiers, text: scalar.map { String(Character($0)) } ?? "", unshifted: scalar)
    }

    private static let named: [UIKeyboardHIDUsage: Key] = [
        .keyboardEscape: .escape, .keyboardTab: .tab, .keyboardReturnOrEnter: .enter, .keypadEnter: .enter,
        .keyboardDeleteOrBackspace: .backspace, .keyboardDeleteForward: .delete, .keyboardInsert: .insert,
        .keyboardHome: .home, .keyboardEnd: .end, .keyboardPageUp: .pageUp, .keyboardPageDown: .pageDown,
        .keyboardUpArrow: .up, .keyboardDownArrow: .down, .keyboardLeftArrow: .left, .keyboardRightArrow: .right
    ]
}
