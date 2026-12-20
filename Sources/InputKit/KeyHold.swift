import Foundation
import RFBKit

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

    public init() {}

    /// The Hold button was tapped: off → armed → off, or release the held key.
    public mutating func toggle() -> [ClientMessage] {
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
    public mutating func capture(_ messages: [ClientMessage], label: String) -> [ClientMessage]? {
        guard state == .armed else { return nil }
        var keysyms: [UInt32] = []
        for case .keyEvent(true, let keysym) in messages where !keysyms.contains(keysym) {
            keysyms.append(keysym)
        }
        guard !keysyms.isEmpty else { return [] } // nothing typable (an emoji with no keysym): stay armed
        state = .holding(keysyms: keysyms, label: label)
        return keysyms.map { .keyEvent(isDown: true, keysym: $0) }
    }

    /// Releases the held key (in reverse order, so Shift comes up last) and turns Hold off.
    public mutating func releaseAll() -> [ClientMessage] {
        defer { state = .off }
        guard case .holding(let keysyms, _) = state else { return [] }
        return keysyms.reversed().map { .keyEvent(isDown: false, keysym: $0) }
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
