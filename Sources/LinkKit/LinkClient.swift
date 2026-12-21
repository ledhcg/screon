import Foundation
import Network
import OpticalLink
import PairingKit
import RFBKit

/// The scanning and reconnecting side of a link.
public enum LinkClient {
    /// Finds the service whose instance name matches the scanned rendezvous, runs the optical pairing, acknowledges it, then
    /// sends `request`. `timeout` bounds finding the service and, separately, the handshake.
    public static func pair(
        using message: PairingMessage, identity: any IdentitySigner, name: String, request: LinkRequest,
        timeout: Duration = .seconds(10)
    ) async throws -> (peer: PeerIdentity, stream: SecureByteStream) {
        let stream = try await connect(instance: LinkService.pairingInstanceName(rendezvous: message.rendezvous), timeout: timeout)
        return try await pair(using: message, over: stream, identity: identity, name: name, request: request, timeout: timeout)
    }

    /// Reconnects to a paired peer found by its stable Bonjour name.
    public static func resume(
        peer: TrustedPeer, identity: any IdentitySigner, request: LinkRequest, timeout: Duration = .seconds(10)
    ) async throws -> SecureByteStream {
        let stream = try await connect(instance: LinkService.stableInstanceName(fingerprint: peer.fingerprint), timeout: timeout)
        return try await resume(pinnedKey: peer.publicKey, over: stream, identity: identity, request: request, timeout: timeout)
    }

    /// Optical pairing over a stream the caller already connected. The stream is closed if anything fails.
    ///
    /// A `PairingError` here means the other end is not the device whose code was scanned (or the code has expired).
    public static func pair(
        using message: PairingMessage, over stream: any ByteStream, identity: any IdentitySigner, name: String,
        request: LinkRequest, timeout: Duration = .seconds(10)
    ) async throws -> (peer: PeerIdentity, stream: SecureByteStream) {
        do {
            return try await withDeadline(timeout, closing: stream) {
                var initiator = try PairingInitiator(
                    secret: Data(message.secret), expectedFingerprint: Data(message.fingerprint),
                    expectedCommitment: Data(message.commitment), identity: identity, name: name
                )
                try await LinkFraming.write(initiator.hello(), to: stream)
                let confirmation = try await LinkFraming.read(from: stream)
                try await LinkFraming.write(initiator.receiveConfirmation(confirmation), to: stream)
                let result = try initiator.receiveIdentity(try await LinkFraming.read(from: stream))
                let secure = SecureByteStream(inner: stream, channel: result.channel)
                // The host stores this device only after it hears that its own identity was verified here.
                try await secure.write(Data([LinkWire.acknowledgement]))
                try await begin(request, on: secure)
                return (result.peer, secure)
            }
        } catch {
            await stream.close()
            throw error
        }
    }

    /// Resume over a stream the caller already connected. The stream is closed if anything fails.
    public static func resume(
        pinnedKey: Data, over stream: any ByteStream, identity: any IdentitySigner, request: LinkRequest,
        timeout: Duration = .seconds(10)
    ) async throws -> SecureByteStream {
        do {
            return try await withDeadline(timeout, closing: stream) {
                var initiator = try ResumeInitiator(identity: identity, pinnedResponderKey: pinnedKey)
                try await LinkFraming.write(initiator.hello(), to: stream)
                let (proof, result) = try initiator.receiveResponse(try await LinkFraming.read(from: stream))
                try await LinkFraming.write(proof, to: stream)
                let secure = SecureByteStream(inner: stream, channel: result.channel)
                try await begin(request, on: secure)
                return secure
            }
        } catch {
            await stream.close()
            throw error
        }
    }

    /// Sends the request and waits for the host's go-ahead. A host that does not trust this device, or does not offer the
    /// request, simply closes the connection: that is reported as `LinkError.rejected`.
    private static func begin(_ request: LinkRequest, on secure: SecureByteStream) async throws {
        try await secure.write(Data([request.rawValue]))
        let answer: Data
        do {
            answer = try await secure.read(exactly: 1)
        } catch let error as LinkError {
            throw error
        } catch {
            throw LinkError.rejected
        }
        guard answer.first == LinkWire.ready else { throw LinkError.protocolViolation("unexpected answer to the request") }
    }

    /// Connects to a Bonjour instance of the link service; the system resolves the name. A code that was put on screen a
    /// moment ago may not be announced yet, so a failed attempt is retried until `timeout` has passed.
    static func connect(instance: String, timeout: Duration) async throws -> NWByteStream {
        let endpoint = NWEndpoint.service(name: instance, type: LinkService.bonjourType, domain: "local.", interface: nil)
        let deadline = ContinuousClock.now + timeout
        while true {
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else { throw LinkError.notFound }
            let stream = NWByteStream(endpoint: endpoint)
            do {
                // A name nobody advertises leaves the connection resolving for ever, so the wait is bounded from outside.
                try await withDeadline(remaining, closing: stream) { try await stream.connect(waitingPatience: remaining) }
                return stream
            } catch {
                await stream.close()
                if Task.isCancelled { throw LinkError.cancelled }
            }
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                throw LinkError.cancelled
            }
        }
    }
}
