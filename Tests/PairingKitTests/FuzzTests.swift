import CryptoKit
import Foundation
import Testing
@testable import PairingKit

/// Random bytes into every entry point: nothing may crash, and nothing that needs a key or a signature may be accepted.
@Suite("Pairing fuzz")
struct PairingFuzzTests {
    static let rounds = 400

    /// Random length up to `limit`, sometimes exactly `exact`, sometimes with the first bytes set to `prefix`.
    static func sample(_ generator: inout SplitMix64, exact: Int, prefix: Data, limit: Int = 320) -> Data {
        let length = Bool.random(using: &generator) ? exact : Int.random(in: 0...limit, using: &generator)
        var bytes = generator.data(length)
        if Bool.random(using: &generator), bytes.count >= prefix.count {
            bytes.replaceSubrange(0..<prefix.count, with: prefix)
        }
        return bytes
    }

    @Test func firstMessagesNeverCrashAndStayBounded() throws {
        var generator = SplitMix64(state: 1)
        let identity = SoftwareIdentity()
        for _ in 0..<Self.rounds {
            let types: [UInt8] = [0x01, 0x11, 0x21]
            let type = types[Int.random(in: 0..<types.count, using: &generator)]
            let message = Self.sample(&generator, exact: 37, prefix: Data("SLK1".utf8) + Data([type]))
            var optical = try PairingResponder(identity: identity, name: "mac.local")
            if let reply = try? optical.receiveHello(message) { #expect(reply.count == 65) }
            var shortCode = try ShortCodeResponder(identity: identity, name: "mac.local")
            if let reply = try? shortCode.receiveHello(message) { #expect(reply.count == 49) }
            var resume = try ResumeResponder(identity: identity, trustedInitiatorKey: { _ in nil })
            if let reply = try? resume.receiveHello(message) { #expect(reply.count == 129) }
        }
    }

    @Test func authenticatedOpticalStepsRejectNoise() throws {
        var generator = SplitMix64(state: 2)
        for _ in 0..<Self.rounds {
            var fixture = try OpticalFixture()
            let confirmation = try fixture.responder.receiveHello(fixture.initiator.hello())
            #expect(throws: PairingError.self) {
                try fixture.responder.receiveIdentity(Self.sample(&generator, exact: 200, prefix: Data([0x03])))
            }
            var copy = fixture.initiator
            #expect(throws: PairingError.self) {
                try copy.receiveConfirmation(Self.sample(&generator, exact: 65, prefix: Data([0x02])))
            }
            _ = try fixture.initiator.receiveConfirmation(confirmation)
            #expect(throws: PairingError.self) {
                try fixture.initiator.receiveIdentity(Self.sample(&generator, exact: 180, prefix: Data([0x04])))
            }
        }
    }

    @Test func authenticatedShortCodeStepsRejectNoise() throws {
        var generator = SplitMix64(state: 3)
        let identity = SoftwareIdentity()
        for _ in 0..<Self.rounds {
            var initiator = try ShortCodeInitiator(identity: identity, name: "alice")
            var responder = try ShortCodeResponder(identity: identity, name: "mac.local")
            let key = try responder.receiveHello(initiator.hello())
            var pendingResponder = responder
            #expect(throws: PairingError.self) {
                try pendingResponder.receiveReveal(Self.sample(&generator, exact: 49, prefix: Data([0x23])))
            }
            // A random responder key is a valid key: the handshake goes on, with a code the other side will not show.
            var noisyInitiator = try ShortCodeInitiator(identity: identity, name: "alice")
            _ = try noisyInitiator.hello()
            if let reveal = try? noisyInitiator.receiveKey(Self.sample(&generator, exact: 49, prefix: Data([0x22]))) {
                #expect(reveal.count == 49)
            }
            try responder.receiveReveal(initiator.receiveKey(key))
            _ = try initiator.confirm()
            try responder.confirm()
            #expect(throws: PairingError.self) {
                try responder.receiveIdentity(Self.sample(&generator, exact: 200, prefix: Data([0x24])))
            }
            #expect(throws: PairingError.self) {
                try initiator.receiveIdentity(Self.sample(&generator, exact: 180, prefix: Data([0x25])))
            }
        }
    }

    @Test func authenticatedResumeStepsRejectNoise() throws {
        var generator = SplitMix64(state: 4)
        let phone = SoftwareIdentity(), mac = SoftwareIdentity()
        let phoneKey = phone.publicKey
        for _ in 0..<Self.rounds {
            var initiator = try ResumeInitiator(identity: phone, pinnedResponderKey: mac.publicKey)
            var responder = try ResumeResponder(identity: mac, trustedInitiatorKey: { _ in phoneKey })
            _ = try responder.receiveHello(initiator.hello())
            #expect(throws: PairingError.self) {
                try initiator.receiveResponse(Self.sample(&generator, exact: 129, prefix: Data([0x12])))
            }
            #expect(throws: PairingError.self) {
                try responder.receiveProof(Self.sample(&generator, exact: 97, prefix: Data([0x13])))
            }
        }
    }

    @Test func channelRejectsNoiseAndStaysBounded() throws {
        var generator = SplitMix64(state: 5)
        for _ in 0..<Self.rounds {
            var opener = SecureChannel.Opener(key: SymmetricKey(size: .bits256))
            var accepted = 0
            do {
                for _ in 0..<8 {
                    accepted += try opener.feed(generator.data(Int.random(in: 0...3000, using: &generator))).count
                }
            } catch {
                #expect(error is PairingError)
            }
            #expect(accepted == 0)
            #expect(opener.bufferedByteCount <= 2 + SecureChannel.maxPlaintext + 16 + 3000)
        }
    }

    @Test func identityParserRejectsNoise() throws {
        var generator = SplitMix64(state: 6)
        let key = SoftwareIdentity().publicKey
        for _ in 0..<Self.rounds {
            let noise = Self.sample(&generator, exact: 140, prefix: key)
            #expect(throws: PairingError.self) {
                try IdentityExchange.parse(noise, role: .initiator, transcript: Data(count: 32))
            }
        }
    }
}
