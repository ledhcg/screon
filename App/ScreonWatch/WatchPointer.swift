import CoreMotion
import Foundation
import MotionKit
import Observation
import simd
import WatchConnectivity
import WatchKit

/// The Watch as an air mouse: moving the forearm moves the pointer of the session open on the iPhone, which passes it on to the Mac. The
/// Watch holds no keys and never talks to a Mac itself.
@MainActor @Observable
final class WatchPointer: NSObject {
    /// The iPhone is near and has a session open that can be controlled.
    private(set) var isLinked = false
    private(set) var isPaused = false
    /// The arm hangs down: nothing moves.
    private(set) var isResting = false
    private(set) var isDragging = false

    var isAiming: Bool { isLinked && !isPaused }

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var pointer = AirPointer()
    @ObservationIgnored private var twist = TwistDetector()
    /// Turns the sensor's sign into "outward is positive", which depends on the arm and on the side of the crown.
    @ObservationIgnored private var rollSign = 1.0
    @ObservationIgnored private var lastReading: Double?
    @ObservationIgnored private var lastSent = 0.0
    @ObservationIgnored private var pending = SIMD2<Double>.zero
    @ObservationIgnored private var pendingScroll = 0.0
    @ObservationIgnored private var isVisible = false

    /// Seconds between messages: more would queue up between the two devices and arrive late.
    private static let interval = 1.0 / 30

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        update()
    }

    func togglePause() {
        isPaused.toggle()
        update()
    }

    func click() {
        guard isAiming else { return }
        if isDragging { return endDrag() }
        send(.click)
        WKInterfaceDevice.current().play(.click)
    }

    func secondaryClick() {
        guard isAiming, !isDragging else { return }
        send(.secondaryClick)
        WKInterfaceDevice.current().play(.click)
    }

    func toggleDrag() {
        guard isAiming else { return }
        if isDragging { return endDrag() }
        isDragging = true
        send(.dragBegan)
        WKInterfaceDevice.current().play(.start)
    }

    func scroll(_ distance: Double) {
        guard isAiming else { return }
        pendingScroll += distance
        flush(at: ProcessInfo.processInfo.systemUptime)
    }

    private func endDrag() {
        guard isDragging else { return }
        isDragging = false
        send(.dragEnded)
        WKInterfaceDevice.current().play(.stop)
    }

    private func update() {
        let session = WCSession.default
        let isLive = session.activationState == .activated && session.isReachable && session.receivedApplicationContext["live"] as? Bool == true
        if isLive != isLinked { isLinked = isLive }
        guard isAiming, isVisible else {
            endDrag()
            motion.stopDeviceMotionUpdates()
            return
        }
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        let device = WKInterfaceDevice.current()
        let isCrownRight = device.crownOrientation == .right
        pointer = AirPointer()
        pointer.forward = SIMD3((device.wristLocation == .left) == isCrownRight ? 1 : -1, 0, 0)
        rollSign = isCrownRight ? -1 : 1
        twist = TwistDetector()
        lastReading = nil
        pending = .zero
        motion.deviceMotionUpdateInterval = 1.0 / 100
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let sample else { return }
            let rate = sample.rotationRate, gravity = sample.gravity, time = sample.timestamp
            MainActor.assumeIsolated {
                self?.read(rotation: SIMD3(rate.x, rate.y, rate.z), gravity: SIMD3(gravity.x, gravity.y, gravity.z), time: time)
            }
        }
    }

    private func read(rotation: SIMD3<Double>, gravity: SIMD3<Double>, time: Double) {
        let dt = lastReading.map { time - $0 } ?? 0
        lastReading = time
        let movement = pointer.delta(rotation: rotation, gravity: gravity, dt: dt)
        if pointer.isPointingDown != isResting { isResting = pointer.isPointingDown }
        let flick = twist.update(roll: rollSign * rotation.x, offAxis: hypot(rotation.y, rotation.z), time: time)
        guard !isResting else { return }
        switch flick {
        case .outward: click()
        case .inward: secondaryClick()
        case nil: break
        }
        // The pointer waits while the wrist twists, so the click lands where it was aimed.
        if !twist.isFrozen(at: time) { pending += movement }
        flush(at: time)
    }

    private func flush(at time: Double) {
        guard time - lastSent >= Self.interval else { return }
        if pending != .zero { send(.move(x: pending.x, y: pending.y)) }
        if pendingScroll != 0 { send(.scroll(pendingScroll)) }
        guard pending != .zero || pendingScroll != 0 else { return }
        pending = .zero
        pendingScroll = 0
        lastSent = time
    }

    private func send(_ message: WatchMessage) {
        guard WCSession.default.isReachable else { return }
        WCSession.default.sendMessageData(message.data, replyHandler: nil)
    }
}

extension WatchPointer: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in self.update() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.update() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        Task { @MainActor in self.update() }
    }
}
