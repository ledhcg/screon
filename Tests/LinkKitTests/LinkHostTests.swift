import Foundation
import Network
import OpticalLink
import PairingKit
import RFBKit
import Testing
@testable import LinkKit

/// The same message with one bit of the secret flipped: what a device that did not see the screen would have.
private func withWrongSecret(_ message: PairingMessage) throws -> PairingMessage {
    var secret = message.secret
    secret[0] ^= 0x01
    return try PairingMessage(
        role: message.role, secret: secret, rendezvous: message.rendezvous, fingerprint: message.fingerprint,
        commitment: message.commitment
    )
}

@Suite("Link host and client over 127.0.0.1", .timeLimit(.minutes(1)))
struct LinkHostTests {
    @Test func pairingStoresThePeerAndOpensASession() async throws {
        var test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()
        #expect(code.role == .mac)
        #expect(Data(code.fingerprint) == IdentityFingerprint.of(test.identity.publicKey))

        let phone = SoftwareIdentity()
        let (peer, stream) = try await LinkClient.pair(
            using: code, over: try await test.connect(), identity: phone, name: "Test Phone", request: .remoteControl
        )
        #expect(peer.name == "Test Mac")
        #expect(peer.publicKey == test.identity.publicKey)

        guard case .pairingStarted = await test.events.next() else { Issue.record("expected pairingStarted"); return }
        guard case .paired(let paired) = await test.events.next() else { Issue.record("expected paired"); return }
        #expect(paired.name == "Test Phone")
        #expect(paired.publicKey == phone.publicKey)
        let next = try await test.nextCode()
        #expect(next.secret != code.secret, "a used code is replaced while pairing mode is on")
        #expect(next.commitment != code.commitment)
        guard case .session(let session) = await test.events.next() else { Issue.record("expected session"); return }
        #expect(session.request == .remoteControl)
        #expect(session.peerFingerprint == IdentityFingerprint.of(phone.publicKey))
        #expect(await test.trust.all().map(\.name) == ["Test Phone"])

        try await stream.write(patterned(30_000))
        #expect(try await session.stream.read(exactly: 30_000) == patterned(30_000))
        try await session.stream.write(Data("pong".utf8))
        #expect(try await stream.read(exactly: 4) == Data("pong".utf8))
        await stream.close()
        #expect(await test.host.pendingConnections == 0)
    }

    @Test func anInvitationTravelsOverTheFreshPairing() async throws {
        var test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()
        let (_, stream) = try await LinkClient.pair(
            using: code, over: try await test.connect(), identity: SoftwareIdentity(), name: "Test Pad", request: .appModeInvitation
        )
        while let event = await test.events.next() {
            guard case .session(let session) = event else { continue }
            #expect(session.request == .appModeInvitation)
            try await LinkBlob.send(Data("invitation".utf8), over: session.stream)
            break
        }
        let received = try await LinkBlob.receive(from: stream, maxLength: LinkBlob.maxInvitationLength)
        #expect(received == Data("invitation".utf8))
        await stream.close()
    }

    @Test func codesWearTheChosenColoursOrNewOnesEachTime() async throws {
        var test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        await test.host.setPalette(.nebula)
        let first = try await test.beginPairing()
        #expect(first.palette == .nebula)
        await test.host.setPalette(.jade)
        await test.host.refreshCode()
        let second = try await test.nextCode()
        #expect(second.palette == .jade && second.secret != first.secret)
        await test.host.setPalette(nil)
        var last = second.palette
        for _ in 0..<12 {
            await test.host.refreshCode()
            let code = try await test.nextCode()
            #expect(code.palette != last, "a refreshed code must look new")
            last = code.palette
        }
    }

    @Test func refreshingWithoutACodeOnShowDoesNothing() async throws {
        let test = try await TestHost()
        await test.host.refreshCode()
        await test.host.stop()
    }

