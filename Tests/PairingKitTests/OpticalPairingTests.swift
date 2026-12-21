import CryptoKit
import Foundation
import Testing
@testable import PairingKit

@Suite("Optical pairing")
struct OpticalPairingTests {
    @Test func bothSidesAgreeOnIdentitiesAndChannels() throws {
        var fixture = try OpticalFixture()
        let hello = try fixture.initiator.hello()
        let confirmation = try fixture.responder.receiveHello(hello)
        let identity = try fixture.initiator.receiveConfirmation(confirmation)
        var (reply, displaySide) = try fixture.responder.receiveIdentity(identity)
        var scannerSide = try fixture.initiator.receiveIdentity(reply)

        #expect(displaySide.peer == (try PeerIdentity(publicKey: fixture.scannerIdentity.publicKey, name: "alice's iPhone")))
        #expect(scannerSide.peer == (try PeerIdentity(publicKey: fixture.displayIdentity.publicKey, name: "mac.local")))
        #expect(fixture.initiator.phase == .succeeded)
        #expect(fixture.responder.phase == .succeeded)
        try expectWorkingChannels(&scannerSide.channel, &displaySide.channel)
    }

    @Test func messagesHaveTheDocumentedSizes() throws {
        var fixture = try OpticalFixture(scannerName: "", displayName: String(repeating: "m", count: 64))
        let hello = try fixture.initiator.hello()
        #expect(hello.count == 37)
        #expect(hello.prefix(5) == Data("SLK1".utf8) + [0x01])
        let confirmation = try fixture.responder.receiveHello(hello)
        #expect(confirmation.count == 65)
        let identity = try fixture.initiator.receiveConfirmation(confirmation)
        #expect(identity.count == 1 + 32 + 130 + 16)
        let reply = try fixture.responder.receiveIdentity(identity).reply
        #expect(reply.count == 1 + 194 + 16)
    }

    @Test func codeFieldsDescribeTheResponder() throws {
        let identity = SoftwareIdentity()
        let ephemeral = Ephemeral()
        let responder = try PairingResponder(identity: identity, name: "mac.local", secret: Data(repeating: 7, count: 16), ephemeral: ephemeral)
        #expect(responder.secret.count == 16)
        #expect(responder.fingerprint == IdentityFingerprint.of(identity.publicKey))
        #expect(responder.fingerprint.count == 16)
        #expect(responder.commitment == EphemeralCommitment.of(ephemeral.publicKey))
        #expect(responder.commitment.count == 16)
    }

    @Test func twoRespondersNeverShareASecretOrCommitment() throws {
        let identity = SoftwareIdentity()
        let first = try PairingResponder(identity: identity, name: "mac.local")
        let second = try PairingResponder(identity: identity, name: "mac.local")
        #expect(first.secret != second.secret)
        #expect(first.commitment != second.commitment)
    }

    @Test func initiatorRejectsAResponderThatDoesNotKnowTheSecret() throws {
        var fixture = try OpticalFixture()
        var initiator = try PairingInitiator(
            secret: Data(repeating: 0xAB, count: 16), expectedFingerprint: fixture.responder.fingerprint,
            expectedCommitment: fixture.responder.commitment, identity: fixture.scannerIdentity, name: "alice's iPhone"
        )
        let confirmation = try fixture.responder.receiveHello(initiator.hello())
        #expect(throws: PairingError.authenticationFailed) { try initiator.receiveConfirmation(confirmation) }
        #expect(initiator.phase == .failed)
    }

    /// An attacker on the network who never saw the screen: it completes the key agreement but derives keys from a guess.
    @Test func responderRejectsAnInitiatorThatDoesNotKnowTheSecret() throws {
        var fixture = try OpticalFixture()
        let attacker = Ephemeral()
        let hello = Data("SLK1".utf8) + [0x01] + attacker.publicKey
        let confirmation = try fixture.responder.receiveHello(hello)
        let responderKey = confirmation.dropFirst().prefix(32)
        let transcript = OpticalWire.transcript(hello: hello, responderKey: Data(responderKey))
        let keys = SessionKeys(
            shared: try attacker.agree(with: Data(responderKey)),
            salt: SessionKeys.salt(fromSecret: Data(repeating: 0, count: 16)), transcript: transcript
        )
        let payload = try IdentityExchange.payload(identity: SoftwareIdentity(), name: "mallory", role: .initiator, transcript: transcript)
        let forged = try IdentityExchange.initiatorMessage(type: 0x03, keys: keys, transcript: transcript, payload: payload)
        #expect(throws: PairingError.authenticationFailed) { try fixture.responder.receiveIdentity(forged) }
        #expect(fixture.responder.phase == .failed)
    }

