import CoreGraphics
import Foundation
import LinkKit
import MirrorKit
import os
import RemoteDisplay
import RFBKit

/// The Mac's screen as video from Screon on the Mac, on a link of its own. Screen Sharing goes on beside it for input and clipboard, and takes
/// the picture back whenever there is no video.
@MainActor
final class ScreenVideo {
    struct Counters { var frames = 0, bytes = 0, decode = Duration.zero }

    /// Video has begun to show, or has ended.
    var onChange: ((Bool) -> Void)?
    var onCursor: ((CursorImage) -> Void)?
    private(set) var isShowing = false
    private weak var view: ScreonView?
    private var task: Task<Void, Never>?
    private let counters = OSAllocatedUnfairLock(initialState: Counters())

    func start(publicKey: Data, name: String, maxLongSide: Int, displaySize: CGSize, on view: ScreonView?) {
        stop()
        self.view = view
        task = Task { [weak self] in
            while !Task.isCancelled {
                let began = ContinuousClock.now
                let isWorthRetrying = await self?.play(publicKey: publicKey, name: name, maxLongSide: maxLongSide, displaySize: displaySize) ?? false
                guard !Task.isCancelled else { return }
                self?.show(false)
                guard isWorthRetrying else { return }
                // A locked Mac may stay locked for hours; a video that ran and broke comes back soon.
                try? await Task.sleep(for: ContinuousClock.now - began > .seconds(10) ? .seconds(1) : .seconds(5))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        show(false)
    }

    /// A view made anew shows the video too.
    func attach(_ view: ScreonView) { self.view = view }

    /// What was received since the last call.
    func drainCounters() -> Counters {
        counters.withLock { counters in
            defer { counters = Counters() }
            return counters
        }
    }

    private func show(_ showing: Bool) {
        if !showing { view?.endVideo() }
        guard showing != isShowing else { return }
        isShowing = showing
        onChange?(showing)
    }

    private func show(_ cursor: CursorImage) { onCursor?(cursor) }

    /// Returns whether another try may succeed.
    private func play(publicKey: Data, name: String, maxLongSide: Int, displaySize: CGSize) async -> Bool {
        let stream: SecureByteStream
        do {
            stream = try await LinkedMac.open(publicKey: publicKey, name: name, request: .screenVideo)
        } catch LinkError.rejected {
            return false // an older Screon on the Mac
        } catch {
            return !(error is RFBError)
        }
        let decoder = VideoStreamDecoder()
        decoder.onFrameAvailable = { [weak self, weak decoder] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let frame = decoder?.takeLatestFrame(), self.task?.isCancelled == false else { return }
                    self.view?.displayVideo(frame.pixelBuffer)
                    self.show(true)
                }
            }
        }
        // Receiving and decoding stay off the main actor. Closing the stream is what ends a read.
        let receiving = Task.detached(priority: .userInitiated) { [counters] in
            try await Self.receive(
                from: stream, request: MirrorRequest(maxLongSide: maxLongSide), displaySize: displaySize, into: decoder, counters: counters
            ) { cursor in await self.show(cursor) }
        }
        let result = await withTaskCancellationHandler {
            await receiving.result
        } onCancel: {
            Task { await stream.close() }
        }
        await stream.close()
        decoder.onFrameAvailable = nil
        guard case .failure(let error) = result else { return true }
        if case MirrorError.refused(let reason) = error { return reason.isTemporary }
        return error as? MirrorError != .malformed
    }

    private nonisolated static func receive(
        from stream: SecureByteStream, request: MirrorRequest, displaySize: CGSize, into decoder: VideoStreamDecoder,
        counters: OSAllocatedUnfairLock<Counters>, onCursor: @Sendable (CursorImage) async -> Void
    ) async throws {
        try await request.write(to: stream)
        var lastRequest: ContinuousClock.Instant?
        while !Task.isCancelled {
            switch try await MirrorMessage.read(from: stream) {
            case .refused(let reason): throw MirrorError.refused(reason)
            case .config(let config):
                // Touches are placed on the picture of Screen Sharing. A video of anything else would put them in the wrong place.
                guard CGSize(width: config.displayWidth, height: config.displayHeight) == displaySize else { throw MirrorError.refused(.displays) }
                try decoder.configure(VideoStreamConfig(codec: config.isHEVC ? .hevc : .h264, parameterSets: config.parameterSets))
            case .frame(let frame):
                let start = ContinuousClock.now
                let result = decoder.decode(VideoAccessUnit(data: frame.data, ptsMicros: frame.ptsMicros, isKey: frame.isKey))
                let spent = ContinuousClock.now - start
                counters.withLock {
                    $0.frames += 1
                    $0.bytes += frame.data.count
                    $0.decode += spent
                }
                // Acknowledged after decoding: a device that cannot keep up slows the Mac down instead of falling behind.
                try await stream.write(MirrorCommand.acknowledge(sequence: frame.sequence).wireBytes)
                if result != .decoded, lastRequest.map({ start - $0 > .milliseconds(300) }) ?? true {
                    lastRequest = start
                    try await stream.write(MirrorCommand.needsKeyFrame.wireBytes)
                }
            case .cursor(let cursor): await onCursor(cursor)
            }
        }
    }
}
