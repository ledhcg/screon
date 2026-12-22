import Foundation

/// Puts the frames the camera reads back together into the message.
///
/// The camera sees the same frame many times and, now and then, garbage that happens to pass the checksum, so a frame is taken only
/// once the same bytes were read from `confirmations` different camera images. A frame of another message (another tag or count)
/// means the Mac showed a new code: what was gathered is dropped. Memory is bounded by the frame count, at most 16.
public struct VisualCodeAssembler: Sendable {
    public let confirmations: Int
    private var tag: UInt8?
    private var count = 0
    private var accepted: [Int: Data] = [:]
    private var candidates: [Int: (payload: Data, seen: Int)] = [:]

    public init(confirmations: Int = 2) {
        self.confirmations = max(1, confirmations)
    }

    /// How many frames of the current message were taken, and how many it has. `nil` before the first one.
    public var progress: (received: Int, total: Int)? { tag == nil ? nil : (accepted.count, count) }

    public mutating func reset() {
        tag = nil
        count = 0
        accepted = [:]
        candidates = [:]
    }

    /// Adds a frame. Returns the whole message once every frame was taken.
    public mutating func add(_ frame: VisualCodeFrame) -> Data? {
        if tag != frame.sessionTag || count != frame.count { reset() }
        tag = frame.sessionTag
        count = frame.count
        if let done = accepted[frame.index] {
            // A frame already taken that now reads differently: the message changed under the same tag; start again with this one.
            if done != frame.payload { reset(); tag = frame.sessionTag; count = frame.count } else { return nil }
        }
        if let known = candidates[frame.index], known.payload == frame.payload {
            candidates[frame.index] = (known.payload, known.seen + 1)
        } else {
            candidates[frame.index] = (frame.payload, 1)
        }
        if let candidate = candidates[frame.index], candidate.seen >= confirmations {
            accepted[frame.index] = candidate.payload
            candidates[frame.index] = nil
        }
        guard accepted.count == count else { return nil }
        var message = Data()
        for index in 0..<count { message.append(accepted[index] ?? Data()) }
        reset()
        return message
    }
}
