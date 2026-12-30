import Foundation
import LinkKit
import MicKit
import Observation

/// Devices speaking into this Mac: the virtual microphone, its driver, and who is speaking now.
@MainActor @Observable
final class Microphone {
    private(set) var driver = MicDriver.state
    private(set) var isWorking = false
    private(set) var hasFailed = false
    /// The device that is speaking.
    private(set) var speaker: Data?

    @ObservationIgnored private let downlink = MicDownlink()
    @ObservationIgnored private lazy var device = MicDevice(buffer: downlink.buffer)
    @ObservationIgnored private var lastID = 0

    var canInstall: Bool { MicDriver.canInstall }

    func refresh() {
        let state = MicDriver.state
        if state != driver { driver = state }
    }

    func install() async { await change { try await MicDriver.install() } }
    func remove() async { await change { try await MicDriver.remove() } }

    private func change(_ action: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        hasFailed = false
        // The devices are about to go away under whoever is speaking.
        await downlink.stop()
        do {
            try await action()
        } catch MicDriver.Failure.cancelled {
            // The person changed their mind: nothing happened.
        } catch {
            hasFailed = true
        }
        isWorking = false
        refresh()
    }

    /// Plays a paired device until either side ends it.
    func serve(_ session: LinkSession) async {
        guard !isWorking, MicDevice.isAvailable, device.start() else { return await MicDownlink.refuse(session.stream) }
        lastID += 1
        let id = lastID
        speaker = session.peerFingerprint
        await downlink.play(session.stream)
        // Another device may have taken over meanwhile.
        guard id == lastID else { return }
        speaker = nil
        device.stop()
    }
}
