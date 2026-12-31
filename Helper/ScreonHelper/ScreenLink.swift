import Foundation
import HelperCore
import LinkKit
import MirrorKit
import Observation
import OpticalLink
import os
import PairingKit
import RFBKit

/// The orb and what follows from it: shows single-use codes, remembers the devices that scanned one, carries their Screen Sharing
/// sessions to this Mac inside an encrypted tunnel, and hands App Mode invitations to a device that has just paired.
@MainActor @Observable
final class ScreenLink {
    enum Pairing: Equatable {
        /// No code exists.
        case off
        case preparing
        case showing(PairingMessage)
        /// A device read the code and is completing the handshake.
        case engaged(PairingMessage?)
        /// The device also asked for App Mode: the person at the Mac has to approve.
        case approving(name: String)
        case paired(name: String)
        /// The person at the Mac refused, or the device went away.
        case declined
        case unavailable
    }

    enum ScreenSharing: Equatable { case unknown, on, off }

    /// A Screen Sharing session running through the tunnel.
    struct Session: Identifiable, Equatable {
        let id = UUID()
        let fingerprint: Data
        let since = Date()
    }

    private(set) var pairing: Pairing = .off
    private(set) var devices: [TrustedPeer] = []
    private(set) var screenSharing: ScreenSharing = .unknown
    private(set) var sessions: [Session] = []
    private(set) var isListening = false
    /// The device paired most recently in this window, so the user can take it back.
    private(set) var lastPaired: TrustedPeer?
    /// The code the orb on screen is made of. It outlives the code itself, so the same particles go on to form the check mark.
    private(set) var orb: PairingMessage?

    /// Only then may the orb carry data.
    var isTransmitting: Bool {
        switch pairing {
        case .showing, .engaged: true
        default: false
        }
    }

    /// `DeviceEntry.id` of the device being let in, while an approval is pending.
    var arrivingDeviceID: String? { devices.first { $0.publicKey == arrival?.peer.publicKey }?.id }

    /// Makes a single-use App Mode invitation. Set by the owner, which runs the App Mode service.
    @ObservationIgnored var makeInvitation: () async throws -> String = { throw LinkError.rejected }

    /// A device that has scanned the orb in this window and whose pairing is not finished on screen yet.
    private struct Arrival {
        let peer: PeerIdentity
        /// It was already trusted before: refusing it now must not remove it.
        let wasKnown: Bool
        var invited = false
    }

    let microphone = Microphone()
    /// Follows the login of each relayed session.
    private final class Login: Sendable {
        let fingerprint: Data
        private let watcher = OSAllocatedUnfairLock(initialState: RemoteLoginWatcher())
        init(fingerprint: Data) { self.fingerprint = fingerprint }
        var isSignedIn: Bool { watcher.withLock { $0.isSignedIn } }
        func saw(_ bytes: Data, fromDevice: Bool) {
            watcher.withLock { fromDevice ? $0.fromClient(bytes) : $0.fromServer(bytes) }
        }
    }

    @ObservationIgnored private var logins: [UUID: Login] = [:]
    @ObservationIgnored private var videos: [Data: SecureByteStream] = [:]
    @ObservationIgnored private var host: LinkHost?
    private(set) var isStarting = false
    @ObservationIgnored private var trust: FileTrustStore?
    @ObservationIgnored private var arrival: Arrival?
    @ObservationIgnored private var arrivalDeadline: Task<Void, Never>?
    /// Live sessions by device, so removing a device also ends what it has open.
    @ObservationIgnored private let registry = LinkSessionRegistry()

    private static let log = Logger(subsystem: "app.screon.helper", category: "link")
    static let screenSharingPort: UInt16 = 5900
    /// An approval waits at most this long (`ApprovalCenter.timeout` is shorter).
    private static let approvalPatience = Duration.seconds(130)

    // MARK: Lifecycle

    /// Starts listening for paired devices. Safe to call again after a failure.
    func start() async {
        guard host == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        do {
            // A Keychain item of its own: the one Screon Link made belongs to that app, and asking for it would raise a password prompt.
            // Off the main actor: macOS may stop here to ask for the Keychain, and the windows must stay alive meanwhile.
            let identity = try await Task.detached {
                try DeviceIdentity.loadOrCreate(service: "com.ledinhcuong.screon.mac-link-identity")
            }.value
            let trust = FileTrustStore(fileURL: try Self.trustFileURL())
            let host = LinkHost(configuration: LinkHost.Configuration(
                identity: identity, name: Self.computerName, role: .mac, trust: trust, advertiseStableName: true
            ))
            self.trust = trust
            self.host = host
            try await host.start()
            isListening = true
            devices = await trust.all()
            Task { [weak self] in
                for await event in host.events { await self?.handle(event) }
            }
        } catch {
            // The error types here carry status codes and case names only, never keys or secrets.
            Self.log.error("start failed: \(String(describing: error), privacy: .public)")
            await host?.stop()
            host = nil
            isListening = false
        }
        await checkScreenSharing()
    }