    @Test func substitutedResponderKeyFailsTheCommitment() throws {
        var fixture = try OpticalFixture()
        let confirmation = try fixture.responder.receiveHello(fixture.initiator.hello())
        #expect(throws: PairingError.commitmentMismatch) { try fixture.initiator.receiveConfirmation(confirmation.flipping(5)) }
        #expect(fixture.initiator.phase == .failed)
    }

    /// Someone who photographed the code knows the secret, but cannot stand in for the displaying device: its key is not the committed one.
    @Test func knowingTheSecretIsNotEnoughToImpersonateTheDisplay() throws {
        var fixture = try OpticalFixture()
        var impostor = try PairingResponder(
            identity: SoftwareIdentity(), name: "mac.local", secret: fixture.responder.secret, ephemeral: Ephemeral()
        )
        let confirmation = try impostor.receiveHello(fixture.initiator.hello())
        #expect(throws: PairingError.commitmentMismatch) { try fixture.initiator.receiveConfirmation(confirmation) }
    }

    @Test func responderWithAnotherIdentityFailsTheFingerprint() throws {
        var fixture = try OpticalFixture()
        var initiator = try PairingInitiator(
            secret: fixture.responder.secret, expectedFingerprint: IdentityFingerprint.of(SoftwareIdentity().publicKey),
            expectedCommitment: fixture.responder.commitment, identity: fixture.scannerIdentity, name: "alice's iPhone"
        )
        let confirmation = try fixture.responder.receiveHello(initiator.hello())
        let reply = try fixture.responder.receiveIdentity(initiator.receiveConfirmation(confirmation)).reply
        #expect(throws: PairingError.fingerprintMismatch) { try initiator.receiveIdentity(reply) }
        #expect(initiator.phase == .failed)
    }

    @Test func responderIsSingleUseAfterSuccess() throws {
        var fixture = try OpticalFixture()
        let hello = try fixture.initiator.hello()
        let identity = try fixture.initiator.receiveConfirmation(fixture.responder.receiveHello(hello))
        _ = try fixture.responder.receiveIdentity(identity)
        #expect(throws: PairingError.finished) { try fixture.responder.receiveHello(hello) }
        #expect(throws: PairingError.finished) { try fixture.responder.receiveIdentity(identity) }
        #expect(fixture.responder.phase == .succeeded)
    }

    @Test func aSecondHelloAbortsTheAttemptInProgress() throws {
        var fixture = try OpticalFixture()
        let hello = try fixture.initiator.hello()
        let identity = try fixture.initiator.receiveConfirmation(fixture.responder.receiveHello(hello))
        #expect(fixture.responder.phase == .inProgress)
        #expect(throws: PairingError.unexpectedMessage) { try fixture.responder.receiveHello(hello) }
        #expect(fixture.responder.phase == .failed)
        #expect(throws: PairingError.finished) { try fixture.responder.receiveIdentity(identity) }
    }

    @Test func abortEndsTheAttempt() throws {
        var fixture = try OpticalFixture()
        let hello = try fixture.initiator.hello()
        fixture.responder.abort()
        #expect(fixture.responder.phase == .failed)
        #expect(throws: PairingError.finished) { try fixture.responder.receiveHello(hello) }
    }

    @Test func outOfOrderCallsFail() throws {
        var fixture = try OpticalFixture()
        #expect(throws: PairingError.unexpectedMessage) { try fixture.responder.receiveIdentity(Data(count: 180)) }
        var early = try OpticalFixture()
        #expect(throws: PairingError.unexpectedMessage) { try early.initiator.receiveConfirmation(Data(count: 65)) }
        var twice = try OpticalFixture()
        _ = try twice.initiator.hello()
        #expect(throws: PairingError.unexpectedMessage) { try twice.initiator.hello() }
        var skipped = try OpticalFixture()
        _ = try skipped.initiator.hello()
        #expect(throws: PairingError.unexpectedMessage) { try skipped.initiator.receiveIdentity(Data(count: 150)) }
    }

    @Test func replayedConfirmationIsRefused() throws {
        var fixture = try OpticalFixture()
        let confirmation = try fixture.responder.receiveHello(fixture.initiator.hello())
        _ = try fixture.initiator.receiveConfirmation(confirmation)
        #expect(throws: PairingError.unexpectedMessage) { try fixture.initiator.receiveConfirmation(confirmation) }
    }

