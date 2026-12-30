import os

/// Decides when a server that says nothing is gone. Pure: time comes in as ticks (one second each in the app).
///
/// Silence alone means nothing, since an idle screen sends nothing. But when the user is controlling the Mac and no message has come for `patience` ticks,
/// the server is asked for something it must answer. Without an answer for another `patience` ticks it is gone.
final class LivenessTracker: Sendable {
    enum Step: Equatable { case nothing, ask, giveUp }

    static let patience = 5

    private struct State {
        /// Ticks since the first input nothing has followed yet; `nil` while nothing is expected.
        var waiting: Int?
        var hasAsked = false
        var isReading = false
        var hasGivenUp = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var hasGivenUp: Bool { state.withLock(\.hasGivenUp) }

    /// Input went out. `atOnce`: ask at the next tick instead of waiting for silence.
    func expectAnswer(atOnce: Bool = false) {
        state.withLock { state in
            if atOnce, !state.hasAsked {
                state.waiting = Self.patience
            } else if state.waiting == nil {
                state.waiting = 0
            }
        }
    }

    func messageBegan() {
        state.withLock { state in
            state.waiting = nil
            state.hasAsked = false
            state.isReading = true
        }
    }

    func messageEnded() { state.withLock { $0.isReading = false } }

    func tick() -> Step {
        state.withLock { state in
            guard !state.isReading, let waiting = state.waiting else { return .nothing }
            state.waiting = waiting + 1
            guard waiting + 1 >= Self.patience else { return .nothing }
            state.waiting = 0
            guard state.hasAsked else {
                state.hasAsked = true
                return .ask
            }
            state.hasGivenUp = true
            return .giveUp
        }
    }
}

extension ClientMessage {
    /// Something the user did, as opposed to the session asking for pictures.
    var isUserInput: Bool {
        switch self {
        case .keyEvent, .pointerEvent, .appleEvent: true
        default: false
        }
    }
}
