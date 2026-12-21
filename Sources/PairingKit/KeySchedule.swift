import CryptoKit
import Foundation
import RFBCrypto

/// Which side of a handshake a value belongs to. The byte goes into signatures so one side's proof cannot be replayed as the other's.
enum Role: UInt8, Sendable {
    case initiator = 0x49 // "I"
    case responder = 0x52 // "R"
}

func sha256(_ parts: Data...) -> Data {
    var hasher = SHA256()
    for part in parts { hasher.update(data: part) }
    return Data(hasher.finalize())
}

func randomBytes(_ count: Int) throws -> Data {
    do {
        return Data(try SecureRandom.bytes(count))
    } catch {
        throw PairingError.randomUnavailable
    }
}

/// Compares two public values without an early exit. Used for commitments and fingerprints; MACs go through CryptoKit.
func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
    guard lhs.count == rhs.count else { return false }
    var difference: UInt8 = 0
    for (a, b) in zip(lhs, rhs) { difference |= a ^ b }
    return difference == 0
}

/// A fresh X25519 key for one handshake.
struct Ephemeral: Sendable {
    static let publicKeyLength = 32

    private let privateKey: Curve25519.KeyAgreement.PrivateKey

    init() {
        privateKey = Curve25519.KeyAgreement.PrivateKey()
    }

    var publicKey: Data { privateKey.publicKey.rawRepresentation }

    /// X25519 with the peer's key. A low-order point gives an all-zero secret that an attacker can predict: rejected.
    func agree(with peerPublicKey: Data) throws -> SharedSecret {
        guard peerPublicKey.count == Self.publicKeyLength else { throw PairingError.invalidKey }
        let shared: SharedSecret
        do {
            let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
            shared = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        } catch {
            throw PairingError.invalidKey
        }
        let accumulated = shared.withUnsafeBytes { bytes in bytes.reduce(UInt8(0)) { $0 | $1 } }
        guard accumulated != 0 else { throw PairingError.invalidKey }
        return shared
    }
}

/// The keys of one handshake, each derived for exactly one purpose from the shared secret and the transcript hash.
struct SessionKeys: Sendable {
    let confirmInitiator: SymmetricKey
    let confirmResponder: SymmetricKey
    let handshakeInitiatorToResponder: SymmetricKey
    let handshakeResponderToInitiator: SymmetricKey
    let sessionInitiatorToResponder: SymmetricKey
    let sessionResponderToInitiator: SymmetricKey

    /// - Parameters:
    ///   - salt: the HKDF salt. The optical flow passes a value derived from the scanned secret; the other flows pass none.
    ///   - transcript: the transcript hash, which already carries the flow's own label.
    init(shared: SharedSecret, salt: Data, transcript: Data) {
        func derive(_ label: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(
                using: SHA256.self, salt: salt, sharedInfo: Data(label.utf8) + transcript, outputByteCount: 32
            )
        }
        confirmInitiator = derive("screon-link confirm initiator")
        confirmResponder = derive("screon-link confirm responder")
        handshakeInitiatorToResponder = derive("screon-link handshake i2r")
        handshakeResponderToInitiator = derive("screon-link handshake r2i")
        sessionInitiatorToResponder = derive("screon-link session i2r")
        sessionResponderToInitiator = derive("screon-link session r2i")
    }

    /// The HKDF salt of the optical flow: the scanned secret, stretched to 32 bytes under its own label.
    static func salt(fromSecret secret: Data) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: secret), info: Data("screon-link psk v1".utf8), outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0) }
    }

    func channel(for role: Role) -> SecureChannel {
        switch role {
        case .initiator:
            SecureChannel(sealingKey: sessionInitiatorToResponder, openingKey: sessionResponderToInitiator)
        case .responder:
            SecureChannel(sealingKey: sessionResponderToInitiator, openingKey: sessionInitiatorToResponder)
        }
    }

    func confirmation(for role: Role, transcript: Data) -> Data {
        let key = role == .initiator ? confirmInitiator : confirmResponder
        return Data(HMAC<SHA256>.authenticationCode(for: transcript, using: key))
    }

    func isValidConfirmation(_ code: Data, for role: Role, transcript: Data) -> Bool {
        let key = role == .initiator ? confirmInitiator : confirmResponder
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: transcript, using: key)
    }
}

/// A handshake key that protects exactly one message.
///
/// The fixed all-zero nonce is safe only because the key is never used twice. The type is not copyable and both operations
/// consume it, so a second use does not compile.
struct SingleUseKey: ~Copyable {
    static let tagLength = 16

    private let key: SymmetricKey

    init(_ key: SymmetricKey) {
        self.key = key
    }

    private static var nonce: ChaChaPoly.Nonce {
        get throws { try ChaChaPoly.Nonce(data: Data(count: 12)) }
    }

    consuming func seal(_ plaintext: Data, authenticating associatedData: Data) throws -> Data {
        do {
            let box = try ChaChaPoly.seal(plaintext, using: key, nonce: Self.nonce, authenticating: associatedData)
            return box.ciphertext + box.tag
        } catch {
            throw PairingError.authenticationFailed
        }
    }

    consuming func open(_ sealed: Data, authenticating associatedData: Data) throws -> Data {
        guard sealed.count >= Self.tagLength else { throw PairingError.malformed("sealed field shorter than its tag") }
        do {
            let box = try ChaChaPoly.SealedBox(
                nonce: Self.nonce, ciphertext: sealed.dropLast(Self.tagLength), tag: sealed.suffix(Self.tagLength)
            )
            return try ChaChaPoly.open(box, using: key, authenticating: associatedData)
        } catch {
            throw PairingError.authenticationFailed
        }
    }
}

/// Bounds-checked reader over one handshake message. The total size is checked before anything is parsed.
struct MessageReader {
    static let magic = Data("SLK1".utf8)

    private let bytes: [UInt8]
    private var offset = 0

    init(_ message: Data, length: ClosedRange<Int>) throws {
        guard length.contains(message.count) else {
            throw PairingError.malformed("message is \(message.count) bytes, expected \(length.lowerBound)...\(length.upperBound)")
        }
        bytes = Array(message)
    }

    var remaining: Int { bytes.count - offset }

    mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, count <= remaining else { throw PairingError.malformed("message is truncated") }
        defer { offset += count }
        return Data(bytes[offset..<offset + count])
    }

    mutating func rest() -> Data {
        defer { offset = bytes.count }
        return Data(bytes[offset...])
    }

    mutating func expectMagic() throws {
        guard try take(Self.magic.count) == Self.magic else { throw PairingError.malformed("bad magic") }
    }

    /// A wrong type byte means the peer is in another state or speaks another flow.
    mutating func expectType(_ type: UInt8) throws {
        guard try take(1).first == type else { throw PairingError.unexpectedMessage }
    }

    func expectEnd() throws {
        guard remaining == 0 else { throw PairingError.malformed("trailing bytes") }
    }
}
