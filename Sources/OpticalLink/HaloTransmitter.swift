import Foundation

/// When symbols change. Both ends only need to agree on the rate loosely: the scanner decodes any camera frame that falls
/// in the steady part of a symbol and discards the ones caught mid-fade.
public enum HaloTimeline {
    /// Symbols per second. Slow enough that a 30 fps camera sees each steady symbol at least three times.
    public static let symbolRate = 6.0
    /// Share of each symbol spent cross-fading from the previous one.
    public static let fadeFraction = 0.4

    /// The symbol on screen at `time` and how far the fade into it has come (0...1).
    public static func position(at time: Double) -> (index: Int, mix: Double, phase: Double) {
        let position = max(0, time) * symbolRate
        let index = position.rounded(.down)
        let phase = position - index
        let linear = min(1, phase / fadeFraction)
        return (Int(index), linear * linear * (3 - 2 * linear), phase)
    }
}

/// Turns a pairing message into the endless sequence of frames a screen shows.
public struct HaloTransmitter: Sendable {
    public let message: PairingMessage
    private let frames: [HaloFrame]

    public init(message: PairingMessage) {
        self.message = message
        let bytes = message.encoded()
        let source = (0..<Fountain.sourceBlocks).map { index in
            Array(bytes[(index * HaloFrame.blockLength)..<((index + 1) * HaloFrame.blockLength)])
        }
        frames = (0..<Fountain.seedCount).map { seed in
            HaloFrame(seed: UInt8(seed), block: Fountain.block(seed: UInt8(seed), source: source))
        }
    }

    /// Frame number `index` of the sequence. The sequence repeats every 31 frames.
    public func frame(at index: Int) -> HaloFrame {
        frames[((index % frames.count) + frames.count) % frames.count]
    }

    /// Fills `levels` with what the cells should look like at `time` seconds. Does not allocate.
    public func levels(at time: Double, into levels: inout HaloLevels) {
        let position = HaloTimeline.position(at: time)
        levels.set(from: frame(at: position.index - 1), to: frame(at: position.index), mix: Float(position.mix))
    }
}
