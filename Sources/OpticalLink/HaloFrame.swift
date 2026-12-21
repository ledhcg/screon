/// One symbol of a halo code: 112 luminance bits and 112 hue bits, shown together for a sixth of a second.
///
/// ```
/// codeword (28 bytes) = header (2) | block (12) | Reed-Solomon parity (14)
/// header              = seed (6 bits) | CRC-10 over seed and block (10 bits)
/// luminance layer     = header and block      (the part a washed-out camera can still read)
/// hue layer           = parity                (repairs the luminance layer when colour is readable)
/// ```
///
/// The codeword is XORed with a fixed pseudo-random mask before it is drawn, so no payload can produce a large uniform patch.
public struct HaloFrame: Equatable, Sendable {
    public static let blockLength = 12
    static let payloadLength = 14
    static let codewordLength = 28
    static let code = ReedSolomon(parityCount: 14)

    static let mask: [UInt8] = {
        var generator = SplitMix64(seed: 0x4861_6C6F_436F_6465)
        return (0..<codewordLength).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
    }()

    /// Which combination of source blocks this frame carries. See `Fountain`.
    public let seed: UInt8
    /// The masked codeword as drawn: bytes 0..<14 are the luminance layer, 14..<28 the hue layer.
    let physical: [UInt8]

    init(seed: UInt8, block: [UInt8]) {
        precondition(Int(seed) < Fountain.seedCount && block.count == Self.blockLength, "frames are built by the transmitter only")
        let crc = Checksum.crc10([seed] + block)
        let header = UInt16(seed) << 10 | crc
        let payload = [UInt8(header >> 8), UInt8(header & 0xFF)] + block
        let codeword = payload + Self.code.parity(for: payload)
        self.seed = seed
        physical = zip(codeword, Self.mask).map { $0 ^ $1 }
    }

    /// Luminance bit of a cell pair. `false`: the first cell is the bright one.
    @inline(__always)
    public func luminanceBit(_ pair: Int) -> Bool {
        physical[pair >> 3] & (0x80 >> UInt8(pair & 7)) != 0
    }

    /// Hue bit of a cell pair. `false`: the first cell is cyan and the second violet.
    @inline(__always)
    public func hueBit(_ pair: Int) -> Bool {
        physical[Self.payloadLength + (pair >> 3)] & (0x80 >> UInt8(pair & 7)) != 0
    }

    /// Reads a frame back from a repaired or hard-decided codeword. Returns nil when the header or checksum does not hold.
    static func parse(payload: ArraySlice<UInt8>) -> (seed: UInt8, block: [UInt8])? {
        guard payload.count == payloadLength else { return nil }
        let bytes = Array(payload)
        let header = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        let seed = UInt8(header >> 10)
        guard Int(seed) < Fountain.seedCount else { return nil }
        let block = Array(bytes[2...])
        guard Checksum.crc10([seed] + block) == header & 0x3FF else { return nil }
        return (seed, block)
    }
}

/// What every cell should look like at one instant: the renderer's input and the decoder's expectation.
public struct HaloLevels: Sendable {
    /// Relative brightness of the dim cell of a pair. The bright one is 1.
    public static let dimLevel: Float = 0.22

    /// Brightness per cell, `dimLevel...1`.
    public private(set) var luminance: [Float]
    /// Hue per cell: 0 is cyan, 1 is near white (violet on legacy displays).
    public private(set) var hue: [Float]

    public init() {
        luminance = [Float](repeating: Self.dimLevel, count: HaloLayout.cellCount)
        hue = [Float](repeating: 0.5, count: HaloLayout.cellCount)
    }

    /// Cross-fades from `previous` to `current`; `mix` 0 shows `previous`, 1 shows `current`. Does not allocate.
    public mutating func set(from previous: HaloFrame, to current: HaloFrame, mix: Float) {
        let dim = Self.dimLevel
        for pair in 0..<HaloLayout.pairCount {
            let luminanceBit = (previous.luminanceBit(pair) ? 1 - mix : 0) + (current.luminanceBit(pair) ? mix : 0)
            let hueBit = (previous.hueBit(pair) ? 1 - mix : 0) + (current.hueBit(pair) ? mix : 0)
            luminance[2 * pair] = dim + (1 - dim) * (1 - luminanceBit)
            luminance[2 * pair + 1] = dim + (1 - dim) * luminanceBit
            hue[2 * pair] = hueBit
            hue[2 * pair + 1] = 1 - hueBit
        }
    }
}