    @Test func malformedHelloIsRejected() throws {
        var source = try OpticalFixture()
        let valid = try source.initiator.hello()
        var wrongMagic = valid
        wrongMagic[0] = 0x58
        for message in malformedVariants(of: valid, typeIndex: 4) + [wrongMagic] {
            var fixture = try OpticalFixture()
            #expect(throws: PairingError.self) { try fixture.responder.receiveHello(message) }
            #expect(fixture.responder.phase == .failed)
        }
        var fixture = try OpticalFixture()
        #expect(throws: PairingError.malformed("bad magic")) { try fixture.responder.receiveHello(wrongMagic) }
    }

    @Test func wrongFlowHelloIsUnexpected() throws {
        var fixture = try OpticalFixture()
        let resumeHello = Data("SLK1".utf8) + [0x11] + Ephemeral().publicKey
        #expect(throws: PairingError.unexpectedMessage) { try fixture.responder.receiveHello(resumeHello) }
    }

    @Test func lowOrderInitiatorKeyIsRejected() throws {
        var fixture = try OpticalFixture()
        let hello = Data("SLK1".utf8) + [0x01] + Data(count: 32)
        #expect(throws: PairingError.invalidKey) { try fixture.responder.receiveHello(hello) }
    }

    @Test func malformedConfirmationIsRejected() throws {
        var source = try OpticalFixture()
        let valid = try source.responder.receiveHello(source.initiator.hello())
        for message in malformedVariants(of: valid, typeIndex: 0) {
            var fixture = try OpticalFixture()
            _ = try fixture.initiator.hello()
            #expect(throws: PairingError.self) { try fixture.initiator.receiveConfirmation(message) }
            #expect(fixture.initiator.phase == .failed)
        }
    }

    @Test func tamperedConfirmationCodeIsRejected() throws {
        var fixture = try OpticalFixture()
        let confirmation = try fixture.responder.receiveHello(fixture.initiator.hello())
        #expect(throws: PairingError.authenticationFailed) { try fixture.initiator.receiveConfirmation(confirmation.flipping(40)) }
    }

    @Test func malformedOrTamperedInitiatorIdentityIsRejected() throws {
        func attempt(_ mutate: (Data) -> Data) throws -> (any Error)? {
            var fixture = try OpticalFixture()
            let identity = try fixture.initiator.receiveConfirmation(fixture.responder.receiveHello(fixture.initiator.hello()))
            do {
                _ = try fixture.responder.receiveIdentity(mutate(identity))
                return nil
            } catch {
                #expect(fixture.responder.phase == .failed)
                return error
            }
        }
        #expect(try attempt { $0.flipping(1) } as? PairingError == .authenticationFailed) // key confirmation
        #expect(try attempt { $0.flipping(40) } as? PairingError == .authenticationFailed) // ciphertext
        #expect(try attempt { $0.flipping($0.count - 1) } as? PairingError == .authenticationFailed) // tag
        #expect(try attempt { $0.flipping(0) } as? PairingError == .unexpectedMessage) // type
        #expect(try attempt { $0.dropLast(60) } != nil)
        #expect(try attempt { $0 + Data(count: 200) } != nil)
        #expect(try attempt { _ in Data() } != nil)
    }

    @Test func malformedOrTamperedResponderIdentityIsRejected() throws {
        func attempt(_ mutate: (Data) -> Data) throws -> (any Error)? {
            var fixture = try OpticalFixture()
            let identity = try fixture.initiator.receiveConfirmation(fixture.responder.receiveHello(fixture.initiator.hello()))
            let reply = try fixture.responder.receiveIdentity(identity).reply
            do {
                _ = try fixture.initiator.receiveIdentity(mutate(reply))
                return nil
            } catch {
                #expect(fixture.initiator.phase == .failed)
                return error
            }
        }
        #expect(try attempt { $0 } == nil)
        #expect(try attempt { $0.flipping(10) } as? PairingError == .authenticationFailed)
        #expect(try attempt { $0.flipping($0.count - 1) } as? PairingError == .authenticationFailed)
        #expect(try attempt { $0.flipping(0) } as? PairingError == .unexpectedMessage)
        #expect(try attempt { $0.dropLast(40) } != nil)
        #expect(try attempt { $0 + Data(count: 200) } != nil)
    }

    /// The initiator's own identity message, bounced back at it, must not pass as the responder's.
    @Test func reflectedIdentityIsRejected() throws {
        var fixture = try OpticalFixture()
        let identity = try fixture.initiator.receiveConfirmation(fixture.responder.receiveHello(fixture.initiator.hello()))
        let reflected = [0x04] + identity.dropFirst(33)
        #expect(throws: PairingError.authenticationFailed) { try fixture.initiator.receiveIdentity(Data(reflected)) }
    }

