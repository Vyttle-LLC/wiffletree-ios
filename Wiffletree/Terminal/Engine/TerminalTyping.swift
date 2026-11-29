import Foundation
import GhosttyTerminal
import Observation

/// What the person types, by keyboard or by the extras row, with the row's sticky ctrl applied.
@MainActor
@Observable
final class TerminalTyping {
    enum Control { case off, armed, locked }

    private(set) var control = Control.off
    @ObservationIgnored var ask: (TerminalRequest) -> Void = { _ in }

    /// For the next key only.
    func toggleControl() {
        control = control == .off ? .armed : .off
    }

    /// For every key until it is tapped.
    func lockControl() {
        control = .locked
    }

    func letGo() {
        if control != .off { control = .off }
    }

    func press(_ key: Key, modifiers: Modifiers = [], action: KeyInput.Action = .press) {
        press(KeyInput(key, action: action, modifiers: modifiers))
    }

    /// Returns the key as it was pressed, with ctrl applied, for its repeats.
    @discardableResult
    func press(_ input: KeyInput) -> KeyInput {
        var input = input
        if control != .off { input.modifiers.insert(.control) }
        used()
        ask(.key(input))
        return input
    }

    /// Text as a keyboard or an input method gives it. More than one line at once was not typed,
    /// so it is asked about as a paste is.
    func type(_ text: String) {
        switch text {
        case "": return
        case "\n", "\r": return press(.enter)
        case "\t": return press(.tab)
        default: break
        }
        if text.contains(where: \.isNewline) { return ask(.paste(text, confirmed: false)) }
        guard control != .off, text.unicodeScalars.count == 1, let scalar = text.unicodeScalars.first else {
            used()
            return ask(.text(text))
        }
        used()
        ask(.key(Self.control(scalar)))
    }

    /// A character held with Control, whatever its case.
    static func control(_ scalar: Unicode.Scalar, modifiers: Modifiers = []) -> KeyInput {
        let lower = scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar
        return KeyInput(
            .character(lower), modifiers: modifiers.union(.control), text: String(Character(lower)), unshifted: lower)
    }

    private func used() {
        if control == .armed { control = .off }
    }
}
