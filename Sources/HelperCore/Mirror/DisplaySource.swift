#if os(macOS)
import AppKit
import CoreMedia
import MirrorKit
import RFBKit
@preconcurrency import ScreenCaptureKit

/// The one display of this Mac through ScreenCaptureKit. The pictures stay on the GPU from the window server to the encoder.
/// Not run by `swift test`: it needs the Screen Recording permission.
public final class DisplaySource: NSObject, ScreenSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable { // @unchecked: `state` is locked
    private struct State {
        var stream: SCStream?
        var onPicture: (@Sendable (ScreenPicture) -> Void)?
        var onEnd: (@Sendable () -> Void)?
        var watch: Task<Void, Never>?
    }

    private let state = NSLock()
    private var current = State()
    private let queue = DispatchQueue(label: "app.screon.mirror.capture", qos: .userInteractive)

    public func displaySize() async throws -> (width: Int, height: Int) {
        guard CGPreflightScreenCaptureAccess() else { throw MirrorError.refused(.permission) }
        guard let size = try Self.currentSize() else { throw MirrorError.refused(.notNow) }
        return size
    }

    /// Nil while another account has the screen, or while it is locked: ScreenCaptureKit then shows an old picture, Screen Sharing the login window.
    private static func currentSize() throws -> (width: Int, height: Int)? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count == 1 else { throw MirrorError.refused(.displays) }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?[kCGSessionOnConsoleKey as String] as? Bool == true, session?["CGSSessionScreenIsLocked"] as? Bool != true, let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()) else { return nil }
        return (mode.pixelWidth, mode.pixelHeight)
    }

    public func start(
        width: Int, height: Int, framesPerSecond: Int, onPicture: @escaping @Sendable (ScreenPicture) -> Void,
        onCursor: @escaping @Sendable (CursorImage) -> Void, onEnd: @escaping @Sendable () -> Void
    ) async throws {
        let size = try await displaySize()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { throw MirrorError.refused(.displays) }
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.queueDepth = 6 // one is kept for a refinement, one is in the encoder
        configuration.showsCursor = false // the viewer draws it at once, without waiting for the picture
        configuration.capturesAudio = false

        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        state.withLock {
            current.stream = stream
            current.onPicture = onPicture
            current.onEnd = onEnd
        }
        try await stream.startCapture()
        let scale = CGFloat(size.width) / max(CGFloat(display.width), 1)
        let watch = Task { await Self.watch(size: size, scale: scale, onCursor: onCursor, onEnd: onEnd) }
        state.withLock { current.watch = watch }
    }

    public func stop() async {
        let old = state.withLock {
            defer { current = State() }
            return current
        }
        old.watch?.cancel()
        try? await old.stream?.stopCapture()
    }

    /// Ends the video when it no longer shows what Screen Sharing shows, and sends the pointer's shape when it changes.
    @MainActor private static func watch(
        size: (width: Int, height: Int), scale: CGFloat, onCursor: @Sendable (CursorImage) -> Void, onEnd: @Sendable () -> Void
    ) async {
        var last: CursorImage?
        var tick = 0
        while !Task.isCancelled {
            if tick % 10 == 0 {
                guard let now = try? currentSize(), now == size else { return onEnd() }
            }
            if let cursor = NSCursor.currentSystem.flatMap({ image(of: $0, scale: scale) }), cursor != last {
                last = cursor
                onCursor(cursor)
            }
            tick += 1
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    @MainActor private static func image(of cursor: NSCursor, scale: CGFloat) -> CursorImage? {
        let limit = MirrorMessage.maxCursorSide
        let width = Int((cursor.image.size.width * scale).rounded()), height = Int((cursor.image.size.height * scale).rounded())
        guard (1...limit).contains(width), (1...limit).contains(height) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            cursor.image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        guard drawn else { return nil }
        func inside(_ value: CGFloat, _ side: Int) -> Int { min(max(Int((value * scale).rounded()), 0), side) }
        return CursorImage(
            width: width, height: height, hotspotX: inside(cursor.hotSpot.x, width), hotspotY: inside(cursor.hotSpot.y, height), premultipliedBGRA: pixels)
    }

    // MARK: ScreenCaptureKit

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        state.withLock { current.onPicture }?(ScreenPicture(pixels: pixels))
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) { state.withLock { current.onEnd }?() }
}
#endif