    func stop() async {
        await host?.stop()
        host = nil
        isListening = false
        pairing = .off
        for device in devices { await registry.closeAll(fingerprint: device.fingerprint) }
    }

    // MARK: Pairing

    func beginPairing() async {
        settleArrival()
        lastPaired = nil
        pairing = .preparing
        if host == nil { await start() }
        do {
            guard let host else { throw LinkError.rejected }
            try await host.beginPairing()
        } catch {
            pairing = .unavailable
        }
    }

    /// A new code, at once. The old one stops working.
    func refreshCode() async {
        if case .showing = pairing { await host?.refreshCode() }
    }

    func endPairing() async {
        // Closing the window while the Mac is still being asked means no.
        if arrival?.invited == true { await invitationFinished(accepted: false) }
        settleArrival()
        await host?.endPairing()
        pairing = .off
    }

    func undoLastPairing() async {
        guard let peer = lastPaired else { return }
        await remove(fingerprint: peer.fingerprint)
        lastPaired = nil
    }

    func remove(fingerprint: Data) async {
        try? await trust?.remove(fingerprint: fingerprint)
        devices = await trust?.all() ?? []
        // Removing a device must cut it off now, not only the next time it tries to connect.
        await registry.closeAll(fingerprint: fingerprint)
    }

    func rename(fingerprint: Data, to name: String) async {
        try? await trust?.rename(fingerprint: fingerprint, to: name)
        devices = await trust?.all() ?? []
    }

    /// The App Mode pairing that `makeInvitation` started has been approved and completed, or refused.
    func invitationFinished(accepted: Bool) async {
        guard let current = arrival, current.invited else { return }
        if accepted {
            await finishArrival()
        } else {
            settleArrival()
            if !current.wasKnown { await remove(fingerprint: current.peer.fingerprint) }
            pairing = .declined
            await host?.endPairing()
        }
    }

    private func settleArrival() {
        arrival = nil
        arrivalDeadline?.cancel()
        arrivalDeadline = nil
    }

    private func finishArrival() async {
        guard let current = arrival else { return }
        settleArrival()
        // The picture first: the other device starts its animation at this moment too.
        pairing = .paired(name: current.peer.name)
        lastPaired = current.wasKnown ? nil : devices.first { $0.publicKey == current.peer.publicKey }
        await host?.endPairing()
    }

    private func handle(_ event: LinkHost.Event) async {
        switch event {
        case .codeChanged(let message):
            switch pairing {
            case .preparing, .showing: show(message)
            case .engaged where arrival == nil: show(message)
            default: break // a finished pairing stays on screen until the user moves on
            }
        case .pairingStarted:
            if case .showing(let message) = pairing { pairing = .engaged(message) }
        case .paired(let peer):
            let wasKnown = devices.contains { $0.publicKey == peer.publicKey }
            devices = await trust?.all() ?? []
            guard pairing != .off else { return }
            arrival = Arrival(peer: peer, wasKnown: wasKnown)
            // The request follows within a moment and says whether an approval is needed. If it never comes, the pairing still stands.
            waitForArrival(.seconds(3)) { await $0.finishArrival() }
        case .pairingFailed:
            if case .engaged(let message?) = pairing { pairing = .showing(message) }
        case .session(let session):
            await receive(session)
        }
    }

    private func show(_ message: PairingMessage) {
        orb = message
        pairing = .showing(message)
    }

