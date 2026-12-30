import Foundation
import RFBKit
import Testing
@testable import MicKit

/// One end of an in-memory connection.
private actor Pipe {
    private var data = Data()
    private var isClosed = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func append(_ bytes: Data) throws {
        guard !isClosed else { throw RFBError.connectionClosed }
        data += bytes
        wake()
    }

    func close() {
        isClosed = true
        wake()
    }

    func read(_ minimum: Int, _ maximum: Int) async throws -> Data {
        while data.count < minimum {
            if isClosed { throw RFBError.connectionClosed }
            await withCheckedContinuation { waiting.append($0) }
        }
        let head = Data(data.prefix(maximum))
        data = Data(data.dropFirst(head.count))
        return head
    }

    private func wake() {
        for waiter in waiting { waiter.resume() }
        waiting = []
    }
}

private final class PipeEnd: ByteStream {
    private let incoming: Pipe, outgoing: Pipe

    init(_ incoming: Pipe, _ outgoing: Pipe) { (self.incoming, self.outgoing) = (incoming, outgoing) }

    static func pair() -> (PipeEnd, PipeEnd) {
        let a = Pipe(), b = Pipe()
        return (PipeEnd(a, b), PipeEnd(b, a))
    }

    func read(exactly count: Int) async throws -> Data { try await incoming.read(count, count) }
    func readSome(maxCount: Int) async throws -> Data { try await incoming.read(1, maxCount) }
    func write(_ data: Data) async throws { try await outgoing.append(data) }
    func close() async {
        await incoming.close()
        await outgoing.close()
    }
}

private func tone(_ frame: Int) -> [Float] {
    (0..<MicWire.samplesPerFrame).map { Float(0.5 * sin(2 * .pi * 440 * Double(frame * MicWire.samplesPerFrame + $0) / 48000)) }
}

@Suite("Microphone link")
struct MicLinkTests {
    @Test func framesSurviveTheWire() async throws {
        let (a, b) = PipeEnd.pair()
        let frame = MicWire.Frame(number: 0xDEAD_BEEF, packet: Data([1, 2, 3]))
        try await a.write(try #require(MicWire.encode(frame)))
        #expect(try await MicWire.read(from: b) == frame)
        #expect(MicWire.encode(.init(number: 0, packet: Data())) == nil)
        #expect(MicWire.encode(.init(number: 0, packet: Data(count: 1501))) == nil)
    }

    /// A length outside the limits is refused before its bytes are waited for: the pipe stays open and holds no more.
    @Test(arguments: [0, 1501, 0xFFFF])
    func badLengthsAreRefused(_ length: Int) async throws {
        let (a, b) = PipeEnd.pair()
        try await a.write(Data([0, 0, 0, 1, UInt8(length >> 8), UInt8(length & 0xFF)]))
        await #expect(throws: MicWire.Failure.badFrame) { try await MicWire.read(from: b) }
    }

    @Test func opusKeepsTheSound() throws {
        let encoder = try #require(OpusEncoder()), decoder = try #require(OpusDecoder())
        var frames = 0, peak: Float = 0
        for index in 0..<100 {
            guard let packet = encoder.encode(tone(index)), let samples = decoder.decode(packet) else { continue }
            #expect(samples.count == MicWire.samplesPerFrame)
            frames += 1
            if index > 10 { peak = max(peak, samples.map(abs).max() ?? 0) }
        }
        #expect(frames > 95)
        #expect(abs(peak - 0.5) < 0.08)
    }

    @Test func garbageIsNotSound() throws {
        let decoder = try #require(OpusDecoder())
        #expect(decoder.decode(Data()) == nil)
        #expect(decoder.decode(Data(count: 1501)) == nil)
        for seed in 0..<200 {
            let bytes = Data((0..<(1 + seed * 7)).map { UInt8(truncatingIfNeeded: ($0 &* 73) ^ (seed &* 151) ^ ($0 >> 3)) })
            if let samples = decoder.decode(bytes) { #expect(samples.allSatisfy { $0.isFinite && abs($0) <= 1 }) }
        }
    }

    @Test func aVoiceReachesTheMac() async throws {
        let (device, mac) = PipeEnd.pair()
        let uplink = MicUplink(), downlink = MicDownlink()
        let playing = Task { await downlink.play(mac) }
        try await uplink.begin(over: device)
        let sending = Task { try await uplink.run(over: device) }
        var peak: Float = 0, samples = [Float](repeating: 0, count: 960), level: Float = 0
        for frame in 0..<400 where peak < 0.3 {
            uplink.write(tone(frame), count: MicWire.samplesPerFrame)
            try await Task.sleep(for: .milliseconds(10))
            level = max(level, uplink.takeLevel())
            // The sound is written twice as fast as it is played here, so the buffer never runs dry.
            if frame % 2 == 1 {
                downlink.buffer.read(&samples, count: 960)
                peak = max(peak, samples.map(abs).max() ?? 0)
            }
        }
        #expect(peak >= 0.3)
        #expect(level > 0.3)
        uplink.stop()
        try await sending.value
        await playing.value
    }

    @Test func aMacWithoutTheDeviceSaysSo() async throws {
        let (device, mac) = PipeEnd.pair()
        await MicDownlink.refuse(mac)
        await #expect(throws: MicUplink.Failure.notInstalled) { try await MicUplink().begin(over: device) }
    }

    @Test func theMacCanCutADeviceOff() async throws {
        let (device, mac) = PipeEnd.pair()
        let uplink = MicUplink(), downlink = MicDownlink()
        let playing = Task { await downlink.play(mac) }
        try await uplink.begin(over: device)
        let sending = Task { try? await uplink.run(over: device) }
        await downlink.stop()
        await sending.value // ends by itself
        await playing.value
    }

    @Test func aSecondDeviceTakesOver() async throws {
        let (first, firstMac) = PipeEnd.pair(), (second, secondMac) = PipeEnd.pair()
        let downlink = MicDownlink()
        let one = Task { await downlink.play(firstMac) }
        try await MicUplink().begin(over: first)
        let two = Task { await downlink.play(secondMac) }
        try await MicUplink().begin(over: second)
        await one.value // cut off, although nobody stopped it
        await second.close()
        await two.value
    }

    /// Numbers that repeat or go back end the stream instead of playing old sound again.
    @Test func numbersMustGrow() async throws {
        let (device, mac) = PipeEnd.pair()
        let playing = Task { await MicDownlink().play(mac) }
        try await MicUplink().begin(over: device)
        for number in [UInt32(7), 8, 8] { try await device.write(try #require(MicWire.encode(.init(number: number, packet: Data([1]))))) }
        await playing.value
    }
}