    @Test func aWrongSecretFailsOnBothSidesAndStoresNothing() async throws {
        var test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()
        await #expect(throws: PairingError.authenticationFailed) {
            _ = try await LinkClient.pair(
                using: try withWrongSecret(code), over: try await test.connect(), identity: SoftwareIdentity(),
                name: "Stranger", request: .remoteControl
            )
        }
        guard case .pairingFailed = await test.events.next() else { Issue.record("expected pairingFailed"); return }
        #expect(try await test.nextCode().secret != code.secret)
        #expect(await test.trust.all().isEmpty)
    }

    @Test func theUsedCodeCannotBeReplayed() async throws {
        var test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()
        _ = try await LinkClient.pair(
            using: code, over: try await test.connect(), identity: SoftwareIdentity(), name: "First", request: .transfer
        )
        // The host already shows a new code; the old one must not work a second time.
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.pair(
                using: code, over: try await test.connect(), identity: SoftwareIdentity(), name: "Second", request: .transfer
            )
        }
        #expect(await test.trust.all().map(\.name) == ["First"])
    }

    @Test func twoAttemptsWithOneCodeAbortBoth() async throws {
        var test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()

        // The first device gets as far as the host's key confirmation, then a second device shows up with the same code.
        let first = try await test.connect()
        var initiator = try PairingInitiator(
            secret: Data(code.secret), expectedFingerprint: Data(code.fingerprint), expectedCommitment: Data(code.commitment),
            identity: SoftwareIdentity(), name: "First"
        )
        try await LinkFraming.write(initiator.hello(), to: first)
        let confirmation = try await LinkFraming.read(from: first)

        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.pair(
                using: code, over: try await test.connect(), identity: SoftwareIdentity(), name: "Second", request: .transfer
            )
        }
        guard case .pairingFailed = await test.events.next() else { Issue.record("expected pairingFailed"); return }
        #expect(try await test.nextCode().secret != code.secret)

        // The first device finishes its side, but the host has thrown the code away.
        try await LinkFraming.write(initiator.receiveConfirmation(confirmation), to: first)
        await #expect(throws: (any Error).self) { _ = try await LinkFraming.read(from: first) }
        #expect(await test.trust.all().isEmpty)
    }

    @Test func withoutTheAcknowledgementNothingIsStored() async throws {
        var test = try await TestHost { $0.acknowledgementDeadline = .milliseconds(200) }
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()
        let stream = try await test.connect()
        var initiator = try PairingInitiator(
            secret: Data(code.secret), expectedFingerprint: Data(code.fingerprint), expectedCommitment: Data(code.commitment),
            identity: SoftwareIdentity(), name: "Silent"
        )
        try await LinkFraming.write(initiator.hello(), to: stream)
        try await LinkFraming.write(initiator.receiveConfirmation(try await LinkFraming.read(from: stream)), to: stream)
        _ = try initiator.receiveIdentity(try await LinkFraming.read(from: stream))
        // The scanner verified the host but never says so: for the host that is a failed pairing.
        guard case .pairingStarted = await test.events.next() else { Issue.record("expected pairingStarted"); return }
        guard case .pairingFailed = await test.events.next() else { Issue.record("expected pairingFailed"); return }
        #expect(await test.trust.all().isEmpty)
        await stream.close()
    }

    @Test func noPairingIsAcceptedOutsidePairingMode() async throws {
        var test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()
        await test.host.endPairing()
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.pair(
                using: code, over: try await test.connect(), identity: SoftwareIdentity(), name: "Late", request: .transfer
            )
        }
        #expect(await test.trust.all().isEmpty)
    }

    @Test func anUnusedCodeIsReplacedWhenItExpires() async throws {
        var test = try await TestHost { $0.codeLifetime = .milliseconds(150) }
        defer { Task { [host = test.host] in await host.stop() } }
        let first = try await test.beginPairing()
        let second = try await test.nextCode()
        let third = try await test.nextCode()
        #expect(Set([first.secret, second.secret, third.secret]).count == 3)
        #expect(Set([first.rendezvous, second.rendezvous, third.rendezvous]).count == 3)
        // The expired code no longer pairs.
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.pair(
                using: first, over: try await test.connect(), identity: SoftwareIdentity(), name: "Slow", request: .transfer,
                timeout: .seconds(2)
            )
        }
    }

    @Test func aPairedPeerResumesWithoutACode() async throws {
        let trust = MemoryTrustStore()
        let phone = SoftwareIdentity()
        try await trust.add(try PeerIdentity(publicKey: phone.publicKey, name: "Known Phone"))
        var test = try await TestHost(trust: trust)
        defer { Task { [host = test.host] in await host.stop() } }

        let stream = try await LinkClient.resume(
            pinnedKey: test.identity.publicKey, over: try await test.connect(), identity: phone, request: .transfer
        )
        guard case .session(let session) = await test.events.next() else { Issue.record("expected session"); return }
        #expect(session.request == .transfer)
        #expect(session.peerFingerprint == IdentityFingerprint.of(phone.publicKey))

        async let received = LinkBlob.receive(from: session.stream)
        try await LinkBlob.send(patterned(90_000), over: stream)
        let delivered = try await received
        #expect(delivered == patterned(90_000))
        await stream.close()
    }

    @Test func anUnknownDeviceCannotResume() async throws {
        let test = try await TestHost()
        defer { Task { [host = test.host] in await host.stop() } }
        await #expect(throws: LinkError.rejected) {
            _ = try await LinkClient.resume(
                pinnedKey: test.identity.publicKey, over: try await test.connect(), identity: SoftwareIdentity(), request: .remoteControl
            )
        }
    }

    @Test func aRemovedDeviceCanNoLongerResume() async throws {
        let trust = MemoryTrustStore()
        let phone = SoftwareIdentity()
        try await trust.add(try PeerIdentity(publicKey: phone.publicKey, name: "Lost Phone"))
        let test = try await TestHost(trust: trust)
        defer { Task { [host = test.host] in await host.stop() } }
        await (try await LinkClient.resume(
            pinnedKey: test.identity.publicKey, over: try await test.connect(), identity: phone, request: .remoteControl
        )).close()
        await trust.remove(fingerprint: IdentityFingerprint.of(phone.publicKey))
        await #expect(throws: LinkError.rejected) {
            _ = try await LinkClient.resume(
                pinnedKey: test.identity.publicKey, over: try await test.connect(), identity: phone, request: .remoteControl
            )
        }
    }

    @Test func aHostWithAnotherIdentityIsRejectedByTheClient() async throws {
        let trust = MemoryTrustStore()
        let phone = SoftwareIdentity()
        try await trust.add(try PeerIdentity(publicKey: phone.publicKey, name: "Known Phone"))
        let test = try await TestHost(trust: trust)
        defer { Task { [host = test.host] in await host.stop() } }
        // The phone pinned some other Mac's key: this host must not pass for it.
        await #expect(throws: PairingError.self) {
            _ = try await LinkClient.resume(
                pinnedKey: SoftwareIdentity().publicKey, over: try await test.connect(), identity: phone, request: .remoteControl
            )
        }
    }

    @Test func anUnknownRequestClosesTheConnection() async throws {
        let trust = MemoryTrustStore()
        let phone = SoftwareIdentity()
        try await trust.add(try PeerIdentity(publicKey: phone.publicKey, name: "Known Phone"))
        let test = try await TestHost(trust: trust)
        defer { Task { [host = test.host] in await host.stop() } }
        let stream = try await test.connect()
        var initiator = try ResumeInitiator(identity: phone, pinnedResponderKey: test.identity.publicKey)
        try await LinkFraming.write(initiator.hello(), to: stream)
        let (proof, result) = try initiator.receiveResponse(try await LinkFraming.read(from: stream))
        try await LinkFraming.write(proof, to: stream)
        let secure = SecureByteStream(inner: stream, channel: result.channel)
        try await secure.write(Data([0x7F]))
        await #expect(throws: (any Error).self) { _ = try await secure.read(exactly: 1) }
    }

    @Test func aSilentConnectionIsDroppedAtTheDeadline() async throws {
        let test = try await TestHost { $0.handshakeDeadline = .milliseconds(250) }
        defer { Task { [host = test.host] in await host.stop() } }
        let stream = try await test.connect()
        let started = ContinuousClock.now
        await #expect(throws: (any Error).self) { _ = try await stream.read(exactly: 1) }
        let elapsed = ContinuousClock.now - started
        #expect(elapsed >= .milliseconds(200) && elapsed < .seconds(3), "dropped after \(elapsed)")
        #expect(await test.host.pendingConnections == 0)
    }

    @Test func aPeerThatStallsMidHandshakeIsDroppedToo() async throws {
        let test = try await TestHost { $0.handshakeDeadline = .milliseconds(250) }
        defer { Task { [host = test.host] in await host.stop() } }
        let stream = try await test.connect()
        var initiator = try ResumeInitiator(identity: SoftwareIdentity(), pinnedResponderKey: test.identity.publicKey)
        try await LinkFraming.write(initiator.hello(), to: stream)
        _ = try await LinkFraming.read(from: stream)
        let started = ContinuousClock.now
        await #expect(throws: (any Error).self) { _ = try await stream.read(exactly: 1) }
        #expect(ContinuousClock.now - started < .seconds(3))
    }

    @Test func theFifthUnauthenticatedConnectionIsRefused() async throws {
        let test = try await TestHost { $0.handshakeDeadline = .seconds(20) }
        defer { Task { [host = test.host] in await host.stop() } }
        var idle: [NWByteStream] = []
        for _ in 0..<4 { idle.append(try await test.connect()) }
        for _ in 0..<100 where await test.host.pendingConnections < 4 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await test.host.pendingConnections == 4)

        let fifth = try await test.connect()
        let started = ContinuousClock.now
        await #expect(throws: (any Error).self) { _ = try await fifth.read(exactly: 1) }
        #expect(ContinuousClock.now - started < .seconds(3), "the extra connection is closed at once, not at the deadline")
        #expect(await test.host.pendingConnections == 4)

        // Freeing a slot lets the next peer in.
        await idle[0].close()
        for _ in 0..<100 where await test.host.pendingConnections == 4 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await test.host.pendingConnections == 3)
        for stream in idle { await stream.close() }
    }

    @Test func garbageNeverCrashesTheHostOrUsesUpTheCode() async throws {
        var test = try await TestHost { $0.handshakeDeadline = .milliseconds(300) }
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()
        var generator = SystemRandomNumberGenerator()
        var payloads: [Data] = [
            Data(), Data([0x00]), Data([0x00, 0x00]), Data([0xFF, 0xFF]), Data([0x02, 0x01]) + Data(count: 600),
            Data([0x00, 0x05]) + Data("SLK1".utf8) + Data([0x99]), Data([0x00, 0x04]) + Data("SLK1".utf8),
            Data([0x00, 0x05]) + Data("SLK1".utf8) + Data([0x11]), // resume hello without a key
            Data([0x00, 0x25]) + Data("XXXX".utf8) + Data([0x01]) + Data(count: 32),
            Data([0x00, 0x25]) + Data("SLK1".utf8) + Data([0x11]) + Data(count: 32), // all-zero ephemeral key
            Data("GET / HTTP/1.1\r\n\r\n".utf8), Data("RFB 003.008\n".utf8),
        ]
        for _ in 0..<12 {
            payloads.append(Data((0..<Int.random(in: 1...700, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }))
        }
        for payload in payloads {
            let stream = try await test.connect()
            if !payload.isEmpty { try? await stream.write(payload) }
            await stream.close()
        }
        // None of that was an optical hello, so the code on screen is untouched and still pairs.
        let (peer, stream) = try await LinkClient.pair(
            using: code, over: try await test.connect(), identity: SoftwareIdentity(), name: "After The Noise", request: .transfer
        )
        #expect(peer.name == "Test Mac")
        await stream.close()
        for _ in 0..<150 where await test.host.pendingConnections > 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await test.host.pendingConnections == 0)
    }

    @Test func pairingBeforeStartIsRefusedAndStopEndsTheEvents() async throws {
        let host = LinkHost(configuration: .init(
            identity: SoftwareIdentity(), name: "Idle", role: .device, trust: MemoryTrustStore(), advertiseStableName: false
        ))
        await #expect(throws: LinkError.rejected) { try await host.beginPairing() }
        #expect(await host.port == nil)
        await host.stop()
        var events = host.events.makeAsyncIterator()
        #expect(await events.next() == nil)
    }

    @Test func aNameThatIsTooLongIsRefusedAtStart() async throws {
        let host = LinkHost(configuration: .init(
            identity: SoftwareIdentity(), name: String(repeating: "x", count: 65), role: .mac, trust: MemoryTrustStore(),
            advertiseStableName: false
        ))
        await #expect(throws: PairingError.invalidName) { try await host.start() }
    }
}

