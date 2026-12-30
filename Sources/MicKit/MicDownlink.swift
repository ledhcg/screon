import CMicAudio
import Foundation
import RFBKit

/// Sound that has arrived and waits to be played. Written by `MicDownlink`, read by an audio thread.
public final class MicBuffer: @unchecked Sendable {
    let handle = mic_jitter_create()

    public init() {}

    deinit { mic_jitter_destroy(handle) }

    /// [real time] Fills `samples` with what is due now, silence when there is nothing.
    public func read(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        mic_jitter_read(handle, samples, UInt32(count))
    }

    /// How far the sound is behind, in milliseconds.
    public var latency: Double { Double(mic_jitter_stats_peek(handle).latency_ms) }
    var stats: mic_stats { mic_jitter_stats_peek(handle) }
}

/// The listening side: reads sound from one device at a time into a `MicBuffer`.
public actor MicDownlink {
    public nonisolated let buffer = MicBuffer()
    private var current: (id: Int, stream: any ByteStream)?
    private var lastID = 0

    public init() {}

    /// Plays one device until it stops, is cut off, or sends something that is not sound. A device that starts later takes over.
    /// The stream is closed when this returns.
    public func play(_ stream: any ByteStream) async {
        lastID += 1
        let id = lastID
        let previous = current?.stream
        current = (id, stream)
        await previous?.close()
        if let decoder = OpusDecoder(), current?.id == id {
            mic_jitter_reset(buffer.handle)
            try? await stream.write(Data([MicWire.Answer.ready.rawValue]))
            await receive(from: stream, with: decoder, id: id)
        }
        await stream.close()
        if current?.id == id { current = nil }
    }

    /// Cuts off whoever is speaking.
    public func stop() async {
        await current?.stream.close()
    }

    private func receive(from stream: any ByteStream, with decoder: OpusDecoder, id: Int) async {
        let blocks = MicWire.samplesPerFrame / Int(MIC_BLOCK)
        var last: UInt32?
        while let frame = try? await MicWire.read(from: stream) {
            // Somebody else took over while this waited, or the numbers do not grow.
            guard current?.id == id, last.map({ frame.number > $0 }) ?? true else { return }
            last = frame.number
            guard let samples = decoder.decode(frame.packet) else { continue }
            samples.withUnsafeBufferPointer { pointer in
                guard let base = pointer.baseAddress else { return }
                for block in 0..<blocks {
                    mic_jitter_write(buffer.handle, UInt64(frame.number) * UInt64(blocks) + UInt64(block), base + block * Int(MIC_BLOCK))
                }
            }
        }
    }

    /// Tells a device that this Mac has no virtual microphone.
    public static func refuse(_ stream: any ByteStream) async {
        try? await stream.write(Data([MicWire.Answer.notInstalled.rawValue]))
        await stream.close()
    }
}
