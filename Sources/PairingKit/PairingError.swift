import Foundation

/// Failures of the pairing handshakes and of the encrypted channel. Developer-facing: user wording lives in the app.
///
/// No case carries key material, secrets or peer-supplied text.
public enum PairingError: Error, Equatable, Sendable {
    /// A message has the wrong size, magic or field layout.
    case malformed(String)
    /// A well-formed message arrived in the wrong state, or a method was called out of order.
    case unexpectedMessage
    /// A revealed ephemeral key does not match the commitment made earlier (in the optical code or in the first message).
    case commitmentMismatch
    /// A key confirmation, AEAD tag or signature did not verify.
    case authenticationFailed
    /// The peer proved an identity other than the expected one.
    case fingerprintMismatch
    /// The peer's identity is not in the trusted set.
    case untrustedPeer
    /// A public key is not a valid point, or the key agreement produced a degenerate secret.
    case invalidKey
    /// A device name is longer than 64 UTF-8 bytes, is not valid UTF-8 or contains control characters.
    case invalidName
    /// A record is larger than `SecureChannel.maxPlaintext`.
    case recordTooLarge
    /// The 64-bit record counter of one direction is used up.
    case counterExhausted
    /// The short code has not been confirmed by the local user yet.
    case notConfirmed
    /// The operating system's random number generator failed.
    case randomUnavailable
    /// The handshake or channel has already succeeded or failed and accepts nothing more.
    case finished
}

/// Where a handshake state machine stands. A machine that reached `succeeded` or `failed` is used up.
public enum PairingPhase: Sendable, Equatable {
    case waiting
    case inProgress
    case succeeded
    case failed
}