    private func waitForArrival(_ limit: Duration, then action: @escaping @MainActor (ScreenLink) async -> Void) {
        arrivalDeadline?.cancel()
        arrivalDeadline = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, let self else { return }
            await action(self)
        }
    }

    private func receive(_ session: LinkSession) async {
        let isArriving = arrival?.invited == false && arrival?.peer.fingerprint == session.peerFingerprint
        switch session.request {
        case .remoteControl:
            if isArriving { await finishArrival() }
            Task { await self.serve(session) }
        case .microphone:
            if isArriving { await finishArrival() }
            Task { await self.serveMicrophone(session) }
        case .screenVideo:
            Task { await self.serveVideo(session) }
        case .appModeInvitation:
            // Only a device that scanned the orb now on screen gets one. A device paired earlier cannot raise approval prompts at will.
            guard isArriving else { return await session.stream.close() }
            arrival?.invited = true
            pairing = .approving(name: arrival?.peer.name ?? "")
            waitForArrival(Self.approvalPatience) { await $0.invitationFinished(accepted: false) }
            Task {
                do {
                    let text = try await self.makeInvitation()
                    try await LinkBlob.send(Data(text.utf8), over: session.stream)
                } catch {
                    Self.log.error("invitation failed: \(String(describing: error), privacy: .public)")
                    await self.invitationFinished(accepted: false)
                }
                await session.stream.close()
            }
        case .transfer:
            await session.stream.close()
        }
    }

    /// Registered first and checked against the trust store after, for the same reason as in `serve`.
    private func serveMicrophone(_ session: LinkSession) async {
        let token = await registry.register(fingerprint: session.peerFingerprint, stream: session.stream)
        if await trust?.publicKey(forFingerprint: session.peerFingerprint) != nil {
            await microphone.serve(session)
        } else {
            await session.stream.close()
        }
        await registry.unregister(token)
    }

    /// The screen as video, only for a device whose owner has signed in to this Mac through Screen Sharing, and only as long as that session
    /// lasts: being paired lets a device call, not look.
    private func serveVideo(_ session: LinkSession) async {
        let token = await registry.register(fingerprint: session.peerFingerprint, stream: session.stream)
        defer { Task { await registry.unregister(token) } }
        guard await trust?.publicKey(forFingerprint: session.peerFingerprint) != nil else { return await session.stream.close() }
        // Whose login it was is not known here, so it must be the only one possible: see `ScreenOwner`.
        // And the answer "signed in" counts only from the real Screen Sharing: see `ScreenSharingServer`.
        guard isSignedIn(session.peerFingerprint), ScreenSharingServer.isTrustworthy(port: Self.screenSharingPort), ScreenOwner.isOnlyAccount() else {
            try? await session.stream.write(MirrorMessage.refused(.notSignedIn).wireBytes)
            return await session.stream.close()
        }
        // One video for each device: a new one replaces the old.
        await videos.updateValue(session.stream, forKey: session.peerFingerprint)?.close()
        await ScreenCaster(source: DisplaySource()).run(over: session.stream)
        if videos[session.peerFingerprint] === session.stream { videos[session.peerFingerprint] = nil }
    }

    private func isSignedIn(_ fingerprint: Data) -> Bool { logins.values.contains { $0.fingerprint == fingerprint && $0.isSignedIn } }

    // MARK: Screen Sharing sessions

    /// Connects an authenticated device to this Mac's Screen Sharing. This app only moves bytes: signing in to the Mac still happens
    /// between the device and Screen Sharing itself.
    private func serve(_ session: LinkSession) async {
        // Registered before anything else is awaited: removing the device from now on closes this session, including while it is
        // still connecting to Screen Sharing. `remove` takes the device out of the trust store first and closes sessions second, so a
        // session that registers after the closing is caught by the trust check before relaying.
        let token = await registry.register(fingerprint: session.peerFingerprint, stream: session.stream)
        await relay(session)
        await registry.unregister(token)
    }

    private func relay(_ session: LinkSession) async {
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
        // check, not proof: a process that copies the announcement passes it.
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
        let entry = Session(fingerprint: session.peerFingerprint)
        sessions.append(entry)
        let login = Login(fingerprint: session.peerFingerprint)
        logins[entry.id] = login
        await LinkRelay.run(session.stream, target) { login.saw($0, fromDevice: $1) }
        logins[entry.id] = nil
        sessions.removeAll { $0.id == entry.id }
        if !isSignedIn(session.peerFingerprint) { await videos.removeValue(forKey: session.peerFingerprint)?.close() }
    }

    /// Ends the Screen Sharing sessions of one device without forgetting it.
    /// Everybody, including a device that only speaks.
    func disconnectAll() async { await registry.closeAll() }

    func disconnect(fingerprint: Data) async { await registry.closeAll(fingerprint: fingerprint) }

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
            // A read does not notice cancellation: close the stream under it, or this would wait for a silent server for ever.
            if first == nil { await stream.close() }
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
        let next: ScreenSharing = reachable ? .on : .off
        if next != screenSharing { screenSharing = next }
    }

    // MARK: Environment

    private static var computerName: String {
        var name = Host.current().localizedName ?? "Mac"
        while name.utf8.count > 64 { name.removeLast() }
        return name
    }

    /// Next to the App Mode devices, which are a separate list with separate keys.
    private static func trustFileURL() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appending(path: "Screon Helper", directoryHint: .isDirectory)
            .appending(path: "linked-devices.json", directoryHint: .notDirectory)
    }
}
