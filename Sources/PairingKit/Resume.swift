import CryptoKit
import Foundation

/// Message layout of the resume handshake between two devices that already hold each other's identity key (SIGMA-I shape).
///
///     1  I→R  "SLK1" | 0x11 | e_i(32)
///     2  R→I  0x12 | e_r(32) | sealed(fingerprint_r(16) | signature_r(64))
///     3  I→R  0x13 | sealed(fingerprint_i(16) | signature_i(64))
///
/// `th = SHA256("screon-link resume v1" || msg1 || e_r)`. Each signature covers
/// `"screon-link resume sig v1" | role | th | own fingerprint`, so it is bound to both ephemeral keys and cannot be moved
/// to another session or reflected. The proofs are sealed under keys from the fresh shared secret, which binds each
/// identity to the session keys and hides the initiator's fingerprint from a passive observer. The responder's fingerprint
/// is visible to anyone who completes message 1; the initiator's only to a responder that proved itself.
enum ResumeWire {
    static let hello: UInt8 = 0x11
    static let response: UInt8 = 0x12
    static let proof: UInt8 = 0x13
    static let helloLength = MessageReader.magic.count + 1 + Ephemeral.publicKeyLength
    static let proofPayloadLength = IdentityFingerprint.length + Signatures.length
    static let sealedProofLength = proofPayloadLength + SingleUseKey.tagLength
    static let responseLength = 1 + Ephemeral.publicKeyLength + sealedProofLength
    static let proofLength = 1 + sealedProofLength

    static func transcript(hello: Data, responderKey: Data) -> Data {
        sha256(Data("screon-link resume v1".utf8), hello, responderKey)
    }

    static func signedBytes(role: Role, transcript: Data, fingerprint: Data) -> Data {
        Data("screon-link resume sig v1".utf8) + [role.rawValue] + transcript + fingerprint
    }

    static func proofPayload(identity: any IdentitySigner, role: Role, transcript: Data) throws -> Data {
        let fingerprint = IdentityFingerprint.of(identity.publicKey)
        return fingerprint + (try Signatures.sign(signedBytes(role: role, transcript: transcript, fingerprint: fingerprint), with: identity))
    }

    static func splitProof(_ payload: Data) throws -> (fingerprint: Data, signature: Data) {
        var reader = try MessageReader(payload, length: proofPayloadLength...proofPayloadLength)
        return (try reader.take(IdentityFingerprint.length), try reader.take(Signatures.length))
    }
}

/// What a completed resume gives each side.
public struct ResumeResult: Sendable {
    /// Fingerprint of the peer's identity key, already checked against the pinned key or the trusted set.
    public let peerFingerprint: Data
    public var channel: SecureChannel
}

/// The device that reconnects to a peer it paired with earlier.
public struct ResumeInitiator: Sendable {
    public private(set) var phase: PairingPhase = .waiting

    private let identity: any IdentitySigner
    private let pinnedResponderKey: Data
    private let ephemeral = Ephemeral()
    private var state: State = .start

    private enum State: Sendable {
        case start
        case awaitingResponse(hello: Data)
        case done
    }

    /// - Parameter pinnedResponderKey: the peer's identity key stored at pairing time. Nothing else is accepted.
    public init(identity: any IdentitySigner, pinnedResponderKey: Data) throws {
        try PeerIdentity.validate(publicKey: identity.publicKey)
        try PeerIdentity.validate(publicKey: pinnedResponderKey)
        self.identity = identity
        self.pinnedResponderKey = pinnedResponderKey
    }

    /// Message 1.
    public mutating func hello() throws -> Data {
        try guarded { machine in
            guard case .start = machine.state else { throw PairingError.unexpectedMessage }
            let message = MessageReader.magic + [ResumeWire.hello] + machine.ephemeral.publicKey
            machine.state = .awaitingResponse(hello: message)
            machine.phase = .inProgress
            return message
        }
    }

    /// Message 2 → message 3 and the result. The initiator's proof is sent only after the responder proved the pinned identity.
    public mutating func receiveResponse(_ message: Data) throws -> (reply: Data, result: ResumeResult) {
        try guarded { machine in
            guard case .awaitingResponse(let hello) = machine.state else { throw PairingError.unexpectedMessage }
            machine.state = .done
            var reader = try MessageReader(message, length: ResumeWire.responseLength...ResumeWire.responseLength)
            try reader.expectType(ResumeWire.response)
            let responderKey = try reader.take(Ephemeral.publicKeyLength)
            let shared = try machine.ephemeral.agree(with: responderKey)
            let transcript = ResumeWire.transcript(hello: hello, responderKey: responderKey)
            let keys = SessionKeys(shared: shared, salt: Data(), transcript: transcript)
            let payload = try SingleUseKey(keys.handshakeResponderToInitiator)
                .open(reader.rest(), authenticating: [ResumeWire.response] + transcript)
            let (fingerprint, signature) = try ResumeWire.splitProof(payload)
            guard constantTimeEquals(fingerprint, IdentityFingerprint.of(machine.pinnedResponderKey)) else {
                throw PairingError.fingerprintMismatch
            }
            let signed = ResumeWire.signedBytes(role: .responder, transcript: transcript, fingerprint: fingerprint)
            guard Signatures.isValid(signature, for: signed, publicKey: machine.pinnedResponderKey) else {
                throw PairingError.authenticationFailed
            }
            let proof = try ResumeWire.proofPayload(identity: machine.identity, role: .initiator, transcript: transcript)
            let reply: Data = [ResumeWire.proof] + (try SingleUseKey(keys.handshakeInitiatorToResponder)
                .seal(proof, authenticating: [ResumeWire.proof] + transcript))
            machine.phase = .succeeded
            return (reply, ResumeResult(peerFingerprint: fingerprint, channel: keys.channel(for: .initiator)))
        }
    }

