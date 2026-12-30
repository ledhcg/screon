import Foundation
import LinkKit
import MicKit
import Observation
import PairingKit

/// This device's microphone, spoken into the paired Mac's virtual one. Runs beside a session on a link of its own, only while the app is
/// in front, and only after the person turned it on.
@MainActor @Observable
final class MicrophoneLink {
    enum State: Equatable {
        case off, connecting, on
        case failed(String)
    }

    private(set) var state = State.off

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var uplink: MicUplink?
    @ObservationIgnored private var capture: MicCapture?

    var isActive: Bool { state == .connecting || state == .on }

    func start(publicKey: Data, name: String) {
        guard !isActive else { return }
        state = .connecting
        task = Task { [weak self] in await self?.run(publicKey: publicKey, name: name) }
    }

    /// The microphone is closed before this returns.
    func stop() {
        task?.cancel()
        task = nil
        close()
        state = .off
    }

    private func close() {
        capture?.stop()
        capture = nil
        uplink?.stop()
        uplink = nil
    }

    private func run(publicKey: Data, name: String) async {
        var stream: SecureByteStream?
        do {
            try await MicCapture.requestPermission()
            try Task.checkCancellation()
            let opened = try await LinkedMac.open(publicKey: publicKey, name: name, request: .microphone)
            stream = opened
            let uplink = MicUplink()
            try await uplink.begin(over: opened)
            // Turned off while connecting: the microphone must not open now.
            try Task.checkCancellation()
            let capture = MicCapture(uplink: uplink)
            capture.onStop = { [weak uplink] in uplink?.stop() }
            try capture.start()
            (self.uplink, self.capture) = (uplink, capture)
            state = .on
            try await uplink.run(over: opened)
            guard !Task.isCancelled else { return }
            close()
            state = .failed(String(localized: "The microphone was turned off on the Mac."))
        } catch {
            await stream?.close()
            guard !Task.isCancelled else { return }
            close()
            state = .failed(Self.message(for: error))
        }
    }

    private static func message(for error: Error) -> String {
        switch error {
        case MicCapture.Failure.denied:
            String(localized: "Screon may not use the microphone. Allow it in Settings.")
        case MicUplink.Failure.notInstalled:
            String(localized: "Install the virtual microphone in Screon on your Mac first.")
        case LinkError.rejected:
            // A Mac that no longer trusts this device answers the same way as one that does not know the request.
            String(localized: "The Mac refused the microphone. Update Screon on it, or pair again.")
        default:
            LinkedMac.failureMessage(for: error) ?? String(localized: "The microphone stopped. Try again.")
        }
    }
}
