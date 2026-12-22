@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import OpticalLink
import os

/// Reads halo codes with the camera.
///
/// Frames arrive on a private queue, are scanned there, and only the small `HaloScanner.Status` crosses to the caller. No frame is
/// stored or leaves the device. The session stops itself as soon as a message has been read.
public final class HaloCameraScanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, Sendable {
    public enum Failure: Error, Equatable, Sendable {
        /// The user has not allowed camera access.
        case notAuthorized
        /// This device has no usable camera (the simulator, for one).
        case unavailable
    }

    /// For a preview layer. Configure nothing on it from outside.
    public let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.ledinhcuong.screon.halo-scanner", qos: .userInitiated)
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let continuation: AsyncStream<HaloScanner.Status>.Continuation

    /// One status per processed camera frame. Ends when the scanner stops.
    public let statuses: AsyncStream<HaloScanner.Status>

    private struct State {
        var scanner = HaloScanner()
        var configured = false
        var finished = false
        /// The aiming circle as two points in the camera's own 0...1 coordinates: its centre, and a point on its edge.
        var aim: (centre: CGPoint, edge: CGPoint)?
        var focus = CGPoint(x: 0.5, y: 0.5)
        var missed = 0
    }

    public override init() {
        (statuses, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    /// Asks for camera access if needed, then starts scanning.
    public func start() async throws(Failure) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw .notAuthorized }
        default: throw .notAuthorized
        }
        let configured: Bool = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.configureAndRun())
            }
        }
        guard configured else { throw .unavailable }
    }

    public func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.continuation.finish()
        }
    }

    /// Forgets collected frames, for scanning again after a failed pairing.
    public func reset() {
        state.withLock {
            // `aim` stays: the circle on screen has not moved.
            $0.scanner.reset()
            $0.finished = false
            $0.missed = 0
        }
    }

    private func configureAndRun() -> Bool {
        let alreadyConfigured = state.withLock { $0.configured }
        if !alreadyConfigured {
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
                let input = try? AVCaptureDeviceInput(device: camera)
            else { return false }
            session.beginConfiguration()
            if session.canSetSessionPreset(.hd1280x720) {
                session.sessionPreset = .hd1280x720
            }
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                return false
            }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                return false
            }
            session.addOutput(output)
            session.commitConfiguration()
            Self.steady(camera)
            Self.tune(camera, point: state.withLock { $0.focus })
            state.withLock { $0.configured = true }
        }
        if !session.isRunning { session.startRunning() }
        return true
    }

    /// Tells the scanner where the circle on screen is in the picture. Until then nothing is read, because "inside the circle" has no meaning.
    fileprivate func aim(centre: CGPoint, edge: CGPoint) {
        guard centre.x.isFinite, centre.y.isFinite, edge.x.isFinite, edge.y.isFinite else { return }
        state.withLock { $0.aim = (centre, edge) }
        meter(at: centre)
    }

    private func meter(at point: CGPoint) {
        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        queue.async {
            let changed = self.state.withLock { state in
                guard state.focus != point else { return false }
                state.focus = point
                return state.configured
            }
            if changed, let camera = (self.session.inputs.first as? AVCaptureDeviceInput)?.device {
                Self.tune(camera, point: point)
            }
        }
    }

    /// Many short pictures without make-up. A long exposure mixes neighbouring symbols and smears a moving hand; HDR and local tone curves
    /// change colours differently in every corner of the picture.
    ///
    /// Choosing a preset or a format resets all of this, so it comes after the session is configured.
    private static func steady(_ camera: AVCaptureDevice) {
        #if os(iOS)
        guard (try? camera.lockForConfiguration()) != nil else { return }
        defer { camera.unlockForConfiguration() }
        let format = camera.activeFormat
        camera.automaticallyAdjustsVideoHDREnabled = false
        if format.isVideoHDRSupported { camera.isVideoHDREnabled = false }
        if format.isGlobalToneMappingSupported { camera.isGlobalToneMappingEnabled = true }
        let shortest = CMTime(value: 1, timescale: 60)
        if format.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 60 && $0.maxFrameRate >= 60 }) {
            camera.activeVideoMinFrameDuration = shortest
        }
        // The orb is a light of its own: it needs no longer exposure, however dark the room.
        if format.minExposureDuration <= shortest, shortest <= format.maxExposureDuration { camera.activeMaxExposureDuration = shortest }
        #endif
    }

    /// A halo is bright dots on a dark screen. Left alone, auto-exposure brightens the dark and blows the dots out to white,
    /// which erases their colour. Bias the exposure down and keep focusing continuously at close range.
    private static func tune(_ camera: AVCaptureDevice, point: CGPoint) {
        guard (try? camera.lockForConfiguration()) != nil else { return }
        defer { camera.unlockForConfiguration() }
        if camera.isFocusModeSupported(.continuousAutoFocus) {
            if camera.isFocusPointOfInterestSupported { camera.focusPointOfInterest = point }
            camera.focusMode = .continuousAutoFocus
        }
        #if os(iOS)
        if camera.isAutoFocusRangeRestrictionSupported { camera.autoFocusRangeRestriction = .near }
        guard camera.isExposureModeSupported(.continuousAutoExposure) else { return }
        if camera.isExposurePointOfInterestSupported { camera.exposurePointOfInterest = point }
        camera.exposureMode = .continuousAutoExposure
        let bias = max(camera.minExposureTargetBias, min(camera.maxExposureTargetBias, -1.5))
        camera.setExposureTargetBias(bias, completionHandler: nil)
        #endif
    }

    #if os(iOS)
    /// After a run of misses, sample only the central region on a sparse grid.
    /// Use a wide dead band to avoid chasing the 8 Hz payload transitions.
    private func adaptExposure(_ image: HaloImage) {
        guard let camera = (session.inputs.first as? AVCaptureDeviceInput)?.device,
              camera.exposureMode == .continuousAutoExposure, !camera.isAdjustingExposure else { return }
        var clipped = 0, lit = 0
        for y in stride(from: image.height / 4, to: image.height * 3 / 4, by: max(1, image.height / 128)) {
            for x in stride(from: image.width / 4, to: image.width * 3 / 4, by: max(1, image.width / 128)) {
                let i = y * image.bytesPerRow + x * 4
                let peak = max(image.pixels[i], image.pixels[i + 1], image.pixels[i + 2])
                if peak >= 248 { clipped += 1 }
                if peak > 100 { lit += 1 }
            }
        }
        let delta: Float = clipped > 80 ? -0.25 : (lit < 25 ? 0.25 : 0)
        let target = min(-0.5, max(-2, camera.exposureTargetBias + delta))
        guard delta != 0, target != camera.exposureTargetBias,
              target >= camera.minExposureTargetBias, target <= camera.maxExposureTargetBias,
              (try? camera.lockForConfiguration()) != nil else { return }
        defer { camera.unlockForConfiguration() }
        camera.setExposureTargetBias(target, completionHandler: nil)
    }
    #endif

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess
        else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
        guard bytesPerRow > 0, height > 0, height <= HaloImage.maxDimension, bytesPerRow <= HaloImage.maxDimension * 8,
              let image = HaloImage(
                  width: CVPixelBufferGetWidth(pixelBuffer), height: height, bytesPerRow: bytesPerRow,
                  pixels: UnsafeRawBufferPointer(start: base, count: bytesPerRow * height)
              )
        else { return }

        let taken = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        // The image borrows the locked pixel buffer and never leaves this call, so it is safe inside the lock.
        let status: HaloScanner.Status? = state.withLockUnchecked { state in
            if state.finished { return nil }
            guard let circle = state.aim else { return nil }
            let size = SIMD2(Double(image.width), Double(image.height))
            let centre = SIMD2(circle.centre.x, circle.centre.y) * size
            let spoke = SIMD2(circle.edge.x, circle.edge.y) * size - centre
            let status = state.scanner.process(image, aim: HaloAim(centre: centre, radius: (spoke * spoke).sum().squareRoot()), time: taken)
            if status.message != nil { state.finished = true }
            return status
        }
        guard let status else { return }
        #if os(iOS)
        let adjust = state.withLock { state in
            state.missed = status.locked ? 0 : (state.missed + 1) % 18
            return !state.finished && !status.locked && state.missed == 0
        }
        if adjust { adaptExposure(image) }
        #endif
        continuation.yield(status)
        if status.message != nil { session.stopRunning() }
    }
}

