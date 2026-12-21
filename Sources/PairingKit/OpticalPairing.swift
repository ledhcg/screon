import CryptoKit
import Foundation

/// Message layout of the optical pairing flow.
///
///     1  I→R  "SLK1" | 0x01 | e_i(32)
///     2  R→I  0x02 | e_r(32) | confirm_r(32)
///     3  I→R  0x03 | confirm_i(32) | sealed(identity_i)
///     4  R→I  0x04 | sealed(identity_r)
///
/// `shared = X25519(e_i, e_r)`, `th = SHA256("screon-link pair v1" || msg1 || e_r)`. All keys come from
/// `HKDF(shared, salt: HKDF(secret), info: label || th)`, so only a device that read the 16-byte secret off the screen can
/// compute either key confirmation.
enum OpticalWire {
    static let hello: UInt8 = 0x01
    static let confirmation: UInt8 = 0x02
    static let initiatorIdentity: UInt8 = 0x03
    static let responderIdentity: UInt8 = 0x04
    static let helloLength = MessageReader.magic.count + 1 + Ephemeral.publicKeyLength
    static let confirmationLength = 1 + Ephemeral.publicKeyLength + IdentityExchange.confirmationLength

    static func transcript(hello: Data, responderKey: Data) -> Data {
        sha256(Data("screon-link pair v1".utf8), hello, responderKey)
    }
}

/// The device that shows the optical code. Create it first, put `secret`, `fingerprint` and `commitment` in the code, then
/// feed it the messages of whoever connects.
///
/// Single use: after a success or any failure it accepts nothing more and the caller shows a new code. A second hello while
/// the first attempt is under way fails the responder, which is how "two attempts with one secret abort both" is enforced.
public struct PairingResponder: Sendable {
    public static let secretLength = 16

    /// The 16 random bytes that only a device looking at the screen can know.
    public let secret: Data
    /// Commitment to this responder's ephemeral key, for the optical code.
    public let commitment: Data
    /// Fingerprint of this device's identity key, for the optical code.
    public let fingerprint: Data
    public private(set) var phase: PairingPhase = .waiting

    private let identity: any IdentitySigner
    private let name: String
    private let ephemeral: Ephemeral
    private var state: State = .awaitingHello

    private enum State: Sendable {
        case awaitingHello
        case awaitingIdentity(keys: SessionKeys, transcript: Data)
        case done
    }

    public init(identity: any IdentitySigner, name: String) throws {
        try self.init(identity: identity, name: name, secret: randomBytes(Self.secretLength), ephemeral: Ephemeral())
    }

    init(identity: any IdentitySigner, name: String, secret: Data, ephemeral: Ephemeral) throws {
        guard secret.count == Self.secretLength else { throw PairingError.malformed("pairing secret must be 16 bytes") }
        try PeerIdentity.validate(publicKey: identity.publicKey)
        try PeerIdentity.validate(name: name)
        self.identity = identity
        self.name = name
        self.secret = secret
        self.ephemeral = ephemeral
        commitment = EphemeralCommitment.of(ephemeral.publicKey)
        fingerprint = IdentityFingerprint.of(identity.publicKey)
    }

    /// Stops the attempt, for example when the code expires or a second connection arrives.
    public mutating func abort() {
        guard phase != .succeeded else { return }
        phase = .failed
        state = .done
    }

    /// Message 1 → message 2.
    public mutating func receiveHello(_ message: Data) throws -> Data {
        try guarded { machine in
            guard case .awaitingHello = machine.state else { throw PairingError.unexpectedMessage }
            var reader = try MessageReader(message, length: OpticalWire.helloLength...OpticalWire.helloLength)
            try reader.expectMagic()
            try reader.expectType(OpticalWire.hello)
            let initiatorKey = try reader.take(Ephemeral.publicKeyLength)
            let shared = try machine.ephemeral.agree(with: initiatorKey)
            let responderKey = machine.ephemeral.publicKey
            let transcript = OpticalWire.transcript(hello: message, responderKey: responderKey)
            let keys = SessionKeys(shared: shared, salt: SessionKeys.salt(fromSecret: machine.secret), transcript: transcript)
            machine.state = .awaitingIdentity(keys: keys, transcript: transcript)
            machine.phase = .inProgress
            return [OpticalWire.confirmation] + responderKey + keys.confirmation(for: .responder, transcript: transcript)
        }
    }