    @Test func invalidNamesAndSecretsAreRefusedLocally() throws {
        let identity = SoftwareIdentity()
        #expect(throws: PairingError.invalidName) { try PairingResponder(identity: identity, name: String(repeating: "n", count: 65)) }
        #expect(throws: PairingError.invalidName) { try PairingResponder(identity: identity, name: "mac\nlocal") }
        #expect(throws: PairingError.self) {
            try PairingResponder(identity: identity, name: "mac.local", secret: Data(count: 15), ephemeral: Ephemeral())
        }
        #expect(throws: PairingError.self) {
            try PairingInitiator(
                secret: Data(count: 16), expectedFingerprint: Data(count: 15), expectedCommitment: Data(count: 16),
                identity: identity, name: "alice"
            )
        }
    }

    @Test func namesWithDiacriticsSurviveTheExchange() throws {
        let name = "Máy của Lan" // Unicode test data: multi-byte UTF-8
        var fixture = try OpticalFixture(scannerName: name)
        let identity = try fixture.initiator.receiveConfirmation(fixture.responder.receiveHello(fixture.initiator.hello()))
        #expect(try fixture.responder.receiveIdentity(identity).result.peer.name == name)
    }
}

@Suite("Identity proof")
struct IdentityProofTests {
    let transcript = sha256(Data("transcript".utf8))

    @Test func roundTrip() throws {
        let identity = SoftwareIdentity()
        let payload = try IdentityExchange.payload(identity: identity, name: "alice", role: .initiator, transcript: transcript)
        let peer = try IdentityExchange.parse(payload, role: .initiator, transcript: transcript)
        #expect(peer.publicKey == identity.publicKey)
        #expect(peer.fingerprint == IdentityFingerprint.of(identity.publicKey))
    }

    @Test func proofIsBoundToRoleAndTranscript() throws {
        let payload = try IdentityExchange.payload(identity: SoftwareIdentity(), name: "alice", role: .initiator, transcript: transcript)
        #expect(throws: PairingError.authenticationFailed) {
            try IdentityExchange.parse(payload, role: .responder, transcript: transcript)
        }
        #expect(throws: PairingError.authenticationFailed) {
            try IdentityExchange.parse(payload, role: .initiator, transcript: sha256(Data("another session".utf8)))
        }
    }

    @Test func aKeyCannotBeClaimedWithoutItsSignature() throws {
        let victim = SoftwareIdentity()
        let payload = try IdentityExchange.payload(identity: SoftwareIdentity(), name: "alice", role: .initiator, transcript: transcript)
        let forged = victim.publicKey + payload.dropFirst(65)
        #expect(throws: PairingError.authenticationFailed) { try IdentityExchange.parse(forged, role: .initiator, transcript: transcript) }
    }

    @Test func renamingBreaksTheSignature() throws {
        var payload = try IdentityExchange.payload(identity: SoftwareIdentity(), name: "alice", role: .initiator, transcript: transcript)
        payload[66] = UInt8(ascii: "b")
        #expect(throws: PairingError.authenticationFailed) { try IdentityExchange.parse(payload, role: .initiator, transcript: transcript) }
    }

    @Test func hostileNameFieldsAreRejected() throws {
        let key = SoftwareIdentity().publicKey
        let signature = Data(count: 64)
        let oversized = key + [200] + Data(repeating: 0x61, count: 64) + signature
        #expect(throws: PairingError.self) { try IdentityExchange.parse(oversized, role: .initiator, transcript: transcript) }
        let lengthLie = key + [10] + Data(repeating: 0x61, count: 3) + signature
        #expect(throws: PairingError.self) { try IdentityExchange.parse(lengthLie, role: .initiator, transcript: transcript) }
        let invalidUTF8 = key + [2] + Data([0xC3, 0x28]) + signature
        #expect(throws: PairingError.invalidName) { try IdentityExchange.parse(invalidUTF8, role: .initiator, transcript: transcript) }
        let control = key + [2] + Data([0x61, 0x0A]) + signature
        #expect(throws: PairingError.invalidName) { try IdentityExchange.parse(control, role: .initiator, transcript: transcript) }
        let notAPoint = Data([0x04]) + Data(repeating: 0xFF, count: 64) + [0] + signature
        #expect(throws: PairingError.invalidKey) { try IdentityExchange.parse(notAPoint, role: .initiator, transcript: transcript) }
    }

    @Test func softwareIdentityRoundTripsItsKey() throws {
        let identity = SoftwareIdentity()
        let restored = try SoftwareIdentity(rawRepresentation: identity.rawRepresentation)
        #expect(restored.publicKey == identity.publicKey)
        #expect(identity.publicKey.count == 65)
        #expect(try identity.signature(for: Data("message".utf8)).count == 64)
        #expect(throws: PairingError.invalidKey) { try SoftwareIdentity(rawRepresentation: Data(count: 5)) }
    }
}
