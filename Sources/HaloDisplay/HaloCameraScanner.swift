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
            $0.scanner.reset()
            $0.finished = false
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
            session.sessionPreset = .hd1280x720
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
            Self.tune(camera)
            state.withLock { $0.configured = true }
        }
        if !session.isRunning { session.startRunning() }
        return true
    }

    /// A halo is bright dots on a dark screen. Left alone, auto-exposure brightens the dark and blows the dots out to white,
    /// which erases their colour. Bias the exposure down and keep focusing continuously at close range.
    private static func tune(_ camera: AVCaptureDevice) {
        guard (try? camera.lockForConfiguration()) != nil else { return }
        defer { camera.unlockForConfiguration() }
        if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
        #if os(iOS)
        if camera.isAutoFocusRangeRestrictionSupported { camera.autoFocusRangeRestriction = .near }
        if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
        let bias = max(camera.minExposureTargetBias, min(camera.maxExposureTargetBias, -1.5))
        camera.setExposureTargetBias(bias, completionHandler: nil)
        #endif
    }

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

        // The image borrows the locked pixel buffer and never leaves this call, so it is safe inside the lock.
        let status: HaloScanner.Status? = state.withLockUnchecked { state in
            if state.finished { return nil }
            let status = state.scanner.process(image)
            if status.message != nil { state.finished = true }
            return status
        }
        guard let status else { return }
        continuation.yield(status)
        if status.message != nil { session.stopRunning() }
    }
}

#if canImport(UIKit)
import SwiftUI
import UIKit

/// Live camera picture for the scanning screen.
public struct HaloCameraPreview: UIViewRepresentable {
    private let session: AVCaptureSession

    public init(scanner: HaloCameraScanner) {
        session = scanner.session
    }

    public func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    public func updateUIView(_ view: PreviewView, context: Context) {}

    public final class PreviewView: UIView {
        override public class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            // The layer class is fixed above, so this cast cannot fail.
            layer as! AVCaptureVideoPreviewLayer // swiftlint:disable:this force_cast
        }
    }
}
#endif
