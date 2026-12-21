import CryptoKit
import Foundation

/// What a completed pairing gives each side: who the peer is, and an encrypted channel to it.
public struct PairingResult: Sendable {
    public let peer: PeerIdentity
    public var channel: SecureChannel
}

/// The two closing messages shared by the optical and the short-code flow: each side proves its long-term identity inside
/// the encrypted handshake.
///
/// - initiator → responder: `type | confirm_i(32) | sealed(identity)`
/// - responder → initiator: `type | sealed(identity)`
///
/// `identity = publicKey(65) | nameLength(u8 <= 64) | name | signature(64)`. The signature covers
/// `"screon-link id v1" | role | transcript | publicKey | name`: every field before the name has a fixed length, so the
/// encoding is unambiguous, and the transcript ties the proof to this handshake.
enum IdentityExchange {
    static let confirmationLength = 32
    static let minimumPayload = PeerIdentity.publicKeyLength + 1 + Signatures.length
    static let maximumPayload = minimumPayload + PeerIdentity.maximumNameLength
    static let sealedLength = (minimumPayload + SingleUseKey.tagLength)...(maximumPayload + SingleUseKey.tagLength)

    private static func signedBytes(role: Role, transcript: Data, publicKey: Data, name: Data) -> Data {
        Data("screon-link id v1".utf8) + [role.rawValue] + transcript + publicKey + name
    }

    static func payload(identity: any IdentitySigner, name: String, role: Role, transcript: Data) throws -> Data {
        let publicKey = identity.publicKey
        try PeerIdentity.validate(publicKey: publicKey)
        try PeerIdentity.validate(name: name)
        let nameBytes = Data(name.utf8)
        let signature = try Signatures.sign(
            signedBytes(role: role, transcript: transcript, publicKey: publicKey, name: nameBytes), with: identity
        )
        return publicKey + [UInt8(nameBytes.count)] + nameBytes + signature
    }

    static func parse(_ payload: Data, role: Role, transcript: Data) throws -> PeerIdentity {
        var reader = try MessageReader(payload, length: minimumPayload...maximumPayload)
        let publicKey = try reader.take(PeerIdentity.publicKeyLength)
        guard let nameLength = try reader.take(1).first.map(Int.init), nameLength <= PeerIdentity.maximumNameLength else {
            throw PairingError.malformed("device name is too long")
        }
        guard reader.remaining == nameLength + Signatures.length else { throw PairingError.malformed("identity size mismatch") }
        let nameBytes = try reader.take(nameLength)
        let signature = try reader.take(Signatures.length)
        // Reject anything that is not the canonical UTF-8 encoding of the decoded string.
        guard let name = String(data: nameBytes, encoding: .utf8), Data(name.utf8) == nameBytes else {
            throw PairingError.invalidName
        }
        let peer = try PeerIdentity(publicKey: publicKey, name: name)
        let signed = signedBytes(role: role, transcript: transcript, publicKey: publicKey, name: nameBytes)
        guard Signatures.isValid(signature, for: signed, publicKey: publicKey) else { throw PairingError.authenticationFailed }
        return peer
    }

    static func initiatorMessage(type: UInt8, keys: SessionKeys, transcript: Data, payload: Data) throws -> Data {
        let sealed = try SingleUseKey(keys.handshakeInitiatorToResponder).seal(payload, authenticating: [type] + transcript)
        return [type] + keys.confirmation(for: .initiator, transcript: transcript) + sealed
    }

    /// Checks the key confirmation first: a peer without the right keys learns nothing and costs one HMAC.
    static func openInitiatorMessage(_ message: Data, type: UInt8, keys: SessionKeys, transcript: Data) throws -> PeerIdentity {
        var reader = try MessageReader(
            message, length: (1 + confirmationLength + sealedLength.lowerBound)...(1 + confirmationLength + sealedLength.upperBound)
        )
        try reader.expectType(type)
        let confirmation = try reader.take(confirmationLength)
        guard keys.isValidConfirmation(confirmation, for: .initiator, transcript: transcript) else {
            throw PairingError.authenticationFailed
        }
        let payload = try SingleUseKey(keys.handshakeInitiatorToResponder).open(reader.rest(), authenticating: [type] + transcript)
        return try parse(payload, role: .initiator, transcript: transcript)
    }

    static func responderMessage(type: UInt8, keys: SessionKeys, transcript: Data, payload: Data) throws -> Data {
        [type] + (try SingleUseKey(keys.handshakeResponderToInitiator).seal(payload, authenticating: [type] + transcript))
    }

    static func openResponderMessage(_ message: Data, type: UInt8, keys: SessionKeys, transcript: Data) throws -> PeerIdentity {
        var reader = try MessageReader(message, length: (1 + sealedLength.lowerBound)...(1 + sealedLength.upperBound))
        try reader.expectType(type)
        let payload = try SingleUseKey(keys.handshakeResponderToInitiator).open(reader.rest(), authenticating: [type] + transcript)
        return try parse(payload, role: .responder, transcript: transcript)
    }
}
