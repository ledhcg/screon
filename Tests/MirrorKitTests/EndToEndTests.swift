#if os(macOS)
import CoreVideo
import Foundation
import HelperCore
import LinkProtocol
@testable import MirrorKit
import os
import RemoteDisplay
import RFBKit
import Testing

/// One direction of a line with a capacity and a delay. What is written arrives in order, later, also when the line is closed meanwhile.
private actor Line {
    private var arrived = Data(), onTheWay: [(at: ContinuousClock.Instant, data: Data)] = [], isPumping = false, isClosed = false
    private var waiting: [(count: Int, resume: CheckedContinuation<Data, any Error>)] = []
    private var free = ContinuousClock.now
    private let bitsPerSecond: Double, delay: Duration
    init(bitsPerSecond: Double, delay: Duration) { self.bitsPerSecond = bitsPerSecond; self.delay = delay }

    func write(_ data: Data) async throws {
        guard !isClosed else { throw RFBError.connectionClosed }
        free = max(free, .now) + .seconds(Double(data.count) * 8 / bitsPerSecond)
        let sent = free
        onTheWay.append((sent + delay, data))
        if !isPumping {
            isPumping = true
            Task { await self.pump() }
        }
        // The sender's own buffer is small: writing waits for the line.
        try await Task.sleep(until: sent, tolerance: .zero, clock: .continuous)
    }
    private func pump() async {
        while let next = onTheWay.first {
            try? await Task.sleep(until: next.at, tolerance: .zero, clock: .continuous)
            onTheWay.removeFirst()
            arrived.append(next.data)
            serve()
        }
        isPumping = false
        serve()
    }
    private func serve() {
        while let first = waiting.first {
            if arrived.count >= first.count {
                waiting.removeFirst()
                let piece = Data(arrived.prefix(first.count))
                arrived = Data(arrived.dropFirst(first.count))
                first.resume.resume(returning: piece)
            } else if isClosed, onTheWay.isEmpty {
                waiting.removeFirst()
                first.resume.resume(throwing: RFBError.connectionClosed)
            } else { return }
        }
    }
    func read(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { waiting.append((count, $0)); serve() }
    }
    func close() { isClosed = true; serve() }
}

private struct End: ByteStream {
    let incoming: Line, outgoing: Line
    func read(exactly count: Int) async throws -> Data { try await incoming.read(count) }
    func readSome(maxCount: Int) async throws -> Data { try await incoming.read(1) }
    func write(_ data: Data) async throws { try await outgoing.write(data) }
    func close() async { await incoming.close(); await outgoing.close() }
}

/// A made-up screen, 60 pictures a second for `seconds`; then it stands still. The pictures are drawn before the clock starts.
private final class FakeScreen: ScreenSource {
    enum Content { case scrollingText, film }
    let size: (width: Int, height: Int), seconds: Double, refusal: MirrorRefusal?
    private let pictures: [ScreenPicture]
    private let task = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    init(width: Int, height: Int, seconds: Double, content: Content = .scrollingText, refusal: MirrorRefusal? = nil) {
        size = (width, height)
        self.seconds = seconds
        self.refusal = refusal
        pictures = refusal == nil ? Self.draw(width: width, height: height, content: content) : []
    }

    func displaySize() async throws -> (width: Int, height: Int) {
        if let refusal { throw MirrorError.refused(refusal) }
        return size
    }

    func start(width: Int, height: Int, framesPerSecond: Int, onPicture: @escaping @Sendable (ScreenPicture) -> Void, onCursor: @escaping @Sendable (CursorImage) -> Void, onEnd: @escaping @Sendable () -> Void) async throws {
        #expect(width == size.width && height == size.height)
        onCursor(CursorImage(width: 1, height: 1, hotspotX: 0, hotspotY: 0, premultipliedBGRA: [0, 0, 0, 255]))
        let count = max(1, Int(seconds * Double(framesPerSecond))), pictures = pictures
        task.withLock {
            $0 = Task {
                let start = ContinuousClock.now
                for index in 0..<count {
                    onPicture(pictures[index % pictures.count])
                    try? await Task.sleep(until: start + .seconds(Double(index + 1) / Double(framesPerSecond)), tolerance: .zero, clock: .continuous)
                    if Task.isCancelled { return }
                }
            }
        }
    }
    func stop() async { task.withLock { $0?.cancel() } }

    /// Rows are cut out of one long strip of random marks: text keeps its rows and moves up, a film has new ones in every picture.
    private static func draw(width: Int, height: Int, content: Content) -> [ScreenPicture] {
        var random: UInt64 = 88_172_645_463_325_252
        func next() -> Int {
            random ^= random << 13; random ^= random >> 7; random ^= random << 17
            return Int(random >> 40)
        }
        var strip = [UInt8](), value: UInt8 = 225
        strip.reserveCapacity(width + 65536)
        while strip.count < width + 65536 {
            if strip.count % 3 == 0 { value = content == .film ? UInt8(60 + next() % 120) : (next() % 3 == 0 ? 40 : 225) }
            strip.append(value)
        }
        return (0..<24).map { step in
            var made: CVPixelBuffer?
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &made)
            let buffer = made!
            CVPixelBufferLockBaseAddress(buffer, [])
            let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            for y in 0..<height {
                let line = (y + step * 4) / 3, isGap = content == .scrollingText && line % 6 > 3
                let from = (line &* 40_503 &+ (content == .film ? step &* 7919 : 0)) & 0xFFFF
                if isGap { memset(luma + y * row, 225, width) } else { strip.withUnsafeBytes { _ = memcpy(luma + y * row, $0.baseAddress! + from, width) } }
            }
            memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return ScreenPicture(pixels: buffer)
        }
    }
}

