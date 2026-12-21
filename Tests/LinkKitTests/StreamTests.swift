import Foundation
import PairingKit
import RFBKit
import Testing
@testable import LinkKit

@Suite("Service names")
struct LinkServiceTests {
    @Test func namesAreLowercaseHexAndRevealNothingElse() {
        #expect(LinkService.pairingInstanceName(rendezvous: [0x00, 0x0A, 0xFF, 0x10]) == "000aff10")
        #expect(LinkService.stableInstanceName(fingerprint: Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])) == "screon-0102030405060708")
        #expect(LinkService.bonjourType == "_screon-link._tcp")
    }
}

@Suite("Handshake framing")
struct LinkFramingTests {
    @Test func roundTripsUpToTheLimit() async throws {
        let (a, b) = PipeStream.pair()
        for size in [1, 37, 512] {
            try await LinkFraming.write(patterned(size), to: a)
            #expect(try await LinkFraming.read(from: b) == patterned(size))
        }
    }

    @Test func refusesToSendEmptyOrOversizedMessages() async {
        let (a, _) = PipeStream.pair()
        await #expect(throws: LinkError.protocolViolation("empty handshake message")) { try await LinkFraming.write(Data(), to: a) }
        await #expect(throws: LinkError.tooLarge) { try await LinkFraming.write(patterned(513), to: a) }
    }

    @Test func refusesAnnouncedLengthsOutsideTheLimitBeforeReadingTheBody() async throws {
        let (a, b) = PipeStream.pair()
        try await a.write(Data([0x00, 0x00]))
        await #expect(throws: LinkError.protocolViolation("empty handshake message")) { try await LinkFraming.read(from: b) }
        try await a.write(Data([0x02, 0x01])) // 513, and no body follows: the reader must not wait for one
        await #expect(throws: LinkError.tooLarge) { try await LinkFraming.read(from: b) }
        try await a.write(Data([0xFF, 0xFF]))
        await #expect(throws: LinkError.tooLarge) { try await LinkFraming.read(from: b) }
    }

    @Test func aTruncatedMessageIsAClosedConnection() async throws {
        let (a, b) = PipeStream.pair()
        try await a.write(Data([0x00, 0x0A, 1, 2, 3]))
        await a.close()
        await #expect(throws: RFBError.connectionClosed) { try await LinkFraming.read(from: b) }
    }
}

@Suite("Secure byte stream", .timeLimit(.minutes(1)))
struct SecureByteStreamTests {
    @Test func carriesOneByteEachWay() async throws {
        let (a, b, _) = try securePair()
        try await a.write(Data([0x42]))
        #expect(try await b.read(exactly: 1) == Data([0x42]))
        try await b.write(Data([0x17]))
        #expect(try await a.readSome(maxCount: 100) == Data([0x17]))
    }

    @Test func carriesAPayloadFarLargerThanOneRecord() async throws {
        let (a, b, raw) = try securePair()
        let payload = patterned(100 * 1024)
        async let received = b.read(exactly: payload.count)
        try await a.write(payload)
        let delivered = try await received
        #expect(delivered == payload)
        // On the wire it is ciphertext: the plaintext must not appear.
        try await a.write(Data("screen sharing".utf8))
        let wire = try await raw.1.readSome(maxCount: 4096)
        #expect(wire.range(of: Data("screen sharing".utf8)) == nil)
    }

    @Test func readSomeNeverReturnsMoreThanAsked() async throws {
        let (a, b, _) = try securePair()
        try await a.write(patterned(1000))
        var received = Data()
        while received.count < 1000 {
            let part = try await b.readSome(maxCount: 64)
            #expect(!part.isEmpty && part.count <= 64)
            received.append(part)
        }
        #expect(received == patterned(1000))
        #expect(try await b.read(exactly: 0).isEmpty)
        #expect(try await b.readSome(maxCount: 0).isEmpty)
    }

