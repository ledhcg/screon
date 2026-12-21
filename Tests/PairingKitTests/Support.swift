import CryptoKit
import Foundation
import Testing
@testable import PairingKit

/// Deterministic generator so a failing fuzz case can be reproduced from its seed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func data(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &self) })
    }
}

extension Data {
    /// A copy with one bit flipped at `index`.
    func flipping(_ index: Int) -> Data {
        var copy = self
        copy[copy.startIndex + index] ^= 0x01
        return copy
    }
}

/// Sends one record each way and checks both arrive.
func expectWorkingChannels(_ first: inout SecureChannel, _ second: inout SecureChannel) throws {
    let ping = Data("ping".utf8), pong = Data("pong".utf8)
    #expect(try second.opener.feed(first.sealer.seal(ping)) == [ping])
    #expect(try first.opener.feed(second.sealer.seal(pong)) == [pong])
}

/// Truncated, extended, empty and wrong-type variants of a valid message.
func malformedVariants(of message: Data, typeIndex: Int) -> [Data] {
    var wrongType = message
    wrongType[typeIndex] = 0x7F
    return [Data(), message.dropLast(), message + [0], wrongType, Data(repeating: 0, count: 4096)]
}

/// A full optical pairing between two fresh devices.
struct OpticalFixture {
    let scannerIdentity = SoftwareIdentity()
    let displayIdentity = SoftwareIdentity()
    var responder: PairingResponder
    var initiator: PairingInitiator

    init(scannerName: String = "alice's iPhone", displayName: String = "mac.local") throws {
        responder = try PairingResponder(identity: displayIdentity, name: displayName)
        initiator = try PairingInitiator(
            secret: responder.secret, expectedFingerprint: responder.fingerprint, expectedCommitment: responder.commitment,
            identity: scannerIdentity, name: scannerName
        )
    }
}
