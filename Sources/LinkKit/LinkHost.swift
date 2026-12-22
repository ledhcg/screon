import Foundation
import Network
import OpticalLink
import PairingKit
import RFBCrypto
import RFBKit

/// An authenticated connection, from a fresh pairing or a resume, together with what the peer asked for.
public struct LinkSession: Sendable {
    public let peerFingerprint: Data
    public let request: LinkRequest
    public let stream: SecureByteStream
}

/// The showing side of a link: listens on the local network, puts single-use pairing codes on offer, and admits peers
/// that either pair with the code on screen or prove an identity already in the trust store.
///
/// Everything that arrives before authentication is treated as hostile: at most a handful of unauthenticated connections
/// at a time, a deadline on every read, handshake messages of at most 512 bytes, and no work beyond one key agreement and
/// one signature per connection.
public actor LinkHost {
    public struct Configuration: Sendable {
        public var identity: any IdentitySigner
        /// The name this device shows to peers. At most 64 UTF-8 bytes.
        public var name: String
        public var role: PairingMessage.Role
        public var trust: any TrustStore
        /// Advertise `LinkService.stableInstanceName` so paired peers can find this host to resume.
        public var advertiseStableName: Bool
        /// Advertise `LinkService.pairingInstanceName` while a code is on screen. Off only for tests that connect by port.
        public var advertisePairingName = true
        /// How long an unauthenticated peer may take over any single handshake message.
        public var handshakeDeadline: Duration = .seconds(10)
        /// How long the host waits for the scanner's acknowledgement before giving up on a pairing.
        public var acknowledgementDeadline: Duration = .seconds(5)
        /// A code that nobody is using is replaced after this long.
        public var codeLifetime: Duration = .seconds(60)
        public var maximumPendingConnections = 4

        public init(
            identity: any IdentitySigner, name: String, role: PairingMessage.Role, trust: any TrustStore,
            advertiseStableName: Bool = true
        ) {
            self.identity = identity
            self.name = name
            self.role = role
            self.trust = trust
            self.advertiseStableName = advertiseStableName
        }
    }

    public enum Event: Sendable {
        /// A new code to show in the halo. The previous one is dead.
        case codeChanged(PairingMessage)
        /// A scanner connected and proved it read the code: tighten the halo.
        case pairingStarted
        /// The scanner acknowledged the pairing and is now in the trust store.
        case paired(PeerIdentity)
        /// The code on screen was used up by an attempt that did not complete.
        case pairingFailed
        /// An authenticated connection with its request. The receiver owns the stream and must close it.
        case session(LinkSession)
    }

    private struct ActivePairing {
        let generation: UInt64
        var responder: PairingResponder
    }

    public nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let configuration: Configuration
    private let queue = DispatchQueue(label: "LinkKit.LinkHost")

    private var listener: NWListener?
    private var pairingListener: NWListener?
    private var pairing: ActivePairing?
    private var generation: UInt64 = 0
    private var isPairingMode = false
    /// The colours to show codes in; nil gives every code other colours than the one before.
    private var palette: OrbPalette?
    private var lastPalette: OrbPalette?
    private var pending = 0
    private var expiry: Task<Void, Never>?

    public init(configuration: Configuration) {
        self.configuration = configuration
        (events, continuation) = AsyncStream<Event>.makeStream(bufferingPolicy: .bufferingNewest(64))
    }

    /// The port the host listens on, once started.
    public var port: UInt16? { listener?.port?.rawValue }

    /// Listens on a port the system picks and, if configured, advertises the stable name.
    public func start() async throws {
        guard listener == nil else { return }
        try PeerIdentity.validate(name: configuration.name)
        let service = configuration.advertiseStableName
            ? LinkService.stableInstanceName(fingerprint: IdentityFingerprint.of(configuration.identity.publicKey)) : nil
        listener = try await makeListener(serviceName: service)
    }

    /// Puts a fresh code on offer and emits `codeChanged`. The host keeps replacing used or expired codes until `endPairing()`.
    public func beginPairing() async throws {
        guard listener != nil else { throw LinkError.rejected }
        isPairingMode = true
        do {
            try await issueCode()
        } catch {
            await endPairing()
            throw error
        }
    }

    /// Sets the colours for codes from now on. The code on show keeps its own until `refreshCode()`.
    public func setPalette(_ palette: OrbPalette?) {
        self.palette = palette
    }

    /// Replaces the code on show right away. Does nothing while a device is using it, or when no code is on offer.
    public func refreshCode() async {
        guard isPairingMode, pairing?.responder.phase == .waiting else { return }
        await replaceCode()
    }

    public func endPairing() async {
        isPairingMode = false
        expiry?.cancel()
        expiry = nil
        if var active = pairing {
            active.responder.abort()
            pairing = nil
        }
        pairingListener?.cancel()
        pairingListener = nil
    }

    public func stop() async {
        await endPairing()
        listener?.cancel()
        listener = nil
        continuation.finish()
    }

    // MARK: Listening

    private func makeListener(serviceName: String?) async throws -> NWListener {
        let listener = try NWListener(using: .rfbTCP)
        if let serviceName {
            listener.service = NWListener.Service(name: serviceName, type: LinkService.bonjourType)
        }
        listener.newConnectionHandler = { [weak self] connection in
            let stream = ConnectionByteStream(connection: connection)
            Task {
                guard let self else {
                    await stream.close()
                    return
                }
                await self.accept(stream)
            }
        }
        let (states, stateContinuation) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { state in
            stateContinuation.yield(state)
            switch state {
            case .ready, .failed, .cancelled: stateContinuation.finish()
            default: break
            }
        }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready: return listener
            case .failed(let error):
                listener.cancel()
                throw error
            case .cancelled: throw LinkError.cancelled
            default: continue
            }
        }
        listener.cancel()
        throw LinkError.cancelled
    }

    // MARK: Codes

    private func issueCode() async throws {
        generation += 1
        let current = generation
        let responder = try PairingResponder(identity: configuration.identity, name: configuration.name)
        let next = try palette ?? otherPalette()
        lastPalette = next
        let rendezvous = PairingMessage.rendezvous(try SecureRandom.bytes(PairingMessage.rendezvousLength), wearing: next)
        let message = try PairingMessage(
            role: configuration.role, secret: Array(responder.secret), rendezvous: rendezvous,
            fingerprint: Array(responder.fingerprint), commitment: Array(responder.commitment)
        )
        pairing = ActivePairing(generation: current, responder: responder)

        if configuration.advertisePairingName {
            let name = LinkService.pairingInstanceName(rendezvous: rendezvous)
            if let pairingListener {
                pairingListener.service = NWListener.Service(name: name, type: LinkService.bonjourType)
            } else {
                let fresh = try await makeListener(serviceName: name)
                // The await above let other work in: only keep the listener if this code is still the current one.
                guard generation == current, isPairingMode else {
                    fresh.cancel()
                    return
                }
                pairingListener = fresh
            }
        }
        continuation.yield(.codeChanged(message))

        expiry?.cancel()
        let lifetime = configuration.codeLifetime
        expiry = Task { [weak self] in
            do {
                try await Task.sleep(for: lifetime)
            } catch {
                return
            }
            await self?.expire(current)
        }
    }

    /// Any palette but the last one, so that a refreshed code is seen to be a new one.
    private func otherPalette() throws -> OrbPalette {
        let choices = OrbPalette.allCases.filter { $0 != lastPalette }
        return choices[Int(try SecureRandom.bytes(1).first ?? 0) % choices.count]
    }

    /// Replaces a code nobody used. One that is mid-handshake is left alone: its attempt ends in success or failure soon,
    /// and both replace it.
    private func expire(_ expired: UInt64) async {
        guard isPairingMode, let active = pairing, active.generation == expired, active.responder.phase == .waiting else { return }
        await replaceCode()
    }

    private func replaceCode() async {
        guard isPairingMode else {
            pairing = nil
            return
        }
        do {
            try await issueCode()
        } catch {
            await endPairing()
        }
    }

    /// Runs one step of the single-use responder. The responder is written back even when the step throws, because a failed
    /// step is exactly what uses it up.
    private func step<T>(_ attempt: UInt64, _ body: (inout PairingResponder) throws -> T) throws -> T {
        guard var active = pairing, active.generation == attempt else { throw LinkError.rejected }
        defer { pairing = active }
        return try body(&active.responder)
    }

    private func pairingFailed(_ attempt: UInt64) async {
        guard let active = pairing, active.generation == attempt else { return }
        pairing = nil
        continuation.yield(.pairingFailed)
        await replaceCode()
    }

    // MARK: Connections

    private func accept(_ stream: ConnectionByteStream) async {
        guard pending < configuration.maximumPendingConnections else {
            await stream.close()
            return
        }
        pending += 1
        defer { pending -= 1 }
        do {
            let deadline = configuration.handshakeDeadline
            try await withDeadline(deadline, closing: stream) { try await stream.start() }
            let first = Data(try await readHandshake(stream))
            guard first.count > LinkWire.magic.count, first.prefix(LinkWire.magic.count) == LinkWire.magic else {
                throw LinkError.protocolViolation("unknown greeting")
            }
            switch first[LinkWire.magic.count] {
            case LinkWire.opticalHello: try await servePairing(first, stream)
            case LinkWire.resumeHello: try await serveResume(first, stream)
            default: throw LinkError.protocolViolation("unknown flow")
            }
        } catch {
            await stream.close()
        }
    }

    private func readHandshake(_ stream: any ByteStream) async throws -> Data {
        try await withDeadline(configuration.handshakeDeadline, closing: stream) { try await LinkFraming.read(from: stream) }
    }

    private func readRequest(_ secure: SecureByteStream) async throws -> LinkRequest {
        let byte = try await withDeadline(configuration.handshakeDeadline, closing: secure) { try await secure.read(exactly: 1) }
        guard let value = byte.first, let request = LinkRequest(rawValue: value) else {
            throw LinkError.protocolViolation("unknown request")
        }
        return request
    }

    private func servePairing(_ hello: Data, _ stream: any ByteStream) async throws {
        guard isPairingMode, let attempt = pairing?.generation else { throw LinkError.rejected }
        let secure: SecureByteStream
        let peer: PeerIdentity
        do {
            // A second hello for the same code fails the responder here, which also dooms the attempt already under way:
            // two devices that both know one secret means the secret leaked.
            let confirmation = try step(attempt) { try $0.receiveHello(hello) }
            try await LinkFraming.write(confirmation, to: stream)
            let identity = try await readHandshake(stream)
            let (reply, result) = try step(attempt) { try $0.receiveIdentity(identity) }
            continuation.yield(.pairingStarted)
            try await LinkFraming.write(reply, to: stream)

            let channel = SecureByteStream(inner: stream, channel: result.channel)
            let acknowledgement = try await withDeadline(configuration.acknowledgementDeadline, closing: stream) {
                try await channel.read(exactly: 1)
            }
            guard acknowledgement.first == LinkWire.acknowledgement else {
                throw LinkError.protocolViolation("missing acknowledgement")
            }
            try await configuration.trust.add(result.peer)
            secure = channel
            peer = result.peer
        } catch {
            await pairingFailed(attempt)
            throw error
        }
        if pairing?.generation == attempt { pairing = nil }
        continuation.yield(.paired(peer))
        await replaceCode()

        try await admit(secure, peerFingerprint: peer.fingerprint)
    }

    private func serveResume(_ hello: Data, _ stream: any ByteStream) async throws {
        // The handshake looks keys up synchronously, so it gets a snapshot of the (small, capped) trust store.
        let trusted = Dictionary(
            await configuration.trust.all().map { ($0.fingerprint, $0.publicKey) }, uniquingKeysWith: { first, _ in first }
        )
        var responder = try ResumeResponder(identity: configuration.identity) { trusted[$0] }
        try await LinkFraming.write(try responder.receiveHello(hello), to: stream)
        let result = try responder.receiveProof(try await readHandshake(stream))
        let secure = SecureByteStream(inner: stream, channel: result.channel)
        try await admit(secure, peerFingerprint: result.peerFingerprint)
    }

    /// Reads the request of an authenticated peer, tells it to go ahead, and hands the stream to whoever consumes the events.
    private func admit(_ secure: SecureByteStream, peerFingerprint: Data) async throws {
        let request = try await readRequest(secure)
        try await secure.write(Data([LinkWire.ready]))
        continuation.yield(.session(LinkSession(peerFingerprint: peerFingerprint, request: request, stream: secure)))
    }

    /// Unauthenticated connections being served right now.
    var pendingConnections: Int { pending }
}