#if canImport(UIKit)
import SwiftUI
import UIKit

/// Live camera picture for the scanning screen.
public struct HaloCameraPreview: UIViewRepresentable {
    private let scanner: HaloCameraScanner
    private let reticle: CGPoint
    private let radius: CGFloat

    /// - Parameters:
    ///   - reticle: centre of the aiming circle in this view's coordinates.
    ///   - radius: its radius in points. An orb outside the circle is not read.
    public init(scanner: HaloCameraScanner, reticle: CGPoint, radius: CGFloat) {
        self.scanner = scanner
        self.reticle = reticle
        self.radius = radius
    }

    public func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = scanner.session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    public func updateUIView(_ view: PreviewView, context: Context) {
        view.scanner = scanner
        view.reticle = reticle
        view.radius = radius
        view.setNeedsLayout()
    }

    public final class PreviewView: UIView {
        fileprivate weak var scanner: HaloCameraScanner?
        fileprivate var reticle = CGPoint.zero
        fileprivate var radius: CGFloat = 0
        private var startObserver: (any NSObjectProtocol)?

        public override func didMoveToWindow() {
            super.didMoveToWindow()
            if let startObserver { NotificationCenter.default.removeObserver(startObserver) }
            startObserver = nil
            guard window != nil else { return }
            // The mapping from screen to picture exists only once the session runs, which may be after the last layout.
            startObserver = NotificationCenter.default.addObserver(
                forName: AVCaptureSession.didStartRunningNotification, object: previewLayer.session, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.setNeedsLayout() }
            }
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            guard !bounds.isEmpty, radius > 0, previewLayer.connection != nil else { return }
            scanner?.aim(
                centre: previewLayer.captureDevicePointConverted(fromLayerPoint: reticle),
                edge: previewLayer.captureDevicePointConverted(fromLayerPoint: CGPoint(x: reticle.x + radius, y: reticle.y))
            )
        }

        override public class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            // The layer class is fixed above, so this cast cannot fail.
            layer as! AVCaptureVideoPreviewLayer // swiftlint:disable:this force_cast
        }
    }
}
#endif
