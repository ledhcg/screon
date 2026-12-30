import Foundation
import Testing
import RFBKit
@testable import LinkKit

@Suite("Live session registry")
struct SessionRegistryTests {
    private let alice = Data(repeating: 1, count: 16)
    private let bob = Data(repeating: 2, count: 16)

    @Test func closingADeviceEndsItsSessionsAndOnlyThose() async throws {
        let registry = LinkSessionRegistry()
        let (aliceHere, aliceThere) = PipeStream.pair()
        let (aliceSecondHere, _) = PipeStream.pair()
        let (bobHere, bobThere) = PipeStream.pair()
        _ = await registry.register(fingerprint: alice, stream: aliceHere)
        _ = await registry.register(fingerprint: alice, stream: aliceSecondHere)
        _ = await registry.register(fingerprint: bob, stream: bobHere)

        #expect(await registry.closeAll(fingerprint: alice) == 2)
        #expect(await registry.count == 1)
        await #expect(throws: RFBError.self) { _ = try await aliceThere.readSome(maxCount: 1) }

        // Bob's session is untouched and still carries data.
        try await bobHere.write(Data([7]))
        #expect(try await bobThere.readSome(maxCount: 1) == Data([7]))
    }

    @Test func closingEverybodyLeavesNobody() async {
        let registry = LinkSessionRegistry()
        let (aliceHere, aliceThere) = PipeStream.pair(), (bobHere, bobThere) = PipeStream.pair()
        _ = await registry.register(fingerprint: alice, stream: aliceHere)
        _ = await registry.register(fingerprint: bob, stream: bobHere)
        await registry.closeAll()
        #expect(await registry.count == 0)
        for end in [aliceThere, bobThere] { await #expect(throws: RFBError.self) { _ = try await end.readSome(maxCount: 1) } }
    }

    @Test func aFinishedSessionIsForgotten() async {
        let registry = LinkSessionRegistry()
        let (stream, _) = PipeStream.pair()
        let token = await registry.register(fingerprint: alice, stream: stream)
        await registry.unregister(token)
        #expect(await registry.count == 0)
        #expect(await registry.closeAll(fingerprint: alice) == 0)
    }

    @Test func anUnknownDeviceClosesNothing() async {
        let registry = LinkSessionRegistry()
        #expect(await registry.closeAll(fingerprint: bob) == 0)
    }
}
