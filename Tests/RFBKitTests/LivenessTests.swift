import Foundation
import Testing
@testable import RFBKit

/// A server whose connection stays open: it takes everything and says only what the test tells it to.
private actor SilentStream: ByteStream {
    private(set) var written = Data()
    private var incoming = Data()
    private var isClosed = false
    private var waiting: CheckedContinuation<Void, Never>?

    func say(_ data: Data) {
        incoming += data
        waiting?.resume()
        waiting = nil
    }

    func read(exactly count: Int) async throws -> Data {
        while incoming.count < count {
            if isClosed { throw RFBError.connectionClosed }
            await withCheckedContinuation { waiting = $0 }
        }
        defer { incoming = Data(incoming.dropFirst(count)) }
        return Data(incoming.prefix(count))
    }

    func readSome(maxCount: Int) async throws -> Data { try await read(exactly: 1) }
    func write(_ data: Data) throws {
        guard !isClosed else { throw RFBError.connectionClosed }
        written += data
    }

    func close() {
        isClosed = true
        waiting?.resume()
        waiting = nil
    }
}

@Suite("A server that goes silent")
struct LivenessTests {
    private static let probe = ClientMessage.framebufferUpdateRequest(incremental: false, rect: PixelRect(x: 0, y: 0, width: 1, height: 1)).wireBytes
    private static let bell = Data([2])

    private func session(over stream: SilentStream) async throws -> RFBSession {
        let info = ServerInit(width: 8, height: 8, pixelFormat: .bgra8888, name: "MockMac")
        let session = try RFBSession(stream: stream, serverInfo: info, livenessTick: .milliseconds(10))
        try await session.start(encodings: [.raw])
        return session
    }

    /// What people saw: the connection is open, input goes out, nothing ever comes back.
    @Test(.timeLimit(.minutes(1))) func inputWithoutAnAnswerEndsTheSession() async throws {
        let stream = SilentStream(), session = try await session(over: stream)
        session.post([.pointerEvent(buttons: 0, x: 1, y: 1)])
        await #expect(throws: RFBError.timedOut) { try await session.nextEvent() }
        #expect(await stream.written.range(of: Self.probe) != nil) // asked before giving up
    }

    /// An idle screen sends nothing for hours. That is no reason to reconnect.
    @Test func silenceIsFineWhenNobodyControlsTheMac() async throws {
        let stream = SilentStream(), session = try await session(over: stream)
        let reading = Task { try await session.nextEvent() }
        try await Task.sleep(for: .milliseconds(400))
        #expect(await stream.written.range(of: Self.probe) == nil)
        await stream.say(Self.bell)
        #expect(try await reading.value == .bell)
        await session.close()
    }

    @Test func theTrackerAsksThenGivesUp() {
        let tracker = LivenessTracker(), patience = LivenessTracker.patience
        func steps(_ count: Int) -> [LivenessTracker.Step] { (0..<count).map { _ in tracker.tick() }.filter { $0 != .nothing } }
        #expect(steps(100).isEmpty)
        tracker.expectAnswer()
        #expect(steps(patience) == [.ask])
        // An answer clears it, however late.
        tracker.messageBegan()
        #expect(steps(100).isEmpty) // a large picture is still arriving
        tracker.messageEnded()
        #expect(steps(100).isEmpty)
        // More input while waiting must not start the wait again: somebody who keeps moving would never be helped.
        var seen: [LivenessTracker.Step] = []
        for _ in 0..<(2 * patience) {
            tracker.expectAnswer()
            seen += steps(1)
        }
        #expect(seen == [.ask, .giveUp])
        #expect(tracker.hasGivenUp)
    }

    @Test func comingBackAsksAtOnce() {
        let tracker = LivenessTracker()
        tracker.expectAnswer(atOnce: true)
        #expect(tracker.tick() == .ask)
        tracker.expectAnswer(atOnce: true) // asked already: the answer keeps its time
        #expect(tracker.tick() == .nothing)
    }
}
