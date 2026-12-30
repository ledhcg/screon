#if os(iOS)
import CoreMotion
import simd

/// One reading of the motion sensors, in the axes of the device.
public struct MotionReading: Sendable, Equatable {
    /// rad/s around each axis.
    public var rotation: SIMD3<Double>
    public var gravity: SIMD3<Double>
    /// Seconds, on any steady clock.
    public var time: Double

    public init(rotation: SIMD3<Double>, gravity: SIMD3<Double>, time: Double) {
        self.rotation = rotation
        self.gravity = gravity
        self.time = time
    }
}

/// Where `ScreonView` gets motion from: the sensors, or made-up readings in a test.
@MainActor
public protocol MotionSource: AnyObject {
    /// Starting twice keeps the first run and uses the new handler.
    func start(_ handler: @escaping @MainActor (MotionReading) -> Void)
    func stop()
}

/// The sensors of the device. iOS pauses them in the background. Rotation and gravity need no permission.
@MainActor
public final class DeviceMotionSource: MotionSource {
    private let manager = CMMotionManager()
    private var handler: (@MainActor (MotionReading) -> Void)?

    /// `nil` on a device without a gyroscope, and in the simulator.
    public init?() {
        guard manager.isDeviceMotionAvailable else { return nil }
        manager.deviceMotionUpdateInterval = 1.0 / 100
    }

    public func start(_ handler: @escaping @MainActor (MotionReading) -> Void) {
        self.handler = handler
        guard !manager.isDeviceMotionActive else { return }
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            let rate = motion.rotationRate, gravity = motion.gravity
            let reading = MotionReading(
                rotation: SIMD3(rate.x, rate.y, rate.z), gravity: SIMD3(gravity.x, gravity.y, gravity.z), time: motion.timestamp)
            MainActor.assumeIsolated { self?.handler?(reading) }
        }
    }

    public func stop() {
        handler = nil
        manager.stopDeviceMotionUpdates()
    }
}
#endif
