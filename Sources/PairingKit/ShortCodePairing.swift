import CryptoKit
import Foundation

/// Message layout of the short-code fallback, for when the optical code cannot be scanned. There is no shared secret:
/// the two users compare six digits instead.
///
///     1  I→R  "SLK1" | 0x21 | commit(32)          commit = SHA256("screon-link sas v1" || e_i || nonce_i)
///     2  R→I  0x22 | e_r(32) | nonce_r(16)
///     3  I→R  0x23 | e_i(32) | nonce_i(16)
///        both sides show the short code; each user confirms
///     4  I→R  0x24 | confirm_i(32) | sealed(identity_i)
///     5  R→I  0x25 | sealed(identity_r)
///
/// The initiator commits to its key before it sees the responder's, and the responder sends its key before it sees the
/// initiator's, so a man in the middle has to fix both of its keys before it can compute either code. It gets one guess:
/// the two codes match with probability 10^-6.
enum ShortCodeWire {
    static let hello: UInt8 = 0x21
    static let responderKey: UInt8 = 0x22
    static let reveal: UInt8 = 0x23
    static let initiatorIdentity: UInt8 = 0x24
    static let responderIdentity: UInt8 = 0x25
    static let nonceLength = 16
    static let commitLength = 32
    static let helloLength = MessageReader.magic.count + 1 + commitLength
    static let keyMessageLength = 1 + Ephemeral.publicKeyLength + nonceLength

    static func commit(key: Data, nonce: Data) -> Data {
        sha256(Data("screon-link sas v1".utf8), key, nonce)
    }

    static func transcript(hello: Data, responderKey: Data, reveal: Data) -> Data {
        sha256(Data("screon-link sas transcript v1".utf8), hello, responderKey, reveal)
    }

    /// Six decimal digits from the shared secret and the whole transcript.
    ///
    /// A uniform 64-bit value is reduced modulo 10^6; the bias is below 10^6 / 2^64, about 5.4e-14.
    static func shortCode(shared: SharedSecret, transcript: Data) -> String {
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(), sharedInfo: Data("screon-link sas code v1".utf8) + transcript, outputByteCount: 8
        )
        let value = key.withUnsafeBytes { bytes in bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } }
        let digits = String(value % 1_000_000)
        return String(repeating: "0", count: 6 - digits.count) + digits
    }
}

/// The device that asks to pair with a short code.
public struct ShortCodeInitiator: Sendable {
    public private(set) var phase: PairingPhase = .waiting
    /// The six digits to show, available once the responder's key has arrived.
    public private(set) var shortCode: String?

    private let identity: any IdentitySigner
    private let name: String
    private let ephemeral = Ephemeral()
    private var state: State = .start

    private enum State: Sendable {
        case start
        case awaitingKey(hello: Data, nonce: Data)
        case awaitingUser(keys: SessionKeys, transcript: Data)
        case awaitingIdentity(keys: SessionKeys, transcript: Data)
        case done
    }

    public init(identity: any IdentitySigner, name: String) throws {
        try PeerIdentity.validate(publicKey: identity.publicKey)
        try PeerIdentity.validate(name: name)
        self.identity = identity
        self.name = name
    }

    /// Message 1.
    public mutating func hello() throws -> Data {
        try guarded { machine in
            guard case .start = machine.state else { throw PairingError.unexpectedMessage }
            let nonce = try randomBytes(ShortCodeWire.nonceLength)
            let message = MessageReader.magic + [ShortCodeWire.hello]
                + ShortCodeWire.commit(key: machine.ephemeral.publicKey, nonce: nonce)
            machine.state = .awaitingKey(hello: message, nonce: nonce)
            machine.phase = .inProgress
            return message
        }
    }

    /// Message 2 → message 3. Afterwards `shortCode` is set.
    public mutating func receiveKey(_ message: Data) throws -> Data {
        try guarded { machine in
            guard case .awaitingKey(let hello, let nonce) = machine.state else { throw PairingError.unexpectedMessage }
            var reader = try MessageReader(message, length: ShortCodeWire.keyMessageLength...ShortCodeWire.keyMessageLength)
            try reader.expectType(ShortCodeWire.responderKey)
            let responderKey = try reader.take(Ephemeral.publicKeyLength)
            let shared = try machine.ephemeral.agree(with: responderKey)
            let reveal: Data = [ShortCodeWire.reveal] + machine.ephemeral.publicKey + nonce
            let transcript = ShortCodeWire.transcript(hello: hello, responderKey: message, reveal: reveal)
            machine.shortCode = ShortCodeWire.shortCode(shared: shared, transcript: transcript)
            machine.state = .awaitingUser(keys: SessionKeys(shared: shared, salt: Data(), transcript: transcript), transcript: transcript)
            return reveal
        }
    }

