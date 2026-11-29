/// A physical key.
public enum Key: Sendable, Hashable {
    case backspace, delete, end, enter, escape, home, insert, pageDown, pageUp, space, tab
    case up, down, left, right
    /// F1 to F20.
    case function(Int)
    /// A letter, digit or punctuation key, by its unshifted character.
    case character(Unicode.Scalar)
}

public struct Modifiers: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    // The engine's own bits.
    public static let shift = Modifiers(rawValue: 1 << 0)
    public static let control = Modifiers(rawValue: 1 << 1)
    public static let option = Modifiers(rawValue: 1 << 2)
    public static let command = Modifiers(rawValue: 1 << 3)
}

public struct KeyInput: Sendable, Equatable {
    public enum Action: Sendable {
        case press, `repeat`, release
    }

    public var action: Action
    /// Nil for a key the engine does not know, which then only types its text.
    public var key: Key?
    public var modifiers: Modifiers
    /// Modifiers the keyboard layout used up to produce `text`.
    public var consumed: Modifiers
    /// What the key types, if anything.
    public var text: String
    /// What the key types with no modifier.
    public var unshifted: Unicode.Scalar?
    /// An input method is composing, so the key is its own business.
    public var composing: Bool

    public init(
        _ key: Key? = nil, action: Action = .press, modifiers: Modifiers = [],
        consumed: Modifiers = [], text: String = "", unshifted: Unicode.Scalar? = nil,
        composing: Bool = false
    ) {
        self.action = action
        self.key = key
        self.modifiers = modifiers
        self.consumed = consumed
        self.text = text
        self.unshifted = unshifted
        self.composing = composing
    }
}

public struct MouseInput: Sendable, Equatable {
    public enum Action: Sendable {
        case press, release, move
    }

    public enum Button: Sendable {
        case left, right, middle, wheelUp, wheelDown, wheelLeft, wheelRight
    }

    public var action: Action
    public var button: Button?
    /// Whether any button is held, which some programs need for a move.
    public var held: Bool
    public var modifiers: Modifiers
    /// Pixels from the grid's top left.
    public var x: Double
    public var y: Double

    public init(
        _ action: Action, button: Button?, held: Bool, modifiers: Modifiers = [],
        x: Double, y: Double
    ) {
        self.action = action
        self.button = button
        self.held = held
        self.modifiers = modifiers
        self.x = x
        self.y = y
    }
}
