#if os(iOS)
import AVFAudio
import Foundation

/// Records from the device's microphone into a `MicUplink`, with the shortest delay iOS gives: a sink node, because a tap collects about
/// 100 ms at a time.
@MainActor
public final class MicCapture {
    public enum Failure: Error, Equatable, Sendable { case denied, noInput }

    /// Called when recording ended by itself: the system took the microphone away and it could not be started again.
    public var onStop: (() -> Void)?

    private let uplink: MicUplink
    private var engine: AVAudioEngine?
    private var observers: [any NSObjectProtocol] = []

    public init(uplink: MicUplink) { self.uplink = uplink }

    /// Asks for permission if it was never asked. Throws `denied` without opening anything.
    public static func requestPermission() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.denied }
    }

    public func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        // Wishes only: the system decides.
        try? session.setPreferredSampleRate(MicWire.sampleRate)
        try? session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)
        observe()
        do {
            try startEngine()
        } catch {
            stop()
            throw error
        }
    }

    public func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine?.stop()
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngine() throws {
        engine?.stop()
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let receiver = Self.receiver(uplink, rate: format.sampleRate) else { throw Failure.noInput }
        let sink = AVAudioSinkNode(receiverBlock: receiver)
        engine.attach(sink)
        engine.connect(engine.inputNode, to: sink, format: format)
        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    /// Not on the main actor: the block runs on the audio thread. Only the first channel is used.
    private nonisolated static func receiver(_ uplink: MicUplink, rate: Double) -> AVAudioSinkNodeReceiverBlock? {
        if rate == MicWire.sampleRate {
            return { _, count, buffers in
                if let data = buffers.pointee.mBuffers.mData { uplink.write(data.assumingMemoryBound(to: Float.self), count: Int(count)) }
                return noErr
            }
        }
        guard let resampler = Resampler(from: rate) else { return nil }
        return { _, count, buffers in
            if let data = buffers.pointee.mBuffers.mData {
                resampler.process(data.assumingMemoryBound(to: Float.self), count: Int(count)) { uplink.write($0, count: $1) }
            }
            return noErr
        }
    }

    private func observe() {
        func on(_ name: Notification.Name, _ action: @escaping @MainActor (Notification) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                nonisolated(unsafe) let notification = notification
                MainActor.assumeIsolated { action(notification) }
            })
        }
        on(AVAudioSession.interruptionNotification) { [weak self] notification in
            guard let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: value) == .ended else { return }
            self?.restart()
        }
        on(.AVAudioEngineConfigurationChange) { [weak self] notification in
            guard let self, let engine, notification.object as? AVAudioEngine === engine else { return }
            restart()
        }
        on(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in self?.restart() }
    }

    private func restart() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
        } catch {
            stop()
            onStop?()
        }
    }
}

/// Brings hardware that does not run at 48 kHz (a headset, for example) to 48 kHz.
private final class Resampler: @unchecked Sendable {
    private static let capacity = 8192
    private let converter: AVAudioConverter
    private let input: AVAudioPCMBuffer
    private let output: AVAudioPCMBuffer

    init?(from rate: Double) {
        guard let from = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let to = AVAudioFormat(standardFormatWithSampleRate: MicWire.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: from, to: to),
              let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(Self.capacity)),
              let output = AVAudioPCMBuffer(
                pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(Self.capacity) * max(1, MicWire.sampleRate / rate)) + 64)
        else { return nil }
        converter.primeMethod = .none
        (self.converter, self.input, self.output) = (converter, input, output)
    }

    func process(_ samples: UnsafePointer<Float>, count: Int, _ sink: (UnsafePointer<Float>, Int) -> Void) {
        let count = min(count, Self.capacity)
        guard let channel = input.floatChannelData?[0], let result = output.floatChannelData?[0] else { return }
        input.frameLength = AVAudioFrameCount(count)
        channel.update(from: samples, count: count)
        guard convert(converter, input, to: output), output.frameLength > 0 else { return }
        sink(result, Int(output.frameLength))
    }
}
#endif
