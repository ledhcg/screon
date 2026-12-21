import CryptoKit
import Foundation

/// A device's long-term identity: a P-256 signing key. The app backs it with the Secure Enclave; tests use `SoftwareIdentity`.
public protocol IdentitySigner: Sendable {
    /// The public key in X9.63 uncompressed form (65 bytes, leading 0x04).
    var publicKey: Data { get }
    /// ECDSA P-256 over SHA-256 of `digestInput`, as the raw 64-byte `r || s`.
    func signature(for digestInput: Data) throws -> Data
}

/// An identity whose private key lives in process memory. For tests and for platforms without a Secure Enclave.
public struct SoftwareIdentity: IdentitySigner {
    private let key: P256.Signing.PrivateKey

    public init() {
        key = P256.Signing.PrivateKey()
    }

    public init(rawRepresentation: Data) throws {
        do {
            key = try P256.Signing.PrivateKey(rawRepresentation: rawRepresentation)
        } catch {
            throw PairingError.invalidKey
        }
    }

    public var rawRepresentation: Data { key.rawRepresentation }

    public var publicKey: Data { key.publicKey.x963Representation }

    public func signature(for digestInput: Data) throws -> Data {
        try key.signature(for: digestInput).rawRepresentation
    }
}

/// The short name of an identity key that fits in the optical code and in the resume handshake.
public enum IdentityFingerprint {
    public static let length = 16

    /// The first 16 bytes of `SHA256("screon-link identity v1" || publicKey)`.
    public static func of(_ publicKey: Data) -> Data {
        sha256(Data("screon-link identity v1".utf8), publicKey).prefix(length)
    }
}

/// The commitment to the displaying device's ephemeral key that travels in the optical code.
public enum EphemeralCommitment {
    public static let length = 16

    /// The first 16 bytes of `SHA256("screon-link commit v1" || ephemeralPublicKey)`.
    public static func of(_ ephemeralPublicKey: Data) -> Data {
        sha256(Data("screon-link commit v1".utf8), ephemeralPublicKey).prefix(length)
    }
}

/// The other device as proven by a completed pairing: its identity key and the name it gave itself.
///
/// The name is chosen by the peer. It is bounded and free of control characters, but it is still untrusted text.
public struct PeerIdentity: Sendable, Equatable {
    public static let maximumNameLength = 64
    public static let publicKeyLength = 65

    public let publicKey: Data
    public let name: String

    public init(publicKey: Data, name: String) throws {
        try Self.validate(publicKey: publicKey)
        try Self.validate(name: name)
        self.publicKey = publicKey
        self.name = name
    }

    public var fingerprint: Data { IdentityFingerprint.of(publicKey) }

    /// A name is at most 64 UTF-8 bytes and has no control characters (it is shown in confirmation prompts).
    public static func validate(name: String) throws {
        guard name.utf8.count <= maximumNameLength else { throw PairingError.invalidName }
        for scalar in name.unicodeScalars where scalar.properties.generalCategory == .control {
            throw PairingError.invalidName
        }
    }

    static func validate(publicKey: Data) throws {
        guard publicKey.count == publicKeyLength else { throw PairingError.invalidKey }
        do {
            _ = try P256.Signing.PublicKey(x963Representation: publicKey)
        } catch {
            throw PairingError.invalidKey
        }
    }
}

enum Signatures {
    static let length = 64

    /// Signs with the local identity and checks the signer returned the raw 64-byte form.
    static func sign(_ message: Data, with identity: any IdentitySigner) throws -> Data {
        let signature = try identity.signature(for: message)
        guard signature.count == length else { throw PairingError.invalidKey }
        return signature
    }

    static func isValid(_ signature: Data, for message: Data, publicKey: Data) -> Bool {
        guard signature.count == length,
              let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signature)
        else { return false }
        return key.isValidSignature(parsed, for: message)
    }
}
