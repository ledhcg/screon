import CoreGraphics
import Foundation

/// Direction of a three-finger swipe on an iPad screen, mapped to macOS Mission Control / Spaces shortcuts.
public enum ThreeFingerDirection: String, Sendable, Equatable, CaseIterable {
    case up, down, left, right
}

/// Classifies a three-finger swipe into a macOS shortcut (`⌃↑` Mission Control, `⌃↓` Application Windows, `⌃→` next Space, `⌃←` previous Space).
///
/// Pure logic: feeds incremental or cumulative translation from a 3-finger pan recognizer and triggers at most once per gesture.
/// iPadOS reserves 4- and 5-finger swipes for app switching and Home, and `ScreonView` opts out of 3-finger text-editing gestures
/// (`editingInteractionConfiguration = .none`), so 3-finger swipes do not collide with system gestures or existing 1-/2-finger controls.
public struct ThreeFingerSwipe: Sendable, Equatable {
    /// Minimum travel along the dominant axis (points) before triggering.
    public var threshold: Double
    /// Dominant axis must exceed the perpendicular axis by at least this ratio.
    public var dominanceRatio: Double
    public private(set) var hasTriggered = false

    public init(threshold: Double = 48.0, dominanceRatio: Double = 1.5) {
        self.threshold = threshold
        self.dominanceRatio = dominanceRatio
    }

    public mutating func began() {
        hasTriggered = false
    }

    public mutating func changed(translation: CGPoint) -> [InputIntent] {
        guard !hasTriggered else { return [] }
        guard let direction = classify(translation: translation) else { return [] }
        hasTriggered = true
        return Self.intents(for: direction)
    }

    public mutating func ended() {
        hasTriggered = false
    }

    public func classify(translation: CGPoint) -> ThreeFingerDirection? {
        guard translation.x.isFinite, translation.y.isFinite else { return nil }
        let ax = abs(translation.x)
        let ay = abs(translation.y)
        if ay >= threshold, ay >= ax * dominanceRatio {
            return translation.y < 0 ? .up : .down
        }
        if ax >= threshold, ax >= ay * dominanceRatio {
            return translation.x < 0 ? .left : .right
        }
        return nil
    }

    /// Mac shortcut sequence for a three-finger swipe direction (Control down, arrow tap, Control up).
    public static func intents(for direction: ThreeFingerDirection) -> [InputIntent] {
        let arrow: VirtualKey = switch direction {
        case .up: .up       // Mission Control (⌃↑)
        case .down: .down   // Application Windows (⌃↓)
        case .left: .right  // Next Space (⌃→, natural swipe direction)
        case .right: .left  // Previous Space (⌃←, natural swipe direction)
        }
        let control = StickyModifier.control
        return [
            .key(control.keysym, macKeyCode: control.macKeyCode, isDown: true),
            .key(arrow.keysym, macKeyCode: arrow.macKeyCode, isDown: true),
            .key(arrow.keysym, macKeyCode: arrow.macKeyCode, isDown: false),
            .key(control.keysym, macKeyCode: control.macKeyCode, isDown: false),
        ]
    }
}
