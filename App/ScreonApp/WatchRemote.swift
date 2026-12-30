import Foundation
import MotionKit
import WatchConnectivity

/// The iPhone's end of the Watch air mouse. It tells the Watch whether there is a session to control and passes on what the Watch sends.
@MainActor
final class WatchRemote: NSObject {
    static let shared = WatchRemote()

    /// The session that is controlled now. The last one opened wins.
    private weak var controller: SessionController?
    private var isLive = false

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return } // never on an iPad
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Called whenever a session starts, ends, or stops being controllable.
    func update(_ controller: SessionController, isLive: Bool) {
        if isLive {
            self.controller = controller
        } else if self.controller === controller {
            self.controller = nil
        } else {
            return
        }
        self.isLive = isLive
        publish()
    }

    private func publish() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled else { return }
        try? WCSession.default.updateApplicationContext(["live": isLive])
    }

    private func receive(_ data: Data) {
        guard let message = WatchMessage(data) else { return }
        controller?.receive(message)
    }
}

extension WatchRemote: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in self.publish() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.publish() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard !session.isReachable else { return }
        // The Watch is gone: nobody could let go of what it was dragging.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.controller?.receive(.dragEnded) } }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The person switched to another Watch.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    /// The main queue keeps the order: a press never overtakes the movement before it.
    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.receive(data) } }
    }
}
