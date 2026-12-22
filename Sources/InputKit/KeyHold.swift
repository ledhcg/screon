import Foundation

/// The "Hold" button of the extra-keys bar: tap Hold, then any key (from the on-screen keyboard or the extra-keys bar), and that key stays
/// **down** on the Mac until Hold is tapped again. For what a touch screen cannot do otherwise: Space held while dragging to pan a canvas,
/// an arrow or letter held in a game, Option held while dragging a file to copy it.
///
/// Modifier keys have their own sticky/lock behavior (`ModifierKeys`); this is for every other key. The held key is not auto-repeated,
/// which is what holding is for (Space-drag, games read the key state); typing a repeated character is what the keyboard is for.
public struct KeyHold: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case off
        /// Waiting for the key to hold.
        case armed
        /// These keysyms are down on the Mac, in the order they were pressed. `label` is what the button shows.
        case holding(keysyms: [UInt32], label: String)
    }

    public private(set) var state = State.off
    /// The held keys as they were pressed, so the release carries the same Mac key code as the press.
    private var held: [KeyStroke] = []

    public init() {}

    /// The Hold button was tapped: off → armed → off, or release the held key.
    public mutating func toggle() -> [InputIntent] {
        switch state {
        case .off:
            state = .armed
            return []
        case .armed:
            state = .off
            return []
        case .holding:
            return releaseAll()
        }
    }

    /// When armed, turns the messages of one key tap (presses and releases, possibly with Shift for a capital) into presses only and remembers
    /// them; returns what to send instead. `nil` when not armed: send `messages` unchanged.
    public mutating func capture(_ messages: [InputIntent], label: String) -> [InputIntent]? {
        guard state == .armed else { return nil }
        var strokes: [KeyStroke] = []
        for message in messages {
            let pressed: [KeyStroke] = switch message {
            case .key(let stroke) where stroke.isDown: [stroke]
            // The on-screen keyboard sends characters, not keys: hold the keys that type them.
            case .text(let text): KeyboardState.typingKeysyms(text).map { KeyStroke(keysym: $0, isDown: true) }
            default: []
            }
            for stroke in pressed where !strokes.contains(where: { $0.keysym == stroke.keysym }) { strokes.append(stroke) }
        }
        guard !strokes.isEmpty else { return [] } // nothing typable (an emoji with no keysym): stay armed
        held = strokes
        state = .holding(keysyms: strokes.map(\.keysym), label: label)
        return strokes.map(InputIntent.key)
    }

    /// Releases the held key (in reverse order, so Shift comes up last) and turns Hold off.
    public mutating func releaseAll() -> [InputIntent] {
        defer { state = .off; held = [] }
        return held.reversed().map { .key($0.keysym, macKeyCode: $0.macKeyCode, isDown: false) }
    }

    /// Short label for a typed character: visible symbols for the invisible ones.
    public static func label(forTyped text: String) -> String {
        switch text {
        case " ": "␣"
        case "\n", "\r": "⏎"
        case "\t": "⇥"
        default: text
        }
    }

    /// Label shown for Backspace (the on-screen keyboard's delete key).
    public static let backspaceLabel = "⌫"
}

extension VirtualKey {
    /// Short symbol shown on the extra-keys bar and on the Hold button while this key is held.
    public var symbol: String {
        switch self {
        case .escape: "esc"
        case .tab: "tab"
        case .left: "←"
        case .up: "↑"
        case .right: "→"
        case .down: "↓"
        case .home: "home"
        case .end: "end"
        case .pageUp: "pg↑"
        case .pageDown: "pg↓"
        case .forwardDelete: "del"
        }
    }
}
