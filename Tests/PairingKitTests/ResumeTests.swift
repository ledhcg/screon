import CryptoKit
import Foundation
import Testing
@testable import PairingKit

@Suite("Resume")
struct ResumeTests {
    let phoneIdentity = SoftwareIdentity()
    let macIdentity = SoftwareIdentity()

    func trusted(_ identities: SoftwareIdentity...) -> @Sendable (Data) -> Data? {
        let table = Dictionary(uniqueKeysWithValues: identities.map { (IdentityFingerprint.of($0.publicKey), $0.publicKey) })
        return { table[$0] }
    }

    func machines() throws -> (ResumeInitiator, ResumeResponder) {
        (
            try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: macIdentity.publicKey),
            try ResumeResponder(identity: macIdentity, trustedInitiatorKey: trusted(phoneIdentity))
        )
    }

    @Test func pairedDevicesReconnect() throws {
        var (initiator, responder) = try machines()
        let hello = try initiator.hello()
        #expect(hello.count == 37)
        let response = try responder.receiveHello(hello)
        #expect(response.count == 129)
        var (proof, phoneSide) = try initiator.receiveResponse(response)
        #expect(proof.count == 97)
        var macSide = try responder.receiveProof(proof)
        #expect(phoneSide.peerFingerprint == IdentityFingerprint.of(macIdentity.publicKey))
        #expect(macSide.peerFingerprint == IdentityFingerprint.of(phoneIdentity.publicKey))
        #expect(initiator.phase == .succeeded)
        #expect(responder.phase == .succeeded)
        try expectWorkingChannels(&phoneSide.channel, &macSide.channel)
    }

    @Test func eachSessionHasFreshKeys() throws {
        var (first, firstResponder) = try machines()
        var (second, secondResponder) = try machines()
        var firstResult = try first.receiveResponse(firstResponder.receiveHello(first.hello())).result
        var secondResult = try second.receiveResponse(secondResponder.receiveHello(second.hello())).result
        let record = try firstResult.channel.sealer.seal(Data("frame".utf8))
        #expect(record != (try secondResult.channel.sealer.seal(Data("frame".utf8))))
    }

    @Test func unknownInitiatorIsUntrusted() throws {
        var initiator = try ResumeInitiator(identity: SoftwareIdentity(), pinnedResponderKey: macIdentity.publicKey)
        var responder = try ResumeResponder(identity: macIdentity, trustedInitiatorKey: trusted(phoneIdentity))
        let proof = try initiator.receiveResponse(responder.receiveHello(initiator.hello())).reply
        #expect(throws: PairingError.untrustedPeer) { try responder.receiveProof(proof) }
        #expect(responder.phase == .failed)
    }

    @Test func lookupThatReturnsAnotherKeyIsUntrusted() throws {
        let other = SoftwareIdentity().publicKey
        var initiator = try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: macIdentity.publicKey)
        var responder = try ResumeResponder(identity: macIdentity, trustedInitiatorKey: { _ in other })
        let proof = try initiator.receiveResponse(responder.receiveHello(initiator.hello())).reply
        #expect(throws: PairingError.untrustedPeer) { try responder.receiveProof(proof) }
    }

    @Test func responderOtherThanThePinnedOneIsRejected() throws {
        var initiator = try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: macIdentity.publicKey)
        var impostor = try ResumeResponder(identity: SoftwareIdentity(), trustedInitiatorKey: trusted(phoneIdentity))
        let response = try impostor.receiveHello(initiator.hello())
        #expect(throws: PairingError.fingerprintMismatch) { try initiator.receiveResponse(response) }
        #expect(initiator.phase == .failed)
    }

    /// A malicious responder that drives the wire format by hand, with a proof built by `makeProof`.
    func forgedResponse(to hello: Data, makeProof: (Data) throws -> Data) throws -> Data {
        let ephemeral = Ephemeral()
        let shared = try ephemeral.agree(with: Data(hello.suffix(32)))
        let transcript = ResumeWire.transcript(hello: hello, responderKey: ephemeral.publicKey)
        let keys = SessionKeys(shared: shared, salt: Data(), transcript: transcript)
        let sealed = try SingleUseKey(keys.handshakeResponderToInitiator)
            .seal(try makeProof(transcript), authenticating: [ResumeWire.response] + transcript)
        return [ResumeWire.response] + ephemeral.publicKey + sealed
    }

    /// The attacker replays a signature the real Mac made in another session: it names the right key but another transcript.
    @Test func responderSignatureFromAnotherSessionIsRejected() throws {
        var initiator = try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: macIdentity.publicKey)
        let identity = macIdentity
        let response = try forgedResponse(to: initiator.hello()) { _ in
            try ResumeWire.proofPayload(identity: identity, role: .responder, transcript: sha256(Data("older session".utf8)))
        }
        #expect(throws: PairingError.authenticationFailed) { try initiator.receiveResponse(response) }
    }

    @Test func responderProofWithTheInitiatorRoleIsRejected() throws {
        var initiator = try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: macIdentity.publicKey)
        let identity = macIdentity
        let response = try forgedResponse(to: initiator.hello()) { transcript in
            try ResumeWire.proofPayload(identity: identity, role: .initiator, transcript: transcript)
        }
        #expect(throws: PairingError.authenticationFailed) { try initiator.receiveResponse(response) }
    }

    @Test func fingerprintOfThePinnedKeyWithAnotherSignerIsRejected() throws {
        var initiator = try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: macIdentity.publicKey)
        let pinned = IdentityFingerprint.of(macIdentity.publicKey)
        let response = try forgedResponse(to: initiator.hello()) { transcript in
            let signed = ResumeWire.signedBytes(role: .responder, transcript: transcript, fingerprint: pinned)
            return pinned + (try SoftwareIdentity().signature(for: signed))
        }
        #expect(throws: PairingError.authenticationFailed) { try initiator.receiveResponse(response) }
    }

    /// The initiator's proof from one session, re-sealed by an attacker who owns the keys of another session.
    @Test func initiatorSignatureFromAnotherSessionIsRejected() throws {
        var responder = try ResumeResponder(identity: macIdentity, trustedInitiatorKey: trusted(phoneIdentity))
        let attacker = Ephemeral()
        let hello = Data("SLK1".utf8) + [ResumeWire.hello] + attacker.publicKey
        let response = try responder.receiveHello(hello)
        let responderKey = Data(response.dropFirst().prefix(32))
        let transcript = ResumeWire.transcript(hello: hello, responderKey: responderKey)
        let keys = SessionKeys(shared: try attacker.agree(with: responderKey), salt: Data(), transcript: transcript)
        let stolen = try ResumeWire.proofPayload(identity: phoneIdentity, role: .initiator, transcript: sha256(Data("older session".utf8)))
        let proof = [ResumeWire.proof] + (try SingleUseKey(keys.handshakeInitiatorToResponder)
            .seal(stolen, authenticating: [ResumeWire.proof] + transcript))
        #expect(throws: PairingError.authenticationFailed) { try responder.receiveProof(Data(proof)) }
    }

    @Test func malformedAndTamperedMessagesAreRejected() throws {
        var (source, sourceResponder) = try machines()
        let hello = try source.hello()
        let response = try sourceResponder.receiveHello(hello)
        let proof = try source.receiveResponse(response).reply

        var wrongMagic = hello
        wrongMagic[3] = 0x32
        for message in malformedVariants(of: hello, typeIndex: 4) + [wrongMagic, Data("SLK1".utf8) + [0x11] + Data(count: 32)] {
            var responder = try ResumeResponder(identity: macIdentity, trustedInitiatorKey: trusted(phoneIdentity))
            #expect(throws: PairingError.self) { try responder.receiveHello(message) }
            #expect(responder.phase == .failed)
        }
        for message in malformedVariants(of: response, typeIndex: 0) + [response.flipping(60), response.flipping(128)] {
            var initiator = try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: macIdentity.publicKey)
            _ = try initiator.hello()
            #expect(throws: PairingError.self) { try initiator.receiveResponse(message) }
            #expect(initiator.phase == .failed)
        }
        for message in malformedVariants(of: proof, typeIndex: 0) + [proof.flipping(30), proof.flipping(96)] {
            var (initiator, responder) = try machines()
            _ = try initiator.receiveResponse(responder.receiveHello(initiator.hello()))
            #expect(throws: PairingError.self) { try responder.receiveProof(message) }
            #expect(responder.phase == .failed)
        }
    }

    @Test func messagesFromAnotherSessionAreRejected() throws {
        var (first, firstResponder) = try machines()
        var (second, secondResponder) = try machines()
        let firstResponse = try firstResponder.receiveHello(first.hello())
        _ = try secondResponder.receiveHello(second.hello())
        #expect(throws: PairingError.authenticationFailed) { try second.receiveResponse(firstResponse) }
        let firstProof = try first.receiveResponse(firstResponse).reply
        #expect(throws: PairingError.authenticationFailed) { try secondResponder.receiveProof(firstProof) }
    }

    @Test func machinesAreSingleUseAndOrdered() throws {
        var (initiator, responder) = try machines()
        #expect(throws: PairingError.unexpectedMessage) { try responder.receiveProof(Data(count: 97)) }
        #expect(throws: PairingError.finished) { try responder.receiveHello(Data(count: 37)) }
        #expect(throws: PairingError.unexpectedMessage) { try initiator.receiveResponse(Data(count: 129)) }
        #expect(throws: PairingError.finished) { try initiator.hello() }

        (initiator, responder) = try machines()
        let hello = try initiator.hello()
        let response = try responder.receiveHello(hello)
        let proof = try initiator.receiveResponse(response).reply
        _ = try responder.receiveProof(proof)
        #expect(throws: PairingError.finished) { try responder.receiveProof(proof) }
        #expect(throws: PairingError.finished) { try initiator.receiveResponse(response) }
    }

    @Test func invalidPinnedKeyIsRefused() {
        #expect(throws: PairingError.invalidKey) { try ResumeInitiator(identity: phoneIdentity, pinnedResponderKey: Data(count: 65)) }
    }
}