    @Test func oneReaderAndOneWriterPerSideRunConcurrently() async throws {
        let (a, b, _) = try securePair()
        let rounds = 200
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { for round in 0..<rounds { try await a.write(patterned(700, seed: UInt8(round & 0xFF))) } }
            group.addTask { for round in 0..<rounds { try await b.write(patterned(300, seed: UInt8(round & 0xFF))) } }
            group.addTask {
                for round in 0..<rounds {
                    let part = try await b.read(exactly: 700)
                    #expect(part == patterned(700, seed: UInt8(round & 0xFF)))
                }
            }
            group.addTask {
                for round in 0..<rounds {
                    let part = try await a.read(exactly: 300)
                    #expect(part == patterned(300, seed: UInt8(round & 0xFF)))
                }
            }
            try await group.waitForAll()
        }
    }

    @Test func writesFromManyTasksStayDecryptable() async throws {
        let (a, b, _) = try securePair()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<40 { group.addTask { try await a.write(patterned(5000)) } }
            try await group.waitForAll()
        }
        for _ in 0..<40 { #expect(try await b.read(exactly: 5000) == patterned(5000)) }
    }

    @Test func aTamperedRecordKillsTheStream() async throws {
        let pipe = PipeStream.pair()
        let channels = try channelPair()
        let a = SecureByteStream(inner: TamperingStream(inner: pipe.0, tamperWrite: 1), channel: channels.initiator)
        let b = SecureByteStream(inner: pipe.1, channel: channels.responder)
        try await a.write(Data("first".utf8))
        #expect(try await b.read(exactly: 5) == Data("first".utf8))
        try await a.write(Data("second".utf8))
        await #expect(throws: LinkError.protocolViolation("encrypted record rejected")) { try await b.read(exactly: 6) }
        // Dead for good, and the underlying connection was closed so the peer notices too.
        await #expect(throws: RFBError.connectionClosed) { try await b.read(exactly: 1) }
        await #expect(throws: (any Error).self) { try await a.write(Data("third".utf8)) }
    }

    @Test func recordsFromTheWrongDirectionAreRejected() async throws {
        let pipe = PipeStream.pair()
        let channels = try channelPair()
        // Both ends use the initiator's channel: each receives records sealed with the key it sends with.
        let a = SecureByteStream(inner: pipe.0, channel: channels.initiator)
        let b = SecureByteStream(inner: pipe.1, channel: channels.initiator)
        try await a.write(Data([1, 2, 3]))
        await #expect(throws: LinkError.protocolViolation("encrypted record rejected")) { try await b.read(exactly: 3) }
    }

    @Test func closingOneEndEndsTheOther() async throws {
        let (a, b, _) = try securePair()
        let pending = Task { try await b.read(exactly: 10) }
        try await Task.sleep(for: .milliseconds(50))
        await a.close()
        await #expect(throws: RFBError.connectionClosed) { _ = try await pending.value }
        await #expect(throws: (any Error).self) { try await b.write(Data([1])) }
    }
}

@Suite("Blob transfer")
struct LinkBlobTests {
    @Test func roundTripsEmptyAndLargeBlobs() async throws {
        let (a, b, _) = try securePair()
        for size in [0, 1, 200 * 1024] {
            async let received = LinkBlob.receive(from: b)
            try await LinkBlob.send(patterned(size), over: a)
            let delivered = try await received
            #expect(delivered == patterned(size))
        }
    }

    @Test func refusesToSendOrReceiveMoreThanTheCap() async throws {
        let (a, b) = PipeStream.pair()
        await #expect(throws: LinkError.tooLarge) { try await LinkBlob.send(Data(count: LinkBlob.maxLength + 1), over: a) }
        try await a.write(Data([0x00, 0x10, 0x00, 0x01])) // 1 MiB + 1
        await #expect(throws: LinkError.tooLarge) { try await LinkBlob.receive(from: b) }
        try await a.write(Data([0xFF, 0xFF, 0xFF, 0xFF]))
        await #expect(throws: LinkError.tooLarge) { try await LinkBlob.receive(from: b) }
        try await a.write(Data([0x00, 0x00, 0x00, 0x65])) // 101 bytes against a caller's cap of 100
        await #expect(throws: LinkError.tooLarge) { try await LinkBlob.receive(from: b, maxLength: 100) }
        // A caller cannot raise the cap above the format's own.
        try await a.write(Data([0x00, 0x20, 0x00, 0x00]))
        await #expect(throws: LinkError.tooLarge) { try await LinkBlob.receive(from: b, maxLength: .max) }
    }

    @Test func aBlobCutShortIsAClosedConnection() async throws {
        let (a, b) = PipeStream.pair()
        try await a.write(Data([0x00, 0x00, 0x00, 0x08, 1, 2, 3]))
        await a.close()
        await #expect(throws: RFBError.connectionClosed) { try await LinkBlob.receive(from: b) }
    }
}

@Suite("Relay", .timeLimit(.minutes(1)))
struct LinkRelayTests {
    @Test func movesBytesBothWaysAndClosesBothEnds() async throws {
        let (clientEnd, relayLeft) = PipeStream.pair()
        let (relayRight, serverEnd) = PipeStream.pair()
        let relay = Task { await LinkRelay.run(relayLeft, relayRight) }

        try await clientEnd.write(patterned(70_000, seed: 1))
        #expect(try await serverEnd.read(exactly: 70_000) == patterned(70_000, seed: 1))
        try await serverEnd.write(patterned(150_000, seed: 2))
        #expect(try await clientEnd.read(exactly: 150_000) == patterned(150_000, seed: 2))

        await clientEnd.close()
        await relay.value
        await #expect(throws: RFBError.connectionClosed) { try await serverEnd.read(exactly: 1) }
        await #expect(throws: RFBError.connectionClosed) { try await serverEnd.write(Data([1])) }
    }

    @Test func relaysAnEncryptedSessionToAPlainServer() async throws {
        let (phone, helper, _) = try securePair()
        let (helperToServer, server) = PipeStream.pair()
        let relay = Task { await LinkRelay.run(helper, helperToServer) }
        try await phone.write(Data("RFB 003.008\n".utf8))
        #expect(try await server.read(exactly: 12) == Data("RFB 003.008\n".utf8))
        try await server.write(patterned(40_000))
        #expect(try await phone.read(exactly: 40_000) == patterned(40_000))
        await server.close()
        await relay.value
        await #expect(throws: (any Error).self) { try await phone.read(exactly: 1) }
    }
}