    private mutating func guarded<T>(_ body: (inout Self) throws -> T) throws -> T {
        guard phase == .waiting || phase == .inProgress else { throw PairingError.finished }
        do {
            return try body(&self)
        } catch {
            phase = .failed
            state = .done
            throw error
        }
    }
}

/// The device that accepts reconnections from peers it trusts.
///
/// Message 1 costs the responder one key agreement and one signature before the peer is known: the caller rate-limits
/// connections.
public struct ResumeResponder: Sendable {
    public private(set) var phase: PairingPhase = .waiting

    private let identity: any IdentitySigner
    private let trustedInitiatorKey: @Sendable (Data) -> Data?
    private let ephemeral = Ephemeral()
    private var state: State = .awaitingHello

    private enum State: Sendable {
        case awaitingHello
        case awaitingProof(keys: SessionKeys, transcript: Data)
        case done
    }

    /// - Parameter trustedInitiatorKey: returns the stored identity key for a fingerprint, or nil for an unknown device.
    public init(identity: any IdentitySigner, trustedInitiatorKey: @escaping @Sendable (Data) -> Data?) throws {
        try PeerIdentity.validate(publicKey: identity.publicKey)
        self.identity = identity
        self.trustedInitiatorKey = trustedInitiatorKey
    }

    /// Message 1 → message 2.
    public mutating func receiveHello(_ message: Data) throws -> Data {
        try guarded { machine in
            guard case .awaitingHello = machine.state else { throw PairingError.unexpectedMessage }
            var reader = try MessageReader(message, length: ResumeWire.helloLength...ResumeWire.helloLength)
            try reader.expectMagic()
            try reader.expectType(ResumeWire.hello)
            let shared = try machine.ephemeral.agree(with: reader.take(Ephemeral.publicKeyLength))
            let responderKey = machine.ephemeral.publicKey
            let transcript = ResumeWire.transcript(hello: message, responderKey: responderKey)
            let keys = SessionKeys(shared: shared, salt: Data(), transcript: transcript)
            let proof = try ResumeWire.proofPayload(identity: machine.identity, role: .responder, transcript: transcript)
            let sealed = try SingleUseKey(keys.handshakeResponderToInitiator)
                .seal(proof, authenticating: [ResumeWire.response] + transcript)
            machine.state = .awaitingProof(keys: keys, transcript: transcript)
            machine.phase = .inProgress
            return [ResumeWire.response] + responderKey + sealed
        }
    }

    /// Message 3 → the result. Fails with `untrustedPeer` for a device that is not in the trusted set.
    public mutating func receiveProof(_ message: Data) throws -> ResumeResult {
        try guarded { machine in
            guard case .awaitingProof(let keys, let transcript) = machine.state else { throw PairingError.unexpectedMessage }
            machine.state = .done
            var reader = try MessageReader(message, length: ResumeWire.proofLength...ResumeWire.proofLength)
            try reader.expectType(ResumeWire.proof)
            let payload = try SingleUseKey(keys.handshakeInitiatorToResponder)
                .open(reader.rest(), authenticating: [ResumeWire.proof] + transcript)
            let (fingerprint, signature) = try ResumeWire.splitProof(payload)
            // The lookup is the caller's code: check that the key it returns really is the one the fingerprint names.
            guard let publicKey = machine.trustedInitiatorKey(fingerprint),
                  constantTimeEquals(IdentityFingerprint.of(publicKey), fingerprint)
            else { throw PairingError.untrustedPeer }
            let signed = ResumeWire.signedBytes(role: .initiator, transcript: transcript, fingerprint: fingerprint)
            guard Signatures.isValid(signature, for: signed, publicKey: publicKey) else { throw PairingError.authenticationFailed }
            machine.phase = .succeeded
            return ResumeResult(peerFingerprint: fingerprint, channel: keys.channel(for: .responder))
        }
    }

    private mutating func guarded<T>(_ body: (inout Self) throws -> T) throws -> T {
        guard phase == .waiting || phase == .inProgress else { throw PairingError.finished }
        do {
            return try body(&self)
        } catch {
            phase = .failed
            state = .done
            throw error
        }
    }
}
