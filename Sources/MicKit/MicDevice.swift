#if os(macOS)
import CoreAudio
import Foundation

/// The virtual microphone on this Mac, as Core Audio sees it, and the hidden device that sound is written to.
@MainActor
public final class MicDevice {
    static let microphoneUID = "com.ledinhcuong.screon.microphone.mic"
    static let feedUID = "com.ledinhcuong.screon.microphone.feed"

    private let buffer: MicBuffer
    private var running: (device: AudioObjectID, proc: AudioDeviceIOProcID)?

    public init(buffer: MicBuffer) { self.buffer = buffer }

    /// The driver is loaded and offers its devices.
    public static var isAvailable: Bool { find(feedUID) != nil && find(microphoneUID) != nil }

    /// Starts moving sound from the buffer to the device, at the pace of the device's clock. `false` when there is no device.
    public func start() -> Bool {
        guard running == nil else { return true }
        guard let device = Self.find(Self.feedUID) else { return false }
        var address = Self.address(kAudioDevicePropertyBufferFrameSize), frames: UInt32 = 128
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)
        var created: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcID(device, feed, Unmanaged.passUnretained(buffer).toOpaque(), &created) == noErr, let proc = created else {
            return false
        }
        guard AudioDeviceStart(device, proc) == noErr else {
            AudioDeviceDestroyIOProcID(device, proc)
            return false
        }
        running = (device, proc)
        return true
    }

    /// After this returns the audio thread no longer touches the buffer.
    public func stop() {
        guard let (device, proc) = running else { return }
        AudioDeviceStop(device, proc)
        AudioDeviceDestroyIOProcID(device, proc)
        running = nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func find(_ uid: String) -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var name = uid as CFString
        let status = withUnsafePointer(to: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }
}

/// The audio thread: one C call, no Swift objects are made or released.
private let feed: AudioDeviceIOProc = { _, _, _, _, output, _, context in
    let target = output.pointee.mBuffers
    guard target.mNumberChannels == 1, let context, let samples = target.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
    Unmanaged<MicBuffer>.fromOpaque(context).takeUnretainedValue().read(samples, count: Int(target.mDataByteSize) / MemoryLayout<Float>.size)
    return noErr
}
#endif
