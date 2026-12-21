import Foundation
import OpticalLink
import PairingKit
import RFBKit
@testable import LinkKit

/// One direction of an in-memory connection.
actor PipeBuffer {
    private var data = Data()
    private var isClosed = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func append(_ bytes: Data) throws {
        guard !isClosed else { throw RFBError.connectionClosed }
        data.append(bytes)
        wake()
    }

    func close() {
        isClosed = true
        wake()
    }

    func read(atLeast minimum: Int, atMost maximum: Int) async throws -> Data {
        while data.count < minimum {
            if isClosed { throw RFBError.connectionClosed }
            await withCheckedContinuation { waiters.append($0) }
        }
        let head = Data(data.prefix(maximum))
        data = Data(data.dropFirst(head.count))
        return head
    }

    private func wake() {
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume() }
    }
}

/// One end of an in-memory duplex connection. Closing either end closes both directions.
final class PipeStream: ByteStream {
    private let incoming: PipeBuffer
    private let outgoing: PipeBuffer

    private init(incoming: PipeBuffer, outgoing: PipeBuffer) {
        self.incoming = incoming
        self.outgoing = outgoing
    }

    static func pair() -> (PipeStream, PipeStream) {
        let a = PipeBuffer(), b = PipeBuffer()
        return (PipeStream(incoming: a, outgoing: b), PipeStream(incoming: b, outgoing: a))
    }

    func read(exactly count: Int) async throws -> Data {
        guard count > 0 else { return Data() }
        return try await incoming.read(atLeast: count, atMost: count)
    }

    func readSome(maxCount: Int) async throws -> Data {
        guard maxCount > 0 else { return Data() }
        return try await incoming.read(atLeast: 1, atMost: maxCount)
    }

    func write(_ data: Data) async throws {
        try await outgoing.append(data)
    }

    func close() async {
        await incoming.close()
        await outgoing.close()
    }
}

/// Flips one bit of the write with the given index, like an attacker on the wire.
actor TamperingStream: ByteStream {
    private let inner: any ByteStream
    private let target: Int
    private var writes = 0

    init(inner: any ByteStream, tamperWrite target: Int) {
        self.inner = inner
        self.target = target
    }

    func read(exactly count: Int) async throws -> Data { try await inner.read(exactly: count) }
    func readSome(maxCount: Int) async throws -> Data { try await inner.readSome(maxCount: maxCount) }
    func close() async { await inner.close() }

    func write(_ data: Data) async throws {
        var bytes = data
        if writes == target, let last = bytes.indices.last { bytes[last] ^= 0x01 }
        writes += 1
        try await inner.write(bytes)
    }
}

/// A matching pair of channels from a real optical handshake between two synthetic identities.
func channelPair() throws -> (initiator: SecureChannel, responder: SecureChannel) {
    var responder = try PairingResponder(identity: SoftwareIdentity(), name: "mac")
    var initiator = try PairingInitiator(
        secret: responder.secret, expectedFingerprint: responder.fingerprint, expectedCommitment: responder.commitment,
        identity: SoftwareIdentity(), name: "phone"
    )
    let confirmation = try responder.receiveHello(try initiator.hello())
    let (reply, hostResult) = try responder.receiveIdentity(try initiator.receiveConfirmation(confirmation))
    return (try initiator.receiveIdentity(reply).channel, hostResult.channel)
}

/// Two `SecureByteStream`s talking to each other over an in-memory pipe.
func securePair() throws -> (SecureByteStream, SecureByteStream, raw: (PipeStream, PipeStream)) {
    let pipe = PipeStream.pair()
    let channels = try channelPair()
    return (
        SecureByteStream(inner: pipe.0, channel: channels.initiator), SecureByteStream(inner: pipe.1, channel: channels.responder), pipe
    )
}

func patterned(_ count: Int, seed: UInt8 = 0) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
}

/// A started host that only tests on 127.0.0.1 talk to, plus its event iterator.
struct TestHost {
    let host: LinkHost
    let identity = SoftwareIdentity()
    let trust: any TrustStore
    var events: AsyncStream<LinkHost.Event>.Iterator

    init(
        trust: any TrustStore = MemoryTrustStore(), bonjour: Bool = false,
        configure: (inout LinkHost.Configuration) -> Void = { _ in }
    ) async throws {
        self.trust = trust
        var configuration = LinkHost.Configuration(
            identity: identity, name: "Test Mac", role: .mac, trust: trust, advertiseStableName: bonjour
        )
        configuration.advertisePairingName = bonjour
        configure(&configuration)
        host = LinkHost(configuration: configuration)
        events = host.events.makeAsyncIterator()
        try await host.start()
    }

    func connect() async throws -> NWByteStream {
        let port = try #require(await host.port)
        let stream = NWByteStream(host: "127.0.0.1", port: port)
        try await stream.connect()
        return stream
    }

    /// Starts pairing mode and returns the first code.
    mutating func beginPairing() async throws -> PairingMessage {
        try await host.beginPairing()
        return try await nextCode()
    }

    mutating func nextCode() async throws -> PairingMessage {
        guard case .codeChanged(let message) = await events.next() else { throw LinkError.protocolViolation("expected a code") }
        return message
    }
}

import Testing
