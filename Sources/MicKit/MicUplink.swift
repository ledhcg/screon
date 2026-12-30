import CMicAudio
import Foundation
import RFBKit

/// The speaking side: takes samples from the capture thread, encodes them on a thread of its own and sends them over the encrypted link.
public final class MicUplink: @unchecked Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case notInstalled
        case noCodec
        case protocolViolation
    }

    /// Frames waiting for a slow network. Older ones are dropped: late speech is worse than a short gap.
    private static let backlog = 10

    private let queue = mic_fifo_create(1 << 15)
    private let wake = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var isRunning = true
    private var peak: Float = 0

    public init() {}

    deinit { mic_fifo_destroy(queue) }

    /// Called on the capture thread with 48 kHz samples. Does not allocate or block.
    public func write(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        mic_fifo_write(queue, samples, UInt32(count))
        wake.signal()
    }

    /// The highest level since the last call, 0 to 1.
    public func takeLevel() -> Float {
        lock.withLock {
            defer { peak = 0 }
            return min(peak, 1)
        }
    }

    /// Waits for the Mac's go-ahead. The microphone is opened only after this.
    public func begin(over stream: any ByteStream) async throws {
        guard let byte = try await stream.read(exactly: 1).first else { throw Failure.protocolViolation }
        switch MicWire.Answer(rawValue: byte) {
        case .ready: break
        case .notInstalled: throw Failure.notInstalled
        case nil: throw Failure.protocolViolation
        }
    }

    /// Sends until `stop()`, or until the Mac closes the link. The stream is closed when this returns.
    public func run(over stream: any ByteStream) async throws {
        guard let encoder = OpusEncoder() else {
            await stream.close()
            throw Failure.noCodec
        }
        let (frames, output) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(Self.backlog))
        nonisolated(unsafe) let codec = encoder // from here on used by the encoder thread only
        let thread = Thread { [self] in encode(with: codec, to: output) }
        thread.qualityOfService = .userInteractive
        thread.name = "screon.microphone"
        thread.start()
        // The Mac sends nothing more: this read ends when it closes the link, which is how it cuts a device off.
        let watch = Task {
            _ = try? await stream.readSome(maxCount: 1)
            stop()
        }
        defer {
            stop()
            watch.cancel()
        }
        do {
            for await frame in frames { try await stream.write(frame) }
        } catch {
            await stream.close()
            throw error
        }
        await stream.close()
    }

    public func stop() {
        lock.withLock { isRunning = false }
        wake.signal()
    }

    private var running: Bool { lock.withLock { isRunning } }

    private func encode(with encoder: OpusEncoder, to output: AsyncStream<Data>.Continuation) {
        let count = MicWire.samplesPerFrame
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: count)
        defer {
            samples.deallocate()
            output.finish()
        }
        var number: UInt32 = 0
        while running {
            wake.wait()
            while running, mic_fifo_count(queue) >= UInt32(count) {
                mic_fifo_read(queue, samples, UInt32(count))
                var highest: Float = 0
                for index in 0..<count { highest = max(highest, abs(samples[index])) }
                lock.withLock { peak = max(peak, highest) }
                if let packet = encoder.encode(samples), let frame = MicWire.encode(.init(number: number, packet: packet)) { output.yield(frame) }
                number &+= 1
            }
        }
    }
}
