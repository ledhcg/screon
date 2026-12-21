import Foundation
import LinkKit
import Observation
import os
import OpticalLink
import PairingKit
import RFBKit

/// Everything the helper knows and does. The views only read it and call its actions.
@MainActor
@Observable
final class HelperModel {
    enum Pairing: Equatable {
        /// The pairing window is closed; no code exists.
        case off
        /// Preparing the first code.
        case preparing
        case showing(PairingMessage)
        /// A device read the code and is completing the handshake.
        case engaged(PairingMessage)
        case paired(name: String)
    }

    enum ScreenSharing: Equatable {
        case unknown, on, off
    }

    static let shared = HelperModel()

    private(set) var pairing: Pairing = .off
    private(set) var devices: [TrustedPeer] = []
    private(set) var screenSharing: ScreenSharing = .unknown
    /// Devices controlling this Mac through the helper right now.
    private(set) var activeSessions = 0
    /// Why the helper could not start, in words for the user.
    private(set) var startFailure: String?
    /// The device paired most recently in this window, so the user can take it back.
    private(set) var lastPaired: TrustedPeer?

    @ObservationIgnored private var host: LinkHost?
    @ObservationIgnored private var trust: FileTrustStore?
    @ObservationIgnored private var started = false
    /// Live sessions by device, so removing a device also ends what it has open.
    @ObservationIgnored private let sessions = LinkSessionRegistry()

    private static let log = Logger(subsystem: "com.ledinhcuong.screon.link", category: "helper")

    static let screenSharingPort: UInt16 = 5900

    /// Starts listening for paired devices. Safe to call more than once.
    func start() async {
        guard !started else { return }
        started = true
        Self.log.notice("starting")
        do {
            let identity = try DeviceIdentity.loadOrCreate()
            Self.log.notice("identity ready, hardware bound: \(identity.isHardwareBound, privacy: .public)")
            let trust = FileTrustStore(fileURL: Self.trustFileURL())
            let host = LinkHost(configuration: LinkHost.Configuration(
                identity: identity, name: Self.computerName, role: .mac, trust: trust, advertiseStableName: true
            ))
            self.trust = trust
            self.host = host
            try await host.start()
            let port = await host.port ?? 0
            Self.log.notice("listening on port \(port, privacy: .public)")
            devices = await trust.all()
            Task { [weak self] in
                for await event in host.events { await self?.handle(event) }
            }
            await checkScreenSharing()
        } catch {
            // The error types here carry status codes and case names only, never keys or secrets.
            Self.log.error("start failed: \(String(describing: error), privacy: .public)")
            started = false
            startFailure = String(localized: "Screon Link could not start. Quit and open it again.")
        }
    }

    // MARK: Pairing

    func beginPairing() async {
        guard pairing == .off else { return }
        pairing = .preparing
        lastPaired = nil
        await checkScreenSharing()
        do {
            try await host?.beginPairing()
        } catch {
            pairing = .off
        }
    }

    func endPairing() async {
        await host?.endPairing()
        pairing = .off
    }

    /// Shows a fresh code after a pairing, for the next device.
    func pairAnother() async {
        pairing = .off
        await beginPairing()
    }

    func undoLastPairing() async {
        guard let peer = lastPaired else { return }
        await remove(peer)
        lastPaired = nil
        await pairAnother()
    }

    func remove(_ peer: TrustedPeer) async {
        try? await trust?.remove(fingerprint: peer.fingerprint)
        devices = await trust?.all() ?? []
        // Removing a device must cut it off now, not only the next time it tries to connect.
        await sessions.closeAll(fingerprint: peer.fingerprint)
    }

    private func handle(_ event: LinkHost.Event) async {
        switch event {
        case .codeChanged(let message):
            // A finished pairing stays on screen until the user moves on; a new code must not replace it.
            if case .paired = pairing { return }
            if pairing != .off { pairing = .showing(message) }
        case .pairingStarted:
            if case .showing(let message) = pairing { pairing = .engaged(message) }
        case .paired(let peer):
            devices = await trust?.all() ?? []
            lastPaired = devices.first { $0.publicKey == peer.publicKey }
            pairing = .paired(name: peer.name)
            await host?.endPairing()
        case .pairingFailed:
            if case .engaged(let message) = pairing { pairing = .showing(message) }
        case .session(let session):
            Task { await self.serve(session) }
        default:
            break
        }
    }

    // MARK: Sessions

    /// Connects an authenticated device to this Mac's Screen Sharing. The helper only moves bytes: signing in to the Mac
    /// still happens between the device and Screen Sharing itself.
    private func serve(_ session: LinkSession) async {
        // Registered before anything else is awaited: removing the device from now on closes this session, including while it is
        // still connecting to Screen Sharing. `remove` takes the device out of the trust store first and closes sessions second, so a
        // session that registers after the closing is caught by the trust check before relaying.
        let token = await sessions.register(fingerprint: session.peerFingerprint, stream: session.stream)
        await relay(session)
        await sessions.unregister(token)
    }

    private func relay(_ session: LinkSession) async {
        guard session.request == .remoteControl else {
            await session.stream.close()
            return
        }
        let target = NWByteStream(host: "127.0.0.1", port: Self.screenSharingPort)
        do {
            try await target.connect()
        } catch {
            screenSharing = .off
            await session.stream.close()
            return
        }
        // Any local process can listen on port 5900 and a Mac account password would travel to it, so a server that does not
        // announce itself the way Apple's Screen Sharing does is refused before a single byte reaches the device. This is a sanity
        // check, not proof: a process that copies the announcement passes it, and a sandboxed app cannot see who owns the socket.
        guard let hello = await Self.readHello(from: target), hello == Self.appleHello else {
            screenSharing = .off
            await target.close()
            await session.stream.close()
            return
        }
        // The device may have been removed while this session was connecting.
        guard await trust?.publicKey(forFingerprint: session.peerFingerprint) != nil else {
            await target.close()
            await session.stream.close()
            return
        }
        do {
            try await session.stream.write(hello)
        } catch {
            await target.close()
            await session.stream.close()
            return
        }
        screenSharing = .on
        activeSessions += 1
        await LinkRelay.run(session.stream, target)
        activeSessions -= 1
    }

    /// The version line Apple's Screen Sharing sends first (`docs/protocol-notes.md`).
    nonisolated static let appleHello = Data("RFB 003.889\n".utf8)

    /// The first line the server sends, or nil if nothing comes within a few seconds.
    private static func readHello(from stream: NWByteStream) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask { try? await stream.read(exactly: 12) }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Screen Sharing announces itself with an RFB version line. Anything else on that port is not it.
    func checkScreenSharing() async {
        let stream = NWByteStream(host: "127.0.0.1", port: Self.screenSharingPort)
        let reachable: Bool = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                guard (try? await stream.connect()) != nil, let hello = try? await stream.read(exactly: 12) else { return false }
                return hello == Self.appleHello
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            await stream.close()
            return first
        }
        screenSharing = reachable ? .on : .off
    }

    // MARK: Environment

    private static var computerName: String {
        let name = Host.current().localizedName ?? "Mac"
        return String(name.prefix(48))
    }

    private static func trustFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Screon Link", isDirectory: true).appendingPathComponent("paired-devices.json")
    }
}
