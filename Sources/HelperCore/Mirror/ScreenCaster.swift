#if os(macOS)
import CoreVideo
import Foundation
import LinkProtocol
import MirrorKit
import os
import RFBKit

/// A picture of the display. A pixel buffer is a reference-counted object that is safe to hand between threads; nobody writes to it any more.
public struct ScreenPicture: @unchecked Sendable {
    public let pixels: CVPixelBuffer
    public init(pixels: CVPixelBuffer) { self.pixels = pixels }
}

/// Where the pictures come from: the display, or a test.
public protocol ScreenSource: Sendable {
    /// Size of the display in pixels. Throws `MirrorError.refused`.
    func displaySize() async throws -> (width: Int, height: Int)
    func start(width: Int, height: Int, framesPerSecond: Int, onPicture: @escaping @Sendable (ScreenPicture) -> Void, onCursor: @escaping @Sendable (CursorImage) -> Void, onEnd: @escaping @Sendable () -> Void) async throws
    func stop() async
}

/// Sends the display as low-latency video to one viewer. See `MirrorPacer` for why nothing ever queues.
public final class ScreenCaster: @unchecked Sendable { // @unchecked: everything mutable is touched on `queue` only
    /// A still screen is encoded again a few times: the first picture after a change is made for speed, these make text sharp.
    private static let refinements = 4
    private static let refineAfter = 0.12

    private let source: any ScreenSource
    private let makeEncoder: @Sendable (EncoderSettings) throws -> any VideoEncoding
    private let queue = DispatchQueue(label: "app.screon.mirror", qos: .userInteractive)

    private var encoder: (any VideoEncoding)?
    private var pacer = MirrorPacer(bitrate: 0, framesPerSecond: 60)
    private var framesPerSecond = 60
    /// The newest picture, kept for a key frame or a refinement after it was sent.
    private var newest: ScreenPicture?
    private var isNewestUnsent = false
    private var needsKeyFrame = true
    private var refinementsLeft = 0
    private var lastEncoded = 0.0
    private var submitted = 0
    private var collected = 0
    private var timer: (any DispatchSourceTimer)?

    public init(
        source: any ScreenSource, makeEncoder: @escaping @Sendable (EncoderSettings) throws -> any VideoEncoding = { try VTVideoEncoder(settings: $0) }
    ) {
        self.source = source
        self.makeEncoder = makeEncoder
    }

    /// Serves one viewer until either side ends it. Always closes `stream`.
    public func run(over stream: any ByteStream) async {
        do {
            let request = try await MirrorRequest.read(from: stream)
            try await cast(request, over: stream)
        } catch MirrorError.refused(let reason) {
            try? await stream.write(MirrorMessage.refused(reason).wireBytes)
        } catch {
            // The viewer went away, or sent something that is not a command.
        }
        await source.stop()
        queue.sync { tearDown() }
        await stream.close()
    }

    /// The size of the video: the display, made smaller to fit `limit`, with even sides as the encoder wants them.
    static func videoSize(display: (width: Int, height: Int), limit: Int) -> (width: Int, height: Int) {
        let scale = min(1, Double(limit) / Double(max(display.width, display.height, 1)))
        func even(_ side: Int) -> Int { max(16, Int((Double(side) * scale / 2).rounded()) * 2) }
        return (even(display.width), even(display.height))
    }

    private func cast(_ request: MirrorRequest, over stream: any ByteStream) async throws {
        let display = try await source.displaySize()
        let size = Self.videoSize(display: display, limit: request.maxLongSide)
        let pixelRate = Double(size.width * size.height * request.framesPerSecond)
        var limits = MirrorPacer.Limits()
        // More than this changes nothing one can see.
        limits.maxBitrate = min(limits.maxBitrate, pixelRate * 0.25)
        let pacer = MirrorPacer(bitrate: min(15_000_000, pixelRate * 0.1), framesPerSecond: request.framesPerSecond, limits: limits)
        // TCP delivers everything, so nothing has to be repaired from a long-term reference.
        let encoder = try makeEncoder(EncoderSettings(
            window: WindowID(1), width: size.width, height: size.height, bitrate: Int(pacer.bitrate),
            framesPerSecond: request.framesPerSecond, maxKeyFrameIntervalSeconds: 3600, enableLongTermReferences: false))

        queue.sync {
            self.encoder = encoder
            self.pacer = pacer
            framesPerSecond = request.framesPerSecond
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.05, repeating: 0.05)
            timer.setEventHandler { [weak self] in self?.refine() }
            timer.resume()
            self.timer = timer
        }

