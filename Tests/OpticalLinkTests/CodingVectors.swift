/// Reed-Solomon parity computed by an independent Python reference (no log tables: carry-less multiply and polynomial long
/// division over GF(256) with polynomial 0x11D, first consecutive root 2^0). Synthetic data, random seed 7.
let reedSolomonVectors: [(data: String, parity: String)] = [
    ("a54dca182530bb1d6d132cded623", "4a6ded1bb4dacd7551e1919d1c57"),
    ("7b2ed91e3f721fcb1971174494d6", "ed59d1cfad1b953ebe0a6b6cd0a6"),
    ("493c9d5c3460be31201e69fedaa0", "4e6cd500d005d099329eeeb71c3e"),
]

/// The worked example of the QR code specification literature: "HELLO WORLD" as a version 1-M symbol.
let qrDataCodewords: [UInt8] = [32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236, 17, 236, 17]
let qrErrorCodewords: [UInt8] = [196, 35, 39, 119, 235, 215, 231, 226, 93, 23]

func bytes(hex: String) -> [UInt8] {
    var result: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index..<next], radix: 16) ?? 0)
        index = next
    }
    return result
}

/// Deterministic test randomness, so a failure reproduces.
struct TestRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func syntheticMessage(seed: UInt64, role: PairingMessage.Role = .mac) -> PairingMessage {
    var random = TestRandom(seed: seed)
    func field(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8.random(in: 0...255, using: &random) } }
    // Lengths are the format's own constants, so this cannot throw.
    return try! PairingMessage(role: role, secret: field(16), rendezvous: field(4), fingerprint: field(16), commitment: field(16))
}

import OpticalLink