/// A virtual machine has no video encoder.
private let hasEncoder: Bool = {
    guard let encoder = try? VTVideoEncoder(settings: EncoderSettings(window: WindowID(1), width: 640, height: 480, bitrate: 1_000_000, framesPerSecond: 60)) else { return false }
    encoder.invalidate()
    return true
}()

@Suite("Mirror end to end", .serialized, .enabled(if: hasEncoder, "no VideoToolbox encoder session available"))
struct EndToEndTests {
    private struct Result { var decoded = 0, bytes = 0, delays: [Double] = [], failures = 0, cursors = 0, refusal: MirrorRefusal?, end = "", seconds = 0.0 }

    private func play(_ screen: FakeScreen, bitsPerSecond: Double, delay: Duration, for time: Duration, until enough: Int = .max) async -> Result {
        let down = Line(bitsPerSecond: bitsPerSecond, delay: delay), up = Line(bitsPerSecond: bitsPerSecond, delay: delay)
        let mac = End(incoming: up, outgoing: down), viewer = End(incoming: down, outgoing: up)
        let caster = ScreenCaster(source: screen)
        let casting = Task { await caster.run(over: mac) }
        let stop = Task { try? await Task.sleep(for: time); await viewer.close() }
        let decoder = VideoStreamDecoder()
        var result = Result(), first: Double?
        do {
            try await MirrorRequest(maxLongSide: 2560).write(to: viewer)
            while result.decoded < enough {
                switch try await MirrorMessage.read(from: viewer) {
                case .refused(let reason): result.refusal = reason
                case .cursor: result.cursors += 1
                case .config(let config):
                    try decoder.configure(VideoStreamConfig(codec: config.isHEVC ? .hevc : .h264, parameterSets: config.parameterSets))
                case .frame(let frame):
                    if first == nil { first = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
                    if decoder.decode(VideoAccessUnit(data: frame.data, ptsMicros: frame.ptsMicros, isKey: frame.isKey)) == .decoded { result.decoded += 1 } else { result.failures += 1 }
                    result.delays.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 - Double(frame.ptsMicros) / 1e3)
                    result.bytes += frame.data.count
                    result.seconds = (Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9) - (first ?? 0)
                    try await viewer.write(MirrorCommand.acknowledge(sequence: frame.sequence).wireBytes)
                }
            }
        } catch { result.end = "\(error)" }
        stop.cancel()
        await viewer.close()
        await casting.value
        return result
    }

    private func report(_ name: String, _ result: Result) -> (median: Double, p95: Double) {
        guard !result.delays.isEmpty else {
            print("MIRROR \(name): no picture; cursors \(result.cursors), end \(result.end)")
            return (.infinity, .infinity)
        }
        func values(_ delays: [Double]) -> (median: Double, p95: Double) {
            let sorted = delays.sorted()
            return (sorted[sorted.count / 2], sorted[Int(Double(sorted.count) * 0.95)])
        }
        let seconds = max(result.seconds, 0.001)
        let all = values(result.delays), settled = values(Array(result.delays.dropFirst(result.delays.count / 2)))
        print("MIRROR \(name): \(Int(Double(result.decoded) / seconds)) fps, \((Double(result.bytes) * 8 / 1e6 / seconds).formatted(.number.precision(.fractionLength(1)))) Mbit/s, encode to decoded: median \(Int(all.median)) ms, p95 \(Int(all.p95)) ms; second half \(Int(settled.median)) / \(Int(settled.p95)) ms; failures \(result.failures)")
        return settled
    }

    // It ends after a number of pictures, not after a time: a loaded machine takes longer to get there.
    // The bounds are wide because a CI machine encodes slowly; the printed numbers are the measurement.
    @Test func aGoodNetworkShowsEveryPictureAtOnce() async {
        let result = await play(FakeScreen(width: 2560, height: 1440, seconds: 60), bitsPerSecond: 200_000_000, delay: .milliseconds(2), for: .seconds(60), until: 240)
        let delay = report("text, good network", result)
        #expect(result.failures == 0 && result.cursors == 1)
        #expect(result.decoded == 240)
        #expect(delay.median < 500)
    }

    @Test func aSlowNetworkLosesPicturesNotTime() async {
        let result = await play(FakeScreen(width: 2560, height: 1440, seconds: 12, content: .film), bitsPerSecond: 6_000_000, delay: .milliseconds(20), for: .seconds(12))
        let delay = report("film, slow network", result)
        #expect(result.failures == 0 && result.decoded > 3)
        #expect(delay.median < 1000)
        #expect(Double(result.bytes) * 8 / result.seconds > 1_800_000, "the network must be used")
    }

    @Test func aRefusalIsToldAndEndsIt() async {
        let result = await play(FakeScreen(width: 640, height: 480, seconds: 1, refusal: .permission), bitsPerSecond: 1e8, delay: .zero, for: .seconds(5))
        #expect(result.refusal == .permission && result.decoded == 0)
    }

    /// A still screen sends a few better pictures of itself and then nothing.
    @Test func aStillScreenGoesQuiet() async {
        let result = await play(FakeScreen(width: 1280, height: 720, seconds: 0.05), bitsPerSecond: 1e8, delay: .milliseconds(2), for: .seconds(3))
        #expect((2...12).contains(result.decoded))
    }
}
#endif
