/// What the hidden signal should say at one instant: a value in -1...1 for every data bit and for the synchronisation pattern.
public struct VeilSignal: Sendable {
    var data = [Float](repeating: 0, count: VeilLayout.dataBits)
    var sync: Float = 0

    public init() {}
}

/// Turns a pairing message into the endless sequence of symbols an orb hides.
public struct VeilTransmitter: Sendable {
    /// Symbols per second. Both ends only have to agree loosely: the scanner needs no clock.
    static let symbolRate = 8.0
    /// Share of each symbol spent changing over from the one before.
    static let fade = 0.35

    /// Strength a code starts with: the four chips of a bit differ in redness by this much on average.
    static let faint: Float = 0.06
    /// Strength reached when nobody has read the code for a while (a bad camera, a bright room). Still far from visible.
    static let firm: Float = 0.12

    public let message: PairingMessage
    private let symbols: [[Float]]

    public init(message: PairingMessage) {
        self.message = message
        let bytes = VeilFrame.pack(message)
        symbols = (0..<VeilFrame.seedCount).map { seed in
            var block = [UInt8](repeating: 0, count: VeilFrame.blockLength)
            for source in 0..<VeilFrame.sourceBlocks where VeilFrame.subsets[seed] >> UInt16(source) & 1 == 1 {
                for byte in block.indices { block[byte] ^= bytes[source * VeilFrame.blockLength + byte] }
            }
            return VeilFrame.encode(seed: UInt8(seed), block: block)
        }
    }

    /// Fills `signal` for `time` seconds. Does not allocate.
    public func signal(at time: Double, into signal: inout VeilSignal) {
        let position = max(0, time) * Self.symbolRate, index = position.rounded(.down)
        let linear = min(1, (position - index) / Self.fade), mix = Float(linear * linear * (3 - 2 * linear))
        let current = Int(index.truncatingRemainder(dividingBy: Double(symbols.count * 2)))
        let before = symbols[(current + symbols.count - 1) % symbols.count], now = symbols[current % symbols.count]
        for bit in signal.data.indices { signal.data[bit] = before[bit] * (1 - mix) + now[bit] * mix }
        // The pattern turns over with every symbol. Its average over time is nothing, so it leaves no standing image for an eye to
        // find, and the scanner can tell by the sign which pictures belong to the same symbol.
        signal.sync = (current % 2 == 0 ? 1 : -1) * (2 * mix - 1)
    }

    /// How firmly to draw a code that has been on screen for `age` seconds: faint for the usual quick scan, then slowly firmer.
    ///
    /// Most scans are over before the rise begins. Nebula starts a little firmer: its pinks and blues differ in redness by themselves in a
    /// way that hides the code best, from the scanner too.
    public static func strength(age: Double, palette: OrbPalette) -> Float {
        let start = palette == .nebula ? faint * 1.3 : faint
        return start + (firm - start) * Float(min(1, max(0, (age - 2) / 6)))
    }
}