/// Real Bonjour on the test machine, as `ServiceBrowserLiveTests` does: the host advertises under random names and the
/// client finds it by the name it derives from the scanned code. Needs mDNSResponder (always present on macOS).
@Suite("Link over real Bonjour", .timeLimit(.minutes(2)))
struct LinkBonjourTests {
    @Test func pairsByRendezvousNameThenResumesByStableName() async throws {
        var test = try await TestHost(bonjour: true)
        defer { Task { [host = test.host] in await host.stop() } }
        let code = try await test.beginPairing()

        let phone = SoftwareIdentity()
        let (peer, stream) = try await LinkClient.pair(
            using: code, identity: phone, name: "Test Phone", request: .transfer, timeout: .seconds(20)
        )
        #expect(peer.publicKey == test.identity.publicKey)
        await stream.close()

        // The code was replaced, and the replacement is announced under its own name on the listener that is already running.
        var replacement: PairingMessage?
        while replacement == nil {
            if case .codeChanged(let message)? = await test.events.next() { replacement = message }
        }
        let tablet = SoftwareIdentity()
        let second = try await LinkClient.pair(
            using: try #require(replacement), identity: tablet, name: "Test Tablet", request: .transfer, timeout: .seconds(20)
        )
        await second.stream.close()
        await test.host.endPairing()

        let trusted = TrustedPeer(publicKey: peer.publicKey, name: peer.name)
        let resumed = try await LinkClient.resume(peer: trusted, identity: phone, request: .remoteControl, timeout: .seconds(20))
        await resumed.close()
        #expect(Set(await test.trust.all().map(\.name)) == ["Test Phone", "Test Tablet"])
    }

    @Test func aCodeNobodyAdvertisesIsNotFound() async throws {
        let message = try PairingMessage(
            role: .mac, secret: [UInt8](repeating: 1, count: 16), rendezvous: [0xDE, 0xAD, 0xBE, 0xEF],
            fingerprint: [UInt8](repeating: 2, count: 16), commitment: [UInt8](repeating: 3, count: 16)
        )
        await #expect(throws: LinkError.notFound) {
            _ = try await LinkClient.pair(
                using: message, identity: SoftwareIdentity(), name: "Nobody Home", request: .transfer, timeout: .seconds(2)
            )
        }
    }
}
