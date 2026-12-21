/// What a scanner measured in one cell: the average over the cell's area.
public struct CellSample: Sendable, Equatable {
    /// Mean brightness, 0...1.
    public var luminance: Float
    /// Position on the red-green axis: `(R - G) / (R + G)`. Cyan is negative, near white or violet positive.
    public var chroma: Float

    public init(luminance: Float = 0, chroma: Float = 0) {
        self.luminance = luminance
        self.chroma = chroma
    }
}

/// Decides one frame from 224 cell samples.
///
/// Every bit is the comparison of two neighbouring cells, so screen brightness, exposure and ambient light cancel out. The size of
/// the difference is the confidence: a byte with a weak bit is handed to Reed-Solomon as an erasure, which costs half as much
/// parity as an error at an unknown place.
enum HaloFrameDecoder {
    enum Strength: Sendable { case corrected, plain }
    typealias Decoded = (seed: UInt8, block: [UInt8], strength: Strength)

    /// Below this relative brightness difference a luminance bit is not trusted. A steady symbol shows about 0.48.
    static let luminanceFloor: Float = 0.12
    /// Below this chroma difference a hue bit is not trusted. A steady symbol on a good camera shows about 0.6.
    static let hueFloor: Float = 0.10
    /// Frames whose average luminance confidence is below this are mid-fade or not a halo at all.
    static let steadyFloor: Float = 0.22
    /// Two cells that together are darker than this carry no signal.
    static let signalFloor: Float = 0.004

    static func decode(_ samples: [CellSample]) -> Decoded? {
        guard samples.count == HaloLayout.cellCount else { return nil }
        var word = [UInt8](repeating: 0, count: HaloFrame.codewordLength)
        var weakest = [Float](repeating: .infinity, count: HaloFrame.codewordLength)
        var total: Float = 0

        for pair in 0..<HaloLayout.pairCount {
            let first = samples[2 * pair], second = samples[2 * pair + 1]
            let sum = first.luminance + second.luminance
            var luminanceConfidence: Float = 0
            var hueConfidence: Float = 0
            let bit = UInt8(0x80) >> UInt8(pair & 7)
            // NaN or infinity from a hostile buffer fails these comparisons and leaves the confidences at zero.
            if sum > signalFloor, sum.isFinite {
                let difference = (first.luminance - second.luminance) / sum
                if difference < 0 { word[pair >> 3] |= bit }
                luminanceConfidence = abs(difference)
                let chroma = first.chroma - second.chroma
                if chroma.isFinite {
                    if chroma > 0 { word[HaloFrame.payloadLength + (pair >> 3)] |= bit }
                    hueConfidence = abs(chroma)
                }
            }
            total += luminanceConfidence
            weakest[pair >> 3] = min(weakest[pair >> 3], luminanceConfidence)
            weakest[HaloFrame.payloadLength + (pair >> 3)] = min(weakest[HaloFrame.payloadLength + (pair >> 3)], hueConfidence)
        }
        guard total / Float(HaloLayout.pairCount) >= steadyFloor else { return nil }

        for index in word.indices { word[index] ^= HaloFrame.mask[index] }
        var erasures: [Int] = []
        var luminanceClean = true
        for index in 0..<HaloFrame.codewordLength {
            let floor = index < HaloFrame.payloadLength ? luminanceFloor : hueFloor
            if weakest[index] < floor {
                erasures.append(index)
                if index < HaloFrame.payloadLength { luminanceClean = false }
            }
        }

        if erasures.count <= HaloFrame.code.parityCount,
           let corrected = try? HaloFrame.code.correct(word, erasures: erasures),
           let frame = HaloFrame.parse(payload: corrected[..<HaloFrame.payloadLength]) {
            // Every erasure spends one parity byte. With fewer than two left over, Reed-Solomon has filled in blanks but checked
            // nothing, so the frame is only as trustworthy as its 10-bit checksum.
            let checked = HaloFrame.code.parityCount - erasures.count >= 2
            return (frame.seed, frame.block, checked ? .corrected : .plain)
        }
        // Colour unreadable: fall back to the luminance layer alone. Only the 10-bit checksum vouches for it, so the receiver
        // asks to see the same frame twice before believing it.
        if luminanceClean, let frame = HaloFrame.parse(payload: word[..<HaloFrame.payloadLength]) {
            return (frame.seed, frame.block, .plain)
        }
        return nil
    }
}

/// Collects frames until the pairing message can be rebuilt.
///
/// Input is whatever a camera saw, so nothing here trusts it: sizes are fixed, a frame that contradicts earlier ones throws
/// everything away, and the finished message must pass its own checksum. A message that survives all that is still only a
/// candidate; the cryptographic handshake is what proves it came from the screen in front of the user.
public struct HaloReceiver: Sendable {
    public enum Event: Equatable, Sendable {
        /// Not a readable frame.
        case unreadable
        /// A valid frame that adds nothing new. The scanner is locked on.
        case repeated
        /// A valid frame that brought the message closer.
        case progress
        case complete(PairingMessage)
    }

    /// Independent frames needed.
    public static let needed = Fountain.sourceBlocks

    private var solver = Fountain.Solver()
    private var unconfirmed: (seed: UInt8, block: [UInt8])?
    private var finished: PairingMessage?

    public init() {}

    /// Independent frames collected so far, 0...5.
    public var collected: Int { solver.rank }

    public mutating func reset() {
        self = HaloReceiver()
    }

    public mutating func ingest(_ samples: [CellSample]) -> Event {
        if let finished { return .complete(finished) }
        guard let frame = HaloFrameDecoder.decode(samples) else { return .unreadable }
        return ingest(decoded: frame)
    }

    mutating func ingest(decoded frame: HaloFrameDecoder.Decoded) -> Event {
        if let finished { return .complete(finished) }
        if frame.strength == .plain {
            guard let previous = unconfirmed, previous.seed == frame.seed, previous.block == frame.block else {
                unconfirmed = (frame.seed, frame.block)
                return .unreadable
            }
        }
        switch solver.add(seed: frame.seed, block: frame.block) {
        case .redundant:
            return .repeated
        case .inconsistent:
            reset()
            return .unreadable
        case .useful:
            guard solver.rank == Self.needed else { return .progress }
            guard let bytes = solver.solved(), let message = try? PairingMessage(decoding: bytes) else {
                reset()
                return .unreadable
            }
            finished = message
            return .complete(message)
        }
    }
}