        let (cursors, cursorInput) = AsyncStream<CursorImage>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Closing the stream is what ends the reader and the writers below.
        let end: @Sendable () -> Void = { Task { await stream.close() } }
        try await source.start(
            width: size.width, height: size.height, framesPerSecond: request.framesPerSecond,
            onPicture: { [weak self] picture in self?.queue.async { self?.received(picture) } },
            onCursor: { cursorInput.yield($0) }, onEnd: end)

        await withTaskGroup(of: Void.self) { group in
            // Two steps, so that a slow network does not hide from the pacer what the encoder has already made.
            let (messages, output) = AsyncStream<MirrorMessage>.makeStream()
            group.addTask {
                await self.collect(from: encoder, display: display, into: output)
                output.finish()
            }
            group.addTask {
                for await message in messages { guard (try? await stream.write(message.wireBytes)) != nil else { return } }
            }
            group.addTask {
                for await cursor in cursors { guard (try? await stream.write(MirrorMessage.cursor(cursor).wireBytes)) != nil else { return } }
            }
            group.addTask {
                while let command = try? await MirrorCommand.read(from: stream) { self.queue.async { self.received(command) } }
            }
            await group.next()
            await stream.close()
            cursorInput.finish()
            encoder.invalidate()
            await group.waitForAll()
        }
    }

    /// The queue it fills is bounded by the pacer: nothing is encoded while too much is on its way.
    private func collect(from encoder: any VideoEncoding, display: (width: Int, height: Int), into output: AsyncStream<MirrorMessage>.Continuation) async {
        for await event in encoder.events {
            switch event {
            case .parameterSets(let sets):
                output.yield(.config(MirrorConfig(
                    isHEVC: sets.codec == .hevc, displayWidth: display.width, displayHeight: display.height, parameterSets: sets.sets)))
            case .frame(let frame):
                queue.sync {
                    collected += 1
                    pacer.sent(sequence: frame.sequence, bytes: frame.data.count, at: Self.now, began: Double(frame.ptsMicros) / 1e6)
                }
                output.yield(.frame(MirrorFrame(
                    sequence: frame.sequence, ptsMicros: frame.ptsMicros, isKey: frame.flags.contains(.key), data: frame.data)))
            case .oversizedDropped: queue.sync { collected += 1 }
            }
        }
    }

    // MARK: On `queue`

    private static var now: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }

    private func received(_ picture: ScreenPicture) {
        newest = picture
        isNewestUnsent = true
        refinementsLeft = Self.refinements
        encodeIfPossible()
    }

    private func received(_ command: MirrorCommand) {
        switch command {
        case .acknowledge(let sequence):
            if pacer.acknowledged(sequence: sequence, at: Self.now) {
                encoder?.setTargets(bitrate: Int(pacer.bitrate), framesPerSecond: framesPerSecond)
            }
        case .needsKeyFrame:
            // One key frame answers all requests that arrive while it is on its way.
            needsKeyFrame = true
        }
        encodeIfPossible()
    }

    private func refine() {
        encodeIfPossible() // a picture the encoder dropped gives its place back after a while
        guard refinementsLeft > 0, !isNewestUnsent, newest != nil, pacer.canSend(at: Self.now), Self.now - lastEncoded > Self.refineAfter else { return }
        refinementsLeft -= 1
        isNewestUnsent = true
        encodeIfPossible()
    }

    private func encodeIfPossible() {
        guard let encoder, let newest, isNewestUnsent || needsKeyFrame else { return }
        pacer.encoderHolds(submitted - collected - encoder.stats.framesDropped)
        guard pacer.canSend(at: Self.now) else { return }
        isNewestUnsent = false
        lastEncoded = Self.now
        submitted += 1 // a failure counts as dropped
        do {
            try encoder.encode(newest.pixels, ptsMicros: UInt64(lastEncoded * 1e6), options: EncodeOptions(forceKeyFrame: needsKeyFrame))
            needsKeyFrame = false
            pacer.began(at: lastEncoded)
        } catch {
            isNewestUnsent = true // tried again with the next picture or tick
        }
    }

    private func tearDown() {
        timer?.cancel()
        timer = nil
        encoder?.invalidate()
        encoder = nil
        newest = nil
    }
}
#endif
