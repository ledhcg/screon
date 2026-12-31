import Foundation
import os
import RFBKit

/// How Screon devices find each other on the local network.
public enum LinkService {
    public static let bonjourType = "_screon-link._tcp"

    /// Instance name while a code is on screen: lowercase hex of `PairingMessage.rendezvous` (8 characters).
    /// Random per code, so the advertisement says nothing about the computer or its owner.
    public static func pairingInstanceName(rendezvous: [UInt8]) -> String {
        hex(rendezvous)
    }

    /// Stable instance name of a paired helper: "screon-" + lowercase hex of the first 8 bytes of its identity fingerprint.
    public static func stableInstanceName(fingerprint: Data) -> String {
        "screon-" + hex(fingerprint.prefix(8))
    }

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { byte in
            let text = String(byte, radix: 16)
            return byte < 16 ? "0" + text : text
        }.joined()
    }
}

/// Failures of the link layer. Developer-facing: user wording lives in the app. No case carries key material or peer text.
public enum LinkError: Error, Equatable, Sendable {
    /// The peer's service could not be reached on the local network.
    case notFound
    case timedOut
    /// The peer, or this host, declined the request (no code on screen, too many connections, host not started).
    case rejected
    case protocolViolation(String)
    /// A length announced by the peer, or a payload to send, exceeds its cap.
    case tooLarge
    case cancelled
}

/// What the peer asked for after a secure channel is up: the first encrypted byte.
public enum LinkRequest: UInt8, Sendable {
    /// Relay this connection to the Mac's Screen Sharing server.
    case remoteControl = 1
    /// Receive saved computers from the peer.
    case transfer = 2
    /// Receive a single-use App Mode invitation. The Mac answers only a device that has paired a moment ago with the orb on its screen.
    case appModeInvitation = 3
    /// Speak into the Mac's virtual microphone (`MicKit`).
    case microphone = 4
    /// See the Mac's screen as video (`MirrorKit`), beside a `remoteControl` session that has signed in to the Mac.
    case screenVideo = 5
}

enum LinkWire {
    static let magic = Data("SLK1".utf8)
    static let opticalHello: UInt8 = 0x01
    static let resumeHello: UInt8 = 0x11
    /// First encrypted byte after an optical pairing: the scanner verified the host's identity and has stored it.
    static let acknowledgement: UInt8 = 0x06
    /// First encrypted byte from the host: the request was accepted and the stream now carries it.
    static let ready: UInt8 = 0x07
    static let band = 64 * 1024
}

/// Handshake messages on the wire: `u16 big-endian length | bytes`, length 1...512.
public enum LinkFraming {
    public static let maxHandshakeMessage = 512

    public static func write(_ message: Data, to stream: any ByteStream) async throws {
        guard !message.isEmpty else { throw LinkError.protocolViolation("empty handshake message") }
        guard message.count <= maxHandshakeMessage else { throw LinkError.tooLarge }
        try await stream.write(Data([UInt8(message.count >> 8), UInt8(message.count & 0xFF)]) + message)
    }

    /// The length is bounded before the body is read, so a peer cannot make this side allocate more than 512 bytes.
    public static func read(from stream: any ByteStream) async throws -> Data {
        let length = Int(try await stream.readUInt16())
        guard length > 0 else { throw LinkError.protocolViolation("empty handshake message") }
        guard length <= maxHandshakeMessage else { throw LinkError.tooLarge }
        return try await stream.read(exactly: length)
    }
}

/// One bounded blob over a secure stream: `u32 big-endian length | bytes`. Carries the saved-computers transfer.
public enum LinkBlob {
    public static let maxLength = 1 << 20
    /// An App Mode invitation is a short text.
    public static let maxInvitationLength = 2048

    public static func send(_ data: Data, over stream: any ByteStream) async throws {
        guard data.count <= maxLength else { throw LinkError.tooLarge }
        let count = UInt32(data.count)
        try await stream.write(Data([UInt8(count >> 24), UInt8(count >> 16 & 0xFF), UInt8(count >> 8 & 0xFF), UInt8(count & 0xFF)]))
        var offset = data.startIndex
        while offset < data.endIndex {
            let end = min(data.endIndex, offset + LinkWire.band)
            try await stream.write(Data(data[offset..<end]))
            offset = end
        }
    }

    /// The announced length is checked against `maxLength` before anything is read, and the body arrives in 64 KiB bands.
    public static func receive(from stream: any ByteStream, maxLength: Int = LinkBlob.maxLength) async throws -> Data {
        let length = Int(try await stream.readUInt32())
        guard length <= min(maxLength, LinkBlob.maxLength) else { throw LinkError.tooLarge }
        var data = Data()
        data.reserveCapacity(length)
        while data.count < length {
            data.append(try await stream.read(exactly: min(LinkWire.band, length - data.count)))
        }
        return data
    }
}

/// Runs `operation`, and closes `stream` if it has not finished within `deadline`.
///
/// A read on a `ByteStream` does not notice task cancellation, so the only way to bound one is to close the stream under it.
/// A timed-out operation therefore always leaves the stream closed, and reports `LinkError.timedOut`.
func withDeadline<T: Sendable>(
    _ deadline: Duration, closing stream: any ByteStream, _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let expired = OSAllocatedUnfairLock(initialState: false)
    return try await withThrowingTaskGroup(of: T?.self) { group in
        group.addTask {
            do {
                return try await operation()
            } catch {
                if expired.withLock({ $0 }) { throw LinkError.timedOut }
                throw error
            }
        }
        group.addTask {
            try await Task.sleep(for: deadline)
            expired.withLock { $0 = true }
            await stream.close()
            return nil
        }
        defer { group.cancelAll() }
        while let outcome = try await group.next() {
            if let outcome { return outcome }
            // The timer fired: the stream is closed, so the operation is about to fail. Its failure is reported as the timeout.
        }
        throw LinkError.timedOut
    }
}
