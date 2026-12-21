/// Checksums that catch what the error-correcting code let through. They detect accidents, not attackers: the pairing
/// handshake is what authenticates a scanned code.
enum Checksum {
    /// CRC-16/CCITT-FALSE: polynomial 0x1021, initial value 0xFFFF, no reflection. Check value for "123456789" is 0x29B1.
    static func crc16(_ bytes: some Sequence<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1
            }
        }
        return crc
    }

    /// 10-bit CRC with the CRC-10/ATM polynomial (0x233) and an all-ones initial value, so an all-zero frame does not check out.
    static func crc10(_ bytes: some Sequence<UInt8>) -> UInt16 {
        var crc: UInt16 = 0x3FF
        for byte in bytes {
            crc ^= UInt16(byte) << 2
            for _ in 0..<8 {
                crc = crc & 0x200 != 0 ? ((crc << 1) ^ 0x233) & 0x3FF : (crc << 1) & 0x3FF
            }
        }
        return crc
    }
}

/// Small deterministic generator (SplitMix64). It shapes particles and the whitening mask; it is never used for secrets.
struct SplitMix64: Sendable {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in 0..<1.
    mutating func unit() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    /// Roughly bell-shaped in -1...1 (sum of two uniforms).
    mutating func triangular() -> Double {
        unit() + unit() - 1
    }
}
