import AVFAudio

/// Opus at 48 kHz, one channel, 20 ms frames, with the codec of the system.
private func opusFormat() -> AVAudioFormat? {
    var description = AudioStreamBasicDescription(
        mSampleRate: MicWire.sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
        mFramesPerPacket: UInt32(MicWire.samplesPerFrame), mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
    return AVAudioFormat(streamDescription: &description)
}

/// Hands one buffer to a converter, then says there is no more for now.
private final class OneBuffer: @unchecked Sendable {
    private var buffer: AVAudioBuffer?

    init(_ buffer: AVAudioBuffer) { self.buffer = buffer }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        defer { buffer = nil }
        status.pointee = buffer == nil ? .noDataNow : .haveData
        return buffer
    }
}

func convert(_ converter: AVAudioConverter, _ input: AVAudioBuffer, to output: AVAudioBuffer) -> Bool {
    let source = OneBuffer(input)
    var error: NSError?
    return converter.convert(to: output, error: &error) { _, status in source.next(status) } != .error
}

final class OpusEncoder {
    private let converter: AVAudioConverter
    private let input: AVAudioPCMBuffer
    private let output: AVAudioCompressedBuffer

    init?(bitRate: Int = 64000) {
        guard let pcm = AVAudioFormat(standardFormatWithSampleRate: MicWire.sampleRate, channels: 1), let opus = opusFormat(),
              let converter = AVAudioConverter(from: pcm, to: opus),
              let input = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(MicWire.samplesPerFrame)) else { return nil }
        converter.bitRate = bitRate
        self.converter = converter
        self.input = input
        output = AVAudioCompressedBuffer(
            format: opus, packetCapacity: 1, maximumPacketSize: max(MicWire.maximumPacket, converter.maximumOutputPacketSize))
    }

    /// Exactly `samplesPerFrame` samples in. `nil` while the encoder is still collecting.
    func encode(_ samples: UnsafePointer<Float>) -> Data? {
        guard let channel = input.floatChannelData?[0] else { return nil }
        input.frameLength = AVAudioFrameCount(MicWire.samplesPerFrame)
        channel.update(from: samples, count: MicWire.samplesPerFrame)
        output.packetCount = 0
        output.byteLength = 0
        guard convert(converter, input, to: output), output.packetCount == 1, output.byteLength > 0 else { return nil }
        return Data(bytes: output.data, count: Int(output.byteLength))
    }
}

final class OpusDecoder {
    private let converter: AVAudioConverter
    private let input: AVAudioCompressedBuffer
    private let output: AVAudioPCMBuffer
    private var ready: [Float] = []

    init?() {
        guard let pcm = AVAudioFormat(standardFormatWithSampleRate: MicWire.sampleRate, channels: 1), let opus = opusFormat(),
              let converter = AVAudioConverter(from: opus, to: pcm),
              let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(MicWire.samplesPerFrame)) else { return nil }
        converter.primeMethod = .none
        self.converter = converter
        self.output = output
        input = AVAudioCompressedBuffer(format: opus, packetCapacity: 1, maximumPacketSize: MicWire.maximumPacket)
    }

    /// Exactly `samplesPerFrame` samples, or `nil` when the packet is not usable or the decoder needs more.
    func decode(_ packet: Data) -> [Float]? {
        guard !packet.isEmpty, packet.count <= MicWire.maximumPacket, let descriptions = input.packetDescriptions else { return nil }
        packet.copyBytes(to: input.data.assumingMemoryBound(to: UInt8.self), count: packet.count)
        input.byteLength = UInt32(packet.count)
        input.packetCount = 1
        descriptions[0] = .init(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        output.frameLength = 0
        guard convert(converter, input, to: output), let channel = output.floatChannelData?[0] else { return nil }
        ready.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        guard ready.count >= MicWire.samplesPerFrame else { return nil }
        defer { ready.removeFirst(MicWire.samplesPerFrame) }
        return ready.prefix(MicWire.samplesPerFrame).map { $0.isFinite ? min(max($0, -1), 1) : 0 }
    }
}
