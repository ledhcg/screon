import CryptoKit
import Foundation
import Testing
@testable import PairingKit

@Suite("Short-code pairing")
struct ShortCodePairingTests {
    let phoneIdentity = SoftwareIdentity()
    let macIdentity = SoftwareIdentity()

    func machines() throws -> (ShortCodeInitiator, ShortCodeResponder) {
        (try ShortCodeInitiator(identity: phoneIdentity, name: "alice's iPad"), try ShortCodeResponder(identity: macIdentity, name: "mac.local"))
    }

    @Test func bothSidesShowTheSameCodeAndPair() throws {
        var (initiator, responder) = try machines()
        let hello = try initiator.hello()
        #expect(hello.count == 37)
        let key = try responder.receiveHello(hello)
        #expect(key.count == 49)
        #expect(initiator.shortCode == nil)
        let reveal = try initiator.receiveKey(key)
        #expect(reveal.count == 49)
        #expect(responder.shortCode == nil)
        try responder.receiveReveal(reveal)

        let code = try #require(initiator.shortCode)
        #expect(code == responder.shortCode)
        #expect(code.count == 6)
        #expect(code.allSatisfy { $0.isASCII && $0.isNumber })

        let identity = try initiator.confirm()
        try responder.confirm()
        var (reply, macSide) = try responder.receiveIdentity(identity)
        var phoneSide = try initiator.receiveIdentity(reply)
        #expect(macSide.peer.publicKey == phoneIdentity.publicKey)
        #expect(macSide.peer.name == "alice's iPad")
        #expect(phoneSide.peer.publicKey == macIdentity.publicKey)
        #expect(initiator.phase == .succeeded)
        #expect(responder.phase == .succeeded)
        try expectWorkingChannels(&phoneSide.channel, &macSide.channel)
    }

    @Test func codeIsStableAndAlwaysSixDigits() throws {
        let first = Ephemeral(), second = Ephemeral()
        let transcript = sha256(Data("transcript".utf8))
        let code = ShortCodeWire.shortCode(shared: try first.agree(with: second.publicKey), transcript: transcript)
        #expect(code == ShortCodeWire.shortCode(shared: try second.agree(with: first.publicKey), transcript: transcript))
        #expect(code != ShortCodeWire.shortCode(shared: try first.agree(with: second.publicKey), transcript: sha256(Data("other".utf8))))
        for round in 0..<200 {
            let digits = ShortCodeWire.shortCode(
                shared: try first.agree(with: second.publicKey), transcript: sha256(Data("round \(round)".utf8))
            )
            #expect(digits.count == 6 && digits.allSatisfy { ("0"..."9").contains($0) })
        }
    }

    @Test func nothingIdentifyingIsSentBeforeConfirmation() throws {
        var (initiator, responder) = try machines()
        #expect(throws: PairingError.unexpectedMessage) { try initiator.confirm() }
        (initiator, responder) = try machines()
        let reveal = try initiator.receiveKey(responder.receiveHello(initiator.hello()))
        #expect(!reveal.contains(phoneIdentity.publicKey.dropFirst()))
        #expect(throws: PairingError.unexpectedMessage) { try responder.confirm() } // no code to confirm yet
    }

    @Test func identityThatArrivesBeforeTheLocalUserConfirmedWaits() throws {
        var (initiator, responder) = try machines()
        try responder.receiveReveal(initiator.receiveKey(responder.receiveHello(initiator.hello())))
        let identity = try initiator.confirm()
        #expect(throws: PairingError.notConfirmed) { try responder.receiveIdentity(identity) }
        #expect(responder.phase == .inProgress)
        try responder.confirm()
        #expect(responder.isConfirmed)
        let reply = try responder.receiveIdentity(identity).reply
        #expect(try initiator.receiveIdentity(reply).peer.name == "mac.local")
    }

    /// A man in the middle runs an honest handshake with each side. The two users see different codes
    /// (they coincide with probability 10^-6, which this test accepts as its false-failure rate).
    @Test func manInTheMiddleShowsDifferentCodes() throws {
        var (initiator, responder) = try machines()
        let mallory = SoftwareIdentity()
        var towardPhone = try ShortCodeResponder(identity: mallory, name: "mac.local")
        var towardMac = try ShortCodeInitiator(identity: mallory, name: "alice's iPad")

        let phoneReveal = try initiator.receiveKey(towardPhone.receiveHello(initiator.hello()))
        try towardPhone.receiveReveal(phoneReveal)
        try responder.receiveReveal(towardMac.receiveKey(responder.receiveHello(towardMac.hello())))

        #expect(initiator.shortCode == towardPhone.shortCode)
        #expect(responder.shortCode == towardMac.shortCode)
        #expect(initiator.shortCode != responder.shortCode)
    }