    /// The local user says both screens show the same code → message 4. Nothing about this device's identity leaves before this.
    public mutating func confirm() throws -> Data {
        try guarded { machine in
            guard case .awaitingUser(let keys, let transcript) = machine.state else { throw PairingError.unexpectedMessage }
            let payload = try IdentityExchange.payload(
                identity: machine.identity, name: machine.name, role: .initiator, transcript: transcript
            )
            machine.state = .awaitingIdentity(keys: keys, transcript: transcript)
            return try IdentityExchange.initiatorMessage(
                type: ShortCodeWire.initiatorIdentity, keys: keys, transcript: transcript, payload: payload
            )
        }
    }

    /// Message 5 → the result.
    public mutating func receiveIdentity(_ message: Data) throws -> PairingResult {
        try guarded { machine in
            guard case .awaitingIdentity(let keys, let transcript) = machine.state else { throw PairingError.unexpectedMessage }
            machine.state = .done
            let peer = try IdentityExchange.openResponderMessage(
                message, type: ShortCodeWire.responderIdentity, keys: keys, transcript: transcript
            )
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

/// The device that accepts a short-code pairing.
public struct ShortCodeResponder: Sendable {
    public private(set) var phase: PairingPhase = .waiting
    /// The six digits to show, available once the initiator has revealed its key.
    public private(set) var shortCode: String?
    /// Whether the local user has confirmed the code.
    public private(set) var isConfirmed = false

    private let identity: any IdentitySigner
    private let name: String
    private let ephemeral = Ephemeral()
    private var state: State = .awaitingHello

    private enum State: Sendable {
        case awaitingHello
        case awaitingReveal(hello: Data, commit: Data, keyMessage: Data)
        case awaitingIdentity(keys: SessionKeys, transcript: Data)
        case done
    }

    public init(identity: any IdentitySigner, name: String) throws {
        try PeerIdentity.validate(publicKey: identity.publicKey)
        try PeerIdentity.validate(name: name)
        self.identity = identity
        self.name = name
    }

    /// Message 1 → message 2.
    public mutating func receiveHello(_ message: Data) throws -> Data {
        try guarded { machine in
            guard case .awaitingHello = machine.state else { throw PairingError.unexpectedMessage }
            var reader = try MessageReader(message, length: ShortCodeWire.helloLength...ShortCodeWire.helloLength)
            try reader.expectMagic()
            try reader.expectType(ShortCodeWire.hello)
            let commit = try reader.take(ShortCodeWire.commitLength)
            let keyMessage: Data = [ShortCodeWire.responderKey] + machine.ephemeral.publicKey
                + (try randomBytes(ShortCodeWire.nonceLength))
            machine.state = .awaitingReveal(hello: message, commit: commit, keyMessage: keyMessage)
            machine.phase = .inProgress
            return keyMessage
        }
    }

    /// Message 3. Afterwards `shortCode` is set.
    public mutating func receiveReveal(_ message: Data) throws {
        try guarded { machine in
            guard case .awaitingReveal(let hello, let commit, let keyMessage) = machine.state else {
                throw PairingError.unexpectedMessage
            }
            var reader = try MessageReader(message, length: ShortCodeWire.keyMessageLength...ShortCodeWire.keyMessageLength)
            try reader.expectType(ShortCodeWire.reveal)
            let initiatorKey = try reader.take(Ephemeral.publicKeyLength)
            let nonce = try reader.take(ShortCodeWire.nonceLength)
            guard constantTimeEquals(ShortCodeWire.commit(key: initiatorKey, nonce: nonce), commit) else {
                throw PairingError.commitmentMismatch
            }
            let shared = try machine.ephemeral.agree(with: initiatorKey)
            let transcript = ShortCodeWire.transcript(hello: hello, responderKey: keyMessage, reveal: message)
            machine.shortCode = ShortCodeWire.shortCode(shared: shared, transcript: transcript)
            machine.state = .awaitingIdentity(keys: SessionKeys(shared: shared, salt: Data(), transcript: transcript), transcript: transcript)
        }
    }

    /// The local user says both screens show the same code.
    public mutating func confirm() throws {
        try guarded { machine in
            guard case .awaitingIdentity = machine.state else { throw PairingError.unexpectedMessage }
            machine.isConfirmed = true
        }
    }

    /// Message 4 → message 5 and the result.
    ///
    /// Throws `notConfirmed`, without failing the handshake, when the message arrives before the local user confirmed: the
    /// caller keeps the message and calls again after `confirm()`.
    public mutating func receiveIdentity(_ message: Data) throws -> (reply: Data, result: PairingResult) {
        if case .awaitingIdentity = state, !isConfirmed { throw PairingError.notConfirmed }
        return try guarded { machine in
            guard case .awaitingIdentity(let keys, let transcript) = machine.state else { throw PairingError.unexpectedMessage }
            machine.state = .done
            let peer = try IdentityExchange.openInitiatorMessage(
                message, type: ShortCodeWire.initiatorIdentity, keys: keys, transcript: transcript
            )
            let payload = try IdentityExchange.payload(
                identity: machine.identity, name: machine.name, role: .responder, transcript: transcript
            )
            let reply = try IdentityExchange.responderMessage(
                type: ShortCodeWire.responderIdentity, keys: keys, transcript: transcript, payload: payload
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