    /// Message 3 → message 4 and the result. The peer is authenticated here; whether message 4 reaches it is the caller's concern.
    public mutating func receiveIdentity(_ message: Data) throws -> (reply: Data, result: PairingResult) {
        try guarded { machine in
            guard case .awaitingIdentity(let keys, let transcript) = machine.state else { throw PairingError.unexpectedMessage }
            // The handshake keys are dropped from the state before they are used, so neither can seal or open twice.
            machine.state = .done
            let peer = try IdentityExchange.openInitiatorMessage(
                message, type: OpticalWire.initiatorIdentity, keys: keys, transcript: transcript
            )
            let payload = try IdentityExchange.payload(
                identity: machine.identity, name: machine.name, role: .responder, transcript: transcript
            )
            let reply = try IdentityExchange.responderMessage(
                type: OpticalWire.responderIdentity, keys: keys, transcript: transcript, payload: payload
            )
            machine.phase = .succeeded
            return (reply, PairingResult(peer: peer, channel: keys.channel(for: .responder)))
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

/// The device that scanned the optical code.
public struct PairingInitiator: Sendable {
    public private(set) var phase: PairingPhase = .waiting

    private let secret: Data
    private let expectedFingerprint: Data
    private let expectedCommitment: Data
    private let identity: any IdentitySigner
    private let name: String
    private let ephemeral: Ephemeral
    private var state: State = .start

    private enum State: Sendable {
        case start
        case awaitingConfirmation(hello: Data)
        case awaitingIdentity(keys: SessionKeys, transcript: Data)
        case done
    }

    /// - Parameters:
    ///   - secret: the 16-byte pairing secret from the code.
    ///   - expectedFingerprint: the fingerprint of the displaying device's identity key, from the code.
    ///   - expectedCommitment: the commitment to the displaying device's ephemeral key, from the code.
    public init(
        secret: Data, expectedFingerprint: Data, expectedCommitment: Data, identity: any IdentitySigner, name: String
    ) throws {
        guard secret.count == PairingResponder.secretLength else { throw PairingError.malformed("pairing secret must be 16 bytes") }
        guard expectedFingerprint.count == IdentityFingerprint.length else { throw PairingError.malformed("fingerprint must be 16 bytes") }
        guard expectedCommitment.count == EphemeralCommitment.length else { throw PairingError.malformed("commitment must be 16 bytes") }
        try PeerIdentity.validate(publicKey: identity.publicKey)
        try PeerIdentity.validate(name: name)
        self.secret = secret
        self.expectedFingerprint = expectedFingerprint
        self.expectedCommitment = expectedCommitment
        self.identity = identity
        self.name = name
        ephemeral = Ephemeral()
    }

    /// Message 1.
    public mutating func hello() throws -> Data {
        try guarded { machine in
            guard case .start = machine.state else { throw PairingError.unexpectedMessage }
            let message = MessageReader.magic + [OpticalWire.hello] + machine.ephemeral.publicKey
            machine.state = .awaitingConfirmation(hello: message)
            machine.phase = .inProgress
            return message
        }
    }

    /// Message 2 → message 3. The responder's key is checked against the scanned commitment before it is used for anything.
    public mutating func receiveConfirmation(_ message: Data) throws -> Data {
        try guarded { machine in
            guard case .awaitingConfirmation(let hello) = machine.state else { throw PairingError.unexpectedMessage }
            var reader = try MessageReader(message, length: OpticalWire.confirmationLength...OpticalWire.confirmationLength)
            try reader.expectType(OpticalWire.confirmation)
            let responderKey = try reader.take(Ephemeral.publicKeyLength)
            let confirmation = try reader.take(IdentityExchange.confirmationLength)
            guard constantTimeEquals(EphemeralCommitment.of(responderKey), machine.expectedCommitment) else {
                throw PairingError.commitmentMismatch
            }
            let shared = try machine.ephemeral.agree(with: responderKey)
            let transcript = OpticalWire.transcript(hello: hello, responderKey: responderKey)
            let keys = SessionKeys(shared: shared, salt: SessionKeys.salt(fromSecret: machine.secret), transcript: transcript)
            guard keys.isValidConfirmation(confirmation, for: .responder, transcript: transcript) else {
                throw PairingError.authenticationFailed
            }
            let payload = try IdentityExchange.payload(
                identity: machine.identity, name: machine.name, role: .initiator, transcript: transcript
            )
            machine.state = .awaitingIdentity(keys: keys, transcript: transcript)
            return try IdentityExchange.initiatorMessage(
                type: OpticalWire.initiatorIdentity, keys: keys, transcript: transcript, payload: payload
            )
        }
    }

    /// Message 4 → the result. The responder's identity key must match the scanned fingerprint.
    public mutating func receiveIdentity(_ message: Data) throws -> PairingResult {
        try guarded { machine in
            guard case .awaitingIdentity(let keys, let transcript) = machine.state else { throw PairingError.unexpectedMessage }
            machine.state = .done
            let peer = try IdentityExchange.openResponderMessage(
                message, type: OpticalWire.responderIdentity, keys: keys, transcript: transcript
            )
            guard constantTimeEquals(peer.fingerprint, machine.expectedFingerprint) else { throw PairingError.fingerprintMismatch }
            machine.phase = .succeeded
            return PairingResult(peer: peer, channel: keys.channel(for: .initiator))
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