    /// Once the responder's key is known the attacker would like to pick a better key of its own: the commitment forbids it.
    @Test func swappingTheInitiatorKeyAfterTheCommitFails() throws {
        var (initiator, responder) = try machines()
        let reveal = try initiator.receiveKey(responder.receiveHello(initiator.hello()))
        let swapped = [0x23] + Ephemeral().publicKey + reveal.suffix(16)
        #expect(throws: PairingError.commitmentMismatch) { try responder.receiveReveal(Data(swapped)) }
        #expect(responder.phase == .failed)
        #expect(responder.shortCode == nil)

        var (second, secondResponder) = try machines()
        let honest = try second.receiveKey(secondResponder.receiveHello(second.hello()))
        #expect(throws: PairingError.commitmentMismatch) { try secondResponder.receiveReveal(honest.flipping(48)) } // nonce
    }

    @Test func malformedMessagesAreRejected() throws {
        var (source, sourceResponder) = try machines()
        let hello = try source.hello()
        let key = try sourceResponder.receiveHello(hello)
        let reveal = try source.receiveKey(key)

        var wrongMagic = hello
        wrongMagic[1] = 0
        for message in malformedVariants(of: hello, typeIndex: 4) + [wrongMagic] {
            var responder = try ShortCodeResponder(identity: macIdentity, name: "mac.local")
            #expect(throws: PairingError.self) { try responder.receiveHello(message) }
            #expect(responder.phase == .failed)
        }
        for message in malformedVariants(of: key, typeIndex: 0) {
            var initiator = try ShortCodeInitiator(identity: phoneIdentity, name: "alice's iPad")
            _ = try initiator.hello()
            #expect(throws: PairingError.self) { try initiator.receiveKey(message) }
            #expect(initiator.shortCode == nil)
        }
        for message in malformedVariants(of: reveal, typeIndex: 0) {
            var (initiator, responder) = try machines()
            _ = try responder.receiveHello(initiator.hello())
            #expect(throws: PairingError.self) { try responder.receiveReveal(message) }
        }
    }

    @Test func tamperedIdentityMessagesAreRejected() throws {
        var (initiator, responder) = try machines()
        try responder.receiveReveal(initiator.receiveKey(responder.receiveHello(initiator.hello())))
        let identity = try initiator.confirm()
        try responder.confirm()
        #expect(throws: PairingError.authenticationFailed) { try responder.receiveIdentity(identity.flipping(50)) }
        #expect(throws: PairingError.finished) { try responder.receiveIdentity(identity) }

        var (second, secondResponder) = try machines()
        try secondResponder.receiveReveal(second.receiveKey(secondResponder.receiveHello(second.hello())))
        let secondIdentity = try second.confirm()
        try secondResponder.confirm()
        let reply = try secondResponder.receiveIdentity(secondIdentity).reply
        #expect(throws: PairingError.authenticationFailed) { try second.receiveIdentity(reply.flipping(20)) }
    }

    @Test func opticalAndShortCodeMessagesDoNotCross() throws {
        var (initiator, responder) = try machines()
        var optical = try OpticalFixture()
        #expect(throws: PairingError.unexpectedMessage) { try responder.receiveHello(optical.initiator.hello()) }
        #expect(throws: PairingError.unexpectedMessage) { try optical.responder.receiveHello(initiator.hello()) }
    }

    @Test func outOfOrderCallsFail() throws {
        var (initiator, responder) = try machines()
        #expect(throws: PairingError.unexpectedMessage) { try initiator.receiveKey(Data(count: 49)) }
        #expect(throws: PairingError.unexpectedMessage) { try responder.receiveReveal(Data(count: 49)) }
        (initiator, responder) = try machines()
        #expect(throws: PairingError.unexpectedMessage) { try responder.receiveIdentity(Data(count: 200)) }
        #expect(throws: PairingError.unexpectedMessage) { try initiator.receiveIdentity(Data(count: 200)) }
    }
}
