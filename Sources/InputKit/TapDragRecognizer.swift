import CoreGraphics
import Foundation

/// "Tap, then drag" like a Mac trackpad with dragging enabled: tap once, put the finger back down within `window` and move it, and the
/// Mac sees **one** press-drag-release instead of a click followed by a drag.
///
/// The click of the first tap has to be held back: sent right away, the press that starts the drag would arrive within the Mac's
/// double-click interval at the same place, and macOS would treat it as the second half of a double click (in Finder that opens the
/// file instead of moving it). So a tap only becomes a click once it is clear no drag follows: the window ran out, the second touch
/// turned into a tap (then both clicks go out together, a normal double click), or some other gesture started.
///
/// Pure state machine with time passed in, so it can be tested without UIKit. The view feeds it touches and gestures and performs the
/// clicks it returns.
public struct TapDragRecognizer: Sendable, Equatable {
    /// How long after the first tap the finger may come back down and still start a drag. The Mac trackpad's own delay is similar.
    public static let defaultWindow = 0.3
    /// In direct-touch mode the second touch must land near the first tap (it is a gesture on that spot). `nil`: anywhere (trackpad mode,
    /// where finger position does not matter).
    public var maxDistance: Double?
    public var window: Double

    private enum State: Sendable, Equatable {
        case idle
        /// A click is owed for the tap at `tap`, unless a drag starts before `deadline`.
        case pending(tap: CGPoint, deadline: Double)
        /// The finger came back down in time: wait to see whether it drags (no deadline while the finger is down).
        case armed(tap: CGPoint, touch: CGPoint)
        /// Dragging with the button down.
        case dragging
    }

    private var state = State.idle

    public init(window: Double = defaultWindow, maxDistance: Double? = nil) {
        self.window = window
        self.maxDistance = maxDistance
    }

    /// A click is being held back, or a drag is in progress: the view must keep checking `expire(at:)` and must not click by itself.
    public var isBusy: Bool { state != .idle }
    public var isDragging: Bool { state == .dragging }

    /// When the held-back click becomes due, if one is waiting.
    public var deadline: Double? {
        if case .pending(_, let deadline) = state { return deadline }
        return nil
    }

    /// A one-finger tap was recognized at `point`. Returns the clicks to send now (each one a single left click at that point).
    public mutating func tap(at point: CGPoint, time: Double) -> [CGPoint] {
        switch state {
        case .idle:
            state = .pending(tap: point, deadline: time + window)
            return []
        case .pending(let first, _):
            // A tap without a touch-down in between (the view missed it): do not lose the first click.
            state = .pending(tap: point, deadline: time + window)
            return [first]
        case .armed(let first, _):
            // Second tap in a row: a double click, both clicks right away.
            state = .idle
            return [first, point]
        case .dragging:
            state = .idle
            return [point]
        }
    }

    /// A finger touched down at `point`. Returns clicks to send now (the held-back one, if this touch cannot start a drag).
    public mutating func touchDown(at point: CGPoint, time: Double) -> [CGPoint] {
        guard case .pending(let first, let deadline) = state else { return [] }
        let isNear = maxDistance.map { hypot(point.x - first.x, point.y - first.y) <= $0 } ?? true
        if time <= deadline, isNear {
            state = .armed(tap: first, touch: point)
            return []
        }
        state = .idle
        return [first]
    }

    /// A one-finger drag began. Returns where to press the button (the second touch-down point) if this drag is the "then drag" part;
    /// `nil` means it is an ordinary drag.
    public mutating func dragBegan() -> CGPoint? {
        guard case .armed(_, let touch) = state else { return nil }
        state = .dragging
        return touch
    }

    /// The drag ended. Returns `true` if it was a tap-then-drag, so the view must release the button.
    public mutating func dragEnded() -> Bool {
        guard state == .dragging else { return false }
        state = .idle
        return true
    }

    /// Time passed. Returns the held-back click once its window has run out and no finger is down.
    /// - Parameter isTouching: a finger is still on the glass (an armed second touch waits for it to lift, move or tap).
    public mutating func expire(at time: Double, isTouching: Bool) -> [CGPoint] {
        switch state {
        case .pending(let first, let deadline) where time >= deadline:
            state = .idle
            return [first]
        case .armed(let first, _) where !isTouching:
            // The second touch lifted without becoming a tap or a drag (held too long, cancelled): it was not a drag, send the click.
            state = .idle
            return [first]
        default:
            return []
        }
    }

    /// Any other gesture started (long press, two fingers, pencil, mouse): send the held-back click first, in order, and forget the drag.
    public mutating func flush() -> [CGPoint] {
        switch state {
        case .pending(let first, _), .armed(let first, _):
            state = .idle
            return [first]
        case .idle, .dragging:
            return []
        }
    }

    /// Forget everything without clicking (disconnect, input released).
    public mutating func reset() {
        state = .idle
    }
}
